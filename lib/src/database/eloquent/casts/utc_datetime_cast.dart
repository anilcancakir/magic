import '../../../support/carbon.dart';
import '../model.dart';
import 'casts_attributes.dart';

/// Cast a date and time attribute that has to name one instant everywhere.
///
/// The built-in `datetime` cast writes a bare local reading
/// (`2026-01-01T11:00:00`): no zone and no milliseconds, so a device in another
/// zone reads another instant. This cast writes UTC with milliseconds and `Z`
/// (`2026-01-01T10:00:00.123Z`), in the attributes, in [Model.toMap] and so in
/// a request body and a local row, and answers a [Carbon] in the device's zone.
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
/// A text without a zone, which is what `datetime` left behind, is read as
/// local time. A text that names no date throws on read, as with `datetime`.
class UtcDateTimeCast implements CastsAttributes<Carbon> {
  const UtcDateTimeCast();

  /// The text this cast stores for [moment], to compare a column with in a
  /// query, which knows nothing of a model's casts.
  static String textOf(Carbon moment) => _text(moment.toDateTime);

  @override
  Carbon? get(Model model, String key, Object? raw) {
    // The parser of `datetime` comes second, so a column that changes over
    // reads every text it could read before.
    final DateTime? moment =
        _moment(raw) ?? (raw is String ? Carbon.parse(raw).toDateTime : null);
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
    final DateTime? moment = _moment(value);
    if (moment == null) return value;

    final Object? current = model.attributes[key];
    final DateTime? before = _moment(current);
    if (before?.millisecondsSinceEpoch == moment.millisecondsSinceEpoch) {
      return current;
    }

    return _text(moment);
  }

  /// The instant [value] names, or null when it is no date.
  static DateTime? _moment(Object? value) => switch (value) {
    final Carbon carbon => carbon.toDateTime,
    final DateTime dateTime => dateTime,
    final String text => DateTime.tryParse(text),
    _ => null,
  };

  static String _text(DateTime moment) => DateTime.fromMillisecondsSinceEpoch(
    moment.millisecondsSinceEpoch,
    isUtc: true,
  ).toIso8601String();
}
