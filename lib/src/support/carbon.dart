import 'package:jiffy/jiffy.dart';
import 'package:timezone/timezone.dart' as tz;

import '../facades/lang.dart';
import 'date_manager.dart';

/// The Carbon Class - Laravel-Style Date Wrapper.
///
/// Provides a fluent, expressive API for date manipulation without exposing
/// the underlying Jiffy engine to developers.
///
/// ## Usage
///
/// ```dart
/// // Create instances
/// final now = Carbon.now();
/// final parsed = Carbon.parse('2024-01-15');
/// final fromDt = Carbon.fromDateTime(DateTime.now());
///
/// // Manipulation (returns new instance)
/// final tomorrow = now.addDay();
/// final nextMonth = now.addMonths(1);
/// final startOfMonth = now.startOfMonth();
///
/// // Formatting
/// now.format('yyyy-MM-dd');  // "2024-01-15"
/// now.diffForHumans();       // "2 hours ago"
///
/// // Comparison
/// now.isToday();    // true
/// now.isFuture();   // false
/// ```
class Carbon implements Comparable<Carbon> {
  // ---------------------------------------------------------------------------
  // Internal Engine
  // ---------------------------------------------------------------------------

  /// The hidden Jiffy engine, for reading, formatting and exact distances.
  ///
  /// Whatever it returns is rebuilt from the clock reading in the device's
  /// zone, which loses a named zone and turns the second of two equal readings
  /// into the first. So a new date goes through [_change] instead.
  final Jiffy _engine;

  /// The instant, in its own zone: local, UTC or a named one.
  final DateTime _moment;

  /// Private constructor.
  Carbon._(this._moment) : _engine = Jiffy.parseFromDateTime(_moment);

  /// What the clock shows, on a clock that never changes: a date is worked out
  /// on it and brought back with [_atReading].
  Jiffy get _face => Jiffy.parseFromDateTime(_clockFace(_moment));

  /// The instance whose clock shows what [edit] makes of this one's.
  Carbon _change(Jiffy Function(Jiffy face) edit) {
    return Carbon._(_atReading(edit(_face).dateTime));
  }

  /// [_change] for a step, where none keeps the instant: rebuilding it could
  /// swap the second of two equal readings for the first.
  Carbon _step(int value, Jiffy Function(Jiffy face) edit) {
    return value == 0 ? this : _change(edit);
  }

  /// The instant at which the clock of this instance's zone shows [reading].
  ///
  /// A reading the clocks skip moves forward by the skipped amount, and one
  /// that happens twice is the first of the two.
  DateTime _atReading(DateTime reading) {
    // The offset from before a change fits the first of two equal readings,
    // and carries a skipped one over the gap.
    DateTime withOffsetOf(DateTime near) {
      return _inOwnZone(reading.subtract(_inOwnZone(near).timeZoneOffset));
    }

    const Duration day = Duration(days: 1);
    final DateTime before = withOffsetOf(reading.subtract(day));
    if (_clockFace(before) == reading) return before;

    final DateTime after = withOffsetOf(reading.add(day));

    return _clockFace(after) == reading ? after : before;
  }

  /// [moment] in the zone of this instance.
  DateTime _inOwnZone(DateTime moment) {
    final DateTime own = _moment;
    if (own is tz.TZDateTime) return tz.TZDateTime.from(moment, own.location);

    return DateTime.fromMicrosecondsSinceEpoch(
      moment.microsecondsSinceEpoch,
      isUtc: own.isUtc,
    );
  }

  /// The date and time [moment] shows, on a clock that never changes.
  static DateTime _clockFace(DateTime moment) {
    return DateTime.utc(
      moment.year,
      moment.month,
      moment.day,
      moment.hour,
      moment.minute,
      moment.second,
      moment.millisecond,
      moment.microsecond,
    );
  }

  // ---------------------------------------------------------------------------
  // Constructors
  // ---------------------------------------------------------------------------

  /// Create a Carbon instance for the current date/time.
  ///
  /// ```dart
  /// final now = Carbon.now();
  /// final inNY = Carbon.now('America/New_York');
  /// ```
  factory Carbon.now([String? timezone]) {
    final Carbon now = _testNow ?? Carbon._(DateTime.now());

    // An invalid timezone keeps the default.
    return timezone == null ? now : now.setTimezone(timezone);
  }

