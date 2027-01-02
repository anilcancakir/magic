# Magic Framework: Facades API Reference

All facades are available after `await Magic.init()` completes. Import: `package:magic/magic.dart`.

---

## Contents

- [Auth](#auth)
- [Cache](#cache)
- [Config](#config)
- [Event](#event)
- [Gate](#gate)
- [Http](#http)
- [Lang](#lang)
- [Launch](#launch)
- [Session](#session)
- [Log](#log)
- [Route](#route)
- [Storage](#storage)
- [Vault](#vault)
- [Gotchas](#gotchas)

The facades of the extracted layers live in plugin packages and are documented by their own skills: the encryption facade in the `magic-encryption` skill, the picker facade in `magic-picker`, the broadcasting facade in `magic-socket`, and the SQLite database and schema facades in `magic-local-storage`.

## Auth

Proxies calls to the default guard via the `AuthManager` singleton.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Auth.login(Map<String, dynamic> data, Authenticatable user)` | `Future<void>` | Store credentials and set the authenticated user. |
| `Auth.logout()` | `Future<void>` | Clear stored credentials and user from memory. |
| `Auth.check()` | `bool` | True if user is authenticated. |
| `Auth.guest` | `bool` | **Getter.** True if user is not authenticated. |
| `Auth.user<T extends Model>()` | `T?` | Get the current user; null if unauthenticated. |
| `Auth.id()` | `dynamic` | Primary key of the authenticated user. |
| `Auth.restore()` | `Future<void>` | Restore session from secure storage on app boot. |
| `Auth.hasToken()` | `Future<bool>` | Check if a stored token exists. |
| `Auth.getToken()` | `Future<String?>` | Read the stored token. |
| `Auth.refreshToken()` | `Future<bool>` | Manually refresh the token; returns success flag. False also when nobody answered: do not sign out on it. |
| `Auth.refreshUser<T extends Model>()` | `Future<T?>` | Read the user again from the backend after a server-side change; null when nothing was applied. Notifies once, dispatches `AuthRestored`. A 401 or 403 signs out, except a 401 whose token refresh nobody answered, which keeps the user. |
| `Auth.replaceUser(Authenticatable user)` | `Future<bool>` | Put the user a write answered in place of the signed-in one and cache it. False when nobody or another account is signed in, a sign-in is storing its token or a sign-out is running. Notifies once, no `AuthRestored`. |
| `Auth.registerModel<T>(Authenticatable Function(Map<String, dynamic>) factory)` | `void` | Alias for `manager.setUserFactory()`. |
| `Auth.guard([String? name])` | `Guard` | Access a named guard; defaults to default guard. |
| `Auth.manager` | `AuthManager` | Underlying manager for advanced configuration. |
| `Auth.manager.setUserFactory(Authenticatable Function(Map<String, dynamic>) f)` | `void` | **Required** in `ServiceProvider.boot()` - auth won't work without it. |
| `Auth.manager.extend(String name, Guard Function(Map) f)` | `void` | Register a custom authentication guard. |
| `Auth.stateNotifier` | `ValueNotifier<int>` | **Getter.** Bumps on every login/logout/restore - use in layout widgets to rebuild reactively. |
| `Auth.fake({Authenticatable? user})` | `FakeAuthManager` | **Testing.** Swap real `AuthManager` with `FakeAuthManager`. Pass `user` to pre-authenticate. Returns fake for assertions (`assertLoggedIn`, `assertLoggedOut`, `assertLoginAttempted`, `assertLoginCount`, `assertUserRefreshCount`). |
| `Auth.unfake()` | `void` | **Testing.** Remove fake and restore real `AuthManager`. Call in `tearDown`. |

```dart
import 'package:magic/magic.dart';

// In your ServiceProvider.boot():
Auth.manager.setUserFactory(User.fromMap);

// On login:
final response = await Http.post('/login', data: credentials);
final user = User.fromMap(response['data']['user']);
await Auth.login({'token': response['data']['token']}, user);

// Guard check:
if (Auth.check()) {
  final user = Auth.user<User>();
}

// Reactive rebuild:
Auth.stateNotifier.addListener(() => setState(() {}));

// On boot:
await Auth.restore();
if (Auth.guest) Route.to('/login');
```

---

## Cache

Resolves `Magic.make<CacheManager>('cache')`.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Cache.put(String key, dynamic value, {Duration? ttl})` | `Future<void>` | Store item; without `ttl` it expires after the configured `cache.ttl` (3600 seconds). |
| `Cache.forever(String key, dynamic value)` | `Future<void>` | Store item with no expiry, until `forget` or `flush`. A custom driver needs the `StoresForever` contract, else `UnsupportedError`. |
| `Cache.get(String key, {dynamic defaultValue})` | `dynamic` | Retrieve item; returns `defaultValue` if missing or expired. |
| `Cache.has(String key)` | `bool` | Synchronous existence check. |
| `Cache.forget(String key)` | `Future<void>` | Remove a single cache item. |
| `Cache.flush()` | `Future<void>` | Clear all items from the current cache driver. |
| `Cache.remember<T>(String key, Duration ttl, Future<T> Function() callback)` | `Future<T>` | Return cached value or execute callback, store, and return. |
| `Cache.fake()` | `FakeCacheManager` | **Testing.** Swap real `CacheManager` with in-memory `FakeCacheManager` that records operations. Returns fake for assertions (`assertHas`, `assertMissing`, `assertPut`). |
| `Cache.unfake()` | `void` | **Testing.** Remove fake and restore real `CacheManager`. Call in `tearDown`. |

```dart
import 'package:magic/magic.dart';

await Cache.put('users', userList, ttl: Duration(minutes: 5));

final users = await Cache.remember('users', Duration(minutes: 5), () async {
  return await Http.get('/users');
});

if (Cache.has('users')) {
  final cached = Cache.get('users');
}

await Cache.forget('users');
await Cache.flush();
```

---

## Config

Resolves `MagicApp.config` → `ConfigRepository`. Dot-notation throughout.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Config.get<T>(String key, [T? defaultValue])` | `T?` | Dot-notation read; returns `defaultValue` if missing. |
| `Config.getOrFail<T>(String key)` | `T` | Throws if key is not found. |
| `Config.set(String key, dynamic value)` | `void` | Runtime configuration override. |
| `Config.has(String key)` | `bool` | Check if a key exists. |
| `Config.all()` | `Map<String, dynamic>` | Return entire config as a map. |
| `Config.merge(Map<String, dynamic> config)` | `void` | Deep-merge new values into existing config. |
| `Config.prepend(String key, dynamic value)` | `void` | Prepend value to an array config entry. |
| `Config.push(String key, dynamic value)` | `void` | Append value to an array config entry. |
| `Config.forget(String key)` | `void` | Remove a config key. |
| `Config.flush()` | `void` | Clear all configuration. |
| `Config.repository` | `ConfigRepository` | Access the underlying repository directly. |

```dart
import 'package:magic/magic.dart';

final guard  = Config.get<String>('auth.defaults.guard');
final debug  = Config.get('app.debug', false);
final secret = Config.getOrFail<String>('app.key');

Config.set('cache.ttl', 3600);
Config.merge({'services': {'stripe': {'key': 'sk_live_...'}}});
```

---

## Event

Dispatches via `EventDispatcher.instance`. The `Event` facade exposes `dispatch()`, `listen<T>()` and `listenAny()`; the dispatcher itself registers listener factories directly.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Event.dispatch(MagicEvent event)` | `Future<void>` | Trigger an event to all registered listeners. |
| `Event.listen<T extends MagicEvent>(MagicListener Function() factory)` | `void` | Register a listener without an `AppEventServiceProvider.listen` mapping; `T` must be named explicitly. Call in `ServiceProvider.register()`, not `boot()` (a guard can dispatch `AuthLogin` during `AuthServiceProvider.boot`). |
| `EventDispatcher.instance.register(Type eventType, List<MagicListener Function()> factories)` | `void` | Register listener factories for an event type directly (what `Event.listen` calls under the hood). |

```dart
import 'package:magic/magic.dart';

// Define event
class UserRegistered extends MagicEvent {
  final User user;
  UserRegistered(this.user);
}

// Register listeners in ServiceProvider.boot():
EventDispatcher.instance.register(UserRegistered, [
  () => SendWelcomeEmailListener(),
  () => CreateUserProfileListener(),
]);

// Dispatch from anywhere:
await Event.dispatch(UserRegistered(user));
```

---

## Gate

Uses a `GateManager` singleton. `AbilityCallback = Function`, `BeforeCallback = bool? Function(Model user, String ability)`.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Gate.define(String ability, AbilityCallback callback)` | `void` | Register a permission check. Callback receives `(Authenticatable? user, [dynamic args])`. |
| `Gate.before(BeforeCallback callback)` | `void` | Global interceptor; return `true` to allow, `false` to deny, `null` to continue. |
| `Gate.allows(String ability, [dynamic arguments])` | `bool` | True if current user has the ability. |
| `Gate.denies(String ability, [dynamic arguments])` | `bool` | Inverse of `allows()`. |
| `Gate.check(String ability, [dynamic arguments])` | `bool` | Alias for `allows()`. |
| `Gate.allowsAny(List<String> abilities, [dynamic arguments])` | `bool` | True if **any** listed ability passes. Short-circuits on first pass. |
| `Gate.allowsAll(List<String> abilities, [dynamic arguments])` | `bool` | True only if **all** listed abilities pass. Short-circuits on first failure. |
| `Gate.has(String ability)` | `bool` | Check if an ability has been defined. |
| `Gate.abilities` | `List<String>` | **Getter.** All defined ability names. |
| `Gate.flush()` | `void` | Remove all abilities (primarily for testing). |
| `Gate.manager` | `GateManager` | Access the underlying manager. |

```dart
import 'package:magic/magic.dart';

// In ServiceProvider.boot():
Gate.before((user, ability) {
  if ((user as User).isAdmin) return true;
  return null;
});

Gate.define('edit-post', (user, post) =>
    (user as User).id == (post as Post).userId);

// In UI / controllers:
if (Gate.allows('edit-post', post)) showEditButton();
if (Gate.denies('delete-post', post)) showAccessDenied();
```

---

## Http

Resolves `Magic.make<NetworkDriver>('network')`.

**RESTful resource helpers** map directly onto REST conventions:

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Http.index(String resource, {Map<String, dynamic>? filters, Map<String, String>? headers})` | `Future<MagicResponse>` | GET /resource |
| `Http.show(String resource, String id, {Map<String, String>? headers})` | `Future<MagicResponse>` | GET /resource/{id} |
| `Http.store(String resource, Map<String, dynamic> data, {Map<String, String>? headers})` | `Future<MagicResponse>` | POST /resource |
| `Http.update(String resource, String id, Map<String, dynamic> data, {Map<String, String>? headers})` | `Future<MagicResponse>` | PUT /resource/{id} |
| `Http.destroy(String resource, String id, {Map<String, String>? headers})` | `Future<MagicResponse>` | DELETE /resource/{id} |

**Raw HTTP methods:**

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Http.get(String url, {Map<String, dynamic>? query, Map<String, String>? headers})` | `Future<MagicResponse>` | GET with optional query params. |
| `Http.post(String url, {dynamic data, Map<String, String>? headers})` | `Future<MagicResponse>` | POST with body. |
| `Http.put(String url, {dynamic data, Map<String, String>? headers})` | `Future<MagicResponse>` | PUT with body. |
| `Http.patch(String url, {dynamic data, Map<String, String>? headers})` | `Future<MagicResponse>` | PATCH with body. |
| `Http.bytes(String url, {Map<String, dynamic>? query, Map<String, String>? headers})` | `Future<MagicResponse>` | GET of a binary answer: `response.bytes` on 2xx, errors decoded as JSON. Also a `PendingRequest` verb. |
| `Http.online` | `ValueListenable<bool>` | Getter. False after a `connection` or `timeout` failure until the next answer. Not a network check. |
| `Http.delete(String url, {dynamic data, Map<String, dynamic>? query, Map<String, String>? headers})` | `Future<MagicResponse>` | DELETE, with an optional body and query params. |
| `Http.timeout(Duration duration)` | `PendingRequest` | Limit for one request; call a verb on it. |
| `Http.retry(int times, {Duration? delay})` | `PendingRequest` | Total attempts of a `get` or `bytes`; any other verb after it throws a `StateError`. |
| `Http.withoutSession` | `PendingRequest` | Getter. A public sign-in sent while a session is open: no token attached, its 401 neither refreshes nor signs out. |
| `Http.upload(String url, {required Map<String, dynamic> data, required Map<String, dynamic> files, Map<String, String>? headers})` | `Future<MagicResponse>` | Multipart file upload. |

**Testing utilities:**

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Http.fake([dynamic stubs])` | `FakeNetworkDriver` | Swap real driver for testing. No args = all 200. Map = URL pattern stubs (`*` wildcard). `FakeRequestHandler` = callback stub. |
| `Http.response([dynamic data, int statusCode = 200])` | `MagicResponse` | Build a stub response. Use as values in the `fake()` stubs map. |
| `Http.failure(MagicNetworkFailure kind)` | `MagicResponse` | Stub a request nobody answered (status `0`). `fake.stubSequence(pattern, [...])` answers a list in order. |
| `Http.unfake()` | `void` | Restore real driver. Call in `tearDown`. |

```dart
import 'package:magic/magic.dart';

// RESTful
final list   = await Http.index('/users', filters: {'role': 'admin'});
final single = await Http.show('/users', '42');
final created = await Http.store('/users', {'name': 'Alice', 'email': 'alice@example.com'});
await Http.update('/users', '42', {'name': 'Alicia'});
await Http.destroy('/users', '42');

// Raw
final response = await Http.get('/search', query: {'q': 'flutter'});
if (response.successful) print(response.data);

// Upload
final file = await Storage.getFile('avatars/user.jpg');
await Http.upload('/avatars', data: {'user_id': '1'}, files: {'avatar': file});
```

---

## Lang

Resolves `Translator.instance`.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Lang.get(String key, [Map<String, dynamic>? replace])` | `String` | Translate key with optional `:placeholder` replacements. |
| `Lang.choice(String key, int number, [Map<String, dynamic>? replace])` | `String` | Pluralize a pipe-separated line by the CURRENT locale's rules, not English's. `:count` is filled from `number`. |
| `Lang.has(String key)` | `bool` | Check if translation key exists. |
| `Lang.setLocale(Locale locale, {bool reload = true, bool remember = false})` | `Future<void>` | Change active locale; triggers `Magic.reload()` by default. `remember: true` stores the locale in the `Vault` (`localization.remember_key`, default `magic_locale`) so the next boot applies it before auto-detection; a switch a newer one superseded is not stored, and a failed write still reloads the app, then rethrows. Needs `VaultServiceProvider`. |
| `Lang.forgetLocale()` | `Future<void>` | Clear the remembered locale; the current locale stays, the next boot auto-detects or uses `localization.locale` again. |
| `Lang.detectLocale()` | `Locale` | Best-match from device locale without changing active locale. |
| `Lang.detectAndSetLocale()` | `Future<Locale>` | Detect and apply best-match locale. |
| `Lang.setSupportedLocales(List<Locale> locales)` | `void` | Register supported locales. |
| `Lang.addSource(String package, TranslationLoader loader)` | `void` | Register a package catalogue under the host's. Keys stay flat; per locale the host beats every package, and between packages the later registration wins. Re-registering a package replaces its loader in place. Read a package's JSON with `JsonAssetLoader.package`, or its own `en.json` outranks the host's fallback strings. Call from a provider's `register()`; added after load, it shows from the next load. |
| `Lang.addListener(VoidCallback listener)` | `void` | Subscribe to locale change events. |
| `Lang.removeListener(VoidCallback listener)` | `void` | Unsubscribe from locale change events. |
| `Lang.current` | `Locale` | **Getter.** Active locale. |
| `Lang.isLoaded` | `bool` | **Getter.** True if translations are loaded. |
| `Lang.supportedLocales` | `List<Locale>` | **Getter.** Registered supported locales. |
| `Lang.delegate` | `LocalizationsDelegate<Translator>` | Flutter localization delegate for `MaterialApp`. |
| `trans(String key, [Map<String, dynamic>? replace])` | `String` | Global helper - alias for `Lang.get()`. |

```dart
import 'package:magic/magic.dart';

// In translation JSON: {"greeting": "Hello, :name!"}
final msg = Lang.get('greeting', {'name': 'Alice'}); // "Hello, Alice!"
final msg = trans('auth.failed');

await Lang.setLocale(Locale('tr'));
await Lang.setLocale(Locale('tr'), remember: true); // survives a restart
await Lang.forgetLocale();                           // back to auto-detect next boot
await Lang.detectAndSetLocale();
```

---

## Launch

Resolves `Magic.make<LaunchService>('launch')`. Requires `LaunchServiceProvider` - not auto-registered. All methods return `false` on failure; they never throw.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Launch.url(String url, {LaunchMode mode = LaunchMode.externalApplication, String? webOnlyWindowName})` | `Future<bool>` | Open URL in external app or in-app WebView. `webOnlyWindowName: '_self'` on the web for a download opened after an `await` (Safari blocks the new window and the launcher still answers `true`). |
| `Launch.email(String address, {String? subject, String? body})` | `Future<bool>` | Open email client pre-filled with address/subject/body. |
| `Launch.phone(String number)` | `Future<bool>` | Open device phone dialer. |
| `Launch.sms(String number, {String? body})` | `Future<bool>` | Open SMS app pre-filled with number/body. |
| `Launch.canLaunch(String url)` | `Future<bool>` | Check if the device can handle the URL scheme. |
| `Launch.canOpenSettings` | `bool` | True on iOS and Android only: false on web, tvOS, `flutter-tester` and desktop. |
| `Launch.settings([LaunchSettings target = LaunchSettings.app])` | `Future<bool>` | Open this app's settings page, or `LaunchSettings.connection` (Android wireless settings; iOS has no public way there and opens the app page). False without a plugin call where `canOpenSettings` is false. |
| `Launch.fake({bool canOpenSettings = true})` | `FakeLaunchService` | **Testing.** Opens nothing; records settings targets (`assertOpenedSettings(target)`, `openedSettings`); other launches answer true, or false for input the real service refuses (an empty string). |
| `Launch.unfake()` | `void` | **Testing.** Restore the registered binding. |

```dart
import 'package:magic/magic.dart';

await Launch.url('https://flutter.dev');
await Launch.url('https://example.com', mode: LaunchMode.inAppWebView);
await Launch.email('support@example.com', subject: 'Bug', body: 'Details...');
await Launch.phone('+1234567890');
await Launch.sms('+1234567890', body: 'On my way!');

if (await Launch.canLaunch('tel:+1234567890')) {
  await Launch.phone('+1234567890');
}
```

---

## Session

Laravel-style flash store. Data written via `flash()` / `flashErrors()` lives in a **next** bucket and is promoted to **current** when the app calls `Session.tick()`. The router does not tick automatically - wire a routerDelegate listener gated on changes of the delegate's `currentConfiguration` after `Magic.init()` (see example below). Each value survives exactly one hop.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Session.flash(Map<String, dynamic> input)` | `void` | Flash input values for the next request (merged). |
| `Session.flashErrors(Map<String, List<String>> errors)` | `void` | Flash validation errors for the next request (merged). |
| `Session.old(String field, [String? fallback])` | `String?` | Read flashed input as string. Returns `fallback` only if the key was **never** flashed; explicit null flash returns `null`. |
| `Session.oldRaw(String field)` | `dynamic` | Read the raw, non-stringified flashed value. |
| `Session.error(String field)` | `String?` | First flashed error for field, or `null`. |
| `Session.errors(String field)` | `List<String>` | All flashed errors for field. |
| `Session.hasError(String field)` | `bool` | True if the field has at least one flashed error. |
| `Session.hasFlash` | `bool` | **Getter.** Any flash data readable this frame. |
| `Session.tick()` | `void` | Promote `_next` → `_current`. Not called automatically - wire it once at bootstrap via a routerDelegate listener gated on actual location changes; call manually in tests. |
| `Session.reset()` | `void` | Clear both buckets (testing). |
| `Session.store` | `SessionStore` | Underlying store (for direct inspection). |
| `Session.setStore(SessionStore store)` | `void` | Swap the backing store (testing). |

Top-level helpers (mirror Laravel's Blade API):

```dart
String? old(String field, [String? fallback]);
String? error(String field);
```

```dart
import 'package:magic/magic.dart';

// In main(), after `await Magic.init()` (call once: Magic does not tick Session automatically).
// A provider's boot() is too early: reading routerConfig there builds the router before the routes exist.
// Compare the delegate's configuration: it is set before listeners run, while
// currentLocation only changes when the new page builds, one notification late.
final delegate = MagicRouter.instance.routerConfig.routerDelegate;
var lastConfiguration = delegate.currentConfiguration;
delegate.addListener(() {
  final current = delegate.currentConfiguration;
  if (current != lastConfiguration) {
    Session.tick();
    lastConfiguration = current;
  }
});

// Controller flashes on validation failure:
Session.flash({'email': form.get('email')});
Session.flashErrors({'email': ['The email is already taken.']});
MagicRoute.back();

// Next view repopulates:
TextField(controller: TextEditingController(text: old('email')));
Text(error('email') ?? '');
if (Session.hasError('email')) showErrorIcon();
```

`MagicFormData.validate()` auto-flashes `form.data` on failure (but not per-field errors - call `Session.flashErrors(...)` manually when you need `error('field')` to resolve after navigating back).

---

## Log

Resolves `Magic.make<LogManager>('log')`. Supports all RFC 5424 levels.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Log.emergency(String message, [dynamic context])` | `void` | System is unusable. |
| `Log.alert(String message, [dynamic context])` | `void` | Action must be taken immediately. |
| `Log.critical(String message, [dynamic context])` | `void` | Critical conditions. |
| `Log.error(String message, [dynamic context])` | `void` | Runtime error; pass exception as context. |
| `Log.warning(String message, [dynamic context])` | `void` | Exceptional but non-error occurrences. |
| `Log.notice(String message, [dynamic context])` | `void` | Normal but significant events. |
| `Log.info(String message, [dynamic context])` | `void` | Interesting events. |
| `Log.debug(String message, [dynamic context])` | `void` | Detailed debug information. |
| `Log.log(String level, String message, [dynamic context])` | `void` | Log at an arbitrary level string. |
| `Log.channel(String name)` | `LoggerDriver` | Get a named log channel driver. |
| `Log.fake()` | `FakeLogManager` | **Testing.** Swap real `LogManager` with `FakeLogManager` that captures entries in memory (no console output). Returns fake for assertions (`assertLogged`, `assertLoggedError`, `assertNothingLogged`, `assertLoggedCount`). |
| `Log.unfake()` | `void` | **Testing.** Remove fake and restore real `LogManager`. Call in `tearDown`. |

```dart
import 'package:magic/magic.dart';

Log.info('User logged in', {'id': userId});
Log.error('Payment failed', {'error': e.toString(), 'trace': s.toString()});
Log.debug('Query executed', {'sql': sql, 'bindings': params});
```

---

## Route

The facade class is `MagicRoute`. Resolves `MagicRouter.instance`.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `MagicRoute.page(String path, Function handler)` | `RouteDefinition` | Register a page route; returns definition for fluent chaining. |
| `MagicRoute.notFound(Widget Function(String path) handler)` | `RouteDefinition` | The page for a path no route matches, under the address asked for. Tried last; the last registration wins; a group gives it a layout and middleware (its `prefix` does not apply). Without one a miss is only logged; see `routing-navigation.md`. |
| `MagicRoute.group({String? prefix, List middleware, String? as, Widget Function(Widget)? layout, String? layoutId, LayoutPageWrapper? wrapPage, Clip clipBehavior = Clip.hardEdge, bool transparentPages = false, List<String> branches = const [], required void Function() routes})` | `void` | Group routes with shared prefix/middleware; `wrapPage` wraps each shell page in its own route; `clipBehavior` is the shell navigator's clip; `transparentPages` draws the shell's pages over the layout with no opaque ground; `branches` are tabs that keep their place, see `routing-navigation.md`. |
| `MagicRoute.layout({String? id, required Widget Function(Widget child) builder, LayoutPageWrapper? wrapPage, Clip clipBehavior = Clip.hardEdge, bool transparentPages = false, List<String> branches = const [], required List<RouteDefinition> routes})` | `void` | Persistent shell layout for nested routes. |
| `MagicShell.of(context)` / `MagicShell.maybeOf(context)` | `MagicShell` / `MagicShell?` | Inside a layout with `branches:`; `.branch` is the open index, `.open(index)` opens a branch where it was left, or closes the pages above the first page of the one already open. |
| `MagicRoute.resource(String name, ResourceController controller, {List<String>? only, List<String>? except})` | `List<RouteDefinition>` | Auto-wire canonical GET routes (index/create/show/edit) to a `ResourceController` mixin. Each definition gets a `{slug}.{method}` name + title. Throws `ArgumentError` for unknown method names in `only`/`except`. |
| `MagicRoute.to(String path, {Map<String, String>? query, bool clearHistory = false})` | `void` | Navigate to path - no BuildContext needed. `clearHistory: true` empties the router history once the navigation is applied, so `back()` takes its `fallback` or does nothing; see `routing-navigation.md`. |
| `MagicRoute.toNamed(String name, {Map<String, String> params, Map<String, String> query, bool clearHistory = false})` | `void` | Navigate by named route. |
| `MagicRoute.push(String path)` | `void` | Push path onto the navigation stack. Before the `Router` widget has parsed a location (a cold-start deeplink) it replaces instead: there is no stack to push onto yet, and pushing leaves an empty location behind that `currentLocation`, `pathParameter` and `queryParameter` all read. `to()` on a `.stacked()` route answers the same way. Throws `StateError` when the router is not initialised. |
| `MagicRoute.back({String? fallback})` | `void` | Pop the current route. Works across shell routes via history tracking. Uses `fallback` path when history is empty. |
| `MagicRoute.backTo(String path, {String? fallback})` | `void` | Close every page above the nearest earlier page opened at `path`, in one move; that page and those under it keep their state (breadcrumbs). Query compared only when `path` has one. Each closing page's `canDismiss` exit guard is asked, top first, and one refusal closes nothing (a `PopScope` or `MagicForm.onWillPop` is not asked). Top already at `path`: no-op. Not in the stack: always `go()` to `fallback ?? path` (stack replaced, no history entry, history cut back to before that page's last visit). Web: one `history.go(-n)` when every closing page owns its entry, Forward reopens them one per press, and the guards are asked again on the browser's restore, so a guard that refuses then leaves the old page with the URL moved. Throws `StateError` when the router is not initialised. |
| `MagicRoute.replace(String path)` | `void` | Replace current route in history. |
| `MagicRoute.config` | `GoRouter` | **Getter.** Pass to `MaterialApp.router(routerConfig:)`. |
| `MagicRoute.isBuilt` | `bool` | **Getter.** Whether the router has been built; reading it does not build it. While false every navigation method throws, so code that can run during boot calls `MagicRouter.instance.setInitialLocation` instead; see `routing-navigation.md`. |
| `MagicRoute.usePendingPage(builder)` | `void` | What a page draws while a middleware's `handle()` has not answered; nothing without it. See `routing-navigation.md`. |
| `MagicRoute.topLocation` | `String?` | **Getter.** Path and query of the page on top of the stack, a pushed page included; null before the first page is open. Compare it before and after an `await` that ends in a push. A dialog is not a location. See `routing-navigation.md`. |

```dart
import 'package:magic/magic.dart';

// Route definition (in your ServiceProvider or routes file):
MagicRoute.page('/', () => HomePage()).name('home');
MagicRoute.page('/users/:id', (id) => UserPage(id: id));

MagicRoute.group(
  prefix: '/admin',
  middleware: [AuthMiddleware()],
  routes: () {
    MagicRoute.page('/dashboard', AdminDashboard.new);
    MagicRoute.page('/users', AdminUsersPage.new);
  },
);

// Navigation (from anywhere):
MagicRoute.to('/users/42');
MagicRoute.toNamed('users.show', params: {'id': '42'});
MagicRoute.back();
MagicRoute.backTo('/users');  // breadcrumb: close the pages above /users
MagicRoute.replace('/home');

// App setup:
MaterialApp.router(routerConfig: MagicRoute.config);
```

---

## Storage

Resolves `StorageManager()` internally. Defaults to the local disk.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Storage.disk([String? name])` | `StorageDisk` | Get a named disk; defaults to the default disk. |
| `Storage.put(String path, dynamic contents, {String? mimeType})` | `Future<String>` | Write contents (`Uint8List`, `String`, or `MagicFile`); returns stored path/URL. |
| `Storage.get(String path)` | `Future<Uint8List?>` | Retrieve file as raw bytes; null if not found. |
| `Storage.getFile(String path)` | `Future<MagicFile?>` | Retrieve file as `MagicFile` with metadata; null if not found. |
| `Storage.exists(String path)` | `Future<bool>` | Check if a file exists. |
| `Storage.delete(String path)` | `Future<bool>` | Delete file; returns true if deleted. |
| `Storage.url(String path)` | `Future<String>` | `file://` path on mobile/desktop, `blob:` URL on Web. |
| `Storage.download(String path, {String? name})` | `Future<void>` | Share sheet on mobile and desktop (needs `magic_picker`; otherwise `UnsupportedError`); browser download on Web. |
| `Storage.flush()` | `void` | Reset the storage manager (primarily for testing). |

```dart
import 'package:magic/magic.dart';

// Store bytes (a MagicFile from magic_picker is accepted too)
final path  = await Storage.put('avatars/user.jpg', bytes, mimeType: 'image/jpeg');

// Display
final url = await Storage.url('avatars/user.jpg');
Image.network(url);

// Retrieve
final file = await Storage.getFile('avatars/user.jpg');
if (file != null) print(file.name);

// Cleanup
await Storage.delete('avatars/user.jpg');

// Named disk
await Storage.disk('public').put('uploads/file.pdf', bytes);
```

---

## Vault

Resolves `Magic.make<MagicVaultService>('vault')`. Backed by `flutter_secure_storage`. On iOS a new install starts empty and an update keeps its items; `security.vault.keep_across_installs: true` lets a new install read the earlier one's items. On iOS (not tvOS) an item the vault wrote or read since does not move to another device through a backup.

| Signature | Return Type | Notes |
|-----------|-------------|-------|
| `Vault.put(String key, String value)` | `Future<void>` | Write sensitive data to secure storage. |
| `Vault.get(String key)` | `Future<String?>` | Read value; null if key does not exist. |
| `Vault.delete(String key)` | `Future<void>` | Remove a specific key. |
| `Vault.flush()` | `Future<void>` | Wipe all secure storage data for this app. |
| `Vault.fake([Map<String, String> initialValues = const {}])` | `FakeVaultService` | **Testing.** Swap real `MagicVaultService` with in-memory `FakeVaultService`. Pass `initialValues` to pre-seed. Returns fake for assertions (`assertWritten`, `assertDeleted`, `assertContains`, `assertMissing`). |
| `Vault.unfake()` | `void` | **Testing.** Remove fake and restore real `MagicVaultService`. Call in `tearDown`. |

```dart
import 'package:magic/magic.dart';

await Vault.put('refresh_token', token);
final stored = await Vault.get('refresh_token');
await Vault.delete('refresh_token');
await Vault.flush(); // Danger: clears all secure data
```

**macOS has two keychains and the vault chooses on first use.** The data protection keychain requires the restricted `keychain-access-groups` entitlement and therefore a build signed with an App ID and a provisioning profile; on an ad-hoc or unprofiled build every write to it fails with `errSecMissingEntitlement` (-34018). With no config the service writes and deletes a throwaway item in it once, keeps it when that works, and otherwise uses the legacy login keychain (no entitlement needed) and logs one warning. The probe has to write, because a read of the data protection keychain on such a build finds nothing instead of failing. `MagicVaultService.usesDataProtectionKeychain` reports the result (`null` until the first operation), and `MagicVaultException.statusCode` / `isMissingEntitlement` name a failed write's cause. One config key skips the probe and forces a keychain, which an app that already holds items in one of them needs:

```dart
// lib/config/security.dart, only consulted on macOS
final securityConfig = <String, dynamic>{
  // Domain-keyed like every config map here: init merges each entry verbatim
  // and derives no name, and the provider reads the dotted path
  // `security.vault.macos_data_protection_keychain`. A bare `false`, never
  // `'false'`: `Config.get<bool>` returns its default on a type mismatch as
  // well as on a missing key.
  'security': <String, dynamic>{
    'vault': <String, dynamic>{'macos_data_protection_keychain': false},
  },
};
```

The file does nothing until `Magic.init` is given it:

```dart
await Magic.init(configFactories: [() => appConfig, () => securityConfig]);
```

There is **no migration between the two keychains in either direction**, and a miss reads as "never stored" rather than as an error, so a switch after the app has stored anything silently orphans every existing item: a `magic_encryption` device key generates a fresh key on the null read and everything encrypted under the old one becomes unreadable, and `BaseGuard` loses its token and logs the user out. The probe can open that split by itself when an app that fell back to the legacy keychain is later signed with a profile: pin `false` for an app that already holds items there.

---

## Gotchas

- **Init required**: Facades that resolve from the container (`Cache`, `Http`, `Log`, `Launch`, `Vault`) will throw if called before `Magic.init()` completes.
- **Auth.guest is a getter**: `Auth.guest` - no parentheses. `Auth.check()` requires parentheses.
- **Event listeners use factories**: `EventDispatcher.instance.register(Type, [() => MyListener()])` - pass factory closures, not instances.
- **Extracted facades**: encryption, picker, broadcasting and the SQLite layer are not in core 1.0.0. Install the matching plugin (`magic_encryption`, `magic_picker`, `magic_socket`, `magic_local_storage`) and load its skill (`magic-encryption`, `magic-picker`, `magic-socket`, `magic-local-storage`); see the note at the top of this file.
- **LaunchServiceProvider**: Not auto-registered. Add `(app) => LaunchServiceProvider(app)` to providers config. Declare URL schemes in the native manifest for `canLaunch()` to work on iOS 9+ and Android 11+.
- **Path parameter change remounts**: `MagicRoute.to('/users/2')` from `/users/1` mounts the page again (fresh `State`, `initState`, `RefetchesOnMount`, the route middleware again), because Magic keys each page by its matched location. A query-only change on the same path keeps the instance, so read the query in `build()`.
- **Route facade name**: The class is `MagicRoute`, not `Route`. Alias it if you prefer: `import 'package:magic/magic.dart' show MagicRoute as Route;`.
- **Storage on Web**: `put()` stores Base64 in the browser's `localStorage` under `flutter.` + path (the keys 0.0.41 wrote); `url()` returns a `blob:` URL, not a file path.
- **Storage.download on IO**: needs `magic_picker`, whose provider sets `LocalAdapterContract.downloadHandler`; without it `download` throws `UnsupportedError`. Web `download` needs nothing.
- **Config dot notation**: `Config.get('auth.defaults.guard')` - nested keys separated by `.`.
