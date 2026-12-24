import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide EventDispatcher;
import 'package:magic/magic.dart';

class _User extends Model with Authenticatable {
  @override
  String get table => 'users';

  @override
  String get resource => 'users';

  String? get name => getAttribute('name') as String?;
}

_User _user(int id, String name) =>
    _User()..setRawAttributes({'id': id, 'name': name}, sync: true);

BearerTokenGuard _guard() => BearerTokenGuard(
  userEndpoint: '/user',
  userFactory: (data) => _User()..setRawAttributes(data, sync: true),
);

/// A guard that trades its refresh token at `/refresh`.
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

/// A guard written before `RefreshesUser` existed: [Guard] and nothing else.
class _OldGuard implements Guard {
  @override
  final ValueNotifier<int> stateNotifier = ValueNotifier<int>(0);

  @override
  Future<void> login(Map<String, dynamic> data, Authenticatable user) async {}

  @override
  Future<void> logout() async {}

  @override
  bool check() => false;

  @override
  bool get guest => true;

  @override
  T? user<T extends Model>() => null;

  @override
  dynamic id() => null;

  @override
  void setUser(Authenticatable user) {}

  @override
  Future<bool> hasToken() async => false;

  @override
  Future<String?> getToken() async => null;

  @override
  Future<bool> refreshToken() async => false;

  @override
  Future<void> restore() async {}
}

class _RecordingListener<T extends MagicEvent> extends MagicListener<T> {
  final List<T> received = <T>[];

  @override
  Future<void> handle(T event) async => received.add(event);
}

/// A vault whose write of [key] waits for [gate].
class _HeldWriteVault extends FakeVaultService {
  _HeldWriteVault(this.key, this.gate);

  final String key;
  final Completer<void> gate;

  /// Completes when the held write has started and is waiting.
  final Completer<void> started = Completer<void>();

  bool armed = false;

  /// What every delete waits for, or null.
  Future<void>? holdRemoves;

  @override
  Future<void> remove(String key) async {
    await holdRemoves;

    return super.remove(key);
  }

  @override
  Future<void> put(String key, String value) async {
    if (armed && key == this.key && !started.isCompleted) {
      started.complete();
      await gate.future;
    }

    return super.put(key, value);
  }
}

/// A driver that answers each GET when the test completes it, in any order.
class _ManualDriver extends FakeNetworkDriver {
  final List<Completer<MagicResponse>> requests = <Completer<MagicResponse>>[];

  @override
  Future<MagicResponse> get(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    final request = Completer<MagicResponse>();
    requests.add(request);

    return request.future;
  }

  void answer(int index, int id, String name) => requests[index].complete(
    MagicResponse(data: {'id': id, 'name': name}, statusCode: 200),
  );
}

enum _Role { member, owner }

class _RoleUser extends _User {
  @override
  Map<String, dynamic> get casts => const {
    'role': EnumCast(_Role.values),
    'roles': ListCast(EnumCast(_Role.values)),
  };
}

class _StrictUser extends _User {
  @override
  Map<String, dynamic> get casts => const {
    'role': EnumCast(_Role.values, strict: true),
  };
}