  /// Parse a date string into a Carbon instance.
  ///
  /// ```dart
  /// Carbon.parse('2024-01-15');
  /// Carbon.parse('January 15, 2024');
  /// Carbon.parse('2024-01-15 14:30:00');
  /// ```
  factory Carbon.parse(String date) {
    final Jiffy parsed = Jiffy.parse(date);

    return Carbon._(
      DateTime.fromMicrosecondsSinceEpoch(
        parsed.microsecondsSinceEpoch,
        isUtc: parsed.isUtc,
      ),
    );
  }

  /// Create a Carbon instance from a DateTime.
  ///
  /// ```dart
  /// Carbon.fromDateTime(DateTime.now());
  /// ```
  factory Carbon.fromDateTime(DateTime dateTime) {
    return Carbon._(dateTime);
  }

  /// Create a Carbon instance from specific date/time parts.
  ///
  /// ```dart
  /// Carbon.create(year: 2024, month: 1, day: 15);
  /// Carbon.create(year: 2024, month: 1, day: 15, hour: 14, minute: 30);
  /// ```
  factory Carbon.create({
    int year = 1970,
    int month = 1,
    int day = 1,
    int hour = 0,
    int minute = 0,
    int second = 0,
    int millisecond = 0,
  }) {
    final dateTime = DateTime(
      year,
      month,
      day,
      hour,
      minute,
      second,
      millisecond,
    );
    return Carbon.fromDateTime(dateTime);
  }

  // ---------------------------------------------------------------------------
  // Testing
  // ---------------------------------------------------------------------------

  /// The frozen instant `Carbon.now()` returns while set, mirroring Laravel's
  /// `Carbon::setTestNow()`.
  static Carbon? _testNow;

  /// Freeze the clock to [testNow], or clear the freeze when called with no
  /// argument (or `null`).
  ///
  /// The freeze covers every read of "now": `Carbon.now()`, `isToday()`,
  /// `isYesterday()`, `isTomorrow()`, `isFuture()`, `isPast()` and
  /// `diffForHumans()` without an argument. It is static state, so clear it
  /// in `tearDown` or it leaks into the next test.
  ///
  /// ```dart
  /// setUp(() => Carbon.setTestNow(Carbon.create(year: 2024, month: 1, day: 15)));
  /// tearDown(() => Carbon.setTestNow());
  ///
  /// Carbon.now(); // always 2024-01-15
  /// ```
  static void setTestNow([Carbon? testNow]) {
    _testNow = testNow;
  }

  /// Whether the clock is currently frozen via [setTestNow].
  static bool hasTestNow() => _testNow != null;

  // ---------------------------------------------------------------------------
  // Getters
  // ---------------------------------------------------------------------------

  /// Get the year.
  int get year => _engine.year;

  /// Get the month (1-12).
  int get month => _engine.month;

  /// Get the day of month.
  int get day => _engine.date;

  /// Get the hour (0-23).
  int get hour => _engine.hour;

  /// Get the minute (0-59).
  int get minute => _engine.minute;

  /// Get the second (0-59).
  int get second => _engine.second;

  /// Get the millisecond.
  int get millisecond => _engine.millisecond;

  /// Get the day of week, numbered from the active locale's first day
  /// (en_us: 1 = Sunday, 7 = Saturday). Use [toDateTime] `.weekday` for a
  /// locale-independent ISO number.
  int get dayOfWeek => _engine.dayOfWeek;

  /// Get the day of year (1-366).
  int get dayOfYear => _engine.dayOfYear;

  /// Get the week of year.
  int get weekOfYear => _engine.weekOfYear;

  /// Get the number of days in the current month.
  int get daysInMonth => _engine.daysInMonth;

  /// Get the quarter (1-4).
  int get quarter => _engine.quarter;

  /// Get the underlying DateTime, in the zone of this instance.
  DateTime get toDateTime => _moment;

  /// Get the timezone name.
  String get timeZoneName => _moment.timeZoneName;

  /// Get milliseconds since epoch.
  int get millisecondsSinceEpoch => _engine.microsecondsSinceEpoch ~/ 1000;

  /// Get microseconds since epoch.
  int get microsecondsSinceEpoch => _engine.microsecondsSinceEpoch;

  // ---------------------------------------------------------------------------
  // Manipulation - Days
  // ---------------------------------------------------------------------------

