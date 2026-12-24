import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide EventDispatcher;
import 'package:magic/magic.dart';

import '_serial_holding_vault.dart';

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

class _RecordingListener<T extends MagicEvent> extends MagicListener<T> {
  final List<T> received = <T>[];

  @override
  Future<void> handle(T event) async => received.add(event);
}

void main() {
  late BearerTokenGuard guard;
  late SerialHoldingVault vault;
  late _RecordingListener<AuthLogin> logins;
  late _RecordingListener<AuthLogout> logouts;

  /// The user and the token at every notification since [signIn].
  late List<(String?, String?)> seen;

  Future<String?> cachedName() async {
    final cached = await Vault.get('auth_user');

    return cached == null ? null : jsonDecode(cached)['name'] as String?;
  }

  Future<void> signIn() async {
    await guard.login({'token': 'token-1'}, _user(1, 'First'));
    logins.received.clear();
    seen = [];
    guard.stateNotifier.addListener(
      () => seen.add((guard.user<_User>()?.name, guard.cachedToken)),
    );
  }

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    EventDispatcher.instance.clear();
    Log.fake();
    vault = SerialHoldingVault();
    Magic.app.setInstance('vault', vault);
    logins = _RecordingListener<AuthLogin>();
    logouts = _RecordingListener<AuthLogout>();
    EventDispatcher.instance.register(AuthLogin, [() => logins]);
    EventDispatcher.instance.register(AuthLogout, [() => logouts]);
    guard = _guard();
  });

  tearDown(() {
    EventDispatcher.instance.clear();
    Vault.unfake();
    Log.unfake();
    MagicApp.reset();
    Magic.flush();
  });

  group('a sign-in to another account', () {
    test('never holds the old user beside the new token', () async {
      await signIn();
      vault.holdPut = 'auth_token';

      final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Second'));

      // Already in the same turn.
      expect(guard.cachedToken, 'token-2');
      expect(guard.user<_User>(), isNull);
      expect(guard.check(), isFalse);
      expect(guard.id(), isNull);

      await vault.started.future;
      expect(guard.check(), isFalse);
      vault.release.complete();
      await signingIn;

      expect(guard.user<_User>()?.name, 'Second');
      expect(await cachedName(), 'Second');
    });

    test('shows nobody at every step until the new user is set', () async {
      await signIn();

      var signedIn = false;
      final read = <(String?, String?)>{};
      void readEveryMicrotask() {
        read.add((guard.user<_User>()?.name, guard.cachedToken));
        if (!signedIn) scheduleMicrotask(readEveryMicrotask);
      }

      final signingIn = guard
          .login({'token': 'token-2'}, _user(2, 'Second'))
          .whenComplete(() => signedIn = true);
      readEveryMicrotask();
      await signingIn;

      expect(read, {(null, 'token-2'), ('Second', 'token-2')});
    });

    test('notifies once, with the new user already held', () async {
      await signIn();

      await guard.login({'token': 'token-2'}, _user(2, 'Second'));

      expect(seen, [('Second', 'token-2')]);
    });

    test('is one AuthLogin and no AuthLogout', () async {
      await signIn();
      final second = _user(2, 'Second');

      await guard.login({'token': 'token-2'}, second);

      expect(logins.received.single.user, same(second));
      expect(logouts.received, isEmpty);
    });

    test('drops a held user without an id', () async {
      await guard.login({'token': 'token-1'}, _user(null, 'First'));
      vault.holdPut = 'auth_token';

      final signingIn = guard.login({'token': 'token-2'}, _user(null, 'Other'));
      expect(guard.check(), isFalse);

      vault.release.complete();
      await signingIn;
      expect(guard.user<_User>()?.name, 'Other');
    });
  });

  test('the same account signing in again keeps its user on screen', () async {
    await signIn();
    vault.holdPut = 'auth_token';

    final signingIn = guard.login({'token': 'token-2'}, _user('1', 'Again'));
    await vault.started.future;
    expect(guard.user<_User>()?.name, 'First');

    vault.release.complete();
    await signingIn;
    expect(seen, [('Again', 'token-2')]);
  });

  group('a sign-in that fails', () {
    test('brings the earlier session back whole', () async {
      await signIn();
      final first = guard.user<_User>();
      vault.refuseValue = 'token-2';

      await expectLater(
        guard.login({'token': 'token-2'}, _user(2, 'Second')),
        throwsStateError,
      );

      expect(guard.user<_User>(), same(first));
      expect(seen, [('First', 'token-1')]);
      expect(await Vault.get('auth_token'), 'token-1');
      expect(await cachedName(), 'First');
      expect(logins.received, isEmpty);
      expect(logouts.received, isEmpty);
    });

    test('lets a listener of the return use the session again', () async {
      await signIn();
      vault.refuseValue = 'token-2';
      late Future<bool> replacing;
      late final VoidCallback listener;
      listener = () {
        if (!guard.check()) return;

        guard.stateNotifier.removeListener(listener);
        replacing = guard.replaceUser(_user(1, 'Edited'));
      };
      guard.stateNotifier.addListener(listener);

      await expectLater(
        guard.login({'token': 'token-2'}, _user(2, 'Second')),
        throwsStateError,
      );

      expect(await replacing, isTrue);
      expect(guard.user<_User>()?.name, 'Edited');
    });

    test('leaves a user from before a restored token refused', () async {
      await signIn();
      // Another browser tab signed in; its account is not known here yet.
      await vault.put('auth_token', 'token-2');
      await guard.loadTokenToCache();
      vault.refuseValue = 'token-3';

      await expectLater(
        guard.login({'token': 'token-3'}, _user(3, 'Third')),
        throwsStateError,
      );

      expect(guard.user<_User>()?.name, 'First');
      expect(guard.cachedToken, 'token-2');
      expect(await guard.replaceUser(_user(1, 'After')), isFalse);
    });

    test('of the same account notifies nobody', () async {
      await signIn();
      vault.refuseValue = 'token-2';

      await expectLater(
        guard.login({'token': 'token-2'}, _user(1, 'Again')),
        throwsStateError,
      );

      expect(guard.user<_User>()?.name, 'First');
      expect(seen, isEmpty);
    });
  });

  group('two sign-ins at once', () {
    test('leave the later one', () async {
      await signIn();
      vault.holdPut = 'auth_token';

      final second = guard.login({'token': 'token-2'}, _user(2, 'Second'));
      final third = guard.login({'token': 'token-3'}, _user(3, 'Third'));
      vault.release.complete();
      await Future.wait([second, third]);

      expect(seen, [('Third', 'token-3')]);
      expect(logins.received.single.user.authIdentifier, 3);
      expect(await Vault.get('auth_token'), 'token-3');
      expect(await cachedName(), 'Third');
    });

    test('bring the first session back when the later one fails', () async {
      await signIn();
      vault
        ..holdPut = 'auth_token'
        ..refuseValue = 'token-3';

      final second = guard.login({'token': 'token-2'}, _user(2, 'Second'));
      final third = expectLater(
        guard.login({'token': 'token-3'}, _user(3, 'Third')),
        throwsStateError,
      );
      vault.release.complete();
      await Future.wait([second, third]);

      expect(seen, [('First', 'token-1')]);
      expect(await Vault.get('auth_token'), 'token-1');
    });
  });

  test('tokens cleared during it leave nobody to bring back', () async {
    await signIn();
    vault.holdPut = 'auth_token';

    final second = guard.login({'token': 'token-2'}, _user(2, 'Second'));
    final cleared = guard.clearTokens();
    vault.release.complete();
    await Future.wait([second, cleared]);
    vault.refuseValue = 'token-3';
    await expectLater(
      guard.login({'token': 'token-3'}, _user(3, 'Third')),
      throwsStateError,
    );

    expect(guard.user<_User>(), isNull);
    expect(guard.cachedToken, isNull);
  });

  group('tokens cleared during a sign-in to another account', () {
    test('notify once that nobody is held', () async {
      await signIn();
      vault.holdPut = 'auth_token';

      final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Second'));
      await vault.started.future;
      final cleared = guard.clearTokens();
      vault.release.complete();
      await Future.wait([signingIn, cleared]);

      expect(seen, [(null, null)]);
    });

    test('notify once too when a sign-out ends the rest', () async {
      await signIn();
      vault.holdPut = 'auth_token';

      final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Second'));
      await vault.started.future;
      final cleared = guard.clearTokens();
      final signingOut = guard.logout();
      vault.release.complete();
      await Future.wait([signingIn, cleared, signingOut]);

      expect(seen, [(null, null)]);
    });
  });

  group('a sign-in to another account begun while tokens are cleared', () {
    /// Clears the tokens and signs in as `token-2` before the first delete
    /// lands, then fails a sign-in as `token-3`.
    Future<void> signInWhileClearing({bool refused = false}) async {
      await signIn();
      vault.holdRemove = 'auth_token';
      final clearing = guard.clearTokens();
      await vault.started.future;
      if (refused) vault.refuseValue = 'token-2';
      final login = guard.login({'token': 'token-2'}, _user(2, 'Second'));
      final signingIn = refused ? expectLater(login, throwsStateError) : login;
      vault.release.complete();
      await Future.wait([clearing, signingIn]);
      expect(seen, [(null, null)]);

      vault.refuseValue = 'token-3';
      await expectLater(
        guard.login({'token': 'token-3'}, _user(3, 'Third')),
        throwsStateError,
      );
    }

    test('notifies once, and nobody comes back later', () async {
      await signInWhileClearing();

      expect(seen, [(null, null)]);
      expect(guard.check(), isFalse);
      expect(guard.cachedToken, isNull);
      expect(await Vault.get('auth_token'), isNull);
    });

    test('does so too when its write fails', () async {
      await signInWhileClearing(refused: true);

      expect(seen, [(null, null)]);
      expect(guard.check(), isFalse);
      expect(guard.cachedToken, isNull);
    });
  });

  test('a sign-out during it names the account it ended', () async {
    await signIn();
    vault.holdPut = 'auth_token';

    final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Second'));
    await vault.started.future;
    final signingOut = guard.logout();
    vault.release.complete();
    await Future.wait([signingIn, signingOut]);

    expect(logouts.received.single.user?.authIdentifier, 1);
    expect(guard.check(), isFalse);
    expect(await Vault.get('auth_token'), isNull);
    expect(await cachedName(), isNull);
  });

  test('a restore that is reading does not bring the old user back', () async {
    Http.fake((_) => Http.failure(MagicNetworkFailure.connection));
    await signIn();
    vault.holdPut = 'auth_token';

    final restoring = guard.restore();
    final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Second'));
    final again = guard.restore();
    vault.release.complete();
    await Future.wait([restoring, signingIn, again]);

    expect(seen.map((state) => state.$1), isNot(contains('First')));
    expect(guard.user<_User>()?.name, 'Second');
    expect(guard.cachedToken, 'token-2');
  });

  test('a token stored over it ends the session it came from', () async {
    await signIn();
    vault
      ..holdPut = 'auth_token'
      ..refuseValue = 'token-4';

    final signingIn = guard.login({'token': 'token-2'}, _user(2, 'Second'));
    final storing = guard.storeToken('token-3');
    vault.release.complete();
    await Future.wait([signingIn, storing]);
    await expectLater(
      guard.login({'token': 'token-4'}, _user(4, 'Fourth')),
      throwsStateError,
    );

    // The first account's user must not come back beside another's token.
    expect(guard.cachedToken, 'token-3');
    expect(guard.check(), isFalse);
  });

  test('a stored token alone leaves the held user', () async {
    await signIn();

    await guard.storeToken('token-2');

    expect(guard.user<_User>()?.name, 'First');
    expect(seen, isEmpty);
  });
}
