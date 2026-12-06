import 'package:flutter/widgets.dart';

import '../foundation/magic.dart';
import '../localization/contracts/translation_loader.dart';
import '../localization/translator.dart';
import '../localization/lang_delegate.dart';

/// The Lang Facade.
///
/// Provides Laravel-style localization access from anywhere in your app,
/// without needing BuildContext.
///
/// ## Usage
///
/// ```dart
/// // Get a translation
/// Lang.get('welcome', {'name': 'Magic'});
///
/// // Change locale at runtime
/// await Lang.setLocale(Locale('tr'));
///
/// // Detect device locale
/// final detected = Lang.detectLocale();
///
/// // Listen to locale changes
/// Lang.addListener(() => print('Locale changed!'));
/// ```
class Lang {
  // Prevent instantiation
  Lang._();

  /// Get the Translator instance.
  static Translator get _translator => Translator.instance;

  // ---------------------------------------------------------------------------
  // Translation
  // ---------------------------------------------------------------------------

  /// Get a translated string.
  ///
  /// ```dart
  /// Lang.get('welcome'); // "Welcome!"
  /// Lang.get('greeting', {'name': 'John'}); // "Hello, John!"
  /// ```
  static String get(String key, [Map<String, dynamic>? replace]) {
    return _translator.get(key, replace);
  }

  /// Get a translated string in the form that suits [number].
  ///
  /// Laravel's `trans_choice`. The sentence is a pipe-separated line and the
  /// segment is picked by the CURRENT locale's plural rules, which are not
  /// `n == 1` everywhere: Turkish, Japanese and thirteen more have one form,
  /// French counts zero as singular, Russian has three and Arabic six.
  ///
  /// ```dart
  /// // JSON: "apples": "There is one apple|There are :count apples"
  /// Lang.choice('apples', 1); // "There is one apple"
  /// Lang.choice('apples', 4); // "There are 4 apples"
  ///
  /// // JSON: "inbox": "{0} Nothing here|[1,19] :count messages|[20,*] Lots"
  /// Lang.choice('inbox', 0); // "Nothing here"
  /// ```
  static String choice(
    String key,
    int number, [
    Map<String, dynamic>? replace,
  ]) {
    return _translator.choice(key, number, replace);
  }

  /// Check if a translation key exists.
  static bool has(String key) {
    return _translator.has(key);
  }

  // ---------------------------------------------------------------------------
  // Locale Management
  // ---------------------------------------------------------------------------

  /// Get the current locale.
  static Locale get current => _translator.locale;

  /// Check if translations are loaded.
  static bool get isLoaded => _translator.isLoaded;

  /// Get supported locales.
  static List<Locale> get supportedLocales => _translator.supportedLocales;

  /// Set the current locale at runtime.
  ///
  /// Loads translations for the new locale and triggers app reload if [reload]
  /// is true (default). The app reload ensures all widgets rebuild with the
  /// new locale.
  ///
  /// ```dart
  /// // After user login
  /// await Lang.setLocale(Locale(user.preferredLocale));
  ///
  /// // Without app reload (just load translations)
  /// await Lang.setLocale(Locale('tr'), reload: false);
  ///
  /// // Remember the choice, so the next boot applies it before auto-detection
  /// await Lang.setLocale(Locale('tr'), remember: true);
  /// ```
  ///
  /// [remember] stores the locale in the [Vault] under
  /// `localization.remember_key` (default `magic_locale`), so it needs
  /// `VaultServiceProvider`. [forgetLocale] clears it.
  ///
  /// Only a switch that took effect is remembered: when a newer switch
  /// superseded this one while it loaded, [current] is not [locale] and the
  /// stored value is left alone. A Vault write that fails still switches the
  /// locale and still reloads the app, then the failure reaches the caller.
  static Future<void> setLocale(
    Locale locale, {
    bool reload = true,
    bool remember = false,
  }) async {
    await _translator.setLocale(locale);

    try {
      if (remember && _translator.locale == locale) {
        await _translator.rememberLocale(locale);
      }
    } finally {
      if (reload) {
        Magic.reload();
      }
    }
  }

