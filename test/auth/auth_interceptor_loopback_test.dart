import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

class _User extends Model with Authenticatable {
  @override
  String get table => 'users';

  @override
  String get resource => 'users';
}

/// A guard with a refresh endpoint and no cached user, so its boot sync is
/// awaited and the interceptor's refresh-and-retry answers it.
class _RefreshingGuard extends BaseGuard {
  _RefreshingGuard()
    : super(
        userEndpoint: '/user',
        refreshEndpoint: '/refresh',
        refreshTokenKey: 'refresh_token',
        userFactory: (data) => _User()..setRawAttributes(data, sync: true),
      );

  @override
  Future<void> login(Map<String, dynamic> data, Authenticatable user) =>
      startSession(
        user,
        token: data['token'] as String?,
        refreshToken: data['refresh_token'] as String?,
      );
}

/// A [_RefreshingGuard] whose token refresh waits for [open] before it asks.
class _HeldRefreshGuard extends _RefreshingGuard {
  _HeldRefreshGuard(this.held, this.open);

  final Completer<void> held;
  final Completer<void> open;

  @override
  Future<bool> refreshToken() async {
    if (!held.isCompleted) held.complete();
    await open.future;

    return super.refreshToken();
  }
}

/// A [_RefreshingGuard] that asks an endpoint of its own for a new token.
class _OwnEndpointGuard extends _RefreshingGuard {
  @override
  Future<bool> refreshToken() async =>
      (await Http.post('/own-refresh')).successful;
}

/// A [_RefreshingGuard] whose vault cannot be read, and whose override answers
/// false for that.
class _LockedGuard extends _RefreshingGuard {
  @override
  Future<String?> getRefreshToken() => throw StateError('locked');

  @override
  Future<bool> refreshToken() async {
    try {
      return await super.refreshToken();
    } catch (_) {
      return false;
    }
  }
}

/// A [_RefreshingGuard] with an endpoint of its own that throws when the
/// server breaks, which says that nobody refused the session.
class _ThrowingGuard extends _RefreshingGuard {
  @override
  Future<bool> refreshToken() async {
    final response = await Http.post('/own-refresh');
    if (response.serverError) throw StateError('nobody answered');

    return response.successful;
  }
}

/// A [_RefreshingGuard] that asks whether its token is still good first.
class _CheckingGuard extends _RefreshingGuard {
  final List<Object?> checked = [];

  @override
  Future<bool> refreshToken() async {
    checked.add(await refreshUser<_User>());

    return super.refreshToken();
  }
}

/// A [_RefreshingGuard] that opens a session with its new token, and then runs
/// [afterwards] in it.
class _StoringGuard extends _RefreshingGuard {
  Future<void> Function()? afterwards;
  int rotations = 0;

  @override
  Future<bool> refreshToken() async {
    if (rotations == 5) throw StateError('A refresh that never ends');

    rotations++;
    await storeToken('stored-$rotations', 'refresh-$rotations');
    await afterwards?.call();

    return true;
  }
}

/// Runs [hook] before a request to [path] goes on.
class _HookInterceptor extends MagicNetworkInterceptor {
  _HookInterceptor(this.path, this.hook);

  final String path;
  final Future<void> Function() hook;

  @override
  Future<dynamic> onRequest(MagicRequest request) async {
    if (request.url == path) await hook();

    return request;
  }
}

/// Holds the [hold]-th request to [path] (counting from zero) before the
/// interceptors added after it see it, as Dio's queued chain can.
class _GateInterceptor extends MagicNetworkInterceptor {
  _GateInterceptor(this.path, this.hold);

  final String path;
  final int hold;
  int _seen = 0;

  /// Completes once the held request has reached the gate.
  final Completer<void> arrived = Completer<void>();

  /// Lets the held request through.
  final Completer<void> open = Completer<void>();

  @override
  Future<dynamic> onRequest(MagicRequest request) async {
    if (request.url == path && _seen++ == hold) {
      arrived.complete();
      await open.future;
    }

    return request;
  }
}

/// A loopback server that answers each request by the credential it carried.
///
/// `Http.fake()` never runs an interceptor (its `addInterceptor` is a no-op),
/// so the reasoning `AuthInterceptor` rests on about Dio's header map, its
/// casing and the error it hands back is never exercised by a fake. This puts
/// a real `DioNetworkDriver` on a real socket instead.
class _Panel {
  _Panel._(this._server) {
    _server.listen(_answer);
  }

  final HttpServer _server;

  /// The status each presented `Authorization` value is answered with; 401
  /// for anything not listed.
  final Map<String, int> statusFor = {};

  /// Overrides [statusFor] for the requests it answers, with a status and a
  /// JSON body; returning null falls back to [statusFor].
  (int, String)? Function(String path, String? authorization)? answerWith;

