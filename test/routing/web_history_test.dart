import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// What the router tells the browser about its history, on the web.
///
/// The VM has no browser, so [MagicRouter.browserBack] is replaced with a
/// counter and every report the router sends the engine is recorded off
/// `SystemChannels.navigation`. A report with `replace: false` is a NEW
/// browser history entry; `replace: true` overwrites the current one. A real
/// browser answers `history.back()` with the previous entry, which a test
/// plays back through [browserBackTo].
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  late int backs;
  late List<Map<Object?, Object?>> reports;

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
    backs = 0;
    reports = <Map<Object?, Object?>>[];
  });

  void recordReports(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      (MethodCall call) async {
        if (call.method == 'routeInformationUpdated') {
          reports.add(call.arguments as Map<Object?, Object?>);
        }
        return null;
      },
    );
  }

  /// Boots the router as the web build does, with a counting back hook.
  Future<void> pumpWebRouter(WidgetTester tester) async {
    MagicRouter.instance.browserBack = (_) => backs++;
    recordReports(tester);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  RouteInformation reportedInformation() {
    final GoRouter router = MagicRouter.instance.routerConfig;

    return router.routeInformationParser.restoreRouteInformation(
      router.routerDelegate.currentConfiguration,
    )!;
  }

  Future<void> browserBackTo(
    WidgetTester tester,
    RouteInformation entry,
  ) async {
    await MagicRouter.instance.routerConfig.routeInformationProvider
        .didPushRouteInformation(entry);
    await tester.pumpAndSettle();
  }

  void register({bool Function()? canDismiss}) {
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/stock', () => const Text('stock'));
    MagicRoute.page(
      '/stock/sheet',
      () => const SizedBox(
        width: double.infinity,
        height: 200,
        child: Text('sheet'),
      ),
    ).overlay(base: '/stock', canDismiss: canDismiss);
    MagicRoute.page('/detail/:id', (id) => Text('detail $id')).stacked();
    MagicRoute.page('/plain', () => const Text('plain'));
  }

  NavigatorState rootNavigator() =>
      MagicRouter.instance.navigatorKey.currentState!;

  /// `popUntil` that fails instead of spinning when a pop never advances.
  void popToFirst() {
    var calls = 0;
    rootNavigator().popUntil((route) {
      calls++;
      if (calls > 20) throw StateError('popUntil did not advance');

      return route.isFirst;
    });
  }

  /// Opens the sheet over `/stock` and returns the browser entry of `/stock`.
  Future<RouteInformation> openSheet(WidgetTester tester) async {
    MagicRouter.instance.setInitialLocation('/stock');
    await pumpWebRouter(tester);
    final RouteInformation stockEntry = reportedInformation();

    MagicRoute.to('/stock/sheet');
    await tester.pumpAndSettle();
    expect(find.text('sheet'), findsOneWidget);
    expect(reports.last['uri'], '/stock/sheet');
    expect(reports.last['replace'], isFalse);
    reports.clear();

    return stockEntry;
  }

  test('off the web there is no browser history to step', () {
    expect(MagicRouter.instance.browserBack, isNull);
  });

  group('an in-app close of a page the router pushed', () {
    Future<void> expectSteppedBack(
      WidgetTester tester,
      RouteInformation stockEntry,
    ) async {
      expect(backs, 1);
      expect(
        reports,
        isEmpty,
        reason: 'a new entry for /stock would put the sheet behind Back',
      );

      // The browser answers with the entry before, as a popstate.
      await browserBackTo(tester, stockEntry);

      expect(find.text('sheet'), findsNothing);
      expect(find.text('stock'), findsOneWidget);
      expect(backs, 1);
      expect(reports, isEmpty);
    }

    testWidgets('back() steps the browser back once', (tester) async {
      register();
      final RouteInformation stockEntry = await openSheet(tester);

      MagicRoute.back();
      await tester.pumpAndSettle();

      await expectSteppedBack(tester, stockEntry);
    });

    testWidgets('a scrim tap steps the browser back once', (tester) async {
      register();
      final RouteInformation stockEntry = await openSheet(tester);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await expectSteppedBack(tester, stockEntry);
    });

    testWidgets('a scrim tap on a dialog steps the browser back once', (
      tester,
    ) async {
      MagicRoute.page('/', () => const Text('home'));
      MagicRoute.page('/stock', () => const Text('stock'));
      MagicRoute.page(
        '/stock/sheet',
        () => const Center(
          child: SizedBox(width: 300, height: 200, child: Text('sheet')),
        ),
      ).overlay(base: '/stock');
      MagicRoute.useOverlayPresentation(
        (context) => MagicOverlayPresentation.dialog,
      );
      final RouteInformation stockEntry = await openSheet(tester);
      expect(
        ModalRoute.of(tester.element(find.text('sheet'))),
        isA<RawDialogRoute<dynamic>>(),
      );

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(
        find.text('sheet'),
        findsOneWidget,
        reason: 'the browser closes it, not an in-app pop',
      );

      await expectSteppedBack(tester, stockEntry);
    });

    testWidgets('a drag down steps the browser back once', (tester) async {
      register();
      final RouteInformation stockEntry = await openSheet(tester);

      await tester.fling(find.text('sheet'), const Offset(0, 300), 2000);
      await tester.pumpAndSettle();

      await expectSteppedBack(tester, stockEntry);
    });

    testWidgets('a stacked page steps the browser back once', (tester) async {
      register();
      MagicRouter.instance.setInitialLocation('/stock');
      await pumpWebRouter(tester);
      final RouteInformation stockEntry = reportedInformation();
      MagicRoute.to('/detail/1');
      await tester.pumpAndSettle();
      reports.clear();

      MagicRoute.back();
      await tester.pumpAndSettle();

      await expectSteppedBack(tester, stockEntry);
      expect(find.text('detail 1'), findsNothing);
    });
  });

  group('the browser history is left alone', () {
    testWidgets('when the close came from the browser', (tester) async {
      register();
      final RouteInformation stockEntry = await openSheet(tester);

      await browserBackTo(tester, stockEntry);

      expect(find.text('sheet'), findsNothing);
      expect(backs, 0);
      expect(reports, isEmpty);
    });

    testWidgets('when the guard refuses the close', (tester) async {
      register(canDismiss: () => false);
      await openSheet(tester);

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(find.text('sheet'), findsOneWidget);
      expect(backs, 0);
    });

    testWidgets('when the page underneath was never reported', (tester) async {
      // Both moves land in one frame, so `/stock` never got an entry of its
      // own and the entry before the detail page is not the page beneath it.
      register();
      await pumpWebRouter(tester);
      MagicRoute.to('/stock');
      MagicRoute.to('/detail/1');
      await tester.pumpAndSettle();

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(backs, 0);
      expect(find.text('detail 1'), findsNothing);
    });
  });

  group('a pop the app drives keeps go_router\'s synchronous contract', () {
    testWidgets('popUntil over a pushed page terminates', (tester) async {
      register();
      MagicRouter.instance.setInitialLocation('/stock');
      await pumpWebRouter(tester);
      MagicRoute.push('/plain');
      await tester.pumpAndSettle();

      popToFirst();
      await tester.pumpAndSettle();

      expect(find.text('stock'), findsOneWidget);
      expect(find.text('plain'), findsNothing);
    });

    testWidgets('popUntil over a stacked page terminates', (tester) async {
      register();
      MagicRouter.instance.setInitialLocation('/stock');
      await pumpWebRouter(tester);
      MagicRoute.to('/detail/1');
      await tester.pumpAndSettle();

      popToFirst();
      await tester.pumpAndSettle();

      expect(find.text('stock'), findsOneWidget);
    });

    testWidgets('popUntil over an unguarded sheet terminates', (tester) async {
      register();
      await openSheet(tester);

      popToFirst();
      await tester.pumpAndSettle();

      expect(find.text('sheet'), findsNothing);
      expect(find.text('stock'), findsOneWidget);
    });
  });

  group('two closes in one frame', () {
    testWidgets('back() twice steps the browser back once', (tester) async {
      register();
      final RouteInformation stockEntry = await openSheet(tester);

      MagicRoute.back();
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(backs, 1);
      await browserBackTo(tester, stockEntry);
      expect(find.text('stock'), findsOneWidget);
      expect(backs, 1);
    });

    testWidgets('a scrim tap and back() step the browser back once', (
      tester,
    ) async {
      register();
      final RouteInformation stockEntry = await openSheet(tester);

      await tester.tapAt(const Offset(10, 10));
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(backs, 1);
      await browserBackTo(tester, stockEntry);
      expect(find.text('stock'), findsOneWidget);
    });

    testWidgets('back() twice closes a guarded sheet once', (tester) async {
      // Native: the guard's exit runs in a microtask, so both pops reach the
      // same page before either has removed it.
      register(canDismiss: () => true);
      MagicRouter.instance.setInitialLocation('/stock');
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();
      MagicRoute.to('/stock/sheet');
      await tester.pumpAndSettle();

      MagicRoute.back();
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('sheet'), findsNothing);
      expect(find.text('stock'), findsOneWidget);
    });
  });

  group('a pop followed by a navigation in the same handler', () {
    Future<void> openGuardedSheet(WidgetTester tester, {bool web = false}) {
      register(canDismiss: () => true);
      MagicRouter.instance.setInitialLocation('/stock');
      if (web) return openSheet(tester);

      return () async {
        await tester.pumpWidget(
          MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
        );
        await tester.pumpAndSettle();
        MagicRoute.to('/stock/sheet');
        await tester.pumpAndSettle();
      }();
    }

    testWidgets('keeps a stacked page pushed after a guarded sheet', (
      tester,
    ) async {
      await openGuardedSheet(tester);

      rootNavigator().pop();
      MagicRoute.to('/detail/5');
      await tester.pumpAndSettle();

      expect(find.text('sheet'), findsNothing);
      expect(find.text('detail 5'), findsOneWidget);
    });

    testWidgets('keeps a page reached by to() after a guarded sheet', (
      tester,
    ) async {
      await openGuardedSheet(tester);

      rootNavigator().pop();
      MagicRoute.to('/plain');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('plain'), findsOneWidget);
    });

    testWidgets('keeps a page reached after back() steps the browser', (
      tester,
    ) async {
      register();
      final RouteInformation stockEntry = await openSheet(tester);

      MagicRoute.back();
      MagicRoute.to('/detail/5');
      await tester.pumpAndSettle();
      await browserBackTo(tester, stockEntry);

      expect(backs, 1);
      expect(find.text('detail 5'), findsOneWidget);
    });
  });

  testWidgets('two pushes in one frame own no entry', (tester) async {
    // One report carries both, so the entry before the top is not the page
    // beneath it, for either of them.
    register();
    MagicRouter.instance.setInitialLocation('/stock');
    await pumpWebRouter(tester);
    MagicRoute.to('/detail/1');
    MagicRoute.to('/detail/2');
    await tester.pumpAndSettle();

    MagicRoute.back();
    await tester.pumpAndSettle();
    MagicRoute.back();
    await tester.pumpAndSettle();

    expect(backs, 0);
    expect(find.text('stock'), findsOneWidget);
  });

  testWidgets('browser Back from a push of the same location goes through', (
    tester,
  ) async {
    register();
    MagicRouter.instance.setInitialLocation('/stock');
    await pumpWebRouter(tester);
    final RouteInformation stockEntry = reportedInformation();
    MagicRoute.push('/stock');
    await tester.pumpAndSettle();

    await browserBackTo(tester, stockEntry);
    await browserBackTo(tester, stockEntry);

    expect(backs, 0);
    expect(
      MagicRouter
          .instance
          .routerConfig
          .routerDelegate
          .currentConfiguration
          .matches,
      hasLength(1),
    );
  });

  testWidgets('a cold entry reports the base, then the sheet as a new entry', (
    tester,
  ) async {
    register();
    MagicRouter.instance.setInitialLocation('/stock/sheet');
    await pumpWebRouter(tester);

    expect(find.text('sheet'), findsOneWidget);
    expect(
      reports.map((r) => (r['uri'], r['replace'])).toList(),
      <(Object?, Object?)>[('/stock', true), ('/stock/sheet', false)],
    );

    MagicRoute.back();
    await tester.pumpAndSettle();
    expect(backs, 1);

    await browserBackTo(
      tester,
      RouteInformation(uri: Uri.parse('/stock'), state: reports.first['state']),
    );
    expect(find.text('sheet'), findsNothing);
    expect(find.text('stock'), findsOneWidget);
  });

  group('on a fake browser history', () {
    late _FakeBrowser browser;

    /// Boots the router against [browser], which keeps its own entries, so
    /// a step back lands where a browser would put it rather than where the
    /// router assumes it does.
    Future<void> pumpBrowser(WidgetTester tester, {String? initial}) async {
      browser = _FakeBrowser();
      MagicRouter.instance.browserBack = browser.back;
      if (initial != null) MagicRouter.instance.setInitialLocation(initial);
      final GoRouter router = MagicRouter.instance.routerConfig;
      browser.provider = router.routeInformationProvider;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        (MethodCall call) async {
          if (call.method == 'routeInformationUpdated') {
            browser.report(call.arguments as Map<Object?, Object?>);
          }
          return null;
        },
      );
      await tester.pumpWidget(
        WindTheme(
          data: WindThemeData(),
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('back() from a stacked page lands on the page beneath', (
      tester,
    ) async {
      register();
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/detail/1');
      await tester.pumpAndSettle();

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(browser.paths, ['/stock', '/detail/1']);
      expect(browser.index, 0);
      expect(find.text('stock'), findsOneWidget);
      expect(find.text('detail 1'), findsNothing);
    });

    testWidgets('closing a sheet lands on the page beneath', (tester) async {
      register();
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/stock/sheet');
      await tester.pumpAndSettle();

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(browser.paths, ['/stock', '/stock/sheet']);
      expect(browser.index, 0);
      expect(find.text('sheet'), findsNothing);
    });

    testWidgets('a cold entry leaves the base before the sheet', (
      tester,
    ) async {
      register();
      await pumpBrowser(tester, initial: '/stock/sheet');

      expect(browser.paths, ['/stock', '/stock/sheet']);
      expect(browser.index, 1);

      await browser.pressBack(tester);

      expect(find.text('sheet'), findsNothing);
      expect(find.text('stock'), findsOneWidget);
    });

    testWidgets('a query swap on a stacked page gives up its entry', (
      tester,
    ) async {
      // The swap is a replace, which keeps the page key and is reported as a
      // new entry, so the entry before is the page on its old tab.
      register();
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/detail/1');
      await tester.pumpAndSettle();
      MagicRoute.to('/detail/1', query: {'tab': 'b'});
      await tester.pumpAndSettle();

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(browser.backs, 0);
      expect(find.text('detail 1'), findsNothing);
      expect(find.text('stock'), findsOneWidget);
    });

    testWidgets('a query swap over a layout page swaps instead of pushing', (
      tester,
    ) async {
      // The page beneath lives in a layout, whose shell builds after the
      // pushed page, so the last-built location names the page beneath.
      MagicRoute.group(
        layout: (child) => KeyedSubtree(child: child),
        routes: () => MagicRoute.page('/stock', () => const Text('stock')),
      );
      MagicRoute.page('/detail/:id', (id) => Text('detail $id')).stacked();
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/detail/1');
      await tester.pumpAndSettle();
      MagicRoute.to('/detail/1', query: {'tab': 'b'});
      await tester.pumpAndSettle();

      expect(
        MagicRouter
            .instance
            .routerConfig
            .routerDelegate
            .currentConfiguration
            .matches,
        hasLength(2),
        reason: 'the swap replaces the top page; it does not push a second',
      );

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(find.text('detail 1'), findsNothing);
      expect(find.text('stock'), findsOneWidget);
    });

    testWidgets('replace() over a pushed page keeps its entry', (tester) async {
      // The replacement overwrites the entry, so the one before is still the
      // page beneath and one step reaches it.
      register();
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/detail/1');
      await tester.pumpAndSettle();
      MagicRoute.replace('/plain');
      await tester.pumpAndSettle();
      expect(browser.paths, ['/stock', '/plain']);

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(browser.backs, 1);
      expect(browser.index, 0);
      expect(find.text('detail 1'), findsNothing);
      expect(find.text('plain'), findsNothing);
      expect(find.text('stock'), findsOneWidget);
    });

    group('a page opened by to() that replaced the stack', () {
      /// Opens each of [paths] in a frame of its own.
      Future<void> open(WidgetTester tester, List<String> paths) async {
        for (final String path in paths) {
          MagicRoute.to(path);
          await tester.pumpAndSettle();
        }
      }

      Future<void> back(WidgetTester tester) async {
        MagicRoute.back();
        await tester.pumpAndSettle();
      }

      testWidgets('back() steps to the page before', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/plain']);

        await back(tester);

        expect(browser.backs, 1);
        expect(browser.paths, ['/', '/stock', '/plain']);
        expect(browser.index, 1);
        expect(find.text('stock'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 1);

        await browser.pressBack(tester);
        expect(find.text('home'), findsOneWidget);
        expect(find.text('plain'), findsNothing);
      });

      testWidgets('back() after a cleared history never steps', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock']);
        MagicRoute.to('/plain', clearHistory: true);
        await tester.pumpAndSettle();

        await back(tester);
        expect(browser.backs, 0);
        expect(find.text('plain'), findsOneWidget);

        MagicRoute.back(fallback: '/');
        await tester.pumpAndSettle();
        expect(browser.backs, 0);
        expect(find.text('home'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('two back() step twice, one at a time', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/plain']);

        await back(tester);
        expect(browser.index, 1);
        expect(find.text('stock'), findsOneWidget);

        await back(tester);
        expect(browser.backs, 2);
        expect(browser.index, 0);
        expect(browser.paths, ['/', '/stock', '/plain']);
        expect(find.text('home'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('back() twice in one frame steps once', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/plain']);

        MagicRoute.back();
        await back(tester);

        expect(browser.backs, 1);
        expect(browser.index, 1);
        expect(find.text('stock'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 1);
      });

      testWidgets('a to() after back() in one handler waits for the step', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock']);

        MagicRoute.back();
        await open(tester, ['/plain']);

        expect(browser.backs, 1);
        expect(browser.paths, ['/', '/plain']);
        await back(tester);
        expect(browser.index, 0);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a sheet closed over it leaves its step in place', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/stock/sheet']);

        await back(tester);
        expect(find.text('sheet'), findsNothing);
        await back(tester);

        expect(browser.backs, 2);
        expect(browser.index, 0);
        expect(browser.paths, ['/', '/stock', '/stock/sheet']);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('left from a stacked page returns to the whole stack', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester, initial: '/stock');
        await open(tester, ['/detail/1', '/plain']);

        await back(tester);
        expect(find.text('detail 1'), findsOneWidget);
        await back(tester);

        expect(browser.backs, 2);
        expect(browser.index, 0);
        expect(find.text('stock'), findsOneWidget);
      });

      testWidgets('replace() swaps the page and back() steps once', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock']);

        MagicRoute.replace('/plain');
        await tester.pumpAndSettle();
        expect(browser.paths, ['/', '/plain']);
        MagicRoute.replace('/stock');
        await tester.pumpAndSettle();
        expect(browser.paths, ['/', '/stock']);

        await back(tester);

        expect(browser.backs, 1);
        expect(browser.index, 0);
        expect(browser.paths, ['/', '/stock']);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('to() and replace() in one frame keep the page before', (
        tester,
      ) async {
        // One report carries both, so it has to be a new entry: overwriting
        // the current one would lose the page the reader came from.
        register();
        await pumpBrowser(tester);
        MagicRoute.to('/stock');
        MagicRoute.replace('/plain');
        await tester.pumpAndSettle();

        expect(browser.paths, ['/', '/plain']);
        await back(tester);
        expect(browser.backs, 0);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('two to() in one frame are not stepped over', (tester) async {
        register();
        await pumpBrowser(tester);
        MagicRoute.to('/stock');
        MagicRoute.to('/plain');
        await tester.pumpAndSettle();
        expect(browser.paths, ['/', '/plain']);

        await back(tester);

        expect(browser.backs, 0);
        expect(find.text('plain'), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('back() before the page was reported does not step', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        MagicRoute.to('/stock');
        await back(tester);

        expect(browser.backs, 0);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('after the browser moved, back() goes the old way', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/plain']);

        // Back: the reader is on /stock, whose claim the browser's own move
        // took away. The record still names /stock, as before this change.
        await browser.pressBack(tester);
        expect(find.text('stock'), findsOneWidget);
        await back(tester);
        expect(browser.backs, 0);
        expect(find.text('stock'), findsOneWidget);
        await back(tester);
        expect(browser.backs, 0);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('after the browser went Back and Forward, back() lands on '
          'the page before', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/plain']);
        await browser.pressBack(tester);
        await browser.pressForward(tester);
        expect(find.text('plain'), findsOneWidget);

        await back(tester);

        expect(browser.backs, 0);
        expect(find.text('stock'), findsOneWidget);
      });

      testWidgets('Forward after a step leaves the history as the step did', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/plain']);
        await back(tester);
        expect(MagicRouter.instance.historyDepth, 1);

        await browser.pressForward(tester);
        expect(find.text('plain'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 1);

        // The record there is names the page before the one stepped back to.
        await back(tester);
        expect(browser.backs, 1);
        expect(find.text('home'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('Forward over two entries after two steps leaves back() its '
          'fallback', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/plain']);
        await back(tester);
        await back(tester);

        browser.traverse(2);
        await tester.pumpAndSettle();
        expect(find.text('plain'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);

        await back(tester);
        expect(find.text('plain'), findsOneWidget);
        MagicRoute.back(fallback: '/stock');
        await tester.pumpAndSettle();

        expect(browser.backs, 2);
        expect(find.text('stock'), findsOneWidget);
      });

      testWidgets('browser Back to an equal page adds no record', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/']);
        await back(tester);
        expect(find.text('stock'), findsOneWidget);

        await browser.pressBack(tester);
        expect(browser.index, 0);
        expect(MagicRouter.instance.historyDepth, 1);
        await back(tester);

        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('nor when the equal page was left before the browser moved', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock']);
        await browser.pressBack(tester);
        await browser.pressForward(tester);
        await open(tester, ['/']);
        await back(tester);
        expect(find.text('stock'), findsOneWidget);

        await browser.pressBack(tester);
        expect(browser.index, 0);
        expect(MagicRouter.instance.historyDepth, 1);
        await back(tester);

        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('nor when a raw go_router go() left the equal page', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        MagicRouter.instance.routerConfig.go('/stock');
        await tester.pumpAndSettle();
        await open(tester, ['/']);
        await back(tester);
        expect(find.text('stock'), findsOneWidget);

        await browser.pressBack(tester);

        expect(browser.index, 0);
        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('nor when an in-app pop left the equal page', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/detail/1']);
        rootNavigator().pop();
        await tester.pumpAndSettle();
        await open(tester, ['/stock', '/']);
        await back(tester);
        expect(find.text('stock'), findsOneWidget);

        await browser.pressBack(tester);

        expect(find.text('home'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 1);
      });

      testWidgets('nor does a redirect the app made followed by a refresh', (
        tester,
      ) async {
        // The redirect reaches the page the step left, as a new entry the
        // provider's listeners hear of only at the next refresh.
        String? target;
        Kernel.register('gate', () => _RedirectTo(() => target));
        MagicRoute.page('/', () => const Text('home')).middleware(['gate']);
        MagicRoute.page('/plain', () => const Text('plain'));
        await pumpBrowser(tester);
        await open(tester, ['/plain']);
        await back(tester);
        expect(find.text('home'), findsOneWidget);

        target = '/plain';
        MagicRouter.instance.routerConfig.refresh();
        await tester.pumpAndSettle();
        expect(find.text('plain'), findsOneWidget);
        expect(browser.paths, ['/', '/plain']);
        MagicRouter.instance.routerConfig.refresh();
        await tester.pumpAndSettle();

        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('a refresh between to() and back() keeps the step', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        MagicRoute.to('/stock');
        MagicRouter.instance.routerConfig.refresh();
        await tester.pumpAndSettle();
        MagicRouter.instance.routerConfig.refresh();
        await tester.pumpAndSettle();

        await back(tester);

        expect(browser.backs, 1);
        expect(browser.index, 0);
        expect(find.text('home'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('a refresh after a step keeps the next step', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/plain']);
        await back(tester);
        MagicRouter.instance.routerConfig.refresh();
        await tester.pumpAndSettle();
        expect(MagicRouter.instance.historyDepth, 1);

        await back(tester);

        expect(browser.backs, 2);
        expect(browser.index, 0);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a refresh after a step adds no record', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/']);
        await back(tester);
        expect(MagicRouter.instance.historyDepth, 0);

        MagicRouter.instance.routerConfig.refresh();
        await tester.pumpAndSettle();

        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('a refresh after an in-app pop adds no record', (
        tester,
      ) async {
        // The pop is reported without a word to the provider's listeners, so
        // the refresh is the first they hear of the new entry.
        register();
        await pumpBrowser(tester);
        await open(tester, ['/detail/1', '/']);
        await back(tester);
        expect(find.text('detail 1'), findsOneWidget);
        rootNavigator().pop();
        await tester.pumpAndSettle();

        MagicRouter.instance.routerConfig.refresh();
        await tester.pumpAndSettle();

        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('a step onto a page whose fragment the browser dropped '
          'consumes the record', (tester) async {
        register();
        await pumpBrowser(tester);
        browser.readBack = (uri) => uri.removeFragment();
        await open(tester, ['/stock#faq', '/plain']);

        await back(tester);
        expect(find.text('stock'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 1);

        await back(tester);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a step onto a page whose query the browser encoded '
          'consumes the record', (tester) async {
        register();
        await pumpBrowser(tester);
        browser.readBack = (uri) =>
            Uri.parse(uri.toString().replaceAll("'", '%27'));
        await open(tester, ["/stock?q=it's", '/plain']);

        await back(tester);
        expect(find.text('stock'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 1);

        await back(tester);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('replace() overwrites a page whose query the browser '
          'encoded', (tester) async {
        register();
        await pumpBrowser(tester);
        browser.readBack = (uri) =>
            Uri.parse(uri.toString().replaceAll("'", '%27'));
        await open(tester, ["/stock?q=it's", '/plain']);
        await back(tester);

        MagicRoute.replace('/plain');
        await tester.pumpAndSettle();
        expect(browser.paths, ['/', '/plain', '/plain']);
        expect(browser.index, 1);

        await back(tester);
        expect(browser.backs, 2);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('replace() leaves no page behind whose fragment the browser '
          'dropped', (tester) async {
        register();
        await pumpBrowser(tester);
        browser.readBack = (uri) => uri.removeFragment();
        await open(tester, ['/stock#faq', '/plain']);
        await back(tester);

        MagicRoute.replace('/plain');
        await tester.pumpAndSettle();
        expect(browser.paths[browser.index], '/plain');
        expect(find.text('plain'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 1);

        await back(tester);
        expect(find.text('home'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('a replace() after an unanswered step and an in-app pop '
          'does not throw', (tester) async {
        register();
        await pumpBrowser(tester, initial: '/stock');
        await open(tester, ['/detail/1']);
        browser.isDeaf = true;
        MagicRoute.back();
        rootNavigator().pop();
        await tester.pump();
        await tester.pump();

        MagicRoute.replace('/plain');
        await tester.pumpAndSettle(const Duration(milliseconds: 1100));

        expect(tester.takeException(), isNull);
        expect(find.text('plain'), findsOneWidget);
      });

      testWidgets('Forward onto a pushed page after replace() closes it in '
          'the app', (tester) async {
        // The entry before the pushed page now holds the replacement.
        register();
        await pumpBrowser(tester, initial: '/stock');
        await open(tester, ['/detail/1']);
        await back(tester);
        MagicRoute.replace('/plain');
        await tester.pumpAndSettle();
        expect(browser.paths, ['/plain', '/detail/1']);
        await browser.pressForward(tester);
        expect(find.text('detail 1'), findsOneWidget);

        await back(tester);

        expect(browser.backs, 1);
        expect(find.text('stock'), findsOneWidget);
        expect(find.text('plain'), findsNothing);
      });

      testWidgets('a middleware redirect on the way is stepped over', (
        tester,
      ) async {
        Kernel.register('to-plain', () => _RedirectTo(() => '/plain'));
        register();
        MagicRoute.page(
          '/gated',
          () => const Text('gated'),
        ).middleware(['to-plain']);
        await pumpBrowser(tester);
        await open(tester, ['/stock', '/gated']);
        expect(find.text('plain'), findsOneWidget);
        expect(browser.paths, ['/', '/stock', '/plain']);

        await back(tester);
        expect(browser.backs, 1);
        expect(browser.index, 1);
        expect(find.text('stock'), findsOneWidget);
        await back(tester);
        expect(browser.backs, 2);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a redirect of the page stepped back to does not loop', (
        tester,
      ) async {
        String? target;
        Kernel.register('gate', () => _RedirectTo(() => target));
        register();
        MagicRoute.page(
          '/gated',
          () => const Text('gated'),
        ).middleware(['gate']);
        await pumpBrowser(tester);
        await open(tester, ['/gated', '/stock']);
        target = '/plain';

        await back(tester);
        expect(browser.backs, 1);
        expect(find.text('plain'), findsOneWidget);

        await back(tester);
        expect(browser.backs, 1);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('reset() before the page was reported throws nothing', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        MagicRoute.to('/stock');

        MagicRouter.reset();
        await tester.pumpWidget(const SizedBox());
        await tester.pump();

        expect(tester.takeException(), isNull);
      });

      testWidgets('replace() then to() in one frame share an entry and are '
          'not stepped over', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/stock']);
        MagicRoute.replace('/detail/9');
        MagicRoute.to('/plain');
        await tester.pumpAndSettle();
        expect(browser.paths, ['/', '/plain']);

        // The history names the page last built, as it did before.
        await back(tester);
        expect(browser.backs, 0);
        expect(find.text('stock'), findsOneWidget);
        await back(tester);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a raw go_router go() to the same page takes the step away', (
        tester,
      ) async {
        // The second /plain is the same stack as the claimed one, but the
        // entry before it is /detail/9.
        register();
        await pumpBrowser(tester);
        await open(tester, ['/plain']);
        final GoRouter router = MagicRouter.instance.routerConfig;
        router.go('/detail/9');
        await tester.pumpAndSettle();
        router.go('/plain');
        await tester.pumpAndSettle();

        await back(tester);

        expect(browser.backs, 0);
        expect(find.text('home'), findsOneWidget);
        expect(find.text('detail 9'), findsNothing);
      });

      testWidgets('a to() after a raw go_router go() steps to that page', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/plain']);
        MagicRouter.instance.routerConfig.go('/detail/9');
        await tester.pumpAndSettle();
        await open(tester, ['/stock']);

        await back(tester);

        expect(browser.backs, 1);
        expect(browser.index, 2);
        expect(find.text('detail 9'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 1);
      });

      testWidgets('a browser move before the page was reported is not taken '
          'for its entry', (tester) async {
        // The browser goes back to the first of three equal entries in the
        // frame the page would have been reported in; nothing precedes it.
        register();
        await pumpBrowser(tester);
        await open(tester, ['/']);
        expect(browser.paths, ['/', '/']);

        MagicRoute.to('/');
        browser.traverse(-1);
        await tester.pumpAndSettle();
        expect(browser.index, 0);

        await back(tester);
        expect(browser.backs, 0);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a dialog over it is closed before the page is left', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/plain']);
        unawaited(
          showDialog<void>(
            context: rootNavigator().context,
            builder: (_) => const Text('dialog'),
          ),
        );
        await tester.pumpAndSettle();

        await back(tester);
        expect(browser.backs, 0);
        expect(find.text('dialog'), findsNothing);
        expect(find.text('plain'), findsOneWidget);

        await back(tester);
        expect(browser.backs, 1);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a guard on the page is asked by the go, not by a step', (
        tester,
      ) async {
        var canLeave = false;
        register(canDismiss: () => canLeave);
        await pumpBrowser(tester);
        await open(tester, ['/stock']);
        MagicRoute.replace('/stock/sheet');
        await tester.pumpAndSettle();

        await back(tester);
        expect(browser.backs, 0);
        expect(find.text('sheet'), findsOneWidget);

        canLeave = true;
        MagicRoute.back(fallback: '/');
        await tester.pumpAndSettle();
        expect(browser.backs, 0);
        expect(find.text('home'), findsOneWidget);
      });

      testWidgets('a step given up leaves the page and keeps the record', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester);
        await open(tester, ['/plain']);
        browser.isDeaf = true;

        MagicRoute.back();
        await tester.pump(const Duration(milliseconds: 1100));
        await tester.pumpAndSettle();

        expect(browser.backs, 1);
        expect(find.text('plain'), findsOneWidget);
        expect(browser.paths, ['/', '/plain']);
        expect(MagicRouter.instance.historyDepth, 1);

        browser.isDeaf = false;
        await back(tester);

        expect(browser.backs, 2);
        expect(browser.index, 0);
        expect(find.text('home'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);
      });

      testWidgets('steps back past the bound of the history', (tester) async {
        register();
        await pumpBrowser(tester);
        await open(tester, [
          for (var i = 0; i < 30; i++) ...['/stock', '/plain'],
        ]);
        expect(MagicRouter.instance.historyDepth, 50);

        for (var i = 0; i < 50; i++) {
          await back(tester);
          expect(find.text(i.isEven ? 'stock' : 'plain'), findsOneWidget);
        }

        expect(MagicRouter.instance.historyDepth, 0);
        final int backs = browser.backs;
        await back(tester);
        expect(browser.backs, backs, reason: 'no record is left to step to');
      });

      testWidgets('steps across two layout shells', (tester) async {
        MagicRoute.group(
          layout: (child) => Column(children: [const Text('app'), child]),
          layoutId: 'app',
          routes: () {
            MagicRoute.page('/settings', () => const Text('settings'));
          },
        );
        MagicRoute.group(
          layout: (child) => Row(children: [const Text('guest'), child]),
          layoutId: 'guest',
          routes: () {
            MagicRoute.page('/auth/login', () => const Text('login'));
            MagicRoute.page('/auth/register', () => const Text('register'));
          },
        );
        await pumpBrowser(tester, initial: '/settings');
        await open(tester, ['/auth/login']);
        MagicRoute.replace('/auth/register');
        await tester.pumpAndSettle();
        MagicRoute.replace('/auth/login');
        await tester.pumpAndSettle();
        expect(find.text('guest'), findsOneWidget);
        expect(browser.paths, ['/settings', '/auth/login']);

        await back(tester);

        expect(browser.backs, 1);
        expect(browser.index, 0);
        expect(browser.paths, ['/settings', '/auth/login']);
        expect(find.text('app'), findsOneWidget);
        expect(find.text('settings'), findsOneWidget);
      });
    });

    for (final bool hasBranches in [false, true]) {
      testWidgets('to() and back() in one frame leave the browser history alone'
          '${hasBranches ? ', into a layout with branches' : ''}', (
        tester,
      ) async {
        register();
        MagicRoute.group(
          layout: (child) => child,
          branches: hasBranches ? ['/shop'] : const [],
          routes: () =>
              MagicRoute.page('/shop', () => const Text('shop')).stacked(),
        );
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.to('/plain');
        await tester.pumpAndSettle();

        MagicRoute.to('/shop');
        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(find.text('plain'), findsOneWidget);
        expect(find.text('shop'), findsNothing);
        expect(browser.paths, ['/stock', '/plain']);
        expect(browser.index, 1);

        // The next page owns its entry, and the record of `/stock` still holds.
        MagicRoute.to('/shop');
        await tester.pumpAndSettle();
        expect(browser.paths, ['/stock', '/plain', '/shop']);
        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(find.text('plain'), findsOneWidget);
        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(find.text('stock'), findsOneWidget);
        expect(browser.index, 0);
        expect(browser.paths, ['/stock', '/plain', '/shop']);
      });
    }

    testWidgets('two to() and a back() in one frame leave the first page', (
      tester,
    ) async {
      register();
      await pumpBrowser(tester, initial: '/stock');

      MagicRoute.to('/plain');
      MagicRoute.to('/detail/1');
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(find.text('plain'), findsOneWidget);
      expect(find.text('detail 1'), findsNothing);
      expect(browser.paths, ['/stock', '/plain']);
    });

    testWidgets('to() to a sheet and back() in one frame ask its guard', (
      tester,
    ) async {
      bool isFree = false;
      register(canDismiss: () => isFree);
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/plain');
      await tester.pumpAndSettle();

      MagicRoute.to('/stock/sheet');
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsOneWidget);
      expect(browser.paths, ['/stock', '/plain', '/stock/sheet']);

      isFree = true;
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsNothing);

      MagicRoute.to('/stock/sheet');
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsNothing);
      expect(find.text('plain'), findsOneWidget);
    });

    testWidgets('a navigation deferred over a guarded sheet waits for the '
        'step back it raced', (tester) async {
      register(canDismiss: () => true);
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/stock/sheet');
      await tester.pumpAndSettle();

      MagicRoute.to('/detail/5');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(browser.backs, 1);
      expect(find.text('sheet'), findsNothing);
      expect(find.text('detail 5'), findsOneWidget);
    });

    group('back() in the frame of several navigations', () {
      for (final (String name, VoidCallback act) in [
        (
          'two pushes and two back()',
          () {
            MagicRoute.push('/detail/1');
            MagicRoute.push('/detail/2');
            MagicRoute.back();
            MagicRoute.back();
          },
        ),
        (
          'a push, a replace() and a back()',
          () {
            MagicRoute.push('/detail/1');
            MagicRoute.replace('/detail/2');
            MagicRoute.back();
          },
        ),
        (
          'a push, a sign-out and a back()',
          () {
            MagicRoute.push('/detail/1');
            Auth.stateNotifier.value++;
            MagicRoute.back();
          },
        ),
        (
          'a to() that replaces the stack and a back()',
          () {
            MagicRoute.to('/stock');
            MagicRoute.back();
          },
        ),
      ]) {
        testWidgets('$name leave the browser history alone', (tester) async {
          Auth.fake();
          addTearDown(Auth.unfake);
          register();
          await pumpBrowser(tester, initial: '/stock');
          MagicRoute.to('/plain');
          await tester.pumpAndSettle();

          act();
          await tester.pumpAndSettle();

          expect(find.text('plain'), findsOneWidget);
          expect(find.textContaining('detail'), findsNothing);
          expect(browser.paths, ['/stock', '/plain']);
          expect(browser.index, 1);

          // The record of `/stock` still names the entry before.
          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('stock'), findsOneWidget);
          expect(browser.paths, ['/stock', '/plain']);
          expect(browser.index, 0);
        });
      }

      testWidgets('an entry the browser has left since is not taken for its '
          'own', (tester) async {
        register();
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.to('/plain');
        await tester.pumpAndSettle();
        final GoRouter router = MagicRouter.instance.routerConfig;
        router.go('/stock');
        await tester.pumpAndSettle();

        router.go('/plain');
        MagicRoute.push('/detail/1');
        MagicRoute.back();
        await tester.pumpAndSettle();

        expect(find.text('plain'), findsOneWidget);
        expect(browser.paths, ['/stock', '/plain', '/stock', '/plain']);
      });

      testWidgets('to() the page beneath and back() stay on the pushed page', (
        tester,
      ) async {
        register();
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.push('/plain');
        await tester.pumpAndSettle();

        MagicRoute.to('/stock');
        MagicRoute.back();
        await tester.pumpAndSettle();

        expect(find.text('plain'), findsOneWidget);
        expect(MagicRouter.instance.historyDepth, 0);
        expect(browser.paths, ['/stock', '/plain']);
        expect(browser.index, 1);

        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(find.text('stock'), findsOneWidget);
        expect(browser.index, 0);
      });

      testWidgets('to() and back() on a guarded sheet stay on the sheet', (
        tester,
      ) async {
        register(canDismiss: () => true);
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.to('/stock/sheet');
        await tester.pumpAndSettle();

        MagicRoute.to('/plain');
        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(find.text('sheet'), findsOneWidget);
        expect(find.text('plain'), findsNothing);
        expect(browser.backs, 0);
        expect(browser.paths, ['/stock', '/stock/sheet']);

        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(find.text('sheet'), findsNothing);
        expect(find.text('stock'), findsOneWidget);
      });

      testWidgets('back(), to() and back() leave the page the first one goes '
          'to', (tester) async {
        register();
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.to('/detail/1');
        await tester.pumpAndSettle();

        MagicRoute.back();
        MagicRoute.to('/plain');
        MagicRoute.back();
        await tester.pumpAndSettle();

        expect(find.text('stock'), findsOneWidget);
        expect(browser.backs, 1);
        expect(browser.paths, ['/stock', '/detail/1']);
      });
    });

    testWidgets('back() closes a dialog over a page that owns its entry', (
      tester,
    ) async {
      register();
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/detail/1');
      await tester.pumpAndSettle();
      unawaited(
        showDialog<void>(
          context: rootNavigator().context,
          builder: (_) => const Text('dialog'),
        ),
      );
      await tester.pumpAndSettle();

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('dialog'), findsNothing);
      expect(find.text('detail 1'), findsOneWidget);
      expect(browser.backs, 0);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(browser.backs, 1);
      expect(find.text('stock'), findsOneWidget);
    });

    for (final bool isInLayout in [true, false]) {
      testWidgets('back() under a loading overlay leaves the page '
          '${isInLayout ? 'in' : 'outside'} a layout, and closeLoading() after '
          'it closes nothing else', (tester) async {
        void pages() {
          MagicRoute.page('/stock', () => const Text('stock'));
          MagicRoute.page('/detail/:id', (String id) => Text('detail $id'));
        }

        if (isInLayout) {
          MagicRoute.group(layout: (Widget child) => child, routes: pages);
        } else {
          pages();
        }
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.push('/detail/1');
        await tester.pumpAndSettle();
        MagicFeedback.showLoading(message: 'saving');
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('saving'), findsOneWidget);

        MagicRoute.back();
        MagicFeedback.closeLoading();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('saving'), findsNothing);
        expect(MagicFeedback.isLoading, isFalse);
        expect(find.text('detail 1'), findsNothing);
        expect(find.text('stock'), findsOneWidget);
        expect(browser.paths, ['/stock', '/detail/1']);
        expect(browser.index, 0);
      });
    }

    testWidgets('a step given up leaves the page; a late answer closes it', (
      tester,
    ) async {
      register();
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/stock/sheet');
      await tester.pumpAndSettle();
      browser.answerAfter = const Duration(seconds: 2);

      MagicRoute.back();
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump();

      // Given up: nothing closed in the app, so no entry was added that the
      // late answer could step back past.
      expect(find.text('sheet'), findsOneWidget);
      expect(browser.paths, ['/stock', '/stock/sheet']);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text('sheet'), findsNothing);
      expect(find.text('stock'), findsOneWidget);
      expect(browser.paths, ['/stock', '/stock/sheet']);
      expect(browser.index, 0);
    });

    testWidgets('a drag whose step is given up slides the sheet back up', (
      tester,
    ) async {
      register();
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/stock/sheet');
      await tester.pumpAndSettle();
      browser.answerAfter = const Duration(seconds: 5);

      await tester.fling(find.text('sheet'), const Offset(0, 300), 2000);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();

      expect(browser.backs, 1);
      final ModalRoute<dynamic> sheet = ModalRoute.of(
        tester.element(find.text('sheet')),
      )!;
      expect(sheet.isCurrent, isTrue);
      expect(sheet.animation!.value, 1.0);

      // Let the late answer land so no timer outlives the test.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsNothing);
    });

    testWidgets('a panel that blocks the pop keeps the scrim off the browser', (
      tester,
    ) async {
      var invoked = 0;
      MagicRoute.page('/stock', () => const Text('stock'));
      MagicRoute.page(
        '/stock/form',
        () => PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) => invoked++,
          child: const SizedBox(
            width: double.infinity,
            height: 200,
            child: Text('form'),
          ),
        ),
      ).overlay(base: '/stock');
      await pumpBrowser(tester, initial: '/stock');
      MagicRoute.to('/stock/form');
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(browser.backs, 0);
      expect(invoked, 1);
      expect(find.text('form'), findsOneWidget);
      expect(browser.index, 1);
    });

    group('backTo()', () {
      /// `/stock` with three detail pages pushed one frame apart, so each
      /// owns the browser entry its push added.
      Future<void> openDetails(WidgetTester tester) async {
        await pumpBrowser(tester, initial: '/stock');
        for (final String id in ['1', '2', '3']) {
          MagicRoute.to('/detail/$id');
          await tester.pumpAndSettle();
        }
        expect(browser.index, 3);
      }

      testWidgets('steps the browser back past every page above in one go', (
        tester,
      ) async {
        register();
        await openDetails(tester);

        MagicRoute.backTo('/detail/1');
        await tester.pumpAndSettle();

        expect(browser.backs, 1);
        expect(browser.index, 1);
        expect(browser.paths, [
          '/stock',
          '/detail/1',
          '/detail/2',
          '/detail/3',
        ]);
        expect(find.text('detail 1'), findsOneWidget);
        expect(find.text('detail 3'), findsNothing);
      });

      testWidgets('reaches the page the stack started from', (tester) async {
        register();
        await openDetails(tester);

        MagicRoute.backTo('/stock');
        await tester.pumpAndSettle();

        expect(browser.backs, 1);
        expect(browser.index, 0);
        expect(find.text('stock'), findsOneWidget);
      });

      testWidgets('a refusing guard leaves the browser where it is', (
        tester,
      ) async {
        register(canDismiss: () => false);
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.to('/detail/1');
        await tester.pumpAndSettle();
        MagicRoute.to('/stock/sheet');
        await tester.pumpAndSettle();

        MagicRoute.backTo('/stock');
        await tester.pumpAndSettle();

        expect(browser.backs, 0);
        expect(browser.index, 2);
        expect(find.text('sheet'), findsOneWidget);
      });

      testWidgets('a granting guard is asked again when the browser restores', (
        tester,
      ) async {
        // The sheet also polls its guard while it builds and animates, so only
        // an ask made between frames is the router's.
        var asked = 0;
        register(
          canDismiss: () {
            if (SchedulerBinding.instance.schedulerPhase ==
                SchedulerPhase.idle) {
              asked++;
            }

            return true;
          },
        );
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.to('/detail/1');
        await tester.pumpAndSettle();
        MagicRoute.to('/stock/sheet');
        await tester.pumpAndSettle();
        asked = 0;

        MagicRoute.backTo('/stock');
        expect(asked, 1);
        await tester.pumpAndSettle();

        expect(browser.backs, 1);
        expect(browser.index, 0);
        expect(find.text('stock'), findsOneWidget);
        expect(asked, 2, reason: 'once before the step, once on the restore');
      });

      testWidgets('twice in one frame steps the browser once', (tester) async {
        register();
        await openDetails(tester);

        MagicRoute.backTo('/detail/1');
        MagicRoute.backTo('/stock');
        await tester.pumpAndSettle();

        expect(browser.backs, 1);
        expect(browser.index, 1);
        expect(find.text('detail 1'), findsOneWidget);
      });

      testWidgets('does nothing while a step back is in flight', (
        tester,
      ) async {
        register();
        await openDetails(tester);

        MagicRoute.back();
        MagicRoute.backTo('/stock');
        await tester.pumpAndSettle();

        expect(browser.backs, 1);
        expect(browser.index, 2);
        expect(find.text('detail 2'), findsOneWidget);
      });

      testWidgets('closes in the app when a page above owns no entry', (
        tester,
      ) async {
        // Both pushes land in one frame, so one entry carries them and the
        // entry before the top is not the page beneath it.
        register();
        await pumpBrowser(tester, initial: '/stock');
        MagicRoute.to('/detail/1');
        MagicRoute.to('/detail/2');
        await tester.pumpAndSettle();

        MagicRoute.backTo('/stock');
        await tester.pumpAndSettle();

        expect(browser.backs, 0);
        expect(find.text('stock'), findsOneWidget);
        expect(find.text('detail 2'), findsNothing);
      });
    });

    for (final bool isBranched in [false, true]) {
      group('Back and Forward ask the guards of every page they show, '
          '${isBranched ? 'with' : 'without'} branches', () {
        /// Every page body built, in order.
        final List<String> builds = <String>[];
        late FakeLogManager log;

        Text build(String label) {
          builds.add(label);

          return Text(label);
        }

        setUp(() {
          _Keeper.answers.clear();
          _Keeper.asked.clear();
          builds.clear();
          log = Log.fake();
          Kernel.register('keeper', () => _Keeper());
          Auth.fake();
        });

        tearDown(Auth.unfake);

        void registerKept({bool Function()? canDismiss}) {
          MagicRoute.page('/login', () => build('login'));
          MagicRoute.page(
            '/stock/sheet',
            () => SizedBox(height: 200, child: build('sheet')),
          ).overlay(base: '/stock', canDismiss: canDismiss);
          MagicRoute.group(
            layout: (child) => child,
            branches: isBranched ? const ['/', '/stock'] : const [],
            middleware: ['keeper'],
            routes: () {
              MagicRoute.page('/', () => build('home'));
              MagicRoute.page('/plain', () => build('plain'));
              MagicRoute.page('/stock', () => build('stock'));
              MagicRoute.page(
                '/stock/:id',
                (String id) => build('item $id'),
              ).stacked();
            },
          );
        }

        /// Opens each of [paths] after [initial], then forgets what was asked
        /// and built on the way.
        Future<void> visit(
          WidgetTester tester,
          String initial, [
          List<String> paths = const [],
        ]) async {
          await pumpBrowser(tester, initial: initial);
          for (final String path in paths) {
            MagicRoute.to(path);
            await tester.pumpAndSettle();
          }
          _Keeper.asked.clear();
          builds.clear();
        }

        List<String> warnings() => [
          for (final entry in log.entries)
            if (entry.message.contains('failed')) entry.message,
        ];

        String address() => browser.entries[browser.index].uri.toString();

        testWidgets('a page let through is asked once and shows as it was', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/stock/2']);
          final List<String> entries = browser.paths;
          final Element first = tester.element(
            find.text('item 1', skipOffstage: false),
          );

          await browser.pressBack(tester);
          expect(_Keeper.asked, ['/stock', '/stock/1']);
          expect(
            tester.element(find.text('item 1')),
            same(first),
            reason: 'the page is not opened anew',
          );
          expect(builds, isNot(contains('item 2')));
          expect(browser.paths, entries);

          _Keeper.asked.clear();
          await browser.pressForward(tester);
          expect(_Keeper.asked, ['/stock', '/stock/1', '/stock/2']);
          expect(find.text('item 2'), findsOneWidget);
          expect(browser.paths, entries);
          expect(browser.index, 2);

          // Each page still owns its entry, so back() steps the browser.
          MagicRoute.backTo('/stock');
          await tester.pumpAndSettle();
          expect(browser.backs, 1);
          expect(browser.index, 0);
          expect(browser.paths, entries);
          expect(find.text('stock'), findsOneWidget);
        });

        testWidgets('to() and back() in one frame keep the record when the '
            'page left throws', (tester) async {
          registerKept();
          await visit(tester, '/stock');
          _Keeper.answers['/stock'] = () => throw StateError('broken');

          MagicRoute.to('/plain');
          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('plain'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 1);

          _Keeper.answers.clear();
          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('stock'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 0);
        });

        testWidgets('a pushed page that redirects sends Forward on', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1']);
          await browser.pressBack(tester);
          _Keeper.answers['/stock/1'] = () => '/login';
          _Keeper.asked.clear();
          builds.clear();

          await browser.pressForward(tester);

          expect(find.text('login'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(_Keeper.asked, ['/stock', '/stock/1']);
          expect(address(), '/login');
        });

        testWidgets('a pushed page that redirects sends Back on', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () => '/login';

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(_Keeper.asked, ['/stock', '/stock/1']);
          expect(address(), '/login');
        });

        testWidgets('a page beneath the top one that redirects counts too', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/stock/2', '/plain']);
          _Keeper.answers['/stock/1'] = () => '/login';

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(builds, ['login']);
          expect(_Keeper.asked, ['/stock', '/stock/1']);
        });

        testWidgets('a pushed page that redirects to the page beneath it', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () => '/stock';

          await browser.pressBack(tester);

          expect(find.text('stock'), findsOneWidget);
          expect(find.text('item 1', skipOffstage: false), findsNothing);
          expect(builds, isNot(contains('item 1')));
          expect(_Keeper.asked, ['/stock', '/stock/1']);
          expect(address(), '/stock');
          expect(MagicRouter.instance.topLocation, '/stock');
          expect(MagicRouter.instance.routerConfig.canPop(), isFalse);
        });

        testWidgets('a pushed page that redirects there over another page', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () => '/';
          _Keeper.answers['/'] = () => '/stock';

          await browser.pressBack(tester);

          expect(find.text('stock'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(_Keeper.asked, ['/stock', '/stock/1', '/']);
        });

        testWidgets(
          'a pushed page that redirects to another one of the stack',
          (tester) async {
            registerKept();
            await visit(tester, '/stock', ['/stock/1', '/stock/2', '/plain']);
            _Keeper.answers['/stock/2'] = () => '/stock/1';

            await browser.pressBack(tester);

            expect(find.text('item 1'), findsOneWidget);
            expect(builds, isNot(contains('item 2')));
            expect(_Keeper.asked, ['/stock', '/stock/1', '/stock/2']);
          },
        );

        testWidgets('a pushed page that throws leaves Forward where it was', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1']);
          await browser.pressBack(tester);
          final Element stock = tester.element(find.text('stock'));
          _Keeper.answers['/stock/1'] = () => throw StateError('broken');
          _Keeper.asked.clear();
          builds.clear();

          await browser.pressForward(tester);

          expect(tester.element(find.text('stock')), same(stock));
          expect(builds, isNot(contains('item 1')));
          expect(_Keeper.asked, ['/stock', '/stock/1']);
          expect(address(), '/stock');
          expect(warnings(), [
            allOf(contains('/stock/1 failed'), contains('broken')),
          ]);
        });

        testWidgets('a pushed page that throws leaves Back where it was', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () => throw StateError('broken');

          await browser.pressBack(tester);

          expect(find.text('plain'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(_Keeper.asked, ['/stock', '/stock/1']);
          expect(address(), '/plain');
          expect(warnings(), hasLength(1));
        });

        testWidgets('a page at the base that throws leaves Back where it was', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/plain']);
          _Keeper.answers['/stock'] = () => throw StateError('broken');

          await browser.pressBack(tester);

          expect(find.text('plain'), findsOneWidget);
          expect(builds, isNot(contains('stock')));
          expect(_Keeper.asked, ['/stock']);
          expect(address(), '/plain');
          expect(warnings(), [contains('/stock failed')]);
        });

        testWidgets('a redirect target that throws shows no refused page', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () => '/';
          _Keeper.answers['/'] = () => throw StateError('broken');

          await browser.pressBack(tester);

          expect(find.text('plain'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(address(), '/plain');
          expect(warnings(), [contains('/ failed')]);
        });

        testWidgets('back() after a page that threw closes the page on top', (
          tester,
        ) async {
          // The entry before the current one is the page that threw, not the
          // page beneath, although the page on top once owned its entry.
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/stock/2']);
          await browser.pressBack(tester);
          _Keeper.answers['/stock/2'] = () => throw StateError('broken');
          await browser.pressForward(tester);
          expect(find.text('item 1'), findsOneWidget);

          MagicRoute.back();
          await tester.pumpAndSettle();

          expect(browser.backs, 0);
          expect(find.text('stock'), findsOneWidget);
          expect(address(), '/stock');
        });

        testWidgets('a second Back right after one that threw goes on', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/', ['/stock', '/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () => throw StateError('broken');

          browser.traverse(-1);
          browser.traverse(-1);
          await tester.pumpAndSettle();

          expect(find.text('stock'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(browser.paths, ['/', '/stock', '/stock/1', '/plain']);
          expect(browser.index, 1);
          expect(tester.takeException(), isNull);
        });

        testWidgets('a second Back right after one that redirected goes on', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/', ['/stock', '/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () => '/login';

          browser.traverse(-1);
          browser.traverse(-1);
          await tester.pumpAndSettle();

          expect(find.text('stock'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(browser.paths, ['/', '/stock', '/stock/1', '/plain']);
          expect(browser.index, 1);
        });

        testWidgets('an entry with a page the exit guard keeps moves nothing', (
          tester,
        ) async {
          registerKept(canDismiss: () => false);
          await visit(tester, '/stock', ['/stock/1', '/stock', '/stock/sheet']);
          _Keeper.answers['/stock/1'] = () => '/stock';

          browser.traverse(-2);
          await tester.pumpAndSettle();

          expect(find.text('sheet'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(address(), '/stock/sheet');
        });

        testWidgets('a sign-out on the way asks the pages before it again', (
          tester,
        ) async {
          bool isSignedIn = true;
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/login']);
          _Keeper.answers['/stock'] = () => isSignedIn ? null : '/login';
          _Keeper.answers['/stock/1'] = () {
            if (isSignedIn) {
              isSignedIn = false;
              Auth.stateNotifier.value++;
            }

            return null;
          };

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
        });

        testWidgets('a sign-out on the way to a page that throws asks the '
            'page left showing', (tester) async {
          bool isSignedIn = true;
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/plain'] = () => isSignedIn ? null : '/login';
          _Keeper.answers['/stock/1'] = () {
            if (isSignedIn) {
              isSignedIn = false;
              Auth.stateNotifier.value++;
            }

            throw StateError('broken');
          };

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(builds, isNot(contains('item 1')));
          expect(address(), '/login');
        });

        /// Makes [path] end the session the first time it is asked, and send
        /// the reader on to [target]; [asBefore] lets only that person through.
        void signOutAt(
          String path, {
          required String target,
          required String asBefore,
        }) {
          bool isSignedIn = true;
          _Keeper.answers[asBefore] = () => isSignedIn ? null : '/login';
          _Keeper.answers[path] = () {
            if (isSignedIn) {
              isSignedIn = false;
              Auth.stateNotifier.value++;
            }

            return target;
          };
        }

        testWidgets('a sign-out by a page that redirects to the base asks the '
            'base again', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          signOutAt('/stock/1', target: '/stock', asBefore: '/stock');

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(builds, ['login']);
          expect(address(), '/login');
        });

        testWidgets('a sign-out by a page that redirects to a pushed one asks '
            'that one again', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/stock/2', '/plain']);
          signOutAt('/stock/2', target: '/stock/1', asBefore: '/stock/1');

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(builds, ['login']);
          expect(address(), '/login');
        });

        testWidgets('a sign-out further along a redirect asks the page it ends '
            'at again', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () => '/';
          signOutAt('/', target: '/stock', asBefore: '/stock');

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(builds, ['login']);
          expect(address(), '/login');
        });

        testWidgets('a guard that changes the auth state on every call is not '
            'asked forever', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/stock/2', '/plain']);
          _Keeper.answers['/stock/1'] = () {
            if (_Keeper.asked.length > 200) throw StateError('asked forever');
            Auth.stateNotifier.value++;

            return null;
          };
          _Keeper.answers['/stock/2'] = () => '/login';

          await browser.pressBack(tester);

          expect(_Keeper.asked, [
            for (int pass = 1; pass <= 5; pass++) ...['/stock', '/stock/1'],
            '/stock/2',
          ]);
          expect(find.text('login'), findsOneWidget);
          expect(builds, ['login']);
        });

        testWidgets('a guard that throws after it changed the auth state keeps '
            'the record of back()', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/stock/1'] = () {
            Auth.stateNotifier.value++;
            throw StateError('broken');
          };

          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('plain'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 1);

          _Keeper.answers.clear();
          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(MagicRouter.instance.topLocation, '/stock/1');
          expect(MagicRouter.instance.historyDepth, 0);
        });

        /// Has the guard of [path] change the signed-in user when it is first
        /// asked, and answer as [then] does. `/plain` lets only the user from
        /// before through, and [after] answers for the next one.
        void changeUserAt(
          String path, {
          String? Function()? then,
          Map<String, String? Function()> after = const {},
        }) {
          bool isChanged = false;
          _Keeper.answers['/plain'] = () => isChanged ? '/login' : null;
          after.forEach((other, answer) {
            _Keeper.answers[other] = () => isChanged ? answer() : null;
          });
          _Keeper.answers[path] = () {
            if (!isChanged) {
              isChanged = true;
              Auth.stateNotifier.value++;
            }

            return then?.call();
          };
        }

        String? broken() => throw StateError('broken');

        for (final (String how, List<String> paths, VoidCallback answer) in [
          (
            'before the base throws',
            ['/stock/1', '/plain'],
            () => changeUserAt('/stock/1', after: {'/stock': broken}),
          ),
          (
            'by a pushed page that redirects to one that throws',
            ['/stock/1', '/plain'],
            () {
              _Keeper.answers['/'] = broken;
              changeUserAt('/stock/1', then: () => '/');
            },
          ),
          (
            'by a pushed page that redirects to no page',
            ['/stock/1', '/plain'],
            () => changeUserAt('/stock/1', then: () => '/nowhere/at/all'),
          ),
          (
            'by the base that redirects to a page that throws',
            ['/plain'],
            () {
              _Keeper.answers['/'] = broken;
              changeUserAt('/stock', then: () => '/');
            },
          ),
          (
            'by the page a redirect leads to, which throws with the base',
            ['/stock/1', '/plain'],
            () {
              _Keeper.answers['/stock/1'] = () => '/';
              changeUserAt('/', then: broken, after: {'/stock': broken});
            },
          ),
        ]) {
          testWidgets('a change of the signed-in user $how asks the page left '
              'showing', (tester) async {
            registerKept();
            await visit(tester, '/stock', paths);
            answer();

            await browser.pressBack(tester);

            expect(find.text('login'), findsOneWidget);
            expect(builds, ['login']);
            expect(_Keeper.asked.where((path) => path == '/plain'), ['/plain']);
            expect(address(), '/login');
          });
        }

        for (final (String kind, List<String> paths, String thrower) in [
          ('a pushed page', ['/stock/1', '/plain'], '/stock/1'),
          ('a page at the base', ['/plain'], '/stock'),
        ]) {
          testWidgets('a change of the signed-in user right after $kind threw '
              'asks the page left showing', (tester) async {
            bool isChanged = false;
            registerKept();
            await visit(tester, '/stock', paths);
            _Keeper.answers['/plain'] = () => isChanged ? '/login' : null;
            _Keeper.answers[thrower] = broken;

            // The browser is still on the entry that failed: no frame ran.
            browser.traverse(-1);
            await Future<void>.value();
            isChanged = true;
            Auth.stateNotifier.value++;
            await tester.pumpAndSettle();

            expect(find.text('login'), findsOneWidget);
            expect(address(), '/login');
          });
        }

        for (final (String verb, void Function(String) open) in [
          ('push()', MagicRoute.push),
          ('to()', MagicRoute.to),
        ]) {
          testWidgets('$verb from an auth listener during a Back that throws '
              'still has the page left showing asked', (tester) async {
            MagicRoute.page('/signin', () => build('sign in')).stacked();
            registerKept();
            await visit(tester, '/stock', ['/stock/1', '/plain']);
            changeUserAt('/stock/1', then: broken);
            Auth.stateNotifier.addListener(() => open('/signin'));

            await browser.pressBack(tester);
            final NavigatorState navigator =
                MagicRouter.instance.navigatorKey.currentState!;
            if (navigator.canPop()) navigator.pop();
            await tester.pumpAndSettle();

            expect(find.text('login'), findsOneWidget);
            expect(builds, isNot(contains('item 1')));
            expect(address(), '/login');
          });
        }

        testWidgets('a pop right after a change that followed a Back that '
            'threw still has the page left showing asked', (tester) async {
          bool isChanged = false;
          MagicRoute.page('/signin', () => build('sign in')).stacked();
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain', '/signin']);
          _Keeper.answers['/plain'] = () => isChanged ? '/login' : null;
          _Keeper.answers['/stock/1'] = broken;

          // The browser is still on the entry that failed: no frame ran.
          browser.traverse(-2);
          await Future<void>.value();
          isChanged = true;
          Auth.stateNotifier.value++;
          MagicRouter.instance.navigatorKey.currentState!.pop();
          await tester.pumpAndSettle();

          expect(find.text('login'), findsOneWidget);
          expect(address(), '/login');
        });

        for (final (String kind, List<String> paths, String redirecting) in [
          ('a pushed page', ['/stock/1', '/plain'], '/stock/1'),
          ('a page at the base', ['/plain'], '/stock'),
        ]) {
          testWidgets('a sign-out by the page $kind redirects to asks that '
              'page again', (tester) async {
            bool isSignedIn = true;
            registerKept();
            await visit(tester, '/stock', paths);
            _Keeper.answers[redirecting] = () => isSignedIn ? '/' : null;
            _Keeper.answers['/'] = () {
              // One guard lets the person through, the next ends the session.
              final String? answer = isSignedIn ? null : '/login';
              if (isSignedIn) {
                isSignedIn = false;
                Auth.stateNotifier.value++;
              }

              return answer;
            };

            await browser.pressBack(tester);

            expect(find.text('login'), findsOneWidget);
            expect(find.text('home'), findsNothing);
            expect(address(), '/login');
          });
        }

        testWidgets('a change of the signed-in user that a guard starts before '
            'it throws asks the page left showing', (tester) async {
          bool isChanged = false;
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/plain'] = () => isChanged ? '/login' : null;
          _Keeper.answers['/stock/1'] = () {
            scheduleMicrotask(() {
              if (isChanged) return;
              isChanged = true;
              Auth.stateNotifier.value++;
            });
            throw StateError('broken');
          };

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(address(), '/login');
        });

        testWidgets('a change of the signed-in user in the last round asks the '
            'base again', (tester) async {
          int calls = 0;
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          _Keeper.answers['/stock'] = () => calls >= 5 ? '/login' : null;
          _Keeper.answers['/stock/1'] = () {
            if (++calls <= 5) Auth.stateNotifier.value++;

            return null;
          };

          await browser.pressBack(tester);

          expect(find.text('login'), findsOneWidget);
          expect(address(), '/login');
        });

        for (final (String path, int rounds) in [
          ('/stock/1', 6),
          ('/stock', 10),
        ]) {
          testWidgets('$path opens although its guard changes the auth state '
              'on every call', (tester) async {
            registerKept();
            await visit(tester, '/stock', ['/stock/1', '/plain']);
            final List<String> entries = browser.paths;
            _Keeper.answers[path] = () {
              if (_Keeper.asked.length > 200) throw StateError('asked forever');
              Auth.stateNotifier.value++;

              return null;
            };

            await browser.pressBack(tester);
            final int asked = _Keeper.asked.length;
            await tester.pump(const Duration(seconds: 1));

            expect(find.text('item 1'), findsOneWidget);
            expect(
              _Keeper.asked.where((path) => path == '/stock'),
              hasLength(rounds),
            );
            expect(_Keeper.asked, hasLength(asked));
            expect(browser.paths, entries);
            expect(browser.index, 1);
            expect(tester.takeException(), isNull);
          });
        }

        for (final (String moment, bool isDuring) in [
          ('while the guard is asked', true),
          ('right after it threw', false),
        ]) {
          testWidgets('a change of the signed-in user $moment on Back to an '
              'entry without a stack asks the page left showing', (
            tester,
          ) async {
            // An address typed over the page, whose guard threw: the router
            // never reported a stack for its entry.
            bool isChanged = false;
            void change() {
              if (isChanged) return;
              isChanged = true;
              Auth.stateNotifier.value++;
            }

            registerKept();
            await visit(tester, '/stock', ['/plain']);
            browser.entries[0] = RouteInformation(uri: Uri.parse('/stock/1'));
            _Keeper.answers['/plain'] = () => isChanged ? '/login' : null;
            _Keeper.answers['/stock/1'] = () {
              if (isDuring) change();

              return broken();
            };

            browser.traverse(-1);
            await Future<void>.value();
            change();
            await tester.pumpAndSettle();

            expect(find.text('login'), findsOneWidget);
            expect(builds, ['login']);
            expect(address(), '/login');
          });
        }

        testWidgets('a guard that throws on Back to an entry without a stack '
            'leaves the page showing alone when nobody changed', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/plain']);
          browser.entries[0] = RouteInformation(uri: Uri.parse('/stock/1'));
          _Keeper.answers['/stock/1'] = broken;

          await browser.pressBack(tester);

          expect(find.text('plain'), findsOneWidget);
          expect(_Keeper.asked, ['/stock/1']);
          expect(address(), '/plain');
        });

        for (final (
              String verb,
              void Function(String) open,
              String how,
              String? Function() then,
            )
            in [
              ('to()', MagicRoute.to, 'throws', broken),
              ('replace()', MagicRoute.replace, 'throws', broken),
              (
                'to()',
                MagicRoute.to,
                'redirects to no page',
                () => '/nowhere/at/all',
              ),
              (
                'replace()',
                MagicRoute.replace,
                'redirects to no page',
                () => '/nowhere/at/all',
              ),
            ]) {
          testWidgets('a change of the signed-in user while $verb asks a '
              'stacked page that $how asks the page left showing', (
            tester,
          ) async {
            registerKept();
            await visit(tester, '/stock', ['/plain']);
            changeUserAt('/stock/1', then: then);

            open('/stock/1');
            await tester.pumpAndSettle();

            expect(find.text('login'), findsOneWidget);
            expect(builds, ['login']);
            expect(address(), '/login');
          });
        }

        testWidgets('a guard that changes the signed-in user and lets the page '
            'being refreshed through has it asked again', (tester) async {
          bool isChanged = false;
          registerKept();
          await visit(tester, '/stock', ['/plain']);
          _Keeper.answers['/plain'] = () {
            if (isChanged) return '/login';
            isChanged = true;
            Auth.stateNotifier.value++;

            return null;
          };

          Auth.stateNotifier.value++;
          await tester.pumpAndSettle();

          expect(find.text('login'), findsOneWidget);
          expect(address(), '/login');
        });

        testWidgets('a guard that changes the signed-in user and redirects '
            'to() to no page has the page left showing asked', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/plain']);
          changeUserAt('/stock', then: () => '/nowhere/at/all');

          MagicRoute.to('/stock');
          await tester.pumpAndSettle();

          expect(find.text('login'), findsOneWidget);
          expect(address(), '/login');
        });

        testWidgets('the page left showing is asked once when it throws too', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          changeUserAt('/stock/1', then: broken);
          _Keeper.answers['/plain'] = broken;

          await browser.pressBack(tester);

          expect(find.text('plain'), findsOneWidget);
          expect(_Keeper.asked, ['/stock', '/stock/1', '/plain']);
          expect(address(), '/plain');
        });

        testWidgets('the page left showing is not asked forever when it '
            'changes the auth state on every call', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          changeUserAt('/stock/1', then: broken);
          _Keeper.answers['/plain'] = () {
            if (_Keeper.asked.length > 200) throw StateError('asked forever');
            Auth.stateNotifier.value++;

            return null;
          };

          await browser.pressBack(tester);

          expect(find.text('plain'), findsOneWidget);
          expect(_Keeper.asked.where((path) => path == '/plain'), hasLength(5));
          expect(tester.takeException(), isNull);
        });

        testWidgets('a page that threw leaves the one showing alone when that '
            'one answered the last auth change', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/plain']);
          Auth.stateNotifier.value++;
          await tester.pumpAndSettle();
          expect(_Keeper.asked, ['/plain']);
          _Keeper.answers['/stock/1'] = broken;

          await browser.pressBack(tester);

          expect(_Keeper.asked, ['/plain', '/stock', '/stock/1']);
        });

        testWidgets('a second Back right after one that threw keeps the page '
            'it lands on', (tester) async {
          registerKept();
          await visit(tester, '/', ['/stock', '/stock/1', '/plain']);
          changeUserAt('/stock/1', then: broken);

          browser.traverse(-1);
          browser.traverse(-1);
          await tester.pumpAndSettle();

          expect(find.text('stock'), findsOneWidget);
          expect(_Keeper.asked, ['/stock', '/stock/1', '/stock']);
          expect(browser.paths, ['/', '/stock', '/stock/1', '/plain']);
          expect(browser.index, 1);
        });

        for (final (String what, Future<void> Function(WidgetTester) act) in [
          ('the router is reset', (_) async => MagicRouter.reset()),
          (
            'the router is reset and built again',
            (_) async {
              MagicRouter.reset();
              MagicRoute.page('/', () => const Text('new'));
              MagicRouter.instance.routerConfig;
            },
          ),
          ('the auth fake is replaced', (_) async => Auth.fake()),
        ]) {
          testWidgets('nothing throws when $what before the page left showing '
              'is asked', (tester) async {
            registerKept();
            await visit(tester, '/stock', ['/stock/1', '/plain']);
            changeUserAt('/stock/1', then: broken);

            browser.traverse(-1);
            await act(tester);
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 2));

            expect(tester.takeException(), isNull);
          });
        }

        testWidgets('back() asks the page beneath, and follows its redirect', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1']);
          _Keeper.answers['/stock'] = () => '/login';

          MagicRoute.back();
          await tester.pumpAndSettle();

          expect(browser.backs, 1);
          expect(_Keeper.asked, ['/stock']);
          expect(find.text('login'), findsOneWidget);
          expect(builds, ['login']);
        });

        testWidgets('backTo() asks the pages beneath, and follows a redirect', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1', '/stock/2', '/stock/3']);
          _Keeper.answers['/stock/1'] = () => '/login';

          MagicRoute.backTo('/stock/2');
          await tester.pumpAndSettle();

          expect(browser.backs, 1);
          expect(_Keeper.asked, ['/stock', '/stock/1']);
          expect(find.text('login'), findsOneWidget);
          expect(builds, ['login']);
        });

        for (final (String kind, List<String> paths, String broken) in [
          ('a pushed page', ['/stock/1', '/plain'], '/stock/1'),
          ('a page at the base', ['/plain'], '/stock'),
        ]) {
          testWidgets('back() works again after $kind threw, twice', (
            tester,
          ) async {
            registerKept();
            await visit(tester, '/stock', paths);
            final List<String> entries = browser.paths;
            final int index = browser.index;
            _Keeper.answers[broken] = () => throw StateError('broken');

            for (int attempt = 1; attempt <= 2; attempt++) {
              MagicRoute.back();
              await tester.pumpAndSettle();

              expect(find.text('plain'), findsOneWidget);
              expect(MagicRouter.instance.historyDepth, 1);
              expect(browser.backs, attempt);
              expect(browser.paths, entries);
              expect(browser.index, index);
            }

            _Keeper.answers.clear();
            MagicRoute.back();
            await tester.pumpAndSettle();

            expect(MagicRouter.instance.topLocation, broken);
            expect(MagicRouter.instance.historyDepth, 0);
            expect(browser.backs, 3);
            expect(browser.paths, entries);
            expect(browser.index, index - 1);
          });
        }

        testWidgets('two back() work after the first one threw', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/', ['/stock', '/plain']);
          _Keeper.answers['/stock'] = () => throw StateError('broken');
          MagicRoute.back();
          await tester.pumpAndSettle();
          _Keeper.answers.clear();

          MagicRoute.back();
          await tester.pumpAndSettle();
          MagicRoute.back();
          await tester.pumpAndSettle();

          expect(find.text('home'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 0);
          expect(browser.backs, 3);
          expect(browser.paths, ['/', '/stock', '/plain']);
          expect(browser.index, 0);
        });

        for (final (String name, VoidCallback close) in [
          ('back()', () => MagicRoute.back()),
          ('backTo()', () => MagicRoute.backTo('/stock')),
        ]) {
          testWidgets('$name from a pushed page asks again after the page '
              'beneath threw', (tester) async {
            registerKept();
            await visit(tester, '/stock', ['/stock/1']);
            _Keeper.answers['/stock'] = () => throw StateError('broken');

            for (int attempt = 1; attempt <= 2; attempt++) {
              close();
              await tester.pumpAndSettle();

              expect(find.text('item 1'), findsOneWidget);
              expect(browser.backs, attempt);
              expect(browser.paths, ['/stock', '/stock/1']);
              expect(browser.index, 1);
            }

            _Keeper.answers.clear();
            close();
            await tester.pumpAndSettle();

            expect(find.text('stock'), findsOneWidget);
            expect(browser.paths, ['/stock', '/stock/1']);
            expect(browser.index, 0);
          });
        }

        testWidgets('backTo() over several entries works after a page threw', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/', ['/stock', '/stock/1', '/stock/2']);
          _Keeper.answers['/stock'] = () => throw StateError('broken');

          MagicRoute.backTo('/stock');
          await tester.pumpAndSettle();
          expect(find.text('item 2'), findsOneWidget);
          expect(browser.paths, ['/', '/stock', '/stock/2']);
          expect(MagicRouter.instance.historyDepth, 1);

          _Keeper.answers.clear();
          MagicRoute.backTo('/stock');
          await tester.pumpAndSettle();
          expect(find.text('stock'), findsOneWidget);

          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('home'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 0);
        });

        testWidgets('back() after the browser went Back to a page that threw '
            'keeps its record until it lands', (tester) async {
          registerKept();
          await visit(tester, '/stock', ['/plain']);
          _Keeper.answers['/stock'] = () => throw StateError('broken');

          await browser.pressBack(tester);
          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('plain'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 1);

          _Keeper.answers.clear();
          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('stock'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 0);
        });

        testWidgets('a refresh that throws after a step adds no record', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/plain']);
          MagicRoute.back();
          await tester.pumpAndSettle();
          _Keeper.answers['/stock'] = () => throw StateError('broken');

          Auth.stateNotifier.value++;
          await tester.pumpAndSettle();

          expect(find.text('stock'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 0);
        });

        testWidgets('a to() asked for with a back() that throws still opens', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/plain']);
          _Keeper.answers['/stock'] = () => throw StateError('broken');

          MagicRoute.back();
          MagicRoute.to('/');
          await tester.pumpAndSettle();
          expect(find.text('home'), findsOneWidget);

          _Keeper.answers.clear();
          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('plain'), findsOneWidget);
          MagicRoute.back();
          await tester.pumpAndSettle();
          expect(find.text('stock'), findsOneWidget);
          expect(MagicRouter.instance.historyDepth, 0);
        });

        testWidgets('an auth change asks the page at the base only', (
          tester,
        ) async {
          registerKept();
          await visit(tester, '/stock', ['/stock/1']);

          Auth.stateNotifier.value++;
          await tester.pumpAndSettle();

          expect(_Keeper.asked, ['/stock']);
          expect(find.text('item 1'), findsOneWidget);
        });
      });
    }
  });

  testWidgets('off the web to(), replace() and back() go through the history', (
    tester,
  ) async {
    register();
    recordReports(tester);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
    MagicRoute.to('/stock');
    await tester.pumpAndSettle();
    MagicRoute.replace('/plain');
    await tester.pumpAndSettle();
    MagicRoute.back();
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(MagicRouter.instance.historyDepth, 0);
    expect(
      reports.map((r) => (r['uri'], r['replace'])).toList(),
      <(Object?, Object?)>[
        ('/', true),
        ('/stock', false),
        ('/plain', false),
        ('/', false),
      ],
    );
  });

  // go_router decodes the entry last reported again when the refresh comes
  // before the report of the pop, so the pushed page comes back.
  for (final (
        String kind,
        bool isPushed,
        String? Function()? answer,
        String shown,
        List<String> asked,
      )
      in <(String, bool, String? Function()?, String, List<String>)>[
        ('a pushed page', true, null, 'stock', ['/', '/stock']),
        (
          'a pushed page whose guard redirects',
          true,
          () => '/login',
          'login',
          ['/', '/stock'],
        ),
        (
          'a pushed page whose guard throws',
          true,
          () => throw StateError('broken'),
          'home',
          ['/', '/stock'],
        ),
        ('a page to() opened', false, null, 'home', ['/', '/']),
      ]) {
    testWidgets('off the web a pop of $kind and an auth change in one frame', (
      tester,
    ) async {
      _Keeper.answers.clear();
      _Keeper.asked.clear();
      Kernel.register('keeper', () => _Keeper());
      Auth.fake();
      addTearDown(Auth.unfake);
      MagicRoute.page('/', () => const Text('home')).middleware(['keeper']);
      final RouteDefinition route = MagicRoute.page(
        '/stock',
        () => const Text('stock'),
      ).middleware(['keeper']);
      if (isPushed) route.stacked();
      MagicRoute.page('/login', () => const Text('login'));
      recordReports(tester);
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();
      MagicRoute.to('/stock');
      await tester.pumpAndSettle();
      _Keeper.asked.clear();

      if (answer != null) _Keeper.answers['/stock'] = answer;

      if (isPushed) {
        MagicRouter.instance.navigatorKey.currentState!.pop();
      } else {
        MagicRoute.back();
      }
      Auth.stateNotifier.value++;
      await tester.pumpAndSettle();

      expect(find.text(shown), findsOneWidget);
      expect(_Keeper.asked, asked);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (String name, VoidCallback close, List<String> asked) in [
    ('back() asks the page at the base only', MagicRoute.back, ['/']),
    ('backTo() asks nothing', () => MagicRoute.backTo('/stock/1'), <String>[]),
    (
      'Navigator.pop asks nothing',
      () => MagicRouter.instance.navigatorKey.currentState!.pop(),
      <String>[],
    ),
  ]) {
    testWidgets('off the web $name', (tester) async {
      _Keeper.answers.clear();
      Kernel.register('keeper', () => _Keeper());
      MagicRoute.page('/', () => const Text('home')).middleware(['keeper']);
      MagicRoute.page(
        '/stock/:id',
        (String id) => Text('item $id'),
      ).middleware(['keeper']).stacked();
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();
      MagicRoute.to('/stock/1');
      await tester.pumpAndSettle();
      MagicRoute.to('/stock/2');
      await tester.pumpAndSettle();
      _Keeper.asked.clear();

      close();
      await tester.pumpAndSettle();

      expect(find.text('item 1'), findsOneWidget);
      expect(_Keeper.asked, asked);
    });
  }

  testWidgets('a navigation deferred over a guarded sheet does nothing after '
      'the router was reset', (tester) async {
    register(canDismiss: () => true);
    MagicRouter.instance.setInitialLocation('/stock');
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
    MagicRoute.to('/stock/sheet');
    await tester.pumpAndSettle();

    MagicRoute.to('/detail/5');
    MagicRouter.reset();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));

    expect(tester.takeException(), isNull);
  });
}

/// Sends every navigation to the location [target] answers, or to none.
class _RedirectTo extends MagicMiddleware {
  _RedirectTo(this.target);

  final String? Function() target;

  @override
  String? redirectTarget(String location) => target();
}

/// Answers each location as [answers] says, lets every other one through, and
/// notes each one it is asked about.
class _Keeper extends MagicMiddleware {
  static final Map<String, String? Function()> answers = {};
  static final List<String> asked = <String>[];

  @override
  String? redirectTarget(String location) {
    asked.add(location);

    return answers[location]?.call();
  }
}

/// A browser's session history: entries, the current index, and Back.
///
/// A report with `replace: false` drops every entry after the current one
/// and appends; `replace: true` overwrites the current one. `history.go(-n)`
/// moves the index back n entries once [answerAfter] has passed, relative to
/// the index at that moment as a browser does, and hands the entry it lands
/// on to the router as platform route information.
class _FakeBrowser {
  final List<RouteInformation> entries = [RouteInformation(uri: Uri())];
  int index = 0;
  int backs = 0;
  Duration answerAfter = Duration.zero;

  /// Whether a step back is ignored, as a browser that never answers does.
  bool isDeaf = false;

  /// How the browser writes an address it was given when it hands it back.
  Uri Function(Uri uri) readBack = (uri) => uri;
  late GoRouteInformationProvider provider;

  List<String> get paths => [for (final entry in entries) entry.uri.path];

  void report(Map<Object?, Object?> arguments) {
    final RouteInformation entry = RouteInformation(
      uri: Uri.parse(arguments['uri']! as String),
      state: arguments['state'],
    );
    if (arguments['replace'] == true) {
      entries[index] = entry;
      return;
    }

    entries.removeRange(index + 1, entries.length);
    entries.add(entry);
    index++;
  }

  void back(int steps) {
    backs++;
    if (isDeaf) return;
    Timer(answerAfter, () => traverse(-steps));
  }

  /// The browser's own Back button.
  Future<void> pressBack(WidgetTester tester) async {
    traverse(-1);
    await tester.pumpAndSettle();
  }

  /// The browser's own Forward button.
  Future<void> pressForward(WidgetTester tester) async {
    traverse(1);
    await tester.pumpAndSettle();
  }

  /// Moves [delta] entries, or nowhere when there is no such entry.
  void traverse(int delta) {
    if (index + delta < 0 || index + delta >= entries.length) return;
    index += delta;
    provider.didPushRouteInformation(
      RouteInformation(
        uri: readBack(entries[index].uri),
        state: entries[index].state,
      ),
    );
  }
}