  /// Forget the locale [setLocale] stored with `remember: true`.
  ///
  /// The current locale stays as it is; the next boot auto-detects or uses
  /// `localization.locale` again.
  ///
  /// ```dart
  /// await Lang.forgetLocale();
  /// ```
  static Future<void> forgetLocale() {
    return _translator.forgetLocale();
  }

  /// Detect the best matching locale from device/browser.
  ///
  /// Does NOT change the current locale. Returns the best match
  /// from supported locales.
  ///
  /// ```dart
  /// final detected = Lang.detectLocale();
  /// print(detected); // e.g., Locale('tr')
  /// ```
  static Locale detectLocale() {
    return _translator.detectLocale();
  }

  /// Detect and set the best matching locale from device/browser.
  ///
  /// ```dart
  /// // On app start, auto-detect user's language
  /// await Lang.detectAndSetLocale();
  /// ```
  static Future<Locale> detectAndSetLocale() async {
    return _translator.detectAndSetLocale();
  }

  /// Set supported locales.
  ///
  /// ```dart
  /// Lang.setSupportedLocales([Locale('en'), Locale('tr')]);
  /// ```
  static void setSupportedLocales(List<Locale> locales) {
    _translator.setSupportedLocales(locales);
  }

  /// Register [package]'s own catalogue beneath the host's.
  ///
  /// Keys stay flat, the host's value for a locale always wins, and between
  /// packages the later registration wins. Call it from a provider's
  /// `register()`; a source added after the catalogue has loaded shows from
  /// the next load, such as `await Lang.setLocale(Lang.current)`.
  ///
  /// ```dart
  /// Lang.addSource(
  ///   'magic_starter',
  ///   const JsonAssetLoader.package(
  ///     basePath: 'packages/magic_starter/assets/lang',
  ///   ),
  /// );
  /// ```
  ///
  /// Use `JsonAssetLoader.package` for a package's JSON catalogue: the plain
  /// constructor answers a missing locale file with the whole `en.json`, which
  /// would then outrank the host's own fallback strings.
  static void addSource(String package, TranslationLoader loader) {
    _translator.addSource(package, loader);
  }

  // ---------------------------------------------------------------------------
  // Change Notification
  // ---------------------------------------------------------------------------

  /// Add a listener for locale changes.
  ///
  /// ```dart
  /// Lang.addListener(() {
  ///   print('Locale changed to: ${Lang.current}');
  /// });
  /// ```
  static void addListener(VoidCallback listener) {
    _translator.addListener(listener);
  }

  /// Remove a locale change listener.
  static void removeListener(VoidCallback listener) {
    _translator.removeListener(listener);
  }

  // ---------------------------------------------------------------------------
  // Flutter Integration
  // ---------------------------------------------------------------------------

  /// Get the LocalizationsDelegate for Flutter.
  static const LocalizationsDelegate<Translator> delegate = LangDelegate();
}

// -----------------------------------------------------------------------------
// Global Helper Function
// -----------------------------------------------------------------------------

/// Translate a key with optional replacements.
///
/// This is the Laravel-style `trans()` helper for quick translations:
///
/// ```dart
/// Text(trans('welcome', {'name': 'Magic'}))
/// Text(trans('auth.failed'))
/// ```
String trans(String key, [Map<String, dynamic>? replace]) {
  return Lang.get(key, replace);
}

/// Translate a key in the form that suits [number].
///
/// This is the Laravel-style `trans_choice()` helper:
///
/// ```dart
/// Text(transChoice('apples', 4)) // "There are 4 apples"
/// ```
///
/// Named `transChoice` rather than `trans_choice` because Dart's own style
/// forbids the underscore, and an analyzer warning on every call site is a
/// worse tribute to Laravel than a camelCase name.
String transChoice(String key, int number, [Map<String, dynamic>? replace]) {
  return Lang.choice(key, number, replace);
}
