# Facades

Facades provide a clean, static interface to the services bound in Magic's IoC container, giving you expressive one-liners without sacrificing testability or container transparency.

- [Introduction](#introduction)
- [When To Use Facades](#when-to-use-facades)
- [Available Facades](#available-facades)
- [How Facades Work](#how-facades-work)
- [Facade Class Reference](#facade-class-reference)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

Facades provide a "static" interface to classes that are available in the application's service container. Magic ships with many facades which provide access to almost all of Magic's features. Magic facades serve as "static proxies" to underlying classes in the service container, providing the benefit of a terse, expressive syntax.

```dart
// Using a facade - clean and expressive
await Cache.put('key', 'value');
final user = Auth.user<User>();
MagicRoute.to('/dashboard');

// Instead of resolving from container
final cache = app.make<CacheManager>('cache');
await cache.put('key', 'value');
```

<a name="when-to-use-facades"></a>
## When To Use Facades

Facades have many benefits. They provide a terse, memorable syntax that allows you to use Magic's features without remembering long class names or understanding dependency injection.

Use facades when:
- You need quick access to a service from anywhere
- You want clean, readable code
- The service is stateless or globally applicable
- You're in a controller, service, or helper class

<a name="available-facades"></a>
## Available Facades

Core ships 13 facades, one file each under `lib/src/facades/`: `Auth`, `Cache`, `Config`, `Event`, `Gate`, `Http`, `Lang`, `Launch`, `Log`, `MagicRoute`, `Session`, `Storage` and `Vault`.

### Core Facades

| Facade | Description |
|:---|:---|
| `Config` | Configuration values access |

### Authentication & Security

| Facade | Description |
|:---|:---|
| `Auth` | Authentication state and user |
| `Gate` | Authorization abilities and policies |
| `Vault` | Secure storage (Keychain/Keystore) |

### HTTP & Network

| Facade | Description |
|:---|:---|
| `Http` | HTTP client for API requests |

### Routing

| Facade | Description |
|:---|:---|
| `MagicRoute` | Navigation and route definitions |

### Session Management

| Facade | Description |
|:---|:---|
| `Session` | Form flash data for validation errors and old input |

### Data & Storage

| Facade | Description |
|:---|:---|
| `Cache` | Caching system |
| `Storage` | File storage |

### Utilities

| Facade | Description |
|:---|:---|
| `Event` | Event dispatching |
| `Lang` | Localization and translations |
| `Launch` | Open URLs, email, phone, SMS and settings screens |
| `Log` | Logging |

### Related Classes

These are static entry points too, but they are classes in their own right, not facades over a container binding.

| Class | Description |
|:---|:---|
| `Magic` | Application container, UI helpers (snackbar, dialog) |
| `Env` | Environment variables |
| `Carbon` | Date and time manipulation |

### Plugin Facades

These facades live in optional plugin packages, not in core. Each plugin is installed with `flutter pub add <package>` then `dart run magic:dowel plugin:install <package>`, and its own documentation covers the facade.

| Facade | Package | Provides |
|:-------|:--------|:---------|
| `Crypt` | [`magic_encryption`](https://anilcancakir.com/magic/docs/encryption/getting-started/installation) | AES-256-CBC encryption |
| `Echo` | [`magic_socket`](https://anilcancakir.com/magic/docs/socket/getting-started/installation) | Real-time broadcasting client |
| `DB`, `Schema` | [`magic_local_storage`](https://anilcancakir.com/magic/docs/local_storage/getting-started/installation) | SQLite, query builder, migrations |
| `Pick` | [`magic_picker`](https://anilcancakir.com/magic/docs/picker/getting-started/installation) | File and image picking |

<a name="how-facades-work"></a>
## How Facades Work

Behind the scenes, facades access the service container and resolve the relevant service. For example:

```dart
// When you call:
Cache.put('key', 'value');

// Magic actually does:
Magic.make<CacheManager>('cache').put('key', 'value');
```

Each facade has a static method that proxies to the underlying service instance.

<a name="facade-class-reference"></a>
## Facade Class Reference

### Magic

```dart
// Service container
Magic.bind('key', () => Service());
Magic.make<Service>('key');
Magic.findOrPut(Controller.new);

// UI Helpers
Magic.success('Title', 'Message');
Magic.error('Title', 'Message');
Magic.toast('Message');
Magic.loading(message: 'Please wait...');
Magic.closeLoading();
Magic.dialog<T>(Widget());
Magic.closeDialog<T>([result]);
await Magic.confirm(title: 'Delete?', message: '...');
```

### Config

```dart
Config.get<String>('app.name', 'Default');
Config.set('app.locale', 'tr');
Config.has('services.stripe');
Config.all();
Config.merge({'key': 'value'});
```

### Auth

```dart
Auth.check();                    // Is authenticated?
Auth.guest;                      // Is guest?
Auth.user<User>();               // Get typed user
Auth.id();                       // Get user ID
await Auth.login(data, user);    // Login
await Auth.logout();             // Logout
await Auth.restore();            // Restore from cache
await Auth.refreshUser<User>();  // Read the user again from the backend
await Auth.replaceUser(user);    // Put the user a write answered in place
await Auth.refreshToken();       // Refresh token
```

### MagicRoute

```dart
// Navigation
MagicRoute.to('/path');
MagicRoute.to('/search', query: {'q': 'flutter'});
MagicRoute.to('/path', clearHistory: true); // Empty the router history
MagicRoute.push('/path');
MagicRoute.back();
MagicRoute.backTo('/path');      // Close every page above an earlier one
MagicRoute.replace('/path');
MagicRoute.toNamed('route.name', params: {}, query: {}, clearHistory: false);

// Whether the router exists; before that the calls above throw
MagicRoute.isBuilt;

// The location of the page on top, pushed pages included
MagicRoute.topLocation;

// What a page draws while a middleware's handle() has not answered
MagicRoute.usePendingPage((context) => const AppSpinner());

// Route definition
MagicRoute.page('/path', () => Widget());
MagicRoute.notFound((path) => NotFoundView(path: path)); // No route matches
MagicRoute.group(prefix: '/admin', routes: () {});

// Layout shell; clipBehavior defaults to Clip.hardEdge, go_router's own
MagicRoute.group(
  layoutId: 'guest',
  layout: (child) => GuestCard(child: child),
  clipBehavior: Clip.none,
  routes: () {},
);
MagicRoute.layout(builder: (child) => AppLayout(child: child), routes: []);
```

`MagicRoute.group()` and `MagicRoute.layout()` take `wrapPage:` and `clipBehavior:` (default `Clip.hardEdge`) for the shell; see [Routing](../basics/routing.md#shell-clipping). They also take `transparentPages:` (default `false`) to draw the shell's pages over the layout with no opaque ground; see [Routing](../basics/routing.md#see-through-pages).

With `branches:`, a list of paths in tab order, each tab keeps its pages and scroll offset, and the layout switches with `MagicShell.of(context).open(index)`; `.branch('/orders')` on a page keeps it in that tab whatever its path; see [Routing](../basics/routing.md#tabs-that-keep-their-place).

### Http

```dart
await Http.get('/users', query: {'page': 1});
await Http.post('/users', data: {...});
await Http.put('/users/1', data: {...});
await Http.patch('/users/1', data: {...});
await Http.delete('/users/1');
await Http.delete('/user', data: {'password': '...'}, query: {'force': 1});

// A binary answer, and whether the last request was answered
final file = (await Http.bytes('/exports/1')).bytes;
final bool online = Http.online.value;

// Options for one request, before the verb
await Http.timeout(const Duration(seconds: 4)).retry(3).get('/users');
await Http.withoutSession.post('/auth/login', data: {...});

// RESTful shortcuts
await Http.index('users');
await Http.show('users', '1');
await Http.store('users', data);
await Http.update('users', '1', data);
await Http.destroy('users', '1');
```

### Cache

```dart
Cache.get('key', defaultValue: 'default');
await Cache.put('key', 'value', ttl: Duration(minutes: 5));
await Cache.forever('key', 'value'); // No expiry
await Cache.remember('key', duration, () async => compute());
await Cache.forget('key');
await Cache.flush();
```

### Gate

```dart
Gate.define('ability', (user, model) => bool);
Gate.before((user, ability) => true/false/null);
Gate.allows('ability', model);
Gate.denies('ability', model);
```

### Lang

```dart
trans('key', {'param': 'value'});  // Global helper
Lang.current;                       // Current locale
await Lang.setLocale(Locale('tr'));
await Lang.setLocale(Locale('tr'), remember: true); // survives a restart
await Lang.forgetLocale();                           // back to auto-detect next boot
Lang.supportedLocales;              // Locales the app declares

// A package's own catalogue, merged under the host's (call from register())
Lang.addSource('my_package', const JsonAssetLoader.package(basePath: 'packages/my_package/assets/lang'));
```

### Launch

```dart
await Launch.url('https://flutter.dev');
await Launch.url('https://flutter.dev', mode: LaunchMode.inAppWebView);
await Launch.email('support@example.com', subject: 'Hello', body: 'Hi!');
await Launch.phone('+1234567890');
await Launch.sms('+1234567890', body: 'On my way!');

// Check before launch
if (await Launch.canLaunch('tel:+1234567890')) {
  await Launch.phone('+1234567890');
}

// The app's own settings page, or the connection settings (iOS and Android)
if (Launch.canOpenSettings) {
  await Launch.settings();
  await Launch.settings(LaunchSettings.connection);
}
```

### Carbon

```dart
Carbon.now();
Carbon.parse('2024-01-15');

carbon.addDays(5);
carbon.subMonths(2);
carbon.diffForHumans();    // "2 days ago"
carbon.format('yyyy-MM-dd');
carbon.isToday();
carbon.isFuture();
```

### Vault

```dart
await Vault.put('api_key', 'secret');
await Vault.get('api_key');
await Vault.delete('api_key');
await Vault.flush();
```

> [!TIP]
> When in doubt, check the facade source file in `/lib/src/facades/` for all available methods.

<a name="related-documentation"></a>
## Related Documentation

- [Service Container](./service-container.md): the bindings a facade resolves.
- [Service Providers](../getting-started/service-providers.md): where those bindings are registered.
- [Testing Facades](../testing/facades.md): swapping a facade for a fake in a test.
