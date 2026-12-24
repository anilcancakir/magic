import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart'
    show JsonAssetLoader, Magic, MagicApp, Max, Min, Numeric, Rule, Validator;
import 'package:magic/src/localization/contracts/translation_loader.dart';
import 'package:magic/src/localization/translator.dart';

/// Serves the English catalogue `magic:install` writes into a new app.
class _InstallStubLoader implements TranslationLoader {
  @override
  Future<Map<String, dynamic>> load(Locale locale) async {
    final stub = File('assets/stubs/install/lang_en.stub').readAsStringSync();

    return JsonAssetLoader.flatten(jsonDecode(stub) as Map<String, dynamic>);
  }
}

void main() {
  group('Min and Max messages from the install stub', () {
    setUp(() async {
      MagicApp.reset();
      Magic.flush();
      Translator.reset();

      Translator.instance.setLoader(_InstallStubLoader());
      await Translator.instance.load(const Locale('en'));
    });

    String? errorFor(Object value, List<Rule> rules) =>
        Validator.make({'name': value}, {'name': rules}).errors()['name'];

    test('names the string sentence', () {
      expect(
        errorFor('a', [Min(2)]),
        'The name must be at least 2 characters.',
      );
      expect(
        errorFor('abc', [Max(2)]),
        'The name may not be greater than 2 characters.',
      );
    });

    test('names the numeric sentence', () {
      expect(errorFor(1, [Numeric(), Min(2)]), 'The name must be at least 2.');
      expect(
        errorFor(3, [Numeric(), Max(2)]),
        'The name may not be greater than 2.',
      );
    });

    test('names the list sentence', () {
      expect(errorFor(['a'], [Min(2)]), 'The name must have at least 2 items.');
      expect(
        errorFor(['a', 'b', 'c'], [Max(2)]),
        'The name must not have more than 2 items.',
      );
    });
  });
}
