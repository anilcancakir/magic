import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// Tests for the `transparentPages` flag of a layout group.
///
/// `_buildPage` wraps every routed page in an opaque `Material` so the outgoing
/// page does not show through a push. A layout that paints its own backdrop
/// (a poster wall behind a sign-in form) is covered by that ground, so a group
/// may ask for its pages to be drawn over the layout instead.
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Log.fake();
  });

  tearDown(() {
    MagicRouter.reset();
  });

  const layoutKey = ValueKey<String>('layout');

  Widget layout(Widget child) => Column(
    key: layoutKey,
    children: [Expanded(child: child)],
  );

  Future<void> mount(WidgetTester tester, String location) async {
    MagicRouter.instance.setInitialLocation(location);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  /// The Materials between the layout and the page's own content.
  List<Material> groundsUnderLayout(WidgetTester tester, String text) => tester
      .widgetList<Material>(
        find.descendant(
          of: find.byKey(layoutKey),
          matching: find.ancestor(
            of: find.text(text),
            matching: find.byType(Material),
          ),
        ),
      )
      .toList();

  group('transparentPages', () {
    testWidgets('a page in a see-through group has no opaque ground', (
      tester,
    ) async {
      MagicRoute.group(
        layout: layout,
        transparentPages: true,
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );
      await mount(tester, '/a');

      final grounds = groundsUnderLayout(tester, 'a');

      // A Material stays for ink and text defaults, but it paints nothing.
      expect(grounds, isNotEmpty);
      expect(
        grounds.every((m) => m.type == MaterialType.transparency),
        isTrue,
        reason:
            'an opaque Material between the layout and the page covers '
            'what the layout paints behind it',
      );
      expect(grounds.every((m) => m.color == null), isTrue);
    });

    testWidgets('a page in a layout group keeps the opaque ground by default', (
      tester,
    ) async {
      MagicRoute.group(
        layout: layout,
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );
      await mount(tester, '/a');

      final grounds = groundsUnderLayout(tester, 'a');

      expect(grounds, hasLength(1));
      expect(grounds.single.color?.a, 1.0);
    });

    testWidgets('a page outside a layout keeps the opaque ground', (
      tester,
    ) async {
      MagicRoute.group(
        layout: layout,
        transparentPages: true,
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );
      MagicRoute.page('/plain', () => const Text('plain'));
      await mount(tester, '/plain');

      final grounds = tester
          .widgetList<Material>(
            find.ancestor(
              of: find.text('plain'),
              matching: find.byType(Material),
            ),
          )
          .toList();

      expect(grounds, hasLength(1));
      expect(grounds.single.color?.a, 1.0);
    });

    testWidgets('a merged shell is see-through when any group asks', (
      tester,
    ) async {
      MagicRoute.group(
        layoutId: 'guest',
        layout: layout,
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );
      MagicRoute.group(
        layoutId: 'guest',
        layout: layout,
        transparentPages: true,
        routes: () => MagicRoute.page('/b', () => const Text('b')),
      );

      expect(
        MagicRouter.instance.mergedLayouts.single.transparentPages,
        isTrue,
      );

      // The page of the group that declared nothing lives in the same shell.
      await mount(tester, '/a');

      expect(
        groundsUnderLayout(
          tester,
          'a',
        ).every((m) => m.type == MaterialType.transparency),
        isTrue,
      );
    });

    testWidgets('MagicRoute.layout takes the flag too', (tester) async {
      MagicRoute.layout(
        builder: layout,
        transparentPages: true,
        routes: [MagicRoute.page('/a', () => const Text('a'))],
      );
      await mount(tester, '/a');

      expect(
        groundsUnderLayout(
          tester,
          'a',
        ).every((m) => m.type == MaterialType.transparency),
        isTrue,
      );
    });

    test('refuses the flag with no layout whose pages it would apply to', () {
      expect(
        () => MagicRoute.group(
          transparentPages: true,
          routes: () => MagicRoute.page('/a', () => const Text('a')),
        ),
        throwsAssertionError,
      );
    });

    testWidgets('a push inside the group shows both pages only while it runs', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        MagicRoute.group(
          layout: layout,
          transparentPages: true,
          routes: () {
            MagicRoute.page('/a', () => const Text('a'));
            MagicRoute.page(
              '/b',
              () => const Text('b'),
            ).stacked().transition(RouteTransition.fade);
          },
        );
        await mount(tester, '/a');

        MagicRoute.to('/b');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Nothing paints under the incoming page, so the outgoing one shows
        // through for the length of the push.
        expect(find.text('a'), findsOneWidget);
        expect(find.text('b'), findsOneWidget);

        await tester.pumpAndSettle();

        // The pushed route is still opaque to the Navigator, which offstages
        // the page below it once the push ends.
        expect(find.text('a'), findsNothing);
        expect(find.text('b'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
