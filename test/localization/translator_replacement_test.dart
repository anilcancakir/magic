import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart' show Magic, MagicApp, trans, transChoice;
import 'package:magic/src/localization/contracts/translation_loader.dart';
import 'package:magic/src/localization/translator.dart';

class _MapLoader implements TranslationLoader {
  _MapLoader(this._sentences);

  final Map<String, dynamic> _sentences;

  @override
  Future<Map<String, dynamic>> load(Locale locale) async =>
      Map<String, dynamic>.from(_sentences);
}

void main() {
  group('placeholder replacement', () {
    setUp(() async {
      MagicApp.reset();
      Magic.flush();
      Translator.reset();

      Translator.instance.setLoader(
        _MapLoader(<String, dynamic>{
          'chart_label': ':first_day :first, :last_day :last',
          'units': ':counts',
          'echo': ':first then :other',
          'bare': 'a: :şehir :',
          'literal': ':total(x) :a.b :axb',
          'plain': 'Nothing to :fill',
          'tally': ':count_label: :count|:count_label: :count',
        }),
      );
      await Translator.instance.load(const Locale('en'));
    });

    test('a longer placeholder wins over its prefix in either map order', () {
      const expected = '10 December 72,3 kg, 24 December 71,6 kg';
      const shortestFirst = <String, dynamic>{
        'first': '72,3 kg',
        'first_day': '10 December',
        'last': '71,6 kg',
        'last_day': '24 December',
      };
      const longestFirst = <String, dynamic>{
        'first_day': '10 December',
        'first': '72,3 kg',
        'last_day': '24 December',
        'last': '71,6 kg',
      };

      expect(trans('chart_label', shortestFirst), expected);
      expect(trans('chart_label', longestFirst), expected);
    });

    test('replaces :count inside :counts when only count is given', () {
      expect(trans('units', <String, dynamic>{'count': 5}), '5s');
    });

    test('does not replace a placeholder that a value brought in', () {
      expect(
        trans('echo', <String, dynamic>{'first': ':other', 'other': 'x'}),
        ':other then x',
      );
    });

    test('reads a key literally, not as a pattern', () {
      expect(
        trans('literal', <String, dynamic>{'total(x)': '1', 'a.b': '2'}),
        '1 2 :axb',
      );
    });

    test('an empty key fills a bare colon, and a key may be any letters', () {
      expect(trans('bare', {'şehir': 'X', '': ''}), 'a X ');
      expect(trans('bare', {'şehir': 'X'}), 'a: X :');
    });

    test('an empty map leaves the sentence as it is', () {
      expect(trans('plain', <String, dynamic>{}), 'Nothing to :fill');
    });

    test('transChoice gives a longer placeholder its own value', () {
      expect(
        transChoice('tally', 5, <String, dynamic>{'count_label': 'Items'}),
        'Items: 5',
      );
    });
  });
}
