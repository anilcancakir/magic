# Helpers

Static helpers for locale-aware strings and numbers, dot-path map access, defensive type reading, and small async utilities such as polling, debouncing and stale-read guards.

- [Str](#str)
- [Number](#number)
- [Arr](#arr)
- [Cast](#cast)
- [Composing Arr and Cast](#composing-arr-and-cast)
- [AppLifecycle](#applifecycle)
- [LatestRead](#latestread)
- [Poll](#poll)
- [Countdown](#countdown)
- [Debouncer](#debouncer)
- [UrlGenerator](#urlgenerator)
- [MagicPlatform and MagicPaths](#magicplatform-and-magicpaths)
- [Related Documentation](#related-documentation)

<a name="str"></a>
## Str

`Str.upper` and `Str.lower` are locale-aware replacements for `String.toUpperCase()`/`toLowerCase()`, which get Turkish and Azerbaijani wrong: those alphabets distinguish a dotted `i` from a dotless `ı`, a pair Dart's own mapping conflates. Every method defaults its `locale` to `Lang.current.languageCode`, and accepts a full tag (`tr_TR`, `tr-TR`) as well as a bare language code.

```dart
Str.upper('çalışan izleyiciler', locale: 'tr'); // 'ÇALIŞAN İZLEYİCİLER'
Str.upper('istanbul', locale: 'en');            // 'ISTANBUL'

Str.lower('İSTANBUL', locale: 'tr');            // 'istanbul'
Str.lower('IŞIK', locale: 'tr');                // 'ışık'
```

`Str.ucfirst(value, {locale})` uppercases the first user-perceived character as `Str.upper` does and leaves the rest untouched, Laravel's `Str::ucfirst`. A first character with no case (a digit, an emoji, a space) leaves `value` as it is, a surrogate pair is never split and a combining mark stays on its letter. `ß` follows the platform's own uppercasing: a native build keeps it, the web answers `SS`.

```dart
Str.ucfirst('istanbul', locale: 'tr'); // 'İstanbul'
Str.ucfirst('istanbul', locale: 'en'); // 'Istanbul'
Str.ucfirst('3 eggs');                 // '3 eggs'
```

`Str.initials(value, {limit, capitalize, locale})` takes the first letter of each whitespace-separated word. `limit` (greater than 0) keeps only the first N words; `capitalize` routes the result through `Str.upper` under `locale`. A blank or null `value` returns `''`.

```dart
Str.initials('ismail kaya', limit: 2, capitalize: true, locale: 'tr'); // 'İK'
```

`Str.unwrap(value, before, [after])` strips `before` from the start and `after` (default `before`) from the end, each checked and stripped independently, mirroring Laravel's `Str::unwrap`. A prefix-only match (`'"x'`) loses the leading quote and is left unbalanced rather than untouched.

```dart
Str.unwrap('"quoted"', '"');       // 'quoted'
Str.unwrap('"x', '"');             // 'x', prefix-only match still strips
Str.unwrap('[value]', '[', ']');   // 'value'
```

`Str.ascii(value)` folds Latin-1 Supplement and Latin Extended-A letters, the Romanian comma-below letters `Ș ș Ț ț`, `ẞ`, and the Angstrom sign U+212B to their plain ASCII base, for building a search key. Combining marks (U+0300-U+036F) are always dropped, whatever letter they decorate. A Latin letter outside that coverage (Vietnamese, the rest of Latin Extended-B/Additional) and every other script pass through untouched; magic folds Latin only, unlike Laravel's `Str::ascii`, which transliterates every script it has a table for and would otherwise collapse a non-Latin word to `?` or a phonetic guess.

```dart
Str.ascii('çalışan izleyiciler'); // 'calisan izleyiciler'
Str.ascii('Ångström');            // 'Angstrom'
```

`Str.squish(value)` trims `value` and collapses every run of whitespace to one space, mirroring Laravel's `Str::squish`. The whitespace class is Dart's `\s` plus the two Hangul filler code points (U+3164, U+1160) a rendered blank can carry without registering as `\s`; both ends of `value` are checked against the same class, so a boundary and a middle occurrence of the same code point fold the same way.

```dart
Str.squish('  hello   world  '); // 'hello world'
```

`Str.uuid()` makes a random version 4 UUID from the platform's secure random source. Use it as the idempotency key of a write that may be sent twice (a lost response, a retry tap, an offline queue): make it once, keep it with the write and send the same one with every resend, so the server can store the record once.

```dart
final String key = Str.uuid(); // 'd1f0c9a2-3b4e-4c5d-8e6f-7a8b9c0d1e2f'
await Http.post('/entries', data: {'client_id': key, 'amount': 200});
```

A test that has to name the key sets the factory and puts it back:

```dart
setUp(() => Str.createUuidsUsing(() => 'fixed'));
tearDown(Str.createUuidsNormally);
```

<a name="number"></a>
## Number

`Number` formats numeric values with a locale's own grouping, decimal, and currency conventions, resolving `locale` (or `Lang.current` when omitted) through `Intl.verifiedLocale`; an unknown locale falls back to `'en'` instead of throwing inside a `build` method.

```dart
Number.format(1234567.891, maxPrecision: 3, locale: 'tr'); // '1.234.567,891'
Number.format(1234567.891, maxPrecision: 3, locale: 'en'); // '1,234,567.891'
```

`Number.currency(amount, {code, precision, locale})` is built on `NumberFormat.simpleCurrency`, not `NumberFormat.currency`: the latter renders the bare ISO code with no symbol (`'TRY1.234,50'`), while `simpleCurrency` resolves the locale's own symbol.

```dart
Number.currency(1234.5, code: 'TRY', locale: 'tr'); // '₺1.234,50'
```

`Number.percentage(value, {precision, maxPrecision, locale})` takes a 0-100 input like Laravel's `Number::percentage()`, not intl's native 0-1 fraction, so a caller never has to remember to divide by 100 first.

```dart
Number.percentage(99.95, precision: 2, locale: 'tr'); // '%99,95'
Number.percentage(99.95, precision: 2, locale: 'en'); // '99.95%'
```

`Number.fileSize(bytes, {precision, maxPrecision, locale})` steps by 1024 (B, KB, MB, GB, TB, PB) and formats the final number through `Number.format`.

```dart
Number.fileSize(1536, maxPrecision: 1, locale: 'en'); // '1.5 KB'
```

`Number.abbreviate(value, {precision, maxPrecision, locale})` compacts a value with the locale's own unit letters (`Mn`, `B` for Turkish; `M`, `K` for English).

```dart
Number.abbreviate(1500000, maxPrecision: 1, locale: 'tr'); // '1,5 Mn'
```

<a name="arr"></a>
## Arr

`Arr` carries dot-path access into a nested `Map<String, dynamic>` and a list join, mirroring Laravel's `Arr::get` / `has` / `set` / `dot` / `join`.

`Arr.join(items, [glue = ', ', finalGlue])` joins the strings with `glue`, and with `finalGlue` (default `glue`) before the last one. No items answer `''` and one item answers itself. Both glues are used as given, so pass the spaces and the translated word; an empty `finalGlue` joins the last two with nothing, where Laravel reads it as "none". `items` is iterated once.

```dart
Arr.join(['salt', 'pepper', 'thyme'], ', ', ' and '); // 'salt, pepper and thyme'
Arr.join(['salt'], ', ', ' and ');                    // 'salt'
Arr.join(['a', 'b']);                                 // 'a, b'
```

Dot-path access:

```dart
Arr.get({'a': {'b': [10, 20]}}, 'a.b.1'); // 20
Arr.has({'a': {'b': 1}}, 'a.b');          // true

final map = <String, dynamic>{};
Arr.set(map, 'a.b.c', 1);                 // {'a': {'b': {'c': 1}}}

Arr.dot({'a': {'b': 1}});                 // {'a.b': 1}
```

An exact key wins over walking the path: a map that happens to hold a literal `'a.b'` key reads that value rather than descending into `map['a']['b']`. A numeric path segment indexes into a `List` at that position. `Arr.get` answers the given fallback (`null` by default) when the path is unreachable.

**`Arr` carries no typed accessors.** There is no `Arr.getString`, `Arr.getInt`, or similar; typing a value read off a path is [Cast](#cast)'s job, composed at the call site.

<a name="cast"></a>
## Cast

`Cast` reads a loosely-typed wire value (a field out of a nested map or a pivot row that has not gone through the ORM's own coercion) as a specific Dart type, degrading to a fallback instead of throwing. Use it on a value pulled out of a decoded JSON map, not on a model attribute, since the ORM already coerces those through `get<T>`.

```dart
Cast.stringOr('hello', 'fallback');   // 'hello'
Cast.stringOr(42, 'fallback');        // 'fallback'
Cast.stringOrNull(42);                // null

Cast.intOr(3.9, 0);                   // 3
Cast.intOr('3', 0);                   // 3, the one reader that parses a numeric string
Cast.intOr('abc', 0);                 // 0

Cast.intOrNull('3');                  // null, unlike intOr
Cast.numOrNull(3.5);                  // 3.5
Cast.doubleOrNull(3);                 // 3.0

Cast.boolOr('yes', false);            // false, only a real bool passes
Cast.boolOrNull(false);               // false

Cast.idOrNull(42);                    // '42', a num stringifies rather than degrading
Cast.idOrNull('abc-123');             // 'abc-123'
Cast.idOrNull(true);                  // null
```

`Cast.intOr` is the one reader that parses a numeric string, because the fields it serves are orders and durations, and silently falling back on `"3"` would sort a list wrongly or shorten a delay. Every other reader (`numOrNull`, `doubleOrNull`, `intOrNull`) leaves a numeric string as unreadable, so the caller's own `?? fallback` decides what it means rather than a number appearing on a chart from a value the backend was not supposed to send. `Cast.idOrNull` stringifies a number rather than answering null, because a primary key can be a uuid or a bigint depending on backend configuration, and reading an int id as null would corrupt a save-diff that branches on a null id to mean "create this row".

<a name="composing-arr-and-cast"></a>
## Composing Arr and Cast

`Arr.get` performs no type check of its own; compose it with `Cast` at the call site for a typed read off a nested payload:

```dart
final priority = Cast.intOr(Arr.get(payload, 'meta.priority'), 0);
final label = Cast.stringOrNull(Arr.get(payload, 'meta.label'));
```

<a name="applifecycle"></a>
## AppLifecycle

`AppLifecycle.states()` exposes the app lifecycle as a `Stream<AppLifecycleState>`, for a reader constructed before a `WidgetsBinding` necessarily exists. A dependency built inside a service provider's `register()` runs before the app has bound anything, so reaching for `WidgetsBinding.instance` at construction time throws; `AppLifecycle.states()` defers that lookup to the moment a listener actually subscribes.

```dart
final subscription = AppLifecycle.states().listen((state) {
  if (state == AppLifecycleState.paused) Log.info('app paused');
});

// Later, when done:
await subscription.cancel();
```

Each subscription owns its own observer: it is added to the binding on `listen` and removed on `cancel`, so nothing outlives its reader and nothing before the first `listen` touches the binding at all. Prefer Flutter's own `AppLifecycleListener` when the reader is a widget-lifetime object; reach for `AppLifecycle.states()` only when construction has to happen before a binding is guaranteed to exist.

<a name="latestread"></a>
## LatestRead

`LatestRead` drops a stale answer that lands after a newer read for the same key already started, in place of a hand-rolled read counter. `begin([key])` starts a new read and hands back a token; `isCurrent(token, [key])` answers whether that token is still the newest one issued.

```dart
final _reads = LatestRead();

Future<void> loadChecks(String monitorId) async {
  final token = _reads.begin(monitorId);
  final checks = await Http.get('monitors/$monitorId/checks');

  if (!_reads.isCurrent(token, monitorId)) return; // a newer read for this key already started

  setChecks(checks.data);
}
```

`invalidate([key])` bumps the counter without starting a new read, dropping whatever read is currently in flight for `key` when it lands.

<a name="poll"></a>
## Poll

`Poll.until` re-reads on a fixed interval until a value is accepted or an attempt budget runs out, replacing a `Timer`-per-field polling loop hand-rolled once per screen.

```dart
final handle = Poll.until<CheckResult>(
  read: () => Http.get('checks/$checkId').then((r) => r.successful ? CheckResult.fromMap(r.data) : null),
  done: (result) => result.status != 'pending',
  every: const Duration(seconds: 2),
  maxAttempts: 15,
);

final outcome = await handle.result;
switch (outcome) {
  case PollSettled(value: final result):
    setSuccess(result);
  case PollExhausted():
    setError('Check did not finish in time');
  case PollCancelled():
    break; // the caller cancelled; nothing to show
}
```

The first read runs only after one `every` interval, never immediately, since the caller already has whatever state it polled before starting. A `null` read result is treated as "not landed yet" and never reaches `done`; a throwing read spends its attempt like a read that answered nothing, logged rather than propagated. `handle.cancel()` stops the pending read early and settles `PollCancelled`. Cancel a `Poll.until` handle from `OwnsTimers` (`own(Poll.until(...))`) so a controller never has to track it by hand.

<a name="countdown"></a>
## Countdown

`Countdown` is a per-key clock ticking down to zero once a second, for something like a "check now" cooldown per monitor id, where several independent countdowns run without one key's clock interfering with another's.

```dart
final cooldowns = Countdown()..onTick = (key, remaining) => refreshUI();

cooldowns.start(monitorId, 30);
cooldowns.remaining(monitorId);  // seconds left, or null once finished
cooldowns.isRunning(monitorId);
cooldowns.cancel(monitorId);     // or cancelAll()
```

A key's countdown stops and forgets its own state the moment it reaches zero; it never ticks into negative numbers or keeps a finished timer running.

The seconds left are the smaller of two counts: one less per tick, and the whole seconds until the end fixed at `start` (`Carbon.now()` plus the seconds, rounded up). A suspended app gets no ticks, so the first tick after it resumes reports the real time left, or 0 once if the end has passed. `remaining` follows the clock between ticks too, so it can read 0 for a key that is still running until that tick. A clock set back never lengthens the wait, and a widget test that pumps fake timers still counts down while the clock stands still. `Carbon.setTestNow` moves the clock in a test.

<a name="debouncer"></a>
## Debouncer

`Debouncer` coalesces repeated calls under the same key into one delayed run of the LAST callback given, generalising a single-purpose reload debounce.

```dart
final debouncer = Debouncer();

void onSearchChanged(String query) {
  debouncer.run('search', const Duration(milliseconds: 300), () => search(query));
}
```

Each call to `run` for a given key cancels that key's still-pending timer and arms a fresh one. `cancelAll()` cancels every pending run without firing any of them.

<a name="urlgenerator"></a>
## UrlGenerator

`UrlGenerator` (and the top-level `url()` helper) builds an absolute URL against the app's configured origin, Laravel's `url()`/`URL::to`. It is not named `Url`: that name is already taken by the validation rule at `lib/src/validation/rules/url.dart`.

```dart
url('/terms');                              // 'https://example.com/terms'
UrlGenerator.to('/terms', query: {'ref': 'app'});
UrlGenerator.localized('/pricing');         // '/tr/pricing' under an active non-default locale
```

The origin is read from `Config.get(UrlGenerator.originKey, ...)` (`'app.url'` by default), falling back to `Env.filled('APP_URL', '')`. Override `UrlGenerator.originKey` once, before any call, for an app whose origin config lives under a different key (a marketing-site origin distinct from the API base URL). `localized()` prefixes the active language unless it is the configured default one, or degrades to the bare path when the active language is not in `localization.supported_locales`.

<a name="magicplatform-and-magicpaths"></a>
## MagicPlatform and MagicPaths

flutter-tvos reports an Apple TV as iOS (`Platform.isIOS`, `defaultTargetPlatform`), so every iOS check also fires on tvOS. `MagicPlatform.isTvOS` is the one answer to ask first: it reads `Platform.operatingSystem == 'tvos'` and is always `false` on the web. Tests fake it with `MagicPlatform.debugTvOSOverride = true` and restore it with `addTearDown(() => MagicPlatform.debugTvOSOverride = null)`.

```dart
if (MagicPlatform.isTvOS) {
  return;
}
```

`MagicPlatform.isFlutterTester` is true for a debug app that `flutter run -d flutter-tester` runs, where no native plugin exists. It is always `false` in profile and release builds, on the web and under `flutter test`, and it is `false` until the app has a binding (`WidgetsFlutterBinding.ensureInitialized()` or one of its own). Magic asks it in three places: the vault keeps its items [in a temporary file](../security/vault.md#on-the-flutter-tester), `MagicPaths.appData()` answers a directory of the run, and timezone detection is skipped, so the configured `localization.timezone` applies. Ask it before you call a plugin that needs a native side. Tests fake it with `MagicPlatform.debugFlutterTesterOverride` and restore it in the same way; while it is `true`, `MagicPaths.appData()` never reaches a `path_provider` mock.

`MagicPaths.appData()` answers the directory an app keeps its own files in, created when missing on every platform with a file system. It is the documents directory, with two exceptions. Under `flutter run -d flutter-tester` it is `app_data` in the directory that command makes for the run, because the documents directory there is your own and every app would share it: a hot restart keeps the data, and a new run starts empty. `flutter run` deletes that directory when it ends normally or on Ctrl+C; after a `SIGKILL` or a closed terminal it stays, database included, until the system clears its temp directory. Before `ensureInitialized()` and in a background isolate `isFlutterTester` is `false`, so on macOS a call from there still opens the shared documents directory. On tvOS only `Library/Caches` and `tmp` are writable, so it is `app_data` under the cache directory. The system may purge that directory when storage runs low and never backs it up, so keep only data the app can rebuild.

flutter-tvos loads only the native plugins that declare a tvOS platform, and `path_provider` declares none. A tvOS app adds `path_provider_tvos` to its own `pubspec.yaml` (and `flutter_secure_storage_tvos` when it uses the vault or any other secure storage), or `MagicPaths.appData()` throws a `MissingPluginException`. `MagicPaths.appData()` is not available on the web and throws an `UnsupportedError` there; the web drivers use `localStorage`.

<a name="related-documentation"></a>
## Related Documentation

- [Localization](./localization.md)
- [Carbon](./carbon.md)
- [Validation](./validation.md)
- [Controllers](../basics/controllers.md)
