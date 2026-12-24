import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';

void main() {
  MagicTest.init();

  test('records the app page as the default target', () async {
    final fake = Launch.fake();

    expect(await Launch.settings(), isTrue);

    fake.assertOpenedSettings(LaunchSettings.app);
    expect(fake.openedSettings, [LaunchSettings.app]);
  });

  test('records every target in order', () async {
    final fake = Launch.fake();

    await Launch.settings(LaunchSettings.connection);
    await Launch.settings();

    fake.assertOpenedSettings(LaunchSettings.connection);
    expect(fake.openedSettings, [
      LaunchSettings.connection,
      LaunchSettings.app,
    ]);
  });

  test('fails the assertion for a target that was not opened', () async {
    final fake = Launch.fake();

    expect(
      () => fake.assertOpenedSettings(LaunchSettings.app),
      throwsAssertionError,
    );

    await Launch.settings();

    expect(
      () => fake.assertOpenedSettings(LaunchSettings.connection),
      throwsAssertionError,
    );
  });

  test('can open settings on any test platform', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    Launch.fake();

    expect(Launch.canOpenSettings, isTrue);
  });

  test('stands for a platform without settings when asked to', () async {
    final fake = Launch.fake(canOpenSettings: false);

    expect(Launch.canOpenSettings, isFalse);
    expect(await Launch.settings(), isFalse);
    expect(fake.openedSettings, isEmpty);
  });

  test('opens nothing for the other launches', () async {
    Launch.fake();

    // Without a plugin the real launcher answers false here.
    expect(await Launch.url('https://flutter.dev'), isTrue);
    expect(await Launch.email('ada@files.test'), isTrue);
    expect(await Launch.phone('+1234567890'), isTrue);
    expect(await Launch.sms('+1234567890'), isTrue);
    expect(await Launch.canLaunch('tel:+1234567890'), isTrue);
  });

  test('unfake restores the registered service', () {
    final LaunchService real = LaunchService();
    Magic.app.singleton('launch', () => real);
    Launch.fake();

    Launch.unfake();

    expect(Magic.make<LaunchService>('launch'), same(real));
  });
}
