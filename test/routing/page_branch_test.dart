import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// A page long enough to scroll.
class _Rows extends StatelessWidget {
  const _Rows(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => ListView.builder(
    itemExtent: 100,
    itemCount: 50,
    itemBuilder: (_, int i) => Text('$label row $i'),
  );
}

/// A layout with one button per tab, which names the open one.
class _TabLayout extends StatelessWidget {
  const _TabLayout({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final MagicShell shell = MagicShell.of(context);

    return Column(
      children: [
        Expanded(child: child),
        Text('open ${shell.branch}'),
        for (int i = 0; i < 3; i++)
          TextButton(onPressed: () => shell.open(i), child: Text('tab $i')),
      ],
    );
  }
}

/// Redirects to the sign-in page while [isClosed].
class _Gate extends MagicMiddleware {
  static bool isClosed = false;

  @override
  String? redirectTarget(String location) => isClosed ? '/login' : null;

  @override
  Future<void> handle(void Function() next) async => next();
}

void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
    Kernel.register('gate', () => _Gate());
    _Gate.isClosed = false;
  });

  /// Tabs `/`, `/library` and `/settings`, with the pages of [more].
  void register(void Function() more) {
    MagicRoute.page('/login', () => const Text('login'));
    MagicRoute.group(
      layoutId: 'app',
      layout: (child) => _TabLayout(child: child),
      branches: ['/', '/library', '/settings'],
      routes: () {
        for (final String path in ['/', '/library', '/settings']) {
          MagicRoute.page(path, () => _Rows(path));
        }
        more();
      },
    );
  }

  Future<void> mount(WidgetTester tester, String location) async {
    MagicRouter.instance.setInitialLocation(location);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String path) async {
    MagicRoute.to(path);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    MagicRoute.back();
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, int index) async {
    await tester.tap(find.text('tab $index'));
    await tester.pumpAndSettle();
  }

  Finder page(String label) =>
      find.byWidgetPredicate((w) => w is _Rows && w.label == label);

  ScrollPosition scrollOf(WidgetTester tester, String label) => tester
      .state<ScrollableState>(
        find.descendant(of: page(label), matching: find.byType(Scrollable)),
      )
      .position;

  /// Expects [label] on screen in the tab at [branch].
  void expectOpen(String label, int branch) {
    expect(page(label), findsOneWidget);
    expect(find.text('open $branch'), findsOneWidget);
  }

  group('a page placed in a branch', () {
    for (final bool isStacked in [true, false]) {
      final String kind = isStacked ? 'stacked' : 'plain';

      testWidgets('a $kind one keeps its place in the tab', (tester) async {
        register(() {
          MagicRoute.page(
            '/history',
            () => const _Rows('history'),
          ).branch('/library').stacked(isStacked).title('History');
        });
        await mount(tester, '/');
        await tab(tester, 1);
        await go(tester, '/history');
        expectOpen('history', 1);
        scrollOf(tester, 'history').jumpTo(730);

        await tab(tester, 2);
        expectOpen('/settings', 2);
        await tab(tester, 1);

        expectOpen('history', 1);
        expect(scrollOf(tester, 'history').pixels, 730);
        expect(MagicRouter.instance.currentPath, '/history');
        expect(TitleManager.instance.currentTitle, 'History');

        // A plain page replaced the first one, so there is nothing for the
        // platform to pop, as for any page opened without `stacked()`.
        expect(
          await MagicRouter.instance.routerConfig.routerDelegate.popRoute(),
          isStacked,
        );
        if (!isStacked) MagicRoute.back();
        await tester.pumpAndSettle();
        expectOpen('/library', 1);
      });

      testWidgets('a $kind one opened from another tab opens its own', (
        tester,
      ) async {
        register(() {
          MagicRoute.page(
            '/library/:id',
            (String id) => _Rows('book $id'),
          ).stacked();
          MagicRoute.page(
            '/history',
            () => const _Rows('history'),
          ).branch('/library').stacked(isStacked);
        });
        await mount(tester, '/library');
        await go(tester, '/library/7');
        await tab(tester, 0);
        await go(tester, '/history');
        expectOpen('history', 1);

        // The stacked one lies over the place the tab was left at. The plain
        // one took that place, and back() returns to the page before it.
        await back(tester);
        isStacked ? expectOpen('book 7', 1) : expectOpen('/', 0);
        await tab(tester, 1);
        isStacked ? expectOpen('/library', 1) : expectOpen('history', 1);
      });
    }

    testWidgets('opens over the first page of a tab not opened yet', (
      tester,
    ) async {
      register(() {
        MagicRoute.page(
          '/history',
          () => const _Rows('history'),
        ).branch('/library').stacked();
      });
      await mount(tester, '/');
      await go(tester, '/history');
      expectOpen('history', 1);

      await back(tester);
      expectOpen('/library', 1);
    });

    testWidgets(
      'opens its tab by a link, and the tab leads to its first page',
      (tester) async {
        register(() {
          MagicRoute.page(
            '/history',
            () => const _Rows('history'),
          ).branch('/library').stacked();
        });
        await mount(tester, '/history');
        expectOpen('history', 1);

        await tab(tester, 1);
        expectOpen('/library', 1);
      },
    );

    testWidgets('push() leaves it in the open tab, as replace() over a pushed '
        'page does; over a first page it takes it home', (tester) async {
      register(() {
        MagicRoute.page('/film', () => const _Rows('film')).stacked();
        MagicRoute.page(
          '/history',
          () => const _Rows('history'),
        ).branch('/library').stacked();
      });
      await mount(tester, '/');
      MagicRoute.push('/history');
      await tester.pumpAndSettle();
      expectOpen('history', 0);
      await back(tester);

      await go(tester, '/film');
      MagicRoute.replace('/history');
      await tester.pumpAndSettle();
      expectOpen('history', 0);
      await back(tester);

      MagicRoute.replace('/history');
      await tester.pumpAndSettle();
      expectOpen('history', 1);
    });

    testWidgets('asks its middleware as its tab opens again', (tester) async {
      register(() {
        MagicRoute.page(
          '/history',
          () => const _Rows('history'),
        ).branch('/library').stacked().middleware(['gate']);
      });
      await mount(tester, '/library');
      await go(tester, '/history');
      expectOpen('history', 1);
      await tab(tester, 0);

      _Gate.isClosed = true;
      await tab(tester, 1);
      expect(find.text('login'), findsOneWidget);
    });

    testWidgets('in / opens there, not in the open tab', (tester) async {
      register(() {
        MagicRoute.page('/help', () => const _Rows('help')).stacked();
        MagicRoute.page(
          '/news',
          () => const _Rows('news'),
        ).branch('/').stacked();
      });
      await mount(tester, '/settings');
      await go(tester, '/help');
      expectOpen('help', 2);

      await go(tester, '/news');
      expectOpen('news', 0);
    });

    testWidgets('may be registered by another group of the shell', (
      tester,
    ) async {
      MagicRoute.group(
        layoutId: 'app',
        prefix: '/plugin',
        layout: (child) => _TabLayout(child: child),
        routes: () {
          MagicRoute.page(
            '/history',
            () => const _Rows('history'),
          ).branch('/library/');
        },
      );
      register(() {});
      await mount(tester, '/plugin/history');

      expectOpen('history', 1);
    });

    testWidgets('may be the not-found page', (tester) async {
      register(() {
        MagicRoute.notFound((path) => _Rows('no $path'))
            .branch('/library')
            .stacked();
        MagicRoute.page('/:slug/notes', (String slug) => _Rows('notes $slug'));
      });
      await mount(tester, '/settings');
      await go(tester, '/gone');
      expectOpen('no /gone', 1);

      // Its pattern takes every path and claims none of them.
      await go(tester, '/help/notes');
      expectOpen('notes help', 0);
    });
  });

  group('the pages below a placed page', () {
    testWidgets('follow it by the longest path, or name their own', (
      tester,
    ) async {
      register(() {
        // Registered before the page they lie below, which changes nothing.
        MagicRoute.page('/history/:id', (String id) => _Rows('entry $id'));
        MagicRoute.page(
          '/history/export/all',
          () => const _Rows('export'),
        ).branch('/settings');
        MagicRoute.page('/history/export/all/csv', () => const _Rows('csv'));
        MagicRoute.page('/historyless', () => const _Rows('historyless'));
        MagicRoute.page(
          '/history',
          () => const _Rows('history'),
        ).branch('/library');
        MagicRoute.page(
          '/library/plans',
          () => const _Rows('plans'),
        ).branch('/settings');
        MagicRoute.page('/library/plans/:id', (String id) => _Rows('plan $id'));
        MagicRoute.page('/library/:id', (String id) => _Rows('book $id'));
      });
      await mount(tester, '/');

      for (final (String path, String label, int branch) in [
        ('/history/7', 'entry 7', 1),
        ('/history/export/all', 'export', 2),
        ('/history/export/all/csv', 'csv', 2),
        ('/historyless', 'historyless', 0),
        ('/library/plans/7', 'plan 7', 2),
        ('/library/7', 'book 7', 1),
      ]) {
        await go(tester, path);
        expectOpen(label, branch);
      }
    });

    testWidgets('leave it for a branch with a longer path', (tester) async {
      MagicRoute.group(
        layout: (child) => _TabLayout(child: child),
        branches: ['/', '/library', '/history/saved'],
        routes: () {
          for (final String path in ['/', '/library', '/history/saved']) {
            MagicRoute.page(path, () => _Rows(path));
          }
          MagicRoute.page(
            '/history',
            () => const _Rows('history'),
          ).branch('/library');
          MagicRoute.page('/history/saved/:id', (String id) => _Rows(id));
        },
      );
      await mount(tester, '/history/saved');
      expectOpen('/history/saved', 2);

      await go(tester, '/history/saved/7');
      expectOpen('7', 2);
      await go(tester, '/history');
      expectOpen('history', 1);
    });

    testWidgets('follow one with a parameter, whatever its name', (
      tester,
    ) async {
      register(() {
        MagicRoute.page('/orders/new', () => const _Rows('new order'));
        MagicRoute.page(
          '/orders/:id',
          (String id) => _Rows('order $id'),
        ).branch('/library');
        MagicRoute.page(
          '/orders/:order/lines',
          (String order) => _Rows('lines $order'),
        );
      });
      await mount(tester, '/orders/7/lines');
      expectOpen('lines 7', 1);

      await go(tester, '/orders/new');
      expectOpen('new order', 0);
    });
  });

  group('registration', () {
    Matcher throwsNaming(List<String> parts) => throwsA(
      isA<StateError>().having(
        (e) => e.message,
        'message',
        allOf([for (final String part in parts) contains(part)]),
      ),
    );

    test('a name that is no branch of the layout stops the build', () {
      register(() {
        MagicRoute.page('/history', () => const SizedBox()).branch('/libary');
      });

      expect(
        () => MagicRouter.instance.routerConfig,
        throwsNaming(['/history', '/libary', '/, /library, /settings']),
      );
    });

    test('the first page of a branch stays in it', () {
      void build(String branch) {
        MagicRouter.reset();
        MagicRoute.group(
          layout: (child) => child,
          branches: ['/', '/library'],
          routes: () {
            MagicRoute.page('/', () => const SizedBox());
            MagicRoute.page('/library', () => const SizedBox()).branch(branch);
          },
        );
        MagicRouter.instance.routerConfig;
      }

      expect(() => build('/'), throwsNaming(['/library', 'branch /,']));
      build('/library');
    });

    test('outside a layout with branches it fails an assertion', () {
      MagicRoute.page('/history', () => const SizedBox()).branch('/library');
      expect(() => MagicRouter.instance.routerConfig, throwsAssertionError);

      MagicRouter.reset();
      MagicRoute.group(
        layout: (child) => child,
        routes: () {
          MagicRoute.page('/help', () => const SizedBox()).branch('/library');
        },
      );
      expect(() => MagicRouter.instance.routerConfig, throwsAssertionError);
    });

    test('an overlay ignores it, as it does stacked()', () {
      register(() {
        MagicRoute.page(
          '/library/add',
          () => const SizedBox(),
        ).overlay(base: '/library').branch('/library');
      });
      MagicRoute.page(
        '/add',
        () => const SizedBox(),
      ).overlay(base: '/library').branch('/gone');

      MagicRouter.instance.routerConfig;
    });
  });
}
