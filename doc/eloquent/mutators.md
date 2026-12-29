# Eloquent: Mutators

Accessors, mutators, and attribute casts let you transform Eloquent model values automatically as they are read from or written to the database, without changing the calling code.

- [Introduction](#introduction)
- [Accessors](#accessors)
- [Mutators](#mutators)
- [Attribute Casting](#attribute-casting)
- [Date Casting](#date-casting)
- [Dates With Their Instant (`UtcDateTimeCast`)](#utc-datetime-cast)
- [Calendar Days (`date`)](#date-cast)
- [JSON Casting](#json-casting)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

Accessors and mutators allow you to transform Eloquent attribute values when you retrieve or set them on model instances. For example, you may want to lower-case an email address as it is set and format a phone number as it is read.

<a name="accessors"></a>
## Accessors

Accessors transform attribute values when you retrieve them. Define typed getter methods in your model:

```dart
class User extends Model {
  // Raw attribute access
  String? get rawName => getAttribute('name') as String?;
  
  // Accessor with transformation
  String get fullName {
    final firstName = getAttribute('first_name') as String? ?? '';
    final lastName = getAttribute('last_name') as String? ?? '';
    return '$firstName $lastName'.trim();
  }
  
  // Accessor with formatting
  String get formattedPhone {
    final phone = getAttribute('phone') as String?;
    if (phone == null) return '';
    return '+1 (${phone.substring(0, 3)}) ${phone.substring(3, 6)}-${phone.substring(6)}';
  }
}
```

### Using Accessors

```dart
final user = await User.find(1);

print(user?.fullName);        // "John Doe"
print(user?.formattedPhone);  // "+1 (555) 123-4567"
```

<a name="mutators"></a>
## Mutators

Mutators transform attribute values when you set them. Define setter methods:

```dart
class User extends Model {
  // Raw setter
  set name(String? value) => setAttribute('name', value);
  
  // Mutator with transformation
  set email(String? value) =>
      setAttribute('email', value?.toLowerCase().trim());
  
  // Mutator with hashing (example)
  set password(String? value) =>
      setAttribute('password', value != null ? hashPassword(value) : null);
}
```

### Using Mutators

```dart
final user = User();

user.email = '  JOHN@EXAMPLE.COM  ';
print(user.getAttribute('email')); // "john@example.com"

user.password = 'secret123';
// Stored as hashed value
```

<a name="attribute-casting"></a>
## Attribute Casting

The `casts` property provides automatic type conversion for attributes:

```dart
class Task extends Model {
  @override
  Map<String, String> get casts => const {
    'is_completed': 'bool',
    'priority': 'int',
    'progress': 'double',
    'due_date': 'datetime',
    'settings': 'json',
  };
  
  // Typed accessors use the cast values
  bool get isCompleted => getAttribute('is_completed') as bool? ?? false;
  int get priority => getAttribute('priority') as int? ?? 0;
  double get progress => getAttribute('progress') as double? ?? 0.0;
  Carbon? get dueDate => getAttribute('due_date') as Carbon?;
  Map<String, dynamic>? get settings =>
      getAttribute('settings') as Map<String, dynamic>?;
}
```

### Available Cast Types

| Cast | Returns |
|:---|:---|
| `bool` | `bool` |
| `int` | `int` |
| `double` | `double` |
| `datetime` | `Carbon` in the device's zone, [stored in UTC](#utc-datetime-cast) |
| `date` | `Carbon` at local midnight, [stored as `yyyy-MM-dd`](#date-cast) |
| `json` | `Map` or `List` |
| `UtcDateTimeCast()` | `Carbon` in the device's zone, [stored in UTC](#utc-datetime-cast) |

### Custom Casts (`CastsAttributes`)

For domain types like enums or value objects, implement `CastsAttributes<T>` and register the instance in `casts`:

```dart
enum MonitorStatus { active, paused, failed }

class Monitor extends Model {
  @override
  Map<String, dynamic> get casts => const {
    'status': EnumCast(MonitorStatus.values),         // enum round-trip
    'statuses': ListCast(EnumCast(MonitorStatus.values)), // list of enums
    'created_at': 'datetime',                         // built-ins still work
  };

  MonitorStatus? get status => getAttribute('status') as MonitorStatus?;
  set status(MonitorStatus? value) => setAttribute('status', value);
}
```

Three casts ship with Magic:

- **`EnumCast<T extends Enum>(values, {strict = false})`**: resolves a raw name to its enum value. Set `strict: true` to throw `ArgumentError` on unknown names instead of returning `null`.
- **`ListCast<T>(inner)`**: applies `inner` to every list element. Stored as a JSON-encoded string.
- **`UtcDateTimeCast()`**: stores a date and time in UTC and answers local time. See [Dates With Their Instant](#utc-datetime-cast).

Roll your own by implementing `CastsAttributes<T>`:

```dart
class MoneyCast implements CastsAttributes<Money> {
  const MoneyCast();

  @override
  Money? get(Model model, String key, Object? raw) =>
      raw == null ? null : Money.fromCents(raw as int);

  @override
  Object? set(Model model, String key, Object? value) =>
      value is Money ? value.cents : value;
}
```

`toMap()` answers what `get` answers, so the enum itself. `toJson()` and the body `save()` sends hold the same values, except for one JSON cannot hold: that goes out in its stored form, so an enum as its name and a list of enums as a list of names. A name the enum does not know reads as `null` in `toMap()` but stays in both, so saving the model does not erase it.

<a name="date-casting"></a>
## Date Casting

Date attributes are automatically converted to Carbon instances:

```dart
class Event extends Model {
  @override
  Map<String, String> get casts => const {
    'starts_at': 'datetime',
    'ends_at': 'datetime',
    'published_at': 'datetime',
  };
  
  Carbon? get startsAt => getAttribute('starts_at') as Carbon?;
  Carbon? get endsAt => getAttribute('ends_at') as Carbon?;
  Carbon? get publishedAt => getAttribute('published_at') as Carbon?;
  
  // Duration helper
  int? get durationInMinutes {
    if (startsAt == null || endsAt == null) return null;
    return endsAt!.diffInMinutes(startsAt!);
  }
  
  // Check if event is happening now
  bool get isHappeningNow {
    final now = Carbon.now();
    return startsAt?.isBefore(now) == true &&
           endsAt?.isAfter(now) == true;
  }
}
```

### Working with Dates

```dart
final event = await Event.find(1);

// Format dates
print(event?.startsAt?.format('MMMM d, yyyy'));  // "January 15, 2024"

// Human readable
print(event?.startsAt?.diffForHumans());  // "in 2 days"

// Comparison
if (event?.startsAt?.isFuture() == true) {
  print('Upcoming event');
}
```

<a name="utc-datetime-cast"></a>
## Dates With Their Instant (`UtcDateTimeCast`)

The `datetime` cast is `UtcDateTimeCast` by name: a moment is stored as UTC text with milliseconds, and read as a `Carbon` in the device's zone.

```dart
class Note extends Model {
  @override
  String get table => 'notes';

  @override
  String get resource => 'notes';

  @override
  Map<String, dynamic> get casts => const {
    'written_at': 'datetime', // the same as UtcDateTimeCast()
    'due_on': 'date',
  };

  Carbon? get writtenAt => get<Carbon>('written_at');
}

final note = Note()..setAttribute('written_at', Carbon.now());

note.attributes['written_at'];  // "2026-01-01T10:00:00.123Z"
note.toMap()['written_at'];     // the same text, in the request body and the local row
note.writtenAt;                 // 11:00:00.123 on a device one hour ahead of UTC
```

It takes a `Carbon`, a `DateTime` or a text that `Carbon.parse` reads, and drops microseconds. A text without a zone is local time. A text it cannot read throws. For any other value the two differ: `'datetime'` keeps it as it is, and `UtcDateTimeCast()` throws an `ArgumentError`, because a number does not say whether it counts seconds or milliseconds. Writing back the time that was read keeps the text already there, so the model stays clean.

A `HasTimestamps` model writes `created_at` and `updated_at` in the same form with or without a cast.

**In a query.** The query builder of [`magic_local_storage`](https://anilcancakir.com/magic/docs/local_storage/basics/queries) does not know a model's casts, and binds a local `Carbon` as local text without a zone, so the comparison answers the wrong rows. Pass the stored form to `where()`:

```dart
UtcDateTimeCast.textOf(Carbon.now().subDays(7)); // "2025-12-25T10:00:00.123Z"
```

A cast of your own that answers a `Carbon` is written by `toMap()` as a bare reading, `yyyy-MM-ddTHH:mm:ss`. Extend `UtcDateTimeCast` to keep the zone. A subclass changes how a value is read, not how `toMap()` writes it: that is always UTC with milliseconds, whatever its `set` returns.

Inside a `ListCast`, `toMap()` answers the `Carbon`s themselves, while `toJson()` and `save()` write each one as UTC text.

Server rules and the rows an app stored under 1.x are in the [Upgrade Guide](../getting-started/upgrade.md#datetime).

<a name="date-cast"></a>
## Calendar Days (`date`)

A birthday or a due day has no zone, so the `date` cast stores `yyyy-MM-dd` and converts nothing:

```dart
final person = Person()..setAttribute('born_on', DateTime(1994, 3, 14));

person.attributes['born_on']; // "1994-03-14", in every zone
person.get<Carbon>('born_on'); // 14 March 1994 at local midnight
```

A `Carbon` or `DateTime` gives the day its own clock shows, and a text gives the day it is written with: a time or zone after it is ignored. A text that does not start with `yyyy-MM-dd` throws a `FormatException`, and any other value an `ArgumentError`. In a query, compare with `moment.toDateString()`.

<a name="json-casting"></a>
## JSON Casting

JSON attributes are serialised/deserialised automatically:

```dart
class Monitor extends Model {
  @override
  Map<String, String> get casts => const {
    'settings': 'json',
    'tags': 'json',
  };
  
  // Access as Map
  Map<String, dynamic> get settings =>
      (getAttribute('settings') as Map<String, dynamic>?) ?? {};
  
  // Access as List
  List<String> get tags =>
      (getAttribute('tags') as List?)?.cast<String>() ?? [];
  
  // Setters
  set settings(Map<String, dynamic> value) =>
      setAttribute('settings', value);
  
  set tags(List<String> value) =>
      setAttribute('tags', value);
}
```

### Using JSON Attributes

```dart
final monitor = Monitor();

// Set complex data
monitor.settings = {
  'timeout': 30,
  'retries': 3,
  'headers': {'Authorization': 'Bearer token'},
};

monitor.tags = ['production', 'critical', 'api'];

await monitor.save();

// Retrieve
print(monitor.settings['timeout']);  // 30
print(monitor.tags.first);           // "production"
```

> [!TIP]
> Always define typed getters for your attributes to get IDE autocompletion and type safety throughout your application.

<a name="related-documentation"></a>
## Related Documentation

- [Getting Started](./getting-started.md)
- [Serialization](./serialization.md)
- [Carbon](../digging-deeper/carbon.md)
