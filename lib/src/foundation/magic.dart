import 'package:flutter/widgets.dart';
// url_strategy.dart uses internal conditional export: no-op on non-web.
// No platform-split wrapper needed.
import 'package:flutter_web_plugins/url_strategy.dart';

import '../facades/config.dart';
import '../facades/log.dart';
import '../logging/log_manager.dart';
import '../network/connectivity_signal.dart';
import '../routing/magic_router.dart';
import '../routing/screen_orientation.dart';
import '../support/service_provider.dart';
import '../ui/magic_feedback.dart';
import '../ui/magic_view_registry.dart';
import 'application.dart';
import 'env.dart';
import 'magic_app_widget.dart';

/// The Magic Facade.
///
/// This is your global entry point to the Magic framework. Instead of
/// accessing `MagicApp.instance` directly, you can use the cleaner `Magic`
/// facade for common operations.
///
/// ## Service Container Access
///
/// ```dart
/// // Bind a service
/// Magic.bind('api', () => ApiService());
///
/// // Register a singleton
/// Magic.singleton('cache', () => CacheManager());
///
/// // Resolve a service
/// final api = Magic.make<ApiService>('api');
/// ```
///
/// ## Global UI Feedback (Context-Free!)
///
/// ```dart
/// Magic.snackbar('Success', 'User created!');
/// Magic.dialog(ConfirmDialog());
/// Magic.loading();
/// Magic.closeLoading();
/// ```
class Magic {
  // Prevent instantiation
  Magic._();

  // ---------------------------------------------------------------------------
  // Initialization
  // ---------------------------------------------------------------------------

  /// Initialize the Magic framework.
  ///
  /// This bootstraps the application, loads environment variables,
  /// initializes storage, and registers core services.
  ///
  /// ```dart
  /// void main() async {
  ///   WidgetsFlutterBinding.ensureInitialized();
  ///   await Magic.init(configs: [appConfig]);
  ///   runApp(const MagicApplication());
  /// }
  /// ```
  static Future<void> init({
    String envFileName = '.env',
    List<Map<String, dynamic>> configs = const [],
    List<Map<String, dynamic> Function()> configFactories = const [],
    List<ServiceProvider> providers = const [],
  }) async {
    // 1. Load Environment Variables (Must be first!)
    await Env.load(fileName: envFileName);

    // 2. Evaluate config factories now that Env is loaded
    final factoryConfigs = configFactories.map((f) => f()).toList();
    final allConfigs = [...configs, ...factoryConfigs];

    // 3. Initialize MagicApp
    await MagicApp.init(envFileName: envFileName, configs: allConfigs);

    // Configure URL strategy for web (must be before runApp)
    if (Config.get('routing.url_strategy') == 'path') {
      usePathUrlStrategy();
    }

    // Before the providers, so the boot screen already stands the right way.
    ScreenOrientation.apply();

    // 2. Bind Core Services (before providers so they can use Log)
    app.singleton('log', () => LogManager());

    // 3. Register Core Providers
    // register(CacheServiceProvider(app));

    // 4. Register Configured Providers
    final configuredProviders = Config.get('app.providers', []) as List;
    for (final factory in configuredProviders) {
      if (factory is ServiceProvider Function(MagicApp)) {
        register(factory(app));
      }
    }

    // 5. Register Runtime Providers
    for (final provider in providers) {
      register(provider);
    }

    // 6. Boot Framework (Async)
    await boot();

    // 7. Pre-build router to ensure it's ready before runApp
    // This prevents "Could not navigate to initial route" errors on Flutter Web
    final _ = MagicRouter.instance.routerConfig;

    Log.info('Magic framework initialized');
  }

  // ---------------------------------------------------------------------------
  // Application Access
  // ---------------------------------------------------------------------------

  /// Get the application container instance.
  ///
  /// Equivalent to Laravel's `app()` helper.
  ///
  /// ```dart
  /// final app = Magic.app;
  /// app.register(MyServiceProvider(app));
  /// ```
  static MagicApp get app => MagicApp.instance;

  // ---------------------------------------------------------------------------
  // Service Container Shortcuts
  // ---------------------------------------------------------------------------

  /// Bind a service into the container.
  ///
  /// ```dart
  /// Magic.bind('logger', () => Logger());
  /// ```
  ///
  /// See [MagicApp.bind] for more details.
  static void bind(String key, Function closure, {bool shared = false}) {
    app.bind(key, closure, shared: shared);
  }

  /// Register a singleton service.
  ///
  /// ```dart
  /// Magic.singleton('database', () => DatabaseConnection());
  /// ```
  ///
  /// See [MagicApp.singleton] for more details.
  static void singleton(String key, Function closure) {
    app.singleton(key, closure);
  }

  /// Resolve a service from the container.
  ///
  /// ```dart
  /// final db = Magic.make<DatabaseConnection>('database');
  /// ```
  ///
  /// See [MagicApp.make] for more details.
  static T make<T>(String key) {
    return app.make<T>(key);
  }

