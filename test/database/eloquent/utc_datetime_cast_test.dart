@TestOn('mac-os || linux')
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:timezone/data/latest.dart' as tz;

import '../../support/local_zone.dart';

/// One column with the class, beside one with the cast by name.
class _Note extends Model with HasTimestamps, InteractsWithPersistence {
  @override
  String get table => 'notes';

  @override
  String get resource => 'notes';

  @override
  bool get useLocal => true;

  @override
  Map<String, dynamic> get casts => const {
    'written_at': UtcDateTimeCast(),
    'updated_at': UtcDateTimeCast(),
    'due_at': 'datetime',
  };

  Carbon? get writtenAt => get<Carbon>('written_at');
}

/// A cast written by an app, as it could be before this one shipped.
class _OwnCast implements CastsAttributes<Carbon> {
  const _OwnCast();

  @override
  Carbon? get(Model model, String key, Object? raw) =>
      raw is String ? Carbon.parse(raw) : null;

  @override
  Object? set(Model model, String key, Object? value) =>
      value is DateTime ? value.toUtc().toIso8601String() : value;
}

class _Meeting extends Model {
  @override
  String get table => 'meetings';

  @override
  String get resource => 'meetings';

  @override
  Map<String, dynamic> get casts => const {'starts_at': _OwnCast()};
}

/// Keeps the rows it is given.
class _MemoryStore implements LocalModelStore {
  final Map<dynamic, Map<String, dynamic>> rows = {};

  @override
  Future<Map<String, dynamic>?> find(String table, String key, dynamic id) =>
      Future.value(rows[id]);

  @override
  Future<List<Map<String, dynamic>>> all(String table) =>
      Future.value(rows.values.toList());

  @override
  Future<dynamic> insert(String table, Map<String, dynamic> data) async {
    rows[data['id']] = data;

    return data['id'];
  }

  @override
  Future<void> update(
    String table,
    String key,
    dynamic id,
    Map<String, dynamic> data,
  ) async => rows[id] = data;

  @override
  Future<void> delete(String table, String key, dynamic id) async =>
      rows.remove(id);

  @override
  Future<void> upsert(
    String table,
    String key,
    dynamic id,
    Map<String, dynamic> data,
  ) async => rows[id] = data;
}

