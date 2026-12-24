import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// A page that reads its own route while it builds.
class _StatePage extends StatelessWidget {
  const _StatePage();

  @override
  Widget build(BuildContext context) {
    return Text('at ${GoRouterState.of(context).uri}');
  }
}

/// Coming back to a layout while its own shell is still leaving the screen.
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Log.fake();
  });

  tearDown(MagicRouter.reset);

  Future<void> pumpApp(WidgetTester tester, {Widget? app}) async {
    MagicRoute.group(
      layoutId: 'guest',
      layout: (Widget child) => Material(child: child),
      routes: () {
        MagicRoute.page('/guest', () => const _StatePage());
        MagicRoute.page('/guest/other', () => const _StatePage());
      },
    );
    MagicRoute.group(
      layoutId: 'app',
      layout: (Widget child) => Material(child: child),
      routes: () => MagicRoute.page('/app', () => const _StatePage()),
    );
    MagicRouter.instance.setInitialLocation('/guest?code=a');

    await tester.pumpWidget(
      app ??
          MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
    expect(find.text('at /guest?code=a'), findsOneWidget);
  }

  for (final String target in const <String>[
    '/guest?code=a',
    '/guest?code=b',
    '/guest/other',
  ]) {
    testWidgets('$target opens after the shell has left', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);

      MagicRoute.to('/app');
      await tester.pumpAndSettle();
      MagicRoute.to(target);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('at $target'), findsOneWidget);
    });

    testWidgets('$target opens while the shell is still leaving', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);

      MagicRoute.to('/app');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      MagicRoute.to(target);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('at $target'), findsOneWidget);
    });
  }

  testWidgets('a layout can be left and opened again several times at once', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    for (final String target in const <String>[
      '/app',
      '/guest/other',
      '/app',
      '/guest?code=b',
      '/app',
      '/guest/other',
    ]) {
      MagicRoute.to(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('at /guest/other'), findsOneWidget);
    expect(find.byType(_StatePage, skipOffstage: false), findsOneWidget);
  });

  testWidgets(
    'a layout left and opened again in one frame keeps its navigator',
    (WidgetTester tester) async {
      await pumpApp(tester);
      final NavigatorState navigator = Navigator.of(
        tester.element(find.byType(_StatePage)),
      );

      MagicRoute.to('/app');
      MagicRoute.to('/guest?code=b');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('at /guest?code=b'), findsOneWidget);
      expect(
        Navigator.of(tester.element(find.byType(_StatePage))),
        same(navigator),
      );
    },
  );

  testWidgets('the app reloads in the frame a layout is left', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, app: const MagicApplication(title: 'test'));

    // What a sign-in does: the guard sends the visitor on, and the app is
    // built again for the user.
    MagicRoute.to('/app');
    Magic.reload();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('at /app'), findsOneWidget);

    MagicRoute.to('/guest?code=b');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('at /guest?code=b'), findsOneWidget);
  });

  testWidgets('a pushed layout opens again while it is still closing', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    MagicRoute.to('/app');
    await tester.pumpAndSettle();
    MagicRoute.push('/guest');
    await tester.pumpAndSettle();

    MagicRoute.back();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    MagicRoute.push('/guest/other');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('at /guest/other'), findsOneWidget);
  });

  testWidgets('a layout that stays open keeps its navigator', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    final NavigatorState navigator = Navigator.of(
      tester.element(find.byType(_StatePage)),
    );

    MagicRoute.to('/guest/other');
    await tester.pumpAndSettle();
    MagicRoute.push('/app');
    await tester.pumpAndSettle();
    MagicRoute.back();
    await tester.pumpAndSettle();

    expect(find.text('at /guest/other'), findsOneWidget);
    expect(
      Navigator.of(tester.element(find.byType(_StatePage))),
      same(navigator),
    );
  });
}
