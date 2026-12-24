import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';

import 'translator.dart';
import '../facades/config.dart';

/// The Lang Delegate.
///
/// Connects the Magic translation system to Flutter's localization lifecycle.
/// When the device locale changes, Flutter will trigger a reload.
///
/// ## Usage
///
/// Add to your material_ui `MaterialApp`, next to material_ui's own
/// delegates (which already carry the Material, Cupertino and Widgets ones):
///
/// ```dart
/// MaterialApp(
///   localizationsDelegates: [
///     Lang.delegate,
///     ...GlobalMaterialLocalizations.delegates,
///   ],
///   supportedLocales: [Locale('en'), Locale('tr')],
/// )
/// ```
class LangDelegate extends LocalizationsDelegate<Translator> {
  /// Create a new Lang delegate.
  const LangDelegate();

  /// Check if the given locale is supported.
  ///
  /// Compares against `localization.supported_locales` from config.
  @override
  bool isSupported(Locale locale) {
    final supportedLocales = _getSupportedLocales();
    return supportedLocales.any(
      (supported) => supported.languageCode == locale.languageCode,
    );
  }

  /// Load translations for the given locale.
  ///
  /// Answers with the singleton, at once when its catalogue is already
  /// [locale]'s. Any pending future, even a completed one, makes
  /// [Localizations] build nothing for a frame.
  @override
  Future<Translator> load(Locale locale) {
    final Translator translator = Translator.instance;
    if (translator.keepIfLoaded(locale)) {
      return SynchronousFuture<Translator>(translator);
    }

    return translator.load(locale).then((_) => translator);
  }

  /// Whether the delegate should reload.
  ///
  /// Returns `false` since translations are cached in the singleton.
  @override
  bool shouldReload(covariant LocalizationsDelegate<Translator> old) => false;

  /// Get supported locales from config.
  ///
  /// Reads `localization.supported_locales` from config. If not set, defaults to `['en']`.
  List<Locale> _getSupportedLocales() {
    final locales = Config.get<List<dynamic>>(
      'localization.supported_locales',
      null,
    );
    if (locales == null) return [const Locale('en')];
    return locales.map((code) {
      if (code is Locale) return code;
      return Locale(code.toString());
    }).toList();
  }
}