  /// Check if a service is bound in the container.
  ///
  /// ```dart
  /// if (Magic.bound('cache')) {
  ///   final cache = Magic.make<CacheService>('cache');
  /// }
  /// ```
  static bool bound(String key) {
    return app.bound(key);
  }

  /// Register a service provider.
  ///
  /// ```dart
  /// Magic.register(AuthServiceProvider(Magic.app));
  /// ```
  static Future<void> register(ServiceProvider provider) {
    return app.register(provider);
  }

  /// Boot all registered service providers.
  ///
  /// ```dart
  /// Magic.boot();
  /// ```
  static Future<void> boot() async {
    await app.boot();
  }

  /// Flush the container (useful for testing).
  ///
  /// ```dart
  /// tearDown(() => Magic.flush());
  /// ```
  static void flush() {
    app.flush();
    _controllers.clear();
    ConnectivitySignal.reset();
    ScreenOrientation.reset();
  }

  // ---------------------------------------------------------------------------
  // Controller Management (MVC)
  // ---------------------------------------------------------------------------

  /// Controller instances by type.
  static final Map<Type, dynamic> _controllers = {};

  /// Register a controller instance.
  ///
  /// An instance it replaces under [T] is not disposed: the caller does that,
  /// with [delete] before this call. A debug build warns when a different
  /// [ChangeNotifier] that is neither disposed nor registered under another
  /// type is replaced.
  ///
  /// [T] is inferred from the call site: a ternary or a variable typed as a
  /// base class registers under the base.
  ///
  /// ```dart
  /// Magic.put(UserController());
  /// ```
  static T put<T>(T controller) {
    // Removed first, so a type registered again moves to the end and
    // [controllers] stays in registration order (newest last).
    final Object? replaced = _controllers.remove(T);
    _controllers[T] = controller;

    assert(() {
      _warnIfLeftAlive(T, replaced, controller);

      return true;
    }());

    return controller;
  }

  /// Debug only: says that [replaced], registered under [type] until
  /// [controller] took its place, is still to be disposed.
  static void _warnIfLeftAlive(
    Type type,
    Object? replaced,
    Object? controller,
  ) {
    if (replaced is! ChangeNotifier || identical(replaced, controller)) return;
    if (_controllers.values.any((other) => identical(other, replaced))) return;
    if (!bound('log') || _debugDisposed(replaced)) return;

    Log.warning(
      'Magic.put<$type> replaced a ${replaced.runtimeType} that is not '
      'disposed. Magic.put does not dispose it: the caller does, with '
      'Magic.delete<$type>() before the put.',
    );
  }

  /// Whether [notifier] is disposed. Only the debug assertion tells, so the
  /// answer is false in release.
  static bool _debugDisposed(ChangeNotifier notifier) {
    try {
      ChangeNotifier.debugAssertNotDisposed(notifier);
    } on FlutterError {
      return true;
    } on StateError {
      // Without a binding the assertion is not wrapped in a FlutterError.
      return true;
    } on NoSuchMethodError {
      // A class that implements ChangeNotifier has no state to ask.
      return false;
    }

    return false;
  }

  /// Find a controller by type.
  ///
  /// ```dart
  /// final user = Magic.find<UserController>();
  /// ```
  static T find<T>() {
    final controller = _controllers[T];
    if (controller == null) {
      throw Exception('Controller $T not found. Did you call Magic.put()?');
    }
    return controller as T;
  }

  /// Delete a controller, disposing it when it is a [ChangeNotifier].
  ///
  /// The removed instance is released for good; do not delete a controller a
  /// mounted view still holds. To refresh one for a new session, reset it in
  /// place through `SessionScoped` instead.
  ///
  /// Dispatched on the framework's own [ChangeNotifier] contract rather than
  /// the `http` layer's `MagicController`, so this file never has to import
  /// upward into it: any registered controller disposes correctly as long as
  /// it is a [ChangeNotifier], which `MagicController` already is.
  ///
  /// This disposes ANY registered [ChangeNotifier], not only a
  /// [MagicController]: the caller must not dispose it again afterwards.
  /// `MagicController.dispose` is idempotent, so a controller its owner
  /// already disposed is left untouched; a plain [ChangeNotifier] is not
  /// idempotent, so a second `dispose()` call on it throws.
  ///
  /// ```dart
  /// Magic.delete<UserController>();
  /// ```
  static void delete<T>() {
    final Object? removed = _controllers.remove(T);

    if (removed is ChangeNotifier) {
      removed.dispose();
    }
  }

  /// Check if a controller exists.
  ///
  /// ```dart
  /// if (Magic.isRegistered<UserController>()) {...}
  /// ```
  static bool isRegistered<T>() {
    return _controllers.containsKey(T);
  }

  /// Find a controller or register it if not found.
  ///
  /// Helper for lazy singleton accessors.
  ///
  /// ```dart
  /// static AuthController get instance => Magic.findOrPut(AuthController.new);
  /// ```
  static T findOrPut<T>(T Function() builder) {
    if (isRegistered<T>()) {
      return find<T>();
    }
    return put<T>(builder());
  }

