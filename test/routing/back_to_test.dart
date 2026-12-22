import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// `backTo` closes the pages above an earlier page in one move, the way the
/// system Back does one step at a time: the pages left keep their state.
///
/// The browser half lives in `web_history_test.dart`, beside the fakes the
/// web `back()` tests use.
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
  });

  Future<void> pumpRouter(WidgetTester tester, {String? initial}) async {
    if (initial != null) MagicRouter.instance.setInitialLocation(initial);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String path) async {
    MagicRoute.to(path);
    await tester.pumpAndSettle();
  }

  /// The location of every page in the delegate's stack, bottom first.
  List<String> stack() {
    final RouteMatchList list =
        MagicRouter.instance.routerConfig.routerDelegate.currentConfiguration;
    final List<String> pages = [];
    void walk(List<RouteMatchBase> matches) {
      for (final RouteMatchBase match in matches) {
        if (match is ShellRouteMatch) {
          walk(match.matches);
        } else if (match is ImperativeRouteMatch) {
          pages.add(match.matches.uri.toString());
        } else {
          pages.add(list.uri.toString());
        }
      }
    }

    walk(list.matches);

    return pages;
  }

  void register({
    bool Function()? canDismiss,
    bool Function()? canDismissPanel,
  }) {
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/stock', () => const _Counter(label: 'stock'));
    MagicRoute.page('/plain', () => const Text('plain'));
    MagicRoute.page(
      '/folder/:dir',
      (dir) => _Counter(label: 'folder $dir'),
    ).stacked();
    MagicRoute.page('/list', () => const Text('list')).stacked();
    MagicRoute.page(
      '/stock/sheet',
      () => const SizedBox(
        width: double.infinity,
        height: 200,
        child: Text('sheet'),
      ),
    ).overlay(base: '/stock', canDismiss: canDismiss);
    MagicRoute.page(
      '/stock/panel',
      () => const SizedBox(
        width: double.infinity,
        height: 200,
        child: Text('panel'),
      ),
    ).overlay(base: '/stock', canDismiss: canDismissPanel);
  }

  group('a page in the stack', () {
    testWidgets('closes every page above it and keeps its state', (
      tester,
    ) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/a');
      await tester.tap(find.text('folder a: 0'));
      await tester.pumpAndSettle();
      await open(tester, '/folder/b');
      await open(tester, '/folder/c');

      MagicRoute.backTo('/folder/a');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/folder/a']);
      expect(find.text('folder a: 1'), findsOneWidget);
      expect(find.textContaining('folder b'), findsNothing);
      expect(find.textContaining('folder c'), findsNothing);
    });

    testWidgets('reaches the page the stack started from and keeps its state', (
      tester,
    ) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await tester.tap(find.text('stock: 0'));
      await tester.pumpAndSettle();
      await open(tester, '/folder/a');
      await open(tester, '/folder/b');

      MagicRoute.backTo('/stock');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock']);
      expect(find.text('stock: 1'), findsOneWidget);
    });

    testWidgets('keeps the query the stack started with', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock?tab=b');
      await open(tester, '/folder/a');

      MagicRoute.backTo('/stock');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock?tab=b']);
    });

    testWidgets('matches a location opened with a trailing slash', (
      tester,
    ) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/a/');
      await tester.tap(find.text('folder a: 0'));
      await tester.pumpAndSettle();
      await open(tester, '/folder/b');

      MagicRoute.backTo('/folder/a/');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/folder/a']);
      expect(find.text('folder a: 1'), findsOneWidget);
    });

    testWidgets('matches an encoded segment the way to() opened it', (
      tester,
    ) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/${Uri.encodeComponent('a/b c')}');
      await tester.tap(find.text('folder a/b c: 0'));
      await tester.pumpAndSettle();
      await open(tester, '/folder/d');

      MagicRoute.backTo('/folder/a%2fb c');
      await tester.pumpAndSettle();

      expect(find.text('folder a/b c: 1'), findsOneWidget);
      expect(find.textContaining('folder d'), findsNothing);
    });

    testWidgets('picks the nearest of two pages at the same location', (
      tester,
    ) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/a');
      await open(tester, '/folder/b');
      MagicRoute.push('/folder/a');
      await tester.pumpAndSettle();
      await tester.tap(find.text('folder a: 0'));
      await tester.pumpAndSettle();
      await open(tester, '/folder/c');

      MagicRoute.backTo('/folder/a');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/folder/a', '/folder/b', '/folder/a']);
      expect(find.text('folder a: 1'), findsOneWidget);
    });

    testWidgets('inside a layout keeps the shell and the page', (tester) async {
      MagicRoute.group(
        layout: (child) => Column(
          children: [
            const Text('shell'),
            Expanded(child: child),
          ],
        ),
        routes: () {
          MagicRoute.page('/stock', () => const Text('stock'));
          MagicRoute.page(
            '/folder/:dir',
            (dir) => _Counter(label: 'folder $dir'),
          ).stacked();
        },
      );
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/a');
      await tester.tap(find.text('folder a: 0'));
      await tester.pumpAndSettle();
      await open(tester, '/folder/b');

      MagicRoute.backTo('/folder/a');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/folder/a']);
      expect(find.text('shell'), findsOneWidget);
      expect(find.text('folder a: 1'), findsOneWidget);
    });

    testWidgets('ignores the query when the path names none', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      MagicRoute.to('/list', query: {'tab': 'b'});
      await tester.pumpAndSettle();
      await open(tester, '/folder/a');

      MagicRoute.backTo('/list');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/list?tab=b']);
    });

    testWidgets('compares the query when the path names one', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      MagicRoute.to('/list', query: {'tab': 'b', 'page': '2'});
      await tester.pumpAndSettle();
      await open(tester, '/folder/a');

      MagicRoute.backTo('/list?page=2&tab=b');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/list?tab=b&page=2']);
    });

    testWidgets('matches every value of a repeated query key', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/list?tag=b&tag=z');
      await open(tester, '/folder/a');

      MagicRoute.backTo('/list?tag=b&tag=z');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/list?tag=b&tag=z']);
    });
  });

  group('the page on top', () {
    testWidgets('stays as it is', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/a');
      await tester.tap(find.text('folder a: 0'));
      await tester.pumpAndSettle();

      MagicRoute.backTo('/folder/a');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/folder/a']);
      expect(find.text('folder a: 1'), findsOneWidget);
    });
  });

  group('an exit guard', () {
    testWidgets('on top refusing keeps every page', (tester) async {
      register(canDismiss: () => false);
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/a');
      await open(tester, '/stock/sheet');

      MagicRoute.backTo('/stock');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/folder/a', '/stock/sheet']);
      expect(find.text('sheet'), findsOneWidget);
    });

    testWidgets('below the top refusing closes nothing', (tester) async {
      register(canDismiss: () => false);
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/stock/sheet');
      await open(tester, '/folder/a');

      MagicRoute.backTo('/stock');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/stock/sheet', '/folder/a']);
      expect(find.text('folder a: 0'), findsOneWidget);
    });

    testWidgets('granting lets the jump through, top page asked first', (
      tester,
    ) async {
      final List<String> asked = [];
      register(
        canDismiss: () => _record(asked, 'sheet'),
        canDismissPanel: () => _record(asked, 'panel'),
      );
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/stock/sheet');
      await open(tester, '/folder/a');
      await open(tester, '/stock/panel');
      asked.clear();

      MagicRoute.backTo('/stock');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock']);
      expect(asked, ['panel', 'sheet']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('refusing below a granting top leaves the top closable', (
      tester,
    ) async {
      final List<String> asked = [];
      register(
        canDismiss: () => false,
        canDismissPanel: () => _record(asked, 'panel'),
      );
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/stock/sheet');
      await open(tester, '/folder/a');
      await open(tester, '/stock/panel');
      asked.clear();

      MagicRoute.backTo('/stock');
      expect(asked, ['panel']);

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(asked, ['panel', 'panel']);
      expect(stack(), ['/stock', '/stock/sheet', '/folder/a']);
    });
  });

  group('a page not in the stack', () {
    testWidgets('is opened as a fresh root', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/a');

      MagicRoute.backTo('/plain');
      await tester.pumpAndSettle();

      expect(stack(), ['/plain']);
      expect(find.text('plain'), findsOneWidget);
    });

    testWidgets('a stacked one is opened as a fresh root too', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/b');

      MagicRoute.backTo('/folder/a');
      await tester.pumpAndSettle();

      expect(stack(), ['/folder/a']);
    });

    testWidgets('opens the fallback instead when one is given', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/folder/a');

      MagicRoute.backTo('/folder/z', fallback: '/plain');
      await tester.pumpAndSettle();

      expect(stack(), ['/plain']);
    });

    testWidgets('with a different query is not the page', (tester) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      MagicRoute.to('/list', query: {'tab': 'b'});
      await tester.pumpAndSettle();
      await open(tester, '/folder/a');

      MagicRoute.backTo('/list?tab=c', fallback: '/plain');
      await tester.pumpAndSettle();

      expect(stack(), ['/plain']);
    });

    testWidgets('with a repeated key that differs is not the page', (
      tester,
    ) async {
      register();
      await pumpRouter(tester, initial: '/stock');
      await open(tester, '/list?tag=b&tag=z');
      await open(tester, '/folder/a');

      MagicRoute.backTo('/list?tag=a&tag=z', fallback: '/plain');
      await tester.pumpAndSettle();

      expect(stack(), ['/plain']);
    });

    testWidgets('leaves no history entry for the page it opened', (
      tester,
    ) async {
      register();
      await pumpRouter(tester);
      await open(tester, '/stock');
      await open(tester, '/plain');

      MagicRoute.backTo('/stock/');
      await tester.pumpAndSettle();
      expect(stack(), ['/stock']);
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(stack(), ['/']);
    });

    testWidgets('keeps the history when an exit guard refuses the move', (
      tester,
    ) async {
      register(canDismiss: () => false);
      await pumpRouter(tester);
      await open(tester, '/stock');
      await open(tester, '/plain');
      await open(tester, '/stock/sheet');
      expect(MagicRouter.instance.historyDepth, 2);

      MagicRoute.backTo('/stock');
      await tester.pumpAndSettle();

      expect(stack(), ['/plain', '/stock/sheet']);
      expect(MagicRouter.instance.historyDepth, 2);
    });

    testWidgets('keeps the history when a guard over the target itself '
        'refuses', (tester) async {
      register(canDismiss: () => false);
      await pumpRouter(tester);
      await open(tester, '/stock');
      await open(tester, '/plain');
      await open(tester, '/stock');
      await open(tester, '/stock/sheet');
      expect(MagicRouter.instance.historyDepth, 3);

      MagicRoute.backTo('/folder/z', fallback: '/stock');
      await tester.pumpAndSettle();

      expect(stack(), ['/stock', '/stock/sheet']);
      expect(MagicRouter.instance.historyDepth, 3);
    });

    testWidgets('keeps a history entry whose query differs from its own', (
      tester,
    ) async {
      register();
      await pumpRouter(tester);
      await open(tester, '/list?tag=a');
      await open(tester, '/plain');

      MagicRoute.backTo('/list?tag=b');
      await tester.pumpAndSettle();
      expect(stack(), ['/list?tag=b']);
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(stack(), ['/list?tag=a']);
    });

    testWidgets('leaves no history entry for the fallback it opened', (
      tester,
    ) async {
      register();
      await pumpRouter(tester);
      await open(tester, '/stock');
      await open(tester, '/plain');

      MagicRoute.backTo('/folder/z', fallback: '/stock');
      await tester.pumpAndSettle();
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(stack(), ['/']);
    });
  });

  testWidgets('a second call in the same frame does nothing more', (
    tester,
  ) async {
    register();
    await pumpRouter(tester, initial: '/stock');
    await open(tester, '/folder/a');
    await open(tester, '/folder/b');

    MagicRoute.backTo('/folder/a');
    MagicRoute.backTo('/folder/a');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(stack(), ['/stock', '/folder/a']);
  });

  test('throws before the router is built', () {
    expect(() => MagicRoute.backTo('/stock'), throwsStateError);
  });
}

/// Notes an exit guard's ask in [asked] and grants it.
///
/// An overlay also polls its guard while it builds and animates, so only an
/// ask made between frames is the router's.
bool _record(List<String> asked, String name) {
  if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
    asked.add(name);
  }

  return true;
}

/// A page whose count lives in its [State], so a remount shows zero again.
class _Counter extends StatefulWidget {
  const _Counter({required this.label});

  final String label;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => setState(() => _count++),
      child: Text('${widget.label}: $_count'),
    );
  }
}
