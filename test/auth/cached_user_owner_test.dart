import 'dart:async';
import 'dart:convert';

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

/// A guard that rotates its token at `/refresh`. Two of them over one vault
/// are two browser tabs; a new one is the next start.
class _Tab extends BaseGuard {
  _Tab({bool buildsUsers = true})
    : super(
        userEndpoint: '/user',
        refreshEndpoint: '/refresh',
        refreshTokenKey: 'refresh_token',
        userFactory: buildsUsers
            ? (data) => _User()..setRawAttributes(data, sync: true)
            : null,
      );

  @override
  Future<void> login(Map<String, dynamic> data, Authenticatable user) =>
      startSession(
        user,
        token: data['token'] as String?,
        refreshToken: data['refresh_token'] as String?,
      );
}

/// A [_Tab] that reads its cached user through [reading].
class _ReadingTab extends _Tab {
  Future<Authenticatable?> Function()? reading;

  @override
  Future<Authenticatable?> loadCachedUser() =>
      reading?.call() ?? super.loadCachedUser();
}

/// A [_Tab] that refreshes through an override with an await of its own.
class _WrappingTab extends _Tab {
  int refreshes = 0;

  @override
  Future<bool> refreshToken() async {
    refreshes++;
    await Future<void>.value();

    return super.refreshToken();
  }
}

/// A [_Tab] whose first refresh still has work to do after its answer.
class _LingeringTab extends _Tab {
  final Completer<void> lingering = Completer<void>();
  bool _lingered = false;

  @override
  Future<bool> refreshToken() async {
    final lingers = !_lingered;
    _lingered = true;
    final refreshed = await super.refreshToken();
    if (lingers) await lingering.future;

    return refreshed;
  }
}

/// A [SerialHoldingVault] that calls [onRemove] once a delete is issued.
class _WatchedVault extends SerialHoldingVault {
  void Function(String key)? onRemove;

  @override
  Future<void> remove(String key) {
    final removing = super.remove(key);
    onRemove?.call(key);

    return removing;
  }
}

/// A guard whose credential never reaches [BaseGuard].
class _CookieGuard extends BaseGuard {
  _CookieGuard()
    : super(userFactory: (data) => _User()..setRawAttributes(data, sync: true));

  @override
  Future<void> login(Map<String, dynamic> data, Authenticatable user) =>
      startSession(user);

  @override
  Future<void> restore() async {
    final cached = await loadCachedUser();
    if (cached != null) setUser(cached);
  }
}

/// A vault that loses its power: once [landing] is set, that many more writes
/// and deletes land and the rest are lost with the app that issued them.
class _Disk extends FakeVaultService {
  int? landing;
  String? refuseKey;

  /// The key whose reads fail, or null.
  String? refuseRead;
  final List<String> reads = <String>[];

  /// Runs once, between the next read of the refresh token and its answer.
  Future<void> Function()? onRefreshTokenRead;

  /// How many reads of the access token answer before one fails, or null.
  int? tokenReadsLeft;

  bool get _lands {
    final left = landing;
    if (left == null) return true;
    if (left == 0) return false;

    landing = left - 1;

    return true;
  }

  @override
  Future<String?> get(String key) async {
    reads.add(key);
    if (key == refuseRead) throw StateError('locked');
    final left = tokenReadsLeft;
    if (key == 'auth_token' && left != null) {
      tokenReadsLeft = left == 0 ? null : left - 1;
      if (left == 0) throw StateError('locked');
    }
    final value = await super.get(key);

    if (key == 'refresh_token') {
      final callback = onRefreshTokenRead;
      onRefreshTokenRead = null;
      await callback?.call();
    }

    return value;
  }

  @override
  Future<void> put(String key, String value) async {
    if (key == refuseKey) throw StateError('locked');
    if (_lands) await super.put(key, value);
  }

  @override
  Future<void> remove(String key) async {
    if (_lands) await super.remove(key);
  }
}

