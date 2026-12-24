import '../facades/lang.dart';
import 'contracts/async_rule.dart';
import 'contracts/rule.dart';
import 'contracts/size_rule.dart';
import 'exceptions/validation_exception.dart';

/// The Validator Class.
///
/// The heart of Magic's validation system. Runs rules against data and
/// provides a clean API for validation in controllers.
///
/// ## Usage
///
/// ```dart
/// final validator = Validator.make({
///   'email': 'user@example.com',
///   'password': 'secret',
/// }, {
///   'email': [Required(), Email()],
///   'password': [Required(), Min(8)],
/// });
///
/// if (validator.fails()) {
///   print(validator.errors());
/// }
///
/// // Or throw on failure:
/// validator.validate(); // Throws ValidationException if fails
/// ```
///
/// ## Message Resolution
///
/// When a rule fails, the Validator resolves the message:
/// 1. Calls `rule.message()` to get the key/raw message
/// 2. Translates it with `Lang.get`, which answers a raw message as it is
/// 3. Replaces `:attribute` with the field's display name: the entry in
///    `attributes` when the caller supplied one, else the catalogue's
///    `attributes.<field>`, else the humanized field key
class Validator {
  /// The data being validated.
  final Map<String, dynamic> _data;

  /// The validation rules.
  final Map<String, List<Rule>> _rules;

  /// Per-call display names, consulted before the global `attributes.<key>`.
  final Map<String, String> _attributes;

  /// The error messages after validation.
  final Map<String, String> _errors = {};

  /// Whether validation has been run.
  bool _hasRun = false;

  /// Create a new Validator instance.
  ///
  /// Prefer using [Validator.make] for a more fluent API.
  Validator._(this._data, this._rules, this._attributes);

  /// Create a new Validator instance.
  ///
  /// ```dart
  /// final validator = Validator.make(data, rules);
  /// ```
  ///
  /// [attributes] names fields for `:attribute` in this validation only, as
  /// Laravel's fourth `Validator::make` argument does; a field missing from it
  /// falls back to the global `attributes.<key>` lookup.
  static Validator make(
    Map<String, dynamic> data,
    Map<String, List<Rule>> rules, {
    Map<String, String> attributes = const <String, String>{},
  }) {
    return Validator._(data, rules, attributes);
  }

  /// Run the validation and check if it failed.
  ///
  /// Returns `true` if any rule failed, `false` if all passed.
  ///
  /// ```dart
  /// if (validator.fails()) {
  ///   print('Validation failed: ${validator.errors()}');
  /// }
  /// ```
  bool fails() {
    if (!_hasRun) {
      _runValidation();
    }
    return _errors.isNotEmpty;
  }

  /// Run the validation and check if it passed.
  ///
  /// Returns `true` if all rules passed.
  bool passes() => !fails();

  /// Get all validation errors.
  ///
  /// Returns a map of field names to their first error message.
  Map<String, String> errors() {
    if (!_hasRun) {
      _runValidation();
    }
    return Map.unmodifiable(_errors);
  }

  /// Run validation and throw if it fails.
  ///
  /// Returns the validated data (only fields with rules) if validation passes.
  /// Throws [ValidationException] if validation fails.
  ///
  /// ```dart
  /// try {
  ///   final validated = validator.validate();
  ///   // Use validated data...
  /// } on ValidationException catch (e) {
  ///   print(e.errors);
  /// }
  /// ```
  Map<String, dynamic> validate() {
    if (fails()) {
      throw ValidationException(_errors);
    }

    return _collectValidated();
  }

  /// Run validation including any [AsyncRule]s and throw if it fails.
  ///
  /// Synchronous rules run first (short-circuit per field on first failure).
  /// Async rules then run only for fields that passed synchronous rules and
  /// do not yet have an error. Returns the validated data on success.
  ///
  /// ```dart
  /// try {
  ///   final validated = await validator.validateAsync();
  /// } on ValidationException catch (e) {
  ///   print(e.errors);
  /// }
  /// ```
  Future<Map<String, dynamic>> validateAsync() async {
    if (!_hasRun) {
      _runValidation();
    }

    for (final entry in _rules.entries) {
      final attribute = entry.key;
      if (_errors.containsKey(attribute)) continue;

      final value = _data[attribute];
      for (final rule in entry.value) {
        if (rule is! AsyncRule) continue;
        final passed = await rule.passesAsync(attribute, value, _data);
        if (!passed) {
          _errors[attribute] = _resolveMessage(rule, attribute);
          break;
        }
      }
    }

    if (_errors.isNotEmpty) {
      throw ValidationException(_errors);
    }

    return _collectValidated();
  }

  Map<String, dynamic> _collectValidated() {
    final validated = <String, dynamic>{};
    for (final key in _rules.keys) {
      if (_data.containsKey(key)) {
        validated[key] = _data[key];
      }
    }
    return validated;
  }

  /// Run all validation rules.
  void _runValidation() {
    _hasRun = true;
    _errors.clear();

    for (final entry in _rules.entries) {
      final attribute = entry.key;
      final rules = entry.value;
      final value = _data[attribute];
      final bool numeric = SizeRule.numericIn(rules);

      for (final rule in rules) {
        final bool passed = rule is SizeRule
            ? rule.passesSized(attribute, value, _data, numeric: numeric)
            : rule.passes(attribute, value, _data);

        if (!passed) {
          // Only record first error per field (Laravel behavior)
          if (!_errors.containsKey(attribute)) {
            _errors[attribute] = _resolveMessage(rule, attribute);
          }
          break; // Stop on first failure for this field
        }
      }
    }
  }

  /// Resolve the error message for a failed rule.
  String _resolveMessage(Rule rule, String attribute) {
    final messageKey = rule.message();

    // Build params with :attribute replacement
    final params = <String, dynamic>{
      'attribute': _humanizeAttribute(attribute),
      ...rule.params(),
    };

    // A message that is no translation key comes back as itself, replaced.
    return Lang.get(messageKey, params);
  }

  /// Convert attribute name to human-readable form.
  ///
  /// Checks the per-call `attributes` map first, then the translation key
  /// `attributes.{attribute}`. If neither is found, humanizes the string
  /// (e.g., `email_address` -> `email address`).
  String _humanizeAttribute(String attribute) {
    final String? override = _attributes[attribute];
    if (override != null) {
      return override;
    }

    if (Lang.has('attributes.$attribute')) {
      return Lang.get('attributes.$attribute');
    }

    // Replace underscores and camelCase with spaces
    return attribute
        .replaceAllMapped(
          RegExp(r'([a-z])([A-Z])'),
          (match) => '${match.group(1)} ${match.group(2)?.toLowerCase()}',
        )
        .replaceAll('_', ' ')
        .toLowerCase();
  }
}