  /// Add an exact amount of time.
  ///
  /// `Duration(days: 1)` is 24 hours, so the time of day moves across a clock
  /// change; [addDays] keeps it.
  Carbon add(Duration duration) {
    return Carbon._(_moment.add(duration));
  }

  /// Subtract an exact amount of time, as [add] adds it.
  Carbon subtract(Duration duration) {
    return Carbon._(_moment.subtract(duration));
  }

  /// Add one day.
  Carbon addDay() => addDays(1);

  /// Add calendar days: the same time of day, [value] dates later, in the zone
  /// of this instance.
  ///
  /// A time the clocks skip on that date moves forward by the skipped amount
  /// (02:30 reads 03:30), and one that happens twice is the first of the two.
  /// Use [add] for an exact amount of time.
  Carbon addDays(int value) {
    return _step(value, (Jiffy face) => face.add(days: value));
  }

  /// Subtract one day.
  Carbon subDay() => subDays(1);

  /// Subtract calendar days, keeping the time of day as [addDays] does.
  Carbon subDays(int value) => addDays(-value);

  // ---------------------------------------------------------------------------
  // Manipulation - Weeks
  // ---------------------------------------------------------------------------

  /// Add one week.
  Carbon addWeek() => addWeeks(1);

  /// Add calendar weeks, keeping the time of day as [addDays] does.
  Carbon addWeeks(int value) => addDays(value * DateTime.daysPerWeek);

  /// Subtract one week.
  Carbon subWeek() => subWeeks(1);

  /// Subtract calendar weeks, keeping the time of day as [addDays] does.
  Carbon subWeeks(int value) => addWeeks(-value);

  // ---------------------------------------------------------------------------
  // Manipulation - Months
  // ---------------------------------------------------------------------------

  /// Add one month.
  Carbon addMonth() => addMonths(1);

  /// Add months.
  Carbon addMonths(int value) {
    return _step(value, (Jiffy face) => face.add(months: value));
  }

  /// Subtract one month.
  Carbon subMonth() => subMonths(1);

  /// Subtract months.
  Carbon subMonths(int value) {
    return _step(value, (Jiffy face) => face.subtract(months: value));
  }

  // ---------------------------------------------------------------------------
  // Manipulation - Years
  // ---------------------------------------------------------------------------

  /// Add one year.
  Carbon addYear() => addYears(1);

  /// Add years.
  Carbon addYears(int value) {
    return _step(value, (Jiffy face) => face.add(years: value));
  }

  /// Subtract one year.
  Carbon subYear() => subYears(1);

  /// Subtract years.
  Carbon subYears(int value) {
    return _step(value, (Jiffy face) => face.subtract(years: value));
  }

  // ---------------------------------------------------------------------------
  // Manipulation - Hours/Minutes/Seconds
  // ---------------------------------------------------------------------------

  /// Add hours.
  Carbon addHours(int value) {
    return add(Duration(hours: value));
  }

  /// Subtract hours.
  Carbon subHours(int value) {
    return subtract(Duration(hours: value));
  }

  /// Add minutes.
  Carbon addMinutes(int value) {
    return add(Duration(minutes: value));
  }

  /// Subtract minutes.
  Carbon subMinutes(int value) {
    return subtract(Duration(minutes: value));
  }

  /// Add seconds.
  Carbon addSeconds(int value) {
    return add(Duration(seconds: value));
  }

  /// Subtract seconds.
  Carbon subSeconds(int value) {
    return subtract(Duration(seconds: value));
  }

  // ---------------------------------------------------------------------------
  // Modifiers
  // ---------------------------------------------------------------------------

  /// Get start of day (00:00:00).
  Carbon startOfDay() {
    return _change((Jiffy face) => face.startOf(Unit.day));
  }

  /// Get end of day (23:59:59.999).
  Carbon endOfDay() {
    return _change((Jiffy face) => face.endOf(Unit.day));
  }

  /// Get start of week.
  Carbon startOfWeek() {
    return _change((Jiffy face) => face.startOf(Unit.week));
  }

  /// Get end of week.
  Carbon endOfWeek() {
    return _change((Jiffy face) => face.endOf(Unit.week));
  }

  /// Get start of month.
  Carbon startOfMonth() {
    return _change((Jiffy face) => face.startOf(Unit.month));
  }

