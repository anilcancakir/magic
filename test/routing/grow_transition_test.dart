import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// `RouteTransition.grow`: a tapped card grows into its page (#502).
void main() {
  const Rect card = Rect.fromLTWH(50, 200, 100, 60);
  const Rect screen = Rect.fromLTWH(0, 0, 800, 600);
  const Duration duration = Duration(milliseconds: 400);

  /// Where the card sits, and whether it is in the tree.
  late ValueNotifier<Offset?> place;

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    MagicRouter.reset();
    Kernel.flush();
    place = ValueNotifier<Offset?>(card.topLeft);
  });

  Widget home() => Stack(
    children: [
      ValueListenableBuilder<Offset?>(
        valueListenable: place,
        builder: (_, Offset? at, _) => at == null
            ? const SizedBox.shrink()
            : Positioned(
                left: at.dx,
                top: at.dy,
                child: GrowOrigin(
                  child: GestureDetector(
                    onTap: () => MagicRoute.to('/item'),
                    child: const ColoredBox(
                      key: Key('card'),
                      color: Color(0xFF0000FF),
                      child: SizedBox(width: 100, height: 60),
                    ),
                  ),
                ),
              ),
      ),
      Positioned(
        right: 0,
        bottom: 0,
        child: GrowOrigin(
          child: GestureDetector(
            onTap: () {},
            child: const SizedBox(key: Key('inert'), width: 40, height: 40),
          ),
        ),
      ),
      Positioned(
        left: 0,
        bottom: 0,
        child: GestureDetector(
          onTap: () => MagicRoute.to('/item'),
          child: const Text('open'),
        ),
      ),
    ],
  );

  Future<void> boot(
    WidgetTester tester, {
    RouteTransition transition = RouteTransition.grow,
  }) async {
    MagicRoute.page('/', home);
    MagicRoute.page('/item', () => const _Page())
        .stacked()
        .transition(transition)
        .growMotion(const GrowMotion(duration: duration, curve: Curves.linear));
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  Rect pageRect(WidgetTester tester) =>
      tester.getRect(find.byKey(const Key('page')));

  /// The push of [by] a finder, stopped half way.
  Future<void> openHalfWay(WidgetTester tester, Finder by) async {
    await tester.tap(by);
    await tester.pump();
    await tester.pump(duration ~/ 2);
  }

  void expectBetween(Rect page, Rect from, Rect to) {
    expect(page.left, inExclusiveRange(to.left, from.left));
    expect(page.top, inExclusiveRange(to.top, from.top));
    expect(page.width, inExclusiveRange(from.width, to.width));
  }

  testWidgets('the page grows from the tapped card', (tester) async {
    await boot(tester);

    await openHalfWay(tester, find.byKey(const Key('card')));

    expectBetween(pageRect(tester), card, screen);

    await tester.pumpAndSettle();
    expect(pageRect(tester), screen);
  });

  testWidgets('it shrinks back to where the card is now', (tester) async {
    await boot(tester);
    await openHalfWay(tester, find.byKey(const Key('card')));
    await tester.pumpAndSettle();
    final State<StatefulWidget> page = tester.state(find.byType(_Page));

    place.value = const Offset(600, 400);
    await tester.pump();
    MagicRoute.back();
    await tester.pump();
    await tester.pump(duration ~/ 2);

    expectBetween(
      pageRect(tester).translate(-600, -400),
      const Offset(0, 0) & card.size,
      const Offset(-600, -400) & screen.size,
    );
    expect(tester.state(find.byType(_Page)), same(page));

    await tester.pumpAndSettle();
    expect(find.byType(_Page), findsNothing);
  });

  testWidgets('a card that left the tree leaves the platform to close', (
    tester,
  ) async {
    await boot(tester);
    await openHalfWay(tester, find.byKey(const Key('card')));
    await tester.pumpAndSettle();
    final State<StatefulWidget> page = tester.state(find.byType(_Page));

    place.value = null;
    await tester.pump();
    MagicRoute.back();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(tester.state(find.byType(_Page)), same(page));
    await tester.pumpAndSettle();
    expect(find.byType(_Page), findsNothing);
  });

  group('without an origin it is the platform page', () {
    Future<List<Rect>> frames(
      WidgetTester tester,
      RouteTransition transition,
    ) async {
      await boot(tester, transition: transition);
      await tester.tap(find.text('open'));
      await tester.pump();
      final List<Rect> seen = <Rect>[];
      for (int frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        seen.add(pageRect(tester));
      }
      await tester.pumpAndSettle();

      return seen;
    }

    testWidgets('frame by frame', (tester) async {
      final List<Rect> platform = await frames(
        tester,
        RouteTransition.platform,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      MagicRouter.reset();

      expect(await frames(tester, RouteTransition.grow), platform);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('a card opens one page', () {
    Future<void> expectNoGrowth(WidgetTester tester) async {
      await tester.pumpAndSettle();
      expect(find.byType(_Page), findsOneWidget);
      // A grown page is clipped to the card on its way.
      MagicRoute.back();
      await tester.pumpAndSettle();
    }

    Future<void> expectPlatformPush(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(duration ~/ 2);
      expect(pageRect(tester).width, screen.width);
      await expectNoGrowth(tester);
    }

    testWidgets('not one opened later without a touch', (tester) async {
      await boot(tester);
      await openHalfWay(tester, find.byKey(const Key('card')));
      await tester.pumpAndSettle();
      MagicRoute.back();
      await tester.pumpAndSettle();

      MagicRoute.to('/item');

      await expectPlatformPush(tester);
    });

    testWidgets('not one a later touch opens', (tester) async {
      await boot(tester);
      await tester.tap(find.byKey(const Key('inert')));
      await tester.pump();

      await tester.tap(find.text('open'));

      await expectPlatformPush(tester);
    });

    testWidgets('not one opened by code after a tap that opened nothing', (
      tester,
    ) async {
      await boot(tester);
      await tester.tap(find.byKey(const Key('inert')));
      await tester.pump();

      await tester.tapAt(const Offset(400, 100));
      MagicRoute.to('/item');

      await expectPlatformPush(tester);
    });

    testWidgets('not after a drag over it', (tester) async {
      await boot(tester);
      await tester.drag(find.byKey(const Key('card')), const Offset(0, 80));

      MagicRoute.to('/item');

      await expectPlatformPush(tester);
    });
  });

  testWidgets('under reduced motion only the opacity changes', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          disableAnimations: true,
          reduceMotion: true,
        );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await boot(tester);

    await openHalfWay(tester, find.byKey(const Key('card')));

    expect(pageRect(tester), screen);
    final Iterable<double> opacities = tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.byKey(const Key('page')),
            matching: find.byType(Opacity),
          ),
        )
        .map((Opacity widget) => widget.opacity);
    expect(opacities, contains(closeTo(0.5, 0.01)));
    await tester.pumpAndSettle();
  });

  testWidgets('the iOS edge swipe drags it back into the card and pops it', (
    tester,
  ) async {
    await boot(tester);
    await openHalfWay(tester, find.byKey(const Key('card')));
    await tester.pumpAndSettle();

    final TestGesture swipe = await tester.startGesture(const Offset(5, 300));
    await swipe.moveBy(const Offset(30, 0));
    await swipe.moveBy(const Offset(370, 0));
    await tester.pump();

    expectBetween(pageRect(tester), card, screen);

    await swipe.moveBy(const Offset(300, 0));
    await swipe.up();
    await tester.pumpAndSettle();

    expect(find.byType(_Page), findsNothing);
    expect(MagicRouter.instance.topLocation, '/');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets("Android's back gesture shrinks it and pops it", (tester) async {
    await boot(tester);
    await openHalfWay(tester, find.byKey(const Key('card')));
    await tester.pumpAndSettle();

    Future<void> send(String method, [double? progress]) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.backGesture.name,
          SystemChannels.backGesture.codec.encodeMethodCall(
            MethodCall(method, <String, Object>{
              if (progress != null) ...{
                'touchOffset': <double>[5, 300],
                'progress': progress,
                'swipeEdge': 0,
              },
            }),
          ),
          (_) {},
        );

    await send('startBackGesture', 0);
    await send('updateBackGestureProgress', 0.5);
    await tester.pump();

    expectBetween(pageRect(tester), card, screen);

    await send('commitBackGesture');
    await tester.pumpAndSettle();

    expect(find.byType(_Page), findsNothing);
    expect(MagicRouter.instance.topLocation, '/');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a page pushed over a layout with branches grows too', (
    tester,
  ) async {
    MagicRoute.group(
      layoutId: 'tabs',
      branches: ['/'],
      layout: (Widget child) => child,
      routes: () => MagicRoute.page('/', home),
    );
    MagicRoute.page('/item', () => const _Page())
        .stacked()
        .transition(RouteTransition.grow)
        .growMotion(const GrowMotion(duration: duration, curve: Curves.linear));
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();

    await openHalfWay(tester, find.byKey(const Key('card')));

    expect(tester.takeException(), isNull);
    expectBetween(pageRect(tester), card, screen);

    await tester.pumpAndSettle();
    MagicRoute.back();
    await tester.pump();
    await tester.pump(duration ~/ 2);

    expectBetween(pageRect(tester), card, screen);
    await tester.pumpAndSettle();
  });
}

class _Page extends StatefulWidget {
  const _Page();

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand(key: Key('page'));
}
