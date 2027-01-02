# Service Container

The Magic service container is a string-keyed IoC container for registering factory closures and resolving singletons across your application without relying on reflection.

- [Introduction](#introduction)
- [Binding Services](#binding-services)
    - [Simple Bindings](#simple-bindings)
    - [Singletons](#singletons)
- [Resolving Services](#resolving-services)
- [Automatic Resolution](#automatic-resolution)
- [Using Controllers](#using-controllers)
    - [Replacing a Controller](#replacing-a-controller)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

The Magic service container is a powerful tool for managing class dependencies and performing dependency injection. Like Laravel's container, it allows you to register bindings and resolve them throughout your application.

```dart
// Register a service
Magic.bind('mailer', () => MailService());

// Resolve it anywhere
final mailer = Magic.make<MailService>('mailer');
```

<a name="binding-services"></a>
## Binding Services

<a name="simple-bindings"></a>
### Simple Bindings

Use `Magic.bind()` to register a service. Each resolve creates a new instance:

```dart
Magic.bind('api', () => ApiClient());

// Each call creates a new instance
final api1 = Magic.make<ApiClient>('api');
final api2 = Magic.make<ApiClient>('api');
// api1 != api2
```

<a name="singletons"></a>
### Singletons

Use `Magic.singleton()` to register a service that's instantiated only once:

```dart
Magic.singleton('mailer', () => MailService());

// Always returns the same instance
final mailer1 = Magic.make<MailService>('mailer');
final mailer2 = Magic.make<MailService>('mailer');
// mailer1 == mailer2
```

### Rebinding, and where fakes go

Binding a key that has already been resolved discards the instance the old
factory produced, so the new binding takes effect immediately. That is what
makes an override work: a starter package binds a key in its provider, your app
binds the same key to its own implementation, and the next `make()` gets yours
even if something resolved the key in between.

```dart
Magic.singleton('svc', () => StarterService());
Magic.make<Service>('svc'); // StarterService

Magic.singleton('svc', () => AppService());
Magic.make<Service>('svc'); // AppService
```

> [!WARNING]
> The same rule applies to a value placed with `setInstance`, which is how
> `Auth.fake()`, `Cache.fake()`, `Http.fake()`, `Launch.fake()`, `Log.fake()`
> and `Vault.fake()` install a fake. A later `bind` or `singleton` on that key
> evicts it. Install fakes AFTER `Magic.init()` and after your providers have
> registered, never before.

### Binding in Service Providers

The recommended way to register services is in a service provider:

```dart
class AppServiceProvider extends ServiceProvider {
  @override
  void register() {
    // Register services
    app.bind('api', () => ApiClient(Config.get('api.url')));
    app.singleton('mailer', () => MailService());
  }

  @override
  Future<void> boot() async {
    // Perform initialization after all services are registered
    final api = app.make<ApiClient>('api');
    await api.warmUp();
  }
}
```

<a name="resolving-services"></a>
## Resolving Services

### Using Magic.make()

```dart
// With type inference
final service = Magic.make<MyService>('myservice');

// Without type (returns dynamic)
final service = Magic.make('myservice');
```

### Checking Existence

```dart
if (Magic.bound('api')) {
  final api = Magic.make<ApiClient>('api');
}
```

<a name="automatic-resolution"></a>
## Automatic Resolution

Magic facades automatically resolve their underlying services. You don't need to manually resolve common services:

```dart
// These facades auto-resolve from the container:
Cache.get('key');           // Resolves CacheManager
Auth.check();               // Resolves AuthManager
Http.get('/users');         // Resolves the NetworkDriver
```

<a name="using-controllers"></a>
## Using Controllers

Magic provides a convenient way to manage controller instances:

### findOrPut Pattern

The recommended pattern for controllers is using `Magic.findOrPut()`:

```dart
class UserController extends MagicController with MagicStateMixin<List<User>> {
  // Singleton accessor
  static UserController get instance => Magic.findOrPut(UserController.new);
  
  // Controller logic...
}

// Usage anywhere in your app
final controller = UserController.instance;
```

### How It Works

1. **First call**: Creates a new controller instance and stores it
2. **Subsequent calls**: Returns the existing instance
3. **Automatic cleanup**: Controller's `onClose()` is called when disposed

### Manual Controller Management

```dart
// Register a controller
Magic.put(UserController());

// Find an existing controller
final controller = Magic.find<UserController>();

// Delete a controller
Magic.delete<UserController>();
```

`Magic.delete` disposes what it removes when it is a `ChangeNotifier`: every `MagicController`, and a plain `ChangeNotifier` or `ValueNotifier` registered with `Magic.put` too. Do not dispose such a notifier yourself as well; a second `dispose()` throws in a debug build. `Magic.flush()` clears the registry without disposing.

<a name="replacing-a-controller"></a>
#### Replacing a Controller

`Magic.put` over a type already registered disposes the instance it replaces, by the same rule as `delete`. It keeps the instance when it is the one put again, or is still registered under another type. A `MagicController` that something still listens to, such as a mounted `MagicStatefulView`, is disposed after its last listener leaves, so one that listens to itself is never disposed this way.

`T` is inferred from the call site, so `Magic.put(isFilm ? MoviesController() : SeriesController())` registers under their common base. A debug build warns when an instance is replaced under a type that is not the new one's own.

### Controller Lifecycle

```dart
class UserController extends MagicController {
  @override
  void onInit() {
    // Called once, the first time a stateful view backs the controller.
    // super.onInit() marks the controller initialised; without it a remount
    // runs onInit (and loadUsers) again.
    super.onInit();
    loadUsers();
  }

  @override
  void onClose() {
    // Called when controller is disposed
    // Clean up subscriptions, streams, etc.
  }
}
```

> [!TIP]
> Use the `findOrPut` pattern for controllers to ensure a single instance is used throughout your application while maintaining proper lifecycle management.

<a name="related-documentation"></a>
## Related Documentation

- [Facades](./facades.md): the static stubs that resolve these bindings.
- [Service Providers](../getting-started/service-providers.md): where bindings are registered and booted.
- [Request Lifecycle](./request-lifecycle.md): when the container is built during `Magic.init()`.
- [Controllers](../basics/controllers.md): `MagicController` and its lifecycle.
