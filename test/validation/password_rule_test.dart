import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
    Translator.reset();
  });

  bool check(Password rule, dynamic value) =>
      rule.passes('password', value, const <String, dynamic>{});

  group('Password length', () {
    test('counts code points, as mb_strlen does', () {
      // 8 code points, 9 UTF-16 code units.
      expect(check(Password.min(8), 'Abcdef1🍋'), isTrue);
      // 7 code points, 8 UTF-16 code units.
      expect(check(Password.min(8), 'Abcde1🍋'), isFalse);
    });

    test('asks for no other condition on its own', () {
      expect(check(Password.min(8), 'abcdefgh'), isTrue);
      expect(check(Password.min(8), 'abcdefg'), isFalse);
    });

    test('is at least one, as in Laravel', () {
      expect(Password.min(0).conditionsFor(''), {PasswordCondition.min: false});
      expect(Password.min(0).params(), {'min': 1});
    });
  });

  group('Password character conditions', () {
    test('letters accepts a letter of any script', () {
      final Password rule = Password.min(1).letters();

      expect(check(rule, 'ş'), isTrue);
      expect(check(rule, 'Ω'), isTrue);
      expect(check(rule, '漢'), isTrue);
      expect(check(rule, '12345678'), isFalse);
      expect(check(rule, '!?*+'), isFalse);
    });

    test('mixedCase needs one upper and one lower case letter', () {
      final Password rule = Password.min(8).mixedCase();

      expect(check(rule, 'İstanbul7'), isTrue);
      expect(check(rule, 'ισtanbuΛ'), isTrue);
      expect(check(rule, '7lowerUP'), isTrue);
      expect(check(rule, 'UPlower77'), isTrue);
      expect(check(rule, 'mercimek7'), isFalse);
      expect(check(rule, 'MERCIMEK7'), isFalse);
      expect(check(rule, 'ışıklar77'), isFalse);
      expect(check(rule, 'ΑΒΓΔΕΖΗΘ'), isFalse);
    });

    test('mixedCase wants both cases on one line, as Laravel does', () {
      final Password rule = Password.min(7).mixedCase();

      expect(check(rule, 'abcd\nDEFG'), isFalse);
      expect(check(rule, 'abcd\nefGH'), isTrue);
      expect(check(rule, 'abcd\rDEFG'), isTrue);
      expect(check(rule, 'abcd\u2028DEFG'), isTrue);
    });

    test('mixedCase answers at once for a long run of one case', () {
      final Stopwatch watch = Stopwatch()..start();

      expect(check(Password.min(8).mixedCase(), 'a' * 2000), isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('numbers accepts a digit of any script', () {
      final Password rule = Password.min(1).numbers();

      expect(check(rule, '7'), isTrue);
      expect(check(rule, '٣'), isTrue);
      expect(check(rule, '५'), isTrue);
      expect(check(rule, 'Ⅻ'), isTrue);
      expect(check(rule, 'seven'), isFalse);
    });

    test('symbols accepts punctuation, symbols and separators', () {
      final Password rule = Password.min(1).symbols();

      for (final String value in ['a!', 'a-', 'a_', 'a+', 'a€', 'a b', '🍋']) {
        expect(check(rule, value), isTrue, reason: value);
      }
      expect(check(rule, 'abcİş123'), isFalse);
    });
  });

  group('Password.conditionsFor', () {
    test('reports each configured condition on its own', () {
      final Password rule = Password.min(8).letters().numbers().mixedCase();

      expect(rule.conditionsFor('abc12'), {
        PasswordCondition.min: false,
        PasswordCondition.letters: true,
        PasswordCondition.mixedCase: false,
        PasswordCondition.numbers: true,
      });
    });

    test('lists the conditions in one order, whatever the builder order', () {
      final Password rule = Password.min(8)
          .symbols()
          .numbers()
          .mixedCase()
          .letters();

      expect(rule.conditionsFor('').keys, PasswordCondition.values);
    });

    test('meets nothing for null and empty input', () {
      final Password rule = Password.min(8).letters().numbers();

      for (final String? value in [null, '']) {
        expect(rule.conditionsFor(value).values, everyElement(isFalse));
        expect(rule.conditionsFor(value), hasLength(3));
      }
    });

    test('passes only when every configured condition holds', () {
      final Password rule = Password.min(8)
          .letters()
          .mixedCase()
          .numbers()
          .symbols();

      for (final String value in [
        'Abcdef1!',
        'Abcdefg!',
        'abcdef1!',
        'Abcdef12',
        'Abc1!',
        '12345678!',
      ]) {
        expect(
          check(rule, value),
          rule.conditionsFor(value).values.every((bool met) => met),
          reason: value,
        );
      }
      expect(check(rule, 'Abcdef1!'), isTrue);
    });
  });

  group('Password values', () {
    test('leaves null and empty to Required', () {
      final Password rule = Password.min(8).letters();

      expect(check(rule, null), isTrue);
      expect(check(rule, ''), isTrue);
    });

    test('fails a value that is not a string', () {
      final Password rule = Password.min(1);

      expect(check(rule, 12345678), isFalse);
      expect(check(rule, true), isFalse);
      expect(check(rule, const ['a']), isFalse);
      expect(rule.message(), 'validation.min.string');
    });
  });

  group('Password messages', () {
    Password full() =>
        Password.min(8).letters().mixedCase().numbers().symbols();

    test('names the first unmet condition', () {
      final Map<String, String> cases = {
        'a': 'validation.min.string',
        '12345678': 'validation.password.letters',
        'abcdefgh': 'validation.password.mixed',
        'Abcdefgh': 'validation.password.numbers',
        'Abcdefg1': 'validation.password.symbols',
      };

      for (final MapEntry<String, String> entry in cases.entries) {
        final Password rule = full();

        expect(check(rule, entry.key), isFalse, reason: entry.key);
        expect(rule.message(), entry.value, reason: entry.key);
      }
    });

    test('belongs to the last passes call on a reused rule', () {
      final Password rule = full();

      check(rule, '12345678');
      expect(rule.message(), 'validation.password.letters');

      check(rule, 'Abcdefgh');
      expect(rule.message(), 'validation.password.numbers');

      check(rule, 'Abcdef1!');
      expect(rule.message(), 'validation.min.string');

      check(rule, 'abcdefg1');
      check(rule, null);
      expect(rule.message(), 'validation.min.string');
    });

    test('carries the minimum as a parameter', () {
      expect(Password.min(12).params(), {'min': 12});
    });
  });

  group('Password builder', () {
    test('leaves the rule it was called on as it was', () {
      final Password base = Password.min(8);
      final Password strict = base.letters().numbers();

      expect(strict, isNot(same(base)));
      expect(base.conditionsFor('').keys, [PasswordCondition.min]);
      expect(check(base, 'abcdefgh'), isTrue);
      expect(check(strict, 'abcdefgh'), isFalse);
      expect(strict.params(), {'min': 8});
    });
  });

  group('Password inside a Validator', () {
    final Password rule = Password.min(8).letters().numbers();

    String? errorFor(String? password, {String? confirmation}) =>
        Validator.make(
          {
            'password': password,
            'password_confirmation': confirmation ?? password,
          },
          {
            'password': [Required(), rule, Confirmed()],
          },
        ).errors()['password'];

    test('runs beside Required and Confirmed', () {
      expect(errorFor(null), 'validation.required');
      expect(errorFor(''), 'validation.required');
      expect(errorFor('abcdefgh'), 'validation.password.numbers');
      expect(
        errorFor('abcdefg1', confirmation: 'other'),
        'validation.confirmed',
      );
      expect(errorFor('abcdefg1'), isNull);
    });

    test('takes a messages override by condition in a FormValidator', () {
      final String? Function(String?) validator = FormValidator.rules<String>(
        [rule],
        field: 'password',
        messages: {'numbers': 'fields.password_digit'},
      );

      expect(validator('abcdefgh'), 'fields.password_digit');
      expect(validator('abc'), 'validation.min.string');
      expect(validator('abcdefg1'), isNull);
    });
  });
}
