import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart'
    show Lang, Log, Magic, MagicApp, MagicVaultException;
import 'package:magic/src/facades/config.dart';
import 'package:magic/src/localization/localization_service_provider.dart';
import 'package:magic/src/localization/translator.dart';
import 'package:magic/src/support/date_manager.dart';
import 'package:magic/src/testing/fake_vault_service.dart';
import 'package:magic/src/testing/magic_test.dart';
import 'package:magic/src/facades/vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Remembered locale', () {
    late FakeVaultService vault;

    setUp(() async {
      await MagicTest.boot(configs: const []);
      vault = Vault.fake();
      DateManager.reset();
      Translator.reset();

      // The test host reports en_US, so auto-detection always lands on `en`.
      Config.set('localization.supported_locales', ['tr', 'en']);
      Config.set('localization.auto_detect_locale', true);
      Config.set('localization.locale', 'en');
    });

    tearDown(() {
      Magic.flush();
      MagicApp.reset();
      Translator.reset();
      DateManager.reset();
    });

    /// Boot a fresh translator the way a cold start does, against the vault
    /// the previous "run" left behind.
    Future<void> reboot() async {
      Translator.reset();
      final provider = LocalizationServiceProvider(MagicApp.instance);
      provider.register();
      await provider.boot();
    }

    test(
      'restores the remembered locale over auto-detect on the next boot',
      () async {
        await reboot();
        expect(Lang.current.languageCode, 'en');

        await Lang.setLocale(const Locale('tr'), reload: false, remember: true);
        vault.assertContains('magic_locale');

        await reboot();

        expect(Lang.current.languageCode, 'tr');
      },
    );

    test('restores the remembered locale over the configured one when auto-detect is off', () async {
      Config.set('localization.auto_detect_locale', false);
      await vault.put('magic_locale', 'tr');

      await reboot();

      expect(Lang.current.languageCode, 'tr');
    });

    test('does not store the locale unless asked to', () async {
      await reboot();

      await Lang.setLocale(const Locale('tr'), reload: false);
      vault.assertMissing('magic_locale');

      await reboot();

      expect(Lang.current.languageCode, 'en');
    });

    test('forgetLocale restores auto-detect on the next boot', () async {
      await reboot();
      await Lang.setLocale(const Locale('tr'), reload: false, remember: true);

      await Lang.forgetLocale();
      vault.assertMissing('magic_locale');

      await reboot();

      expect(Lang.current.languageCode, 'en');
    });

    test(
      'ignores and clears a stored locale the app no longer supports',
      () async {
        await vault.put('magic_locale', 'xx');

        await reboot();

        expect(Lang.current.languageCode, 'en');
        vault.assertMissing('magic_locale');
      },
    );

    test('stores under the configured remember_key', () async {
      Config.set('localization.remember_key', 'user_locale');
      await reboot();

      await Lang.setLocale(const Locale('tr'), reload: false, remember: true);

      vault.assertContains('user_locale');
      vault.assertMissing('magic_locale');
    });

    test(
      'logs an unreadable vault and boots as with nothing remembered',
      () async {
        final log = Log.fake();
        await vault.put('magic_locale', 'tr');
        vault.throwOnGet(MagicVaultException('keychain locked'));

        await reboot();

        expect(Lang.current.languageCode, 'en');
        expect(
          log.entries.where(
            (entry) =>
                entry.level == 'warning' &&
                entry.message.contains('keychain locked'),
          ),
          hasLength(1),
        );
      },
    );

    test(
      'logs a vault failure other than MagicVaultException and boots as with '
      'nothing remembered',
      () async {
        final log = Log.fake();
        await vault.put('magic_locale', 'tr');
        vault.throwOnGet(const FormatException('corrupt entry'));

        await reboot();

        expect(Lang.current.languageCode, 'en');
        expect(
          log.entries.where(
            (entry) =>
                entry.level == 'warning' &&
                entry.message.contains('corrupt entry'),
          ),
          hasLength(1),
        );
      },
    );

    test('boots without a vault bound', () async {
      Vault.unfake();
      expect(Magic.bound('vault'), isFalse);

      await reboot();

      expect(Lang.current.languageCode, 'en');
    });
  });
}
