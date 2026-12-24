import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:leak_tracker_flutter_testing/leak_tracker_flutter_testing.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/_serial_holding_vault.dart';

class _ListenedController extends MagicController {}

class _User extends Model with Authenticatable {
  @override
  String get table => 'users';

  @override
  String get resource => 'users';

  @override
  List<String> get fillable => ['id'];

  static _User fromMap(Map<String, dynamic> map) =>
      _User()..setRawAttributes(map, sync: true);
}

void _expectReleased(ChangeNotifier notifier) {
  expect(
    () => ChangeNotifier.debugAssertNotDisposed(notifier),
    throwsFlutterError,
  );
}

/// Binds a real auth manager whose default guard is [guard].
void _bindGuard(BaseGuard guard) {
  Magic.singleton('auth', AuthManager.new);
  Config.set('auth', <String, dynamic>{
    'defaults': <String, dynamic>{'guard': 'api'},
    'guards': <String, dynamic>{
      'api': <String, dynamic>{'driver': 'held'},
    },
  });
  Auth.manager.extend('held', (_) => guard);
}

/// Drops the container as a teardown does, then binds what the next test's
/// setup would, for the work still in the air to land on.
void _tearDownContainer(SerialHoldingVault vault) {
  Magic.flush();
  Log.fake();
  Magic.app.setInstance('vault', vault);
}