  /// Cuts the connection of the requests to a path it matches, unanswered.
  bool Function(String path)? dropWhen;

  /// Requests this matches wait for [release] before they are answered.
  bool Function(String? authorization)? holdWhen;

  /// Completes once a held request has reached the server.
  final Completer<void> heldArrived = Completer<void>();

  /// Opens the gate held requests are waiting on.
  final Completer<void> release = Completer<void>();

  /// Every `Authorization` value the server was shown, in arrival order.
  final List<String?> presented = [];

  /// Every request body the server received, in arrival order.
  final List<String> bodies = [];

  /// Every request query the server received, in arrival order.
  final List<String> queries = [];

  static Future<_Panel> start() async =>
      _Panel._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _answer(HttpRequest request) async {
    final authorization = request.headers.value('authorization');
    presented.add(authorization);
    queries.add(request.uri.query);
    bodies.add(await utf8.decoder.bind(request).join());

    if (dropWhen?.call(request.uri.path) ?? false) {
      (await request.response.detachSocket(writeHeaders: false)).destroy();

      return;
    }

    if (holdWhen?.call(authorization) ?? false) {
      if (!heldArrived.isCompleted) heldArrived.complete();
      await release.future;
    }

    final (status, body) =
        answerWith?.call(request.uri.path, authorization) ??
        (statusFor[authorization] ?? 401, '{}');

    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(body);
    await request.response.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  late _Panel panel;
  late BaseGuard guard;

  setUp(() async {
    MagicApp.reset();
    Magic.flush();
    Log.fake();
    Vault.fake();
    Magic.singleton('auth', AuthManager.new);
    // `AuthManager` is a process-wide singleton that caches its guards, so a
    // test that ends signed in would hand its token to the next one.
    Auth.manager.forgetGuards();

    panel = await _Panel.start();
    final driver = DioNetworkDriver(baseUrl: panel.baseUrl)
      ..addInterceptor(AuthInterceptor());
    Magic.singleton('network', () => driver);

    guard = Auth.guard() as BaseGuard;
  });

  tearDown(() async {
    await panel.close();
    Config.set('auth', <String, dynamic>{});
    Vault.unfake();
    Log.unfake();
    MagicApp.reset();
    Magic.flush();
  });

  Future<void> signIn(String token, int id) async {
    await guard.storeToken(token);
    guard.setUser(_User()..setRawAttributes({'id': id}, sync: true));
  }

  test('a 401 on the token the guard holds ends the session', () async {
    await signIn('current-token', 1);

    final response = await Http.get('/notifications');

    expect(panel.presented, ['Bearer current-token']);
    expect(response.statusCode, 401);
    expect(guard.check(), isFalse);
    expect(guard.cachedToken, isNull);
  });

  test(
    'a 401 on a request sent before a sign-in stored a new token keeps it',
    () async {
      // The race the interceptor exists to survive, on a real socket: the
      // request goes out with the old token, a sign-in stores a new one while
      // the server is still thinking, and the refusal lands afterwards.
      await signIn('old-token', 1);
      panel.holdWhen = (value) => value == 'Bearer old-token';
      panel.statusFor['Bearer new-token'] = 200;

      final inFlight = Http.get('/notifications');
      await panel.heldArrived.future;
      await signIn('new-token', 2);
      panel.release.complete();
      final response = await inFlight;

      expect(guard.check(), isTrue);
      expect(guard.id(), 2);
      expect(guard.cachedToken, 'new-token');
      expect(await Vault.get('auth_token'), 'new-token');

      // Handed back refused, not replayed with the new token: from here a
      // rotation and a different account signing in look the same, and a
      // replay would answer one account's screen with another's data.
      expect(response.statusCode, 401);
      expect(panel.presented, ['Bearer old-token']);
    },
  );

  test('a 401 on a request that carried no token keeps the session', () async {
    // A request with no credential may have been anonymous on purpose (a
    // failed sign-in answers 401 too), so a session that opened while it was
    // in flight neither ends nor lends it a token.
    panel.holdWhen = (value) => value == null;

    final inFlight = Http.get('/login');
    await panel.heldArrived.future;
    await signIn('new-token', 2);
    panel.release.complete();
    final response = await inFlight;

    expect(panel.presented, [null]);
    expect(response.statusCode, 401);
    expect(guard.check(), isTrue);
    expect(guard.cachedToken, 'new-token');
  });

  Future<void> signInRefreshable() async {
    Config.set('auth', <String, dynamic>{
      'defaults': <String, dynamic>{'guard': 'api'},
      'guards': <String, dynamic>{
        'api': <String, dynamic>{'driver': 'refreshing'},
      },
    });
    Auth.manager
      ..extend('refreshing', (_) => _RefreshingGuard())
      ..forgetGuards();
    guard = Auth.guard() as BaseGuard;
    await guard.login(<String, dynamic>{
      'token': 'old-token',
      'refresh_token': 'old-refresh',
    }, _User()..setRawAttributes({'id': 1}, sync: true));
    panel.answerWith = (path, authorization) => switch ((path, authorization)) {
      ('/refresh', _) => (200, '{"token": "rotated-token"}'),
      (_, 'Bearer rotated-token') => (200, '{}'),
      _ => null,
    };
  }

  test('a PATCH is sent again after a refresh, with its body', () async {
    await signInRefreshable();

    final response = await Http.patch('/profile', data: {'bio': 'hello'});

    expect(panel.presented, [
      'Bearer old-token',
      'Bearer old-token',
      'Bearer rotated-token',
    ]);
    expect(response.statusCode, 200);
    expect(panel.bodies.last, contains('hello'));
  });

  test(
    'a DELETE is sent again after a refresh, with its body and query',
    () async {
      await signInRefreshable();

      final response = await Http.delete(
        '/user',
        data: {'password': 'secret'},
        query: {'force': 1},
      );

      expect(panel.presented.last, 'Bearer rotated-token');
      expect(response.statusCode, 200);
      expect(panel.bodies.last, contains('secret'));
      expect(panel.queries.last, 'force=1');
    },
  );

  test('a binary read is sent again after a refresh, as bytes', () async {
    await signInRefreshable();

    final response = await Http.bytes('/exports/1');

    expect(panel.presented.last, 'Bearer rotated-token');
    expect(response.statusCode, 200);
    expect(response.bytes, utf8.encode('{}'));
  });

  test('refreshUser survives an expired token, notifying once', () async {
    await signInRefreshable();
    panel.answerWith = (path, authorization) => switch ((path, authorization)) {
      ('/refresh', _) => (200, '{"token": "rotated-token"}'),
      ('/user', 'Bearer rotated-token') => (200, '{"id": 1, "plan": "pro"}'),
      _ => null,
    };
    var notifications = 0;
    guard.stateNotifier.addListener(() => notifications++);

    final user = await Auth.refreshUser<_User>();

    expect(user?.getAttribute('plan'), 'pro');
    expect(guard.cachedToken, 'rotated-token');
    expect(notifications, 1);
  });

  test('a refresh another request started does not end refreshUser', () async {
    // Both requests carry the expired token. The first refusal starts the
    // refresh, and the second must wait for it instead of signing out.
    await signInRefreshable();
    final refreshHeld = Completer<void>();
    final openRefresh = Completer<void>();
    guard = _HeldRefreshGuard(refreshHeld, openRefresh);
    Auth.manager
      ..extend('refreshing', (_) => guard)
      ..forgetGuards();
    await guard.login(<String, dynamic>{
      'token': 'old-token',
      'refresh_token': 'old-refresh',
    }, _User()..setRawAttributes({'id': 1}, sync: true));
    panel.answerWith = (path, authorization) => switch ((path, authorization)) {
      ('/refresh', _) => (200, '{"token": "rotated-token"}'),
      ('/user', 'Bearer rotated-token') => (200, '{"id": 1, "plan": "pro"}'),
      (_, 'Bearer rotated-token') => (200, '{}'),
      _ => null,
    };

    final plans = Http.get('/plans');
    await refreshHeld.future;
    final refreshing = Auth.refreshUser<_User>();
    final second = Auth.refreshUser<_User>();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    openRefresh.complete();

    expect((await plans).statusCode, 200);
    await refreshing;
    expect((await second)?.getAttribute('plan'), 'pro');
    expect(guard.check(), isTrue);
    expect(guard.cachedToken, 'rotated-token');
  });

  test('refreshUser refused for good signs out, notifying once', () async {
    // The interceptor signs out first, and the guard's own reading of the
    // same 401 must not do it a second time.
    await signInRefreshable();
    panel.answerWith = null;
    var notifications = 0;
    guard.stateNotifier.addListener(() => notifications++);

    expect(await Auth.refreshUser<_User>(), isNull);

    expect(guard.check(), isFalse);
    expect(notifications, 1);
  });

  group('the 401 of the refresh request itself', () {
    late List<String> asked;

    setUp(() async {
      await signInRefreshable();
      asked = [];
      panel.answerWith = (path, _) {
        asked.add(path);

        return (401, '{}');
      };
    });

    test('is read by the refresh, which asks once and answers false', () async {
      final refreshed = await Auth.refreshToken().timeout(
        const Duration(seconds: 5),
      );

      expect(refreshed, isFalse);
      expect(asked, ['/refresh']);
      // Whoever asked decides whether to sign out.
      expect((guard.check(), guard.cachedToken), (true, 'old-token'));
    });

    test('is so too for a guard that asks an endpoint of its own', () async {
      final own = _OwnEndpointGuard();
      Auth.manager
        ..extend('refreshing', (_) => own)
        ..forgetGuards();
      await own.login(<String, dynamic>{
        'token': 'old-token',
      }, _User()..setRawAttributes({'id': 1}, sync: true));

      final refreshed = await own.refreshForRequest().timeout(
        const Duration(seconds: 5),
      );

      expect(refreshed, isFalse);
      expect(asked, ['/own-refresh']);
    });

    test('ends the session of the request that was refused first', () async {
      final response = await Http.get('/plans');

      expect(response.statusCode, 401);
      expect(asked, ['/plans', '/refresh']);
      expect(guard.check(), isFalse);
    });
  });

  group('a refresh refused for a token another tab rotated before it', () {
    late List<(String, String?)> asked;

    /// The vault holds `rotated-token`, the guard still `old-token`, and the
    /// server takes no refresh token any more.
    Future<void> rotateElsewhere({required int rotatedStatus}) async {
      await signInRefreshable();
      final other = _RefreshingGuard();
      await other.loadTokenToCache();
      expect(await other.refreshToken(), isTrue);
      expect(guard.cachedToken, 'old-token');
      asked = [];
      panel.answerWith = (path, authorization) {
        asked.add((path, authorization));

        return path != '/refresh' && authorization == 'Bearer rotated-token'
            ? (rotatedStatus, '{}')
            : (401, '{}');
      };
    }

    test('keeps the session while that token is good', () async {
      await rotateElsewhere(rotatedStatus: 200);

      final response = await Http.get('/plans');

      expect(response.statusCode, 200);
      expect(asked, [
        ('/plans', 'Bearer old-token'),
        ('/refresh', 'Bearer old-token'),
        ('/plans', 'Bearer rotated-token'),
      ]);
      expect((guard.id(), guard.cachedToken), (1, 'rotated-token'));
      expect(await Vault.get('auth_token'), 'rotated-token');
    });

    test('ends it at once when that token is refused too', () async {
      await rotateElsewhere(rotatedStatus: 401);

      final response = await Http.get('/plans');

      expect(response.statusCode, 401);
      expect(asked, hasLength(3));
      expect((guard.check(), guard.cachedToken), (false, null));
      expect(await Vault.get('auth_token'), isNull);
    });
  });

  /// Signs [replacement] in with a token the server refuses.
  Future<void> signInTo(BaseGuard replacement) async {
    await signInRefreshable();
    guard = replacement;
    Auth.manager
      ..extend('refreshing', (_) => replacement)
      ..forgetGuards();
    await replacement.login(<String, dynamic>{
      'token': 'old-token',
      'refresh_token': 'old-refresh',
    }, _User()..setRawAttributes({'id': 1}, sync: true));
  }

  /// Runs [hook] before each request to [path].
  void hookInto(String path, Future<void> Function() hook) {
    final driver = DioNetworkDriver(baseUrl: panel.baseUrl)
      ..addInterceptor(_HookInterceptor(path, hook))
      ..addInterceptor(AuthInterceptor());
    Magic.singleton('network', () => driver);
  }

  group('a refresh', () {
    /// The answer to a refresh, or null for a connection that is cut.
    late (int, String)? refreshAnswer;
    late List<(String, String?)> asked;

    int refreshes() => asked.where((e) => e.$1.endsWith('refresh')).length;

    /// The session of [signInTo], with every token but the rotated one refused.
    Future<void> signInExpired([BaseGuard? replacement]) async {
      await signInTo(replacement ?? _RefreshingGuard());
      asked = [];
      panel
        ..dropWhen = (path) {
          final drops = path.endsWith('refresh') && refreshAnswer == null;
          if (drops) asked.add((path, null));

          return drops;
        }
        ..answerWith = (path, authorization) {
          asked.add((path, authorization));
          if (path.endsWith('refresh')) return refreshAnswer;

          return authorization == 'Bearer rotated-token'
              ? (200, '{"id": 1, "plan": "pro"}')
              : (401, '{}');
        };
    }

    Future<void> expectKept({String token = 'old-token'}) async {
      expect((guard.id(), guard.cachedToken), (1, token));
      expect(await Vault.get('auth_token'), token);
      expect(await Vault.get('refresh_token'), 'old-refresh');
    }

    Future<void> expectEnded() async {
      expect((guard.check(), guard.cachedToken), (false, null));
      expect(await Vault.get('auth_token'), isNull);
      expect(await Vault.get('refresh_token'), isNull);
    }

    for (final (String reason, (int, String)? answer) in [
      ('loses its connection', null),
      ('meets a 503', (503, '{}')),
      ('meets a 500 that is a page', (500, '"<html>"')),
      ('times out at the server', (408, '{}')),
      ('is throttled', (429, '{}')),
      ('is redirected', (302, '{}')),
      ('is answered without a token', (200, '{"ok": true}')),
      ('is answered by another machine', (200, '"<html>"')),
    ]) {
      test('that $reason keeps the session, and the next request refreshes '
          'again', () async {
        refreshAnswer = answer;
        await signInExpired();

        final response = await Http.get('/plans');

        expect(response.statusCode, 401);
        expect(refreshes(), 1);
        await expectKept();

        refreshAnswer = (200, '{"token": "rotated-token"}');
        expect((await Http.get('/plans')).statusCode, 200);
        expect(refreshes(), 2);
        await expectKept(token: 'rotated-token');
      });
    }

    for (final int refusal in [400, 401, 403, 422]) {
      test('refused with a $refusal ends the session', () async {
        refreshAnswer = (refusal, '{}');
        await signInExpired();

        expect((await Http.get('/plans')).statusCode, 401);

        expect(refreshes(), 1);
        await expectEnded();
      });
    }

    for (final (String name, BaseGuard Function() build) in [
      ('that nobody answers', _RefreshingGuard.new),
      ('of an override that throws', _ThrowingGuard.new),
    ]) {
      test(
        '$name is asked once for the requests sent before it ended',
        () async {
          refreshAnswer = (503, '{}');
          await signInExpired(build());
          var held = false;
          panel.holdWhen = (_) => !held && (held = true);
          final late = Http.get('/late');
          await panel.heldArrived.future;

          final together = await Future.wait([
            for (var i = 0; i < 4; i++) Http.get('/plans'),
          ]);
          panel.release.complete();

          expect(together.map((e) => e.statusCode), everyElement(401));
          expect((await late).statusCode, 401);
          expect(refreshes(), 1);
          await expectKept();

          await Http.get('/plans');
          expect(refreshes(), 2);
        },
      );
    }

    group('of a user sync', () {
      for (final (String reason, (int, String)? answer) in [
        ('that loses its connection', null),
        ('that meets a 503', (503, '{}')),
      ]) {
        test('$reason keeps the user, and is asked once', () async {
          refreshAnswer = answer;
          await signInExpired();
          var notifications = 0;
          guard.stateNotifier.addListener(() => notifications++);

          expect(await Auth.refreshUser<_User>(), isNull);

          expect(asked.map((e) => e.$1), ['/user', '/refresh']);
          expect(notifications, 0);
          await expectKept();
        });
      }

      test('that is refused still signs out', () async {
        refreshAnswer = (401, '{}');
        await signInExpired();

        expect(await Auth.refreshUser<_User>(), isNull);

        await expectEnded();
      });

      test('that nobody answers for the token refreshed before it keeps the '
          'session', () async {
        // The first refresh rotates the token, the server refuses that one as
        // well, and the refresh of the check that follows gets no answer.
        refreshAnswer = (200, '{"token": "newer-token"}');
        await signInExpired();
        final answer = panel.answerWith!;
        panel.answerWith = (path, authorization) {
          final answered = answer(path, authorization);
          if (path == '/refresh') refreshAnswer = (503, '{}');

          return answered;
        };

        expect(await Auth.refreshUser<_User>(), isNull);

        expect(refreshes(), 2);
        await expectKept(token: 'newer-token');
      });
    });

    test('that nobody answers keeps the session when the token another tab '
        'rotated before it is refused too', () async {
      refreshAnswer = (200, '{"token": "newer-token"}');
      await signInExpired();
      final other = _RefreshingGuard();
      await other.loadTokenToCache();
      expect(await other.refreshToken(), isTrue);
      refreshAnswer = (503, '{}');
      asked.clear();

      expect((await Http.get('/plans')).statusCode, 401);

      expect(asked, [
        ('/plans', 'Bearer old-token'),
        ('/refresh', 'Bearer old-token'),
        ('/plans', 'Bearer newer-token'),
      ]);
      await expectKept(token: 'newer-token');
    });

    group('of a guard that overrides refreshToken()', () {
      test('and calls super keeps the session when nobody answers', () async {
        refreshAnswer = (503, '{}');
        await signInExpired(
          _HeldRefreshGuard(Completer<void>(), Completer<void>()..complete()),
        );

        expect((await Http.get('/plans')).statusCode, 401);

        await expectKept();
      });

      test('and answers false for a super that threw keeps it too', () async {
        await signInExpired(_LockedGuard());

        expect((await Http.get('/plans')).statusCode, 401);

        await expectKept();
      });

      test('and answers false is a refusal, whatever the reason', () async {
        refreshAnswer = (503, '{}');
        await signInExpired(_OwnEndpointGuard());

        expect((await Http.get('/plans')).statusCode, 401);

        await expectEnded();
      });

      test('and throws keeps the session', () async {
        refreshAnswer = (503, '{}');
        await signInExpired(_ThrowingGuard());

        expect((await Http.get('/plans')).statusCode, 401);
        await expectKept();

        expect(await Auth.refreshUser<_User>(), isNull);
        await expectKept();
        expect(refreshes(), 2);
      });
    });
  });

  group('a refused request made inside a running refresh', () {
    late List<(String, String?)> asked;

    /// Answers `/refresh` and a rotated token, and [refusal] to any other.
    void refuseOldTokens({int refusal = 401}) {
      asked = [];
      panel.answerWith = (path, authorization) {
        asked.add((path, authorization));

        return switch ((path, authorization)) {
          ('/refresh', _) => (200, '{"token": "rotated-token"}'),
          (_, 'Bearer rotated-token') => (200, '{"id": 1}'),
          _ => (path == '/user' ? refusal : 401, '{}'),
        };
      };
    }

    for (final int refusal in [401, 403]) {
      test('leaves a $refusal of the user sync to a refresh that checks its '
          'token first', () async {
        final checking = _CheckingGuard();
        await signInTo(checking);
        refuseOldTokens(refusal: refusal);

        final response = await Http.get('/plans');

        expect(response.statusCode, 200);
        expect(asked, [
          ('/plans', 'Bearer old-token'),
          ('/user', 'Bearer old-token'),
          ('/refresh', 'Bearer old-token'),
          ('/plans', 'Bearer rotated-token'),
        ]);
        expect(checking.checked, [null]);
        expect((guard.id(), guard.cachedToken), (1, 'rotated-token'));
      });
    }

    for (final bool direct in [true, false]) {
      test(
        'keeps the answer to a ${direct ? 'direct' : 'needed'} refresh whose '
        'request an interceptor reads the user before',
        () async {
          await signInTo(_RefreshingGuard());
          refuseOldTokens();
          final read = <Object?>[];
          hookInto('/refresh', () async {
            read.add(await Auth.refreshUser<_User>());
          });

          if (direct) {
            expect(await Auth.refreshToken(), isTrue);
          } else {
            expect((await Http.get('/plans')).statusCode, 200);
          }

          expect(read, [null]);
          expect((guard.id(), guard.cachedToken), (1, 'rotated-token'));
          expect(await Vault.get('auth_token'), 'rotated-token');
        },
      );
    }

    test('answers false to a refresh asked for inside the one that the '
        'refresh of a request waits for', () async {
      await signInTo(_RefreshingGuard());
      refuseOldTokens();
      final held = Completer<void>();
      final open = Completer<void>();
      final inner = <bool>[];
      hookInto('/refresh', () async {
        held.complete();
        await open.future;
        inner.add(await Auth.refreshToken());
      });

      final direct = guard.refreshToken();
      await held.future;
      final plans = Http.get('/plans');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      open.complete();

      const limit = Duration(seconds: 5);
      expect(await direct.timeout(limit), isTrue);
      expect((await plans.timeout(limit)).statusCode, 200);
      expect(inner, [false]);
      expect(asked.where((request) => request.$1 == '/refresh'), hasLength(1));
      expect((guard.id(), guard.cachedToken), (1, 'rotated-token'));
    });

    for (final (String name, Future<void> Function() work) in [
      ('a user sync', () => Auth.refreshUser<_User>()),
      ('a request', () => Http.get('/plans')),
      ('a request that refreshes first', () => Http.get('/hooked')),
    ]) {
      test('starts no second one under the session a refresh opened: '
          '$name', () async {
        final storing = _StoringGuard()..afterwards = work;
        await signInTo(storing);
        refuseOldTokens();
        hookInto('/hooked', () => Auth.refreshToken());

        final refreshed = await Auth.refreshToken().timeout(
          const Duration(seconds: 5),
        );

        expect(refreshed, isTrue);
        expect(storing.rotations, 1);
        expect((guard.id(), guard.cachedToken), (1, 'stored-1'));
      });
    }
  });

  test('a direct refresh shares the one of a request, for a guard that asks '
      'an endpoint of its own', () async {
    await signInTo(_OwnEndpointGuard());
    final gate = _GateInterceptor('/own-refresh', 0);
    final driver = DioNetworkDriver(baseUrl: panel.baseUrl)
      ..addInterceptor(gate)
      ..addInterceptor(AuthInterceptor());
    Magic.singleton('network', () => driver);
    final asked = <String>[];
    panel.answerWith = (path, _) {
      asked.add(path);

      // The server takes a refresh token once.
      final first = asked.where((path) => path == '/own-refresh').length == 1;

      return (path == '/own-refresh' && first ? 200 : 401, '{}');
    };

    final plans = Http.get('/plans');
    await gate.arrived.future;
    final direct = Auth.refreshToken();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    gate.open.complete();

    expect(await direct, isTrue);
    await plans;
    expect(asked.where((path) => path == '/own-refresh'), hasLength(1));
    expect((guard.id(), guard.cachedToken), (1, 'old-token'));
  });

  for (final bool good in [true, false]) {
    test('a request refused with no refresh token stored tries the token '
        'another tab stored, and ${good ? 'keeps' : 'ends'} the '
        'session', () async {
      await signInRefreshable();
      final other = _RefreshingGuard();
      await other.loadTokenToCache();
      final user = _User()..setRawAttributes({'id': 1}, sync: true);
      other.setUser(user);
      await other.login(<String, dynamic>{'token': 'newer-token'}, user);
      final asked = <(String, String?)>[];
      panel.answerWith = (path, authorization) {
        asked.add((path, authorization));

        return (
          good && authorization == 'Bearer newer-token' ? 200 : 401,
          '{}',
        );
      };

      final response = await Http.get('/plans');

      expect(asked, [
        ('/plans', 'Bearer old-token'),
        ('/plans', 'Bearer newer-token'),
      ]);
      expect(response.statusCode, good ? 200 : 401);
      expect(guard.check(), good);
      expect(guard.cachedToken, good ? 'newer-token' : isNull);
      expect(await Vault.get('auth_token'), good ? 'newer-token' : isNull);
    });
  }

  for (final bool good in [true, false]) {
    test('a user sync refused while a request of the session before it is '
        'retried refreshes once, and ${good ? 'stays' : 'signs'} '
        '${good ? 'signed in' : 'out when that is refused'}', () async {
      await signInRefreshable();
      var refreshes = 0;
      panel.answerWith = (path, authorization) {
        if (path == '/refresh') refreshes++;

        return switch ((path, authorization)) {
          ('/refresh', 'Bearer old-token') => (200, '{"token": "a2-token"}'),
          ('/refresh', 'Bearer b-token') when good => (
            200,
            '{"token": "b2-token", "refresh_token": "b2-refresh"}',
          ),
          ('/user', 'Bearer b2-token') => (200, '{"id": 2, "plan": "pro"}'),
          (_, 'Bearer a2-token') => (200, '{}'),
          _ => null,
        };
      };
      panel.holdWhen = (authorization) => authorization == 'Bearer a2-token';

      final plans = Http.get('/plans');
      await panel.heldArrived.future;
      await guard.login(<String, dynamic>{
        'token': 'b-token',
        'refresh_token': 'b-refresh',
      }, _User()..setRawAttributes({'id': 2}, sync: true));
      final user = await Auth.refreshUser<_User>();

      expect(user?.getAttribute('plan'), good ? 'pro' : isNull);
      expect(guard.check(), good);
      expect(guard.cachedToken, good ? 'b2-token' : isNull);
      expect(refreshes, 2);

      panel.release.complete();
      expect((await plans).statusCode, 401);
      expect(guard.check(), good);
    });
  }

  test('an upload retried after a refresh sends its body again', () async {
    // `Http.upload` posts a Dio `FormData`, which is single use: a second
    // `finalize()` throws, the retry's catch swallowed it, and the caller got
    // the 401 back for an upload the rotated token would have carried.
    Config.set('auth', <String, dynamic>{
      'defaults': <String, dynamic>{'guard': 'api'},
      'guards': <String, dynamic>{
        'api': <String, dynamic>{'driver': 'refreshing'},
      },
    });
    Auth.manager
      ..extend('refreshing', (_) => _RefreshingGuard())
      ..forgetGuards();
    guard = Auth.guard() as BaseGuard;
    await guard.login(<String, dynamic>{
      'token': 'old-token',
      'refresh_token': 'old-refresh',
    }, _User()..setRawAttributes({'id': 1}, sync: true));
    panel.answerWith = (path, authorization) => switch ((path, authorization)) {
      ('/refresh', _) => (200, '{"token": "rotated-token"}'),
      (_, 'Bearer rotated-token') => (200, '{}'),
      _ => null,
    };

    final response = await Http.upload(
      '/avatar',
      data: {'caption': 'hello'},
      files: {
        'avatar': MultipartFile.fromBytes(
          utf8.encode('avatar-bytes'),
          filename: 'a.png',
        ),
      },
    );

    expect(panel.presented, [
      'Bearer old-token',
      'Bearer old-token',
      'Bearer rotated-token',
    ]);
    expect(response.statusCode, 200);
    expect(panel.bodies.last, contains('avatar-bytes'));
    expect(panel.bodies.last, contains('hello'));
  });

  test(
    'a cold start whose token the sync itself refreshed signs the user in',
    () async {
      // No cached user, so `restore()` awaits the sync and its answer is the
      // only thing that can sign anyone in. The stored token has expired: the
      // interceptor refreshes it and retries, and the retried 200 arrives
      // under a token the sync was not sent with. Discarding it for that
      // reason left a valid rotated token with no user, and the app routed a
      // signed-in viewer to the login screen.
      final restoring = _RefreshingGuard();
      Config.set('auth', <String, dynamic>{
        'defaults': <String, dynamic>{'guard': 'api'},
        'guards': <String, dynamic>{
          'api': <String, dynamic>{'driver': 'refreshing'},
        },
      });
      Auth.manager
        ..extend('refreshing', (_) => restoring)
        ..forgetGuards();
      await Vault.put('auth_token', 'expired-token');
      await Vault.put('refresh_token', 'refresh-me');
      panel.answerWith = (path, authorization) =>
          switch ((path, authorization)) {
            ('/refresh', _) => (200, '{"token": "new-token"}'),
            ('/user', 'Bearer new-token') => (200, '{"id": 9}'),
            _ => null,
          };

      await restoring.restore();

      expect(panel.presented, [
        'Bearer expired-token',
        'Bearer expired-token',
        'Bearer new-token',
      ]);
      expect(restoring.cachedToken, 'new-token');
      expect(restoring.check(), isTrue);
      expect(restoring.id(), 9);
    },
  );

  test(
    'a retry keeps the refreshed token when a sign-in lands before it is sent',
    () async {
      // Dio runs the retry's interceptor chain on a later turn, and
      // `onRequest` used to write whatever token the guard held by then: a
      // sign-in landing in that turn sent account A's request, a write as
      // much as a read, under account B's token.
      final refreshing = _RefreshingGuard();
      Config.set('auth', <String, dynamic>{
        'defaults': <String, dynamic>{'guard': 'api'},
        'guards': <String, dynamic>{
          'api': <String, dynamic>{'driver': 'refreshing'},
        },
      });
      Auth.manager
        ..extend('refreshing', (_) => refreshing)
        ..forgetGuards();
      final gate = _GateInterceptor('/notifications', 1);
      final driver = DioNetworkDriver(baseUrl: panel.baseUrl)
        ..addInterceptor(gate)
        ..addInterceptor(AuthInterceptor());
      Magic.singleton('network', () => driver);
      await refreshing.login(<String, dynamic>{
        'token': 'a-token',
        'refresh_token': 'a-refresh',
      }, _User()..setRawAttributes({'id': 1}, sync: true));
      panel.answerWith = (path, authorization) =>
          switch ((path, authorization)) {
            ('/refresh', _) => (
              200,
              '{"token": "a2-token", "refresh_token": "a2-refresh"}',
            ),
            ('/notifications', 'Bearer a-token') => null,
            _ => (200, '{}'),
          };

      final inFlight = Http.post('/notifications', data: {'body': 'from A'});
      await gate.arrived.future;
      await refreshing.login(<String, dynamic>{
        'token': 'b-token',
        'refresh_token': 'b-refresh',
      }, _User()..setRawAttributes({'id': 2}, sync: true));
      gate.open.complete();
      final response = await inFlight;

      expect(panel.presented, isNot(contains('Bearer b-token')));
      expect(panel.presented.last, 'Bearer a2-token');
      expect(response.statusCode, 401);
      expect(refreshing.id(), 2);
      expect(refreshing.cachedToken, 'b-token');
    },
  );

  test(
    'a cold start whose refreshed token is refused too ends the session',
    () async {
      // The same refresh-and-retry, but the server refuses the refreshed
      // token as well (a suspended or unverified account answers 403). The
      // sync's refusal arrives under a token it was not sent with, and
      // reading that alone as "about the old token" left the viewer holding
      // a token the server had just refused. Re-checked once under the
      // current token, the refusal is a verdict and the session ends, as it
      // did in 0.0.17.
      final restoring = _RefreshingGuard();
      Config.set('auth', <String, dynamic>{
        'defaults': <String, dynamic>{'guard': 'api'},
        'guards': <String, dynamic>{
          'api': <String, dynamic>{'driver': 'refreshing'},
        },
      });
      Auth.manager
        ..extend('refreshing', (_) => restoring)
        ..forgetGuards();
      await Vault.put('auth_token', 'expired-token');
      await Vault.put('refresh_token', 'refresh-me');
      panel.answerWith = (path, authorization) =>
          switch ((path, authorization)) {
            ('/refresh', _) => (200, '{"token": "new-token"}'),
            ('/user', 'Bearer new-token') => (403, '{}'),
            _ => null,
          };

      await restoring.restore();

      expect(panel.presented, [
        'Bearer expired-token',
        'Bearer expired-token',
        'Bearer new-token',
        'Bearer new-token',
      ]);
      expect(restoring.check(), isFalse);
      expect(restoring.cachedToken, isNull);
      expect(await Vault.get('auth_token'), isNull);
    },
  );
}
