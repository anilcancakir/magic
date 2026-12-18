import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../facades/config.dart';
import '../network/magic_response.dart';
import '../network/contracts/magic_network_interceptor.dart';
import '../support/date_manager.dart';
import 'translator.dart';

/// The Localization Interceptor.
///
/// Attaches `Accept-Language`, `X-Timezone` and `X-Device-Locale` headers to
/// every outgoing HTTP request. Values are read at request-time, so they always
/// reflect the current state.
///
/// ## Headers
///
/// - `Accept-Language` — The current locale language code (e.g. `en`, `tr`).
/// - `X-Timezone` — The current IANA timezone identifier (e.g. `Europe/Istanbul`).
/// - `X-Device-Locale`: The device's first preferred language as a BCP 47 tag
///   (e.g. `pt-BR`), whatever locale the app runs in. Sent only when
///   `localization.send_device_locale` is true, since a cross-origin server
///   that lists its allowed headers must list it first; omitted when the
///   platform reports no language (`und`).
///
/// ## Registration
///
/// This interceptor is automatically registered by [LocalizationServiceProvider]
/// when the localization system is enabled. You do not need to add it manually.
class LocalizationInterceptor extends MagicNetworkInterceptor {
  @override
  dynamic onRequest(MagicRequest request) {
    request.headers['Accept-Language'] =
        Translator.instance.locale.languageCode;
    request.headers['X-Timezone'] = DateManager.instance.timezoneName;

    if (Config.get<bool>('localization.send_device_locale', false) ?? false) {
      final deviceLocale = deviceLanguageTag(
        PlatformDispatcher.instance.locale,
      );

      if (deviceLocale != null) {
        request.headers['X-Device-Locale'] = deviceLocale;
      }
    }

    return request;
  }

  @override
  dynamic onResponse(MagicResponse response) => response;

  @override
  dynamic onError(MagicError error) => error;

  /// The BCP 47 tag of [locale], or null when the platform reports no language.
  @visibleForTesting
  static String? deviceLanguageTag(Locale locale) {
    if (locale.languageCode == 'und') {
      return null;
    }

    return locale.toLanguageTag();
  }
}
