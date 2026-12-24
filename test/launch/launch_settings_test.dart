import 'package:app_settings/app_settings.dart';
import 'package:app_settings/app_settings_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// Records what `app_settings` hands the platform instead of opening it.
class _RecordingAppSettings extends AppSettingsPlatform
    with MockPlatformInterfaceMixin {
  final List<(AppSettingsType, bool)> opened = <(AppSettingsType, bool)>[];

  @override
  Future<void> openAppSettings({
    AppSettingsType type = AppSettingsType.settings,
    bool asAnotherTask = false,
  }) async => opened.add((type, asAnotherTask));
}

class _RecordingSettingsAdapter implements LaunchSettingsAdapter {
  final List<LaunchSettings> opened = <LaunchSettings>[];
  Object? error;

  @override
  Future<void> open(LaunchSettings target) async {
    opened.add(target);
    if (error != null) throw error!;
  }
}

void main() {
  MagicTest.init();

  group('DefaultLaunchSettingsAdapter', () {
    late AppSettingsPlatform original;
    late _RecordingAppSettings platform;

    setUp(() {
      original = AppSettingsPlatform.instance;
      platform = _RecordingAppSettings();
      AppSettingsPlatform.instance = platform;
    });

    tearDown(() => AppSettingsPlatform.instance = original);

    test('opens the app page for app', () async {
      await DefaultLaunchSettingsAdapter().open(LaunchSettings.app);

      expect(platform.opened, [(AppSettingsType.settings, false)]);
    });

    test('opens the wireless page for connection', () async {
      await DefaultLaunchSettingsAdapter().open(LaunchSettings.connection);

      expect(platform.opened, [(AppSettingsType.wireless, false)]);
    });
  });

  group('LaunchService.settings', () {
    late _RecordingSettingsAdapter adapter;
    late FakeLogManager log;
    late LaunchService service;

    setUp(() {
      adapter = _RecordingSettingsAdapter();
      log = Log.fake();
      service = LaunchService(settingsAdapter: adapter);
      Magic.app.setInstance('launch', service);
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      MagicPlatform.debugTvOSOverride = null;
      MagicPlatform.debugFlutterTesterOverride = null;
    });

    test('opens the app page by default', () async {
      expect(await Launch.settings(), isTrue);
      expect(adapter.opened, [LaunchSettings.app]);
    });

    test('opens the target asked for', () async {
      expect(await Launch.settings(LaunchSettings.connection), isTrue);
      expect(adapter.opened, [LaunchSettings.connection]);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      test('can open on ${platform.name}', () async {
        debugDefaultTargetPlatformOverride = platform;

        expect(Launch.canOpenSettings, isTrue);
        expect(await Launch.settings(), isTrue);
      });
    }

    void expectUnsupported() {
      test('answers false without a call', () async {
        expect(Launch.canOpenSettings, isFalse);
        expect(await Launch.settings(), isFalse);
        expect(await Launch.settings(LaunchSettings.connection), isFalse);
        expect(adapter.opened, isEmpty);
        expect(log.entries, isEmpty);
      });
    }

    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.fuchsia,
    ]) {
      group('on ${platform.name}', () {
        setUp(() => debugDefaultTargetPlatformOverride = platform);
        expectUnsupported();
      });
    }

    group('on tvOS, which reports iOS', () {
      setUp(() {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        MagicPlatform.debugTvOSOverride = true;
      });
      expectUnsupported();
    });

    group('under flutter-tester', () {
      setUp(() => MagicPlatform.debugFlutterTesterOverride = true);
      expectUnsupported();
    });

    for (final (error, kind) in <(Object, String)>[
      (
        PlatformException(code: 'unavailable', message: 'native detail'),
        'PlatformException unavailable',
      ),
      (
        MissingPluginException('No implementation found'),
        'MissingPluginException',
      ),
    ]) {
      test('answers false and logs a $kind', () async {
        adapter.error = error;

        expect(await Launch.settings(), isFalse);
        expect(log.entries.single.level, 'error');
        expect(log.entries.single.message, 'Launch failed: settings: ($kind)');
      });
    }
  });
}
