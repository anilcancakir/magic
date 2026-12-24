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

  MagicApplication app({
    WindThemeData? theme,
    ValueChanged<Brightness>? onThemeChanged,
  }) {
    return MagicApplication(
      title: 'App',
      windTheme: theme,
      onThemeChanged: onThemeChanged,
      onInit: () => MagicRoute.page('/', () => const SizedBox(key: _home)),
    );
  }

  // Unmounts any earlier app first, so this is a cold start on the same vault.
  Future<WindThemeController> start(
    WidgetTester tester, {
    WindThemeData? theme,
    ValueChanged<Brightness>? onThemeChanged,
  }) async {
    await tester.pumpWidget(const SizedBox());
    MagicRouter.reset();
    await tester.pumpWidget(app(theme: theme, onThemeChanged: onThemeChanged));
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

  Iterable<Object> writes() =>
      vault.recorded.where((entry) => entry.operation == 'put');

  // What an app does when its own settings change the theme it passes down.
  Future<void> rebuild(
    WidgetTester tester,
    WindThemeData theme, {
    ValueChanged<Brightness>? onThemeChanged,
  }) async {
    await tester.pumpWidget(app(theme: theme, onThemeChanged: onThemeChanged));
    await tester.pumpAndSettle();
  }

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

  testWidgets('a reset after the platform caught up with a forced brightness '
      'is stored', (tester) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);
    controller.setTheme(controller.data.copyWith(brightness: Brightness.dark));
    await tester.pumpAndSettle();
    usePlatform(tester, Brightness.dark);
    await tester.pumpAndSettle();
    expect(await stored(), 'dark');

    controller.resetToSystem();
    await tester.pumpAndSettle();

    expect(await stored(), 'system');
    expect((await start(tester)).data.syncWithSystem, isTrue);
  });

  testWidgets('a forced brightness survives later platform and theme changes', (
    tester,
  ) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);
    controller.setTheme(controller.data.copyWith(brightness: Brightness.dark));
    await tester.pumpAndSettle();

    usePlatform(tester, Brightness.dark);
    await tester.pumpAndSettle();
    controller.updateTheme(baseSpacingUnit: 8);
    usePlatform(tester, Brightness.light);
    await tester.pumpAndSettle();
    usePlatform(tester, Brightness.dark);
    await tester.pumpAndSettle();

    expect(await stored(), 'dark');
    usePlatform(tester, Brightness.light);
    final restarted = await start(tester);
    expect(restarted.brightness, Brightness.dark);
    expect(restarted.data.syncWithSystem, isFalse);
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

    expect(writes(), isEmpty);
  });

  testWidgets(
    'a theme set with its own brightness is stored as that brightness '
    'while it follows the system',
    (tester) async {
      usePlatform(tester, Brightness.light);
      await vault.put('theme_mode', 'light');
      final controller = await start(tester);

      controller.setTheme(WindThemeData(brightness: Brightness.dark));
      await tester.pumpAndSettle();

      expect(await stored(), 'dark');
      expect((await start(tester)).brightness, Brightness.dark);
    },
  );

  testWidgets('a new theme from the parent keeps a pinned choice and writes '
      'nothing', (tester) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);
    pin(controller, Brightness.light);
    await tester.pumpAndSettle();
    final written = writes().length;

    await rebuild(tester, WindThemeData(baseSpacingUnit: 8));

    expect(controller.data.baseSpacingUnit, 8);
    expect(controller.data.syncWithSystem, isFalse);
    expect(await stored(), 'light');
    expect(writes(), hasLength(written));
  });

  testWidgets(
    'a new theme from the parent keeps the system choice made after a '
    'stored one',
    (tester) async {
      usePlatform(tester, Brightness.light);
      await vault.put('theme_mode', 'dark');
      final controller = await start(tester);
      controller.resetToSystem();
      await tester.pumpAndSettle();
      final written = writes().length;

      await rebuild(tester, WindThemeData(baseSpacingUnit: 8));

      expect(controller.data.baseSpacingUnit, 8);
      expect(controller.data.syncWithSystem, isTrue);
      expect(controller.brightness, Brightness.light);
      expect(writes(), hasLength(written));
    },
  );

  testWidgets('a new theme from the parent leaves a following app on the '
      'platform brightness', (tester) async {
    usePlatform(tester, Brightness.dark);
    final controller = await start(tester);

    await rebuild(tester, WindThemeData(baseSpacingUnit: 8));

    expect(controller.data.baseSpacingUnit, 8);
    expect(controller.brightness, Brightness.dark);
    expect(writes(), isEmpty);
  });

  testWidgets('a brightness the parent changes applies when nothing was chosen '
      'and is not stored', (tester) async {
    usePlatform(tester, Brightness.light);
    final changes = <Brightness>[];
    final controller = await start(tester, onThemeChanged: changes.add);

    await rebuild(
      tester,
      WindThemeData(brightness: Brightness.dark, syncWithSystem: false),
      onThemeChanged: changes.add,
    );

    expect(controller.brightness, Brightness.dark);
    expect(controller.data.syncWithSystem, isFalse);
    expect(changes, [Brightness.dark]);
    expect(writes(), isEmpty);
  });

  testWidgets('a brightness the parent changes does not replace a choice', (
    tester,
  ) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);
    pin(controller, Brightness.dark);
    await tester.pumpAndSettle();
    final written = writes().length;

    await rebuild(tester, WindThemeData(baseSpacingUnit: 8));
    await rebuild(tester, WindThemeData(syncWithSystem: false));

    expect(controller.brightness, Brightness.dark);
    expect(controller.data.syncWithSystem, isFalse);
    expect(writes(), hasLength(written));
  });

  testWidgets(
    'a stored system theme follows the platform in an app that starts '
    'pinned',
    (tester) async {
      usePlatform(tester, Brightness.dark);
      await vault.put('theme_mode', 'system');

      final controller = await start(
        tester,
        theme: WindThemeData(syncWithSystem: false),
      );

      expect(controller.data.syncWithSystem, isTrue);
      expect(controller.brightness, Brightness.dark);
    },
  );

  testWidgets('with nothing stored an app that starts pinned stays pinned', (
    tester,
  ) async {
    usePlatform(tester, Brightness.dark);

    final controller = await start(
      tester,
      theme: WindThemeData(syncWithSystem: false),
    );

    expect(controller.data.syncWithSystem, isFalse);
    expect(controller.brightness, Brightness.light);
  });

  testWidgets('a rebuild of the application keeps following the choice', (
    tester,
  ) async {
    usePlatform(tester, Brightness.light);
    final controller = await start(tester);
    pin(controller, Brightness.dark);
    await tester.pumpAndSettle();

    await tester.pumpWidget(app());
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
