import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart'
    show
        Lang,
        Log,
        Magic,
        MagicApplication,
        MagicRoute,
        MagicRouter,
        MagicVaultException;
import 'package:magic/src/facades/config.dart';
import 'package:magic/src/localization/contracts/translation_loader.dart';
import 'package:magic/src/localization/localization_service_provider.dart';
import 'package:magic/src/localization/translator.dart';
import 'package:magic/src/testing/fake_vault_service.dart';
import 'package:magic/src/testing/magic_test.dart';
import 'package:magic/src/facades/vault.dart';

void main() {
  MagicTest.init();

  group('Remembered locale', () {
    late FakeVaultService vault;

    setUp(() {
      Config.flush();
      vault = Vault.fake();
      Log.fake();

      // The test host reports en_US, so auto-detection always lands on `en`.
      Config.set('localization.supported_locales', ['tr', 'en']);
      Config.set('localization.auto_detect_locale', true);
      Config.set('localization.locale', 'en');
    });

    tearDown(MagicTest.disposeBooted);

    /// Boot a fresh translator the way a cold start does, against the vault
    /// the previous "run" left behind.
    Future<void> reboot() async {
      Translator.reset();
      await MagicTest.bootProviders([LocalizationServiceProvider(Magic.app)]);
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

    test(
      'reads nothing remembered from an unreadable vault with no log bound',
      () async {
        Log.unfake();
        expect(Magic.bound('log'), isFalse);
        vault.throwOnGet(MagicVaultException('keychain locked'));

        expect(await Translator.instance.rememberedLocale(), isNull);
      },
    );

    test(
      'reads nothing remembered from a failing vault driver with no log bound',
      () async {
        Log.unfake();
        expect(Magic.bound('log'), isFalse);
        vault.throwOnGet(const FormatException('corrupt entry'));

        expect(await Translator.instance.rememberedLocale(), isNull);
      },
    );

    test('does not remember a switch a newer one superseded', () async {
      final loader = _GatedLoader(const Locale('tr'));
      Translator.instance.setLoader(loader);

      final slow = Lang.setLocale(
        const Locale('tr'),
        reload: false,
        remember: true,
      );
      await Lang.setLocale(const Locale('en'), reload: false, remember: true);

      loader.release();
      await slow;

      expect(Lang.current.languageCode, 'en');
      expect(await vault.get('magic_locale'), 'en');
    });

    test(
      'does not remember a switch a newer one to the same locale superseded',
      () async {
        final loader = _GatedLoader(const Locale('tr'));
        Translator.instance.setLoader(loader);

        final slow = Lang.setLocale(
          const Locale('tr'),
          reload: false,
          remember: true,
        );
        await Lang.setLocale(const Locale('en'), reload: false, remember: true);
        await Lang.setLocale(const Locale('tr'), reload: false);

        loader.release();
        await slow;

        expect(Lang.current.languageCode, 'tr');
        expect(await vault.get('magic_locale'), 'en');
      },
    );

    testWidgets('reloads the app and rethrows when the remember write fails', (
      tester,
    ) async {
      Translator.instance.setLoader(_GatedLoader.open());
      MagicRouter.reset();
      var mounts = 0;
      await tester.pumpWidget(
        MagicApplication(
          title: 'App',
          onInit: () => MagicRoute.page('/', () => const SizedBox()),
          builder: (context, child) =>
              _MountProbe(onMount: () => mounts++, child: child!),
        ),
      );
      await tester.pumpAndSettle();
      expect(mounts, 1);

      vault.throwOnPut(MagicVaultException('keychain locked'));

      await expectLater(
        Lang.setLocale(const Locale('tr'), remember: true),
        throwsA(isA<MagicVaultException>()),
      );
      await tester.pumpAndSettle();

      expect(Lang.current.languageCode, 'tr');
      expect(mounts, 2);
    });
  });
}

/// Reports each time it is mounted, which `Magic.reload()` causes again.
class _MountProbe extends StatefulWidget {
  const _MountProbe({required this.onMount, required this.child});

  final VoidCallback onMount;
  final Widget child;

  @override
  State<_MountProbe> createState() => _MountProbeState();
}

class _MountProbeState extends State<_MountProbe> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A loader that answers every locale at once, except the one it was told to
/// hold back until [release] is called.
class _GatedLoader implements TranslationLoader {
  _GatedLoader(Locale this._held);

  _GatedLoader.open() : _held = null;

  final Locale? _held;
  final Completer<void> _gate = Completer<void>();
  bool _gateTaken = false;

  void release() => _gate.complete();

  /// Only the first read of the held locale waits, so a later switch to the
  /// same locale can overtake it.
  @override
  Future<Map<String, dynamic>> load(Locale locale) async {
    if (locale == _held && !_gateTaken) {
      _gateTaken = true;
      await _gate.future;
    }

    return const <String, dynamic>{};
  }
}
