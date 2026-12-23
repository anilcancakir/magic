import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

enum MonitorStatus { active, paused, failed }

enum Tag { urgent, review, blocked }

class _UpperCaseCast implements CastsAttributes<String> {
  const _UpperCaseCast();

  @override
  String? get(Model model, String key, Object? raw) {
    if (raw == null) return null;
    return raw.toString().toUpperCase();
  }

  @override
  Object? set(Model model, String key, Object? value) {
    if (value is String) return value.toLowerCase();
    return value;
  }
}

class Monitor extends Model {
  @override
  String get table => 'monitors';

  @override
  String get resource => 'monitors';

  @override
  List<String> get fillable => ['status', 'tags', 'name'];

  @override
  Map<String, dynamic> get casts => {
    'status': EnumCast(MonitorStatus.values),
    'tags': ListCast(EnumCast(Tag.values)),
    'name': const _UpperCaseCast(),
  };

  MonitorStatus? get status => getAttribute('status') as MonitorStatus?;
  set status(MonitorStatus? value) => setAttribute('status', value);

  List<Tag>? get tags => getAttribute('tags') as List<Tag>?;
  set tags(List<Tag>? value) => setAttribute('tags', value);
}

class StrictMonitor extends Model {
  @override
  String get table => 'strict_monitors';

  @override
  String get resource => 'strict_monitors';

  @override
  Map<String, dynamic> get casts => {
    'status': EnumCast(MonitorStatus.values, strict: true),
  };
}

void main() {
  group('EnumCast', () {
    test('round-trips between enum and name', () {
      final monitor = Monitor();
      monitor.status = MonitorStatus.active;

      expect(monitor.status, MonitorStatus.active);
      expect(monitor.attributes['status'], 'active');
    });

    test('reads a raw name from storage as enum', () {
      final monitor = Monitor();
      monitor.setRawAttributes({'status': 'paused'});

      expect(monitor.status, MonitorStatus.paused);
    });

    test('returns null for unknown value by default', () {
      final monitor = Monitor();
      monitor.setRawAttributes({'status': 'archived'});

      expect(monitor.status, isNull);
    });

    test('throws on unknown value when strict', () {
      final monitor = StrictMonitor();
      monitor.setRawAttributes({'status': 'archived'});

      expect(() => monitor.getAttribute('status'), throwsArgumentError);
    });

    test('null raw returns null', () {
      final monitor = Monitor();
      expect(monitor.status, isNull);
    });

    test('raw string passes through set() unchanged', () {
      final monitor = Monitor();
      monitor.setAttribute('status', 'failed');

      expect(monitor.attributes['status'], 'failed');
      expect(monitor.status, MonitorStatus.failed);
    });
  });

  group('ListCast', () {
    test('round-trips a list of enums via JSON', () {
      final monitor = Monitor();
      monitor.tags = [Tag.urgent, Tag.review];

      expect(monitor.attributes['tags'], '["urgent","review"]');
      expect(monitor.tags, [Tag.urgent, Tag.review]);
    });

    test('reads a JSON string from storage', () {
      final monitor = Monitor();
      monitor.setRawAttributes({'tags': '["blocked","urgent"]'});

      expect(monitor.tags, [Tag.blocked, Tag.urgent]);
    });

    test('reads a raw list from storage', () {
      final monitor = Monitor();
      monitor.setRawAttributes({
        'tags': ['review', 'blocked'],
      });

      expect(monitor.tags, [Tag.review, Tag.blocked]);
    });

    test('skips unknown values silently', () {
      final monitor = Monitor();
      monitor.setRawAttributes({
        'tags': ['urgent', 'unknown', 'review'],
      });

      expect(monitor.tags, [Tag.urgent, Tag.review]);
    });

    test('null list returns null', () {
      final monitor = Monitor();
      expect(monitor.tags, isNull);
    });
  });

  group('Custom CastsAttributes', () {
    test('routes through custom get/set', () {
      final monitor = Monitor();
      monitor.setAttribute('name', 'Sentry');

      // set() lowercased, get() uppercased.
      expect(monitor.attributes['name'], 'sentry');
      expect(monitor.getAttribute('name'), 'SENTRY');
    });
  });

  group('toMap() gives the stored form of', () {
    test('an enum, a list of enums and a value of the app', () {
      final monitor = Monitor()
        ..status = MonitorStatus.active
        ..tags = [Tag.urgent, Tag.review]
        ..setAttribute('name', 'API');

      final expected = {
        'status': 'active',
        'tags': '["urgent","review"]',
        'name': 'api',
      };
      expect(monitor.toMap(), expected);
      expect(jsonDecode(monitor.toJson()), expected);
      expect(monitor.toString(), contains('"status":"active"'));
    });

    test('a list as the API sent it, and null', () {
      final monitor = Monitor()
        ..setRawAttributes({
          'status': null,
          'tags': ['urgent', 'blocked'],
        });

      expect(monitor.toMap(), {
        'status': null,
        'tags': ['urgent', 'blocked'],
      });
    });

    test('a name the enum does not know, so a save does not erase it', () {
      final monitor = Monitor()
        ..setRawAttributes({'status': 'archived', 'tags': '["urgent","new"]'});

      expect(monitor.status, isNull);
      expect(monitor.toMap(), {
        'status': 'archived',
        'tags': '["urgent","new"]',
      });
    });

    test('a list of dates', () {
      final model = _DatedModel()
        ..setAttribute('seen_at', [DateTime.utc(2026, 1, 1, 10)]);

      expect(jsonDecode(model.toJson()), {
        'seen_at': '["2026-01-01T10:00:00.000Z"]',
      });
    });

    test('a hidden attribute not at all', () {
      final monitor = Monitor()..status = MonitorStatus.active;

      expect(monitor.makeHidden(['status']).toMap(), isEmpty);
    });
  });

  test('a strict enum still refuses an unknown name in toMap()', () {
    final monitor = StrictMonitor()..setRawAttributes({'status': 'archived'});

    expect(monitor.toMap, throwsArgumentError);
  });

  test('save() sends the stored form', () async {
    final fake = Http.fake({
      'saved_monitors*': Http.response({
        'data': {'id': 1},
      }, 201),
    });
    addTearDown(Http.unfake);
    final monitor = _SavedMonitor()
      ..setAttribute('status', MonitorStatus.paused);

    expect(await monitor.save(), isTrue);

    expect(fake.recorded.single.$1.data, {'status': 'paused'});
  });

  group('Backwards compatibility', () {
    test('string-based casts keep working', () {
      final legacy = _LegacyModel();
      legacy.setAttribute('flag', true);
      expect(legacy.getAttribute('flag'), true);

      legacy.setRawAttributes({'count': '42'});
      expect(legacy.getAttribute('count'), 42);
    });
  });
}

class _DatedModel extends Model {
  @override
  String get table => 'dated';

  @override
  String get resource => 'dated';

  @override
  Map<String, dynamic> get casts => const {
    'seen_at': ListCast(UtcDateTimeCast()),
  };
}

class _SavedMonitor extends Model with InteractsWithPersistence {
  @override
  String get table => 'saved_monitors';

  @override
  String get resource => 'saved_monitors';

  @override
  Map<String, dynamic> get casts => const {
    'status': EnumCast(MonitorStatus.values),
  };
}

class _LegacyModel extends Model {
  @override
  String get table => 'legacy';

  @override
  String get resource => 'legacy';

  @override
  Map<String, dynamic> get casts => {'flag': 'bool', 'count': 'int'};
}
