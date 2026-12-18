import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart' show Config, MagicApp;
import 'package:magic/src/localization/localization_interceptor.dart';
import 'package:magic/src/localization/translator.dart';
import 'package:magic/src/network/magic_response.dart';
import 'package:magic/src/support/date_manager.dart';

void main() {
  group('LocalizationInterceptor', () {
    setUp(() {
      MagicApp.reset();
      Translator.reset();
      DateManager.reset();
    });

    test('should set Accept-Language header from Translator locale', () {
      final interceptor = LocalizationInterceptor();
      final request = MagicRequest(
        url: '/test',
        method: 'GET',
        headers: <String, dynamic>{},
      );

      // Translator defaults to 'en' locale
      final result = interceptor.onRequest(request) as MagicRequest;

      expect(result.headers['Accept-Language'], isNotEmpty);
      expect(
        result.headers['Accept-Language'],
        Translator.instance.locale.languageCode,
      );
    });

    test('should set X-Timezone header from DateManager', () {
      final interceptor = LocalizationInterceptor();
      final request = MagicRequest(
        url: '/test',
        method: 'GET',
        headers: <String, dynamic>{},
      );

      final result = interceptor.onRequest(request) as MagicRequest;

      expect(result.headers['X-Timezone'], isNotEmpty);
      expect(result.headers['X-Timezone'], DateManager.instance.timezoneName);
    });

    test('should not send X-Device-Locale unless the app opts in', () {
      final interceptor = LocalizationInterceptor();
      final request = MagicRequest(
        url: '/test',
        method: 'GET',
        headers: <String, dynamic>{},
      );

      final result = interceptor.onRequest(request) as MagicRequest;

      expect(result.headers.containsKey('X-Device-Locale'), isFalse);
    });

    test('should set X-Device-Locale header from the device locale', () {
      Config.set('localization.send_device_locale', true);
      final interceptor = LocalizationInterceptor();
      final request = MagicRequest(
        url: '/test',
        method: 'GET',
        headers: <String, dynamic>{},
      );

      final result = interceptor.onRequest(request) as MagicRequest;

      // The test platform reports a real locale, so the header is present,
      // not a null matched against a null.
      expect(result.headers['X-Device-Locale'], isNotNull);
      expect(
        result.headers['X-Device-Locale'],
        PlatformDispatcher.instance.locale.toLanguageTag(),
      );
    });

    test('deviceLanguageTag should write a BCP 47 tag', () {
      expect(
        LocalizationInterceptor.deviceLanguageTag(const Locale('pt', 'BR')),
        'pt-BR',
      );
      expect(
        LocalizationInterceptor.deviceLanguageTag(
          const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hans',
            countryCode: 'CN',
          ),
        ),
        'zh-Hans-CN',
      );
      expect(
        LocalizationInterceptor.deviceLanguageTag(const Locale('de')),
        'de',
      );
    });

    test('deviceLanguageTag should return null for an undetermined locale', () {
      expect(
        LocalizationInterceptor.deviceLanguageTag(const Locale('und')),
        isNull,
      );
    });

    test('should set both headers on every request', () {
      final interceptor = LocalizationInterceptor();
      final request = MagicRequest(
        url: '/users',
        method: 'POST',
        headers: <String, dynamic>{'Authorization': 'Bearer token123'},
        data: {'name': 'Test'},
      );

      final result = interceptor.onRequest(request) as MagicRequest;

      // Both localization headers present
      expect(result.headers.containsKey('Accept-Language'), isTrue);
      expect(result.headers.containsKey('X-Timezone'), isTrue);

      // Existing headers preserved
      expect(result.headers['Authorization'], 'Bearer token123');
    });

    test('should passthrough response unchanged', () {
      final interceptor = LocalizationInterceptor();
      final response = MagicResponse(
        data: {'success': true},
        statusCode: 200,
        headers: {},
      );

      final result = interceptor.onResponse(response);

      expect(identical(result, response), isTrue);
    });

    test('should passthrough error unchanged', () {
      final interceptor = LocalizationInterceptor();
      final error = MagicError(message: 'Not Found');

      final result = interceptor.onError(error);

      expect(identical(result, error), isTrue);
    });
  });
}
