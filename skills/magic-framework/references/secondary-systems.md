# Magic Framework: Secondary Systems

Complete reference for Magic framework utility systems: Cache, Events, Logging, Localization, Storage, Vault, Carbon, Launch, and MagicFile. All systems are accessible through facades after importing `package:magic/magic.dart`.

## Contents

- [Support Helpers (Number, Str, Arr, Cast)](#support-helpers-number-str-arr-cast)
- [Environment Variables (Env)](#environment-variables-env)
- [Cache System](#cache-system)
- [Event Dispatcher](#event-dispatcher)
- [Logging Manager](#logging-manager)
- [Localization (Translator)](#localization-translator)
- [Session (Flash Store)](#session-flash-store)
- [Storage Manager](#storage-manager)
- [Vault (Security Storage)](#vault-security-storage)
- [Carbon (Date Manipulation)](#carbon-date-manipulation)
- [Launch (URL Launcher)](#launch-url-launcher)
- [MagicFile](#magicfile)
- [Extracted layers](#extracted-layers)
- [Key Gotchas](#key-gotchas)

## Support Helpers (Number, Str, Arr, Cast)

`Number`, `Str`, `Arr` and `Cast` are `abstract final class` static namespaces under `lib/src/support/`, with no facade, no IoC binding, no shared base class between them. Full doc page with tr/en examples: `doc/digging-deeper/helpers.md`.

### Number

Locale-aware number formatting. Every method resolves `locale` (or `Lang.current` when omitted) through `Intl.verifiedLocale`, falling back to `'en'` for a locale intl has no data for.

| Method | Description |
|:-------|:------------|
| `Number.format(value, {precision, maxPrecision, grouped, locale})` | Locale grouping/decimal marks. `grouped: false` drops the thousands separator. |
| `Number.currency(amount, {code, precision, locale})` | Built on `simpleCurrency`, not `currency`: resolves the locale's symbol (`'₺1.234,50'`), not a bare ISO code. |
| `Number.percentage(value, {precision, maxPrecision, locale})` | Takes a 0-100 input like Laravel, not intl's native 0-1 fraction. |
| `Number.fileSize(bytes, {precision, maxPrecision, locale})` | Steps by 1024 (B/KB/MB/GB/TB/PB). |
| `Number.abbreviate(value, {precision, maxPrecision, locale})` | Compacts with the locale's own unit letters (`Mn`/`B` tr, `M`/`K` en). |

### Str

Locale-aware casing. `String.toUpperCase()`/`toLowerCase()` get Turkish/Azerbaijani wrong (dotted `i` vs dotless `ı`); `Str.upper`/`Str.lower` correct for it, defaulting `locale` to `Lang.current.languageCode` and accepting a full tag (`tr_TR`, `tr-TR`).

| Method | Description |
|:-------|:------------|
| `Str.upper(value, {locale})` / `Str.lower(value, {locale})` | Dotted-i aware casing. `İ` maps to a plain `i` in EVERY locale (not only tr/az) to avoid the web's combining-dot lowercase. |
| `Str.ucfirst(value, {locale})` | Uppercases the first user-perceived character as `Str.upper` does, rest untouched (Laravel's `Str::ucfirst`). A digit, emoji or space first leaves the text as it is; `ß` follows the platform (kept natively, `SS` on the web). |
| `Str.initials(value, {limit, capitalize, locale})` | First letter of each whitespace-separated word; `limit` keeps only the first N words. |
| `Str.unwrap(value, before, [after])` | Strips `before` from the start and `after` (default `before`) from the end, each checked/stripped independently (Laravel's `Str::unwrap`); a prefix-only match (`'"x'`) still loses the leading quote. |
| `Str.ascii(value)` | Folds Latin-1 Supplement, Latin Extended-A, the Romanian comma-below letters, `ẞ`, and U+212B to their plain ASCII base, for a search key. A Latin letter outside that coverage (Vietnamese, ...) and every other script pass through untouched; combining marks (U+0300-U+036F) are always dropped. Diverging from Laravel's `Str::ascii`, which transliterates every script it has a table for. |
| `Str.squish(value)` | Trims and collapses every run of whitespace to one space (Laravel's `Str::squish`), over Dart's `\s` class plus two Hangul filler code points. |
| `Str.uuid()` | Random version 4 UUID, for the idempotency key of a write that may be resent: make it once and send the same one again. Tests fix it with `Str.createUuidsUsing(() => 'fixed')` and `Str.createUuidsNormally()`. |

### Arr

Dot-path access into a nested `Map<String, dynamic>` and a list join, mirroring Laravel's `Arr::get`/`has`/`set`/`dot`/`join`. Carries no typed accessors; compose with `Cast`.

| Method | Description |
|:-------|:------------|
| `Arr.join(items, [glue, finalGlue])` | `glue` defaults to `', '` and `finalGlue` to `glue`: `a, b and c`. Glues are used as given; an `Iterable` is walked once. |
| `Arr.get(map, path, [fallback])` | An exact key wins over walking the path; a numeric segment indexes into a `List`. |
| `Arr.has(map, path)` | True even for a reachable `null` leaf. |
| `Arr.set(map, path, value)` | Creates intermediate maps for a missing or non-map segment. |
| `Arr.dot(map, {prepend})` | Flattens to dotted-key leaves; an empty nested map is kept as its own leaf. |

### Cast

Total, throw-free readers for a loosely-typed wire value (a nested-map field, not a model attribute, which the ORM already coerces via `get<T>`).

| Method | Numeric string? | Notes |
|:-------|:-----------------|:------|
| `Cast.stringOr(v, fallback)` / `stringOrNull(v)` | n/a | |
| `Cast.intOr(v, fallback)` | **Parses** | The one reader that parses a numeric string (orders/durations: a silent fallback would misorder a list). |
| `Cast.intOrNull(v)` / `numOrNull(v)` / `doubleOrNull(v)` | Does not parse | Checks `is num`, never `is double` (JSON `3` decodes as double on web, int on VM). |
| `Cast.boolOr(v, fallback)` / `boolOrNull(v)` | n/a | |
| `Cast.idOrNull(v)` | Stringifies a `num` | A pk can be uuid or bigint; reading an int id as null would corrupt a save-diff. |

## Environment Variables (Env)

`Env`/`env()` mimic Laravel's `env()` helper over `flutter_dotenv`. Full doc page: `doc/getting-started/configuration.md`.

`Env.get<T>(key, [defaultValue])`/`env<T>(key, [defaultValue])` only fall back to `defaultValue` when `key` is entirely ABSENT; a key present but blank resolves to `''` (Laravel parity: `KEY=""`/`KEY=''` also resolve to `''`, not the two-character literal `flutter_dotenv`'s own parser would otherwise leave in place).

| Method | Description |
|:-------|:------------|
| `Env.filled(key, fallback)` | Treats absent, blank, and quote-only the same way, all resolving to `fallback`. Strips one wrapping quote pair + surrounding whitespace from a present value (an inner apostrophe survives). Use for anything that becomes a URL, a title, or a link. |
| `Env.getOrFail(key)` | Throws `StateError` only when `key` is entirely absent; still returns `''` for a present-but-empty value. |

### AppLifecycle

`AppLifecycle.states()` (`lib/src/support/app_lifecycle.dart`) answers a `Stream<AppLifecycleState>`, for a reader constructed before a `WidgetsBinding` necessarily exists (a service provider's `register()`, for instance, where `WidgetsBinding.instance` throws). Each subscription adds its own observer on `listen` and removes it on `cancel`; nothing before the first `listen` touches the binding. Prefer Flutter's own `AppLifecycleListener` for a widget-lifetime reader.

```dart
final subscription = AppLifecycle.states().listen((state) {
  if (state == AppLifecycleState.paused) Log.info('app paused');
});
```

### MagicPlatform and MagicPaths

flutter-tvos reports an Apple TV as iOS (`Platform.isIOS`, `defaultTargetPlatform`), so ask `MagicPlatform.isTvOS` (`lib/src/support/magic_platform.dart`) before any iOS gate; it is always `false` on web. Tests set `MagicPlatform.debugTvOSOverride = true` and restore it in `addTearDown`, never a `Platform` hack. Never read `Platform.isTvOS` (it exists only in the patched SDK). `MagicPaths.appData()` (`lib/src/support/magic_paths.dart`) is the directory an app keeps its files in: documents everywhere, except `app_data` under the cache directory on tvOS (only `Library/Caches` and `tmp` are writable there) and `app_data` in the run's own directory on flutter-tester, created when missing on every platform with a file system. On tvOS the system may purge that directory when storage runs low and never backs it up, so keep only data the app can rebuild. `FileStore` and `LocalAdapter` resolve through it. It throws `UnsupportedError` on web. On tvOS `DateManager` bypasses timezone detection entirely, so the configured `localization.timezone` always applies, and the `User-Agent` platform reads `tvOS`. flutter-tvos loads only plugins that declare a tvOS platform and `path_provider` has none: a tvOS app adds `path_provider_tvos` (and `flutter_secure_storage_tvos` when it uses the vault or secure storage), or `appData()` throws `MissingPluginException`.

`MagicPlatform.isFlutterTester` is true for a debug app run with `flutter run -d flutter-tester` (Flutter's headless tester, no native plugins) and always `false` in profile and release, on web, under `flutter test` and before the app has a binding. There the vault uses a temporary file (see Vault, Platform Notes), `MagicPaths.appData()` is a directory of that run (the database, file cache and local disks survive a hot restart and start empty on a new run), and timezone detection is bypassed as on tvOS. Guard your own calls to a native plugin with it. Tests set `MagicPlatform.debugFlutterTesterOverride` and restore it in `addTearDown`.

## Cache System

The Cache system provides a unified key-value caching API with TTL (time-to-live) support. Backed by the `CacheManager` and resolved via the `Cache` facade.

### Cache API

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `put(key, value, {ttl})` | `String key`, `dynamic value`, `Duration? ttl` | `Future<void>` | Store an item; without `ttl` it expires after `cache.ttl` (3600 seconds). |
| `forever(key, value)` | `String key`, `dynamic value` | `Future<void>` | Store an item with no expiry, until `forget` or `flush` (a dismissed tip, a one-time flag). |
| `get(key, {defaultValue})` | `String key`, `dynamic defaultValue` | `dynamic` | Retrieve an item from the cache or return the default value. |
| `has(key)` | `String key` | `bool` | Check if an item exists and is not expired. |
| `forget(key)` | `String key` | `Future<void>` | Remove a specific item from the cache. |
| `flush()` | - | `Future<void>` | Clear all items from the cache. |
| `remember<T>(key, ttl, callback)` | `String key`, `Duration ttl`, `Future<T> Function() callback` | `Future<T>` | Get from cache or execute callback and cache result. |

### Usage

```dart
import 'package:magic/magic.dart';

// Store with TTL
await Cache.put('user:123', user, ttl: Duration(hours: 1));

// Retrieve
final user = await Cache.get('user:123');
final fallback = await Cache.get('missing', defaultValue: {});

// Check existence
if (Cache.has('user:123')) {
  print('Cached!');
}

// Remove
await Cache.forget('user:123');

// Remember pattern (cache-aside)
final cachedUsers = await Cache.remember<List<User>>(
  'users:all',
  Duration(minutes: 30),
  () => fetchUsers(),
);

// Clear all
await Cache.flush();
```

### Drivers
- `MemoryStore`: In-memory, lost on app restart (default for web/testing).
- `FileStore`: Persistent file-based cache (default for mobile). `get` sees a `put` at once; off the web its `Future` completes when the change is on disk, the file is replaced in one step, and a value `json.encode` refuses throws and is not stored.

## Event Dispatcher

A pub/sub system for decoupling business logic from side-effects. Dispatchers publish `MagicEvent` instances; listeners subscribe via factory functions.

### Core Types

- **`MagicEvent`**: Base class for all events. Extend to define custom events.
- **`MagicListener<T>`**: Base class for event handlers. Override `handle(T event)`.
- **`EventDispatcher`**: Singleton that manages registration and dispatch.

### Event API

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `Event.dispatch(event)` | `MagicEvent event` | `Future<void>` | Dispatch an event to all registered listeners. |
| `Event.listen<T extends MagicEvent>(factory)` | `MagicListener Function() factory` | `void` | Register a listener without adding it to `AppEventServiceProvider.listen`; `T` must be named explicitly. Equivalent to `EventDispatcher.instance.register(T, [factory])`. Call from a provider's `register()`, not `boot()`. |

### EventDispatcher (Direct Access)

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `EventDispatcher.instance.register(eventType, listeners)` | `Type eventType`, `List<MagicListener Function()> listeners` | `void` | Register listener factories for an event type. |
| `EventDispatcher.instance.clear()` | - | `void` | Clear all registered listeners (testing only). |

### Framework Auth Events

`BaseGuard` (and `Auth.fake()`'s fake guard) dispatch `AuthLogin`/`AuthLogout` through `Event`: `AuthLogin` at the end of a successful `startSession` (not on a restore), `AuthLogout` on every `logout()` including a guest's (means "the in-memory session ended", not "the credentials are gone"; gate server-side release on `Auth.hasToken()`). `AuthRestored` fires only on an API-confirmed sync. Full firing conditions: `references/auth-system.md#auth-events`.

### Usage

```dart
import 'package:magic/magic.dart';

// 1. Define an event
class UserRegistered extends MagicEvent {
  final String userId;
  final String email;

  UserRegistered({
    required this.userId,
    required this.email,
  });
}

// 2. Define a listener
class SendWelcomeEmail extends MagicListener<UserRegistered> {
  @override
  Future<void> handle(UserRegistered event) async {
    print('Sending welcome email to ${event.email}');
  }
}

class LogUserSignup extends MagicListener<UserRegistered> {
  @override
  Future<void> handle(UserRegistered event) async {
    Log.info('User registered', {'id': event.userId});
  }
}

// 3. Register in a ServiceProvider
@override
Future<void> boot() async {
  EventDispatcher.instance.register(UserRegistered, [
    () => SendWelcomeEmail(),
    () => LogUserSignup(),
  ]);
}

// 4. Dispatch
await Event.dispatch(UserRegistered(
  userId: '123',
  email: 'user@example.com',
));
```

### Error Handling

If a listener throws an exception, the dispatcher catches it, logs via `Log.error()`, and continues to the next listener. The exception is not re-thrown.

## Logging Manager

Multi-channel logging system following RFC 5424 severity levels. Accessed via the `Log` facade.

### Log API

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `Log.emergency(message, [context])` | `String message`, `dynamic context` | `void` | Log a system-unusable error. |
| `Log.alert(message, [context])` | `String message`, `dynamic context` | `void` | Log an action-must-be-taken error. |
| `Log.critical(message, [context])` | `String message`, `dynamic context` | `void` | Log a critical error. |
| `Log.error(message, [context])` | `String message`, `dynamic context` | `void` | Log a runtime error. |
| `Log.warning(message, [context])` | `String message`, `dynamic context` | `void` | Log a warning (exceptional but non-error condition). |
| `Log.notice(message, [context])` | `String message`, `dynamic context` | `void` | Log a normal but significant event. |
| `Log.info(message, [context])` | `String message`, `dynamic context` | `void` | Log an informational message. |
| `Log.debug(message, [context])` | `String message`, `dynamic context` | `void` | Log a detailed debug message. |
| `Log.log(level, message, [context])` | `String level`, `String message`, `dynamic context` | `void` | Log at an arbitrary level. |
| `Log.channel(name)` | `String name` | `LoggerDriver` | Get a specific named channel driver. |

### Usage

```dart
import 'package:magic/magic.dart';

Log.info('User logged in', {'user_id': 123, 'ip': '192.168.1.1'});

Log.error(
  'Payment processing failed',
  {'order_id': 'ORD-001', 'error': 'Insufficient funds'},
);

Log.warning('Cache miss for key', {'key': 'user:123'});

Log.debug('Query executed', {'sql': 'SELECT * FROM users'});

// Get a specific channel (e.g., 'slack', 'file')
Log.channel('slack').error('Critical server issue');
```

### Drivers
- **`console`**: Outputs to standard output with configurable log level.
- **`stack`**: Aggregates multiple drivers (e.g., console + file simultaneously).

### Custom Drivers

Register custom log drivers via `LogManager.extend()` - follows the same pattern as `Auth.manager.extend(...)`:

```dart
// In a ServiceProvider boot():
LogManager.extend('sentry', (config) => SentryLoggerDriver(
  minLevel: config['level'] ?? 'warning',
));
```

Custom drivers implement the `LoggerDriver` abstract class. They can be referenced in config by name and included in stack channels.

### Configuration

```dart
// config/logging.dart
'logging': {
  'default': env('LOG_CHANNEL', 'stack'),
  'channels': {
    'stack': {
      'driver': 'stack',
      'channels': ['console', 'sentry'],
    },
    'console': {
      'driver': 'console',
      'level': 'debug',
    },
    'sentry': {
      'driver': 'sentry',
      'level': 'warning',
    },
  },
}
```

## Localization (Translator)

Multi-language translation system with JSON-based message files and runtime locale switching. Accessed via the `Lang` facade or `trans()` helper.

### Lang API

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `Lang.get(key, [replace])` | `String key`, `Map<String, dynamic>? replace` | `String` | Get a translated string with optional `:placeholder` replacements, made in one pass with the longest matching key winning at each `:` (no word boundary; a value is never replaced again). Falls back PER KEY to `fallback_locale`, so a key missing from the current catalogue is served from the fallback's rather than rendering as its own dotted path. Answers the key itself only when neither defines it. |
| `Lang.has(key)` | `String key` | `bool` | Check if a translation key exists in the current catalogue OR the fallback's, since both are merged at load. |
| `Lang.setLocale(locale, {reload, remember})` | `Locale locale`, `bool reload`, `bool remember` | `Future<void>` | Switch app locale at runtime (reload rebuilds widgets). `remember: true` (default `false`) stores the locale in the `Vault` under `localization.remember_key` (default `magic_locale`), and the next boot applies it before auto-detection or `localization.locale`. A stored value that is no longer in `supported_locales` is ignored and cleared. A switch a newer one superseded is not stored, and a failed write still reloads the app, then rethrows. Needs `VaultServiceProvider`. |
| `Lang.forgetLocale()` | - | `Future<void>` | Clear the remembered locale; the current locale stays, the next boot auto-detects or uses `localization.locale` again. |
| `Lang.detectLocale()` | - | `Locale` | Detect best-matching locale from device/browser settings. |
| `Lang.detectAndSetLocale()` | - | `Future<Locale>` | Detect and apply the best-matching locale. |
| `Lang.setSupportedLocales(locales)` | `List<Locale> locales` | `void` | Set list of supported locales. |
| `Lang.current` | - | `Locale` | Get the current active locale. |
| `Lang.isLoaded` | - | `bool` | Check if translations are loaded. |
| `Lang.supportedLocales` | - | `List<Locale>` | Get list of supported locales. |
| `Lang.addSource(package, loader)` | `String package`, `TranslationLoader loader` | `void` | Register a package catalogue under the host's. Keys stay flat; per locale the host beats every package and the later registered package wins a shared key. Read a package's JSON with `JsonAssetLoader.package`. Call from a provider's `register()`; added after load, it shows from the next load. |
| `Lang.addListener(callback)` | `VoidCallback callback` | `void` | Subscribe to locale changes. |
| `Lang.removeListener(callback)` | `VoidCallback callback` | `void` | Unsubscribe from locale changes. |

### trans() Helper

```dart
String trans(String key, [Map<String, dynamic>? replace]) => Lang.get(key, replace);
String transChoice(String key, int number, [Map<String, dynamic>? replace]) => Lang.choice(key, number, replace);
```

### Pluralization

A sentence carrying a number needs `transChoice`, never `trans`: `trans` is a lookup plus a replacement, so one wording renders at every count.

```json
{ "apples": "There is one apple|There are :count apples" }
```

```dart
transChoice('apples', 1);  // "There is one apple"
transChoice('apples', 4);  // "There are 4 apples"
```

Inline conditions are supported and win over the positional segments: `"{0} Nothing here|[1,19] :count messages|[20,*] Lots"`. Write a line that is all conditions or none, because a stripped condition shifts the positional segments behind it.

**The index is the current locale's, not English's.** Turkish, Japanese, Korean, Chinese and others have one form, so their second segment is unreachable. French counts zero as singular. Russian has three forms and Arabic six. A two-segment line looks correct for as long as only a one-form language is rendered, which is why this defect survives review in an app whose first locale is Turkish.

### Usage

```dart
import 'package:magic/magic.dart';

// JSON file: assets/lang/en.json (one flat file per language code)
// {
//   "welcome": "Hello, :name!",
//   "auth": {
//     "failed": "Invalid credentials"
//   }
// }

// Basic translation
String greeting = Lang.get('welcome', {'name': 'Alice'});
// Output: "Hello, Alice!"

// Nested key access
String error = Lang.get('auth.failed');
// Output: "Invalid credentials"

// Helper shorthand
Text(trans('welcome', {'name': 'Bob'}))

// Runtime locale switching
await Lang.setLocale(Locale('tr'));  // Switch to Turkish
Text(trans('welcome'))  // Uses Turkish translations

// Keep the choice across restarts (stored in the Vault)
await Lang.setLocale(Locale('tr'), remember: true);
await Lang.forgetLocale();  // back to auto-detect on the next boot

// Check translation existence
if (Lang.has('premium_feature')) {
  showPremiumBanner();
}

// Listen for locale changes
Lang.addListener(() {
  print('Locale changed to: ${Lang.current}');
});

// Auto-detect device language
await Lang.detectAndSetLocale();
```

### Hot Restart in Development

In debug mode, `JsonAssetLoader` attempts to bypass `rootBundle` cache so translation JSON changes can be picked up on hot restart. On web, uses `fetch()` with cache-busting; on desktop, reads from disk via `dart:io` (best-effort). On mobile, falls back to `rootBundle`. Release builds use standard `rootBundle` caching.

### JSON Format

Translation files use `:attribute` placeholders:

```json
{
  "greeting": "Welcome, :name!",
  "items": "You have :count items",
  "auth": {
    "login": "Sign in",
    "password_required": "Password is required"
  }
}
```

## Session (Flash Store)

Laravel-style flash data for form repopulation and transient messages. Two internal buckets:

- `_next`: receives `flash()` / `flashErrors()` writes during the current frame.
- `_current`: read by `old()`, `error()`, `hasError()`, `hasFlash`.

`Session.tick()` promotes `_next` → `_current`. The framework does **not** tick automatically - wire a routerDelegate listener gated on real changes of the delegate's `currentConfiguration`, after `Magic.init()` (`currentLocation` only changes when the new page builds, after the listeners ran, so it ticks one navigation late; GoRouter fires `routerDelegate` notifications for non-navigation rebuilds too, which would prematurely burn the flash). Each value then survives exactly one navigation hop.

```dart
// Call once in main(), after `await Magic.init()`. Not in a ServiceProvider.boot(): reading
// routerConfig there builds the router before RouteServiceProvider.boot() registers the routes.
final delegate = MagicRouter.instance.routerConfig.routerDelegate;
var lastConfiguration = delegate.currentConfiguration;
delegate.addListener(() {
  final current = delegate.currentConfiguration;
  if (current != lastConfiguration) {
    Session.tick();
    lastConfiguration = current;
  }
});
```

### API

| Method | Returns | Purpose |
|--------|---------|---------|
| `Session.flash(Map<String, dynamic> input)` | `void` | Flash inputs for next hop (merged, not replaced) |
| `Session.flashErrors(Map<String, List<String>> errors)` | `void` | Flash per-field validation errors (merged) |
| `Session.old(String field, [String? fallback])` | `String?` | Current-bucket input as string. Fallback returns only if the key was never flashed; explicit null flash returns `null` |
| `Session.oldRaw(String field)` | `dynamic` | Current-bucket raw, non-stringified value |
| `Session.error(String field)` | `String?` | First current-bucket error for field |
| `Session.errors(String field)` | `List<String>` | All current-bucket errors for field |
| `Session.hasError(String field)` | `bool` | True if field has at least one current-bucket error |
| `Session.hasFlash` | `bool` | **Getter.** Any readable flash data this frame |
| `Session.tick()` | `void` | Promote next → current. Not auto-wired - attach at bootstrap (snippet above) |
| `Session.reset()` | `void` | Clear both buckets (testing) |
| `Session.setStore(SessionStore store)` | `void` | Swap backing store (testing) |

Top-level helpers (mirror Laravel's Blade API):

```dart
String? old(String field, [String? fallback]);
String? error(String field);
```

### Auto-flash on validation failure

`MagicFormData.validate()` calls `Session.flash(form.data)` automatically when client-side validation fails. Per-field validation errors are **not** auto-flashed - call `Session.flashErrors(...)` manually (e.g. from a server response) if you need `error('field')` to resolve after navigation. Typical flow:

```dart
// Submit view:
void _submit() {
  if (!form.validate()) return;  // on failure: data + errors are flashed
  form.process(() => controller.save(form.data));
}

// Next view (re-entered via MagicRoute.back or similar) repopulates:
class UserFormView extends MagicStatefulView<UserController> { ... }
class _UserFormViewState extends MagicStatefulViewState<UserController, UserFormView> {
  late final form = MagicFormData({
    'email': old('email') ?? '',
    'name': old('name') ?? '',
  }, controller: controller);

  @override Widget build(BuildContext context) => Column(children: [
    TextField(
      controller: form['email'],
      decoration: InputDecoration(errorText: error('email')),
    ),
  ]);
}
```

### Manual flash from a controller

```dart
Future<void> store(Map<String, dynamic> data) async {
  final response = await Http.post('/users', data: data);
  if (!response.successful) {
    Session.flash(data);
    Session.flashErrors(response.errors);
    MagicRoute.back();
    return;
  }
  // ...
}
```

### Testing

```dart
setUp(() {
  MagicApp.reset();
  Magic.flush();
  Session.reset();              // clear both buckets
});

test('flash survives one tick', () {
  Session.flash({'email': 'foo@bar.com'});
  Session.tick();
  expect(Session.old('email'), 'foo@bar.com');
  Session.tick();                // second tick - current bucket now empty
  expect(Session.old('email'), isNull);
});
```

## Storage Manager

File system abstraction for local disk operations. Supports multiple disks (local, public) and handles platform differences (mobile vs. web). Accessed via the `Storage` facade.

### Storage API

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `Storage.put(path, contents, {mimeType})` | `String path`, `dynamic contents`, `String? mimeType` | `Future<String>` | Store file contents (bytes, string, or MagicFile). |
| `Storage.get(path)` | `String path` | `Future<Uint8List?>` | Retrieve file as bytes or null if not found. |
| `Storage.getFile(path)` | `String path` | `Future<MagicFile?>` | Retrieve file as MagicFile with metadata. |
| `Storage.exists(path)` | `String path` | `Future<bool>` | Check if file exists. |
| `Storage.delete(path)` | `String path` | `Future<bool>` | Delete a file. |
| `Storage.url(path)` | `String path` | `Future<String>` | Get a displayable URL (file:// on mobile, blob: on web). |
| `Storage.download(path, {name})` | `String path`, `String? name` | `Future<void>` | Trigger download (share sheet on mobile and desktop, which needs `magic_picker`; browser dialog on web). |
| `Storage.disk([name])` | `String? name` | `StorageDisk` | Get a specific disk instance. |

### Usage

```dart
import 'package:magic/magic.dart';

// Store bytes
final imageBytes = await imageFile.readAsBytes();
await Storage.put('avatars/user-123.jpg', imageBytes, mimeType: 'image/jpeg');

// Store a MagicFile (for example one magic_picker returned)
await Storage.put('gallery/photo.jpg', picked);

// Retrieve as bytes
final bytes = await Storage.get('avatars/user-123.jpg');

// Retrieve as MagicFile
final file = await Storage.getFile('avatars/user-123.jpg');
if (file != null) {
  print('Name: ${file.name}');
  print('Is image: ${file.isImage}');
  final data = await file.readAsBytes();
}

// Check existence
if (await Storage.exists('avatars/user-123.jpg')) {
  print('Avatar already uploaded');
}

// Get displayable URL
final url = await Storage.url('avatars/user-123.jpg');
Image.network(url);  // Works on all platforms

// Delete
await Storage.delete('avatars/user-123.jpg');

// Download
await Storage.download('reports/monthly.pdf', name: 'report-march.pdf');

// Use a specific disk
await Storage.disk('public').put('uploads/file.pdf', bytes);
```

### Platform Behavior

| Method | Mobile/Desktop | Web |
|--------|----------------|-----|
| `put()` | Writes to file system | Stores Base64 in `localStorage` under `flutter.` + path |
| `url()` | Returns `file://` path | Returns `blob:` URL |
| `download()` | Hands the file to `LocalAdapterContract.downloadHandler` (the share sheet when `magic_picker` is registered; `UnsupportedError` otherwise) | Triggers browser download |

### Excluding a Disk from Backup

A local disk lives under the app's documents directory (`MagicPaths.appData()`, under the cache directory on tvOS, which the system may purge when storage runs low and never backs up, so keep only data the app can rebuild there, and in the run's own directory on flutter-tester), which iOS and macOS back up. `'exclude_from_backup': true` in the disk config marks the root with `kCFURLIsExcludedFromBackupKey` on the first path the disk resolves (iOS and macOS only; default `false`, a no-op elsewhere). A refused mark throws a `FileSystemException`.

```dart
'downloads': {
  'driver': 'local',
  'root': 'downloads',
  'exclude_from_backup': true,
},
```

### Cached Network Images

`MagicImage.of(url, {fallback, cacheWidth})` answers an `ImageProvider?` (null for no address) that reads the image from a copy on the device and fetches it once when none is held. The copies live on the local disk `images` (declare it in the app's `filesystems` config with `'exclude_from_backup': true`; `defaultFilesystemsConfig` carries the entry but `Magic.init` does not merge it by itself); `MagicImageCache(disk: 'x')` assigned to `MagicImageCache.instance` before the first draw uses another disk. A disk that cannot be opened is not an error: images draw with no copy kept, and one warning is logged.

```dart
final ImageProvider? poster = MagicImage.of(item.catalogueUrl, fallback: item.listedUrl, cacheWidth: 300);
```

- `fallback` is the stand-in: drawn at once when held, replaced by the address's picture when it lands, fetched and kept when the address fails. The address is asked again after `retryAfter` (5 minutes, constructor argument), sooner after a temporary failure.
- Failures: 404, 410, undecodable bytes, 401, 403, too large and not an image keep `retryAfter`. A timeout, socket error, 408, 429 or 5xx (also a raw `TimeoutException`/`IOException` from a custom `fetch`) keeps 2 s doubling to 60 s, sets `MagicImageException.retryIn`, and a still-listening `Image` loads again by itself. At most six connections per host.
- `cacheWidth` is part of the provider's identity and never upscales.
- The folder is capped at 300 MiB and trimmed LRU on the first use of a launch and after every quarter-cap of writes. `MagicImageCache.instance.clear()` empties it and keeps the root (sign-out; a no-op on the web).
- A fetched image the disk will not keep is drawn from memory (`MagicImageNotStored` carries the bytes) and is not remembered as a host failure; bytes that do not decode are refused for `retryAfter`.
- `MagicImageWire` refuses non-http(s), non-image bodies and bodies over 8 MiB; `MagicImageException` never carries the address.
- Web: a plain `NetworkImage`, no stand-in. Tests assign `MagicImageCache.instance = MagicImageCache(store: ..., fetch: ...)` and restore it in `tearDown`.

## Vault (Security Storage)

Hardware-backed secure storage for sensitive tokens, passwords, and keys. Uses `flutter_secure_storage` under the hood.

### Vault API

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `Vault.put(key, value)` | `String key`, `String value` | `Future<void>` | Store a string securely. |
| `Vault.get(key)` | `String key` | `Future<String?>` | Retrieve a string or null if not found. |
| `Vault.delete(key)` | `String key` | `Future<void>` | Delete a key. |
| `Vault.flush()` | - | `Future<void>` | Clear all stored data (WARNING: irreversible). |

### Usage

```dart
import 'package:magic/magic.dart';

// Store authentication token securely
final token = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...';
await Vault.put('auth:token', token);

// Retrieve
final storedToken = await Vault.get('auth:token');

// Check before use
if (storedToken != null) {
  // Use token
}

// Delete on logout
await Vault.delete('auth:token');

// Wipe all sensitive data
await Vault.flush();
```

### Platform Notes

- **iOS**: Uses Keychain.
- **Android**: Uses EncryptedSharedPreferences.
- **Web**: Uses the browser's storage through `flutter_secure_storage` (not hardware-backed).
- **`flutter run -d flutter-tester`** (debug only): a plain-text file, `magic_vault.json`, mode 600 (not on Windows), in the directory `flutter run` makes for that run in the system temp directory. It survives a hot restart, a new run starts empty, and `flutter run` deletes it when it ends; a kill or a closed terminal leaves it behind. Use test accounts only. Decided by `MagicPlatform.isFlutterTester`, never by a failed plugin call.

## Carbon (Date Manipulation)

Laravel-style fluent date wrapper around Jiffy for parsing, formatting, and manipulating dates.

### Carbon API

#### Constructors

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `Carbon.now([timezone])` | `String? timezone` | `Carbon` | Current date/time (optionally in specific timezone). |
| `Carbon.parse(dateString)` | `String dateString` | `Carbon` | Parse a date string (flexible formats). |
| `Carbon.fromDateTime(dateTime)` | `DateTime dateTime` | `Carbon` | Wrap a DateTime. |
| `Carbon.create({...})` | Year, month, day, hour, minute, second, millisecond | `Carbon` | Create from parts. |

#### Testing

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `Carbon.setTestNow([testNow])` | `Carbon? testNow` | `void` | Freeze the clock to `testNow`; no argument (or `null`) clears the freeze. Covers `now()`, `isToday/isYesterday/isTomorrow`, `isFuture/isPast`, and argument-less `diffForHumans()`. Static: clear it in `tearDown`. |
| `Carbon.hasTestNow()` | none | `bool` | Whether the clock is currently frozen. |

#### Getters

| Property | Type | Description |
|:---------|:-----|:------------|
| `year` | `int` | Year value. |
| `month` | `int` | Month (1-12). |
| `day` | `int` | Day of month. |
| `hour` | `int` | Hour (0-23). |
| `minute` | `int` | Minute (0-59). |
| `second` | `int` | Second (0-59). |
| `dayOfWeek` | `int` | Day of week (1=Monday, 7=Sunday). |
| `dayOfYear` | `int` | Day of year (1-366). |
| `weekOfYear` | `int` | Week number in year. |
| `daysInMonth` | `int` | Days in current month. |
| `quarter` | `int` | Quarter (1-4). |
| `toDateTime` | `DateTime` | Underlying DateTime, a `TZDateTime` in a named zone. |

#### Manipulation (All return new Carbon instance)

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `add(duration)` | `Duration duration` | `Carbon` | Add an exact amount of time (`Duration(days: 1)` is 24 hours). |
| `subtract(duration)` | `Duration duration` | `Carbon` | Subtract an exact amount of time. |
| `addDays(count)` | `int count` | `Carbon` | Same time of day N dates later, also across a clock change. Build a list of days with this, never with `add(Duration(days: n))`. |
| `addWeeks(count)` | `int count` | `Carbon` | Same time of day N weeks later. |
| `addMonths(count)` | `int count` | `Carbon` | Add N months. |
| `addYears(count)` | `int count` | `Carbon` | Add N years. |
| `addHours(count)` | `int count` | `Carbon` | Add N hours. |
| `addMinutes(count)` | `int count` | `Carbon` | Add N minutes. |
| `addSeconds(count)` | `int count` | `Carbon` | Add N seconds. |
| `subDays(count)` | `int count` | `Carbon` | Same time of day N dates earlier. |
| `subWeeks(count)` | `int count` | `Carbon` | Same time of day N weeks earlier. |
| `subMonths(count)` | `int count` | `Carbon` | Subtract N months. |
| `subYears(count)` | `int count` | `Carbon` | Subtract N years. |
| `subHours(count)` | `int count` | `Carbon` | Subtract N hours. |
| `subMinutes(count)` | `int count` | `Carbon` | Subtract N minutes. |
| `subSeconds(count)` | `int count` | `Carbon` | Subtract N seconds. |

#### Boundaries

| Method | Return Type | Description |
|:-------|:------------|:------------|
| `startOfDay()` | `Carbon` | 00:00:00 of this day. |
| `endOfDay()` | `Carbon` | 23:59:59.999 of this day. |
| `startOfWeek()` | `Carbon` | Start of week (Monday). |
| `endOfWeek()` | `Carbon` | End of week (Sunday). |
| `startOfMonth()` | `Carbon` | First day of month at 00:00:00. |
| `endOfMonth()` | `Carbon` | Last day of month at 23:59:59. |
| `startOfYear()` | `Carbon` | January 1 at 00:00:00. |
| `endOfYear()` | `Carbon` | December 31 at 23:59:59. |
| `setTimezone(timezone)` | `Carbon` | The same instant in another zone; every later step stays in it. |

#### Formatting

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `format(pattern)` | `String pattern` | `String` | Format using intl patterns (e.g., 'yyyy-MM-dd HH:mm:ss'). |
| `toIso8601String()` | - | `String` | ISO 8601 format. |
| `toDateString()` | - | `String` | yyyy-MM-dd. |
| `toTimeString()` | - | `String` | HH:mm:ss. |
| `toDateTimeString()` | - | `String` | yyyy-MM-dd HH:mm:ss. |
| `diffForHumans([other])` | `Carbon? other` | `String` | Human-readable diff (e.g., "2 hours ago"). |
| `shortDiffForHumans([other])` | `Carbon? other` | `String` | Compact ladder for dense tables/list rows: seconds through years (`'14m ago'`, `'1mo ago'` for a truncated 30-day month, `'5m from now'`, `'Just now'` under 1s). Each unit and wrapper resolves through `Lang` (`time.units_short.*`, `time.ago`, `time.from_now`, `time.just_now`) with an English literal fallback. |

#### Comparison & Checking

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `isAfter(other)` | `Carbon other` | `bool` | Check if after another date. |
| `isBefore(other)` | `Carbon other` | `bool` | Check if before another date. |
| `isSame(other, [unit])` | `Carbon other`, `Unit unit` | `bool` | Check if same day/month/year, in the zone of `this`. |
| `isBetween(start, end, [unit])` | `Carbon start`, `Carbon end`, `Unit unit` | `bool` | Check if between two dates. |
| `isToday()` | - | `bool` | Check if this is today. |
| `isYesterday()` | - | `bool` | Check if this is yesterday. |
| `isTomorrow()` | - | `bool` | Check if this is tomorrow. |
| `isFuture()` | - | `bool` | Check if in the future. |
| `isPast()` | - | `bool` | Check if in the past. |
| `isWeekend()` | - | `bool` | Saturday or Sunday. |
| `isWeekday()` | - | `bool` | Monday through Friday. |
| `isLeapYear()` | - | `bool` | Check if leap year. |

#### Diff

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `diffInDays(other)` | `Carbon other` | `int` | Whole calendar days by date and time of day, in the zone of `this`; 23 or 25 hours from midnight to midnight is 1. |
| `diffInHours(other)` | `Carbon other` | `int` | Hours between dates. |
| `diffInMinutes(other)` | `Carbon other` | `int` | Minutes between dates. |
| `diffInSeconds(other)` | `Carbon other` | `int` | Seconds between dates. |
| `diffInMonths(other)` | `Carbon other` | `int` | Months between dates. |
| `diffInYears(other)` | `Carbon other` | `int` | Years between dates. |

### Usage

```dart
import 'package:magic/magic.dart';

// Create instances
final now = Carbon.now();
final parsed = Carbon.parse('2024-03-15');
final specific = Carbon.create(year: 2024, month: 3, day: 15, hour: 14, minute: 30);

// Manipulation (all return new instances)
final tomorrow = now.addDay();
final nextWeek = now.addWeeks(1);
final lastMonth = now.subMonths(1);

// Boundaries
final endOfMonth = now.endOfMonth();
final startOfYear = now.startOfYear();

// Formatting
print(now.format('MMMM dd, yyyy'));     // "March 24, 2024"
print(now.toDateTimeString());          // "2024-03-24 14:30:00"
print(now.diffForHumans());             // "just now"

// Comparison
if (parsed.isBefore(now)) {
  print('Event is in the past');
}

if (now.isToday()) {
  print('Today is the day!');
}

// Diff
final days = now.diffInDays(parsed);
print('Days between: $days');

// Timezone handling
final ny = now.setTimezone('America/New_York');
final tokyo = now.setTimezone('Asia/Tokyo');
```

## Launch (URL Launcher)

Context-free facade for opening URLs, emails, phone calls, SMS, and settings screens. Built on `url_launcher` and `app_settings`.

> **Warning**: `LaunchServiceProvider` is not auto-registered. Add `(app) => LaunchServiceProvider(app)` to `config/app.dart`.

### Launch API

| Method | Parameters | Return Type | Description |
|:-------|:-----------|:------------|:------------|
| `Launch.url(url, {mode, webOnlyWindowName})` | `String url`, `LaunchMode? mode`, `String? webOnlyWindowName` | `Future<bool>` | Open URL in external app or in-app browser; the window name is the web browsing context (`_self` for a download opened after an `await`). |
| `Launch.email(address, {subject, body})` | `String address`, `String? subject`, `String? body` | `Future<bool>` | Open email client pre-filled. |
| `Launch.phone(number)` | `String number` | `Future<bool>` | Open phone dialer. |
| `Launch.sms(number, {body})` | `String number`, `String? body` | `Future<bool>` | Open SMS app pre-filled. |
| `Launch.canLaunch(url)` | `String url` | `Future<bool>` | Check if device can handle URL scheme. |
| `Launch.canOpenSettings` | none (getter) | `bool` | True on iOS and Android only: false on web, tvOS, `flutter-tester` and desktop. Hide the button behind it. |
| `Launch.settings([target])` | `LaunchSettings target = LaunchSettings.app` | `Future<bool>` | Open this app's settings page, or `LaunchSettings.connection` (Android wireless settings; iOS opens the app page). Never import `app_settings` in an app. |
| `Launch.fake({canOpenSettings})` | `bool canOpenSettings = true` | `FakeLaunchService` | **Testing.** Opens nothing; `assertOpenedSettings(target)`, `openedSettings`. `Launch.unfake()` restores. |

### Usage

```dart
import 'package:magic/magic.dart';

// Open a URL
await Launch.url('https://flutter.dev');

// Open in in-app browser
await Launch.url(
  'https://flutter.dev',
  mode: LaunchMode.inAppWebView,
);

// Send email with pre-filled fields
await Launch.email(
  'support@example.com',
  subject: 'Bug Report',
  body: 'I found an issue with...',
);

// Call
await Launch.phone('+1-800-555-0123');

// Send SMS
await Launch.sms('+1-800-555-0123', body: 'On my way!');

// Check before launching
if (await Launch.canLaunch('tel:+1-800-555-0123')) {
  await Launch.phone('+1-800-555-0123');
}

// Settings screens
if (Launch.canOpenSettings) {
  await Launch.settings();
}
```

### Error Handling

All methods return `false` on failure and log via `Log`. They never throw exceptions. Empty strings return `false` immediately.

### URL Schemes

For `canLaunch()` to work on iOS 9+ and Android 11+, declare schemes in native manifest:

**iOS (Info.plist)**:
```xml
<key>LSApplicationQueriesSchemes</key>
<array>
  <string>tel</string>
  <string>sms</string>
  <string>mailto</string>
</array>
```

**Android (AndroidManifest.xml)**:
```xml
<queries>
  <intent>
    <action android:name="android.intent.action.DIAL" />
  </intent>
  <intent>
    <action android:name="android.intent.action.SENDTO" />
  </intent>
</queries>
```

## MagicFile

`MagicFile` stays in core (`package:magic/magic.dart`); the picker that produces one moved to `magic_picker` (see the `magic-picker` skill).

```dart
// Properties
file.name;           // File name
file.path;           // File path
file.size;           // File size in bytes
file.mimeType;       // MIME type
file.isImage;        // true if image
file.isVideo;        // true if video
file.extension;      // File extension (lowercase, no dot)

// Methods
await file.readAsBytes();                    // Read file bytes (null when unreadable)
await file.store('avatars/user.jpg');        // Store at an exact path, optional {disk}
await file.storeAs('avatars');               // Store as {directory}/{timestamp}_{name}, optional {disk}

// Static
MagicFile.mimeTypeFor('report.pdf');         // 'application/pdf' by the extension, null when unknown
```

`toXFile` / `fromXFile` and the `image_picker`, `file_picker` and `share_plus` re-exports are gone from core; converting to and from `XFile` belongs to the `magic-picker` skill.

## Extracted layers

Core 1.0.0 no longer carries the encryption, picker, broadcasting and SQLite layers. Each is a plugin package with its own agent skill:

| Layer | Package | Skill |
|:------|:--------|:------|
| Encryption (`Crypt`, `key:generate`) | `magic_encryption` | `magic-encryption` |
| Picker (`Pick`, `Storage.download` share handler) | `magic_picker` | `magic-picker` |
| Broadcasting (`Echo`, `ListensToBroadcasts`, `BroadcastListeners`, `AuthChannelSubscription`) | `magic_socket` | `magic-socket` |
| SQLite (`DB`, `Schema`, migrations, factories, seeders, `SyncFeed`, `SyncLedger`) | `magic_local_storage` | `magic-local-storage` |

## Key Gotchas

- **Cache**: `remember<T>()` returns cached value directly (not awaited) if it exists; only awaits callback on miss.
- **Events**: Listeners run sequentially. If one throws, others still execute. Errors are logged, not re-thrown.
- **Logging**: `Log.channel(name)` returns a `LoggerDriver` resolved via `LogManager.driver(name)`, enabling per-channel logging.
- **Lang**: `trans()` is a shorthand for `Lang.get()` and `transChoice()` for `Lang.choice()`. Translations must be loaded before first use. A sentence with a number needs `transChoice`; the plural index is the current locale's, and many languages have only one form.
- **Storage**: `put()` returns the path, `get()` returns raw bytes. Use `getFile()` for metadata.
- **Vault**: Async operations. May fail if hardware keystore is locked (e.g., on first boot before PIN unlock).
- **Carbon**: All manipulation methods return NEW instances; original is immutable.
- **Launch**: Never throws; always returns bool. Register `LaunchServiceProvider` manually.
- **Extracted**: `Crypt`, `Pick`, `Echo`, `DB`, `Schema` and the sync skeleton are not in core 1.0.0; see Extracted layers above.
