import 'package:example/resources/views/list_detail_view.dart';
import 'package:example/resources/views/tabs_layout.dart';
import 'package:example/routes/app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:magic/magic.dart';

void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
  });

  testWidgets('a tab keeps its scroll offset and its open page', (
    tester,
  ) async {
    registerAppRoutes();
    MagicRouter.instance.setInitialLocation('/lists');
    await tester.pumpWidget(
      WindTheme(
        data: WindThemeData(),
        child: MaterialApp.router(
          routerConfig: MagicRouter.instance.routerConfig,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(RowsView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('List 0'), findsNothing);
    final String row = tester
        .widget<Text>(find.textContaining('List ').first)
        .data!;

    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    expect(find.text('Note 0'), findsOneWidget);

    await tester.tap(find.text('Lists'));
    await tester.pumpAndSettle();
    expect(find.text(row), findsOneWidget);
    expect(find.text('List 0'), findsNothing);

    MagicRoute.to('/lists/7');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists'));
    await tester.pumpAndSettle();
    expect(find.text('This is list 7'), findsOneWidget);

    await tester.tap(find.text('Lists'));
    await tester.pumpAndSettle();
    expect(find.text(row), findsOneWidget);
  });

  testWidgets('the history opens in the tab of the lists', (tester) async {
    registerAppRoutes();
    MagicRouter.instance.setInitialLocation('/lists/7');
    await tester.pumpWidget(
      WindTheme(
        data: WindThemeData(),
        child: MaterialApp.router(
          routerConfig: MagicRouter.instance.routerConfig,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open the history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists'));
    await tester.pumpAndSettle();
    expect(find.text('Visit 0'), findsOneWidget);

    MagicRoute.back();
    await tester.pumpAndSettle();
    expect(find.text('This is list 7'), findsOneWidget);
  });

  testWidgets('a list stops its timer while the other tab covers it', (
    tester,
  ) async {
    registerAppRoutes();
    MagicRouter.instance.setInitialLocation('/lists');
    await tester.pumpWidget(
      WindTheme(
        data: WindThemeData(),
        child: MaterialApp.router(
          routerConfig: MagicRouter.instance.routerConfig,
        ),
      ),
    );
    await tester.pumpAndSettle();

    MagicRoute.to('/lists/7');
    await tester.pumpAndSettle();
    expect(ListTimerController.instance.isRunning, isTrue);

    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    final int seconds = ListTimerController.instance.seconds;
    await tester.pump(const Duration(seconds: 5));
    expect(ListTimerController.instance.isRunning, isFalse);
    expect(ListTimerController.instance.seconds, seconds);

    await tester.tap(find.text('Lists'));
    await tester.pumpAndSettle();
    expect(ListTimerController.instance.isRunning, isTrue);
  });
}
