import 'package:flutter_test/flutter_test.dart';
// The barrel re-exports `package:intl`, whose `TextDirection` class shadows the
// `dart:ui` enum the view needs outside an app.
import 'package:magic/magic.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

/// Controller that records the lifecycle of the view it backs.
final class RecorderController extends MagicController {
  RecorderController() {
    onInit();
  }

  /// The hooks the view received, in order.
  final List<String> calls = <String>[];

  /// How many times the view built.
  int builds = 0;
}

/// View that records its hooks on [RecorderController.calls].
final class RecorderView extends MagicStatefulView<RecorderController> {
  /// Whether each cover hook also rebuilds the view and notifies the
  /// controller, which throws when a hook runs during a build.
  final bool rebuildsInHooks;

  const RecorderView({super.key, this.rebuildsInHooks = false});

  @override
  State<RecorderView> createState() => _RecorderViewState();
}

class _RecorderViewState
    extends MagicStatefulViewState<RecorderController, RecorderView> {
  void _record(String call) {
    controller.calls.add(call);
    if (!widget.rebuildsInHooks) return;

    setState(() {});
    controller.refreshUI();
  }

  @override
  void onInit() => controller.calls.add('init');

  @override
  void onCovered() => _record('covered');

  @override
  void onUncovered() => _record('uncovered');

  @override
  void onClose() => controller.calls.add('close');

  @override
  Widget build(BuildContext context) {
    controller.builds++;

    return const Text('recorder', textDirection: TextDirection.ltr);
  }
}

/// A page that counts how often its [popped] future is asked for.
class _CountingRoute extends MaterialPageRoute<void> {
  _CountingRoute() : super(builder: (BuildContext _) => const Text('detail'));

  int poppedReads = 0;

  @override
  Future<void> get popped {
    poppedReads++;

    return super.popped;
  }
}

/// A layout with its own navigator around [child], as an app writes it.
class _Layout extends StatelessWidget {
  const _Layout({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const Text('layout'),
      Expanded(child: child),
    ],
  );
}

