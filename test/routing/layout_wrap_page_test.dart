import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// Marks a page with the location it was wrapped for.
class _Frame extends StatelessWidget {
  const _Frame({required this.location, required this.child});

  final String location;

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Tests for the `wrapPage` hook of a layout group.
///
/// A shell lays out one frame for every page of its navigator, so chrome that
/// depends on the page (an offset under a bar that only some pages run under)
/// cannot be decided by the shell: during a push the page below and the page
/// on top are on screen together, and the shell knows only the top one. The
/// hook wraps each page inside its own route, with that page's own state.
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
  });

  Widget frame(Widget page, GoRouterState state) =>
      _Frame(location: state.uri.path, child: page);

  Future<void> mount(WidgetTester tester, String location) async {
    MagicRouter.instance.setInitialLocation(location);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  String locationOf(WidgetTester tester, String text) => tester
      .widget<_Frame>(
        find.ancestor(of: find.text(text), matching: find.byType(_Frame)),
      )
      .location;

  group('wrapPage', () {
    testWidgets('wraps each page of the shell with its own state', (
      tester,
    ) async {
      MagicRoute.group(
        layout: (child) => Column(children: [Expanded(child: child)]),
        wrapPage: frame,
        routes: () {
          MagicRoute.page('/home', () => const Text('home'));
          // An animated push, so both pages are on screen for its length.
          MagicRoute.page(
            '/search',
            () => const Text('search'),
          ).stacked().transition(RouteTransition.fade);
        },
      );
      await mount(tester, '/home');

      expect(locationOf(tester, 'home'), '/home');

      MagicRoute.to('/search');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Mid-push both pages are on screen, each in its own frame.
      expect(locationOf(tester, 'home'), '/home');
      expect(locationOf(tester, 'search'), '/search');

      await tester.pumpAndSettle();
      expect(locationOf(tester, 'search'), '/search');
    });

    testWidgets('a merged group carries the first wrapper it declares', (
      tester,
    ) async {
      MagicRoute.group(
        layoutId: 'app',
        layout: (child) => Column(children: [Expanded(child: child)]),
        routes: () {
          MagicRoute.page('/a', () => const Text('a'));
        },
      );
      MagicRoute.group(
        layoutId: 'app',
        layout: (child) => Column(children: [Expanded(child: child)]),
        wrapPage: frame,
        routes: () {
          MagicRoute.page('/b', () => const Text('b'));
        },
      );

      expect(MagicRouter.instance.mergedLayouts.single.wrapPage, isNotNull);

      await mount(tester, '/a');

      // The page of the group that declared none is wrapped too: it lives in
      // the same shell.
      expect(locationOf(tester, 'a'), '/a');
    });

    test('refuses a wrapper with no layout to wrap pages in', () {
      expect(
        () => MagicRoute.group(
          wrapPage: frame,
          routes: () => MagicRoute.page('/a', () => const Text('a')),
        ),
        throwsAssertionError,
      );
    });

    test('refuses two different wrappers on one shell', () {
      Widget other(Widget page, GoRouterState state) => page;

      for (final wrapper in <LayoutPageWrapper>[frame, other]) {
        MagicRoute.group(
          layoutId: 'app',
          layout: (child) => child,
          wrapPage: wrapper,
          routes: () => MagicRoute.page(
            wrapper == frame ? '/a' : '/b',
            () => const Text('page'),
          ),
        );
      }

      expect(() => MagicRouter.instance.mergedLayouts, throwsAssertionError);
    });

    testWidgets('leaves an overlay lifted out of the shell alone', (
      tester,
    ) async {
      MagicRoute.group(
        layout: (child) => Column(children: [Expanded(child: child)]),
        wrapPage: frame,
        routes: () {
          MagicRoute.page('/home', () => const Text('home'));
          MagicRoute.page(
            '/sheet',
            () => const Text('sheet'),
          ).overlay(base: '/home');
        },
      );
      await mount(tester, '/home');

      MagicRoute.to('/sheet');
      await tester.pumpAndSettle();

      expect(find.text('sheet'), findsOneWidget);
      expect(
        find.ancestor(of: find.text('sheet'), matching: find.byType(_Frame)),
        findsNothing,
      );
    });

    testWidgets('MagicRoute.layout takes the hook too', (tester) async {
      MagicRoute.layout(
        builder: (child) => Column(children: [Expanded(child: child)]),
        wrapPage: frame,
        routes: [MagicRoute.page('/home', () => const Text('home'))],
      );
      await mount(tester, '/home');

      expect(locationOf(tester, 'home'), '/home');
    });
  });
}