void main() {
  // Enabled before the tests are declared, as a flutter_test_config.dart would:
  // the tracker reports the leaks it collected in a tearDownAll, so a
  // controller MagicTest.init() left undisposed fails this file.
  LeakTesting.enable();
  MagicTest.init();

  testWidgets('a registered controller a widget listened to does not leak', (
    tester,
  ) async {
    final controller = Magic.put(_ListenedController());

    // A ChangeNotifier reports its creation to the leak tracker on its first
    // listener, so the controller has to be listened to to be tracked.
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: controller,
        builder: (context, child) => const SizedBox(),
      ),
    );
  });

  group('MagicRouter', () {
    testWidgets('a router only reached for does not leak', (tester) async {
      MagicRouter.instance;
    });

    testWidgets('a router reset with its page still mounted does not leak', (
      tester,
    ) async {
      MagicRoute.page('/', () => const SizedBox());
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();

      MagicRouter.reset();

      // The page's middleware guard unsubscribes from the released notifier.
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  group('fake auth manager', () {
    testWidgets('is released by the teardown', (tester) async {
      Auth.fake();
    });

    testWidgets('is released when a second fake replaces it', (tester) async {
      Auth.fake();
      final first = Auth.stateNotifier;

      Auth.fake();

      _expectReleased(first);
    });

    testWidgets('is released by unfake', (tester) async {
      Auth.fake();
      final notifier = Auth.stateNotifier;

      Auth.unfake();

      _expectReleased(notifier);
    });

    testWidgets('lets an app with branches navigate after it was replaced', (
      tester,
    ) async {
      Auth.fake();
      MagicRoute.group(
        layoutId: 'shell',
        layout: (child) => child,
        branches: ['/', '/orders'],
        routes: () {
          MagicRoute.page('/', () => const Text('home'));
          MagicRoute.page('/orders', () => const Text('orders'));
        },
      );
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();

      Auth.fake(user: _User.fromMap({'id': 1}));
      MagicRoute.to('/orders');
      await tester.pumpAndSettle();
      expect(find.text('orders'), findsOneWidget);

      Auth.unfake();
      MagicRoute.to('/');
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);

      MagicRouter.reset();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('signs in quietly after it was released', (tester) async {
      Auth.fake();
      final guard = Auth.guard();
      Auth.unfake();

      await guard.login(const {'token': 'token'}, _User.fromMap({'id': 1}));

      expect(guard.id(), 1);
    });
  });

  group('real guard', () {
    testWidgets('is released by the teardown', (tester) async {
      Magic.singleton('auth', AuthManager.new);
      Auth.guard();
    });

    testWidgets('is released when the container is reset', (tester) async {
      Magic.singleton('auth', AuthManager.new);
      final guard = Auth.guard();
      final notifier = guard.stateNotifier;

      MagicApp.reset();

      _expectReleased(notifier);
      Magic.singleton('auth', AuthManager.new);
      expect(Auth.guard(), isNot(same(guard)));
    });

    testWidgets('is released when the manager forgets it', (tester) async {
      Magic.singleton('auth', AuthManager.new);
      final notifier = Auth.stateNotifier;

      Auth.manager.forgetGuards();

      _expectReleased(notifier);
    });

    testWidgets('is released when a listener of it forgets it', (tester) async {
      Magic.singleton('auth', AuthManager.new);
      final guard = Auth.guard();
      final notifier = guard.stateNotifier;
      notifier.addListener(Auth.manager.forgetGuards);

      guard.setUser(_User.fromMap({'id': 1}));

      expect(tester.takeException(), isNull);
      _expectReleased(notifier);
      expect(Auth.guard(), isNot(same(guard)));
    });

    testWidgets('survives a fake that comes and goes', (tester) async {
      Magic.singleton('auth', AuthManager.new);
      final guard = Auth.guard();

      Auth.fake();
      Auth.unfake();

      expect(Auth.guard(), same(guard));
      void listener() {}
      guard.stateNotifier
        ..addListener(listener)
        ..removeListener(listener);
    });

    testWidgets('lets a router that listens to it reset afterwards', (
      tester,
    ) async {
      Magic.singleton('auth', AuthManager.new);
      MagicRoute.page('/', () => const SizedBox());
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();
      final notifier = Auth.stateNotifier;

      Magic.flush();
      MagicRouter.reset();
      await tester.pumpWidget(const SizedBox());

      _expectReleased(notifier);
      expect(tester.takeException(), isNull);
    });
  });

  group('work still in the air when a real guard is released', () {
    late SerialHoldingVault vault;
    late BearerTokenGuard guard;

    setUp(() {
      vault = SerialHoldingVault();
      Magic.app.setInstance('vault', vault);
      Log.fake();
      guard = BearerTokenGuard(userFactory: _User.fromMap);
      _bindGuard(guard);
      Auth.guard();
    });

    test('a restore finishes', () async {
      await vault.put('auth_token', 'token');
      await vault.put('auth_user', '{"id": 1}');
      vault.holdGet = 'auth_user';
      Http.fake();

      final restore = guard.restore();
      await vault.started.future;
      _tearDownContainer(vault);
      Http.fake();
      vault.release.complete();
      await restore;

      expect(guard.id(), 1);
    });

    test('a sign-in finishes', () async {
      vault.holdPut = 'auth_token';

      final login = guard.login(const {
        'token': 'token',
      }, _User.fromMap({'id': 1}));
      await vault.started.future;
      _tearDownContainer(vault);
      vault.release.complete();
      await login;

      expect(guard.id(), 1);
    });

    test('a user sync applies its answer', () async {
      final answer = Completer<MagicResponse>();
      final sent = Completer<void>();
      Http.fake().stubUsing('*', (request) {
        sent.complete();

        return answer.future;
      });
      await guard.login(const {'token': 'token'}, _User.fromMap({'id': 1}));

      final refresh = guard.refreshUser<_User>();
      await sent.future;
      _tearDownContainer(vault);
      answer.complete(
        Http.response({
          'data': {'id': 1},
        }),
      );

      expect(await refresh, isNotNull);
    });
  });

  test('SessionScope lets go of a released guard', () async {
    Magic.app.setInstance('vault', SerialHoldingVault());
    Log.fake();
    Magic.singleton('auth', AuthManager.new);
    SessionScope.attach();

    Magic.flush();

    expect(SessionScope.isAttached, isFalse);
  });
}
