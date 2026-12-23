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

/// Answers every request and keeps the credential each one carried.
class _Transport implements HttpClientAdapter {
  final List<Object?> credentials = [];

  /// The statuses to answer with, then 200.
  final List<int> statuses = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    credentials.add(options.headers['Authorization']);

    return ResponseBody.fromString(
      '{}',
      statuses.isEmpty ? 200 : statuses.removeAt(0),
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Runs [work] before the interceptors added after it see the request.
class _Before extends MagicNetworkInterceptor {
  _Before(this.work);

  final Future<void> Function() work;

  @override
  Future<dynamic> onRequest(MagicRequest request) async {
    await work();

    return request;
  }
}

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
        'api': {'driver': 'bearer'},
      },
    });
    Magic.singleton('auth', () => AuthManager());
    AuthManager().forgetGuards();
    transport = _Transport();
    driver = DioNetworkDriver(baseUrl: 'http://localhost')
      ..configureDriver((Dio dio) => dio.httpClientAdapter = transport);
    Magic.singleton('network', () => driver);
  });

  tearDown(() {
    AuthManager().forgetGuards();
    Vault.unfake();
    Log.unfake();
  });

  Future<void> login(String token) => Auth.login({'token': token}, _User());

  final Map<String, Future<MagicResponse> Function()> calls = {
    'get': () => Http.get('/notes'),
    'post': () => Http.post('/notes', data: {'text': 'a'}),
    'put': () => Http.put('/notes/1', data: {'text': 'a'}),
    'delete': () => Http.delete('/notes/1'),
    'patch': () => Http.patch('/notes/1', data: {'text': 'a'}),
    'upload': () => Http.upload(
      '/notes',
      data: {},
      files: {
        'file': Uint8List.fromList([1]),
      },
    ),
    'a request with a timeout': () =>
        Http.timeout(const Duration(seconds: 5)).get('/notes'),
  };

  calls.forEach((String name, Future<MagicResponse> Function() call) {
    test(
      '$name keeps the credential of a session replaced meanwhile',
      () async {
        driver.addInterceptor(AuthInterceptor());
        await login('first');

        final Future<MagicResponse> answer = call();
        await Future.wait([login('second'), answer]);

        expect(transport.credentials, ['Bearer first']);
        expect(Auth.check(), isTrue);
        expect(await Auth.getToken(), 'second');
      },
    );
  });

  test('every attempt of a repeated request keeps it', () async {
    driver.addInterceptor(AuthInterceptor());
    await login('first');
    transport.statuses.add(503);

    final Future<MagicResponse> answer = Http.retry(
      2,
      delay: Duration.zero,
    ).get('/notes');
    await Future.wait([login('second'), answer]);

    expect(transport.credentials, ['Bearer first', 'Bearer first']);
  });

  test('its refusal leaves the new session alone', () async {
    driver.addInterceptor(AuthInterceptor());
    await login('first');
    transport.statuses.add(401);

    final Future<MagicResponse> answer = Http.get('/notes');
    await login('second');

    expect((await answer).statusCode, 401);
    expect(transport.credentials, ['Bearer first']);
    expect(await Auth.getToken(), 'second');
  });

  test('it is kept while an earlier interceptor waits', () async {
    driver
      ..addInterceptor(_Before(() => Future<void>.delayed(Duration.zero)))
      ..addInterceptor(AuthInterceptor());
    await login('first');

    final Future<MagicResponse> answer = Http.get('/notes');
    await Future.wait([login('second'), answer]);

    expect(transport.credentials, ['Bearer first']);
  });

  for (final int ahead in [0, 1, 3]) {
    // One turn per interceptor, the driver's own and the auth one included.
    for (int turns = 0; turns <= ahead + 3; turns++) {
      test('it is kept $turns turns after the call, '
          'behind $ahead interceptors', () async {
        for (int i = 0; i < ahead; i++) {
          driver.addInterceptor(_Before(() async {}));
        }
        driver.addInterceptor(AuthInterceptor());
        await login('first');

        final Future<MagicResponse> answer = Http.get('/notes');
        for (int turn = 0; turn < turns; turn++) {
          await Future<void>(() {});
        }
        await Future.wait([login('second'), answer]);

        expect(transport.credentials, ['Bearer first']);
      });
    }
  }

  test('one an interceptor signed in is kept from then on', () async {
    driver
      ..addInterceptor(_Before(() => login('guest')))
      ..addInterceptor(
        _Before(() async {
          // Runs after this interceptor and before the next one starts.
          Timer.run(() => login('second'));
        }),
      )
      ..addInterceptor(_Before(() async {}))
      ..addInterceptor(AuthInterceptor());

    await Http.get('/notes');

    expect(transport.credentials, ['Bearer guest']);
  });

  group('a sign-out right after the call', () {
    test('sends no credential once the token is gone', () async {
      late Future<void> logout;
      driver
        ..addInterceptor(_Before(() => logout))
        ..addInterceptor(AuthInterceptor());
      await login('first');

      final Future<MagicResponse> answer = Http.get('/notes');
      logout = Auth.logout();
      await answer;

      expect(transport.credentials, [null]);
    });

    test('and a sign-in after it never lend the new credential', () async {
      late Future<void> change;
      driver
        ..addInterceptor(_Before(() => change))
        ..addInterceptor(AuthInterceptor());
      await login('first');

      final Future<MagicResponse> answer = Http.get('/notes');
      change = Auth.logout().then((_) => login('second'));
      await answer;

      expect(transport.credentials, ['Bearer first']);
    });

    test('goes on as before without an earlier interceptor', () async {
      driver.addInterceptor(AuthInterceptor());
      await login('first');

      final Future<MagicResponse> answer = Http.get('/notes');
      await Future.wait([Auth.logout(), answer]);

      expect(transport.credentials, [null]);
    });
  });

  group('as before,', () {
    test('a request made without a credential takes a later one', () async {
      driver.addInterceptor(AuthInterceptor());

      final Future<MagicResponse> answer = Http.get('/notes');
      await Future.wait([login('first'), answer]);

      expect(transport.credentials, ['Bearer first']);
    });

    test('an interceptor can sign in on demand', () async {
      driver
        ..addInterceptor(_Before(() => login('guest')))
        ..addInterceptor(AuthInterceptor());

      await Http.get('/notes');

      expect(transport.credentials, ['Bearer guest']);
    });

    test('and so does it behind other interceptors', () async {
      driver
        ..addInterceptor(_Before(() async {}))
        ..addInterceptor(_Before(() async {}))
        ..addInterceptor(AuthInterceptor());

      final Future<MagicResponse> answer = Http.get('/notes');
      await login('first');
      await Future<void>(() {});
      await Future.wait([login('second'), answer]);

      expect(transport.credentials, ['Bearer second']);
    });

    test('an interceptor of Dio itself can rotate the token', () async {
      driver
        ..configureDriver((Dio dio) {
          dio.interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) async {
                await (Auth.guard() as BaseGuard).storeToken('rotated');
                handler.next(options);
              },
            ),
          );
        })
        ..addInterceptor(AuthInterceptor());
      await login('first');

      await Http.get('/notes');

      expect(transport.credentials, ['Bearer rotated']);
    });

    test('an interceptor can rotate it behind and ahead of others', () async {
      driver
        ..addInterceptor(_Before(() async {}))
        ..addInterceptor(
          _Before(() => (Auth.guard() as BaseGuard).storeToken('rotated')),
        )
        ..addInterceptor(_Before(() async {}))
        ..addInterceptor(AuthInterceptor());
      await login('first');

      await Http.get('/notes');

      expect(transport.credentials, ['Bearer rotated']);
    });

    test('an interceptor can rotate the token', () async {
      driver
        ..addInterceptor(
          _Before(() => (Auth.guard() as BaseGuard).storeToken('rotated')),
        )
        ..addInterceptor(AuthInterceptor());
      await login('first');

      await Http.get('/notes');

      expect(transport.credentials, ['Bearer rotated']);
    });

    for (final (String name, void Function() register) in [
      ('without the auth service', () {}),
      (
        'with an auth service that fails',
        () => Magic.singleton('auth', () => throw StateError('no auth')),
      ),
    ]) {
      test('a call $name answers a failure', () async {
        Magic.flush();
        Magic.singleton('network', () => driver);
        register();
        driver.addInterceptor(AuthInterceptor());

        final MagicResponse response = await Http.get('/notes');

        expect(response.successful, isFalse);
        expect(transport.credentials, isEmpty);
      });
    }
  });
}
