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

  /// Whether the card is in the tree and not painted.
  late ValueNotifier<bool> hidden;

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
    place = ValueNotifier<Offset?>(card.topLeft);
    hidden = ValueNotifier<bool>(false);
  });

  Widget home([String target = '/item']) => Stack(
    children: [
      ValueListenableBuilder<Offset?>(
        valueListenable: place,
        builder: (_, Offset? at, _) => at == null
            ? const SizedBox.shrink()
            : Positioned(
                left: at.dx,
                top: at.dy,
                child: ValueListenableBuilder<bool>(
                  valueListenable: hidden,
                  builder: (_, bool offstage, Widget? child) =>
                      Offstage(offstage: offstage, child: child),
                  child: GrowOrigin(
                    child: GestureDetector(
                      onTap: () => MagicRoute.to(target),
                      child: const ColoredBox(
                        key: Key('card'),
                        color: Color(0xFF0000FF),
                        child: SizedBox(width: 100, height: 60),
                      ),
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
            child: const ColoredBox(
              key: Key('inert'),
              color: Color(0xFF00FF00),
              child: SizedBox(width: 40, height: 40),
            ),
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
    Duration? reducedDuration,
  }) async {
    MagicRoute.page('/', home);
    MagicRoute.page('/item', () => const _Page())
        .stacked()
        .transition(transition)
        .growMotion(
          GrowMotion(
            duration: duration,
            reducedDuration: reducedDuration,
            curve: Curves.linear,
          ),
        );
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  Rect pageRect(WidgetTester tester) =>
      tester.getRect(find.byKey(const Key('page')));

  /// What Android sends while a back gesture is under way.
  Future<void> send(WidgetTester tester, String method, [double? progress]) =>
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

  /// A layout with two branches, the first of which holds the card and the
  /// page it grows into, and `/top` over the layout.
  Future<void> bootBranches(WidgetTester tester) async {
    MagicRoute.group(
      layoutId: 'tabs',
      branches: ['/list', '/b'],
      layout: (Widget child) => child,
      routes: () {
        MagicRoute.page('/list', () => home('/list/item'));
        MagicRoute.page('/list/item', () => const _Page())
            .transition(RouteTransition.grow)
            .growMotion(
              const GrowMotion(duration: duration, curve: Curves.linear),
            );
        MagicRoute.page('/b', () => const Text('tab b'));
      },
    );
    MagicRoute.page(
      '/top',
      () => const SizedBox.expand(key: Key('top')),
    ).stacked();
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
    MagicRoute.to('/list');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('card')));
    await tester.pumpAndSettle();
  }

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

    testWidgets('not one opened by code later, after a tap that opened '
        'nothing', (tester) async {
      await boot(tester);
      await tester.tap(find.byKey(const Key('inert')));
      await tester.pump(const Duration(seconds: 2));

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

  group('the cross-fade under reduced motion', () {
    const Duration reduced = Duration(milliseconds: 200);

    double opacity(WidgetTester tester) => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(const Key('page')),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;

    /// Opens the page from its card and closes it, and says how visible it was
    /// 100 ms into each, and whether it was all there, or gone, at 200 ms.
    Future<List<Object>> run(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('card')));
      await tester.pump();
      await tester.pump(reduced ~/ 2);
      final double opening = opacity(tester);
      await tester.pump(reduced ~/ 2);
      final bool isOpen = opacity(tester) == 1;
      await tester.pumpAndSettle();

      MagicRoute.back();
      await tester.pump();
      await tester.pump(reduced ~/ 2);
      final double closing = opacity(tester);
      await tester.pump(reduced ~/ 2);
      final bool isClosed = opacity(tester) == 0;
      await tester.pumpAndSettle();
      expect(find.byType(_Page), findsNothing);

      return [opening, isOpen, closing, isClosed];
    }

    for (final (String setting, FakeAccessibilityFeatures features) in const [
      ('disableAnimations', FakeAccessibilityFeatures(disableAnimations: true)),
      ('reduceMotion', FakeAccessibilityFeatures(reduceMotion: true)),
    ]) {
      testWidgets('takes its own duration both ways ($setting)', (
        tester,
      ) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = features;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await boot(tester, reducedDuration: reduced);

        expect(await run(tester), [
          closeTo(0.5, 0.01),
          true,
          closeTo(0.5, 0.01),
          true,
        ]);
      });

      testWidgets('takes the duration of the growth without one ($setting)', (
        tester,
      ) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = features;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await boot(tester);

        expect(await run(tester), [
          closeTo(0.25, 0.01),
          false,
          closeTo(0.75, 0.01),
          false,
        ]);
      });
    }

    testWidgets('leaves the growth as it is without reduced motion', (
      tester,
    ) async {
      await boot(tester, reducedDuration: reduced);

      await openHalfWay(tester, find.byKey(const Key('card')));

      expectBetween(pageRect(tester), card, screen);
      await tester.pumpAndSettle();
      MagicRoute.back();
      await tester.pump();
      await tester.pump(duration ~/ 2);
      expectBetween(pageRect(tester), card, screen);
      await tester.pumpAndSettle();
    });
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

    await send(tester, 'startBackGesture', 0);
    await send(tester, 'updateBackGestureProgress', 0.8);
    await tester.pump();

    final Rect dragged = pageRect(tester);
    expectBetween(dragged, card, screen);

    // It goes on from where the finger left it.
    await send(tester, 'commitBackGesture');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(pageRect(tester).width, lessThanOrEqualTo(dragged.width));
    await tester.pumpAndSettle();

    expect(find.byType(_Page), findsNothing);
    expect(MagicRouter.instance.topLocation, '/');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final (String end, bool closes) in [
    ('commitBackGesture', true),
    ('cancelBackGesture', false),
  ]) {
    testWidgets('a card that leaves the tree during the drag does not strand '
        'the gesture ($end)', (tester) async {
      await boot(tester);
      await openHalfWay(tester, find.byKey(const Key('card')));
      await tester.pumpAndSettle();

      await send(tester, 'startBackGesture', 0);
      place.value = null;
      await send(tester, 'updateBackGestureProgress', 0.4);
      await tester.pump();
      expectBetween(pageRect(tester), card, screen);
      await send(tester, 'updateBackGestureProgress', 0.6);
      await tester.pump();
      await send(tester, end);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(_Page), closes ? findsNothing : findsOneWidget);
      if (!closes) {
        expect(pageRect(tester), screen);
        MagicRoute.back();
        await tester.pumpAndSettle();
      }
      // A navigator that still waits for the gesture to end takes no touch.
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(_Page), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('a page whose card is gone closes as the platform page does', (
    tester,
  ) async {
    Future<double> closing(RouteTransition transition) async {
      await boot(tester, transition: transition);
      await tester.tap(find.byKey(const Key('card')));
      await tester.pump();
      hidden.value = true;
      await tester.pumpAndSettle();
      await send(tester, 'startBackGesture', 0);
      await send(tester, 'updateBackGestureProgress', 0.6);
      await tester.pump();
      await send(tester, 'commitBackGesture');
      await tester.pump();
      final double left = ModalRoute.of(tester.element(find.byType(_Page)))!
          .animation!
          .value;
      await tester.pumpAndSettle();
      expect(find.byType(_Page), findsNothing);

      return left;
    }

    final double platform = await closing(RouteTransition.platform);
    await tester.pumpWidget(const SizedBox.shrink());
    MagicRouter.reset();
    hidden.value = false;

    expect(await closing(RouteTransition.grow), platform);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a card that comes back during the drag leaves it to the '
      'platform', (tester) async {
    await boot(tester);
    await openHalfWay(tester, find.byKey(const Key('card')));
    hidden.value = true;
    await tester.pumpAndSettle();

    await send(tester, 'startBackGesture', 0);
    await send(tester, 'updateBackGestureProgress', 0.4);
    await tester.pump();
    hidden.value = false;
    await tester.pump();
    await send(tester, 'updateBackGestureProgress', 0.6);
    await tester.pump();
    await send(tester, 'commitBackGesture');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(_Page), findsNothing);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(_Page), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a grown page covered by another leaves the back gesture to it', (
    tester,
  ) async {
    await bootBranches(tester);
    MagicRoute.push('/top');
    await tester.pumpAndSettle();

    await send(tester, 'startBackGesture', 0);
    await send(tester, 'updateBackGestureProgress', 0.5);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await send(tester, 'commitBackGesture');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('top')), findsNothing);
    expect(find.byType(_Page), findsOneWidget);
    expect(MagicRouter.instance.topLocation, '/list/item');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a grown page in a hidden branch takes no back gesture', (
    tester,
  ) async {
    await bootBranches(tester);
    MagicRoute.to('/b');
    await tester.pumpAndSettle();

    await send(tester, 'startBackGesture', 0);
    await send(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    MagicRoute.to('/list/item');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(_Page), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('under reduced motion a card that left the tree still '
      'cross-fades', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          disableAnimations: true,
          reduceMotion: true,
        );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await boot(tester);
    await openHalfWay(tester, find.byKey(const Key('card')));
    await tester.pumpAndSettle();

    place.value = null;
    await tester.pump();
    MagicRoute.back();
    await tester.pump();
    await tester.pump(duration ~/ 2);

    expect(pageRect(tester), screen);
    await tester.pumpAndSettle();
    expect(find.byType(_Page), findsNothing);
  });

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
