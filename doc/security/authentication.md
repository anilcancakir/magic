# Authentication

Magic provides a frontend-focused authentication system with secure token storage, user caching, automatic token refresh, and support for multiple configurable guards.

- [Introduction](#introduction)
- [Quick Start](#quick-start)
- [Configuration](#configuration)
- [The Auth Facade](#the-auth-facade)
- [Guards](#guards)
    - [Built-in Guards](#built-in-guards)
    - [Custom Guards](#custom-guards)
- [Reactive Auth State](#reactive-auth-state)
- [Auto Token Refresh](#auto-token-refresh)
- [Protecting Routes](#protecting-routes)
- [Login & Logout](#login--logout)
    - [Replacing the User](#replacing-the-user)
- [Auth Events](#auth-events)
- [Testing](#testing)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

Magic provides a simple, frontend-focused authentication system with user caching and automatic token refresh. Like Laravel's Auth system, it's built around the concept of "guards" that define how users are authenticated.

### Key Features

| Feature | Description |
|:--------|:------------|
| **User Caching** | Instant restore from secure cache, then sync from API |
| **Auto Token Refresh** | 401 response → refresh token → retry original request (for guards built with a refresh endpoint) |
| **Multiple Guards** | Support for Bearer, Basic, API Key, or custom guards |
| **Secure Storage** | Tokens stored in platform secure storage (Keychain/Keystore) |

<a name="quick-start"></a>
## Quick Start

```dart
// 1. Register user factory (tells Magic how to create User from API data)
Auth.registerModel<User>(User.fromMap);

// 2. Login after API call
final response = await Http.post('/login', data: {
  'email': email,
  'password': password,
});

if (response.successful) {
  final user = User.fromMap(response['data']['user']);
  await Auth.login({
    'token': response['data']['token'],
  }, user);
  
  MagicRoute.to('/dashboard');
}

// 3. Check authentication anywhere
if (Auth.check()) {
  final user = Auth.user<User>();
  print('Welcome, ${user?.name}');
}

// 4. Logout
await Auth.logout();
MagicRoute.to('/login');
```

> [!WARNING]
> `logout()` can throw. Secure storage is a platform service and a delete can
> fail (a locked keychain, a lost entitlement). When it does, every step is
> still attempted and the in-memory session is still cleared and announced, so
> your UI is correct either way, but the throw reaches you because a credential
> may have survived on the device. Navigate away and surface it; do not swallow
> it:
>
> ```dart
> try {
>   await Auth.logout();
> } catch (e) {
>   Log.warning('Logout could not clear stored credentials: $e');
> } finally {
>   MagicRoute.to('/login');
> }
> ```

<a name="configuration"></a>
## Configuration

Create `lib/config/auth.dart`:

```dart
Map<String, dynamic> get authConfig => {
  'auth': {
    'defaults': {
      'guard': 'api',
    },
    'guards': {
      'api': {
        'driver': 'bearer',
      },
    },
    'endpoints': {
      'user': '/api/user',
    },
    'token': {
      'key': 'auth_token',
      'header': 'Authorization',
      'prefix': 'Bearer',
    },
    'auto_refresh': true,
  },
};
```

Register in your config and add `AuthServiceProvider`:

```dart
'providers': [
  (app) => AuthServiceProvider(app),
  // ...
],
```

<a name="the-auth-facade"></a>
## The Auth Facade

The `Auth` facade provides convenient access to authentication functionality:

```dart
// Check if user is authenticated
Auth.check()              // bool

// Check if user is a guest (not authenticated)
Auth.guest                // bool (a getter)

// Get the authenticated user
Auth.user<User>()         // User?

// Get user ID
Auth.id()                 // dynamic

// Login
await Auth.login(tokenData, user)

// Logout
await Auth.logout()

// Restore session from cache
await Auth.restore()

// Read the user again from the backend
await Auth.refreshUser<User>()  // User?

// Put the user a write answered in place of the signed-in one
await Auth.replaceUser(user)    // bool

// Manually refresh token
await Auth.refreshToken()

// Token management
await Auth.hasToken()     // bool
await Auth.getToken()     // String?

// Resolve a guard by name (default guard when name is omitted)
Auth.guard()              // Guard
Auth.guard('api')         // Guard (named)

// Notifier that bumps on every auth state change
Auth.stateNotifier        // ValueNotifier<int>
```

<a name="guards"></a>
## Guards

Guards define how users are authenticated. Each guard implements the `Guard` contract:

```dart
abstract class Guard {
  Future<void> login(Map<String, dynamic> data, Authenticatable user);
  Future<void> logout();
  bool check();
  bool get guest => !check();
  T? user<T extends Model>();
  dynamic id();
  void setUser(Authenticatable user);
  Future<bool> hasToken();
  Future<String?> getToken();
  Future<bool> refreshToken();
  Future<void> restore();

  /// Bumped on every auth state change (login, logout, restore).
  ValueNotifier<int> get stateNotifier;
}
```

<a name="built-in-guards"></a>
### Built-in Guards

| Guard | `driver` | Login Data | Use Case |
|:------|:---------|:----------|:---------|
| `BearerTokenGuard` | `bearer` (or `sanctum`) | `token` | JWT/OAuth APIs |
| `BasicAuthGuard` | `basic` | `username`, `password` | Basic HTTP Auth |
| `ApiKeyGuard` | `api_key` | `api_key` | API Key authentication |

<a name="custom-guards"></a>
### Custom Guards

Create custom guards by extending `BaseGuard`:

```dart
class MyGuard extends BaseGuard {
  MyGuard() : super(
    userEndpoint: '/api/me',
    refreshEndpoint: '/api/refresh',
    refreshTokenKey: 'refresh_token',
    userFactory: (data) => User.fromMap(data),
  );

  @override
  Future<void> login(Map<String, dynamic> data, Authenticatable user) async {
    await startSession(
      user,
      token: data['token'] as String?,
      refreshToken: data['refresh_token'] as String?,
    );
  }
}

// Register the driver, then name it in a guard's `driver` config key
Auth.manager.extend('myguard', (config) => MyGuard());
```

Build a new guard in each call of the driver factory. `Auth.manager.forgetGuards()` and `Magic.flush()` dispose the `BaseGuard`s they drop, and the `stateNotifier` of a disposed guard notifies nobody and ignores a new listener. A guard that holds its own stream or timer overrides `dispose()` and calls `super.dispose()`. A guard that only implements `Guard` is never disposed by the manager.

`startSession` marks the session as opened and moves the in-memory token before its first await, then persists the tokens, sets the user and caches it. Prefer it to `storeToken` followed by `setUser`: both mark a new session, so a boot-time user sync or a refresh still in the air ignores its answer, and both delete a stored refresh token the new session does not carry, but only `startSession` also deletes the stored access token when the login carries none and leaves the user alone when a newer sign-in began during its writes. `storeToken` names no account, so a held user stays beside the new token until your `setUser`; `startSession` drops a user of another account [as the token changes](#login--logout).

### Firebase Guard Example

```dart
class FirebaseGuard extends BaseGuard {
  final _auth = firebase.FirebaseAuth.instance;

  FirebaseGuard() : super(userFactory: (data) => User.fromMap(data));

  @override
  Future<void> login(Map<String, dynamic> data, Authenticatable user) async {
    final idToken = await _auth.currentUser?.getIdToken();
    await startSession(user, token: idToken);
  }

  @override
  Future<void> restore() async {
    // Try cached user first (instant UI)
    final cached = await loadCachedUser();
    if (cached != null) setUser(cached);

    // Then verify with Firebase
    final fbUser = _auth.currentUser;
    if (fbUser == null) {
      await logout();
      return;
    }

    final user = userFactory!({
      'id': fbUser.uid,
      'email': fbUser.email,
      'name': fbUser.displayName,
    });
    await startSession(user, token: await fbUser.getIdToken());
  }

  @override
  Future<void> logout() async {
    await _auth.signOut();
    await super.logout();
  }
}
```

<a name="reactive-auth-state"></a>
## Reactive Auth State

Every guard exposes a `ValueNotifier<int> stateNotifier` that increments on every auth state change (`setUser()`, `logout()`, and session restore). Use it to reactively rebuild UI without manual state management.

```dart
// Using ListenableBuilder (Flutter built-in)
ListenableBuilder(
  listenable: Auth.stateNotifier,
  builder: (context, _) {
    if (Auth.check()) {
      return Text('Hello, ${Auth.user<User>()?.name}');
    }
    return const Text('Not logged in');
  },
)
```

With `MagicBuilder` the pattern is identical; pass `stateNotifier` as the listenable:

```dart
MagicBuilder(
  listenable: Auth.stateNotifier,
  builder: (context, _) => Auth.check()
      ? const DashboardView()
      : const LoginView(),
)
```

`setUser()` is called internally by `login()`, `restore()`, and any custom guard that calls `setUser(user)` directly. Each call bumps `stateNotifier.value` by 1, triggering all registered listeners.

<a name="auto-token-refresh"></a>
## Auto Token Refresh

`AuthServiceProvider` registers an `AuthInterceptor` on the network driver, which handles 401 responses:

1. Original request fails with 401, **having presented the token**
2. Interceptor calls `Auth.refreshToken()`
3. If refresh succeeds, original request is retried with new token
4. If the server refuses the refresh, the user is logged out (unless the session changed meanwhile, see below)
5. If nobody answers the refresh, the session stays and the caller gets the 401

`BaseGuard.refreshToken()` returns `false` unless the guard was built with both `refreshEndpoint` and `refreshTokenKey`. The built-in guards resolved from the `auth` config are built with neither, so for them step 4 follows any 401 on a presented credential. To refresh tokens, register a custom guard that passes both (see [Custom Guards](#custom-guards)). The refresh posts `{'refresh_token': ...}` to `refreshEndpoint` and reads `token` or `access_token` (at the top level or under `data`) and an optional `refresh_token` from the response.

**Only the server ends a session.** What a failed refresh does depends on whether the server judged the refresh token:

| The refresh | The session |
|:---|:---|
| Was refused with a 4xx other than a 408 or a 429, or had no refresh token to send | It ends |
| Got no answer: the connection was lost, it timed out, sending it threw | It stays |
| Got a 5xx, a 408, a 429 or a redirect | It stays |
| Got a 2xx without a token, such as the sign-in page of a public Wi-Fi | It stays |
| Got a token this device could not store | It stays |

So a refresh endpoint has to refuse with a 4xx: a redirect to a login page, or a 200 with an error in its body, ends no session.

When it stays, the user, the stored tokens and `Auth.check()` are as they were, and the caller gets the 401 of its request. The next request that is refused refreshes again. Requests sent before a refresh the interceptor started ended share its outcome and start no other, so a page that loads eight things while the server is down asks for one refresh. `Auth.refreshToken()` returns `false` in every row.

A guard that overrides `refreshToken()` and calls `super.refreshToken()` gets the same treatment. The `false` of an override that does not call it is read as a refusal, because its reason is unknown. When such a guard got no answer it should throw: the interceptor and a user sync log the error and keep the session, and a direct caller of `Auth.refreshToken()` receives it.

**A 401 on a request that carried no auth header, or an older token, is ignored.** The ladder above runs only when the refused request actually presented the header `auth.token.header` names, matched without regard to case, carrying the token the guard holds now. A request dispatched before a sign-in completed goes out anonymous, and its refusal arrives once the session exists; treating that as a rejection would end a session the server was never shown. Only a credential the server actually saw and refused ends a session.

**A request that raced a token change is handed back refused, not replayed.** When the refused request carried an older token and the guard already holds a newer one, the interceptor cannot tell a refresh from a different account signing in, and a replay with the newer token could answer one account's screen with another account's data. The caller receives the 401 and decides whether its request still stands.

**A refresh belongs to the session it started in.** When a sign-in, a sign-out or a restore of another account's token lands while a refresh is in the air, the refreshed token is discarded and the refused request is handed back with no retry and no logout, so the new session keeps its own token and stays signed in. A retry already on its way is sent with the refreshed token, never the new session's, and its answer is handed back as the 401. A sign-in without a `token` or a `refresh_token` deletes the stored one, so it never inherits the previous account's. `storeToken` counts as a sign-in too, and drops a stored refresh token it is not given; a custom guard that rotates its own token through it gets no retry and loses an in-flight boot sync, so rotate through `refreshToken()` with a `refreshEndpoint` instead.

**A refresh does not run for a session another browser tab replaced.** Every tab shares the vault, so by the time a request is refused another session can be stored there. The guard compares the stored token with its own before it asks, and again when the answer arrives. When another session is stored, `refreshToken()` returns `false` and stores nothing, the refused request is handed back with no retry and no logout, and the guard restores the stored session in the background. A token the other tab only refreshed is the same session, and the refresh goes on from it. When the other tab signed out, the refused request ends the session here too.

**Two refreshes of one session at once keep it.** Within one guard they are one: `Auth.refreshToken()`, the interceptor and a user sync share the request in the air and its answer. Browser tabs whose tokens expire together do send the same refresh token, and a server that takes it once refuses the later one. A refresh that fails therefore looks at what is stored: when the session was rotated since the refresh began, the guard goes on with the stored token, `refreshToken()` returns `true` and the refused request is retried with it. In a browser, a vault that still holds the refused refresh token is read once more after one second, because the other tab's answer may still be on its way. Only then does the refresh return `false`, so there the logout that follows a refused refresh comes a second after the refusal; on every other platform it follows at once. A refresh nobody answered does not wait, because no logout follows it. An answer that takes longer than that to reach the other tab ends the session in both.

**A refresh refused for a token another tab rotated earlier tries that token first.** `refreshToken()` returns `false`, since nothing was rotated while it ran, but the guard now holds the stored token, which the server has not refused. The interceptor retries the refused request with it once, and signs out when that gets a 401 too. A refresh that finds no refresh token stored does the same. After a refresh nobody answered the token is tried as well, but a 401 to it ends nothing.

**A 401 to the refresh request itself starts no second refresh.** It makes the running one return `false`. The interceptor signs out for a refresh it started; after a direct `Auth.refreshToken()` that is the caller's decision, as in the example below.

**A request made inside a running refresh leaves its refusal to that refresh.** An override of `refreshToken()` may check the token with `refreshUser()` first, and an interceptor may do so before the refresh request goes out. A 401 there is handed back, `refreshUser()` answers `null`, and neither starts a second refresh nor signs out. `Auth.refreshToken()` called from there returns `false`.

**A request sent through `Http.withoutSession` stays out of all this.** It carries no token of the session, and its 401 neither refreshes nor signs out, whatever auth header the caller gave it. See [A Request Without the Session](../basics/http-client.md#a-request-without-the-session).

**A request keeps the credential it was made with.** The driver notes the credential as the request is made, so a session that starts right after the call does not change it. A request made without a credential takes the token held when it is sent, and an interceptor of yours, registered before the auth one, can sign in or rotate the token for the request it holds. A guard that rotates its token through `storeToken()` starts a new session: a request made just before goes out with the old token, and its 401 is handed back without a retry, so rotate through `refreshToken()`.

**A guard that does not extend `BaseGuard`** keeps no token the interceptor can compare against, so it is judged on presence alone: a 401 ends its session only when the request carried the header `auth.token.header` names. A cookie-based guard, or one that sends its credential under another header, stays signed in while calls return 401; such a guard has to end its own session.

Do not sign out on the `false` of a direct `Auth.refreshToken()`. It is also the answer when nobody answered, and when the session changed before the refresh or while it was in the air. Ask the server instead: `Auth.refreshUser()` signs out when the token is refused and leaves the session alone otherwise. It needs a guard with a `userEndpoint`; without one, the next refused request decides.

```dart
// Manual token refresh
if (!await Auth.refreshToken()) {
  await Auth.refreshUser<User>();
  if (!Auth.check()) MagicRoute.to('/login');
}
```

<a name="protecting-routes"></a>
## Protecting Routes

Core ships no `auth` middleware: write one that checks `Auth.check()`, register it in the `Kernel` under an alias (see [Middleware](../basics/middleware.md)), and name the alias on the route:

```dart
class EnsureAuthenticated extends MagicMiddleware {
  @override
  String? redirectTarget(String location) {
    if (!Auth.check() && location != '/login') return '/login';
    return null;
  }
}

Kernel.register('auth', () => EnsureAuthenticated());

// Single route
MagicRoute.page('/dashboard', () => DashboardView())
    .middleware(['auth']);

// Route group
MagicRoute.group(
  middleware: ['auth'],
  routes: () {
    MagicRoute.page('/dashboard', () => DashboardView());
    MagicRoute.page('/profile', () => ProfileView());
    MagicRoute.page('/settings', () => SettingsView());
  },
);
```

To send the user back to the link they opened after login, query included, override `redirectTargetFor`, which also receives the full URI, and record it as the intended URL:

```dart
class EnsureAuthenticated extends MagicMiddleware {
  @override
  String? redirectTargetFor(Uri uri, String location) {
    if (Auth.check() || uri.path == '/login') return null;
    MagicRouter.instance.setIntendedUrl(uri.toString());
    return '/login';
  }
}

// After a successful login
MagicRoute.to(MagicRouter.instance.pullIntendedUrl() ?? '/dashboard');
```

Write a `guest` middleware the same way to redirect authenticated users:

```dart
class RedirectIfAuthenticated extends MagicMiddleware {
  @override
  String? redirectTarget(String location) {
    if (Auth.check() && location != '/dashboard') return '/dashboard';
    return null;
  }
}
```

<a name="login--logout"></a>
## Login & Logout

### Login Flow

```dart
class AuthController extends MagicController with ValidatesRequests {
  Future<void> login(Map<String, dynamic> data) async {
    clearErrors();
    
    final response = await Http.post('/login', data: data);
    
    if (response.successful) {
      final user = User.fromMap(response['data']['user']);
      
      await Auth.login({
        'token': response['data']['token'],
      }, user);
      
      Magic.success('Success', 'Welcome back!');
      MagicRoute.to('/dashboard');
    } else {
      handleApiError(response, fallback: 'Invalid credentials');
    }
  }
}
```

### Signing In Over a Session

`Auth.login()` can run while somebody is signed in: a guest who signs in to an account, a handoff, a device code. When the new user is another account, the first one is dropped in the turn the token changes, so nothing reads the first user beside the second one's token:

| Moment | `Auth.user()`, `Auth.id()`, `Auth.check()` | `Auth.stateNotifier` |
|:---|:---|:---|
| The token is being stored | `null`, `null`, `false` | Does not move |
| The new user is set | The new account | Moves once |
| The vault refused the token and `login()` throws | The first account again, with its token | Moves once |

The switch does not notify while nobody is held, because a listener would take it for a sign-out. The router therefore keeps the page, protected or not, and asks its middleware again when the new user is set. A navigation made in between asks them too, and they find a guest. `SessionScope` resets once for the new account, and not at all after a failure. No `AuthLogout` is dispatched, and `AuthLogin` follows as for any sign-in.

Work that runs beside the interface, such as a background sync, should compare `Auth.id()` with the account it began for before each request, and stop when it differs.

The same account signing in again keeps its user until the new copy replaces it.

### Logout Flow

```dart
Future<void> logout() async {
  // Optionally notify backend
  await Http.post('/logout');
  
  // Clear local auth state
  await Auth.logout();
  
  Magic.snackbar('Logged Out', 'See you next time!');
  MagicRoute.to('/login');
}
```

### Restoring Session on App Start

`AuthServiceProvider.boot()` restores the session during `Magic.init`: when a user factory is registered (`Auth.registerModel` or `Auth.manager.setUserFactory`) and `auto_refresh` is not `false`, it calls `Auth.restore()`. Register the factory in a provider listed before `AuthServiceProvider`; a stored session with no factory is not restored and logs a warning.

With `auto_refresh` set to `false` the provider skips the restore, so call it yourself in `main.dart`:

```dart
void main() async {
  await Magic.init(...);
  
  // Restore auth session from cache
  await Auth.restore();
  
  runApp(MagicApplication(...));
}
```

A restore loads the cached user for a fast startup, then syncs with the API in the background. The cache holds the user's `toMap()` with an enum as its name, so `userFactory` reads the name back. An enum with a `toJson()` of its own is stored in that form instead, which `EnumCast` cannot read back unless it is the name. A user that cannot be cached leaves no other user behind, while an older copy of the same one stays.

In a browser every tab shares the vault, while each tab holds its own user and token. A tab of one account can therefore cache its user after another tab signed in to a second account. The stored user carries a SHA-256 of the token it was cached under (`_magic_session` in the JSON), and a restore ignores one from another session: it waits for the sync, as it does when nothing is cached, and offline it shows nobody rather than the wrong person. A tab that already holds a user drops that user in the turn the restored token replaces its own: until the user of the stored session is read, `Auth.check()` is `false` and `Auth.user()` and `Auth.id()` are `null`, as during a sign-in to another account. `Auth.stateNotifier` does not move for the drop. It moves once, when that user is set, or when none is cached for the session or the copy cannot be read. A token the other tab only refreshed keeps the held user, also when no copy is cached. `loadTokenToCache()` alone keeps the held user, because it reads none to replace them. A token refresh keeps the cached user, also when another tab made it or the app is killed during it. For that the guard stores the hashes of a session's tokens under the cache key plus `_tokens`, and a sign-out deletes them. A user stored by an earlier version has no hash and is restored as before.

`cacheUser()` and `loadCachedUser()` do this for a custom guard too, with the token `BaseGuard` holds. A guard that keeps its credential elsewhere stores no hash, and neither does an override of `cacheUser()` that writes the entry itself: their user is always read. A token rotated through `storeToken()` keeps the cached user, until `cacheUser()` is given another account. Do not sign in through it: an app killed before `cacheUser()` restores the earlier user beside the new token until a sync answers, and another browser tab takes the new token for a refresh of its own session, so a request of the earlier account can be answered with the new one's data. `startSession()` names the account and leaves no such gap.

A sign-in or a sign-out that completes while the sync is in the air wins: a late 401 about the restored token does not log out the new session, and a late 200 does not put the previous account back. A token refresh is not a new session, so a 200 that arrives under a refreshed token is still applied, and a 401 or 403 about a token that has since been refreshed is re-checked once under the current token, whose answer decides.

If `userFactory` is not set on the guard, the cache load and API sync steps are skipped gracefully (no error is thrown). Set `userFactory` via `Auth.manager.setUserFactory()` (or pass it to `BaseGuard`'s constructor) during the boot phase to enable full session restore.

### Refreshing the User

`Auth.refreshUser()` asks the backend for the signed-in user again. Call it when the server changed the user on its own: a purchase, an accepted invitation, a verified email. Call it too after a write that changes something the user resource carries (a consent, a profile flag) but does not answer the user, instead of patching the held user by hand: the value comes from the server, and the session checks below are done for you. A write that answers the user needs no second request: see [Replacing the User](#replacing-the-user).

```dart
await Http.post('/purchases', data: receipt);

final user = await Auth.refreshUser<User>();
if (user == null) {
  // Nothing was applied: Auth.user<User>() is still the one to show.
}
```

It reads the `endpoints.user` route the restore sync reads, sets and caches the user, bumps `Auth.stateNotifier` once and dispatches `AuthRestored`. It answers `null` when it applied nothing:

| What happened | The session |
|:---|:---|
| Nobody is signed in, or a sign-in is still storing its token | No request is sent |
| The backend could not be reached, failed, or answered without a user | The user stays as it was |
| A sign-in, a sign-out, a `setUser()` or a newer refresh landed before it answered | Theirs stays; the late answer is dropped |
| The backend refused the token with a 401 or a 403 | It ends, as it does for a restore. A 401 gets the interceptor's [token refresh](#auto-token-refresh) first, one another request already started included; a 403 does not. When the interceptor hands the 401 back without a refresh, because it is busy with an earlier session, the sync runs one of its own |
| The backend refused the token, and nobody answered that refresh | It stays as it was: see [Auto Token Refresh](#auto-token-refresh) |
| The backend refused the token, and the call was made inside a running token refresh | It stays: that refresh and its caller decide |

A custom guard has it by extending `BaseGuard`. One that implements `Guard` alone adds the `RefreshesUser` contract; without it the call throws an `UnsupportedError`.

<a name="replacing-the-user"></a>
### Replacing the User

`Auth.replaceUser(user)` puts the user a write answered in place of the signed-in one and caches it for the next start:

```dart
final response = await Http.put('/user/profile', data: form);

if (response.successful) {
  await Auth.replaceUser(User.fromMap(response['data']));
}
```

The write can answer late, so the call answers `false` when the user is not the one to show any more:

| What happened | The session |
|:---|:---|
| Nobody is signed in, or another account is (ids are compared as strings, and a user without an id matches nobody) | Nothing changes |
| A sign-in is storing its token, or a sign-out is running | Nothing changes |
| A restore or a token refresh found another token (another browser tab signed in), and its user is not known yet | Nothing changes |
| A sign-in or a sign-out began while the user was being cached | Theirs stays, in memory and in the cache. Listeners saw the user before that |
| `setUser()` set another account while the user was being cached | That one stays in memory. Listeners saw the user before that |

In every other case it answers `true`, also when the cache write failed: that is logged, and the older copy of the same account stays for the next start. Of two calls close together the last one stays, which is the last call and not the last write: when another change may have landed since the write was sent, call `Auth.refreshUser()` instead. A restore's sync or an `Auth.refreshUser()` sent before the call is dropped when it answers, because it may have read the user as it was before the write.

`Auth.stateNotifier` moves once. `AuthRestored` is not dispatched, because a listener may remount the app on it while the page that made the write is still open. When the call drops the sync of a restore, no `AuthRestored` follows that restore until the next `Auth.refreshUser()` or `Auth.restore()`.

A custom guard has it by extending `BaseGuard`; one that implements `Guard` alone adds the `ReplacesUser` contract, or the call throws an `UnsupportedError`.

<a name="auth-events"></a>
## Auth Events

`BaseGuard` (and `FakeAuthManager`'s fake guard) dispatch `MagicEvent`s through the `Event` facade; see [Events](../digging-deeper/events.md#framework-events) for `Event.listen<T>`'s registration shape.

- **`AuthLogin`** fires at the end of `startSession`, once the token (when given) is persisted and the user is set and cached. Not fired on a restore; a restored user announces itself through `AuthRestored` instead. Skipped when the session ended or was replaced while the user was being cached, so a sign-out racing a sign-in never gets a stray `AuthLogin` for the session it just ended. A user of the same account set in that time, by `Auth.refreshUser()` for one, does not skip it, and is the one the event carries.
- **`AuthLogout`** fires from `logout()`, after the `stateNotifier` bump and before a rethrown Vault failure. It carries the user held when the logout began (`null` for a guest), and a guest logout still dispatches. It means "the in-memory session ended", not "the credentials are gone": it fires even when a Vault delete failed, so a listener releasing server-side state must still gate on `Auth.hasToken()`.
- **`AuthRestored`** fires only after an API-confirmed sync (the `/user` fetch of `BaseGuard`'s `restore()` and `refreshUser()`), never for the cache-only step that runs first. A sign-in or sign-out racing that sync suppresses it the same way `AuthLogin` is suppressed. Its `changed` field is `false` when the synced user serialises (`toMap()`, compared deeply) the same as the user the guard held before the sync, the usual warm cold boot, and `true` when an attribute moved or no user was held; a listener that remounts or refetches on it should skip `changed: false`. It defaults to `true` for an event built by hand. Its `refreshed` field is `true` when `Auth.refreshUser()` asked in a running session: the page that asked is still mounted, so a listener that remounts the app must leave it alone. It is `false` for a restore and for a refresh that is the first the backend confirms after one.

```dart
class LogAuthEvents extends MagicListener<AuthLogout> {
  @override
  Future<void> handle(AuthLogout event) async {
    Log.info('Session ended for ${event.user?.authIdentifier ?? 'guest'}');
  }
}

Event.listen<AuthLogout>(() => LogAuthEvents());
```

<a name="testing"></a>
## Testing

Replace the real auth manager with a `FakeAuthManager` using `Auth.fake()`. The fake routes all guard operations through an in-memory guard so tests run without platform channels or a real backend. Its `login()` and `logout()` dispatch `AuthLogin`/`AuthLogout` through the real `Event` facade too, same as the real guard, so a listener under test observes a faked session exactly as it would a real one.

```dart
import 'package:magic/testing.dart';

void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
  });

  tearDown(() => Auth.unfake());

  test('login sets authenticated state', () async {
    final fake = Auth.fake();

    await Auth.login({'token': 'abc'}, myUser);

    fake.assertLoggedIn();
    fake.assertLoginCount(1);
    expect(Auth.check(), isTrue);
    expect(Auth.user<User>(), same(myUser));
  });

  test('logout clears auth state', () async {
    final fake = Auth.fake(user: myUser);

    await Auth.logout();

    fake.assertLoggedOut();
  });
}
```

### FakeAuthManager Assertions

| Method | Description |
|:-------|:------------|
| `fake.assertLoggedIn()` | Fails if no user is currently set. |
| `fake.assertLoggedOut()` | Fails if a user is currently set. |
| `fake.assertLoginAttempted()` | Fails if `Auth.login()` was never called. |
| `fake.assertLoginCount(n)` | Fails if `Auth.login()` was not called exactly `n` times. |
| `fake.assertUserRefreshCount(n)` | Fails if `Auth.refreshUser()` was not called exactly `n` times. A call that applied nothing counts. |
| `fake.reset()` | Clears user, token, login-attempt history, refresh count and the scripted refresh. |

`Auth.refreshUser()` on the fake confirms the user it holds, notifying once. Script another answer with `refreshUserUsing`; `null` stands for a backend that could not be reached:

```dart
final fake = Auth.fake(user: freeUser)..refreshUserUsing(() => proUser);

await Auth.refreshUser<User>();

expect(Auth.user<User>(), same(proUser));
```

`Auth.replaceUser(user)` on the fake drops the answers the real guard drops, so a test can prove that a late one for another account does nothing:

```dart
Auth.fake(user: alice);

expect(await Auth.replaceUser(bob), isFalse);
expect(Auth.user<User>(), same(alice));
```

Call `Auth.unfake()` in `tearDown()` to restore normal auth resolution after each test.

<a name="related-documentation"></a>
## Related Documentation

- [Authorization](./authorization.md)
- [Vault](./vault.md)
- [Middleware](../basics/middleware.md)
- [HTTP Client](../basics/http-client.md)
- [Events](../digging-deeper/events.md)
