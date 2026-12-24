import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

/// Sends everyone from the page it guards to `/login`, and notes what was on
/// top when it was asked.
class _Closed extends MagicMiddleware {
  static final List<String?> seen = <String?>[];

  @override
  String? redirectTarget(String location) {
    seen.add(MagicRoute.topLocation);

    return '/login';
  }

  @override
  Future<void> handle(void Function() next) async => next();
}

void main() {
  MagicTest.init();

  setUp(() {
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
    _Closed.seen.clear();
    Kernel.register('closed', () => _Closed());
  });

  /// Two pages in a layout, one of them stacked, and pages outside it.
  void register() {
    MagicRoute.group(
      layoutId: 'app',
      layout: (Widget child) => Column(
        children: [
          const Text('layout'),
          Expanded(child: child),
        ],
      ),
      routes: () {
        MagicRoute.page('/a', () => const Text('a'));
        MagicRoute.page('/a/:id', (String id) => Text('a $id')).stacked();
      },
    );
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/b', () => const Text('b'));
    MagicRoute.page('/c', () => const Text('c'));
    MagicRoute.page('/login', () => const Text('login'));
    MagicRoute.page(
      '/closed',
      () => const Text('closed'),
    ).middleware(['closed']);
    MagicRoute.page('/items/:name', (String name) => Text('item $name'));
    MagicRoute.page(
      '/guarded',
      () => const Text('guarded'),
    ).overlay(base: '/a', canDismiss: () => true);
    MagicRoute.page('/sheet', () => const Text('sheet')).overlay(base: '/a');
  }

  Future<void> mount(WidgetTester tester, String location) async {
    register();
    MagicRouter.instance.setInitialLocation(location);
    await tester.pumpWidget(
      WindTheme(
        data: WindThemeData(),
        child: MaterialApp.router(
          routerConfig: MagicRouter.instance.routerConfig,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('before a page is open', () {
    test('it is null and builds no router', () {
      register();

      expect(MagicRoute.topLocation, isNull);
      expect(MagicRoute.isBuilt, isFalse);
    });

    testWidgets('it is null until the app has mounted, also after to()', (
      tester,
    ) async {
      register();
      final GoRouter router = MagicRouter.instance.routerConfig;
      expect(MagicRoute.topLocation, isNull);

      MagicRoute.to('/b');
      expect(MagicRoute.topLocation, isNull);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      expect(MagicRoute.topLocation, '/b');
      await tester.pumpAndSettle();
    });
  });

  group('right after a navigation, before the next frame', () {
    testWidgets('a page pushed over a layout, and back', (tester) async {
      await mount(tester, '/a');

      MagicRoute.push('/b');
      expect(MagicRoute.topLocation, '/b');
      expect(MagicRouter.instance.topLocation, '/b');
      expect(MagicRouter.instance.currentLocation, '/a');
      await tester.pumpAndSettle();
      expect(MagicRoute.topLocation, '/b');

      MagicRoute.back();
      expect(MagicRoute.topLocation, '/a');
      await tester.pumpAndSettle();
      expect(MagicRoute.topLocation, '/a');
    });

    testWidgets('a stacked page inside the layout', (tester) async {
      await mount(tester, '/a');

      MagicRoute.to('/a/7', query: {'tab': 'log'});
      expect(MagicRoute.topLocation, '/a/7?tab=log');
      await tester.pumpAndSettle();
      MagicRoute.push('/b');
      expect(MagicRoute.topLocation, '/b');
      await tester.pumpAndSettle();
      expect(MagicRoute.topLocation, '/b');

      MagicRoute.back();
      expect(MagicRoute.topLocation, '/a/7?tab=log');
      await tester.pumpAndSettle();
      MagicRoute.back();
      expect(MagicRoute.topLocation, '/a');
    });

    testWidgets('to(), replace() and the back() that follows the history', (
      tester,
    ) async {
      await mount(tester, '/');

      MagicRoute.to('/b');
      expect(MagicRoute.topLocation, '/b');
      await tester.pumpAndSettle();

      MagicRoute.replace('/c');
      expect(MagicRoute.topLocation, '/c');
      await tester.pumpAndSettle();

      MagicRoute.back();
      expect(MagicRoute.topLocation, '/');
    });

    testWidgets('replace() of a pushed page', (tester) async {
      await mount(tester, '/a');
      MagicRoute.push('/b');
      await tester.pumpAndSettle();

      MagicRoute.replace('/c');
      expect(MagicRoute.topLocation, '/c');
      await tester.pumpAndSettle();
      MagicRoute.back();
      expect(MagicRoute.topLocation, '/a');
    });

    testWidgets('the system back', (tester) async {
      await mount(tester, '/a');
      MagicRoute.push('/b');
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();

      expect(MagicRoute.topLocation, '/a');
    });

    testWidgets('two pushes in one frame, and a back() that closes the last', (
      tester,
    ) async {
      await mount(tester, '/a');

      MagicRoute.push('/b');
      MagicRoute.push('/c');
      expect(MagicRoute.topLocation, '/c');

      // Taken back before it is built, with nothing recorded to go back to.
      MagicRoute.back();
      expect(MagicRoute.topLocation, '/b');
      await tester.pumpAndSettle();
      expect(find.text('b'), findsOneWidget);
      expect(MagicRoute.topLocation, '/b');
    });
  });

  group('back() goes by the stack to be shown, not by the one on screen', () {
    Future<void> openDialog(WidgetTester tester) async {
      unawaited(
        showDialog<void>(
          context: MagicRouter.instance.navigatorKey.currentContext!,
          builder: (_) => const Text('dialog'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('dialog'), findsOneWidget);
    }

    for (final bool hasDialog in [false, true]) {
      testWidgets('after to() the page beneath'
          '${hasDialog ? ', with a dialog open' : ''}', (tester) async {
        await mount(tester, '/b');
        MagicRoute.push('/c');
        await tester.pumpAndSettle();
        if (hasDialog) await openDialog(tester);

        MagicRoute.to('/b');
        MagicRoute.back();
        expect(MagicRoute.topLocation, '/c');
        await tester.pumpAndSettle();

        expect(find.text('c'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);
      });
    }

    testWidgets('after closing a loading overlay, which closeLoading() then '
        'leaves alone', (tester) async {
      await mount(tester, '/a');
      MagicRoute.push('/a/7');
      await tester.pumpAndSettle();
      Magic.loading(message: 'saving');
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('saving'), findsOneWidget);

      MagicRoute.back();
      Magic.closeLoading();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('saving'), findsNothing);
      expect(Magic.isLoading, isFalse);
      expect(MagicRoute.topLocation, '/a');
      expect(find.text('a'), findsOneWidget);
    });

    testWidgets('after a navigation a guarded page put off', (tester) async {
      await mount(tester, '/a');
      MagicRoute.to('/guarded');
      await tester.pumpAndSettle();

      MagicRoute.to('/c');
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.topLocation, '/guarded');
      expect(find.text('c'), findsNothing);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.topLocation, '/a');
    });

    testWidgets('after replace() of a pushed page', (tester) async {
      await mount(tester, '/a');
      MagicRoute.push('/b');
      await tester.pumpAndSettle();

      MagicRoute.replace('/c');
      MagicRoute.back();
      expect(MagicRoute.topLocation, '/a');
      await tester.pumpAndSettle();

      expect(find.text('a'), findsOneWidget);
      expect(find.text('c'), findsNothing);
    });

    testWidgets('after backTo()', (tester) async {
      await mount(tester, '/');
      for (final String path in ['/b', '/c']) {
        MagicRoute.push(path);
        await tester.pumpAndSettle();
      }

      MagicRoute.backTo('/b');
      MagicRoute.back();
      expect(MagicRoute.topLocation, '/');
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('after a push over a dialog', (tester) async {
      await mount(tester, '/b');
      await openDialog(tester);

      MagicRoute.push('/c');
      MagicRoute.back();
      expect(MagicRoute.topLocation, '/b');
      await tester.pumpAndSettle();

      expect(find.text('dialog'), findsOneWidget);
    });

    testWidgets('after a back() to a page with a dialog', (tester) async {
      await mount(tester, '/');
      MagicRoute.push('/b');
      await tester.pumpAndSettle();
      await openDialog(tester);
      MagicRoute.push('/c');
      await tester.pumpAndSettle();

      MagicRoute.back();
      MagicRoute.back();
      expect(MagicRoute.topLocation, '/b');
      await tester.pumpAndSettle();

      expect(find.text('dialog'), findsNothing);
      expect(find.text('b'), findsOneWidget);
    });
  });

  testWidgets('a push taken back before it builds completes its future', (
    tester,
  ) async {
    await mount(tester, '/b');
    bool isCompleted = false;
    unawaited(
      MagicRouter.instance.routerConfig
          .push<void>('/c')
          .then((_) => isCompleted = true),
    );

    MagicRoute.back();
    await tester.pumpAndSettle();

    expect(MagicRoute.topLocation, '/b');
    expect(isCompleted, isTrue);
  });

  testWidgets('a page that asks before it closes stays on top until it has', (
    tester,
  ) async {
    await mount(tester, '/a');
    MagicRoute.to('/guarded');
    await tester.pumpAndSettle();

    MagicRoute.back();
    expect(MagicRoute.topLocation, '/guarded');
    await tester.pumpAndSettle();
    expect(MagicRoute.topLocation, '/a');
  });

  testWidgets('a push from a page that asks before it closes comes later', (
    tester,
  ) async {
    await mount(tester, '/a');
    MagicRoute.to('/guarded');
    await tester.pumpAndSettle();

    MagicRoute.push('/b');
    expect(MagicRoute.topLocation, '/guarded');
    await tester.pumpAndSettle();
    expect(MagicRoute.topLocation, '/b');
  });

  testWidgets('a redirect sees the page it leaves, and lands on its target', (
    tester,
  ) async {
    await mount(tester, '/a');

    MagicRoute.to('/closed');

    expect(_Closed.seen, isNotEmpty);
    expect(_Closed.seen.toSet(), {'/a'});
    expect(MagicRoute.topLocation, '/login');
    await tester.pumpAndSettle();
  });

  testWidgets('on the web a page stays on top until the browser stepped back', (
    tester,
  ) async {
    int steps = 0;
    MagicRouter.instance.browserBack = (int count) => steps += count;
    await mount(tester, '/b');
    final GoRouter router = MagicRouter.instance.routerConfig;
    final RouteInformation before = router.routeInformationParser
        .restoreRouteInformation(router.routerDelegate.currentConfiguration)!;
    MagicRoute.push('/c');
    await tester.pumpAndSettle();

    MagicRoute.back();
    expect(steps, 1);
    expect(MagicRoute.topLocation, '/c');

    await router.routeInformationProvider.didPushRouteInformation(before);
    expect(MagicRoute.topLocation, '/b');
    await tester.pumpAndSettle();
  });

  testWidgets('a redirect of the first page sees none', (tester) async {
    await mount(tester, '/closed');

    expect(_Closed.seen.toSet(), {null});
    expect(MagicRoute.topLocation, '/login');
  });

  testWidgets('a dialog and a bottom sheet are no locations', (tester) async {
    await mount(tester, '/a');
    final BuildContext context = tester.element(find.text('a'));

    showDialog<void>(context: context, builder: (_) => const Text('dialog'));
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsOneWidget);
    expect(MagicRoute.topLocation, '/a');
    Navigator.of(context, rootNavigator: true).pop();
    await tester.pumpAndSettle();

    showModalBottomSheet<void>(
      context: context,
      builder: (_) => const Text('modal'),
    );
    await tester.pumpAndSettle();
    expect(find.text('modal'), findsOneWidget);
    expect(MagicRoute.topLocation, '/a');
  });

  testWidgets('a bottom sheet route is one', (tester) async {
    await mount(tester, '/sheet');
    expect(find.text('sheet'), findsOneWidget);
    expect(MagicRoute.topLocation, '/sheet');

    MagicRoute.back();
    expect(MagicRoute.topLocation, '/a');
    await tester.pumpAndSettle();

    MagicRoute.to('/sheet');
    expect(MagicRoute.topLocation, '/sheet');
  });

  testWidgets('it is encoded as currentLocation is', (tester) async {
    await mount(tester, '/');
    const String encoded = '/items/a%20b%2Fc?q=x%26y&r=%C3%BC';

    MagicRoute.to(encoded);
    expect(MagicRoute.topLocation, encoded);
    await tester.pumpAndSettle();
    expect(find.text('item a b/c'), findsOneWidget);
    expect(MagicRouter.instance.currentLocation, encoded);

    MagicRoute.push('/items/d%20e?q=1');
    await tester.pumpAndSettle();
    expect(MagicRoute.topLocation, '/items/d%20e?q=1');
    expect(MagicRouter.instance.currentLocation, '/items/d%20e?q=1');
  });
}
