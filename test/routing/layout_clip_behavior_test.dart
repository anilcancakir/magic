import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// Tests for the clip of a layout's shell navigator.
///
/// go_router clips a `ShellRoute`'s nested navigator to its own size by
/// default. A layout that sizes the shell to its content (a centred card) then
/// cuts off anything its pages paint outside that box, such as an outset focus
/// ring on a control flush with the card's edge, so a group may choose the clip.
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

  ShellRoute shellRoute() => MagicRouter
      .instance
      .routerConfig
      .configuration
      .routes
      .whereType<ShellRoute>()
      .single;

  group('clipBehavior', () {
    test('a group keeps go_router\'s hard edge by default', () {
      MagicRoute.group(
        layout: (child) => child,
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );

      expect(shellRoute().clipBehavior, Clip.hardEdge);
    });

    test('a group passes its clip to the shell route', () {
      MagicRoute.group(
        layout: (child) => child,
        clipBehavior: Clip.none,
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );

      expect(shellRoute().clipBehavior, Clip.none);
    });

    test('a merged shell clips the way its first group does', () {
      MagicRoute.group(
        layoutId: 'guest',
        layout: (child) => child,
        clipBehavior: Clip.none,
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );
      MagicRoute.group(
        layoutId: 'guest',
        layout: (child) => child,
        routes: () => MagicRoute.page('/b', () => const Text('b')),
      );

      expect(shellRoute().clipBehavior, Clip.none);
    });

    test('refuses a clip with no layout whose shell it would clip', () {
      expect(
        () => MagicRoute.group(
          clipBehavior: Clip.none,
          routes: () => MagicRoute.page('/a', () => const Text('a')),
        ),
        throwsAssertionError,
      );
    });

    test('MagicRoute.layout takes the clip too', () {
      MagicRoute.layout(
        builder: (child) => child,
        clipBehavior: Clip.antiAlias,
        routes: [MagicRoute.page('/a', () => const Text('a'))],
      );

      expect(shellRoute().clipBehavior, Clip.antiAlias);
    });

    testWidgets('the shell navigator paints with the group\'s clip', (
      tester,
    ) async {
      MagicRoute.group(
        layout: (child) => Center(child: SizedBox(width: 200, child: child)),
        clipBehavior: Clip.none,
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );
      MagicRouter.instance.setInitialLocation('/a');

      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();

      final shellNavigator = tester.widget<Navigator>(
        find
            .ancestor(of: find.text('a'), matching: find.byType(Navigator))
            .first,
      );

      expect(shellNavigator.clipBehavior, Clip.none);
    });
  });
}