void main() {
  late RecorderController controller;
  late GlobalKey<NavigatorState> navigator;

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    controller = Magic.put<RecorderController>(RecorderController());
    navigator = GlobalKey<NavigatorState>();
  });

  tearDown(() {
    MagicRouter.reset();
    Magic.flush();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Widget home = const RecorderView(),
  }) async {
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: home));
  }

  Route<void> page(String label) =>
      MaterialPageRoute<void>(builder: (BuildContext context) => Text(label));

  /// Pushes a page over the view and waits for its transition.
  Future<void> cover(WidgetTester tester) async {
    navigator.currentState!.push(page('detail'));
    await tester.pumpAndSettle();
  }

  Future<void> pop(WidgetTester tester) async {
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
  }

  BuildContext viewContext(WidgetTester tester) =>
      tester.element(find.text('recorder', skipOffstage: false));

  group('a page on the navigator of the view', () {
    testWidgets('covers it in the frame of the push and only once', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      expect(controller.calls, ['init']);

      navigator.currentState!.push(page('detail'));
      await tester.pump();
      expect(TickerMode.valuesOf(viewContext(tester)).enabled, isTrue);
      expect(controller.calls, ['init', 'covered']);

      await tester.pumpAndSettle();
      expect(TickerMode.valuesOf(viewContext(tester)).enabled, isFalse);
      expect(controller.calls, ['init', 'covered']);

      await pop(tester);
      expect(controller.calls, ['init', 'covered', 'uncovered']);
    });

    testWidgets('keeps it covered while pages above it come and go', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      await cover(tester);
      await cover(tester);
      await pop(tester);
      expect(controller.calls, ['init', 'covered']);

      await pop(tester);
      expect(controller.calls, ['init', 'covered', 'uncovered']);
    });

    testWidgets('covers it at once when a closing dialog opened it', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (BuildContext context) => const Text('dialog'),
      );
      await tester.pumpAndSettle();
      expect(controller.calls, ['init']);

      navigator.currentState!.pop();
      navigator.currentState!.push(page('detail'));
      await tester.pump();

      expect(TickerMode.valuesOf(viewContext(tester)).enabled, isTrue);
      expect(controller.calls, ['init', 'covered']);
    });

    testWidgets('covers it after the transition when pushed over an open '
        'dialog', (WidgetTester tester) async {
      await pumpApp(tester);
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (BuildContext context) => const Text('dialog'),
      );
      await tester.pumpAndSettle();

      await cover(tester);
      expect(controller.calls, ['init', 'covered']);

      // The dialog is on top again, and the view shows behind it.
      await pop(tester);
      expect(controller.calls, ['init', 'covered', 'uncovered']);

      await pop(tester);
      expect(controller.calls, ['init', 'covered', 'uncovered']);
    });
  });

  group('a page over an open dialog', () {
    /// Opens a dialog over the view and [page] over the dialog.
    Future<void> coverOverDialog(WidgetTester tester, Route<void> page) async {
      await pumpApp(tester);
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (BuildContext context) => const Text('dialog'),
      );
      await tester.pumpAndSettle();
      navigator.currentState!.push(page);
      await tester.pumpAndSettle();
      expect(controller.calls, ['init', 'covered']);
    }

    /// Drags the page from the left edge and stops with the finger down.
    Future<TestGesture> dragBack(WidgetTester tester, double distance) async {
      final TestGesture gesture = await tester.startGesture(
        const Offset(5, 300),
      );
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump();
      await gesture.moveBy(Offset(distance, 0));
      await tester.pump();
      expect(navigator.currentState!.userGestureInProgress, isTrue);
      expect(TickerMode.valuesOf(viewContext(tester)).enabled, isTrue);
      expect(controller.calls, ['init', 'covered']);

      return gesture;
    }

    testWidgets('uncovers it once when swiped back', (
      WidgetTester tester,
    ) async {
      await coverOverDialog(tester, page('detail'));

      final TestGesture gesture = await dragBack(tester, 600);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('detail'), findsNothing);
      expect(find.text('dialog'), findsOneWidget);
      expect(controller.calls, ['init', 'covered', 'uncovered']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('keeps it covered when the swipe is cancelled', (
      WidgetTester tester,
    ) async {
      final _CountingRoute detail = _CountingRoute();
      await coverOverDialog(tester, detail);
      detail.poppedReads = 0;

      for (int i = 0; i < 3; i++) {
        final TestGesture gesture = await dragBack(tester, 60);
        await tester.pump(const Duration(seconds: 1));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.text('detail'), findsOneWidget);
        expect(controller.calls, ['init', 'covered']);
      }
      // A listener on a future stays, so each drag must not add one.
      expect(detail.poppedReads, 1);

      await pop(tester);
      expect(controller.calls, ['init', 'covered', 'uncovered']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('uncovers it when removed in mid-transition', (
      WidgetTester tester,
    ) async {
      final Route<void> second = page('second');
      await coverOverDialog(tester, page('detail'));
      navigator.currentState!.pop();
      navigator.currentState!.push(second);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(TickerMode.valuesOf(viewContext(tester)).enabled, isTrue);
      expect(controller.calls, ['init', 'covered']);

      navigator.currentState!.removeRoute(second);
      await tester.pumpAndSettle();

      expect(find.text('dialog'), findsOneWidget);
      expect(controller.calls, ['init', 'covered', 'uncovered']);
    });
  });

  testWidgets('a cancelled swipe on an outer navigator uncovers the view and '
      'covers it again', (WidgetTester tester) async {
    await pumpApp(
      tester,
      home: Navigator(
        onGenerateRoute: (RouteSettings settings) => MaterialPageRoute<void>(
          builder: (BuildContext context) => const RecorderView(),
        ),
      ),
    );
    await cover(tester);
    expect(controller.calls, ['init', 'covered']);

    final TestGesture gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    expect(controller.calls, ['init', 'covered', 'uncovered']);

    await tester.pump(const Duration(seconds: 1));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('detail'), findsOneWidget);
    expect(controller.calls, ['init', 'covered', 'uncovered', 'covered']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  group('a page on an outer navigator', () {
    /// Opens the view inside the navigator of a magic layout.
    Future<void> pumpShell(WidgetTester tester) async {
      MagicRoute.group(
        layoutId: 'main',
        layout: (Widget child) => _Layout(child: child),
        routes: () {
          MagicRoute.page('/', () => const RecorderView());
        },
      );
      MagicRoute.page(
        '/detail',
        () => const Text('detail'),
      ).transition(RouteTransition.fade);

      await tester.pumpWidget(
        MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
      );
      await tester.pumpAndSettle();
      expect(find.text('layout'), findsOneWidget);
    }

    testWidgets('covers it once the transition ends, while its own route '
        'stays current', (WidgetTester tester) async {
      await pumpShell(tester);

      MagicRoute.push('/detail');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('detail'), findsOneWidget);
      expect(controller.calls, ['init']);

      await tester.pumpAndSettle();
      expect(ModalRoute.isCurrentOf(viewContext(tester)), isTrue);
      expect(controller.calls, ['init', 'covered']);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(controller.calls, ['init', 'covered', 'uncovered']);
    });

    testWidgets('covers it where a dialog on that navigator does not', (
      WidgetTester tester,
    ) async {
      await pumpShell(tester);
      showDialog<void>(
        context: viewContext(tester),
        useRootNavigator: true,
        builder: (BuildContext context) => const Text('dialog'),
      );
      await tester.pumpAndSettle();
      expect(find.text('dialog'), findsOneWidget);
      expect(controller.calls, ['init']);

      Navigator.of(viewContext(tester), rootNavigator: true).pop();
      await tester.pumpAndSettle();
      expect(controller.calls, ['init']);

      MagicRoute.push('/detail');
      await tester.pumpAndSettle();
      expect(controller.calls, ['init', 'covered']);
    });
  });

  testWidgets('another branch of the shell covers it', (
    WidgetTester tester,
  ) async {
    MagicRoute.group(
      layoutId: 'tabs',
      layout: (Widget child) => _Layout(child: child),
      branches: ['/', '/orders'],
      routes: () {
        MagicRoute.page('/', () => const RecorderView());
        MagicRoute.page('/orders', () => const Text('orders'));
      },
    );
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();

    MagicRoute.to('/orders');
    await tester.pumpAndSettle();
    expect(find.text('orders'), findsOneWidget);
    expect(controller.calls, ['init', 'covered']);

    MagicRoute.to('/');
    await tester.pumpAndSettle();
    expect(controller.calls, ['init', 'covered', 'uncovered']);
  });

  group('a route that leaves the view painted', () {
    testWidgets(
      'does not cover it as a dialog, a sheet or a see-through page',
      (WidgetTester tester) async {
        await pumpApp(tester);

        showDialog<void>(
          context: navigator.currentContext!,
          builder: (BuildContext context) => const Text('dialog'),
        );
        await tester.pumpAndSettle();
        expect(ModalRoute.isCurrentOf(viewContext(tester)), isFalse);
        await pop(tester);

        showModalBottomSheet<void>(
          context: viewContext(tester),
          builder: (BuildContext context) => const Text('sheet'),
        );
        await tester.pumpAndSettle();
        await pop(tester);

        navigator.currentState!.push(
          PageRouteBuilder<void>(
            opaque: false,
            pageBuilder: (_, _, _) => const Text('see-through'),
          ),
        );
        await tester.pumpAndSettle();
        await pop(tester);
        expect(controller.calls, ['init']);

        await cover(tester);
        expect(controller.calls, ['init', 'covered']);
      },
    );
  });

  group('the edges of the lifecycle', () {
    testWidgets('a view built already covered is told after its first frame', (
      WidgetTester tester,
    ) async {
      final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
      addTearDown(enabled.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<bool>(
          valueListenable: enabled,
          builder: (BuildContext context, bool value, Widget? child) =>
              TickerMode(enabled: value, child: child!),
          child: const RecorderView(rebuildsInHooks: true),
        ),
      );
      expect(controller.calls, ['init', 'covered']);

      enabled.value = true;
      await tester.pump();
      expect(controller.calls, ['init', 'covered', 'uncovered']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a view moved out from under a disabled TickerMode is told', (
      WidgetTester tester,
    ) async {
      final GlobalKey viewKey = GlobalKey();
      Widget host({required bool enabled}) => TickerMode(
        key: ValueKey<bool>(enabled),
        enabled: enabled,
        child: RecorderView(key: viewKey),
      );

      await tester.pumpWidget(host(enabled: false));
      await tester.pumpWidget(host(enabled: true));

      expect(controller.calls, ['init', 'covered', 'uncovered']);
    });

    testWidgets('a view disposed while covered gets nothing after onClose', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      await cover(tester);

      navigator.currentState!.pushAndRemoveUntil(
        page('home'),
        (Route<dynamic> route) => false,
      );
      await tester.pumpAndSettle();

      expect(controller.calls, ['init', 'covered', 'close']);
    });

    testWidgets('a view disposed before its hook runs is not called', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      await cover(tester);

      navigator.currentState!.pop();
      await tester.pumpWidget(const SizedBox());

      expect(controller.calls, ['init', 'covered', 'close']);
    });

    testWidgets('a view whose own page closes gets only onClose', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester, home: const Text('home'));
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => const RecorderView(),
        ),
      );
      await tester.pumpAndSettle();
      await cover(tester);
      await pop(tester);

      await pop(tester);

      expect(controller.calls, ['init', 'covered', 'uncovered', 'close']);
    });

    testWidgets('a view whose own page is replaced gets only onClose', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);

      navigator.currentState!.pushReplacement(page('next'));
      await tester.pump();
      expect(controller.calls, ['init']);

      await tester.pumpAndSettle();
      expect(controller.calls, ['init', 'close']);
    });

    testWidgets('a hook may call setState and notify the controller', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester, home: const RecorderView(rebuildsInHooks: true));

      await cover(tester);
      expect(tester.takeException(), isNull);
      await pop(tester);

      expect(tester.takeException(), isNull);
      expect(controller.calls, ['init', 'covered', 'uncovered']);
    });

    testWidgets('a cover and an uncover do not rebuild the view', (
      WidgetTester tester,
    ) async {
      await pumpApp(tester);
      final int before = controller.builds;

      await cover(tester);
      await pop(tester);

      expect(controller.calls, ['init', 'covered', 'uncovered']);
      expect(controller.builds, before);
    });
  });
}