  /// Get end of month.
  Carbon endOfMonth() {
    return _change((Jiffy face) => face.endOf(Unit.month));
  }

  /// Get start of year.
  Carbon startOfYear() {
    return _change((Jiffy face) => face.startOf(Unit.year));
  }

  /// Get end of year.
  Carbon endOfYear() {
    return _change((Jiffy face) => face.endOf(Unit.year));
  }

  // ---------------------------------------------------------------------------
  // Timezone
  // ---------------------------------------------------------------------------

  /// Convert to a different timezone.
  ///
  /// ```dart
  /// final utc = Carbon.now();
  /// final ny = utc.setTimezone('America/New_York');
  /// ```
  Carbon setTimezone(String timezone) {
    try {
      final location = tz.getLocation(timezone);
      final tzDateTime = tz.TZDateTime.from(_moment, location);
      return Carbon.fromDateTime(tzDateTime);
    } catch (_) {
      return this;
    }
  }

  // ---------------------------------------------------------------------------
  // Formatting
  // ---------------------------------------------------------------------------

  /// Format the date with a custom pattern.
  ///
  /// ```dart
  /// carbon.format('yyyy-MM-dd');        // "2024-01-15"
  /// carbon.format('MMMM dd, yyyy');     // "January 15, 2024"
  /// carbon.format('HH:mm:ss');          // "14:30:00"
  /// ```
  String format(String pattern) {
    return _engine.format(pattern: pattern);
  }

  /// Get ISO 8601 string.
  String toIso8601String() {
    // A named zone writes +0900, which Carbon.parse does not read.
    return _moment.toIso8601String().replaceFirstMapped(
      RegExp(r'([+-]\d{2})(\d{2})$'),
      (Match offset) => '${offset[1]}:${offset[2]}',
    );
  }

  /// Get date string (yyyy-MM-dd).
  String toDateString() {
    return format('yyyy-MM-dd');
  }

  /// Get time string (HH:mm:ss).
  String toTimeString() {
    return format('HH:mm:ss');
  }

  /// Get date time string (yyyy-MM-dd HH:mm:ss).
  String toDateTimeString() {
    return format('yyyy-MM-dd HH:mm:ss');
  }

  /// Get formatted date using config pattern.
  String toFormattedDateString() {
    return format(DateManager.instance.dateFormat);
  }

  // ---------------------------------------------------------------------------
  // Diff
  // ---------------------------------------------------------------------------

  /// Get human-readable difference (e.g., "2 hours ago").
  ///
  /// From one [diffInDays] on, the distance is the one the calendar and the
  /// clock show, so a day of 23 hours is a day. It is rounded to the nearest
  /// unit, where [shortDiffForHumans] truncates.
  ///
  /// ```dart
  /// created.diffForHumans();  // "3 days ago"
  /// ```
  String diffForHumans([Carbon? other]) {
    final (DateTime own, DateTime reference) = _comparable(
      other ?? Carbon.now(),
    );

    return Jiffy.parseFromDateTime(own)
        .from(Jiffy.parseFromDateTime(reference));
  }

  /// This instant and [other] as two times whose distance reads right in days.
  ///
  /// A day is 23 or 25 hours long when the clocks change. So from a day apart
  /// on, both are what the clock of this instance's zone shows; closer than
  /// that, the real instants, since the clock can jump an hour between them.
  (DateTime, DateTime) _comparable(Carbon other) {
    if (diffInDays(other) == 0) {
      return (_moment.toUtc(), other._moment.toUtc());
    }

    return (_clockFace(_moment), _clockFace(_inOwnZone(other._moment)));
  }

