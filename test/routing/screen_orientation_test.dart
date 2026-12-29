import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

/// Screen orientation per route (#507).
void main() {
  const List<DeviceOrientation> upright = [DeviceOrientation.portraitUp];
  const List<DeviceOrientation> free = DeviceOrientation.values;

  late FakeScreenOrientation asked;

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    MagicRouter.reset();
    Kernel.flush();
    asked = ScreenOrientation.fake();
  });

  void phone(WidgetTester tester) => device(tester, const Size(400, 800));

  Future<void> boot(
    WidgetTester tester, {
    Orientations? config = Orientations.phonePortrait,
  }) async {
    if (config != null) Config.set('routing.orientations', config);
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page(
      '/video',
      () => const Text('video'),
    ).stacked().orientations(Orientations.any);
    MagicRoute.page(
      '/camera',
      () => const Text('camera'),
    ).stacked().orientations(Orientations.any);
    MagicRoute.page(
      '/map',
      () => const Text('map'),
    ).stacked().orientations(Orientations.landscape);
    MagicRoute.page('/text', () => const Text('text')).stacked();
    MagicRoute.page(
      '/sheet',
      () => const Text('sheet'),
    ).overlay(base: '/video');
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, void Function() navigate) async {
    navigate();
    await tester.pumpAndSettle();
  }

  group('the default', () {
    testWidgets('holds a phone upright', (tester) async {
      phone(tester);

      await boot(tester);

      expect(asked.calls, [upright]);
    });

    testWidgets('leaves a tablet free, whatever the size of its window', (
      tester,
    ) async {
      device(tester, const Size(800, 1200));
      await boot(tester);
      expect(asked.calls, [free]);

      tester.view.physicalSize = const Size(400, 1200);
      await tester.pumpAndSettle();

      expect(asked.calls, [free]);
    });

    testWidgets('follows a display that changes', (tester) async {
      phone(tester);
      await boot(tester);

      device(tester, const Size(800, 900));
      await tester.pumpAndSettle();

      expect(asked.current, free);
    });

    testWidgets('may be a fixed list', (tester) async {
      phone(tester);

      await boot(tester, config: Orientations.landscape);

      expect(asked.current, Orientations.landscape.devices);
    });
  });

  group('a route', () {
    testWidgets('frees the phone, and a pop holds it again', (tester) async {
      phone(tester);
      await boot(tester);

      await go(tester, () => MagicRoute.to('/video'));
      expect(asked.current, free);

      await go(tester, MagicRoute.back);
      expect(asked.current, upright);
    });

    testWidgets('keeps the screen free until the last freeing one closed', (
      tester,
    ) async {
      phone(tester);
      await boot(tester);
      await go(tester, () => MagicRoute.to('/video'));
      await go(tester, () => MagicRoute.to('/camera'));

      await go(tester, MagicRoute.back);
      await go(tester, () => MagicRoute.replace('/camera'));
      expect(asked.calls, [upright, free]);

      await go(tester, MagicRoute.back);
      expect(asked.current, upright);
    });

    testWidgets('that is covered gives way to the page over it', (
      tester,
    ) async {
      phone(tester);
      await boot(tester);
      await go(tester, () => MagicRoute.to('/video'));

      await go(tester, () => MagicRoute.to('/text'));
      expect(asked.current, upright);

      await go(tester, MagicRoute.back);
      expect(asked.current, free);
    });

    testWidgets('keeps it under a sheet that names none', (tester) async {
      phone(tester);
      await boot(tester);
      await go(tester, () => MagicRoute.to('/video'));

      await go(tester, () => MagicRoute.to('/sheet'));

      expect(find.text('sheet'), findsOneWidget);
      expect(asked.current, free);
    });

    testWidgets('that is replaced lets go', (tester) async {
      phone(tester);
      await boot(tester);
      await go(tester, () => MagicRoute.to('/video'));

      await go(tester, () => MagicRoute.replace('/map'));

      expect(asked.current, Orientations.landscape.devices);
    });

    testWidgets('frees it without any default, and gives it back', (
      tester,
    ) async {
      phone(tester);
      await boot(tester, config: null);
      expect(asked.calls, isEmpty);

      await go(tester, () => MagicRoute.to('/video'));
      await go(tester, MagicRoute.back);

      expect(asked.calls, [free, <DeviceOrientation>[]]);
    });
  });

  testWidgets('a branch switch follows the page it shows', (tester) async {
    phone(tester);
    Config.set('routing.orientations', 'phonePortrait');
    MagicRoute.group(
      layoutId: 'tabs',
      branches: ['/', '/watch'],
      layout: (Widget child) => child,
      routes: () {
        MagicRoute.page('/', () => const Text('home'));
        MagicRoute.page(
          '/watch',
          () => const Text('watch'),
        ).orientations(Orientations.any);
      },
    );
    await tester.pumpWidget(
      WidgetsApp.router(
        color: const Color(0xFFFFFFFF),
        routerConfig: MagicRouter.instance.routerConfig,
      ),
    );
    await tester.pumpAndSettle();

    await go(tester, () => MagicRoute.to('/watch'));
    expect(asked.current, free);

    await go(tester, () => MagicRoute.to('/'));
    expect(asked.current, upright);
  });

  testWidgets('what is acquired counts over the page, until released', (
    tester,
  ) async {
    phone(tester);
    await boot(tester);

    final VoidCallback first = ScreenOrientation.acquire(Orientations.any);
    final VoidCallback second = ScreenOrientation.acquire(Orientations.any);
    first();
    first();
    expect(asked.current, free);

    second();
    second();
    expect(asked.current, upright);

    // A release too many does not lock the next freeing route.
    await go(tester, () => MagicRoute.to('/video'));
    expect(asked.current, free);
  });

  testWidgets('with nothing configured the platform is never asked', (
    tester,
  ) async {
    phone(tester);
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/text', () => const Text('text')).stacked();
    await tester.pumpWidget(
      WidgetsApp.router(
        color: const Color(0xFFFFFFFF),
        routerConfig: MagicRouter.instance.routerConfig,
      ),
    );
    await go(tester, () => MagicRoute.to('/text'));

    expect(asked.calls, isEmpty);
  });

  testWidgets('on the web nothing is asked', (tester) async {
    phone(tester);
    ScreenOrientation.isWeb = true;

    await boot(tester);
    await go(tester, () => MagicRoute.to('/video'));
    ScreenOrientation.acquire(Orientations.landscape);

    expect(asked.calls, isEmpty);
  });

  testWidgets('without the fake the platform channel is asked', (tester) async {
    phone(tester);
    ScreenOrientation.unfake();
    final List<Object?> calls = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          calls.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await boot(tester);

    expect(calls, [
      ['DeviceOrientation.portraitUp'],
    ]);
  });
}

/// A display of [size] logical pixels, filled by the window.
void device(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.display.devicePixelRatio = 1;
  tester.view.display.size = size;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  addTearDown(tester.view.display.reset);
}