void main() {
  group('BaseGuard.cacheUser', () {
    setUp(() {
      MagicApp.reset();
      Magic.flush();
      Vault.fake();
    });

    tearDown(() {
      Vault.unfake();
      Log.unfake();
    });

    test('keeps a user whose model casts to an enum', () async {
      final log = Log.fake();
      final guard = BearerTokenGuard(
        userFactory: (data) => _RoleUser()..setRawAttributes(data, sync: true),
      );
      final user = _RoleUser()
        ..setRawAttributes({
          'id': 1,
          'role': 'owner',
          'roles': ['member', 'unheard-of'],
        });

      await guard.cacheUser(user);

      log.assertNothingLogged();
      expect(jsonDecode((await Vault.get('auth_user'))!), {
        'id': 1,
        'role': 'owner',
        'roles': ['member', 'unheard-of'],
      });
      final cached = await guard.loadCachedUser();
      expect(cached?.getAttribute('role'), _Role.owner);
    });

    test('a user that cannot be cached leaves no older one behind', () async {
      Log.fake();
      Http.fake((_) => Http.failure(MagicNetworkFailure.connection));
      await _guard().login({'token': 'token-1'}, _user(1, 'Before'));
      expect(await Vault.get('auth_user'), isNotNull);

      final unencodable = _StrictUser()
        ..setRawAttributes({'id': 2, 'role': 'unheard-of'});
      await _guard().login({'token': 'token-2'}, unencodable);

      // A cold start with nobody answering.
      final restarted = _guard();
      await restarted.restore();

      expect(restarted.cachedToken, 'token-2');
      expect(restarted.user<_User>()?.id, isNull);
      expect(await Vault.get('auth_user'), isNull);
    });

    test('a failed write keeps the older copy of the same user', () async {
      Log.fake();
      Http.fake((_) => Http.failure(MagicNetworkFailure.connection));
      Vault.fake({
        'auth_token': 'token-1',
        'auth_user': jsonEncode({'id': 1, 'name': 'Before'}),
      }).throwOnPut(StateError('locked'));

      await _guard().cacheUser(_user(1, 'After'));

      final restarted = _guard();
      await restarted.restore();
      expect(restarted.user<_User>()?.name, 'Before');
    });

    test('a failed write removes a copy that names no user', () async {
      Log.fake();
      for (final (String cached, _User user) in [
        ('not json', _user(1, 'After')),
        ('{"name":"Before"}', _User()..setRawAttributes({'name': 'After'})),
      ]) {
        Vault.fake({'auth_user': cached}).throwOnPut(StateError('locked'));

        await _guard().cacheUser(user);

        expect(await Vault.get('auth_user'), isNull, reason: cached);
      }
    });

    test('a vault that refuses the write and the removal is logged', () async {
      final log = Log.fake();
      Vault.fake()
        ..throwOnPut(StateError('locked'))
        ..throwOnRemove(StateError('locked'));

      await _guard().cacheUser(_user(1, 'Ada'));

      log.assertLoggedCount(2);
    });
  });

  late BearerTokenGuard guard;
  late int notifications;

  Future<String?> cachedName() async {
    final cached = await Vault.get('auth_user');

    return cached == null ? null : jsonDecode(cached)['name'] as String?;
  }

  /// Sign in as id 1, then count notifications from here on.
  Future<void> signIn() async {
    await guard.login({'token': 'token-1'}, _user(1, 'Before'));
    notifications = 0;
    guard.stateNotifier.addListener(() => notifications++);
  }

  _ManualDriver manualDriver() {
    final driver = _ManualDriver();
    Magic.app.setInstance('network', driver);

    return driver;
  }

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    EventDispatcher.instance.clear();
    Log.fake();
    Vault.fake();
    guard = _guard();
  });

  tearDown(() {
    EventDispatcher.instance.clear();
    Vault.unfake();
    Log.unfake();
    MagicApp.reset();
    Magic.flush();
  });

  group('BaseGuard.refreshUser', () {
    test('answers, sets and caches the new user, notifying once', () async {
      await signIn();
      final fake = Http.fake({
        'user': Http.response({
          'data': {'id': 1, 'name': 'After'},
        }),
      });

      final user = await guard.refreshUser<_User>();

      expect(user?.name, 'After');
      expect(guard.user<_User>(), same(user));
      expect(notifications, 1);
      expect(await cachedName(), 'After');
      expect(guard.cachedToken, 'token-1');
      fake.assertSentCount(1);
    });

    test('dispatches AuthRestored, saying whether the user changed', () async {
      final restored = _RecordingListener<AuthRestored>();
      EventDispatcher.instance.register(AuthRestored, [() => restored]);
      await signIn();
      Http.fake({
        'user': Http.response({'id': 1, 'name': 'After'}),
      });

      await guard.refreshUser<_User>();
      await guard.refreshUser<_User>();

      expect(restored.received.map((e) => e.changed), [true, false]);
      expect(restored.received.map((e) => e.refreshed), [true, true]);
    });

    test('is no refresh while the restore before it was not heard', () async {
      // The boot sync's answer is dropped for the newer one, so a listener
      // that prepares the app on a restore has only this event to do it on.
      final restored = _RecordingListener<AuthRestored>();
      EventDispatcher.instance.register(AuthRestored, [() => restored]);
      Vault.fake({
        'auth_token': 'token-1',
        'auth_user': jsonEncode({'id': 1, 'name': 'Cached'}),
      });
      final driver = manualDriver();
      await guard.restore();

      final refreshing = guard.refreshUser<_User>();
      driver.answer(1, 1, 'After');
      await refreshing;
      driver.answer(0, 1, 'Before');
      final again = guard.refreshUser<_User>();
      driver.answer(2, 1, 'Later');
      await again;

      expect(restored.received.map((e) => e.refreshed), [false, true]);
    });

    test('answers null when a listener replaced the user it applied', () async {
      await signIn();
      Http.fake({
        'user': Http.response({'id': 1, 'name': 'After'}),
      });
      void replace() {
        guard.stateNotifier.removeListener(replace);
        guard.setUser(_user(1, 'Edited'));
      }

      guard.stateNotifier.addListener(replace);

      expect(await guard.refreshUser<_User>(), isNull);
      expect(guard.user<_User>()?.name, 'Edited');
    });

    for (final (String reason, MagicResponse answer) in [
      ('nobody answers', Http.failure(MagicNetworkFailure.connection)),
      ('the server breaks', Http.response(null, 500)),
      ('the answer holds no user', Http.response({'ok': true})),
    ]) {
      test('leaves the user alone when $reason', () async {
        await signIn();
        final held = guard.user<_User>();
        Http.fake({'user': answer});

        expect(await guard.refreshUser<_User>(), isNull);

        expect(guard.user<_User>(), same(held));
        expect(notifications, 0);
        expect(await Vault.get('auth_token'), 'token-1');
      });
    }

    for (final int status in [401, 403]) {
      test('a $status about the token held ends the session', () async {
        await signIn();
        Http.fake({'user': Http.response(null, status)});

        expect(await guard.refreshUser<_User>(), isNull);

        expect(guard.check(), isFalse);
        expect(notifications, 1);
        expect(await Vault.get('auth_token'), isNull);
      });
    }

    test('a sign-out in the meantime stays signed out', () async {
      await signIn();
      final driver = manualDriver();

      final refreshing = guard.refreshUser<_User>();
      await guard.logout();
      driver.answer(0, 1, 'After');

      expect(await refreshing, isNull);
      expect(guard.check(), isFalse);
      expect(notifications, 1);
      expect(await cachedName(), isNull);
    });

    test('a sign-out while the user is being cached answers null', () async {
      final gate = Completer<void>();
      final vault = _HeldWriteVault('auth_user', gate);
      Magic.app.setInstance('vault', vault);
      await signIn();
      vault.armed = true;
      Http.fake({
        'user': Http.response({'id': 1, 'name': 'After'}),
      });

      final refreshing = guard.refreshUser<_User>();
      await vault.started.future;
      await guard.logout();
      gate.complete();

      expect(await refreshing, isNull);
      expect(guard.check(), isFalse);
      expect(await cachedName(), isNull);
    });

    test('one sent inside a sign-out leaves nobody signed in', () async {
      // The sign-out moved the epoch before this was sent, so only the user
      // being gone tells that it finished during the cache write.
      final gate = Completer<void>();
      final vault = _HeldWriteVault('auth_user', gate);
      Magic.app.setInstance('vault', vault);
      await signIn();
      vault.armed = true;
      final tokenDelete = Completer<void>();
      vault.holdRemoves = tokenDelete.future;
      Http.fake({
        'user': Http.response({'id': 1, 'name': 'After'}),
      });

      final signingOut = guard.logout();
      final refreshing = guard.refreshUser<_User>();
      await vault.started.future;
      tokenDelete.complete();
      await signingOut;
      gate.complete();

      expect(await refreshing, isNull);
      expect(guard.check(), isFalse);
      expect(await cachedName(), isNull);
    });

    test('a sign-in in the meantime keeps its own user', () async {
      await signIn();
      final driver = manualDriver();

      final refreshing = guard.refreshUser<_User>();
      await guard.login({'token': 'token-2'}, _user(2, 'Other'));
      driver.answer(0, 1, 'After');

      expect(await refreshing, isNull);
      expect(guard.user<_User>()?.name, 'Other');
      expect(await cachedName(), 'Other');
    });

    test('a user the app set in the meantime is kept', () async {
      await signIn();
      final driver = manualDriver();

      final refreshing = guard.refreshUser<_User>();
      guard.setUser(_user(1, 'Edited'));
      driver.answer(0, 1, 'After');

      expect(await refreshing, isNull);
      expect(guard.user<_User>()?.name, 'Edited');
    });

    test('is applied over an older sync that landed first', () async {
      // The boot sync is still in the air when a purchase lands and the app
      // asks again. The boot sync's answer predates the purchase, so it must
      // not be what drops the one that knows about it.
      Vault.fake({
        'auth_token': 'token-1',
        'auth_user': jsonEncode({'id': 1, 'name': 'Cached'}),
      });
      final driver = manualDriver();
      await guard.restore();

      final refreshing = guard.refreshUser<_User>();
      driver.answer(0, 1, 'Before the purchase');
      await Future<void>.delayed(Duration.zero);
      expect(guard.user<_User>()?.name, 'Before the purchase');
      driver.answer(1, 1, 'After the purchase');

      expect((await refreshing)?.name, 'After the purchase');
      expect(guard.user<_User>()?.name, 'After the purchase');
      expect(await cachedName(), 'After the purchase');
    });

    test('an older answer landing last is dropped', () async {
      await signIn();
      final driver = manualDriver();

      final older = guard.refreshUser<_User>();
      final newer = guard.refreshUser<_User>();
      driver.answer(1, 1, 'Newer');
      expect((await newer)?.name, 'Newer');
      driver.answer(0, 1, 'Older');

      expect(await older, isNull);
      expect(guard.user<_User>()?.name, 'Newer');
      expect(notifications, 1);
    });

    test('asks nothing when nobody is signed in', () async {
      final fake = Http.fake();

      expect(await guard.refreshUser<_User>(), isNull);

      fake.assertNothingSent();
      expect(guard.check(), isFalse);
    });

    test('asks nothing while a sign-in is storing its token', () async {
      final gate = Completer<void>();
      final vault = _HeldWriteVault('auth_token', gate);
      Magic.app.setInstance('vault', vault);
      await signIn();
      vault.armed = true;
      final fake = Http.fake();

      final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Other'));
      await vault.started.future;

      expect(await guard.refreshUser<_User>(), isNull);
      fake.assertNothingSent();

      gate.complete();
      await signingIn;
      expect(guard.user<_User>()?.name, 'Other');
    });
  });

  // Without an interceptor, so the sync reads the refusal by itself.
  group('BaseGuard.refreshUser refused, with a refresh of its own', () {
    final unreachable = Http.failure(MagicNetworkFailure.connection);
    final refused = Http.response(null, 401);
    late _RefreshingGuard tab;
    late List<String> asked;

    /// The answer to each refresh token, and to each access token of a sync.
    late Map<String, FutureOr<MagicResponse>> answers;

    Future<void> signInAs(int id) => tab.login({
      'token': 'token-$id',
      'refresh_token': 'refresh-$id',
    }, _user(id, 'User $id'));

    setUp(() async {
      asked = [];
      answers = {};
      tab = _RefreshingGuard();
      await signInAs(1);
      Http.fake((MagicRequest request) async {
        final sent = request.url == '/refresh'
            ? (request.data as Map<String, dynamic>)['refresh_token'] as String
            : tab.cachedToken!;
        asked.add(sent);

        return answers[sent] ?? refused;
      });
    });

    for (final (String reason, MagicResponse answer) in [
      ('nobody answers', unreachable),
      ('the server breaks on', Http.response(null, 503)),
    ]) {
      test('keeps the user when $reason that refresh', () async {
        answers['refresh-1'] = answer;

        expect(await tab.refreshUser<_User>(), isNull);

        expect(asked, ['token-1', 'refresh-1']);
        expect((tab.id(), tab.cachedToken), (1, 'token-1'));
        expect(await Vault.get('refresh_token'), 'refresh-1');
      });
    }

    test('ends the session when that refresh is refused', () async {
      expect(await tab.refreshUser<_User>(), isNull);

      expect(tab.check(), isFalse);
      expect(await Vault.get('auth_token'), isNull);
    });

    for (final int status in [401, 403]) {
      for (final bool kept in [true, false]) {
        test(
          'with a $status waits for the refresh in the air, and '
          '${kept ? 'stays when nobody answers it' : 'ends with it'}',
          () async {
            final answer = Completer<MagicResponse>();
            answers['token-1'] = Http.response(null, status);
            answers['refresh-1'] = answer.future;

            final refreshing = tab.refreshToken();
            final syncing = tab.refreshUser<_User>();
            await pumpEventQueue();
            answer.complete(kept ? unreachable : refused);

            expect(await refreshing, isFalse);
            expect(await syncing, isNull);
            expect(asked.where((sent) => sent == 'refresh-1'), hasLength(1));
            expect(tab.check(), kept);
            expect(await Vault.get('auth_token'), kept ? 'token-1' : isNull);
          },
        );
      }
    }

    test('with a 403 and no refresh ends the session', () async {
      answers['token-1'] = Http.response(null, 403);
      answers['refresh-1'] = unreachable;

      expect(await tab.refreshUser<_User>(), isNull);

      expect(asked, ['token-1']);
      expect(tab.check(), isFalse);
    });

    test('keeps the user when the token another tab rotated is refused too, '
        'and nobody answered the refresh', () async {
      final other = _RefreshingGuard();
      await other.loadTokenToCache();
      answers['refresh-1'] = Http.response({'token': 'rotated-1'});
      expect(await other.refreshToken(), isTrue);
      answers['refresh-1'] = unreachable;
      asked.clear();

      expect(await tab.refreshUser<_User>(), isNull);

      expect(asked, ['token-1', 'refresh-1', 'rotated-1']);
      expect((tab.id(), tab.cachedToken), (1, 'rotated-1'));
    });

    for (final bool firstRefused in [true, false]) {
      for (final bool firstEndsFirst in [true, false]) {
        test('reads the refresh of its own session, not the '
            '${firstRefused ? 'refused' : 'unanswered'} one of the session '
            'before, which ends '
            '${firstEndsFirst ? 'before' : 'after'} it', () async {
          final first = Completer<MagicResponse>();
          final second = Completer<MagicResponse>();
          answers['refresh-1'] = first.future;
          answers['refresh-2'] = second.future;

          final earlier = tab.refreshToken();
          await pumpEventQueue();
          await signInAs(2);
          final syncing = tab.refreshUser<_User>();
          await pumpEventQueue();
          expect(asked, ['refresh-1', 'token-2', 'refresh-2']);

          void endFirst() =>
              first.complete(firstRefused ? refused : unreachable);
          if (firstEndsFirst) endFirst();
          await pumpEventQueue();
          second.complete(firstRefused ? unreachable : refused);
          if (!firstEndsFirst) {
            await pumpEventQueue();
            endFirst();
          }

          expect(await syncing, isNull);
          expect(await earlier, isFalse);
          expect(tab.id(), firstRefused ? 2 : isNull);
          expect(
            await Vault.get('auth_token'),
            firstRefused ? 'token-2' : isNull,
          );
        });
      }
    }
  });

  group('Auth.refreshUser', () {
    setUp(() => Magic.singleton('auth', AuthManager.new));

    tearDown(() {
      Auth.manager.forgetGuards();
      Config.set('auth', <String, dynamic>{});
    });

    void useGuard(Guard built) {
      Config.set('auth', <String, dynamic>{
        'defaults': <String, dynamic>{'guard': 'api'},
        'guards': <String, dynamic>{
          'api': <String, dynamic>{'driver': 'under-test'},
        },
      });
      Auth.manager
        ..extend('under-test', (_) => built)
        ..forgetGuards();
    }

    test('asks the default guard', () async {
      useGuard(guard);
      await signIn();
      Http.fake({
        'user': Http.response({'id': 1, 'name': 'After'}),
      });

      expect((await Auth.refreshUser<_User>())?.name, 'After');
      expect(Auth.user<_User>()?.name, 'After');
    });

    test('names the contract a custom guard lacks', () async {
      useGuard(_OldGuard());

      await expectLater(
        Auth.refreshUser<_User>(),
        throwsA(
          isA<UnsupportedError>().having(
            (UnsupportedError error) => error.message,
            'message',
            allOf(contains('RefreshesUser'), contains('_OldGuard')),
          ),
        ),
      );
    });
  });

  group('Auth.fake()', () {
    test('confirms the user held, notifying once, unless scripted', () async {
      final held = _user(1, 'Before');
      Auth.fake(user: held);
      Auth.stateNotifier.addListener(() => notifications++);
      notifications = 0;

      expect(await Auth.refreshUser<_User>(), same(held));
      expect(notifications, 1);
    });

    test('answers what the test scripted', () async {
      final restored = _RecordingListener<AuthRestored>();
      EventDispatcher.instance.register(AuthRestored, [() => restored]);
      final fake = Auth.fake(user: _user(1, 'Before'))
        ..refreshUserUsing(() => _user(1, 'After'));

      expect((await Auth.refreshUser<_User>())?.name, 'After');
      expect(Auth.user<_User>()?.name, 'After');
      expect(restored.received.single.changed, isTrue);
      expect(restored.received.single.refreshed, isTrue);

      fake.refreshUserUsing(() => null);
      expect(await Auth.refreshUser<_User>(), isNull);
      expect(Auth.user<_User>()?.name, 'After');
    });

    test('records every call, one that applied nothing included', () async {
      final fake = Auth.fake(user: _user(1, 'Before'));
      expect(() => fake.assertUserRefreshCount(0), returnsNormally);

      await Auth.refreshUser<_User>();
      fake.refreshUserUsing(() => null);
      await Auth.refreshUser<_User>();

      expect(() => fake.assertUserRefreshCount(2), returnsNormally);
      expect(
        () => fake.assertUserRefreshCount(1),
        throwsA(
          isA<AssertionError>().having(
            (error) => error.message,
            'message',
            'Expected 1 user refresh(es) but found 2.',
          ),
        ),
      );

      fake.reset();
      expect(() => fake.assertUserRefreshCount(0), returnsNormally);
    });

    test('answers null for a guest, and forgets the script on reset', () async {
      final fake = Auth.fake()..refreshUserUsing(() => _user(1, 'After'));

      expect(await Auth.refreshUser<_User>(), isNull);
      expect(Auth.check(), isFalse);

      fake.reset();
      final held = _user(2, 'Held');
      await Auth.login({'token': 't'}, held);
      expect(await Auth.refreshUser<_User>(), same(held));
    });
  });
}
