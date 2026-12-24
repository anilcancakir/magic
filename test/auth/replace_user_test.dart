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

_User _user(Object? id, String name) =>
    _User()..setRawAttributes({'id': id, 'name': name}, sync: true);

BearerTokenGuard _guard() => BearerTokenGuard(
  userEndpoint: '/user',
  userFactory: (data) => _User()..setRawAttributes(data, sync: true),
);

/// A guard with the contracts that existed before `ReplacesUser`.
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

/// A vault whose operations land one at a time in the order they were issued,
/// as `MagicVaultService`'s do (the `_SerialHoldingVault` of
/// `auth_interceptor_test.dart`), and which holds the next write of [holdPut]
/// or the next delete of [holdRemove] until [release] completes.
class _SerialHoldingVault extends FakeVaultService {
  String? holdPut;
  String? holdRemove;

  /// The key whose next read answers late, with the value it read at once.
  String? holdGet;

  /// Completes when the held operation has started and is waiting.
  final Completer<void> started = Completer<void>();
  final Completer<void> release = Completer<void>();

  Future<void> _tail = Future<void>.value();

  @override
  Future<void> put(String key, String value) => _inOrder(() async {
    if (key == holdPut) await _hold();

    await super.put(key, value);
  });

  @override
  Future<String?> get(String key) => _inOrder(() async {
    final value = await super.get(key);
    if (key == holdGet) await _hold();

    return value;
  });

  @override
  Future<void> remove(String key) => _inOrder(() async {
    if (key == holdRemove) await _hold();

    await super.remove(key);
  });

  Future<void> _hold() {
    if (!started.isCompleted) started.complete();

    return release.future;
  }

  Future<T> _inOrder<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _) {});

    return result;
  }
}

/// A driver that answers each GET when the test completes it.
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

