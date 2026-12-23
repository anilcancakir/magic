import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// `to(clearHistory: true)` opens a page from which `back()` cannot reach the
/// screens before it, as after a sign-out.
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
  });

  tearDown(MagicRouter.reset);

  /// Routes with two history entries behind `/account` once [pumpAtAccount]
  /// has run.
  void register({
    bool Function()? canDismiss,
    MagicMiddleware? goneMiddleware,
  }) {
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/account', () => const Text('account'));
    MagicRoute.page('/login', () => const Text('login'));
    MagicRoute.page('/next', () => const Text('next'));
    MagicRoute.page(
      '/gone',
      () => const Text('gone'),
    ).name('gone').middleware([?goneMiddleware]);
    MagicRoute.page('/detail/:id', (id) => Text('detail $id')).stacked();
    MagicRoute.page(
      '/account/sheet',
      () => const SizedBox(
        width: double.infinity,
        height: 200,
        child: Text('sheet'),
      ),
    ).overlay(base: '/account', canDismiss: canDismiss);
  }

  Future<void> open(WidgetTester tester, String path) async {
    MagicRoute.to(path);
    await tester.pumpAndSettle();
  }

  Future<void> pumpAtAccount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
    await open(tester, '/next');
    await open(tester, '/account');
    expect(MagicRouter.instance.historyDepth, 2);
  }

  Future<void> back(WidgetTester tester, {String? fallback}) async {
    MagicRoute.back(fallback: fallback);
    await tester.pumpAndSettle();
  }

  group('an applied navigation', () {
    testWidgets('leaves back() with nothing to return to', (tester) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();
      expect(find.text('gone'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
      await back(tester);

      expect(find.text('gone'), findsOneWidget);
    });

    testWidgets('leaves back() its fallback', (tester) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();
      await back(tester, fallback: '/login');

      expect(find.text('login'), findsOneWidget);
    });

    testWidgets('by name empties the history too', (tester) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.toNamed('gone', clearHistory: true);
      await tester.pumpAndSettle();
      await back(tester);

      expect(find.text('gone'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });

    testWidgets('to the page already showing empties the history', (
      tester,
    ) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/account', clearHistory: true);
      await tester.pumpAndSettle();
      expect(MagicRouter.instance.historyDepth, 0);
      await back(tester);

      expect(find.text('account'), findsOneWidget);
    });

    testWidgets('records from the new page on again', (tester) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();
      await open(tester, '/login');
      expect(MagicRouter.instance.historyDepth, 1);
      await back(tester);

      expect(find.text('gone'), findsOneWidget);
    });

    testWidgets('to the page already showing records it for the next one', (
      tester,
    ) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/account', clearHistory: true);
      await open(tester, '/login');
      await back(tester);

      expect(find.text('account'), findsOneWidget);
    });

    testWidgets('keeps the intended URL', (tester) async {
      register();
      await pumpAtAccount(tester);
      MagicRouter.instance.setIntendedUrl('/next');

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();

      expect(MagicRouter.instance.pullIntendedUrl(), '/next');
    });
  });

  group('a redirect on the way', () {
    testWidgets('does not bring the old location back', (tester) async {
      register(goneMiddleware: _RedirectTo('/login'));
      await pumpAtAccount(tester);

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();
      expect(find.text('login'), findsOneWidget);
      await back(tester);

      expect(find.text('login'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });

    testWidgets('to the page already showing empties the history', (
      tester,
    ) async {
      register(goneMiddleware: _RedirectTo('/account'));
      await pumpAtAccount(tester);

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();

      expect(find.text('account'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });
  });

  group('a deferred navigation', () {
    testWidgets('empties the history when it runs, not when it is asked for', (
      tester,
    ) async {
      register(canDismiss: () => true);
      await pumpAtAccount(tester);
      await open(tester, '/account/sheet');

      // A guarded page on top holds every navigation back for one event.
      MagicRoute.to('/gone', clearHistory: true);
      expect(MagicRouter.instance.historyDepth, 2);
      await tester.pumpAndSettle();
      expect(find.text('gone'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
      await back(tester);

      expect(find.text('gone'), findsOneWidget);
    });

    testWidgets('empties the history after the browser has answered', (
      tester,
    ) async {
      register();
      MagicRouter.instance.browserBack = (_) {};
      await pumpAtAccount(tester);
      final GoRouter router = MagicRouter.instance.routerConfig;
      final RouteInformation accountEntry = router.routeInformationParser
          .restoreRouteInformation(router.routerDelegate.currentConfiguration)!;
      await open(tester, '/detail/1');

      MagicRoute.back();
      MagicRoute.to('/gone', clearHistory: true);
      expect(MagicRouter.instance.historyDepth, 2);
      await router.routeInformationProvider.didPushRouteInformation(
        accountEntry,
      );
      await tester.pumpAndSettle();
      expect(find.text('gone'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
      await back(tester);

      expect(find.text('gone'), findsOneWidget);
    });
  });

  group('a navigation that is not applied keeps the history', () {
    testWidgets('when an exit guard refuses it', (tester) async {
      register(canDismiss: () => false);
      await pumpAtAccount(tester);
      await open(tester, '/account/sheet');

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();

      expect(find.text('sheet'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 2);
    });

    testWidgets('when no route matches', (tester) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/nowhere', clearHistory: true);
      await tester.pumpAndSettle();
      expect(find.text('account'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 2);
      await back(tester);

      expect(find.text('next'), findsOneWidget);
    });

    testWidgets('when a middleware throws', (tester) async {
      register(goneMiddleware: _Throws());
      await pumpAtAccount(tester);

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();

      expect(find.text('account'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 2);
    });

    testWidgets('when an exit guard throws', (tester) async {
      final List<Object> errors = [];
      var throws = false;
      register(
        canDismiss: () => throws ? throw StateError('guard failed') : true,
      );
      await pumpAtAccount(tester);
      await open(tester, '/account/sheet');

      // The Router leaves the guard's error to the zone the navigation runs
      // in. The open sheet polls its guard while it builds, so the guard
      // throws only for the navigation.
      runZonedGuarded(
        () => MagicRoute.to('/gone', clearHistory: true),
        (error, _) => errors.add(error),
      );
      throws = true;
      await tester.idle();
      throws = false;
      expect(errors, [isStateError]);
      await tester.pumpAndSettle();

      expect(find.text('sheet'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 2);
    });

    testWidgets('and a later one still empties it', (tester) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/nowhere', clearHistory: true);
      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();

      expect(find.text('gone'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });
  });

  group('two navigations in one frame', () {
    testWidgets('do not record the page before the clearing one', (
      tester,
    ) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/gone', clearHistory: true);
      MagicRoute.to('/next');
      await tester.pumpAndSettle();
      expect(find.text('next'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
      await back(tester, fallback: '/login');

      expect(find.text('login'), findsOneWidget);
    });

    testWidgets('do not record it when both were deferred', (tester) async {
      register(canDismiss: () => true);
      await pumpAtAccount(tester);
      await open(tester, '/account/sheet');

      MagicRoute.to('/gone', clearHistory: true);
      MagicRoute.to('/next');
      await tester.pumpAndSettle();

      expect(find.text('next'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });

    testWidgets('drop what the first one recorded', (tester) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/next');
      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();

      expect(find.text('gone'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });
  });

  testWidgets('a second navigation while no Router is mounted does not record '
      'the page before the clearing one', (tester) async {
    register();
    await pumpAtAccount(tester);
    await tester.pumpWidget(const MaterialApp(home: Text('locked')));

    MagicRoute.to('/gone', clearHistory: true);
    MagicRoute.to('/next');
    expect(MagicRouter.instance.historyDepth, 0);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
    expect(find.text('next'), findsOneWidget);
    await back(tester, fallback: '/login');

    expect(find.text('login'), findsOneWidget);
  });

  testWidgets(
    'no matching route keeps the history while no Router is mounted',
    (tester) async {
      register();
      await pumpAtAccount(tester);
      await tester.pumpWidget(const MaterialApp(home: Text('locked')));

      MagicRoute.to('/nowhere', clearHistory: true);
      expect(MagicRouter.instance.historyDepth, 2);
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();
      expect(find.text('account'), findsOneWidget);
      await back(tester);

      expect(find.text('next'), findsOneWidget);
    },
  );

  group('a stacked target', () {
    testWidgets('is pushed, and back() pops to the page beneath it only', (
      tester,
    ) async {
      register();
      await pumpAtAccount(tester);

      MagicRoute.to('/detail/1', clearHistory: true);
      await tester.pumpAndSettle();
      expect(find.text('detail 1'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);

      await back(tester);
      expect(find.text('account'), findsOneWidget);
      await back(tester);
      expect(find.text('account'), findsOneWidget);
    });

    testWidgets('already showing empties the history', (tester) async {
      register();
      await pumpAtAccount(tester);
      await open(tester, '/detail/1');

      MagicRoute.to('/detail/1', clearHistory: true);
      await tester.pumpAndSettle();

      expect(find.text('detail 1'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });
  });

  testWidgets('without the flag back() returns to the page before', (
    tester,
  ) async {
    register();
    await pumpAtAccount(tester);

    await open(tester, '/gone');
    expect(MagicRouter.instance.historyDepth, 3);
    await back(tester);

    expect(find.text('account'), findsOneWidget);
  });
}

/// Fails every visit.
class _Throws extends MagicMiddleware {
  @override
  String? redirectTarget(String location) => throw StateError('no session');
}

/// Sends every visit to [target].
class _RedirectTo extends MagicMiddleware {
  _RedirectTo(this.target);

  final String target;

  @override
  String? redirectTarget(String location) => target;
}
