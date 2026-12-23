@TestOn('mac-os || linux')
library;

import 'dart:convert';
import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

/// Moves the local zone of this test process to [zone].
///
/// `flutter test` runs each file in a process of its own, so no other file sees
/// it. Without it the local cases would prove nothing on a machine whose zone
/// has no clock changes.
void _useLocalZone(String zone) {
  final DynamicLibrary libc = DynamicLibrary.process();
  final malloc = libc
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('malloc');
  final free = libc
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  final setenv = libc
      .lookupFunction<
        Int Function(Pointer<Uint8>, Pointer<Uint8>, Int),
        int Function(Pointer<Uint8>, Pointer<Uint8>, int)
      >('setenv');
  final tzset = libc.lookupFunction<Void Function(), void Function()>('tzset');

  Pointer<Uint8> cString(String text) {
    final List<int> bytes = <int>[...utf8.encode(text), 0];
    final Pointer<Uint8> pointer = malloc(bytes.length);
    pointer.asTypedList(bytes.length).setAll(0, bytes);

    return pointer;
  }

  final Pointer<Uint8> name = cString('TZ');
  final Pointer<Uint8> value = cString(zone);
  setenv(name, value, 1);
  tzset();
  free(name);
  free(value);
}

/// New York: 02:00 is skipped on 2027-03-14 and 01:00 repeats on 2026-11-01.
void main() {
  setUpAll(() {
    _useLocalZone('America/New_York');
    tz.initializeTimeZones();
  });

  tearDown(Carbon.setTestNow);

  test('the local zone of this process is New York', () {
    expect(DateTime(2026, 7).timeZoneOffset, const Duration(hours: -4));
    expect(DateTime(2026, 12).timeZoneOffset, const Duration(hours: -5));
  });

  final Map<String, Carbon Function(int, int, int, [int, int])> zones = {
    'local': (y, m, d, [h = 0, min = 0]) =>
        Carbon.fromDateTime(DateTime(y, m, d, h, min)),
    'named zone': (y, m, d, [h = 0, min = 0]) => Carbon.fromDateTime(
      tz.TZDateTime(tz.getLocation('America/New_York'), y, m, d, h, min),
    ),
  };

  zones.forEach((String zone, at) {
    group('Carbon in a $zone with clock changes', () {
      test('addDays() names each date once in autumn', () {
        expect(
          [
            for (var i = 0; i < 4; i++)
              at(2026, 10, 31).addDays(i).toDateTimeString(),
          ],
          [
            '2026-10-31 00:00:00',
            '2026-11-01 00:00:00',
            '2026-11-02 00:00:00',
            '2026-11-03 00:00:00',
          ],
        );
      });

      test('subDays() names each date once in spring', () {
        expect(
          [
            for (var i = 0; i < 4; i++)
              at(2027, 3, 16).subDays(i).toDateTimeString(),
          ],
          [
            '2027-03-16 00:00:00',
            '2027-03-15 00:00:00',
            '2027-03-14 00:00:00',
            '2027-03-13 00:00:00',
          ],
        );
      });

      test('addWeeks() and subWeeks() keep the time of day', () {
        expect(
          at(2026, 10, 28, 9, 15).addWeeks(1).toDateTimeString(),
          '2026-11-04 09:15:00',
        );
        expect(
          at(2027, 3, 17, 9, 15).subWeek().toDateTimeString(),
          '2027-03-10 09:15:00',
        );
      });

      test('a step lands on the real instant', () {
        // Midnight on 2 November is 05:00 UTC, five hours behind.
        expect(
          at(2026, 10, 31).addDays(2).millisecondsSinceEpoch,
          DateTime.utc(2026, 11, 2, 5).millisecondsSinceEpoch,
        );
      });

      test('a time the change skips moves an hour later', () {
        final Carbon skipped = at(2027, 3, 13, 2, 30).addDay();

        expect(skipped.toDateTimeString(), '2027-03-14 03:30:00');
        expect(
          at(2027, 3, 13, 2, 30).addDays(2).toDateTimeString(),
          '2027-03-15 02:30:00',
        );
      });

      test('a time that happens twice is the first of the two', () {
        expect(
          at(2026, 10, 31, 1, 30).addDay().millisecondsSinceEpoch,
          DateTime.utc(2026, 11, 1, 5, 30).millisecondsSinceEpoch,
        );
        expect(
          at(2026, 11, 2, 1, 30).subDay().millisecondsSinceEpoch,
          DateTime.utc(2026, 11, 1, 5, 30).millisecondsSinceEpoch,
        );
      });

      test('add() and no step at all keep the second of the two', () {
        final Carbon second = at(
          2026,
          10,
          31,
          1,
          30,
        ).add(const Duration(hours: 25));
        final int instant = DateTime.utc(
          2026,
          11,
          1,
          6,
          30,
        ).millisecondsSinceEpoch;

        expect(second.millisecondsSinceEpoch, instant);
        expect(second.addDays(0).millisecondsSinceEpoch, instant);
        expect(second.subWeeks(0).millisecondsSinceEpoch, instant);
        expect(
          second.add(const Duration(hours: 1)).toDateTimeString(),
          '2026-11-01 02:30:00',
        );
        expect(
          second.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
          DateTime.utc(2026, 11, 1, 5, 30).millisecondsSinceEpoch,
        );
      });

      test('add() is an exact amount of time', () {
        expect(
          at(2026, 10, 31).add(const Duration(days: 2)).toDateTimeString(),
          '2026-11-01 23:00:00',
        );
      });

      test('diffInDays() counts the days addDays() takes', () {
        for (final Carbon from in [at(2026, 10, 30), at(2027, 3, 12)]) {
          for (var i = 0; i < 5; i++) {
            expect(from.addDays(i).diffInDays(from), i);
            expect(from.diffInDays(from.addDays(i)), -i);
          }
        }
        // 23 hours and 59 minutes on the clock is not a day yet.
        expect(at(2026, 11, 1, 23, 59).diffInDays(at(2026, 11, 1)), 0);
      });

      test('a whole number of days reads as that many days', () {
        final Carbon monday = at(2027, 3, 15);

        expect(at(2027, 3, 14).diffForHumans(monday), 'a day ago');
        expect(at(2027, 3, 13).diffForHumans(monday), '2 days ago');
        expect(at(2027, 3, 13).shortDiffForHumans(monday), '2d ago');
        expect(at(2027, 3, 14).diffForHumans(at(2027, 3, 13)), 'in a day');
        // On the day of the change itself: 23 hours on 14 March.
        expect(at(2027, 3, 14).shortDiffForHumans(monday), '1d ago');
      });

      test('less than a day reads as the time that passed', () {
        // Five minutes across the skipped hour.
        expect(
          at(2027, 3, 14, 1, 58).diffForHumans(at(2027, 3, 14, 3, 3)),
          '5 minutes ago',
        );
        expect(
          at(2027, 3, 14, 1, 58).shortDiffForHumans(at(2027, 3, 14, 3, 3)),
          '5m ago',
        );
      });
    });
  });

  group('Carbon in a local zone with clock changes', () {
    test('startOfWeek() and endOfWeek() stay in the week', () async {
      await Jiffy.setLocale('en_us');

      // The week of Sunday 14 March, whose Sunday has 23 hours.
      final Carbon tuesday = Carbon.fromDateTime(DateTime(2027, 3, 16));
      expect(tuesday.startOfWeek().toDateTimeString(), '2027-03-14 00:00:00');

      // The week of Sunday 1 November, whose Sunday has 25 hours.
      final Carbon sunday = Carbon.fromDateTime(DateTime(2026, 11, 1, 0, 30));
      expect(sunday.endOfWeek().toDateTimeString(), '2026-11-07 23:59:59');
    });

    test('a comparison by week stays in the week', () async {
      await Jiffy.setLocale('en_us');

      final Carbon tuesday = Carbon.fromDateTime(DateTime(2027, 3, 16));
      final Carbon saturday = Carbon.fromDateTime(DateTime(2027, 3, 13, 12));

      expect(tuesday.isSame(saturday, Unit.week), isFalse);
      expect(tuesday.isSameOrBefore(saturday, Unit.week), isFalse);
      expect(
        tuesday.isBetween(
          saturday,
          Carbon.fromDateTime(DateTime(2027, 3, 21)),
          Unit.week,
        ),
        isTrue,
      );
    });

    test('isYesterday() and isTomorrow() hold all day long', () {
      Carbon at(int day, int hour, int minute) =>
          Carbon.fromDateTime(DateTime(2026, 11, day, hour, minute));

      Carbon.setTestNow(at(1, 0, 30));
      expect(at(2, 0, 0).isTomorrow(), isTrue);
      expect(at(2, 23, 59).isTomorrow(), isTrue);
      expect(at(3, 0, 0).isTomorrow(), isFalse);

      Carbon.setTestNow(at(1, 23, 30));
      expect(Carbon.fromDateTime(DateTime(2026, 10, 31)).isYesterday(), isTrue);
      expect(at(1, 12, 0).isYesterday(), isFalse);
    });

    test('addMonths() keeps the time of day and the last day of the month', () {
      expect(
        Carbon.fromDateTime(DateTime(2026, 10, 31))
            .addMonths(1)
            .toDateTimeString(),
        '2026-11-30 00:00:00',
      );
    });

    test('a named zone that is not the local one keeps its own clock', () {
      // Berlin turns back on 25 October, a week before New York.
      final Carbon berlin = Carbon.fromDateTime(DateTime.utc(2026, 10, 24, 7))
          .setTimezone('Europe/Berlin');
      final Carbon later = berlin.addDays(1);

      expect(later.toDateTimeString(), '2026-10-25 09:00:00');
      expect(
        later.millisecondsSinceEpoch,
        DateTime.utc(2026, 10, 25, 8).millisecondsSinceEpoch,
      );
      expect(later.diffInDays(berlin), 1);
    });

    test('a UTC instance has no clock changes', () {
      final Carbon day = Carbon.fromDateTime(DateTime.utc(2026, 10, 31, 1, 30));

      expect(
        day.addDays(2).toIso8601String(),
        DateTime.utc(2026, 11, 2, 1, 30).toIso8601String(),
      );
      expect(day.addDays(2).diffInDays(day), 2);
    });

    test('diffInDays() counts in the zone of the instance it is asked of', () {
      final Carbon local = Carbon.fromDateTime(DateTime(2027, 3, 15));
      final Carbon utc = Carbon.fromDateTime(DateTime(2027, 3, 13).toUtc());

      expect(local.diffInDays(utc), 2);
      // 47 hours by the UTC clock.
      expect(utc.diffInDays(local), -1);
    });
  });
}
