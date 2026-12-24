import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

class _User extends Model with Authenticatable {
  @override
  String get table => 'users';

  @override
  String get resource => 'users';
}

/// A guard with a refresh endpoint, so a 401 about its token is seen as a
/// request to `/refresh` and not only as a sign-out.
class _RefreshingGuard extends BaseGuard {
  _RefreshingGuard()
    : super(refreshEndpoint: '/refresh', refreshTokenKey: 'refresh_token');

  @override
  Future<void> login(Map<String, dynamic> data, Authenticatable user) =>
      startSession(
        user,
        token: data['token'] as String?,
        refreshToken: data['refresh_token'] as String?,
      );
}

/// Answers every request and keeps what each one carried.
class _Transport implements HttpClientAdapter {
  final List<RequestOptions> sent = [];

  /// The statuses to answer a path with, in order, then 200.
  final Map<String, List<int>> statuses = {};

  /// Requests to these paths wait before they are answered.
  final Map<String, Completer<void>> held = {};

  /// Completes once a token refresh has reached the server.
  final Completer<void> refreshArrived = Completer<void>();

  /// Every request as its path and the credential it carried.
  List<(String, Object?)> get credentials => [
    for (final options in sent)
      (options.path, options.headers['Authorization']),
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent.add(options);
    if (options.path == '/refresh') refreshArrived.complete();
    await held[options.path]?.future;

    final List<int> queued = statuses[options.path] ?? [];

    return ResponseBody.fromString(
      options.path == '/refresh' ? '{"token": "rotated"}' : '{}',
      queued.isEmpty ? 200 : queued.removeAt(0),
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// An interceptor of the app: adds its own header and keeps what it was shown.
class _Tenant extends MagicNetworkInterceptor {
  final List<MagicRequest> requests = [];
  final List<MagicResponse> responses = [];
  final List<MagicError> errors = [];

  /// Hands on a request built anew, as an interceptor may.
  @override
  dynamic onRequest(MagicRequest request) {
    requests.add(request);

    return MagicRequest(
      url: request.url,
      method: request.method,
      headers: {...request.headers, 'X-Tenant': 'acme'},
      data: request.data,
      queryParameters: request.queryParameters,
    );
  }

  @override
  dynamic onResponse(MagicResponse response) {
    responses.add(response);

    return response;
  }

  @override
  dynamic onError(MagicError error) {
    errors.add(error);

    return error;
  }
}

/// `Http.withoutSession` through the real driver and the real interceptor.
void main() {
  late _Transport transport;
  late DioNetworkDriver driver;

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    Vault.fake();
    Log.fake();
    Config.set('auth', {
      'defaults': {'guard': 'api'},
      'guards': {
        'api': {'driver': 'refreshing'},
      },
    });
    Magic.singleton('auth', () => AuthManager());
    Auth.manager
      ..extend('refreshing', (_) => _RefreshingGuard())
      ..forgetGuards();
    transport = _Transport();
    driver = DioNetworkDriver(baseUrl: 'http://localhost')
      ..configureDriver((Dio dio) => dio.httpClientAdapter = transport);
    Magic.singleton('network', () => driver);
  });

  tearDown(() {
    AuthManager().forgetGuards();
    Config.set('auth', <String, dynamic>{});
    Vault.unfake();
    Log.unfake();
  });

  Future<void> login(String token) =>
      Auth.login({'token': token, 'refresh_token': 'refresh-$token'}, _User());

  /// The open session is the one [token] names and nothing was refreshed.
  Future<void> expectSession(String token) async {
    expect(Auth.check(), isTrue);
    expect((Auth.guard() as BaseGuard).cachedToken, token);
    expect(await Vault.get('refresh_token'), 'refresh-$token');
    expect(
      transport.sent.where((options) => options.path == '/refresh'),
      isEmpty,
    );
  }

  Future<void> turns(int count) async {
    for (int turn = 0; turn < count; turn++) {
      await Future<void>(() {});
    }
  }

  final Map<String, Future<MagicResponse> Function()> verbs = {
    'get': () => Http.withoutSession.get('/public'),
    'post': () => Http.withoutSession.post('/public', data: {'a': 1}),
    'put': () => Http.withoutSession.put('/public', data: {'a': 1}),
    'patch': () => Http.withoutSession.patch('/public', data: {'a': 1}),
    'delete': () => Http.withoutSession.delete('/public'),
  };

  verbs.forEach((String verb, Future<MagicResponse> Function() call) {
    test('$verb carries no credential and its 401 says nothing about '
        'the session', () async {
      driver.addInterceptor(AuthInterceptor());
      await login('first');
      transport.statuses['/public'] = [401];

      final MagicResponse response = await call();

      expect(response.statusCode, 401);
      expect(transport.credentials, [('/public', null)]);
      await expectSession('first');
    });
  });

  test('it needs no auth service at all', () async {
    Magic.flush();
    Magic.singleton('network', () => driver);
    driver.addInterceptor(AuthInterceptor());

    final MagicResponse response = await Http.withoutSession.post('/public');

    expect(response.successful, isTrue);
  });

  group('a credential the caller passed', () {
    for (final String name in ['Authorization', 'authorization']) {
      test('as $name is kept, and its 401 is the caller\'s to read', () async {
        driver.addInterceptor(AuthInterceptor());
        await login('first');
        transport.statuses['/public'] = [401];

        final MagicResponse response = await Http.withoutSession.post(
          '/public',
          headers: {name: 'Bearer one-time'},
        );

        expect(response.statusCode, 401);
        expect(transport.sent.single.headers[name], 'Bearer one-time');
        await expectSession('first');
      });
    }

    test('may even equal the token of the session', () async {
      driver.addInterceptor(AuthInterceptor());
      await login('first');
      transport.statuses['/public'] = [401];

      final MagicResponse response = await Http.withoutSession.post(
        '/public',
        headers: {'Authorization': 'Bearer first'},
      );

      expect(response.statusCode, 401);
      await expectSession('first');
    });
  });

  for (final bool ahead in [true, false]) {
    test('an interceptor ${ahead ? 'ahead of' : 'behind'} the auth one still '
        'works on it and reads the mark', () async {
      final _Tenant tenant = _Tenant();
      if (ahead) driver.addInterceptor(tenant);
      driver.addInterceptor(AuthInterceptor());
      if (!ahead) driver.addInterceptor(tenant);
      await login('first');
      transport.statuses['/public'] = [401];

      await Http.withoutSession.post('/public', data: {'a': 1});
      await Http.withoutSession.post('/public', data: {'a': 1});
      await Http.post('/private', data: {'a': 1});

      expect(transport.credentials, [
        ('/public', null),
        ('/public', null),
        ('/private', 'Bearer first'),
      ]);
      expect(
        transport.sent.map((options) => options.headers['X-Tenant']),
        everyElement('acme'),
      );
      expect(tenant.requests.map((request) => request.withoutSession), [
        true,
        true,
        false,
      ]);
      expect(tenant.errors.single.request!.withoutSession, isTrue);
      expect(tenant.responses, hasLength(2));
      await expectSession('first');
    });
  }

  test('the mark is no header', () async {
    driver.addInterceptor(AuthInterceptor());

    await Http.post('/public', data: {'a': 1});
    await Http.withoutSession.post('/public', data: {'a': 1});

    expect(transport.sent.last.headers, transport.sent.first.headers);
  });

  group('beside an ordinary request', () {
    final Map<String, Future<MagicResponse> Function()> calls = {
      '/public': () => Http.withoutSession.post('/public'),
      '/private': () => Http.post('/private'),
    };

    for (final List<String> started in [
      ['/public', '/private'],
      ['/private', '/public'],
    ]) {
      for (final List<String> answered in [
        started,
        started.reversed.toList(),
      ]) {
        test('$started answered as $answered, each keeps its own', () async {
          driver.addInterceptor(AuthInterceptor());
          await login('first');
          transport
            ..statuses['/public'] = [401]
            ..held['/public'] = Completer<void>()
            ..held['/private'] = Completer<void>();

          final Map<String, Future<MagicResponse>> answers = {
            for (final String path in started) path: calls[path]!(),
          };
          await turns(6);
          expect(transport.sent, hasLength(2));
          for (final String path in answered) {
            transport.held[path]!.complete();
            await answers[path];
          }
          await Http.get('/next');

          expect(transport.credentials.toSet(), {
            ('/public', null),
            ('/private', 'Bearer first'),
            ('/next', 'Bearer first'),
          });
          expect((await answers['/public']!).statusCode, 401);
          expect((await answers['/private']!).statusCode, 200);
          await expectSession('first');
        });
      }
    }

    test('a refresh for the ordinary one leaves it alone', () async {
      driver.addInterceptor(AuthInterceptor());
      await login('first');
      transport
        ..statuses['/private'] = [401]
        ..statuses['/public'] = [401]
        ..held['/refresh'] = Completer<void>();

      final Future<MagicResponse> private = calls['/private']!();
      await transport.refreshArrived.future;
      final MagicResponse public = await calls['/public']!();
      transport.held['/refresh']!.complete();

      expect(public.statusCode, 401);
      expect((await private).statusCode, 200);
      expect(
        transport.credentials.where((request) => request.$1 != '/refresh'),
        [
          ('/private', 'Bearer first'),
          ('/public', null),
          ('/private', 'Bearer rotated'),
        ],
      );
      expect((Auth.guard() as BaseGuard).cachedToken, 'rotated');
    });
  });

  final Map<String, Future<MagicResponse> Function()> chains = {
    'withoutSession.retry': () => Http.withoutSession
        .retry(2, delay: Duration.zero)
        .timeout(const Duration(seconds: 5))
        .get('/public'),
    'retry.withoutSession': () =>
        Http.timeout(const Duration(seconds: 5))
            .retry(2, delay: Duration.zero)
            .withoutSession
            .get('/public'),
  };

  chains.forEach((String chain, Future<MagicResponse> Function() call) {
    test('$chain keeps the mark, the timeout and the attempts', () async {
      driver.addInterceptor(AuthInterceptor());
      await login('first');
      transport.statuses['/public'] = [503, 401];

      final MagicResponse response = await call();

      expect(response.statusCode, 401);
      expect(transport.credentials, [('/public', null), ('/public', null)]);
      expect(
        transport.sent.map((options) => options.receiveTimeout),
        everyElement(const Duration(seconds: 5)),
      );
      await expectSession('first');
    });
  });

  group('a session that changes meanwhile', () {
    // One turn per interceptor, the driver's own and the auth one included.
    for (int count = 0; count <= 5; count++) {
      Future<MagicResponse> changing(Future<void> Function() change) async {
        driver
          ..addInterceptor(_Tenant())
          ..addInterceptor(AuthInterceptor());
        transport.statuses['/public'] = [401];

        final Future<MagicResponse> answer = Http.withoutSession.post(
          '/public',
        );
        await turns(count);
        await Future.wait([change(), answer]);

        return answer;
      }

      test('another sign-in $count turns after the call', () async {
        await login('first');

        await changing(() => login('second'));

        expect(transport.credentials, [('/public', null)]);
        await expectSession('second');
      });

      test('the first sign-in $count turns after the call', () async {
        await changing(() => login('first'));

        expect(transport.credentials, [('/public', null)]);
        await expectSession('first');
      });

      test('a sign-out $count turns after the call', () async {
        await login('first');

        final MagicResponse response = await changing(Auth.logout);

        expect(response.statusCode, 401);
        expect(transport.credentials, [('/public', null)]);
        expect(Auth.check(), isFalse);
      });
    }
  });
}
