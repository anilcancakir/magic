@TestOn('mac-os || linux')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:timezone/data/latest.dart' as tz;

import '../../support/local_zone.dart';

class _Person extends Model with HasTimestamps, InteractsWithPersistence {
  @override
  String get table => 'people';

  @override
  String get resource => 'people';

  @override
  List<String> get fillable => ['seen_at', 'born_on', 'alarm_at'];

  @override
  Map<String, dynamic> get casts => const {
    'seen_at': 'datetime',
    'born_on': 'date',
  };

  Carbon? get seenAt => get<Carbon>('seen_at');

  Carbon? get bornOn => get<Carbon>('born_on');
}

/// A model that declares the cast on a timestamp column.
class _Stamped extends Model with HasTimestamps {
  @override
  String get table => 'stamped';

  @override
  String get resource => 'stamped';

  @override
  Map<String, dynamic> get casts => const {'updated_at': 'datetime'};
}

void main() {
  setUpAll(tz.initializeTimeZones);

  setUp(() {
    useLocalZone('Europe/Istanbul');
    MagicApp.reset();
    Magic.flush();
  });

  tearDown(() {
    Http.unfake();
    Carbon.setTestNow();
  });

  _Person row(Map<String, dynamic> attributes) => _Person()
    ..setRawAttributes(attributes, sync: true)
    ..exists = true;

  final DateTime instant = DateTime.utc(2026, 1, 1, 10, 0, 0, 123);
  const String stored = '2026-01-01T10:00:00.123Z';

  group('the datetime cast', () {
    final Map<String, Object Function()> values = {
      'a UTC DateTime': () => instant,
      'a local DateTime': () => instant.toLocal(),
      'a Carbon in another zone': () =>
          Carbon.fromDateTime(instant).setTimezone('Asia/Tokyo'),
      'a text with an offset': () => '2026-01-01T15:30:00.123+05:30',
    };

    values.forEach((String name, Object Function() value) {
      test('keeps the instant and milliseconds of $name', () {
        final _Person person = _Person()..setAttribute('seen_at', value());

        expect(person.attributes['seen_at'], stored);
        expect(person.toMap()['seen_at'], stored);
        expect(
          person.seenAt!.millisecondsSinceEpoch,
          instant.millisecondsSinceEpoch,
        );
      });
    });

    test('shows the hour of the device', () {
      for (final String text in [stored, '2026-01-01T13:00:00.123']) {
        final Carbon read = row({'seen_at': text}).seenAt!;

        expect(read.hour, 13);
        expect(read.toDateTime.isUtc, isFalse);
      }
    });

    test('reads an old text without a zone as local time', () {
      final _Person person = row({'seen_at': '2026-01-01T13:00:00'});

      expect(person.toMap()['seen_at'], '2026-01-01T10:00:00.000Z');
    });

    test('leaves a value that is no date as it was', () {
      final _Person person = _Person()..setAttribute('seen_at', 1767261600);

      expect(person.attributes['seen_at'], 1767261600);
      expect(person.getAttribute('seen_at'), 1767261600);
      expect(person.toMap()['seen_at'], 1767261600);
    });

    test('leaves a field without a cast as it was', () {
      final _Person person = _Person()
        ..setAttribute('alarm_at', instant.toLocal());

      expect(person.attributes['alarm_at'], '2026-01-01T13:00:00');
    });
  });

  group('the date cast', () {
    for (final String zone in ['Europe/Istanbul', 'America/New_York']) {
      group('in $zone', () {
        setUp(() => useLocalZone(zone));

        test('the zone is the one asked for', () {
          expect(
            DateTime(1994, 3, 14).timeZoneOffset.isNegative,
            zone.startsWith('America'),
          );
        });

        // Built inside the test: a local DateTime reads its fields in the zone
        // the process has at that moment.
        final Map<String, Object Function()> birthdays = {
          'a local DateTime': () => DateTime(1994, 3, 14),
          'a late local DateTime': () => DateTime(1994, 3, 14, 23, 30),
          'a UTC DateTime': () => DateTime.utc(1994, 3, 14),
          'a Carbon': () => Carbon.create(year: 1994, month: 3, day: 14),
          'a text': () => '1994-03-14',
          'the text of a server': () => '1994-03-14T00:00:00.000000Z',
        };

        birthdays.forEach((String name, Object Function() value) {
          test('keeps the day of $name', () {
            final _Person person = _Person()..setAttribute('born_on', value());

            expect(person.attributes['born_on'], '1994-03-14');
            expect(person.toMap()['born_on'], '1994-03-14');
            expect(person.bornOn!.format('yyyy-MM-dd'), '1994-03-14');
          });
        });

        test('reads a stored text on its own day', () {
          for (final String text in [
            '1994-03-14',
            '1994-03-14T00:00:00',
            '1994-03-14T00:00:00.000000Z',
          ]) {
            final _Person person = row({'born_on': text});

            expect(person.bornOn!.day, 14);
            expect(person.toMap()['born_on'], '1994-03-14');

            person.setAttribute('born_on', person.bornOn);
            expect(person.isDirty(), isFalse);
          }
        });
      });
    }

    test('stays null', () {
      final _Person person = _Person()..setAttribute('born_on', null);

      expect(person.bornOn, isNull);
      expect(person.toMap()['born_on'], isNull);
    });

    test('refuses what names no day, and names the column', () {
      for (final Object value in [
        '',
        'soon',
        '14.03.1994',
        '2026-02-31',
        '0000-00-00',
        763603200,
      ]) {
        expect(
          () => _Person().setAttribute('born_on', value),
          throwsA(anyOf(isA<ArgumentError>(), isA<FormatException>())),
        );
      }
    });
  });

  group('timestamps', () {
    test('are written with their zone and read in the device zone', () {
      Carbon.setTestNow(Carbon.fromDateTime(instant.toLocal()));
      final _Person person = _Person()..updateTimestamps();

      expect(person.attributes['created_at'], stored);
      expect(person.attributes['updated_at'], stored);
      expect(person.createdAt!.hour, 13);
      expect(person.updatedAt!.hour, 13);
      expect(person.freshTimestampString(), stored);
    });

    test('touch() writes the zone', () {
      Carbon.setTestNow(Carbon.fromDateTime(instant.toLocal()));
      final _Person person = _Person()..touch();

      expect(person.attributes['updated_at'], stored);
    });

    test('set by hand name one instant too', () {
      final _Person person = _Person()..createdAt = instant.toLocal();
      person.setAttribute('updated_at', Carbon.fromDateTime(instant));

      expect(person.attributes['created_at'], stored);
      expect(person.attributes['updated_at'], stored);
    });

    test('written back as read leave an old row clean', () {
      final _Person person = row({'updated_at': '2026-01-01T13:00:00'});

      person.updatedAt = person.updatedAt;

      expect(person.isDirty(), isFalse);
    });

    test('go through a declared cast', () {
      Carbon.setTestNow(Carbon.fromDateTime(instant.toLocal()));
      final _Stamped stamped = _Stamped()..updateTimestamps();

      expect(stamped.attributes['updated_at'], stored);
    });

    test('of a server or an old row read in the device zone', () {
      expect(row({'created_at': stored}).createdAt!.hour, 13);
      expect(row({'created_at': '2026-01-01T13:00:00'}).createdAt!.hour, 13);
    });
  });

  test('a row read and saved untouched is not dirty', () async {
    Http.fake({
      'people*': Http.response({'data': <String, dynamic>{}}),
    });
    Carbon.setTestNow(Carbon.fromDateTime(instant.toLocal()));
    final _Person person = row({
      'id': 1,
      'seen_at': '2026-01-01T13:00:00',
      'born_on': '1994-03-14T00:00:00.000000Z',
    });

    expect(person.isDirty(), isFalse);
    person.setAttribute('seen_at', person.seenAt);
    person.setAttribute('born_on', person.bornOn);
    expect(person.getDirty(), isEmpty);

    expect(await person.save(), isTrue);
    expect(person.isDirty(), isFalse);
  });
}
