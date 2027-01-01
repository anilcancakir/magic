import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/src/routing/magic_grow_page.dart' show MagicGrowPage;
import 'package:material_ui/material_ui.dart';

/// A layout opened from a page outside it opens the way the route it is opened
/// with declares (#518).
void main() {
  const Rect card = Rect.fromLTWH(50, 200, 100, 60);
  const Rect screen = Rect.fromLTWH(0, 0, 800, 600);
  const Duration duration = Duration(milliseconds: 400);
  const GrowMotion motion = GrowMotion(
    duration: duration,
    curve: Curves.linear,
  );

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
  });

  tearDown(MagicRouter.reset);

  Widget home() => Stack(
    children: [
      Positioned.fromRect(
        rect: card,
        child: GrowOrigin(
          child: GestureDetector(
            onTap: () => MagicRoute.to('/items/7'),
            child: const ColoredBox(key: Key('card'), color: Color(0xFF0000FF)),
          ),
        ),
      ),
    ],
  );

  RouteDefinition item() => MagicRoute.page(
    '/items/:id',
    (String id) => SizedBox.expand(key: Key('item $id')),
  ).stacked();

  RouteDefinition growingItem() =>
      item().transition(RouteTransition.grow).growMotion(motion);

  void plain() =>
      MagicRoute.page('/plain', () => const SizedBox.expand(key: Key('plain')));

  void plainStacked() => MagicRoute.page(
    '/second',
    () => const SizedBox.expand(key: Key('second')),
  ).stacked().transition(RouteTransition.platform);

  Future<void> boot(
    WidgetTester tester,
    VoidCallback routes, {
    List<String> branches = const [],
    Widget Function()? app,
  }) async {
    MagicRoute.page('/', home);
    MagicRoute.group(
      layoutId: 'full',
      layout: (Widget child) => _Shell(child: child),
      branches: branches,
      routes: routes,
    );
    await tester.pumpWidget(
      app?.call() ??
          MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapCard(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('card')));
    await tester.pump();
    await tester.pump(duration ~/ 2);
  }

  Finder shell() => find.byType(_Shell, skipOffstage: false);

  Page<Object?> shellPage(WidgetTester tester) =>
      ModalRoute.of(tester.element(shell()))!.settings as Page<Object?>;

  void expectBetween(Rect page) {
    expect(page.left, inExclusiveRange(screen.left, card.left));
    expect(page.top, inExclusiveRange(screen.top, card.top));
    expect(page.width, inExclusiveRange(card.width, screen.width));
  }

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

  group('a grow route', () {
    testWidgets('grows the layout from the card, and its own page once', (
      tester,
    ) async {
      await boot(tester, growingItem);

      await tapCard(tester);

      final Rect grown = tester.getRect(shell());
      expectBetween(grown);
      // Nothing of its own moves inside the layout.
      expect(tester.getRect(find.byKey(const Key('item 7'))), grown);

      await tester.pumpAndSettle();
      expect(tester.getRect(shell()), screen);

      MagicRoute.back();
      await tester.pump();
      await tester.pump(duration ~/ 2);
      expectBetween(tester.getRect(shell()));
      await tester.pumpAndSettle();
      expect(shell(), findsNothing);
      expect(MagicRouter.instance.topLocation, '/');
    });

    testWidgets('a second page moves by itself and the layout stays still', (
      tester,
    ) async {
      await boot(tester, () {
        growingItem();
        plainStacked();
      });
      await tapCard(tester);
      await tester.pumpAndSettle();
      final State<StatefulWidget> state = tester.state(shell());

      MagicRoute.to('/second');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(shell()), screen);
      expect(
        tester.getRect(find.byKey(const Key('second'))).left,
        greaterThan(0),
      );
      await tester.pumpAndSettle();
      expect(tester.state(shell()), same(state));

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('item 7')), findsOneWidget);
      expect(tester.state(shell()), same(state));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a plain page that takes its place keeps the layout', (
      tester,
    ) async {
      await boot(tester, () {
        growingItem();
        plain();
      });
      await tapCard(tester);
      await tester.pumpAndSettle();
      final State<StatefulWidget> state = tester.state(shell());

      MagicRoute.to('/plain');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('plain')), findsOneWidget);
      expect(tester.state(shell()), same(state));
      expect(shellPage(tester), isA<MagicGrowPage<dynamic>>());
    });

    testWidgets('the layout left and opened again in one frame is kept', (
      tester,
    ) async {
      await boot(tester, () {
        growingItem();
        plain();
      });
      await tapCard(tester);
      await tester.pumpAndSettle();
      final State<StatefulWidget> state = tester.state(shell());

      MagicRoute.to('/');
      MagicRoute.to('/plain');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('plain')), findsOneWidget);
      expect(tester.state(shell()), same(state));
    });

    for (final bool isSettled in const [true, false]) {
      testWidgets('the next opening decides anew '
          '(${isSettled ? 'after' : 'while'} the layout closes)', (
        tester,
      ) async {
        await boot(tester, () {
          growingItem();
          plain();
        });
        await tapCard(tester);
        await tester.pumpAndSettle();

        MagicRoute.back();
        await tester.pump();
        if (isSettled) {
          await tester.pumpAndSettle();
        } else {
          await tester.pump(duration ~/ 4);
        }
        MagicRoute.to('/plain');
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(shellPage(tester), isA<MaterialPage<dynamic>>());

        MagicRoute.to('/');
        await tester.pumpAndSettle();
        await tapCard(tester);
        expectBetween(tester.getRect(shell()));
        await tester.pumpAndSettle();
      });
    }

    testWidgets('closed and opened again in one frame decides anew', (
      tester,
    ) async {
      await boot(tester, () {
        growingItem();
        plainStacked();
      });
      await tapCard(tester);
      await tester.pumpAndSettle();

      MagicRoute.back();
      MagicRoute.to('/second');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(shellPage(tester), isA<MagicPlatformPage<dynamic>>());
    });

    testWidgets('a soft restart keeps the page of the layout', (tester) async {
      await boot(tester, () {
        growingItem();
        plain();
      }, app: () => const MagicApplication(title: 'test'));
      await tapCard(tester);
      await tester.pumpAndSettle();
      MagicRoute.to('/plain');
      await tester.pumpAndSettle();
      final ModalRoute<Object?> route = ModalRoute.of(tester.element(shell()))!;

      Magic.reload();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(ModalRoute.of(tester.element(shell())), same(route));
    });

    testWidgets('a sheet opened with it does not answer for it', (
      tester,
    ) async {
      MagicRoute.page(
        '/sheet',
        () => const SizedBox(height: 100, key: Key('sheet')),
      ).overlay(base: '/');
      await boot(tester, growingItem);

      MagicRoute.to('/items/7');
      MagicRoute.to('/sheet');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sheet')), findsOneWidget);
      expect(shellPage(tester), isA<MagicGrowPage<dynamic>>());
    });

    testWidgets('the same layout opened over itself settles each page', (
      tester,
    ) async {
      MagicRoute.page(
        '/between',
        () => const SizedBox.expand(key: Key('between')),
      ).stacked();
      await boot(tester, () {
        growingItem();
        plainStacked();
      });
      await tapCard(tester);
      await tester.pumpAndSettle();
      final State<StatefulWidget> first = tester.state(shell());

      MagicRoute.to('/between');
      await tester.pumpAndSettle();
      MagicRoute.to('/second');
      await tester.pumpAndSettle();

      final List<Page<Object?>> pages = [
        for (final Element element in shell().evaluate())
          ModalRoute.of(element)!.settings as Page<Object?>,
      ];
      expect(pages, hasLength(2));
      expect(pages.whereType<MagicGrowPage<dynamic>>(), hasLength(1));
      expect(pages.whereType<MagicPlatformPage<dynamic>>(), hasLength(1));

      MagicRoute.back();
      await tester.pumpAndSettle();
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(tester.state(shell()), same(first));
    });

    testWidgets('the iOS edge swipe closes the layout into the card', (
      tester,
    ) async {
      await boot(tester, growingItem);
      await tapCard(tester);
      await tester.pumpAndSettle();

      final TestGesture swipe = await tester.startGesture(const Offset(5, 300));
      await swipe.moveBy(const Offset(30, 0));
      await swipe.moveBy(const Offset(370, 0));
      await tester.pump();
      expectBetween(tester.getRect(shell()));

      await swipe.moveBy(const Offset(300, 0));
      await swipe.up();
      await tester.pumpAndSettle();
      expect(shell(), findsNothing);
      expect(MagicRouter.instance.topLocation, '/');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("Android's back gesture closes the layout into the card, and "
        'the page on top of it first', (tester) async {
      await boot(tester, () {
        growingItem();
        plainStacked();
      });
      await tapCard(tester);
      await tester.pumpAndSettle();
      MagicRoute.to('/second');
      await tester.pumpAndSettle();

      await send(tester, 'startBackGesture', 0);
      await send(tester, 'updateBackGestureProgress', 0.8);
      await tester.pump();
      expect(tester.getRect(shell()), screen);
      await send(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(MagicRouter.instance.topLocation, '/items/7');

      await send(tester, 'startBackGesture', 0);
      await send(tester, 'updateBackGestureProgress', 0.8);
      await tester.pump();
      expectBetween(tester.getRect(shell()));
      await send(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(shell(), findsNothing);
      expect(MagicRouter.instance.topLocation, '/');
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('grows a layout with branches, which keeps them', (
      tester,
    ) async {
      await boot(tester, () {
        MagicRoute.page(
          '/items',
          () => const SizedBox.expand(key: Key('list')),
        );
        growingItem();
        plain();
      }, branches: ['/items', '/plain']);

      await tapCard(tester);
      expectBetween(tester.getRect(shell()));
      await tester.pumpAndSettle();
      final State<StatefulWidget> state = tester.state(shell());
      final Element item = tester.element(find.byKey(const Key('item 7')));

      MagicRoute.to('/plain');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('plain')), findsOneWidget);
      expect(tester.state(shell()), same(state));

      MagicShell.of(tester.element(find.byKey(const Key('plain')))).open(0);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.state(shell()), same(state));
      expect(tester.element(find.byKey(const Key('item 7'))), same(item));
    });
  });

  group('the page of the layout', () {
    for (final (RouteTransition transition, Matcher kind) in [
      (RouteTransition.platform, isA<MagicPlatformPage<dynamic>>()),
      (RouteTransition.fade, isA<CustomTransitionPage<dynamic>>()),
      (RouteTransition.slideRight, isA<CustomTransitionPage<dynamic>>()),
      (RouteTransition.slideUp, isA<CustomTransitionPage<dynamic>>()),
      (RouteTransition.scale, isA<CustomTransitionPage<dynamic>>()),
      (RouteTransition.none, isA<NoTransitionPage<dynamic>>()),
    ]) {
      testWidgets('takes ${transition.name} and keeps its identity', (
        tester,
      ) async {
        await boot(tester, () => item().transition(transition));

        MagicRoute.to('/items/7?tab=a');
        await tester.pumpAndSettle();

        final Page<Object?> page = shellPage(tester);
        expect(page, kind);
        expect(page.name, isNull);
        expect(page.arguments, {'id': '7', 'tab': 'a'});
        expect(page.restorationId, (page.key! as ValueKey<String>).value);
      });
    }

    testWidgets('is a MaterialPage when the route declares nothing, whatever '
        'the default', (tester) async {
      MagicRouter.instance.defaultTransition = RouteTransition.fade;
      await boot(tester, item);

      MagicRoute.to('/items/7');
      await tester.pumpAndSettle();

      expect(shellPage(tester), isA<MaterialPage<dynamic>>());
    });

    testWidgets('leaves the name of the route to the page inside', (
      tester,
    ) async {
      final _Names names = _Names();
      MagicRouter.instance.addObserver(names);
      await boot(tester, () => growingItem().name('item'));

      await tapCard(tester);
      await tester.pumpAndSettle();

      expect(names.seen.where((name) => name == 'item'), hasLength(1));
    });
  });

  group('swipeBack(false)', () {
    Future<void> swipe(WidgetTester tester) async {
      await tester.dragFrom(const Offset(5, 300), const Offset(700, 0));
      await tester.pumpAndSettle();
    }

    testWidgets('alone keeps the swipe from closing the layout', (
      tester,
    ) async {
      await boot(tester, () => item().swipeBack(false));
      MagicRoute.to('/items/7');
      await tester.pumpAndSettle();

      await swipe(tester);

      expect(MagicRouter.instance.topLocation, '/items/7');
      expect(shellPage(tester), isA<MagicPlatformPage<dynamic>>());
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('is read from the first page now in the layout', (
      tester,
    ) async {
      await boot(tester, () {
        growingItem();
        plainStacked();
        MagicRoute.page(
          '/held',
          () => const Text('held'),
        ).stacked().swipeBack(false);
      });
      await tapCard(tester);
      await tester.pumpAndSettle();
      final State<StatefulWidget> state = tester.state(shell());

      // A page over the first one does not speak for the layout.
      MagicRoute.to('/held');
      await tester.pumpAndSettle();
      expect((shellPage(tester) as MagicGrowPage<dynamic>).swipeBack, isTrue);

      // Another first page does.
      MagicRoute.back();
      await tester.pumpAndSettle();
      MagicRoute.replace('/held');
      await tester.pumpAndSettle();
      expect(tester.state(shell()), same(state));
      expect((shellPage(tester) as MagicGrowPage<dynamic>).swipeBack, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}

class _Shell extends StatefulWidget {
  const _Shell({required this.child});

  final Widget child;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  @override
  Widget build(BuildContext context) => widget.child;
}

/// Hears what the root navigator and the one inside a layout report.
class _Names extends NavigatorObserver {
  final List<String?> seen = <String?>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      seen.add(route.settings.name);
}
