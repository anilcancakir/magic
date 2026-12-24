import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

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

  group('MagicTitle across routes', () {
    late ValueNotifier<String> first;

    setUp(() {
      first = ValueNotifier<String>('First');
      addTearDown(first.dispose);
      MagicRoute.page(
        '/',
        () => ValueListenableBuilder<String>(
          valueListenable: first,
          builder: (_, String title, _) =>
              MagicTitle(title: title, child: const Text('first')),
        ),
      ).title('Route first');
      MagicRoute.page(
        '/second',
        () => const MagicTitle(title: 'Second', child: Text('second')),
      ).title('Route second').transition(RouteTransition.fade);
      MagicRoute.page('/plain', () => const Text('plain')).title('Route plain');
      MagicRoute.page(
        '/stacked',
        () => const MagicTitle(title: 'Stacked', child: Text('stacked')),
      ).stacked();
    });

    Future<void> mount(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('to() keeps the new title, and back() the one before', (
      tester,
    ) async {
      await mount(tester);
      expect(MagicRoute.currentTitle, 'First');

      MagicRoute.to('/second');
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Second');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'First');
    });

    testWidgets('replace() keeps the new title', (tester) async {
      await mount(tester);

      MagicRoute.replace('/second');
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Second');
    });

    testWidgets('a page without a MagicTitle shows its route title', (
      tester,
    ) async {
      await mount(tester);

      MagicRoute.to('/plain');
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Route plain');
      expect(TitleManager.instance.overrideTitle, isNull);
    });

    testWidgets('a stacked page gives the title beneath back as it closes', (
      tester,
    ) async {
      await mount(tester);

      MagicRoute.to('/stacked');
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Stacked');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'First');
    });

    testWidgets('a title that changes beneath a pushed page waits for it', (
      tester,
    ) async {
      await mount(tester);
      MagicRoute.push('/stacked');
      await tester.pumpAndSettle();

      first.value = 'Changed';
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Stacked');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Changed');
    });

    testWidgets('a title that changes on a page on its way out stays off', (
      tester,
    ) async {
      await mount(tester);
      MagicRoute.to('/second');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('first'), findsOneWidget);

      first.value = 'Changed';
      await tester.pump();
      expect(MagicRoute.currentTitle, 'Second');

      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Second');
    });

    testWidgets('a title set by hand over a MagicTitle goes with its page', (
      tester,
    ) async {
      await mount(tester);
      MagicRoute.setTitle('By hand');

      MagicRoute.to('/plain');
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Route plain');
    });

    testWidgets('a title set by hand over a stacked page goes with it', (
      tester,
    ) async {
      await mount(tester);
      MagicRoute.push('/stacked');
      await tester.pumpAndSettle();
      MagicRoute.setTitle('By hand');

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'First');
    });

    testWidgets(
      'a MagicTitle in a dialog shows, then gives the page its back',
      (tester) async {
        await mount(tester);

        showDialog<void>(
          context: MagicRouter.instance.navigatorKey.currentContext!,
          builder: (_) =>
              const MagicTitle(title: 'Dialog', child: Text('dialog')),
        );
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'Dialog');

        MagicRouter.instance.navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'First');
      },
    );
  });

  group('MagicTitle — mount behavior', () {
    testWidgets('sets override on mount', (tester) async {
      final titles = <String>[];
      TitleManager.configure(onTitleChanged: (title, _) => titles.add(title));
      TitleManager.instance.setAppTitle('App');

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Page A', child: const Text('content')),
        ),
      );

      expect(TitleManager.instance.currentTitle, 'Page A');
    });

    testWidgets('updates on title change', (tester) async {
      final titles = <String>[];
      TitleManager.configure(onTitleChanged: (title, _) => titles.add(title));
      TitleManager.instance.setAppTitle('App');

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Page A', child: const Text('content')),
        ),
      );

      expect(TitleManager.instance.currentTitle, 'Page A');

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Page B', child: const Text('content')),
        ),
      );

      expect(TitleManager.instance.currentTitle, 'Page B');
    });

    testWidgets('clears override on dispose', (tester) async {
      final titles = <String>[];
      TitleManager.configure(onTitleChanged: (title, _) => titles.add(title));
      TitleManager.instance.setAppTitle('App');

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Page A', child: const Text('content')),
        ),
      );

      expect(TitleManager.instance.currentTitle, 'Page A');

      // Remove MagicTitle from the tree — triggers dispose.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));

      // Override cleared — falls back to appTitle.
      expect(TitleManager.instance.currentTitle, 'App');
    });
  });

  group('MagicTitle — didUpdateWidget', () {
    testWidgets('fires callback with correct sequence on title change', (
      tester,
    ) async {
      final titles = <String>[];
      TitleManager.configure(onTitleChanged: (title, _) => titles.add(title));
      TitleManager.instance.setAppTitle('App');

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'First', child: const Text('content')),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Second', child: const Text('content')),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Third', child: const Text('content')),
        ),
      );

      // Sequence: setAppTitle('App'), setOverride('First'),
      //           setOverride('Second'), setOverride('Third')
      expect(titles, contains('First'));
      expect(titles, contains('Second'));
      expect(titles, contains('Third'));
      expect(TitleManager.instance.currentTitle, 'Third');
    });

    testWidgets('does not fire when title stays the same', (tester) async {
      int callCount = 0;
      TitleManager.configure(onTitleChanged: (_, _) => callCount++);
      TitleManager.instance.setAppTitle('App');

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Same', child: const Text('v1')),
        ),
      );

      final countAfterMount = callCount;

      // Re-pump with same title but different child — should not trigger.
      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Same', child: const Text('v2')),
        ),
      );

      expect(callCount, countAfterMount);
    });
  });

  group('MagicTitle — suffix integration', () {
    testWidgets('effective title includes suffix when set', (tester) async {
      final titles = <String>[];
      TitleManager.configure(onTitleChanged: (title, _) => titles.add(title));
      TitleManager.instance
        ..setAppTitle('App')
        ..setSuffix('MySite');

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Dashboard', child: const Text('content')),
        ),
      );

      expect(TitleManager.instance.effectiveTitle, 'Dashboard - MySite');
      expect(titles.last, 'Dashboard - MySite');
    });
  });

  group('MagicTitle — lifecycle edge cases', () {
    testWidgets('override clears to route title on dispose', (tester) async {
      TitleManager.configure(onTitleChanged: (_, _) {});
      TitleManager.instance
        ..setAppTitle('App')
        ..setRouteTitle('Route Page');

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Override', child: const Text('content')),
        ),
      );

      expect(TitleManager.instance.currentTitle, 'Override');

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));

      // Falls back to routeTitle after override is cleared.
      expect(TitleManager.instance.currentTitle, 'Route Page');
    });

    testWidgets('renders child widget correctly', (tester) async {
      TitleManager.configure(onTitleChanged: (_, _) {});

      await tester.pumpWidget(
        MaterialApp(
          home: MagicTitle(title: 'Test', child: const Text('Hello World')),
        ),
      );

      expect(find.text('Hello World'), findsOneWidget);
    });
  });
}
