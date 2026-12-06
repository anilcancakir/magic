import 'dart:ui' show Locale;

import '../foundation/magic.dart';
import '../network/contracts/network_driver.dart';
import '../support/date_manager.dart';
import '../support/service_provider.dart';
import '../facades/config.dart';
import '../facades/log.dart';
import 'localization_interceptor.dart';
import 'translator.dart';
import 'loaders/json_asset_loader.dart';

/// The Localization Service Provider.
///
/// Register this provider in your `config/app.dart` to enable localization.
class LocalizationServiceProvider extends ServiceProvider {
  /// Create a new localization service provider.
  LocalizationServiceProvider(super.app);

  @override
  void register() {
    // Get config values
    final path = Config.get<String>('localization.path', 'lang') ?? 'lang';
    final fallback =
        Config.get<String>('localization.fallback_locale', 'en') ?? 'en';

    // Bind the translator as a singleton
    app.singleton('translator', () {
      final translator = Translator.instance;
      translator.setLoader(
        JsonAssetLoader(basePath: path, fallbackLocale: fallback),
      );
      return translator;
    });

    // Mark localization as enabled
    app.setInstance('localization.enabled', true);
  }

  @override
  Future<void> boot() async {
    // Boot the date runtime before anything reads it. Nothing else in the
    // framework did, so the IANA database stayed uninitialized and
    // `localization.timezone` / `auto_detect_timezone` had no effect unless the
    // consumer called DateManager.boot() by hand. That is what the
    // LocalizationInterceptor's `X-Timezone` header reports, so the backend
    // received the unbooted default rather than the device's zone. Booting is
    // idempotent and never throws: an unresolvable zone degrades to UTC.
    await DateManager.instance.boot();

    final translator = Translator.instance;

    // Load supported locales from config
    final supportedLocalesConfig = Config.get<List<dynamic>>(
      'localization.supported_locales',
      null,
    );
    if (supportedLocalesConfig != null) {
      final locales = supportedLocalesConfig.map((code) {
        if (code is Locale) return code;
        return Locale(code.toString());
      }).toList();
      translator.setSupportedLocales(locales);
    }

    // Get fallback locale
    final fallbackLocale =
        Config.get<String>('localization.fallback_locale', 'en') ?? 'en';
    translator.setFallbackLocale(Locale(fallbackLocale));

    // Determine initial locale: the user's remembered choice wins, then
    // auto-detection, then the configured locale.
    final autoDetect =
        Config.get<bool>('localization.auto_detect_locale', false) ?? false;
    final remembered = await translator.rememberedLocale();

    if (remembered != null) {
      await translator.setLocale(remembered);
      Log.info('Locale restored [${remembered.languageCode}]');
    } else if (autoDetect) {
      // Auto-detect from device/browser
      final detected = await translator.detectAndSetLocale();
      Log.info('Locale auto-detected [${detected.languageCode}]');
    } else {
      // Use configured locale
      final localeStr = Config.get<String>('localization.locale', 'en') ?? 'en';
      await translator.load(Locale(localeStr));
      Log.info('Localization ready [$localeStr]');
    }

    // Register localization interceptor for HTTP requests
    _registerLocalizationInterceptor();
  }

  /// Register the localization interceptor with the network driver.
  void _registerLocalizationInterceptor() {
    try {
      final driver = Magic.make<NetworkDriver>('network');
      driver.addInterceptor(LocalizationInterceptor());
    } catch (e) {
      Log.warning('Could not register localization interceptor: $e');
    }
  }
}