void main() {
  late _Disk disk;
  late int rotations;

  void offline() =>
      Http.fake((_) => Http.failure(MagicNetworkFailure.connection));

  /// A backend that rotates a token on request and answers [user] for `/user`.
  void online([Map<String, dynamic>? user]) =>
      Http.fake((MagicRequest request) {
        if (request.url == '/refresh') {
          rotations++;

          return Http.response({
            'token': 'rotated-$rotations',
            'refresh_token': 'refresh-$rotations',
          });
        }

        return user == null
            ? Http.failure(MagicNetworkFailure.connection)
            : Http.response(user);
      });

  Future<_Tab> signedIn(int id, String name, {String? token, _Tab? tab}) async {
    final guard = tab ?? _Tab();
    await guard.login({
      'token': token ?? 'token-$id',
      'refresh_token': 'refresh-of-$id',
    }, _user(id, name));

    return guard;
  }

  /// The next start, with nobody answering.
  Future<_Tab> restart() async {
    disk.landing = null;
    offline();
    final guard = _Tab();
    await guard.restore();

    return guard;
  }

  Future<String?> nameAfterRestart() async =>
      (await restart()).user<_User>()?.name;

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    EventDispatcher.instance.clear();
    Log.fake();
    rotations = 0;
    disk = _Disk();
    Magic.app.setInstance('vault', disk);
    BaseGuard.debugVaultIsShared = true;
    offline();
  });

  tearDown(() {
    BaseGuard.debugVaultIsShared = null;
    EventDispatcher.instance.clear();
    Vault.unfake();
    Log.unfake();
    MagicApp.reset();
    Magic.flush();
  });

  group('another account signed in in a second tab', () {
    test('a user replaced in the first tab is not restored', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');

      expect(await first.replaceUser(_user(1, 'Edited')), isTrue);

      final restarted = await restart();
      expect(restarted.cachedToken, 'token-2');
      expect(restarted.check(), isFalse);
    });

    test('a user refreshed in the first tab is not restored', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      online({'id': 1, 'name': 'Synced'});

      await first.refreshUser<_User>();

      expect((await restart()).check(), isFalse);
    });

    test('the sync after it brings the right user back for good', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      await first.replaceUser(_user(1, 'Edited'));
      online({'id': 2, 'name': 'Synced'});

      final restarted = _Tab();
      await restarted.restore();
      expect(restarted.user<_User>()?.name, 'Synced');

      expect(await nameAfterRestart(), 'Synced');
    });

    test('a restore offline holds nobody when the copy is ignored', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      await first.replaceUser(_user(1, 'Edited'));
      var notifications = 0;
      first.stateNotifier.addListener(() => notifications++);

      await first.restore();

      expect(first.cachedToken, 'token-2');
      expect(first.check(), isFalse);
      expect(notifications, 1);

      online({'id': 2, 'name': 'Synced'});
      expect((await first.refreshUser<_User>())?.name, 'Synced');
      expect(await first.replaceUser(_user(2, 'Edited')), isTrue);
    });
  });

  group('a refresh of a session another tab replaced', () {
    /// The first tab holds the second account, and so does the vault.
    Future<void> expectSecondEverywhere(_Tab first) async {
      await pumpEventQueue();
      expect(first.cachedToken, 'token-2');
      expect(first.user<_User>()?.name, 'Second');
      expect(await Vault.get('auth_token'), 'token-2');
      expect(await Vault.get('refresh_token'), 'refresh-of-2');
      expect(await nameAfterRestart(), 'Second');
    }

    test('does not run, and the stored session is restored', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      online();

      expect(await first.refreshToken(), isFalse);

      expect(rotations, 0);
      expect(await first.replaceUser(_user(1, 'Edited')), isFalse);
      await expectSecondEverywhere(first);
    });

    test('does not run when the sign-in lands as it starts', () async {
      final first = await signedIn(1, 'First');
      online();
      disk.onRefreshTokenRead = () => signedIn(2, 'Second');

      expect(await first.refreshToken(), isFalse);

      expect(rotations, 0);
      await expectSecondEverywhere(first);
    });

    test('leaves the sync of the stored session a refresh of its own, while '
        'the caller still runs', () async {
      final first = _LingeringTab();
      await signedIn(1, 'First', tab: first);
      await signedIn(2, 'Second');
      Http.fake((MagicRequest request) {
        if (request.url == '/refresh') {
          return Http.response({
            'token': 'rotated-2',
            'refresh_token': 'refresh-2',
          });
        }

        return first.cachedToken == 'rotated-2'
            ? Http.response({'id': 2, 'name': 'Synced'})
            : Http.response(null, 401);
      });

      final refreshing = first.refreshForRequest();
      await pumpEventQueue();

      expect(first.cachedToken, 'rotated-2');
      expect(first.user<_User>()?.name, 'Synced');
      first.lingering.complete();
      expect(await refreshing, isFalse);
    });

    test('drops a user sync sent before it', () async {
      final first = await signedIn(1, 'First');
      final answer = Completer<MagicResponse>();
      var syncs = 0;
      Http.fake((MagicRequest request) async {
        if (request.url == '/user' && syncs++ == 0) return answer.future;

        return Http.failure(MagicNetworkFailure.connection);
      });
      final syncing = first.refreshUser<_User>();
      await signedIn(2, 'Second');

      expect(await first.refreshToken(), isFalse);
      await pumpEventQueue();
      answer.complete(Http.response({'id': 1, 'name': 'Late'}));

      expect(await syncing, isNull);
      await expectSecondEverywhere(first);
    });

    test('stores nothing when the sign-in lands during its request', () async {
      // The answer carries no refresh token, so storing its access token would
      // leave it beside the refresh token of the other session.
      final first = await signedIn(1, 'First');
      final requested = Completer<void>();
      final answer = Completer<MagicResponse>();
      Http.fake((MagicRequest request) async {
        if (request.url != '/refresh') {
          return Http.failure(MagicNetworkFailure.connection);
        }
        requested.complete();

        return answer.future;
      });

      final refreshing = first.refreshToken();
      await requested.future;
      await signedIn(2, 'Second');
      answer.complete(Http.response({'token': 'rotated'}));

      expect(await refreshing, isFalse);
      await expectSecondEverywhere(first);
    });

    test('does not run twice either', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      online();

      final refreshed = await Future.wait([
        first.refreshToken(),
        first.refreshToken(),
      ]);

      expect(refreshed, [isFalse, isFalse]);
      expect(rotations, 0);
      await expectSecondEverywhere(first);
    });

    test('loses to a sign-out that begins as it ends', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      online();

      await first.refreshToken();
      await first.logout();
      await pumpEventQueue();

      expect(first.check(), isFalse);
      expect(first.cachedToken, isNull);
    });

    test('is tried again after the vault failed the restore', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      online();
      disk.tokenReadsLeft = 1;

      expect(await first.refreshToken(), isFalse);
      await pumpEventQueue();
      expect(first.cachedToken, 'token-1');
      expect(first.user<_User>()?.name, 'First');

      expect(await first.refreshToken(), isFalse);
      expect(rotations, 0);
      await expectSecondEverywhere(first);
    });
  });

  group('a refresh another tab makes too', () {
    late List<String> asked;

    /// A backend that takes each refresh token once. The answer to a good one
    /// waits for [answering], after the token has been spent.
    void spendingBackend({Future<void>? answering}) {
      var good = 'refresh-of-1';
      Http.fake((MagicRequest request) async {
        if (request.url != '/refresh') {
          return Http.failure(MagicNetworkFailure.connection);
        }

        final sent =
            (request.data as Map<String, dynamic>)['refresh_token'] as String;
        asked.add(sent);
        if (sent != good) return Http.response(null, 401);

        rotations++;
        good = 'refresh-$rotations';
        final answer = Http.response({
          'token': 'rotated-$rotations',
          'refresh_token': good,
        });
        await answering;

        return answer;
      });
    }

    /// Two tabs of one session.
    Future<(_Tab, _Tab)> twoTabs() async {
      final first = await signedIn(1, 'First');
      final second = await restart();

      return (first, second);
    }

    Future<void> expectOneRotation(List<_Tab> tabs) async {
      for (final tab in tabs) {
        expect(tab.cachedToken, 'rotated-1');
        expect(tab.user<_User>()?.name, 'First');
      }
      expect(rotations, 1);
      expect(await Vault.get('auth_token'), 'rotated-1');
      expect(await Vault.get('refresh_token'), 'refresh-1');
    }

    setUp(() => asked = []);

    testWidgets('leaves both signed in when the answer to the refused one '
        'comes first', (tester) async {
      final (first, second) = await twoTabs();
      final answering = Completer<void>();
      spendingBackend(answering: answering.future);
      var notifications = 0;
      first.stateNotifier.addListener(() => notifications++);
      second.stateNotifier.addListener(() => notifications++);

      final refreshing = first.refreshToken();
      final refused = second.refreshToken();
      await tester.pump(const Duration(milliseconds: 500));
      expect(asked, ['refresh-of-1', 'refresh-of-1']);
      expect(second.cachedToken, 'token-1');

      answering.complete();
      await tester.pump(const Duration(milliseconds: 500));

      expect(await refreshing, isTrue);
      expect(await refused, isTrue);
      await expectOneRotation([first, second]);
      expect(notifications, 0);
    });

    testWidgets('is taken over at once when it is stored', (tester) async {
      final (first, second) = await twoTabs();
      spendingBackend();
      disk.onRefreshTokenRead = first.refreshToken;

      // No time passes here, so a wait would leave this unanswered.
      bool? refreshed;
      unawaited(second.refreshToken().then((value) => refreshed = value));
      await tester.pump();

      expect(refreshed, isTrue);
      expect(asked, ['refresh-of-1', 'refresh-of-1']);
      await expectOneRotation([first, second]);
      expect(await second.refreshToken(), isTrue);
      expect(second.cachedToken, 'rotated-2');
    });

    testWidgets('is taken over when only its access token is stored yet', (
      tester,
    ) async {
      final (first, second) = await twoTabs();
      spendingBackend();
      disk.refuseKey = 'refresh_token';
      disk.onRefreshTokenRead = first.refreshToken;

      bool? refreshed;
      unawaited(second.refreshToken().then((value) => refreshed = value));
      await tester.pump();

      expect(refreshed, isTrue);
      expect(second.cachedToken, 'rotated-1');
      expect(second.id(), 1);
    });

    test('counts when only its refresh token was missing before', () async {
      final (first, second) = await twoTabs();
      spendingBackend();
      disk.refuseKey = 'refresh_token';
      await first.refreshToken();
      disk.refuseKey = null;
      offline();
      await second.restore();
      Http.fake((_) async {
        await Vault.put('refresh_token', 'refresh-1');

        return Http.response(null, 401);
      });

      expect(await second.refreshToken(), isTrue);
      expect(second.cachedToken, 'rotated-1');
    });

    testWidgets('in the same tab leaves it signed in', (tester) async {
      final tab = await signedIn(1, 'First');
      spendingBackend();

      final both = Future.wait([tab.refreshToken(), tab.refreshToken()]);
      await tester.pump(const Duration(seconds: 1));

      expect(await both, [isTrue, isTrue]);
      await expectOneRotation([tab]);
    });

    for (final (String name, _Tab Function() build) in [
      ('', _Tab.new),
      (' that overrides refreshToken()', _WrappingTab.new),
    ]) {
      testWidgets('in the same guard$name is one, however slow the answer', (
        tester,
      ) async {
        final tab = await signedIn(1, 'First', tab: build());
        final answering = Completer<void>();
        spendingBackend(answering: answering.future);

        // An application, the interceptor and a user sync, in either order.
        final all = Future.wait([
          tab.refreshToken(),
          tab.refreshForRequest(),
          tab.refreshForRequest(),
          tab.refreshToken(),
        ]);
        await tester.pump(const Duration(seconds: 5));
        answering.complete();
        await tester.pump();

        expect(await all, everyElement(isTrue));
        expect(asked, ['refresh-of-1']);
        await expectOneRotation([tab]);

        expect(await tab.refreshForRequest(), isTrue);
        expect(asked, ['refresh-of-1', 'refresh-1']);
      });
    }

    test('is shared by the callers of refreshForRequest() for a guard that '
        'overrides refreshToken()', () async {
      final tab = _WrappingTab();
      await signedIn(1, 'First', tab: tab);
      spendingBackend();

      await Future.wait([tab.refreshForRequest(), tab.refreshForRequest()]);

      expect(tab.refreshes, 1);
    });

    testWidgets('keeps the session through any number of rotations after a '
        'takeover', (tester) async {
      final (first, second) = await twoTabs();
      spendingBackend();
      disk.onRefreshTokenRead = first.refreshToken;
      expect(await second.refreshToken(), isTrue);
      expect(second.cachedToken, 'rotated-1');
      for (var i = 0; i < 9; i++) {
        expect(await first.refreshToken(), isTrue);
      }
      var notifications = 0;
      second.stateNotifier.addListener(() => notifications++);

      expect(await second.refreshToken(), isTrue);

      expect(second.cachedToken, 'rotated-11');
      expect(second.id(), 1);
      expect(notifications, 0);
    });

    testWidgets('counts only while the refused one runs: a token rotated '
        'before it began is held, and the answer is false', (tester) async {
      final (first, second) = await twoTabs();
      spendingBackend();
      await second.refreshToken();
      Http.fake((MagicRequest request) {
        asked.add(
          (request.data as Map<String, dynamic>)['refresh_token'] as String,
        );

        return Http.response(null, 401);
      });

      bool? refreshed;
      unawaited(first.refreshToken().then((value) => refreshed = value));
      await tester.pump(const Duration(seconds: 1));

      expect(refreshed, isFalse);
      expect(asked, ['refresh-of-1', 'refresh-1']);
      expect((first.cachedToken, first.id()), ('rotated-1', 1));
      expect(await Vault.get('auth_token'), 'rotated-1');
    });

    testWidgets('is not waited for where no other tab can be', (tester) async {
      BaseGuard.debugVaultIsShared = null;
      final tab = await signedIn(1, 'First');
      Http.fake((_) => Http.response(null, 401));

      bool? refreshed;
      unawaited(tab.refreshToken().then((value) => refreshed = value));
      await tester.pump();

      // A timer left behind fails the test as well.
      expect(refreshed, isFalse);
    });

    testWidgets('is not waited for when nobody answered: no session ends on '
        'that', (tester) async {
      final (_, second) = await twoTabs();
      offline();

      bool? refreshed;
      unawaited(second.refreshToken().then((value) => refreshed = value));
      await tester.pump();

      expect(refreshed, isFalse);
      expect((second.id(), second.cachedToken), (1, 'token-1'));
    });

    testWidgets('ends nothing by itself: a refused one that is still stored '
        'answers false after one wait', (tester) async {
      final (_, second) = await twoTabs();
      Http.fake((MagicRequest request) {
        asked.add(request.url);

        return Http.response(null, 401);
      });

      bool? refreshed;
      unawaited(second.refreshToken().then((value) => refreshed = value));
      await tester.pump(const Duration(milliseconds: 999));
      expect(refreshed, isNull);
      await tester.pump(const Duration(milliseconds: 1));

      expect(refreshed, isFalse);
      expect(asked, ['/refresh']);
      expect(second.cachedToken, 'token-1');
    });

    testWidgets('stands down for another session stored during the wait', (
      tester,
    ) async {
      final (_, second) = await twoTabs();
      Http.fake((_) => Http.response(null, 401));

      final refused = second.refreshToken();
      await tester.pump(const Duration(milliseconds: 500));
      offline();
      await signedIn(2, 'Second');
      await tester.pump(const Duration(milliseconds: 500));

      expect(await refused, isFalse);
      await tester.pump();
      expect(second.cachedToken, 'token-2');
      expect(second.user<_User>()?.name, 'Second');
    });

    testWidgets('answers false when that tab signs out during the wait', (
      tester,
    ) async {
      final (first, second) = await twoTabs();
      Http.fake((_) => Http.response(null, 401));

      final refused = second.refreshToken();
      await tester.pump(const Duration(milliseconds: 500));
      await first.logout();
      await tester.pump(const Duration(milliseconds: 500));

      expect(await refused, isFalse);
      expect(await Vault.get('auth_token'), isNull);
    });
  });

  group('a user sync refused during the refresh of an earlier session', () {
    late Completer<MagicResponse> earlier;
    late Completer<void> syncAnswer;
    late List<String> asked;
    late bool refreshTokenIsGood;
    late _Tab tab;
    late Future<bool> refreshing;

    /// The first account's refresh is in the air, the second has signed in
    /// over it, and the server takes only a rotated token.
    Future<void> signInDuringRefresh() async {
      // Here and not in setUp, which runs outside a widget test's fake time.
      earlier = Completer<MagicResponse>();
      syncAnswer = Completer<void>();
      tab = await signedIn(1, 'First');
      Http.fake((MagicRequest request) async {
        if (request.url == '/refresh') {
          final sent =
              (request.data as Map<String, dynamic>)['refresh_token'] as String;
          asked.add(sent);
          if (sent == 'refresh-of-1') return earlier.future;
          if (!refreshTokenIsGood) return Http.response(null, 401);

          return Http.response({
            'token': 'rotated-2',
            'refresh_token': 'refresh-2',
          });
        }

        asked.add('user of ${tab.cachedToken}');
        if (tab.cachedToken == 'rotated-2') {
          return Http.response({'id': 2, 'name': 'Synced'});
        }
        await syncAnswer.future;

        return Http.response(null, 401);
      });
      refreshing = tab.refreshForRequest();
      while (asked.isEmpty) {
        await Future<void>.value();
      }
      await signedIn(2, 'Second', tab: tab);
    }

    setUp(() {
      asked = [];
      refreshTokenIsGood = true;
    });

    test('refreshes once for its own session and is asked again', () async {
      await signInDuringRefresh();
      syncAnswer.complete();

      expect((await tab.refreshUser<_User>())?.name, 'Synced');

      expect(asked, [
        'refresh-of-1',
        'user of token-2',
        'refresh-of-2',
        'user of rotated-2',
      ]);
      earlier.complete(Http.response(null, 401));
      expect(await refreshing, isFalse);
      expect(tab.id(), 2);
      expect(await Vault.get('auth_token'), 'rotated-2');
      expect(await Vault.get('refresh_token'), 'refresh-2');
    });

    test('does so too when that refresh has ended by then', () async {
      // The interceptor handed the refusal back while it was still busy.
      await signInDuringRefresh();

      final syncing = tab.refreshUser<_User>();
      earlier.complete(Http.response(null, 401));
      await refreshing;
      syncAnswer.complete();

      expect((await syncing)?.name, 'Synced');
    });

    test('shares its refresh with a second sync', () async {
      await signInDuringRefresh();

      final both = Future.wait([
        tab.refreshUser<_User>(),
        tab.refreshUser<_User>(),
      ]);
      await pumpEventQueue();
      syncAnswer.complete();
      await both;

      expect(asked.where((entry) => entry == 'refresh-of-2'), hasLength(1));
      expect(tab.id(), 2);
    });

    test('refreshes nothing once the refresh of its own session was '
        'refused', () async {
      await signInDuringRefresh();
      refreshTokenIsGood = false;
      BaseGuard.debugVaultIsShared = null;

      final syncing = tab.refreshUser<_User>();
      // What the interceptor does with a refusal of the second session.
      if (!await tab.refreshForRequest()) await tab.logout();
      syncAnswer.complete();

      expect(await syncing, isNull);
      expect(asked.where((entry) => entry == 'refresh-of-2'), hasLength(1));
      expect(asked.where((entry) => entry.startsWith('user')), hasLength(1));
    });

    testWidgets('signs out when its own refresh token is refused', (
      tester,
    ) async {
      await signInDuringRefresh();
      refreshTokenIsGood = false;
      syncAnswer.complete();

      var ended = false;
      unawaited(tab.refreshUser<_User>().whenComplete(() => ended = true));
      await tester.pump();
      expect(ended, isFalse);
      await tester.pump(const Duration(seconds: 1));

      expect(ended, isTrue);
      expect(asked.where((entry) => entry == 'refresh-of-2'), hasLength(1));
      expect(tab.check(), isFalse);
      expect(await Vault.get('auth_token'), isNull);
      earlier.complete(Http.response(null, 401));
      expect(await refreshing, isFalse);
    });
  });

  group('a restore of a session another tab stored', () {
    late SerialHoldingVault vault;

    /// The user and the token at every notification since [watch].
    late List<(String?, String?)> seen;

    (String?, String?) pairOf(_Tab tab) =>
        (tab.user<_User>()?.name, tab.cachedToken);

    void watch(_Tab tab) {
      seen = [];
      tab.stateNotifier.addListener(() => seen.add(pairOf(tab)));
    }

    /// Every pair [tab] holds at any microtask of [work].
    Future<Set<(String?, String?)>> pairsDuring(
      _Tab tab,
      Future<void> Function() work,
    ) async {
      var done = false;
      final pairs = <(String?, String?)>{};
      void readEveryMicrotask() {
        pairs.add(pairOf(tab));
        if (!done) scheduleMicrotask(readEveryMicrotask);
      }

      final working = work().whenComplete(() => done = true);
      readEveryMicrotask();
      await working;

      return pairs..add(pairOf(tab));
    }

    setUp(() {
      vault = SerialHoldingVault();
      Magic.app.setInstance('vault', vault);
    });

    test('begun by a refresh holds nobody while it reads the user', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      online();
      watch(first);
      vault.holdGet = 'auth_user';

      expect(await first.refreshToken(), isFalse);
      await vault.started.future;
      expect(first.cachedToken, 'token-2');
      expect(first.id(), isNull);
      expect(first.check(), isFalse);
      expect(seen, isEmpty);

      vault.release.complete();
      await pumpEventQueue();
      expect(first.id(), 2);
      expect(seen, [('Second', 'token-2')]);
    });

    test('never holds the first user beside the second token', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');

      expect(await pairsDuring(first, first.restore), {
        ('First', 'token-1'),
        (null, 'token-2'),
        ('Second', 'token-2'),
      });
    });

    test('nor when it had found no token stored before', () async {
      final first = await signedIn(1, 'First');
      await Vault.delete('auth_token');
      await first.restore();
      expect(first.cachedToken, isNull);
      await signedIn(2, 'Second');

      expect(
        await pairsDuring(first, first.restore),
        isNot(contains(('First', 'token-2'))),
      );
      expect(first.id(), 2);
    });

    test('nor when the token had been loaded alone before', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      await first.loadTokenToCache();
      expect(pairOf(first), ('First', 'token-2'));
      vault.holdGet = 'auth_user';

      final restoring = first.restore();
      await vault.started.future;
      expect(pairOf(first), (null, 'token-2'));

      vault.release.complete();
      await restoring;
      expect(first.id(), 2);
    });

    test('notifies once when no user is cached for it', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      await Vault.delete('auth_user');
      watch(first);

      await first.restore();

      expect(first.check(), isFalse);
      expect(seen, [(null, 'token-2')]);
    });

    test('notifies once when two run at the same time', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      await Vault.delete('auth_user');
      watch(first);

      await Future.wait([first.restore(), first.restore()]);

      expect(seen, [(null, 'token-2')]);
    });

    group('overtaken while it reads the user', () {
      late _Tab first;
      late Future<void> restoring;

      setUp(() async {
        first = await signedIn(1, 'First');
        await signedIn(2, 'Second');
        watch(first);
        vault.holdGet = 'auth_user';
        restoring = first.restore();
        await vault.started.future;
      });

      test('by a sign-in notifies once, with its user', () async {
        final signingIn = signedIn(3, 'Third', tab: first);
        vault.release.complete();
        await Future.wait([restoring, signingIn]);

        expect(seen, [('Third', 'token-3')]);
      });

      test('by a sign-in that fails notifies that nobody is held', () async {
        vault.refuseValue = 'token-3';
        final signingIn = expectLater(
          signedIn(3, 'Third', tab: first),
          throwsStateError,
        );
        vault.release.complete();
        await Future.wait([restoring, signingIn]);

        expect(seen, [(null, 'token-2')]);
      });

      test('by a sign-out notifies once', () async {
        final signingOut = first.logout();
        vault.release.complete();
        await Future.wait([restoring, signingOut]);

        expect(seen, [(null, null)]);
      });

      test('by cleared tokens notifies once', () async {
        final clearing = first.clearTokens();
        vault.release.complete();
        await Future.wait([restoring, clearing]);

        expect(seen, [(null, null)]);
      });
    });

    group('whose own read of the user', () {
      late _ReadingTab first;
      late Completer<Authenticatable?> read;

      setUp(() async {
        first = _ReadingTab();
        await signedIn(1, 'First', tab: first);
        await signedIn(2, 'Second');
        read = Completer<Authenticatable?>();
        first.reading = () => read.future;
        watch(first);
      });

      test('is overtaken by a stored token notifies once', () async {
        final restoring = first.restore();
        await pumpEventQueue();
        expect(pairOf(first), (null, 'token-2'));

        await first.storeToken('token-3');
        read.complete(null);
        await restoring;

        expect(seen, [(null, 'token-3')]);
      });

      test('is overtaken by a user set beside a stored token notifies once, '
          'with that user', () async {
        final restoring = first.restore();
        await pumpEventQueue();

        final storing = first.storeToken('token-3');
        first.setUser(_user(3, 'Third'));
        await storing;
        read.complete(null);
        await restoring;

        expect(seen, [('Third', 'token-3')]);
      });

      test('is overtaken by a token loaded alone notifies once', () async {
        final restoring = first.restore();
        await pumpEventQueue();
        await signedIn(3, 'Third');

        await first.loadTokenToCache();
        read.complete(null);
        await restoring;

        expect(seen, [(null, 'token-3')]);
      });

      test('is not announced early by loading the same token', () async {
        final restoring = first.restore();
        await pumpEventQueue();

        await first.loadTokenToCache();
        expect(seen, isEmpty);
        read.complete(_user(2, 'Second'));
        await restoring;

        expect(seen, [('Second', 'token-2')]);
      });

      test('throws notifies once, and the error reaches the caller', () async {
        first.reading = () async => throw StateError('unreadable');

        await expectLater(first.restore(), throwsStateError);

        expect(seen, [(null, 'token-2')]);
      });

      test('throws after a sign-in began leaves the telling to it', () async {
        final restoring = expectLater(first.restore(), throwsStateError);
        await pumpEventQueue();
        final signingIn = signedIn(3, 'Third', tab: first);
        read.completeError(StateError('unreadable'));
        await Future.wait([restoring, signingIn]);

        expect(seen, [('Third', 'token-3')]);
      });

      test('is overtaken by a sign-out and a restore during it notifies '
          'once', () async {
        final restoring = first.restore();
        await pumpEventQueue();

        final signingOut = first.logout();
        final again = first.restore();
        read.complete(null);
        await Future.wait([restoring, signingOut, again]);

        expect(seen, [(null, null)]);
      });
    });

    test('notifies once when the token is gone before the user is '
        'known', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      // A copy of the first session, so the restore reads the record as well.
      await first.replaceUser(_user(1, 'Edited'));
      watch(first);
      vault.holdGet = 'auth_user';
      final restoring = first.restore();
      await vault.started.future;

      final deleting = Vault.delete('auth_token');
      final again = first.restore();
      vault.release.complete();
      await Future.wait([restoring, deleting, again]);

      expect(seen, [(null, null)]);
    });

    test('drops an unknown user when a refresh lands as it begins', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      await first.loadTokenToCache();
      await Vault.delete('auth_user');
      online();
      vault.holdPut = 'auth_user_tokens';
      final refreshing = first.refreshToken();
      await vault.started.future;

      final restoring = first.restore();
      offline();
      vault.release.complete();
      expect(await refreshing, isTrue);
      await restoring;

      expect(first.cachedToken, 'rotated-1');
      expect(first.check(), isFalse);
    });
  });

  group('a restore the vault fails', () {
    late _Tab first;
    late int notifications;

    setUp(() async {
      first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      notifications = 0;
      first.stateNotifier.addListener(() => notifications++);
    });

    test('at the cached user holds nobody until the sync', () async {
      disk.refuseRead = 'auth_user';

      await first.restore();
      expect(first.cachedToken, 'token-2');
      expect(first.check(), isFalse);
      expect(notifications, 1);

      online({'id': 2, 'name': 'Synced'});
      await first.restore();
      expect(first.user<_User>()?.name, 'Synced');
      expect(notifications, 2);
    });

    test('at the record of tokens leaves the held pair', () async {
      disk.refuseRead = 'auth_user_tokens';

      await expectLater(first.restore(), throwsStateError);
      expect(first.cachedToken, 'token-1');
      expect(first.id(), 1);
      expect(notifications, 0);

      disk.refuseRead = null;
      await first.restore();
      expect(first.id(), 2);
      expect(notifications, 1);
    });
  });

  test('a restore begun by a refresh, failing after another one had dropped '
      'the user, notifies that nobody is held', () async {
    final first = _ReadingTab();
    await signedIn(1, 'First', tab: first);
    await signedIn(2, 'Second');
    final read = Completer<Authenticatable?>();
    first.reading = () => read.future;
    final seen = <Object?>[];
    first.stateNotifier.addListener(() => seen.add(first.id()));
    final restoring = first.restore();
    await pumpEventQueue();
    await signedIn(3, 'Third');
    disk.tokenReadsLeft = 1;

    expect(await first.refreshToken(), isFalse);
    await pumpEventQueue();
    read.complete(_user(2, 'Second'));
    await restoring;

    expect(first.check(), isFalse);
    expect(seen, [null]);
  });

  group('a token another tab rotated', () {
    /// Rotate the stored token in a second tab, then restore [first] offline.
    Future<void> restoreRotated(_Tab first, {bool cached = true}) async {
      final second = await restart();
      online();
      expect(await second.refreshToken(), isTrue);
      if (!cached) await Vault.delete('auth_user');
      offline();

      await first.restore();
      expect(first.cachedToken, 'rotated-1');
    }

    test('keeps the user of a guard that builds none', () async {
      final first = await signedIn(1, 'First', tab: _Tab(buildsUsers: false));
      var notifications = 0;
      first.stateNotifier.addListener(() => notifications++);

      await restoreRotated(first);

      expect(first.id(), 1);
      expect(notifications, 0);
    });

    test('keeps the user offline when no copy is cached', () async {
      final first = await signedIn(1, 'First');
      var notifications = 0;
      first.stateNotifier.addListener(() => notifications++);

      await restoreRotated(first, cached: false);

      expect(first.id(), 1);
      expect(notifications, 0);
      expect(await first.replaceUser(_user(1, 'Edited')), isTrue);
    });

    test('does not make an earlier unknown user known', () async {
      final first = await signedIn(1, 'First');
      final second = await signedIn(2, 'Second');
      await first.loadTokenToCache();
      online();
      await second.refreshToken();
      await Vault.delete('auth_user');
      offline();

      await first.restore();

      expect(first.cachedToken, 'rotated-1');
      expect(first.check(), isFalse);
    });
  });

  group('a sign-in that fails before it writes its token', () {
    test('leaves the session another tab stored', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      disk.throwOnRemove(StateError('locked'));

      await expectLater(signedIn(3, 'Third', tab: first), throwsStateError);

      expect((first.cachedToken, first.id()), ('token-1', 1));
      expect(await Vault.get('auth_token'), 'token-2');
      expect(await Vault.get('refresh_token'), 'refresh-of-2');
    });

    test('does so too after an earlier one was put back', () async {
      final first = await signedIn(1, 'First');
      disk.refuseKey = 'auth_token';
      await expectLater(signedIn(2, 'Second', tab: first), throwsStateError);
      disk.refuseKey = null;
      await signedIn(1, 'First', tab: first);
      disk.refuseKey = 'refresh_token';
      await expectLater(signedIn(2, 'Second', tab: first), throwsStateError);
      expect(await Vault.get('auth_token'), 'token-1');
      disk.refuseKey = null;
      await signedIn(4, 'Fourth');
      disk.throwOnRemove(StateError('locked'));

      await expectLater(signedIn(3, 'Third', tab: first), throwsStateError);

      expect(await Vault.get('auth_token'), 'token-4');
    });

    test('does so too after a sign-out ended an earlier one', () async {
      final vault = SerialHoldingVault();
      Magic.app.setInstance('vault', vault);
      final first = await signedIn(1, 'First');
      vault.holdPut = 'auth_token';
      final second = signedIn(2, 'Second', tab: first);
      await vault.started.future;
      final signingOut = first.logout();
      vault.release.complete();
      await Future.wait([second, signingOut]);
      await signedIn(4, 'Fourth');
      vault.refuseRemove = 'refresh_token';

      await expectLater(signedIn(3, 'Third', tab: first), throwsStateError);

      expect(await Vault.get('auth_token'), 'token-4');
    });

    test('puts back what one it overtook had written over', () async {
      final vault = SerialHoldingVault();
      Magic.app.setInstance('vault', vault);
      final tab = await signedIn(1, 'First');
      vault.holdPut = 'auth_token';

      final second = signedIn(2, 'Second', tab: tab);
      await vault.started.future;
      vault.throwOnRemove(StateError('locked'));
      final third = expectLater(
        signedIn(3, 'Third', tab: tab),
        throwsStateError,
      );
      vault.release.complete();
      await Future.wait([second, third]);

      expect((tab.cachedToken, tab.id()), ('token-1', 1));
      expect(await Vault.get('auth_token'), 'token-1');
    });
  });

  group('a sign-in begun while the tokens are deleted, whose refresh token is '
      'refused,', () {
    late _WatchedVault vault;
    late _Tab tab;
    late List<(Object?, String?)> seen;

    setUp(() async {
      vault = _WatchedVault();
      Magic.app.setInstance('vault', vault);
      tab = await signedIn(1, 'First');
      seen = [];
      tab.stateNotifier.addListener(
        () => seen.add((tab.id(), tab.cachedToken)),
      );
      vault
        ..holdRemove = 'auth_token'
        ..refuseValue = 'refresh-of-2';
    });

    for (final (String name, Future<void> Function() end) in [
      ('a sign-out', () => tab.logout()),
      ('cleared tokens', () => tab.clearTokens()),
    ]) {
      test('leaves no access token behind: $name', () async {
        final ending = end();
        await vault.started.future;
        final signingIn = expectLater(
          signedIn(2, 'Second', tab: tab),
          throwsStateError,
        );
        vault.release.complete();
        await Future.wait([ending, signingIn]);

        expect((tab.id(), tab.cachedToken), (null, null));
        expect(seen, [(null, null)]);
        expect(await Vault.get('auth_token'), isNull);
        expect((await restart()).cachedToken, isNull);
      });
    }

    test('leaves the telling to a sign-in that begins as its token is '
        'deleted', () async {
      final ending = tab.clearTokens();
      await vault.started.future;
      late Future<_Tab> third;
      vault.onRemove = (key) {
        if (key != 'auth_token') return;

        vault.onRemove = null;
        third = signedIn(3, 'Third', tab: tab);
      };
      final signingIn = expectLater(
        signedIn(2, 'Second', tab: tab),
        throwsStateError,
      );
      vault.release.complete();
      await Future.wait([ending, signingIn]);
      await third;

      expect(seen, [(3, 'token-3')]);
      expect(await Vault.get('auth_token'), 'token-3');
    });

    test('leaves a token another tab stored before it wrote its '
        'own', () async {
      vault.refuseRemove = 'refresh_token';
      final ending = expectLater(tab.clearTokens(), throwsStateError);
      await vault.started.future;
      final storing = Vault.put('auth_token', 'token-4');
      final signingIn = expectLater(
        signedIn(2, 'Second', tab: tab),
        throwsStateError,
      );
      vault.release.complete();
      await Future.wait([ending, storing, signingIn]);

      expect(tab.cachedToken, isNull);
      expect(await Vault.get('auth_token'), 'token-4');
    });
  });

  test('a refresh during a sign-in in the same tab does not undo it', () async {
    final vault = SerialHoldingVault();
    Magic.app.setInstance('vault', vault);
    final tab = await signedIn(1, 'First');
    online();
    vault.holdRemove = 'refresh_token';

    final signingIn = signedIn(2, 'Second', tab: tab);
    await vault.started.future;
    final refreshing = tab.refreshToken();
    vault.release.complete();

    expect(await refreshing, isFalse);
    await signingIn;
    expect(tab.cachedToken, 'token-2');
    expect(tab.user<_User>()?.name, 'Second');
  });

  test('a refresh during a sign-out stores nothing after it', () async {
    final vault = SerialHoldingVault();
    Magic.app.setInstance('vault', vault);
    final tab = await signedIn(1, 'First');
    online();
    vault.holdRemove = 'auth_token';

    final signingOut = tab.logout();
    await vault.started.future;
    final refreshing = tab.refreshToken();
    vault.release.complete();

    expect(await refreshing, isFalse);
    await signingOut;
    expect(tab.cachedToken, isNull);
    expect(await Vault.get('auth_token'), isNull);
    expect(await Vault.get('refresh_token'), isNull);
  });

  test('a sign-in killed at any write never shows the first account', () async {
    for (var landing = 0; landing < 6; landing++) {
      await disk.flush();
      final tab = await signedIn(1, 'First');
      disk.landing = landing;
      await signedIn(2, 'Second', tab: tab);

      final restarted = await restart();

      final expected = switch (landing) {
        0 || 1 => ('token-1', 'First'),
        2 || 3 => ('token-2', null),
        _ => ('token-2', 'Second'),
      };
      expect(
        (restarted.cachedToken, restarted.user<_User>()?.name),
        expected,
        reason: '$landing writes landed',
      );
    }
  });

  test('the same account signing in again is restored at any write', () async {
    for (var landing = 0; landing < 8; landing++) {
      await disk.flush();
      final tab = await signedIn(1, 'First');
      disk.landing = landing;
      await signedIn(1, 'Again', tab: tab, token: 'token-new');

      expect(await nameAfterRestart(), anyOf('First', 'Again'));
    }
  });

  group('a rotated token', () {
    test('keeps the cached user after any number of rotations', () async {
      final tab = await signedIn(1, 'First');
      online();

      for (var i = 1; i <= 20; i++) {
        expect(await tab.refreshToken(), isTrue);
      }

      final restarted = await restart();
      expect(restarted.cachedToken, 'rotated-20');
      expect(restarted.user<_User>()?.name, 'First');
    });

    test('keeps the cached user across starts between rotations', () async {
      await signedIn(1, 'First');

      for (var i = 1; i <= 12; i++) {
        final tab = await restart();
        expect(tab.user<_User>()?.name, 'First', reason: 'start $i');
        online();
        await tab.refreshToken();
      }

      expect(await nameAfterRestart(), 'First');
    });

    test('keeps the cached user when killed at any write', () async {
      for (var landing = 0; landing < 5; landing++) {
        await disk.flush();
        final tab = await signedIn(1, 'First');
        online();
        disk.landing = landing;
        await tab.refreshToken();

        expect(
          await nameAfterRestart(),
          'First',
          reason: '$landing writes landed',
        );
      }
    });

    test('keeps a user cached in this tab afterwards', () async {
      final tab = await signedIn(1, 'First');
      online();
      await tab.refreshToken();

      expect(await tab.replaceUser(_user(1, 'Edited')), isTrue);

      expect(await nameAfterRestart(), 'Edited');
    });

    test('keeps a user cached by a tab still on an older token', () async {
      final first = await signedIn(1, 'First');
      final second = await restart();
      online();
      for (var i = 0; i < 12; i++) {
        await second.refreshToken();
      }
      expect(first.cachedToken, 'token-1');

      expect(await first.replaceUser(_user(1, 'Edited')), isTrue);

      expect(await nameAfterRestart(), 'Edited');
    });

    test('keeps the user when a tab on an older token rotates', () async {
      final first = await signedIn(1, 'First');
      final second = await restart();
      online();
      await second.refreshToken();
      await second.replaceUser(_user(1, 'Second tab'));

      await first.refreshToken();
      expect(await nameAfterRestart(), 'Second tab');

      expect(await first.replaceUser(_user(1, 'Edited')), isTrue);
      expect(await nameAfterRestart(), 'Edited');
    });

    test('keeps the user when two tabs rotate at once', () async {
      final first = await signedIn(1, 'First');
      final second = await restart();
      online();

      await Future.wait([first.refreshToken(), second.refreshToken()]);

      expect(await nameAfterRestart(), 'First');
    });

    test('is not taken for the token of the account before it', () async {
      final first = await signedIn(1, 'First');
      online();
      await first.refreshToken();
      final second = await signedIn(2, 'Second');
      online();
      await second.refreshToken();

      await first.replaceUser(_user(1, 'Edited'));

      expect((await restart()).check(), isFalse);
    });

    test('is stored although the vault refuses the record of it', () async {
      final tab = await signedIn(1, 'First');
      online();
      disk.refuseKey = 'auth_user_tokens';

      expect(await tab.refreshToken(), isTrue);
      expect(await Vault.get('auth_token'), 'rotated-1');

      // The next copy names the token held now.
      await tab.replaceUser(_user(1, 'Edited'));
      expect(await nameAfterRestart(), 'Edited');
    });

    test('leaves no record of a session a sign-out has ended', () async {
      final vault = SerialHoldingVault();
      Magic.app.setInstance('vault', vault);
      final tab = await signedIn(1, 'First');
      online();
      vault.holdGet = 'auth_user_tokens';

      final refreshing = tab.refreshToken();
      await vault.started.future;
      final signingOut = tab.logout();
      vault.release.complete();

      expect(await refreshing, isFalse);
      await signingOut;
      expect(await Vault.get('auth_user_tokens'), isNull);
    });

    group('while it is being recorded', () {
      late SerialHoldingVault vault;
      late _Tab tab;
      late Future<bool> refreshing;

      setUp(() async {
        vault = SerialHoldingVault();
        Magic.app.setInstance('vault', vault);
        tab = await signedIn(1, 'First');
        online();
        vault.holdPut = 'auth_user_tokens';
        refreshing = tab.refreshToken();
        await vault.started.future;
      });

      test('loses to a sign-out, which leaves nothing', () async {
        final signingOut = tab.logout();
        vault.release.complete();

        expect(await refreshing, isFalse);
        await signingOut;
        for (final key in ['auth_token', 'auth_user', 'auth_user_tokens']) {
          expect(await Vault.get(key), isNull, reason: key);
        }
      });

      test('loses to a sign-in to another account', () async {
        final signingIn = signedIn(2, 'Second', tab: tab);
        vault.release.complete();

        expect(await refreshing, isFalse);
        await signingIn;
        final restarted = await restart();
        expect(restarted.cachedToken, 'token-2');
        expect(restarted.user<_User>()?.name, 'Second');
      });

      test('is not undone by a restore', () async {
        final restoring = tab.restore();
        vault.release.complete();

        expect(await refreshing, isTrue);
        await restoring;
        expect(tab.cachedToken, 'rotated-1');
        expect(await nameAfterRestart(), 'First');
      });
    });
  });

  group('storeToken', () {
    test('as a rotation keeps the cached user, killed or not', () async {
      for (var landing = 0; landing < 5; landing++) {
        await disk.flush();
        final tab = await signedIn(1, 'First');
        disk.landing = landing;
        await tab.storeToken('token-new');

        expect(
          await nameAfterRestart(),
          'First',
          reason: '$landing writes landed',
        );
      }
    });

    for (final bool cacheFirst in [true, false]) {
      test('as a sign-in drops the first account '
          '(${cacheFirst ? 'cached' : 'set'} first)', () async {
        final first = await signedIn(1, 'First');
        final second = await restart();
        final user = _user(2, 'Second');
        await second.storeToken('token-2');
        if (cacheFirst) await second.cacheUser(user);
        second.setUser(user);
        if (!cacheFirst) await second.cacheUser(user);
        expect(await nameAfterRestart(), 'Second');

        await first.replaceUser(_user(1, 'Edited'));

        expect((await restart()).check(), isFalse);
      });
    }
  });

  group('the stored entry', () {
    test('of an earlier version is restored', () async {
      await Vault.put('auth_token', 'token-1');
      await Vault.put('auth_user', jsonEncode({'id': 1, 'name': 'Old'}));

      final tab = await restart();
      expect(tab.user<_User>()?.name, 'Old');

      online();
      await tab.refreshToken();
      expect(await nameAfterRestart(), 'Old');
    });

    test('of an earlier version leaves the next copy its session', () async {
      await Vault.put('auth_token', 'token-1');
      await Vault.put('refresh_token', 'refresh-of-1');
      await Vault.put('auth_user', jsonEncode({'id': 1, 'name': 'Old'}));
      final upgraded = await restart();
      online();
      await upgraded.refreshToken();

      // The first copy with a stamp is cached under the rotated token.
      final tab = await restart();
      online({'id': 1, 'name': 'Synced'});
      await tab.refreshUser<_User>();
      for (var i = 0; i < 8; i++) {
        expect(await tab.refreshToken(), isTrue);
      }

      expect(await nameAfterRestart(), 'Synced');
    });

    test('still reads as the user for an earlier version', () async {
      await signedIn(1, 'First');

      final stored = jsonDecode((await Vault.get('auth_user'))!);

      expect(stored, containsPair('id', 1));
      expect(stored, containsPair('name', 'First'));
    });

    test('holds no token, and the user holds nothing of it', () async {
      final tab = await signedIn(1, 'First');
      online();
      await tab.refreshToken();
      await tab.replaceUser(_user(1, 'First'));

      for (final key in ['auth_user', 'auth_user_tokens']) {
        final stored = await Vault.get(key);
        expect(stored, isNotNull);
        expect(stored, isNot(contains('token-1')));
        expect(stored, isNot(contains('rotated-1')));
      }
      expect((await restart()).user<_User>()?.toMap(), {
        'id': 1,
        'name': 'First',
      });
    });

    test('is gone with everything else after a sign-out', () async {
      final tab = await signedIn(1, 'First');
      online();
      await tab.refreshToken();

      await tab.logout();

      for (final key in [
        'auth_token',
        'refresh_token',
        'auth_user',
        'auth_user_tokens',
      ]) {
        expect(await Vault.get(key), isNull, reason: key);
      }
    });

    test('of a guard that holds no token is read as before', () async {
      await _CookieGuard().login({}, _user(1, 'First'));

      final restarted = _CookieGuard();
      await restarted.restore();

      expect(restarted.user<_User>()?.name, 'First');
    });

    test('is checked for a guard that reads it before its token', () async {
      final first = await signedIn(1, 'First');
      await signedIn(2, 'Second');
      expect((await _Tab().loadCachedUser() as _User?)?.name, 'Second');

      await first.replaceUser(_user(1, 'Edited'));

      expect(await _Tab().loadCachedUser(), isNull);
    });
  });

  test('a start reads the token and the user, and once more only after a '
      'rotation nobody has cached a user since', () async {
    await signedIn(1, 'First');
    Future<List<String>> readsOfAStart() async {
      disk.reads.clear();
      await restart();

      return [...disk.reads];
    }

    expect(await readsOfAStart(), ['auth_token', 'auth_user']);

    final tab = await restart();
    online();
    await tab.refreshToken();
    expect(await readsOfAStart(), [
      'auth_token',
      'auth_user',
      'auth_user_tokens',
    ]);

    await tab.replaceUser(_user(1, 'Edited'));
    expect(await readsOfAStart(), ['auth_token', 'auth_user']);
  });
}
