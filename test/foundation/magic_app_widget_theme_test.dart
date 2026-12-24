import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

const Key _home = Key('home');

const MethodChannel _secureStorage = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);

void main() {
  MagicTest.init();

  late FakeVaultService vault;

  setUp(() {
    Log.fake();
    vault = Vault.fake();
  });

  MagicApplication app(ValueChanged<Brightness>? onThemeChanged) {
    return MagicApplication(
      title: 'App',
      onThemeChanged: onThemeChanged,
      onInit: () => MagicRoute.page('/', () => const SizedBox(key: _home)),
    );
  }

  // Unmounts any earlier app first, so this is a cold start on the same vault.
  Future<WindThemeController> start(
    WidgetTester tester, {
    ValueChanged<Brightness>? onThemeChanged,
  }) async {
    await tester.pumpWidget(const SizedBox());
    MagicRouter.reset();
    await tester.pumpWidget(app(onThemeChanged));
    await tester.pumpAndSettle();

    return WindTheme.of(tester.element(find.byKey(_home)));
  }

  void usePlatform(WidgetTester tester, Brightness brightness) {
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  }

  void pin(WindThemeController controller, Brightness brightness) {
    controller.setTheme(
      controller.data.copyWith(brightness: brightness, syncWithSystem: false),
    );
  }

  Future<String?> stored() => vault.get('theme_mode');

  testWidgets('a chosen dark theme is restored pinned', (tester) async {
    usePlatform(tester, Brightness.light);

    pin(await start(tester), Brightness.dark);
    await tester.pumpAndSettle();
    final restarted = await start(tester);

    expect(restarted.brightness, Brightness.dark);
    expect(restarted.data.syncWithSystem, isFalse);
  });

  testWidgets('a return to the system theme survives a restart', (
    tester,
  ) async {
    usePlatform(tester, Brightness.light);
    final changes = <Brightness>[];
    final controller = await start(tester, onThemeChanged: changes.add);

    pin(controller, Brightness.dark);
    await tester.pumpAndSettle();
    controller.resetToSystem();
    await tester.pumpAndSettle();

    expect(await stored(), 'system');
    expect(changes, [Brightness.dark, Brightness.light]);

    final restarted = await start(tester);

    expect(restarted.data.syncWithSystem, isTrue);
    expect(restarted.brightness, Brightness.light);
  });

  testWidgets('a return to the system theme is stored when the brightness '
      'does not change', (tester) async {
    usePlatform(tester, Brightness.dark);
    final changes = <Brightness>[];
    final controller = await start(tester, onThemeChanged: changes.add);

    pin(controller, Brightness.dark);
    await tester.pumpAndSettle();
    expect(await stored(), 'dark');

    controller.resetToSystem();
    await tester.pumpAndSettle();

    expect(await stored(), 'system');
    expect(changes, isEmpty);
    expect((await start(tester)).data.syncWithSystem, isTrue);
  });

  testWidgets('pinning the brightness on screen replaces the system choice', (
    tester,
  ) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);

    pin(controller, Brightness.dark);
    controller.resetToSystem();
    pin(controller, Brightness.light);
    await tester.pumpAndSettle();

    expect(await stored(), 'light');
  });

  testWidgets('a reset to the system theme replaces a brightness forced while '
      'following it', (tester) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);

    controller.setTheme(controller.data.copyWith(brightness: Brightness.dark));
    await tester.pumpAndSettle();
    expect(await stored(), 'dark');

    controller.resetToSystem();
    await tester.pumpAndSettle();

    expect(await stored(), 'system');
  });

  testWidgets('platform brightness changes while following the system store '
      'nothing', (tester) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);

    usePlatform(tester, Brightness.dark);
    await tester.pumpAndSettle();
    expect(controller.brightness, Brightness.dark);
    usePlatform(tester, Brightness.light);
    await tester.pumpAndSettle();

    expect(vault.recorded.where((entry) => entry.operation == 'put'), isEmpty);
  });

  testWidgets('a rebuild of the application keeps following the choice', (
    tester,
  ) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);
    pin(controller, Brightness.dark);
    await tester.pumpAndSettle();

    await tester.pumpWidget(app(null));
    await tester.pumpAndSettle();
    expect(controller.brightness, Brightness.dark);
    expect(await stored(), 'dark');

    controller.resetToSystem();
    await tester.pumpAndSettle();

    expect(await stored(), 'system');
  });

  testWidgets('two changes in one frame end with the last one, even when the '
      'first write is slower', (tester) async {
    usePlatform(tester, Brightness.light);
    final items = <String, String>{};
    final firstWrite = Completer<void>();
    var writes = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _secureStorage,
      (call) async {
        final arguments = call.arguments as Map<Object?, Object?>;
        final key = arguments['key'] as String;
        if (call.method == 'read') return items[key];
        if (++writes == 1) await firstWrite.future;
        items[key] = arguments['value'] as String;

        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _secureStorage,
        null,
      ),
    );
    Magic.app.setInstance('vault', MagicVaultService());
    final controller = await start(tester);

    pin(controller, Brightness.dark);
    controller.resetToSystem();
    await tester.pump();
    firstWrite.complete();
    await tester.pumpAndSettle();

    expect(writes, greaterThan(1));
    expect(items['theme_mode'], 'system');
  });

  for (final (saved, brightness) in [
    ('light', Brightness.light),
    ('dark', Brightness.dark),
  ]) {
    testWidgets('a stored $saved theme is restored pinned', (tester) async {
      usePlatform(
        tester,
        brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      );
      await vault.put('theme_mode', saved);

      final controller = await start(tester);

      expect(controller.brightness, brightness);
      expect(controller.data.syncWithSystem, isFalse);
    });
  }

  testWidgets('theme changes throw nothing without a vault', (tester) async {
    Vault.unfake();
    final controller = await start(tester);

    pin(controller, Brightness.dark);
    controller.resetToSystem();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
