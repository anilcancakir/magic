import 'package:meta/meta.dart';

import '../../../support/carbon.dart';
import '../model.dart';
import 'casts_attributes.dart';

/// Cast a date and time attribute that has to name one instant everywhere.
///
/// The built-in `'datetime'` cast is this cast by name: both write UTC with
/// milliseconds and `Z` (`2026-01-01T10:00:00.123Z`), in the attributes, in
/// [Model.toMap] and so in a request body and a local row, and answer a
/// [Carbon] in the device's zone. They differ for a value that is no date or
/// text: `'datetime'` keeps it, this class throws.
///
/// ```dart
/// class Note extends Model {
///   @override
///   Map<String, dynamic> get casts => const {
///     'written_at': UtcDateTimeCast(),
///   };
///
///   Carbon? get writtenAt => get<Carbon>('written_at');
/// }
/// ```
///
/// A text without a zone, which is what `'datetime'` stored before 2.0, is read
/// as local time. A text [Carbon.parse] cannot read throws, and so does a
/// number, because it does not say whether it counts seconds or milliseconds.
class UtcDateTimeCast implements CastsAttributes<Carbon> {
  const UtcDateTimeCast();

  /// The text this cast stores for [moment], to compare a column with in a
  /// query, which knows nothing of a model's casts.
  static String textOf(Carbon moment) => _text(moment.toDateTime);

  @override
  Carbon? get(Model model, String key, Object? raw) {
    final DateTime? moment = _moment(key, raw);
    if (moment == null) return null;

    // `toLocal()` of a `TZDateTime` means the zone `DateManager` set, which is
    // not always the device's.
    return Carbon.fromDateTime(
      DateTime.fromMicrosecondsSinceEpoch(moment.microsecondsSinceEpoch),
    );
  }

  /// Keeps the text already there when it names the same millisecond, so
  /// writing back what was read does not make the model dirty.
  @override
  Object? set(Model model, String key, Object? value) {
    final DateTime? moment = _moment(key, value);
    if (moment == null) return null;

    final Object? current = model.attributes[key];

    return _isSameTime(current, moment) ? current : _text(moment);
  }

  /// The instant [value] names, null for null.
  static DateTime? _moment(String key, Object? value) => switch (value) {
    null => null,
    final Carbon carbon => carbon.toDateTime,
    final DateTime dateTime => dateTime,
    final String text => Carbon.parse(text).toDateTime,
    _ => throw ArgumentError.value(
      value,
      key,
      'UtcDateTimeCast takes a Carbon, a DateTime or a date text',
    ),
  };

  /// Whether the texts [a] and [b] name the same millisecond.
  @internal
  static bool isSameInstant(Object? a, Object? b) {
    final int? first = _millisecondsOf(a);

    return first != null && first == _millisecondsOf(b);
  }

  /// Whether the text [raw] names the same millisecond as [moment].
  static bool _isSameTime(Object? raw, DateTime moment) =>
      _millisecondsOf(raw) == moment.millisecondsSinceEpoch;

  /// The millisecond the text [raw] names, null when it names none.
  static int? _millisecondsOf(Object? raw) {
    if (raw is! String) return null;

    try {
      return Carbon.parse(raw).millisecondsSinceEpoch;
    } on Exception {
      // `Carbon.parse` throws a `JiffyException` or a `FormatException` for a
      // text it cannot read. That names no time, so it is the same as none.
      return null;
    }
  }

  static String _text(DateTime moment) => DateTime.fromMillisecondsSinceEpoch(
    moment.millisecondsSinceEpoch,
    isUtc: true,
  ).toIso8601String();
}
