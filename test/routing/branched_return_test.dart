import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// A page that reads its own route and counts what it was tapped.
class _CountPage extends StatefulWidget {
  const _CountPage(this.label);

  final String label;

  @override
  State<_CountPage> createState() => _CountPageState();
}

class _CountPageState extends State<_CountPage> {
  int count = 0;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => count++),
    child: Text('${widget.label} $count at ${GoRouterState.of(context).uri}'),
  );
}

class _User extends Model with Authenticatable {
  _User(int id) {
    setRawAttributes({'id': id}, sync: true);
  }

  @override
  String get table => 'users';

  @override
  String get resource => 'users';
}

/// Coming back to a layout with branches while its page is still leaving, and
/// after a sign-in dropped its branches.
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Log.fake();
    Auth.fake(user: _User(1));
  });

  tearDown(() {
    MagicRouter.reset();
    Auth.unfake();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Widget Function(Widget child)? tabs,
  }) async {
    MagicRoute.group(
      layoutId: 'tabs',
      layout: tabs ?? (Widget child) => Material(child: child),
      branches: const <String>['/', '/orders'],
      routes: () {
        MagicRoute.page(
          '/',
          () => const MagicTitle(title: 'Home page', child: _CountPage('home')),
        );
        MagicRoute.page('/orders', () => const _CountPage('orders'));
      },
    );
    MagicRoute.group(
      layoutId: 'plain',
      layout: (Widget child) => Material(child: child),
      routes: () => MagicRoute.page('/plain', () => const _CountPage('plain')),
    );
    MagicRoute.page('/over', () => const Material(child: _CountPage('over')));
    MagicRouter.instance.setInitialLocation('/');

    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('home 0 at /'));
    await tester.pump();
    expect(find.text('home 1 at /'), findsOneWidget);
  }

  /// Steps into the transition of a page that is leaving.
  Future<void> halfway(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('another branch opens while the layout is still leaving', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    MagicRoute.to('/plain');
    await halfway(tester);
    MagicRoute.to('/orders');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('orders 0 at /orders'), findsOneWidget);
  });

  testWidgets('the branches keep their pages through it', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    MagicRoute.to('/plain');
    await halfway(tester);
    MagicRoute.to('/');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('home 1 at /'), findsOneWidget);
  });

  testWidgets('it can be left and opened again several times at once', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    for (final String target in const <String>['/orders', '/', '/orders']) {
      MagicRoute.to('/plain');
      await halfway(tester);
      MagicRoute.to(target);
      await halfway(tester);
    }
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('orders 0 at /orders'), findsOneWidget);
  });

  testWidgets('left and opened again in one frame it keeps its pages', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    MagicRoute.to('/plain');
    MagicRoute.to('/');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('home 1 at /'), findsOneWidget);
  });

  testWidgets('a kept page keeps its title', (WidgetTester tester) async {
    await pumpApp(tester);
    expect(TitleManager.instance.effectiveTitle, 'Home page');

    MagicRoute.to('/plain');
    await halfway(tester);
    expect(TitleManager.instance.effectiveTitle, isNot('Home page'));
    MagicRoute.to('/');
    await tester.pumpAndSettle();

    expect(find.text('home 1 at /'), findsOneWidget);
    expect(TitleManager.instance.effectiveTitle, 'Home page');
  });

  testWidgets('it keeps its pages when it returns beneath another page, which '
      'the browser can restore in one step', (WidgetTester tester) async {
    await pumpApp(tester);
    final GoRouter router = MagicRouter.instance.routerConfig;
    MagicRoute.push('/over');
    await tester.pumpAndSettle();
    final RouteMatchList stack = router.routerDelegate.currentConfiguration;
    expect(stack.matches, hasLength(2));

    MagicRoute.to('/plain');
    await halfway(tester);
    router.restore(stack);
    await tester.pumpAndSettle();
    expect(find.text('over 0 at /over'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('home 1 at /'), findsOneWidget);
  });

  testWidgets('a layout that keeps its child under a key of its own shows it '
      'again', (WidgetTester tester) async {
    final GlobalKey kept = GlobalKey();
    await pumpApp(
      tester,
      tabs: (Widget child) => Material(key: kept, child: child),
    );

    MagicRoute.to('/plain');
    await halfway(tester);
    MagicRoute.to('/');
    await tester.pumpAndSettle();
    // The app's own key is in both pages for a frame, which it answers for.
    tester.takeException();

    expect(find.text('home 1 at /'), findsOneWidget);
  });

  testWidgets('the page that is leaving may move its child meanwhile', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<bool> isWide = ValueNotifier<bool>(false);
    addTearDown(isWide.dispose);
    await pumpApp(
      tester,
      tabs: (Widget child) => Material(
        child: ValueListenableBuilder<bool>(
          valueListenable: isWide,
          builder: (_, bool wide, _) =>
              wide ? Center(child: child) : SizedBox(child: child),
        ),
      ),
    );

    MagicRoute.to('/plain');
    await halfway(tester);
    MagicRoute.to('/');
    await tester.pump();
    isWide.value = true;
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('home 1 at /'), findsOneWidget);
  });

  for (final (String how, void Function() leave) in <(String, void Function())>[
    ('replaced', () => MagicRoute.replace('/plain')),
    ('left', () => MagicRoute.to('/plain')),
  ]) {
    for (final (String stage, bool isSettled) in const <(String, bool)>[
      ('settled', true),
      ('halfway', false),
    ]) {
      testWidgets('$how and $stage, it shows one frame after a sign-in, with '
          'nothing of the person before', (WidgetTester tester) async {
        await pumpApp(tester);

        leave();
        await (isSettled ? tester.pumpAndSettle() : halfway(tester));
        await Auth.login(const <String, dynamic>{'token': 't'}, _User(2));
        await tester.pump();
        MagicRoute.to('/');
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('home 0 at /'), findsOneWidget);
      });
    }
  }
}