void main() {
  late _MemoryStore store;

  setUpAll(() {
    useLocalZone('Europe/Berlin');
    tz.initializeTimeZones();
  });

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    store = _MemoryStore();
    MagicApp.instance.singleton('local_model_store', () => store);
  });

  tearDown(() {
    Http.unfake();
    Carbon.setTestNow();
  });

  _Note row(Map<String, dynamic> attributes) =>
      _Note()..setRawAttributes(attributes, sync: true);

  final DateTime instant = DateTime.utc(2026, 1, 1, 10, 0, 0, 123);
  const String stored = '2026-01-01T10:00:00.123Z';

  test('the local zone of this process is Berlin', () {
    expect(DateTime(2026).timeZoneOffset, const Duration(hours: 1));
  });

  group('writing', () {
    final Map<String, Object> values = {
      'a UTC DateTime': instant,
      'a local DateTime': instant.toLocal(),
      'a Carbon': Carbon.fromDateTime(instant.toLocal()),
      'microseconds': instant.add(const Duration(microseconds: 456)),
    };

    values.forEach((String name, Object value) {
      test('$name stores UTC with milliseconds', () {
        final _Note note = _Note()..setAttribute('written_at', value);

        expect(note.attributes['written_at'], stored);
        expect(note.toMap()['written_at'], stored);
      });
    });

    test('a Carbon in a named zone stores UTC with milliseconds', () {
      final Carbon tokyo = Carbon.fromDateTime(instant)
          .setTimezone('Asia/Tokyo');
      expect(tokyo.toIso8601String(), '2026-01-01T19:00:00.123+09:00');

      final _Note note = _Note()..setAttribute('written_at', tokyo);

      expect(note.attributes['written_at'], stored);
      expect(note.toMap()['written_at'], stored);
      expect(UtcDateTimeCast.textOf(tokyo), stored);
    });

    test('a whole second keeps three digits, so texts sort by time', () {
      final _Note note = _Note()
        ..setAttribute('written_at', DateTime.utc(2026, 1, 1, 10));

      expect(note.attributes['written_at'], '2026-01-01T10:00:00.000Z');
    });

    test('null stays null', () {
      final _Note note = row({'written_at': stored})
        ..setAttribute('written_at', null);

      expect(note.attributes['written_at'], isNull);
      expect(note.writtenAt, isNull);
      expect(note.toMap()['written_at'], isNull);
    });
  });

  test('a cast of the app that answers a Carbon is sent as before', () {
    final _Meeting meeting = _Meeting()..setAttribute('starts_at', instant);

    expect(meeting.attributes['starts_at'], stored);
    expect(meeting.toMap()['starts_at'], '2026-01-01T10:00:00');
  });

  group('reading', () {
    final Map<String, Object> values = {
      'its own text': stored,
      'an old text without a zone': '2026-01-01T11:00:00.123',
      'a text with a space': '2026-01-01 11:00:00.123',
      'an offset': '2026-01-01T15:30:00.123+05:30',
      'a DateTime': instant,
      'a Carbon': Carbon.fromDateTime(instant),
    };

    values.forEach((String name, Object value) {
      test('$name answers local time', () {
        final Carbon read = row({'written_at': value}).writtenAt!;

        expect(
          read.format('yyyy-MM-dd HH:mm:ss.SSS'),
          '2026-01-01 11:00:00.123',
        );
        expect(read.toDateTime.isUtc, isFalse);
        expect(read.millisecondsSinceEpoch, instant.millisecondsSinceEpoch);
      });
    });
  });

  group('refuses', () {
    for (final String text in ['soon', '', '1767261600', '20260101']) {
      test('the text "$text", as datetime does', () {
        final _Note note = row({'written_at': text, 'due_at': text});

        expect(() => note.writtenAt, throwsException);
        expect(() => note.getAttribute('due_at'), throwsException);
        expect(note.toMap, throwsException);
        expect(() => _Note().setAttribute('written_at', text), throwsException);
      });
    }

    for (final Object value in [1767261600, 1767261600000, 1.5, true]) {
      test('the ${value.runtimeType} $value, and names the column', () {
        final Matcher throwsNamed = throwsA(
          isA<ArgumentError>()
              .having((error) => error.name, 'name', 'written_at')
              .having((error) => error.invalidValue, 'value', value),
        );

        expect(() => row({'written_at': value}).writtenAt, throwsNamed);
        expect(row({'written_at': value}).toMap, throwsNamed);
        expect(() => _Note().setAttribute('written_at', value), throwsNamed);
      });
    }

    test('nothing when a date replaces what cannot be read', () {
      for (final Object old in [
        '',
        'soon',
        '20260101',
        '2026-1-5 10:00:00',
        1767261600,
      ]) {
        final _Note note = row({'written_at': old})
          ..setAttribute('written_at', Carbon.fromDateTime(DateTime(2026)));

        expect(note.isDirty('written_at'), isTrue);
        expect(note.toMap()['written_at'], '2025-12-31T23:00:00.000Z');
      }
    });
  });

  test('both times of a repeated hour survive a round trip', () {
    // Berlin shows 02:30 twice on 25 October 2026.
    for (final int hour in [0, 1]) {
      final DateTime moment = DateTime.utc(2026, 10, 25, hour, 30);
      final _Note first = _Note()..setAttribute('written_at', moment.toLocal());
      expect(first.writtenAt!.toTimeString(), '02:30:00');

      final _Note again = _Note()..setAttribute('written_at', first.writtenAt);

      expect(again.toMap()['written_at'], '2026-10-25T0$hour:30:00.000Z');
    }
  });

  group('an unchanged row', () {
    const Map<String, String> texts = {
      'its own text': stored,
      'an old text': '2026-01-01T11:00:00',
      'an API text with microseconds': '2026-01-01T10:00:00.123456Z',
      'an offset text': '2026-01-01T11:00:00+01:00',
    };

    texts.forEach((String name, String text) {
      test('is not dirty after writing back what it read, $name', () {
        final _Note note = row({'written_at': text});
        note.toMap();
        expect(note.isDirty(), isFalse);

        note.setAttribute('written_at', note.writtenAt);

        expect(note.isDirty(), isFalse);
        expect(note.isDirty('written_at'), isFalse);
        expect(note.getDirty(), isEmpty);
      });
    });

    test('is dirty after another time or a null', () {
      for (final Object? value in [
        instant.add(const Duration(milliseconds: 1)),
        null,
      ]) {
        final _Note note = row({'written_at': stored})
          ..setAttribute('written_at', value);

        expect(note.isDirty('written_at'), isTrue);
        expect(note.getDirty().keys, ['written_at']);
      }
    });
  });

  test('save() sends and keeps the stored text', () async {
    Carbon.setTestNow(Carbon.fromDateTime(instant.toLocal()));
    final fake = Http.fake({
      'notes*': Http.response({'data': <String, dynamic>{}}),
    });
    final _Note note = row({
      'id': 1,
      'written_at': '2026-01-01T09:00:00',
      'due_at': '2026-01-01T09:00:00Z',
    })..exists = true;

    expect(await note.save(), isTrue);

    final Map<String, dynamic> expected = {
      'id': 1,
      // The old text named 09:00 on this device.
      'written_at': '2026-01-01T08:00:00.000Z',
      // Plain `datetime` writes the same form.
      'due_at': '2026-01-01T09:00:00.000Z',
      'updated_at': stored,
    };
    expect(fake.recorded.single.$1.data, expected);
    expect(store.rows[1], expected);
    expect(jsonDecode(note.toJson()), expected);
  });

  test('a row fetched from the API is kept with its zone', () async {
    Http.fake({
      'notes*': Http.response({
        'data': {'id': 1, 'written_at': '2026-01-01T10:00:00.123456Z'},
      }),
    });

    await InteractsWithPersistence.findById<_Note>(1, _Note.new);

    expect(store.rows[1]!['written_at'], stored);
  });

  test('textOf() is the stored form, for a comparison', () {
    expect(
      UtcDateTimeCast.textOf(Carbon.fromDateTime(instant.toLocal())),
      stored,
    );
  });
}