void main() {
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

  _SerialHoldingVault holdingVault() {
    final vault = _SerialHoldingVault();
    Magic.app.setInstance('vault', vault);

    return vault;
  }

  _ManualDriver manualDriver() {
    final driver = _ManualDriver();
    Magic.app.setInstance('network', driver);

    return driver;
  }

  /// Run [action] once, inside the next notification of the guard.
  void onNextNotification(void Function() action) {
    late final VoidCallback listener;
    listener = () {
      guard.stateNotifier.removeListener(listener);
      action();
    };
    guard.stateNotifier.addListener(listener);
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

  group('BaseGuard.replaceUser', () {
    test('puts the user in place, notifies once and caches it', () async {
      final restored = _RecordingListener<AuthRestored>();
      EventDispatcher.instance.register(AuthRestored, [() => restored]);
      await signIn();
      final answer = _user(1, 'After');

      expect(await guard.replaceUser(answer), isTrue);

      expect(guard.user<_User>(), same(answer));
      expect(notifications, 1);
      expect(restored.received, isEmpty);

      // A cold start with nobody answering.
      Http.fake((_) => Http.failure(MagicNetworkFailure.connection));
      final restarted = _guard();
      await restarted.restore();
      expect(restarted.user<_User>()?.name, 'After');
    });

    test('takes the same id in another type for the same account', () async {
      await signIn();

      expect(await guard.replaceUser(_user('1', 'After')), isTrue);
      expect(guard.user<_User>()?.name, 'After');
    });

    test('drops the answer for another account', () async {
      await signIn();
      final held = guard.user<_User>();

      expect(await guard.replaceUser(_user(2, 'Other')), isFalse);

      expect(guard.user<_User>(), same(held));
      expect(notifications, 0);
      expect(await cachedName(), 'Before');
    });

    test('drops the answer when nobody is signed in', () async {
      await signIn();
      await guard.logout();
      notifications = 0;

      expect(await guard.replaceUser(_user(1, 'After')), isFalse);

      expect(guard.check(), isFalse);
      expect(notifications, 0);
      expect(await cachedName(), isNull);
    });

    test('takes two users without an id for no known account', () async {
      await guard.login({'token': 'token-1'}, _user(null, 'Before'));

      expect(await guard.replaceUser(_user(null, 'After')), isFalse);
      expect(guard.user<_User>()?.name, 'Before');
    });

    test('drops the answer while a sign-in is storing its token', () async {
      final vault = holdingVault();
      await signIn();
      vault.holdPut = 'auth_token';

      final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Other'));
      await vault.started.future;

      expect(await guard.replaceUser(_user(1, 'After')), isFalse);
      expect(guard.user<_User>()?.name, 'Before');
      expect(notifications, 0);

      vault.release.complete();
      await signingIn;
      expect(guard.user<_User>()?.name, 'Other');
      expect(await cachedName(), 'Other');
    });

    test('drops the answer at every step of another sign-in', () async {
      await signIn();
      final seen = <String?>[];
      guard.stateNotifier.addListener(
        () => seen.add(guard.user<_User>()?.name),
      );

      var signedIn = false;
      final signingIn = guard
          .login({'token': 'token-2'}, _user(2, 'Other'))
          .whenComplete(() => signedIn = true);
      final answers = <Future<bool>>[];
      void answerEveryMicrotask() {
        if (signedIn) return;

        answers.add(guard.replaceUser(_user(1, 'After')));
        scheduleMicrotask(answerEveryMicrotask);
      }

      answerEveryMicrotask();
      await signingIn;

      expect(await Future.wait(answers), everyElement(isFalse));
      expect(seen, ['Other']);
      expect(await cachedName(), 'Other');
    });

    test('drops the answer while a token from outside is stored', () async {
      final vault = holdingVault();
      await signIn();
      vault.holdPut = 'auth_token';

      final storing = guard.storeToken('token-2');
      await vault.started.future;

      expect(await guard.replaceUser(_user(1, 'After')), isFalse);

      vault.release.complete();
      await storing;
      expect(await guard.replaceUser(_user(1, 'After')), isTrue);
    });

    test('works again after a sign-in that failed', () async {
      final vault = Vault.fake();
      await signIn();
      vault.throwOnPut(StateError('locked'));
      await expectLater(
        guard.login({'token': 'token-2'}, _user(2, 'Other')),
        throwsStateError,
      );

      expect(await guard.replaceUser(_user(1, 'After')), isTrue);
      expect(guard.user<_User>()?.name, 'After');
    });

    for (final String key in ['auth_token', 'auth_user']) {
      test('drops the answer while a sign-out is deleting $key', () async {
        final vault = holdingVault();
        await signIn();
        vault.holdRemove = key;

        final signingOut = guard.logout();
        await vault.started.future;
        final replacing = guard.replaceUser(_user(1, 'After'));
        expect(guard.user<_User>()?.name, 'Before');
        vault.release.complete();

        expect(await replacing, isFalse);
        await signingOut;
        expect(guard.check(), isFalse);
        expect(notifications, 1);
        expect(await cachedName(), isNull);
      });
    }

    test('works again after a sign-out that failed', () async {
      final vault = Vault.fake();
      await signIn();
      vault.throwOnRemove(StateError('locked'));
      await expectLater(guard.logout(), throwsStateError);
      vault.reset();

      await guard.login({'token': 'token-2'}, _user(1, 'Again'));

      expect(await guard.replaceUser(_user(1, 'After')), isTrue);
    });

    test(
      'a boot sync sent before it does not put the older user back',
      () async {
        Vault.fake({
          'auth_token': 'token-1',
          'auth_user': jsonEncode({'id': 1, 'name': 'Cached'}),
        });
        final driver = manualDriver();
        await guard.restore();

        expect(await guard.replaceUser(_user(1, 'After')), isTrue);
        driver.answer(0, 1, 'Before the write');
        await pumpEventQueue();

        expect(guard.user<_User>()?.name, 'After');
        expect(await cachedName(), 'After');
      },
    );

    test(
      'a refresh sent before it is dropped, one sent after is not',
      () async {
        await signIn();
        final driver = manualDriver();

        final older = guard.refreshUser<_User>();
        await guard.replaceUser(_user(1, 'After'));
        final newer = guard.refreshUser<_User>();
        driver.answer(0, 1, 'Before the write');

        expect(await older, isNull);
        expect(guard.user<_User>()?.name, 'After');

        driver.answer(1, 1, 'Later');
        expect((await newer)?.name, 'Later');
        expect(await cachedName(), 'Later');
      },
    );

    test('lands over a sync that is still caching the older user', () async {
      final vault = holdingVault();
      await signIn();
      vault.holdPut = 'auth_user';
      Http.fake({
        'user': Http.response({'id': 1, 'name': 'Older'}),
      });

      final refreshing = guard.refreshUser<_User>();
      await vault.started.future;
      final replacing = guard.replaceUser(_user(1, 'After'));
      vault.release.complete();

      expect(await replacing, isTrue);
      expect(await refreshing, isNull);
      expect(guard.user<_User>()?.name, 'After');
      expect(await cachedName(), 'After');
    });

    test(
      'a listener of a sync that replaces its user keeps the disk',
      () async {
        await signIn();
        Http.fake({
          'user': Http.response({'id': 1, 'name': 'Older'}),
        });
        late Future<bool> replacing;
        onNextNotification(
          () => replacing = guard.replaceUser(_user(1, 'After')),
        );

        await guard.refreshUser<_User>();

        expect(await replacing, isTrue);
        expect(guard.user<_User>()?.name, 'After');
        expect(await cachedName(), 'After');
      },
    );

    test('stays when a restore was reading the older copy', () async {
      final vault = holdingVault();
      final driver = manualDriver();
      await signIn();
      final after = guard.user<_User>()!;
      await guard.replaceUser(after);

      // The same object again, changed in place, as `fill()` leaves it.
      vault.holdGet = 'auth_user';
      final restoring = guard.restore();
      await vault.started.future;
      after.setRawAttributes({'id': 1, 'name': 'After'}, sync: true);
      final replacing = guard.replaceUser(after);
      vault.release.complete();

      expect(await replacing, isTrue);
      await restoring;
      expect(guard.user<_User>()?.name, 'After');
      expect(await cachedName(), 'After');
      expect(driver.requests, hasLength(1));
    });

    test(
      'drops the account before a restored token, reading the cache',
      () async {
        final vault = holdingVault();
        final driver = manualDriver();
        await signIn();
        // Another browser tab signed in as the second account.
        await vault.put('auth_token', 'token-2');
        await vault.put('auth_user', jsonEncode({'id': 2, 'name': 'Other'}));
        vault.holdGet = 'auth_user';

        final restoring = guard.restore();
        await vault.started.future;
        final replacing = guard.replaceUser(_user(1, 'After'));
        vault.release.complete();

        expect(await replacing, isFalse);
        await restoring;
        expect(guard.user<_User>()?.name, 'Other');
        expect(await cachedName(), 'Other');

        expect(await guard.replaceUser(_user(2, 'Edited')), isTrue);
        expect(driver.requests, hasLength(1));
      },
    );

    test(
      'drops the account before a restored token until one is known',
      () async {
        final driver = manualDriver();
        await signIn();
        await Vault.put('auth_token', 'token-2');
        await Vault.delete('auth_user');

        // Nobody answers: the token's account stays unknown.
        final offline = guard.restore();
        await pumpEventQueue();
        expect(await guard.replaceUser(_user(1, 'After')), isFalse);
        driver.requests.single.complete(
          Http.failure(MagicNetworkFailure.connection),
        );
        await offline;
        expect(await guard.replaceUser(_user(1, 'After')), isFalse);
        expect(await cachedName(), isNull);

        final refreshing = guard.refreshUser<_User>();
        driver.answer(1, 2, 'Other');
        await refreshing;
        expect(guard.user<_User>()?.name, 'Other');
        expect(await guard.replaceUser(_user(2, 'Edited')), isTrue);
      },
    );

    test('works again after a sign-out from a token not known yet', () async {
      manualDriver();
      await signIn();
      await Vault.put('auth_token', 'token-2');
      await guard.loadTokenToCache();
      expect(await guard.replaceUser(_user(1, 'After')), isFalse);

      await guard.logout();
      await guard.login({'token': 'token-3'}, _user(1, 'Again'));

      expect(await guard.replaceUser(_user(1, 'After')), isTrue);
    });

    test('answers false when another user was set during the write', () async {
      final vault = holdingVault();
      await signIn();
      vault.holdPut = 'auth_user';

      final replacing = guard.replaceUser(_user(1, 'After'));
      await vault.started.future;
      guard.setUser(_user(2, 'Other'));
      vault.release.complete();

      expect(await replacing, isFalse);
    });

    test('a sync it overtakes restores the newer user', () async {
      final restored = _RecordingListener<AuthRestored>();
      EventDispatcher.instance.register(AuthRestored, [() => restored]);
      final vault = holdingVault();
      await signIn();
      vault.holdPut = 'auth_user';
      // The sync confirms the held user; only the replacement changed it.
      Http.fake({
        'user': Http.response({'id': 1, 'name': 'Before'}),
      });
      final after = _user(1, 'After');

      final refreshing = guard.refreshUser<_User>();
      await vault.started.future;
      final replacing = guard.replaceUser(after);
      vault.release.complete();
      await Future.wait([refreshing, replacing]);

      expect(restored.received.single.user, same(after));
      expect(restored.received.single.changed, isTrue);
    });

    test('a sign-out during the cache write leaves nothing behind', () async {
      final vault = holdingVault();
      await signIn();
      vault.holdPut = 'auth_user';

      final replacing = guard.replaceUser(_user(1, 'After'));
      await vault.started.future;
      final signingOut = guard.logout();
      vault.release.complete();

      expect(await replacing, isFalse);
      await signingOut;
      expect(guard.check(), isFalse);
      expect(await cachedName(), isNull);
    });

    test('a sign-in during the cache write keeps its own user', () async {
      final vault = holdingVault();
      await signIn();
      vault.holdPut = 'auth_user';

      final replacing = guard.replaceUser(_user(1, 'After'));
      await vault.started.future;
      final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Other'));
      vault.release.complete();

      expect(await replacing, isFalse);
      await signingIn;
      expect(guard.user<_User>()?.name, 'Other');
      expect(await cachedName(), 'Other');
    });

    test('two close together leave the last one', () async {
      final vault = holdingVault();
      await signIn();
      vault.holdPut = 'auth_user';

      final first = guard.replaceUser(_user(1, 'First'));
      await vault.started.future;
      final last = guard.replaceUser(_user(1, 'Last'));
      vault.release.complete();

      expect(await Future.wait([first, last]), [true, true]);
      expect(guard.user<_User>()?.name, 'Last');
      expect(notifications, 2);
      expect(await cachedName(), 'Last');
    });

    test('one made by a listener of another leaves the last one', () async {
      await signIn();
      late Future<bool> last;
      onNextNotification(() => last = guard.replaceUser(_user(1, 'Last')));

      expect(await guard.replaceUser(_user(1, 'First')), isTrue);

      expect(await last, isTrue);
      expect(guard.user<_User>()?.name, 'Last');
      expect(await cachedName(), 'Last');
    });

    test('a failed cache write keeps the user and the older copy', () async {
      final log = Log.fake();
      final vault = Vault.fake();
      await signIn();
      vault.throwOnPut(StateError('locked'));

      expect(await guard.replaceUser(_user(1, 'After')), isTrue);

      expect(guard.user<_User>()?.name, 'After');
      expect(await cachedName(), 'Before');
      log.assertLogged(
        'warning',
        'Auth: Failed to cache user: Bad state: locked',
      );
    });

    test('leaves the sign-in that is caching its user its AuthLogin', () async {
      final logins = _RecordingListener<AuthLogin>();
      EventDispatcher.instance.register(AuthLogin, [() => logins]);
      final vault = holdingVault()..holdPut = 'auth_user';
      final answer = _user(1, 'After');

      final signingIn = guard.login({'token': 'token-1'}, _user(1, 'Before'));
      await vault.started.future;
      final replacing = guard.replaceUser(answer);
      vault.release.complete();
      await signingIn;

      expect(await replacing, isTrue);
      expect(logins.received.single.user, same(answer));
      expect(await cachedName(), 'After');
    });

    test(
      'a listener of a sign-in that replaces its user keeps the disk',
      () async {
        late Future<bool> replacing;
        onNextNotification(
          () => replacing = guard.replaceUser(_user(1, 'After')),
        );

        await guard.login({'token': 'token-1'}, _user(1, 'Before'));

        expect(await replacing, isTrue);
        expect(guard.user<_User>()?.name, 'After');
        expect(await cachedName(), 'After');
      },
    );
  });

  group('Auth.replaceUser', () {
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

      expect(await Auth.replaceUser(_user(1, 'After')), isTrue);
      expect(Auth.user<_User>()?.name, 'After');
    });

    test('names the contract a custom guard lacks', () async {
      useGuard(_OldGuard());

      await expectLater(
        Auth.replaceUser(_user(1, 'After')),
        throwsA(
          isA<UnsupportedError>().having(
            (UnsupportedError error) => error.message,
            'message',
            allOf(contains('ReplacesUser'), contains('_OldGuard')),
          ),
        ),
      );
    });
  });

  group('Auth.fake()', () {
    test(
      'puts the user in place, notifying once and dispatching nothing',
      () async {
        final restored = _RecordingListener<AuthRestored>();
        EventDispatcher.instance.register(AuthRestored, [() => restored]);
        Auth.fake(user: _user(1, 'Before'));
        final answer = _user('1', 'After');

        expect(await Auth.replaceUser(answer), isTrue);

        expect(Auth.user<_User>(), same(answer));
        expect(Auth.stateNotifier.value, 1);
        expect(restored.received, isEmpty);
      },
    );

    for (final (String reason, _User? held, _User answer) in [
      ('another account', _user(1, 'Held'), _user(2, 'Other')),
      ('nobody signed in', null, _user(1, 'After')),
      ('users without an id', _user(null, 'Held'), _user(null, 'After')),
    ]) {
      test('drops the answer for $reason', () async {
        Auth.fake(user: held);

        expect(await Auth.replaceUser(answer), isFalse);

        expect(Auth.user<_User>(), same(held));
        expect(Auth.stateNotifier.value, 0);
      });
    }
  });
}
