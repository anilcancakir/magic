import '../contracts/rule.dart';

/// One condition a [Password] rule can ask of a value.
///
/// The declaration order is the order [Password.conditionsFor] lists them in
/// and the order the first unmet one is looked for.
enum PasswordCondition {
  /// At least the minimum number of characters.
  min,

  /// At least one letter of any script.
  letters,

  /// At least one upper case and one lower case letter.
  mixedCase,

  /// At least one digit or other number of any script.
  numbers,

  /// At least one punctuation mark, symbol or separator, a space included.
  symbols,
}

/// The Password Rule.
///
/// The client side of Laravel's `Password` rule builder, with the same checks,
/// so a form refuses what the server would refuse.
///
/// ## Usage
///
/// ```dart
/// final Password rule = Password.min(8).letters().mixedCase().numbers();
///
/// validate(data, {
///   'password': [Required(), rule, Confirmed()],
/// });
///
/// // A live checklist:
/// final Map<PasswordCondition, bool> met = rule.conditionsFor(typed);
/// ```
///
/// ## Behaviour
///
/// - Every builder call returns a new rule, so a shared base rule never picks
///   up the conditions of a stricter one.
/// - The length is counted in code points, as PHP's `mb_strlen` does: an emoji
///   is one character.
/// - `null` and empty pass, leaving them to `Required`. A value that is not a
///   string fails.
/// - Laravel reports every unmet condition; a validator here shows one message
///   per rule, so [message] names the first unmet one. Use [conditionsFor] to
///   show them all.
class Password extends Rule {
  static final RegExp _letters = RegExp(r'\p{L}', unicode: true);

  static final RegExp _lowerCase = RegExp(r'\p{Ll}', unicode: true);

  static final RegExp _upperCase = RegExp(r'\p{Lu}', unicode: true);

  static final RegExp _numbers = RegExp(r'\p{N}', unicode: true);

  static final RegExp _symbols = RegExp(r'\p{Z}|\p{S}|\p{P}', unicode: true);

  /// The minimum number of code points.
  final int minLength;

  final Set<PasswordCondition> _conditions;

  /// The first condition the last [passes] call found unmet.
  PasswordCondition? _unmet;

  /// A rule asking for at least [length] code points; below 1 counts as 1, as
  /// in Laravel.
  Password.min(int length)
    : this._(length < 1 ? 1 : length, const {PasswordCondition.min});

  Password._(this.minLength, this._conditions);

  /// A copy of this rule that also asks for a letter.
  Password letters() => _with(PasswordCondition.letters);

  /// A copy of this rule that also asks for an upper and a lower case letter.
  Password mixedCase() => _with(PasswordCondition.mixedCase);

  /// A copy of this rule that also asks for a number.
  Password numbers() => _with(PasswordCondition.numbers);

  /// A copy of this rule that also asks for a symbol.
  Password symbols() => _with(PasswordCondition.symbols);

  /// Whether [value] meets each configured condition, listed in the order of
  /// [PasswordCondition]. `null` and empty meet none.
  Map<PasswordCondition, bool> conditionsFor(String? value) {
    final String text = value ?? '';

    return {
      for (final PasswordCondition condition in PasswordCondition.values)
        if (_conditions.contains(condition)) condition: _meets(condition, text),
    };
  }

  @override
  bool passes(String attribute, dynamic value, Map<String, dynamic> data) {
    _unmet = null;

    if (value == null) return true; // Let Required handle null
    if (value is! String) {
      _unmet = PasswordCondition.min;
      return false;
    }
    if (value.isEmpty) return true; // Let Required handle empty

    for (final MapEntry<PasswordCondition, bool> entry in conditionsFor(
      value,
    ).entries) {
      if (entry.value) continue;

      _unmet = entry.key;
      return false;
    }

    return true;
  }

  @override
  String message() => switch (_unmet) {
    // The minimum shares Laravel's string-size sentence.
    null || PasswordCondition.min => 'validation.min.string',
    PasswordCondition.letters => 'validation.password.letters',
    PasswordCondition.mixedCase => 'validation.password.mixed',
    PasswordCondition.numbers => 'validation.password.numbers',
    PasswordCondition.symbols => 'validation.password.symbols',
  };

  @override
  Map<String, dynamic> params() => {'min': minLength};

  Password _with(PasswordCondition condition) =>
      Password._(minLength, {..._conditions, condition});

  bool _meets(PasswordCondition condition, String value) => switch (condition) {
    PasswordCondition.min => value.runes.length >= minLength,
    PasswordCondition.letters => _letters.hasMatch(value),
    // Laravel looks for both cases on one line. Its single pattern takes
    // seconds on a long run of one case, so each case is looked for alone.
    PasswordCondition.mixedCase =>
      value
          .split('\n')
          .any(
            (line) => _lowerCase.hasMatch(line) && _upperCase.hasMatch(line),
          ),
    PasswordCondition.numbers => _numbers.hasMatch(value),
    PasswordCondition.symbols => _symbols.hasMatch(value),
  };
}
