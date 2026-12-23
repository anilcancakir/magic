import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/src/facades/lang.dart';
import 'package:magic/src/localization/contracts/translation_loader.dart';
import 'package:magic/src/localization/translator.dart';
import 'package:magic/src/support/str.dart';
import 'package:magic/src/validation/rules/uuid.dart';

class _EmptyLoader implements TranslationLoader {
  @override
  Future<Map<String, dynamic>> load(Locale locale) async => <String, dynamic>{};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Str.upper', () {
    test('tr maps the dotted and dotless i before uppercasing', () {
      expect(
        Str.upper('çalışan izleyiciler', locale: 'tr'),
        'ÇALIŞAN İZLEYİCİLER',
      );
    });

    test('en uppercases plainly, with no Turkish dotting', () {
      expect(Str.upper('istanbul', locale: 'en'), 'ISTANBUL');
    });
  });

  group('Str.lower', () {
    test('tr maps I to dotless ı before lowercasing', () {
      expect(Str.lower('İSTANBUL', locale: 'tr'), 'istanbul');
    });

    test('tr lowercases a dotless I run correctly', () {
      expect(Str.lower('IŞIK', locale: 'tr'), 'ışık');
    });

    test('every locale maps İ to a plain i with no combining mark', () {
      final String result = Str.lower('İ', locale: 'en');
      expect(result, 'i');
      expect(result.length, 1);
    });
  });

  group('Str.ucfirst', () {
    tearDown(Translator.reset);

    test('tr and az raise i to İ', () {
      expect(Str.ucfirst('istanbul', locale: 'tr'), 'İstanbul');
      expect(Str.ucfirst('istanbul', locale: 'az'), 'İstanbul');
      expect(Str.ucfirst('istanbul', locale: 'tr_TR'), 'İstanbul');
    });

    test('every other locale raises i to I', () {
      expect(Str.ucfirst('istanbul', locale: 'en'), 'Istanbul');
    });

    test('reads Lang.current when no locale is passed', () async {
      expect(Str.ucfirst('istanbul'), 'Istanbul');

      // No asset read, which never completes under `--platform chrome`.
      Translator.instance.setLoader(_EmptyLoader());
      await Lang.setLocale(const Locale('tr'), reload: false);

      expect(Str.ucfirst('istanbul'), 'İstanbul');
    });

    test('leaves every letter after the first untouched', () {
      expect(Str.ucfirst('iPHONE iOS', locale: 'en'), 'IPHONE iOS');
      expect(Str.ucfirst(' salt', locale: 'en'), ' salt');
    });

    test('an empty string answers an empty string', () {
      expect(Str.ucfirst(''), '');
    });

    test('a first character with no case leaves the text as it is', () {
      expect(Str.ucfirst('3 eggs'), '3 eggs');
      expect(Str.ucfirst('😀 salt'), '😀 salt');
      expect(Str.ucfirst('👩‍🍳 salt'), '👩‍🍳 salt');
    });

    test('raises a letter outside the BMP without cutting its pair', () {
      // U+10428 DESERET SMALL LETTER LONG I raises to U+10400.
      expect(Str.ucfirst('\u{10428}x'), '${Str.upper('\u{10428}')}x');
    });

    test('a decomposed i + U+0307 keeps its mark, cased as Str.upper', () {
      expect(Str.ucfirst('i\u0307z', locale: 'tr'), 'İ\u0307z');
      expect(Str.ucfirst('i\u0307z', locale: 'en'), 'I\u0307z');
    });

    test('ß is cased as Str.upper cases it', () {
      expect(Str.ucfirst('ßa'), '${Str.upper('ß')}a');
    });
  });

  group('Str.initials', () {
    test('limit keeps only the first N words and capitalize routes through Str.upper', () {
      expect(
        Str.initials('ismail kaya', limit: 2, capitalize: true, locale: 'tr'),
        'İK',
      );
    });

    test('a blank value returns an empty string', () {
      expect(Str.initials('  '), '');
    });
  });

  test('initials read a whole code point, so an emoji stays intact', () {
    expect(Str.initials('😀 team'), '😀t');
  });

  test('a full locale tag resolves to its language code', () {
    expect(Str.upper('istanbul', locale: 'tr_TR'), 'İSTANBUL');
    expect(Str.lower('IŞIK', locale: 'tr-TR'), 'ışık');
  });

  group('Str.ascii', () {
    test('folds Latin diacritics while preserving case', () {
      expect(Str.ascii('Çağrı İşık Şeyma'), 'Cagri Isik Seyma');
    });

    test('folds ß to ss and its capital ẞ to SS', () {
      expect(Str.ascii('Straße'), 'Strasse');
      expect(Str.ascii('ẞ'), 'SS');
    });

    test('folds the Romanian s/t-with-comma letters (U+0219/U+021B)', () {
      expect(Str.ascii('Ștefan'), 'Stefan');
    });

    test('leaves non-Latin scripts untouched', () {
      expect(Str.ascii('Москва'), 'Москва');
    });

    test('folds the Turkish i family, matching Str.lower/Str.upper naming', () {
      expect(Str.ascii('İ'), 'I');
      expect(Str.ascii('ı'), 'i');
    });

    test('folds the ligatures and the Angstrom sign to a plain letter', () {
      expect(Str.ascii('æ'), 'ae');
      expect(Str.ascii('œ'), 'oe');
      expect(Str.ascii('Å'), 'A');
    });

    test('strips a combining mark that survived without composing', () {
      expect(Str.ascii('é'), 'e');
    });
  });

  group('Str.squish', () {
    test('trims and collapses runs of whitespace to one space', () {
      expect(Str.squish('  a \t\n b  '), 'a b');
    });

    test('collapses the two Hangul filler code points as whitespace too', () {
      expect(Str.squish('aㅤᅠb'), 'a b');
    });
  });

  group('Str.uuid', () {
    tearDown(Str.createUuidsNormally);

    test('makes version 4 UUIDs that pass the Uuid rule', () {
      final RegExp version4 = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );

      for (int i = 0; i < 200; i++) {
        final String value = Str.uuid();
        expect(value, matches(version4));
        expect(const Uuid().passes('id', value, const {}), isTrue);
      }
    });

    test('never repeats a value', () {
      final Set<String> values = {for (int i = 0; i < 1000; i++) Str.uuid()};

      expect(values, hasLength(1000));
    });

    test('answers the factory a test sets until it is put back', () {
      Str.createUuidsUsing(() => 'fixed');
      expect(Str.uuid(), 'fixed');

      Str.createUuidsNormally();
      expect(Str.uuid(), isNot('fixed'));
    });
  });

  group('Str.unwrap', () {
    test('strips a matching before/after pair', () {
      expect(Str.unwrap('"x"', '"'), 'x');
      expect(Str.unwrap('[x]', '[', ']'), 'x');
    });

    test(
      'strips the prefix alone when the suffix does not match (Laravel parity)',
      () {
        expect(Str.unwrap('"x', '"'), 'x');
      },
    );

    test('leaves a value with neither the prefix nor the suffix unchanged', () {
      expect(Str.unwrap('x', '"'), 'x');
    });
  });
}
