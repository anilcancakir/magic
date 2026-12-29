# Upgrade Guide

What an app changes to move from magic 1.x to 2.0: how to find each place, and what to do with the rows it has already stored.

- [Before You Start](#before-you-start)
- [A Datetime Keeps Its Instant](#datetime)
- [Calendar Days Take the date Cast](#date-cast)
- [Rows Already Stored](#stored-rows)
- [TextDirection Is Flutter's](#text-direction)
- [The logger Package Is Gone](#logger)
- [The CLI Provider and Tinker Moved](#cli-entries)
- [Removed Members](#removed-members)
- [Related Documentation](#related-documentation)

<a name="before-you-start"></a>
## Before You Start

Every official `magic_*` plugin released for 1.x asks for `magic: ^1.x`, so wait for a release of each plugin you use that accepts 2.0, then raise the constraints together. Run these searches from the root of your app; a search that finds nothing is a section you can skip.

```bash
grep -rnE "['\"]date(time)?['\"]|HasTimestamps" lib            # datetime, date cast, stored rows
grep -rnE "toIso8601String|toDateString|toDateTimeString|\.format\(" lib   # datetime: what you send and compare
grep -rnE "getAttribute\('(created|updated)_at'\)" lib          # datetime
grep -rnwE "TextDirection" lib test                             # TextDirection
grep -rnwE "Logger|Level|PrettyPrinter|SimplePrinter|LogPrinter|LogOutput|LogFilter|LogEvent|OutputEvent|ConsoleOutput|MultiOutput|ProductionFilter|DevelopmentFilter" lib test   # logger
grep -rnE "MagicTinkerIntegration|MagicDowelProvider|eloquentModelCaster" lib bin test   # moved
grep -rnE "InstallStubs|MagicRoute\.get\(" lib bin test           # removed members
```

**If your app stores a copy of server data anywhere, read [Rows Already Stored](#stored-rows) before you ship:** the first save after the upgrade can move times on the server.

<a name="datetime"></a>
## A Datetime Keeps Its Instant

**What broke.** The `datetime` cast stored the reading of a clock, without zone or milliseconds. It now stores the instant as UTC text, so it is `UtcDateTimeCast` by name. The new text is what `attributes`, `toMap()`, `toJson()`, request bodies and local rows hold.

```dart
note.setAttribute('written_at', DateTime.utc(2026, 1, 1, 10, 0, 0, 123));

// 1.x
note.toMap()['written_at']; // "2026-01-01T10:00:00"
// 2.0
note.toMap()['written_at']; // "2026-01-01T10:00:00.123Z"
```

**What you read.**

| You call | Answers |
|:---|:---|
| `getAttribute` on a `datetime` field, `createdAt`, `updatedAt` | A `Carbon` in the device's zone |
| `Carbon.parse(text)` (unchanged) | UTC for a text with `Z` or an offset, local time for a text without a zone |
| `getAttribute` on a field without a cast (unchanged) | The stored text |

- A stored text without a zone still means local time of the device.
- A server's `2026-01-01T10:00:00Z` used to print as 10:00. It now prints the device's hour, 13:00 three hours east of UTC.
- A `Carbon` in a named zone (`setTimezone`) used to be stored as that zone's reading. It is now stored as the instant and read back in the device's zone: call `setTimezone` again where you show it.
- `created_at` and `updated_at` of a `HasTimestamps` model are written as UTC text with or without a cast, and `freshTimestampString()` answers UTC text. A view that prints `getAttribute('created_at')` of an uncast column now prints UTC: print `createdAt` instead.
- A text the cast cannot read throws when it is set; before, it threw later, in `toMap()` and `save()`. A value that is no date or text, such as a number, is kept as before.
- `fill({'due_at': ''})`, a cleared form field, now throws: pass null.
- A field without a cast is written as before, and so is what a cast of your own makes `toMap()` answer.

**A value read from a server's `Z` text is no longer a UTC `Carbon`.** What turns it back into text gives the device's clock, without a zone. In Istanbul:

```dart
final at = model.get<Carbon>('at')!; // read from "2026-01-01T10:00:00Z"

at.toIso8601String(); // 1.x "2026-01-01T10:00:00.000Z", 2.0 "2026-01-01T13:00:00.000"
at == Carbon.parse('2026-01-01T10:00:00Z'); // 1.x true, 2.0 false
other.set('plain', at); // a field without a cast: 1.x stored 10:00, 2.0 stores 13:00
```

`createdAt!.toIso8601String()` changed the same way, and `toDateString()` can answer another day near midnight. A request such as `{'since': last.updatedAt!.toIso8601String()}` now skips three hours of changes, without an error. Send `UtcDateTimeCast.textOf(value)`, and compare instants with `compareTo` or `millisecondsSinceEpoch`.

**Check the server before the app ships.** A Laravel rule such as `date_format:Y-m-d\TH:i:s` refuses the new text with a 422. Use `date`, or a rule that takes both forms (`date_format:Y-m-d\TH:i:s,Y-m-d\TH:i:s.v\Z`), because older clients still send the bare one. Eloquent does not convert a date to `app.timezone`, so set `app.timezone` to `UTC` or convert before you assign. Where milliseconds decide which of two rows is newer, give the column a precision (`$table->timestamp('written_at', 3)`) and the model `protected $dateFormat = 'Y-m-d H:i:s.v';`.

**Queries.** A query builder does not know a model's casts. Compare a column with the stored form:

```dart
// 1.x
query.where('written_at', '>', Carbon.now().subDays(7));
// 2.0
query.where('written_at', '>', UtcDateTimeCast.textOf(Carbon.now().subDays(7)));
```

<a name="date-cast"></a>
## Calendar Days Take the date Cast

**What broke.** A birthday under `datetime` is midnight on the device, which east of UTC is the day before: `DateTime(1994, 3, 14)` set in Istanbul is stored as `1994-03-13T21:00:00.000Z`, and a server's date column takes the 13th.

**`'date'` was no cast in 1.x.** A field that already named it answered the stored text and now answers a `Carbon`, so `get<String>('day')` answers null. A stored `''`, or another text that is no day, throws when it is read, in `toMap()` too, and `fill({'day': ''})` throws: pass null.

**How to find it.** Read every `'datetime'` entry of your `casts` and ask whether the column holds a moment or a day. A `date` column on the server is a day.

```dart
// 1.x
Map<String, dynamic> get casts => const {'born_on': 'datetime'};
// 2.0
Map<String, dynamic> get casts => const {'born_on': 'date'};
```

The `date` cast stores `yyyy-MM-dd` and converts no zone. A `Carbon` or `DateTime` gives the day its own clock shows, a text gives the day it is written with, and reading answers local midnight of that day. Any other text or value throws. In a query, compare with `moment.toDateString()`.

A server that serialises a day as a moment in another zone (Laravel's `date` cast with an `app.timezone` other than `UTC`) sends the day before or after inside the text: make it send `date:Y-m-d`.

<a name="stored-rows"></a>
## Rows Already Stored

Every copy of a model that 1.x stored holds the same bare text: local tables, such as those of `magic_local_storage`, and also `Cache`, `Vault`, a queue of unsent requests and the user `Auth` keeps. A stored text without a zone is read as local time of the device, so it is right only when 1.x wrote it from a local time. 1.x wrote the reading of whatever clock it was given:

| What 1.x stored | Holds | Read by 2.0 |
|:---|:---|:---|
| A local `DateTime` or `Carbon.now()` set on the device | Local time | Correctly |
| A server's `...Z` value in a `datetime` field (a hydrated model that was saved, synced or cached) | UTC | Shifted by the device's offset |
| A `DateTime.utc` or a `Carbon` in a named zone set on the device | That zone's reading | Shifted |

**The shift reaches the server.** `save()` sends the whole model, so editing only a name in such a row sends every `datetime` column moved by the offset. Repair the rows once, before the app reads or saves them: a migration can run the statements below. Change the casts first.

**Copies outside a table.** 1.x cached a server's `10:00Z` as `2026-01-01T10:00:00`. 2.0 in Istanbul reads that as 07:00Z, and the next `save()` moves the server's time by three hours. At the first start on 2.0:

- Drop cached copies (`Cache.forget`, `Vault.delete`) or fetch them again.
- Send queued writes as they are stored, before anything reads them into a model, or convert their times first.
- Do not save the cached user before a sync has replaced it.

**`created_at` and `updated_at` that no cast names** can be told apart: 1.x kept a server's value as the server wrote it, and wrote its own stamps as local readings without a zone. Where your server sends a zone, run the statement for local readings below on these two columns, in a model that reads from a server too.

**A day column** that moves to the `date` cast:

```sql
UPDATE people SET born_on = substr(born_on, 1, 10)
WHERE born_on LIKE '____-__-__T__:__:__';
```

It keeps the day as written. A row that 2.0 already rewrote under `datetime` holds the UTC day and is not matched: take it from the server.

**A column that holds only UTC readings**, such as one filled from server answers alone:

```sql
UPDATE notes SET written_at = written_at || '.000Z'
WHERE written_at LIKE '____-__-__T__:__:__';
```

**A column that holds only local readings**, set on the device and never copied from a server:

```sql
UPDATE notes SET written_at = strftime('%Y-%m-%dT%H:%M:%fZ', written_at, 'utc')
WHERE written_at GLOB '????-??-??[T ]??:??*'
  AND written_at NOT LIKE '%Z'
  AND written_at NOT GLOB '*[+-][0-9][0-9]:[0-9][0-9]'
  AND strftime('%Y-%m-%dT%H:%M:%fZ', written_at, 'utc') IS NOT NULL;
```

The last condition leaves a text SQLite cannot read, such as one ending in `+0000`, as it is instead of emptying it. The statement also takes the bare forms with a fraction, which a query builder writes when it binds a `DateTime`: pass `UtcDateTimeCast.textOf(moment)` to `insert` and `update` too, or new ones keep arriving. It reads each text in the zone SQLite runs in. Where SQLite does not know it, as can happen on the web, convert in Dart. A migration's `up()` is synchronous and does not wait, so keep this loop out of it: `await` it at startup, once the database is ready and before `runApp()`.

```dart
final store = Magic.make<LocalModelStore>('local_model_store');
final bare = RegExp(r'^\d{4}-\d\d-\d\d[T ]\d\d:\d\d(:\d\d(\.\d+)?)?$');

for (final row in await store.all('notes')) {
  final text = row['written_at'];
  if (text is! String || !bare.hasMatch(text)) continue;

  await store.update('notes', 'id', row['id'], {
    ...row,
    'written_at': UtcDateTimeCast.textOf(Carbon.parse(text)),
  });
}
```

**A column that holds both kinds**, which is usual for a model that writes on the device and reads from a server, cannot be repaired by a statement: the two look the same. Fetch the rows from the server again and write its values over the local ones, keeping the changes not sent yet, before any of them is saved. Ask with `Http`: `findById` and `refresh` of a model with `useLocal` answer from the local row.

Until a column is repaired, it can hold both forms, and because `ORDER BY` and `<` compare the texts, rows come in the wrong order. The statements leave a text with a zone alone, so running them twice is harmless.

<a name="text-direction"></a>
## TextDirection Is Flutter's

**What broke.** The magic barrel no longer exports `intl`'s `TextDirection`, which hid Flutter's. It was the only name both exported.

```dart
// 1.x
import 'package:magic/magic.dart' hide TextDirection;
// 2.0
import 'package:magic/magic.dart';
```

The `hide` can go, and the analyser warns about it. Code that used `intl`'s class through magic (`TextDirection.RTL`, or comparing what a `Bidi` helper answers with it) imports `intl` itself, `import 'package:intl/intl.dart' as intl;`, and writes `intl.TextDirection.RTL`.

<a name="logger"></a>
## The logger Package Is Gone

**What broke.** The magic barrel no longer exports `package:logger`, and magic no longer depends on it, so `Logger`, `Level`, the printers, filters and outputs are undefined.

```dart
// 1.x
import 'package:magic/magic.dart';

final logger = Logger();
logger.i('Ready');

// 2.0, through magic
Log.info('Ready');

// 2.0, keeping the package: flutter pub add logger
import 'package:logger/logger.dart';
```

The console channel writes `[LEVEL] message` with the context below it, without colours, emojis or boxes. It writes in debug builds only, as before. Channels, levels and custom drivers are unchanged.

<a name="cli-entries"></a>
## The CLI Provider and Tinker Moved

**What broke.** `package:magic/magic.dart` no longer exports `MagicDowelProvider`, `MagicTinkerIntegration` or `eloquentModelCaster`: both reach `dart:io`, which the web and WASM cannot load.

```dart
// 1.x
import 'package:magic/magic.dart';

// 2.0
import 'package:magic/cli.dart'; // MagicDowelProvider
import 'package:magic/tinker.dart'; // MagicTinkerIntegration, eloquentModelCaster
```

The files `magic:install` generates already import `package:magic/cli.dart`.

<a name="removed-members"></a>
## Removed Members

| Removed | Use instead |
|:---|:---|
| `MagicRoute.get(path, handler)` | `MagicRoute.page(path, handler)` |
| `InstallStubs.authConfigContent`, `networkConfigContent`, `viewConfigContent`, `cacheConfigContent`, `loggingConfigContent`, `routingConfigContent` | `magic:install`, which publishes these files from `install.yaml` |
| `InstallStubs.routeServiceProviderContent`, `appServiceProviderContent`, `kernelDartContent`, `routesAppContent`, `welcomeViewContent`, `envContent`, `envExampleContent` | The same |

<a name="related-documentation"></a>
## Related Documentation

- [Installation](./installation.md): a new app, and the move from 0.0.x.
- [Mutators & Casting](../eloquent/mutators.md): the casts in full.
- [Logging](../digging-deeper/logging.md): channels, levels and custom drivers.
