import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// A page that names itself with `setTitle()` as it mounts.
class _TitledByHand extends StatefulWidget {
  const _TitledByHand();

  @override
  State<_TitledByHand> createState() => _TitledByHandState();
}

class _TitledByHandState extends State<_TitledByHand> {
  @override
  void initState() {
    super.initState();
    MagicRoute.setTitle('By hand');
  }

  @override
  Widget build(BuildContext context) => const Text('titled by hand');
}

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

    Future<void> go(WidgetTester tester, String path) async {
      MagicRoute.to(path);
      await tester.pumpAndSettle();
    }

    Future<void> back(WidgetTester tester) async {
      MagicRoute.back();
      await tester.pumpAndSettle();
    }

    /// Registers `/over`, a stacked page without a `MagicTitle`.
    void registerOver() => MagicRoute.page(
      '/over',
      () => const Text('over'),
    ).title('Route over').stacked();

    testWidgets('a stacked page without a MagicTitle shows its route title', (
      tester,
    ) async {
      registerOver();
      await mount(tester);

      await go(tester, '/over');
      expect(MagicRoute.currentTitle, 'Route over');
      await go(tester, '/stacked');
      expect(MagicRoute.currentTitle, 'Stacked');

      await back(tester);
      expect(MagicRoute.currentTitle, 'Route over');
    });

    testWidgets('the first page gets its title back from under two', (
      tester,
    ) async {
      registerOver();
      await mount(tester);
      await go(tester, '/over');
      await go(tester, '/stacked');

      await back(tester);
      await back(tester);

      expect(MagicRoute.currentTitle, 'First');
    });

    testWidgets('a page that dropped its MagicTitle gives the title back', (
      tester,
    ) async {
      final ValueNotifier<bool> isLoaded = ValueNotifier<bool>(true);
      addTearDown(isLoaded.dispose);
      MagicRoute.page(
        '/loading',
        () => ValueListenableBuilder<bool>(
          valueListenable: isLoaded,
          builder: (_, bool value, _) => value
              ? const MagicTitle(title: 'Loaded', child: Text('loaded'))
              : const Text('loading'),
        ),
      ).title('Route loading').stacked();
      await mount(tester);
      await go(tester, '/loading');
      expect(MagicRoute.currentTitle, 'Loaded');

      isLoaded.value = false;
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Route loading');

      await back(tester);
      expect(MagicRoute.currentTitle, 'First');
    });

    testWidgets('a title set by hand waits beneath a page without one', (
      tester,
    ) async {
      registerOver();
      await mount(tester);
      MagicRoute.setTitle('By hand');

      await go(tester, '/over');
      expect(MagicRoute.currentTitle, 'Route over');

      await back(tester);
      expect(MagicRoute.currentTitle, 'By hand');
    });

    for (final bool isWeb in [false, true]) {
      testWidgets('a title set by hand stays when to() is taken back in the '
          'same frame (web: $isWeb)', (tester) async {
        if (isWeb) MagicRouter.instance.browserBack = (_) {};
        await mount(tester);
        MagicRoute.to('/plain');
        await tester.pumpAndSettle();
        MagicRoute.setTitle('By hand');
        final Element page = tester.element(find.text('plain'));

        MagicRoute.to('/second');
        MagicRoute.back();
        await tester.pumpAndSettle();

        expect(tester.element(find.text('plain')), same(page));
        expect(MagicRoute.currentTitle, 'By hand');

        // Once the page is gone, so is the title.
        MagicRoute.to('/second');
        await tester.pumpAndSettle();
        MagicRoute.to('/plain');
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'Route plain');
      });
    }

    testWidgets(
      'a title set by hand does not name the next page of its route',
      (tester) async {
        MagicRoute.page(
          '/orders/:id',
          (id) => Text('order $id'),
        ).title('Route order');
        await mount(tester);
        MagicRoute.to('/orders/1');
        await tester.pumpAndSettle();
        MagicRoute.setTitle('Order 1');

        MagicRoute.to('/orders/2');
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'Route order');

        MagicRoute.setTitle('Order 2');
        MagicRoute.to('/orders/3');
        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'Order 2');
      },
    );

    testWidgets('a title set by hand and cleared again stays off', (
      tester,
    ) async {
      registerOver();
      await mount(tester);
      await go(tester, '/plain');
      MagicRoute.setTitle('By hand');
      await go(tester, '/over');
      await back(tester);
      expect(MagicRoute.currentTitle, 'By hand');

      TitleManager.instance.setOverride(null);
      await go(tester, '/over');
      await back(tester);

      expect(MagicRoute.currentTitle, 'Route plain');
    });

    testWidgets('setTitle() while a page mounts outlives the page it replaces, '
        'and goes with its own', (tester) async {
      MagicRoute.page(
        '/by-hand',
        () => const _TitledByHand(),
      ).title('Route by hand');
      await mount(tester);

      await go(tester, '/by-hand');
      expect(MagicRoute.currentTitle, 'By hand');

      await go(tester, '/plain');
      expect(MagicRoute.currentTitle, 'Route plain');
    });

    testWidgets('a title set by hand before the first page names that page', (
      tester,
    ) async {
      MagicRouter.instance.setInitialLocation('/plain');
      MagicRoute.setTitle('By hand');

      await mount(tester);
      expect(MagicRoute.currentTitle, 'By hand');

      await go(tester, '/second');
      expect(MagicRoute.currentTitle, 'Second');
    });

    testWidgets('a step of a nested Navigator with keyed pages shows its title '
        'until the page closes', (tester) async {
      final ValueNotifier<int> step = ValueNotifier<int>(1);
      addTearDown(step.dispose);
      MagicRoute.page(
        '/wizard',
        () => MagicTitle(
          title: 'Wizard',
          child: ValueListenableBuilder<int>(
            valueListenable: step,
            builder: (_, int last, _) => Navigator(
              onDidRemovePage: (_) {},
              pages: [
                for (int i = 1; i <= last; i++)
                  MaterialPage<void>(
                    key: ValueKey<String>('step $i'),
                    child: MagicTitle(title: 'Step $i', child: Text('step $i')),
                  ),
              ],
            ),
          ),
        ),
      ).stacked();
      registerOver();
      await mount(tester);
      await go(tester, '/wizard');
      expect(MagicRoute.currentTitle, 'Step 1');

      step.value = 2;
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Step 2');

      step.value = 1;
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Step 1');

      await go(tester, '/over');
      step.value = 2;
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Route over');
      await back(tester);
      expect(MagicRoute.currentTitle, 'Step 2');

      await back(tester);
      expect(MagicRoute.currentTitle, 'First');
    });

    testWidgets('a MagicTitle in a dialog waits beneath a page over it', (
      tester,
    ) async {
      registerOver();
      await mount(tester);
      showDialog<void>(
        context: MagicRouter.instance.navigatorKey.currentContext!,
        builder: (_) =>
            const MagicTitle(title: 'Dialog', child: Text('dialog')),
      );
      await tester.pumpAndSettle();

      await go(tester, '/over');
      expect(MagicRoute.currentTitle, 'Route over');
      await back(tester);

      expect(MagicRoute.currentTitle, 'Dialog');
    });

    testWidgets('a MagicTitle around the app gives way to one of a page', (
      tester,
    ) async {
      await tester.pumpWidget(
        MagicTitle(
          title: 'Whole app',
          child: MaterialApp.router(
            routerConfig: MagicRouter.instance.routerConfig,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'First');

      await go(tester, '/plain');
      expect(MagicRoute.currentTitle, 'Whole app');
    });
  });

  group('MagicTitle around a layout without branches', () {
    Future<void> settle(WidgetTester tester, VoidCallback navigate) async {
      navigate();
      await tester.pumpAndSettle();
    }

    setUp(() {
      MagicRoute.group(
        layout: (child) => MagicTitle(title: 'Layout', child: child),
        routes: () {
          MagicRoute.page('/', () => const Text('home')).title('Route home');
          MagicRoute.page(
            '/named',
            () => const MagicTitle(title: 'Named', child: Text('named')),
          ).title('Route named');
        },
      );
      MagicRoute.page(
        '/cover',
        () => const MagicTitle(title: 'Cover', child: Text('cover')),
      ).stacked();
      MagicRoute.page(
        '/over',
        () => const Text('over'),
      ).title('Route over').stacked();
    });

    testWidgets('comes back as a page over the layout closes', (tester) async {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Layout');

      for (final (String path, String title) in [
        ('/cover', 'Cover'),
        ('/over', 'Route over'),
      ]) {
        await settle(tester, () => MagicRoute.to(path));
        expect(MagicRoute.currentTitle, title);
        await settle(tester, MagicRoute.back);
        expect(MagicRoute.currentTitle, 'Layout');
      }
    });

    testWidgets('gives way to the title of a page in it', (tester) async {
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();

      await settle(tester, () => MagicRoute.to('/named'));
      expect(MagicRoute.currentTitle, 'Named');
      await settle(tester, () => MagicRoute.to('/'));
      expect(MagicRoute.currentTitle, 'Layout');

      MagicRoute.setTitle('By hand');
      expect(MagicRoute.currentTitle, 'By hand');
    });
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