  /// All controllers currently registered via [put] (or [findOrPut]).
  ///
  /// Exposed as a read-only iterable for dev-tooling integrations
  /// (e.g. the tapir snapshot enricher walks this to surface a
  /// `MagicStateMixin` controller's `rxStatus` per snapshot).
  /// Returns the live values in registration order, newest last; a type
  /// registered again with [put] moves to the end.
  static Iterable<Object> get controllers =>
      _controllers.values.whereType<Object>();

  // ---------------------------------------------------------------------------
  // View Registry
  // ---------------------------------------------------------------------------

  /// Access the view registry to customize UI components.
  ///
  /// ```dart
  /// Magic.view.setLoadingBuilder((context, message) {
  ///   return MyCustomLoadingWidget();
  /// });
  /// ```
  static MagicViewRegistry get view => MagicViewRegistry.instance;

  // ---------------------------------------------------------------------------
  // Global UI Helpers (Context-Free!)
  // ---------------------------------------------------------------------------

  /// Show a snackbar notification.
  ///
  /// Can be called from anywhere - controllers, services, or pure Dart classes.
  ///
  /// ```dart
  /// Magic.snackbar('Success', 'User created!');
  /// Magic.snackbar('Error', 'Failed', type: 'error');
  /// ```
  static void snackbar(
    String title,
    String message, {
    String type = 'info',
    Duration? duration,
  }) {
    MagicFeedback.showSnackbar(title, message, type: type, duration: duration);
  }

  /// Show a success snackbar.
  ///
  /// ```dart
  /// Magic.success('Done', 'Profile updated');
  /// ```
  static void success(String title, String message) {
    MagicFeedback.success(title, message);
  }

  /// Show an error snackbar.
  ///
  /// ```dart
  /// Magic.error('Error', 'Failed to save');
  /// ```
  static void error(String title, String message) {
    MagicFeedback.error(title, message);
  }

  /// Show a toast notification.
  ///
  /// A lighter alternative to snackbar for brief messages.
  ///
  /// ```dart
  /// Magic.toast('Copied to clipboard');
  /// ```
  static void toast(
    String message, {
    Duration duration = const Duration(seconds: 2),
  }) {
    MagicFeedback.toast(message, duration: duration);
  }

  /// Show a custom dialog.
  ///
  /// ```dart
  /// Magic.dialog(
  ///   AlertDialog(
  ///     title: Text('Confirm'),
  ///     content: Text('Are you sure?'),
  ///     actions: [...],
  ///   ),
  /// );
  /// ```
  ///
  /// [barrierDismissible] falls back to `view.dialog.barrier_dismissible`
  /// (`true` by default) when null.
  static Future<T?> dialog<T>(Widget dialog, {bool? barrierDismissible}) {
    return MagicFeedback.showCustomDialog<T>(
      dialog,
      barrierDismissible: barrierDismissible,
    );
  }

  /// Close the currently open dialog, completing [dialog]'s future with
  /// [result] (`null` when omitted).
  ///
  /// ```dart
  /// final name = Magic.dialog<String>(RenameForm());
  /// // ...inside RenameForm:
  /// Magic.closeDialog('Living room');
  /// ```
  static void closeDialog<T>([T? result]) {
    MagicFeedback.closeDialog<T>(result);
  }

  /// Show a confirmation dialog.
  ///
  /// Returns `true` if confirmed, `false` if cancelled.
  ///
  /// ```dart
  /// final confirmed = await Magic.confirm(
  ///   title: 'Delete User',
  ///   message: 'Are you sure?',
  /// );
  /// if (confirmed) deleteUser();
  /// ```
  static Future<bool> confirm({
    required String title,
    required String message,
    String confirmText = 'Confirm',
    String cancelText = 'Cancel',
    bool isDangerous = false,
  }) {
    return MagicFeedback.confirm(
      title: title,
      message: message,
      confirmText: confirmText,
      cancelText: cancelText,
      isDangerous: isDangerous,
    );
  }

  /// Show a loading dialog.
  ///
  /// ```dart
  /// Magic.loading();
  /// await someAsyncOperation();
  /// Magic.closeLoading();
  /// ```
  static void loading({String? message}) {
    MagicFeedback.showLoading(message: message);
  }

  /// Close the loading dialog.
  ///
  /// ```dart
  /// Magic.closeLoading();
  /// ```
  static void closeLoading() {
    MagicFeedback.closeLoading();
  }

  /// Check if a loading dialog is currently shown.
  static bool get isLoading => MagicFeedback.isLoading;

  // ---------------------------------------------------------------------------
  // App Control
  // ---------------------------------------------------------------------------

  /// Restart the application.
  ///
  /// Triggers a full rebuild of the widget tree without a hot restart.
  ///
  /// ```dart
  /// Magic.reload();
  /// ```
  static void reload() {
    MagicAppWidget.restart();
  }
}