  /// Get a compact, localized human-readable difference (e.g. `"14m ago"`,
  /// `"2h ago"`, `"5m from now"`).
  ///
  /// Measures against [other] when given, or Carbon's own clock (honouring
  /// [setTestNow]) otherwise. Unlike [diffForHumans], the wording comes from
  /// the `time` translation group (`time.units_short.*`, `time.ago`,
  /// `time.from_now`, `time.just_now`): a catalogue entry wins when present,
  /// and the English literal shipped in `lang_en.stub` is the fallback when
  /// it is not (`Translator.has`, `localization/translator.dart:298`).
  ///
  /// The distance is measured as [diffForHumans] measures it.
  ///
  /// The magnitude ladder truncates, never rounds: a 45-day gap reads
  /// `"1mo ago"` because 45 days is one whole 30-day month, not two.
  ///
  /// ```dart
  /// createdAt.shortDiffForHumans();  // "14m ago"
  /// dueAt.shortDiffForHumans();      // "5m from now"
  /// ```
  String shortDiffForHumans([Carbon? other]) {
    final (DateTime own, DateTime reference) = _comparable(
      other ?? Carbon.now(),
    );
    final Duration elapsed = reference.difference(own);
    final int totalSeconds = elapsed.inSeconds.abs();

    if (totalSeconds < 1) {
      return _shortLocalized('time.just_now', 'Just now', const {});
    }

    final String unitText = _shortUnitText(totalSeconds);
    final bool isFuture = elapsed.isNegative;
    final String wrapperKey = isFuture ? 'time.from_now' : 'time.ago';
    final String wrapperFallback = isFuture ? ':time from now' : ':time ago';

    return _shortLocalized(wrapperKey, wrapperFallback, {'time': unitText});
  }

  /// The `:count`-substituted unit text for [shortDiffForHumans]'s ladder,
  /// stepping second -> minute -> hour -> day -> week -> month -> year on
  /// the absolute [totalSeconds], each threshold exclusive of the next.
  String _shortUnitText(int totalSeconds) {
    const int minute = 60;
    const int hour = 60 * minute;
    const int day = 24 * hour;
    const int week = 7 * day;
    const int month = 30 * day;
    const int year = 365 * day;

    final String unit;
    final int count;
    final String fallback;

    if (totalSeconds < minute) {
      unit = 'second';
      count = totalSeconds;
      fallback = ':counts';
    } else if (totalSeconds < hour) {
      unit = 'minute';
      count = totalSeconds ~/ minute;
      fallback = ':countm';
    } else if (totalSeconds < day) {
      unit = 'hour';
      count = totalSeconds ~/ hour;
      fallback = ':counth';
    } else if (totalSeconds < week) {
      unit = 'day';
      count = totalSeconds ~/ day;
      fallback = ':countd';
    } else if (totalSeconds < month) {
      unit = 'week';
      count = totalSeconds ~/ week;
      fallback = ':countw';
    } else if (totalSeconds < year && totalSeconds ~/ month < 12) {
      unit = 'month';
      count = totalSeconds ~/ month;
      fallback = ':countmo';
    } else {
      unit = 'year';
      // 360-364 days are twelve 30-day months but under a 365-day year; they
      // read as one year rather than "12mo" or "0y".
      count = totalSeconds < year ? 1 : totalSeconds ~/ year;
      fallback = ':county';
    }

    return _shortLocalized('time.units_short.$unit', fallback, {
      'count': '$count',
    });
  }

  /// Resolves [key] through the catalogue when present, or [fallback]
  /// otherwise, then applies [replace] the same way [Translator.get] does
  /// (`:name` substitution, no word boundary).
  ///
  /// Reads the raw template with `Lang.has`/`trans` rather than trusting
  /// `trans(key)`'s own key fallback, since a translated sentence that happened
  /// to equal its own key would otherwise be misread as missing.
  String _shortLocalized(
    String key,
    String fallback,
    Map<String, String> replace,
  ) {
    final String template = Lang.has(key) ? trans(key) : fallback;

    var result = template;
    for (final entry in replace.entries) {
      result = result.replaceAll(':${entry.key}', entry.value);
    }

    return result;
  }

  /// Get difference in whole calendar days, by date and time of day in the
  /// zone of this instance.
  ///
  /// Midnight to midnight is one day also when the clocks change in between
  /// and 23 or 25 hours pass; [diffInHours] counts those.
  int diffInDays(Carbon other) {
    final DateTime reference = _inOwnZone(other._moment);

    return _clockFace(_moment).difference(_clockFace(reference)).inDays;
  }

  /// Get difference in hours.
  int diffInHours(Carbon other) {
    return _engine.diff(other._engine, unit: Unit.hour).toInt();
  }

  /// Get difference in minutes.
  int diffInMinutes(Carbon other) {
    return _engine.diff(other._engine, unit: Unit.minute).toInt();
  }

  /// Get difference in seconds.
  int diffInSeconds(Carbon other) {
    return _engine.diff(other._engine, unit: Unit.second).toInt();
  }

