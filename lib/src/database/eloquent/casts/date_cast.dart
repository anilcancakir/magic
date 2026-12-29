import '../../../support/carbon.dart';
import '../model.dart';
import 'casts_attributes.dart';

/// The built-in `date` cast: a calendar day, stored as `yyyy-MM-dd`.
///
/// A day has no zone, so none is converted. A `Carbon` or `DateTime` gives the
/// day its own clock shows, a text gives the day it is written with (a time or
/// zone after it is ignored), and reading answers local midnight of that day.
///
/// A text that does not start with a `yyyy-MM-dd` day of the calendar throws a
/// [FormatException], and any other value an [ArgumentError].
///
/// Internal to magic: a model names it as the string `'date'`.
class DateCast implements CastsAttributes<Carbon> {
  const DateCast();

  static final RegExp _day = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?=$|[T ])');

  /// The text this cast stores for the day [moment] shows.
  static String textOf(Carbon moment) => _text(moment.toDateTime);

  @override
  Carbon? get(Model model, String key, Object? raw) {
    final String? text = _textFrom(key, raw);
    if (text == null) return null;

    return Carbon.create(
      year: int.parse(text.substring(0, 4)),
      month: int.parse(text.substring(5, 7)),
      day: int.parse(text.substring(8, 10)),
    );
  }

  /// Whether the texts [a] and [b] are written with the same day.
  static bool isSameDay(Object? a, Object? b) {
    if (a is! String || b is! String) return false;

    final String? day = _day.stringMatch(a);

    return day != null && day == _day.stringMatch(b);
  }

  /// Keeps the text already there when it names the same day, so writing back
  /// what was read does not make the model dirty.
  @override
  Object? set(Model model, String key, Object? value) {
    final String? text = _textFrom(key, value);
    if (text == null) return null;

    final Object? current = model.attributes[key];

    return current is String && _day.stringMatch(current) == text
        ? current
        : text;
  }

  /// The day [value] names as `yyyy-MM-dd`, null for null.
  static String? _textFrom(String key, Object? value) => switch (value) {
    null => null,
    final Carbon carbon => _text(carbon.toDateTime),
    final DateTime dateTime => _text(dateTime),
    final String text => _dayIn(key, text),
    _ => throw ArgumentError.value(
      value,
      key,
      'The date cast takes a Carbon, a DateTime or a yyyy-MM-dd text',
    ),
  };

  /// The day [text] is written with, refused when the calendar has none such:
  /// `2026-02-31` would otherwise be sent as 3 March.
  static String _dayIn(String key, String text) {
    final RegExpMatch? match = _day.firstMatch(text);
    if (match != null) {
      final DateTime day = DateTime.utc(
        int.parse(match[1]!),
        int.parse(match[2]!),
        int.parse(match[3]!),
      );
      if (_text(day) == match[0]) return match[0]!;
    }

    throw FormatException('$key is not a yyyy-MM-dd date', text);
  }

  static String _text(DateTime moment) =>
      '${moment.year.toString().padLeft(4, '0')}-'
      '${moment.month.toString().padLeft(2, '0')}-'
      '${moment.day.toString().padLeft(2, '0')}';
}
