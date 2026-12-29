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

  test('toMap() and toArray() answer the domain values', () {
    final monitor = Monitor()
      ..status = MonitorStatus.active
      ..tags = [Tag.urgent, Tag.review]
      ..setAttribute('name', 'API');
    final expected = {
      'status': MonitorStatus.active,
      'tags': [Tag.urgent, Tag.review],
      'name': 'API',
    };

    expect(monitor.toMap(), expected);
    expect(monitor.toArray(), expected);
  });

  group('toJson() and the body of save()', () {
    /// What [model] sends, after checking that toJson() says the same.
    Future<Map<String, dynamic>> bodyOf(_Sent model) async {
      final fake = Http.fake({
        'sent*': Http.response({'data': <String, dynamic>{}}),
      });
      addTearDown(Http.unfake);
      final String json = model.toJson();

      expect(await model.save(), isTrue);
      final body = fake.recorded.single.$1.data as Map<String, dynamic>;
      expect(jsonEncode(body), json);

      return body;
    }

    test('hold an enum as its name', () async {
      final set = _Sent()..setAttribute('status', MonitorStatus.active);
      final raw = _Sent()..setRawAttributes({'status': MonitorStatus.active});
      final uncast = _Sent()
        ..setRawAttributes({
          'plain': MonitorStatus.active,
          'settings': {
            'levels': [Tag.urgent],
          },
        });

      expect(await bodyOf(set), {'status': 'active'});
      expect(await bodyOf(raw), {'status': 'active'});
      expect(await bodyOf(uncast), {
        'plain': 'active',
        'settings': {
          'levels': ['urgent'],
        },
      });
    });

    test('hold a list of enums as a list of names', () async {
      final set = _Sent()..setAttribute('tags', [Tag.urgent, Tag.review]);
      final received = _Sent()
        ..setRawAttributes({
          'tags': ['urgent', 'blocked'],
        });

      expect(await bodyOf(set), {
        'tags': ['urgent', 'review'],
      });
      expect(await bodyOf(received), {
        'tags': ['urgent', 'blocked'],
      });
    });

    test('keep a name the enum does not know', () async {
      final model = _Sent()
        ..setRawAttributes({'status': 'archived', 'tags': '["urgent","new"]'});

      expect(model.getAttribute('status'), isNull);
      expect(await bodyOf(model), {
        'status': 'archived',
        'tags': ['urgent', 'new'],
      });
    });

    test('hold the stored form of what JSON cannot hold', () async {
      final model = _Sent()
        ..setAttribute('price', const _Money(250))
        ..setAttribute('prices', [const _Money(1), const _Money(2)])
        ..setAttribute('seen_at', [DateTime.utc(2026, 1, 1, 10)]);

      expect(await bodyOf(model), {
        'price': 250,
        'prices': [1, 2],
        'seen_at': ['2026-01-01T10:00:00.000Z'],
      });
    });

    test('hold a related model that was read the same way', () async {
      final model = _Sent()
        ..setRawAttributes({
          'parent': {
            'status': 'paused',
            'tags': ['urgent', 'new'],
          },
          'children': [
            {'status': 'archived'},
          ],
        })
        ..getRelation<_Sent>('parent')
        ..getRelations<_Sent>('children');

      expect(await bodyOf(model), {
        'parent': {
          'status': 'paused',
          'tags': ['urgent', 'new'],
        },
        'children': [
          {'status': 'archived'},
        ],
      });
    });

    test('hold a related model that was assigned the same way', () async {
      _Sent related(Map<String, dynamic> map) => _Sent()..setRawAttributes(map);
      final model = _Sent()
        ..setAttribute(
          'parent',
          related({
            'status': 'archived',
            'tags': ['urgent', 'new'],
          }),
        )
        ..setAttribute('children', [
          related({'status': 'archived'}),
          related({'status': 'paused'}),
        ]);

      expect(await bodyOf(model), {
        'parent': {
          'status': 'archived',
          'tags': ['urgent', 'new'],
        },
        'children': [
          {'status': 'archived'},
          {'status': 'paused'},
        ],
      });
    });

    test('leave what could be encoded before as it was', () async {
      final model = _Sent()
        ..setAttribute('words', ['Ada', 'Grace'])
        ..setAttribute('options', {'theme': 'dark'})
        ..setAttribute('level', _Level.high)
        ..setAttribute('levels', [_Level.high])
        ..setAttribute('status', null)
        ..setAttribute('due_at', DateTime.utc(2026, 1, 1, 10))
        ..setAttribute('count', 3);

      // The very text jsonEncode(toMap()) gave before.
      expect(model.toJson(), jsonEncode(model.toMap()));
      expect(jsonDecode(jsonEncode(await bodyOf(model))), {
        'words': ['Ada', 'Grace'],
        'options': {'theme': 'dark'},
        'level': 3,
        'levels': [3],
        'status': null,
        'due_at': '2026-01-01T10:00:00.000Z',
        'count': 3,
      });
    });

    test('respect a toMap() of the app', () async {
      final model = _Trimmed()
        ..setRawAttributes({
          'status': 'active',
          'tags': '["urgent","new"]',
          'plain': 'x',
        });

      expect(await bodyOf(model), {
        'status': null,
        'tags': ['review'],
      });
    });

    test('hold no hidden attribute', () async {
      final model = _Sent()
        ..setAttribute('status', MonitorStatus.active)
        ..setAttribute('count', 1)
        ..makeHidden(['status']);

      expect(await bodyOf(model), {'count': 1});
    });
  });

  test('a strict enum still refuses an unknown name', () {
    final monitor = StrictMonitor()..setRawAttributes({'status': 'archived'});

    expect(monitor.toMap, throwsArgumentError);
    expect(monitor.toJson, throwsArgumentError);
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

/// An enum that says itself how it is encoded.
enum _Level {
  low(1),
  high(3);

  const _Level(this.rank);

  final int rank;

  int toJson() => rank;
}

class _Money {
  const _Money(this.cents);

  final int cents;
}

class _MoneyCast implements CastsAttributes<_Money> {
  const _MoneyCast();

  @override
  _Money? get(Model model, String key, Object? raw) =>
      raw is int ? _Money(raw) : null;

  @override
  Object? set(Model model, String key, Object? value) =>
      value is _Money ? value.cents : value;
}

/// Stores a map as text and answers it as a map.
class _OptionsCast implements CastsAttributes<Map<String, dynamic>> {
  const _OptionsCast();

  @override
  Map<String, dynamic>? get(Model model, String key, Object? raw) =>
      raw is String ? jsonDecode(raw) as Map<String, dynamic> : null;

  @override
  Object? set(Model model, String key, Object? value) =>
      value is Map ? jsonEncode(value) : value;
}

/// Stores a text as it is.
class _TextCast implements CastsAttributes<String> {
  const _TextCast();

  @override
  String? get(Model model, String key, Object? raw) => raw as String?;

  @override
  Object? set(Model model, String key, Object? value) => value;
}

class _Sent extends Model with InteractsWithPersistence {
  @override
  String get table => 'sent';

  @override
  String get resource => 'sent';

  @override
  Map<String, dynamic> get casts => const {
    'status': EnumCast(MonitorStatus.values),
    'tags': ListCast(EnumCast(Tag.values)),
    'words': ListCast(_TextCast()),
    'level': EnumCast(_Level.values),
    'levels': ListCast(EnumCast(_Level.values)),
    'price': _MoneyCast(),
    'prices': ListCast(_MoneyCast()),
    'options': _OptionsCast(),
    'seen_at': ListCast(UtcDateTimeCast()),
    'due_at': 'datetime',
    'settings': 'json',
  };

  @override
  Map<String, Model Function()> get relations => {
    'parent': _Sent.new,
    'children': _Sent.new,
  };
}

/// Shapes its own map, which the body has to follow.
class _Trimmed extends _Sent {
  @override
  Map<String, dynamic> toMap() => {
    ...super.toMap(),
    'status': null,
    'tags': [Tag.review],
  }..remove('plain');
}

class _LegacyModel extends Model {
  @override
  String get table => 'legacy';

  @override
  String get resource => 'legacy';

  @override
  Map<String, dynamic> get casts => {'flag': 'bool', 'count': 'int'};
}