  /// Get difference in months.
  int diffInMonths(Carbon other) {
    return _face.diff(_faceOf(other, Unit.month), unit: Unit.month).toInt();
  }

  /// Get difference in years.
  int diffInYears(Carbon other) {
    return _face.diff(_faceOf(other, Unit.year), unit: Unit.year).toInt();
  }

  /// [other] on the clock of this instance, to compare with [_face] by [unit].
  ///
  /// From a day on it is the reading. Up to an hour it is the reading of this
  /// instance moved by the time between the two, since the clock can jump
  /// there and shows some readings twice.
  Jiffy _faceOf(Carbon other, Unit unit) {
    return Jiffy.parseFromDateTime(switch (unit) {
      Unit.microsecond ||
      Unit.millisecond ||
      Unit.second ||
      Unit.minute ||
      Unit.hour => _clockFace(_moment).add(other._moment.difference(_moment)),
      Unit.day ||
      Unit.week ||
      Unit.month ||
      Unit.year => _clockFace(_inOwnZone(other._moment)),
    });
  }

  // ---------------------------------------------------------------------------
  // Comparison
  // ---------------------------------------------------------------------------

  /// Check if this date is after another.
  bool isAfter(Carbon other) {
    return _engine.isAfter(other._engine);
  }

  /// Check if this date is before another.
  bool isBefore(Carbon other) {
    return _engine.isBefore(other._engine);
  }

  /// Check if this date is the same as another.
  bool isSame(Carbon other, [Unit unit = Unit.day]) {
    return _face.isSame(_faceOf(other, unit), unit: unit);
  }

  /// Check if this date is the same or after another.
  bool isSameOrAfter(Carbon other, [Unit unit = Unit.day]) {
    return _face.isSameOrAfter(_faceOf(other, unit), unit: unit);
  }

  /// Check if this date is the same or before another.
  bool isSameOrBefore(Carbon other, [Unit unit = Unit.day]) {
    return _face.isSameOrBefore(_faceOf(other, unit), unit: unit);
  }

  /// Check if this date is between two others.
  bool isBetween(Carbon start, Carbon end, [Unit unit = Unit.day]) {
    return _face.isBetween(
      _faceOf(start, unit),
      _faceOf(end, unit),
      unit: unit,
    );
  }

  /// Check if this is today.
  bool isToday() => isSame(Carbon.now());

  /// Check if this is yesterday.
  bool isYesterday() => addDay().isToday();

  /// Check if this is tomorrow.
  bool isTomorrow() => subDay().isToday();

  /// Check if this date is in the future.
  bool isFuture() {
    return isAfter(Carbon.now());
  }

  /// Check if this date is in the past.
  bool isPast() {
    return isBefore(Carbon.now());
  }

  /// Check if this is a weekend.
  bool isWeekend() {
    // Jiffy numbers weekdays from the locale's first day, so use the DateTime weekday.
    final weekday = _moment.weekday;
    return weekday == DateTime.saturday || weekday == DateTime.sunday;
  }

  /// Check if this is a weekday.
  bool isWeekday() {
    return !isWeekend();
  }

  /// Check if this is a leap year.
  bool isLeapYear() {
    return _engine.isLeapYear;
  }

  // ---------------------------------------------------------------------------
  // Copy
  // ---------------------------------------------------------------------------

  /// Create a copy of this Carbon instance.
  Carbon copy() {
    return Carbon.fromDateTime(_moment);
  }

  // ---------------------------------------------------------------------------
  // Object Overrides
  // ---------------------------------------------------------------------------

  @override
  int compareTo(Carbon other) {
    return microsecondsSinceEpoch.compareTo(other.microsecondsSinceEpoch);
  }

  /// Equal at the same instant in the same zone, as two [DateTime]s are.
  @override
  bool operator ==(Object other) {
    return other is Carbon &&
        microsecondsSinceEpoch == other.microsecondsSinceEpoch &&
        _zone == other._zone;
  }

  @override
  int get hashCode => microsecondsSinceEpoch.hashCode;

  /// What tells the zone from another: the location of a named one, else
  /// whether it is UTC.
  Object get _zone => switch (_moment) {
    tz.TZDateTime(isUtc: false, :final location) => location,
    final DateTime moment => moment.isUtc,
  };

  @override
  String toString() => toDateTimeString();
}
