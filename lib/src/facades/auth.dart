import 'package:flutter/foundation.dart';

import '../auth/auth_manager.dart';
import '../auth/authenticatable.dart';
import '../auth/contracts/guard.dart';
import '../auth/contracts/refreshes_user.dart';
import '../auth/contracts/replaces_user.dart';
import '../auth/guards/base_guard.dart';
import '../database/eloquent/model.dart';
import '../foundation/magic.dart';
import '../testing/fake_auth_manager.dart';

/// The Auth Facade.
///
/// Provides static access to the authentication system.
/// Proxies calls to the default guard.
///
/// ## Quick Reference
///
/// ```dart
/// // Login (app handles API call, passes result)
/// final response = await Http.post('/login', data: credentials);
/// final user = User.fromMap(response['data']['user']);
/// await Auth.login({'token': response['data']['token']}, user);
///
/// // Check if logged in
/// if (Auth.check()) {
///   print('User: ${Auth.user<User>()?.name}');
/// }
///
/// // Logout
/// await Auth.logout();
///
/// // Restore on app boot
/// await Auth.restore();
/// ```
///
/// ## Multiple Guards
///
/// ```dart
/// final apiGuard = Auth.guard('api');
/// await apiGuard.login(data, user);
/// ```
class Auth {
  /// The auth manager instance.
  static AuthManager get _manager => Magic.make<AuthManager>('auth');

  /// Get the auth manager.
  static AuthManager get manager => _manager;

  /// Get a guard instance.
  ///
  /// If no name is provided, returns the default guard.
  static Guard guard([String? name]) => _manager.guard(name);

  // ---------------------------------------------------------------------------
  // Authentication Methods
  // ---------------------------------------------------------------------------

  /// Login with data and set the authenticated user.
  ///
  /// The app is responsible for making the API call and parsing the response.
  /// This method stores credentials and sets the user.
  ///
  /// ```dart
  /// final response = await Http.post('/login', data: {'email': ..., 'password': ...});
  /// if (response.successful) {
  ///   final user = User.fromMap(response['data']['user']);
  ///   await Auth.login({'token': response['data']['token']}, user);
  ///   MagicRoute.to('/dashboard');
  /// }
  /// ```
  static Future<void> login(Map<String, dynamic> data, Authenticatable user) =>
      guard().login(data, user);

  /// Log the user out.
  ///
  /// Clears stored credentials and user from memory.
  ///
  /// ```dart
  /// await Http.post('/logout'); // Optional API call
  /// await Auth.logout();
  /// MagicRoute.to('/login');
  /// ```
  static Future<void> logout() => guard().logout();

  // ---------------------------------------------------------------------------
  // State Methods
  // ---------------------------------------------------------------------------

  /// Check if the user is authenticated.
  ///
  /// ```dart
  /// if (Auth.check()) {
  ///   showDashboard();
  /// } else {
  ///   showLogin();
  /// }
  /// ```
  static bool check() => guard().check();

  /// Check if the user is a guest (not authenticated).
  static bool get guest => guard().guest;

  /// Get the authenticated user.
  ///
  /// Returns `null` if not authenticated.
  ///
  /// ```dart
  /// final user = Auth.user<User>();
  /// print(user?.name ?? 'Guest');
  /// ```
  static T? user<T extends Model>() => guard().user<T>();

  /// Get the authenticated user's ID.
  static dynamic id() => guard().id();

  // ---------------------------------------------------------------------------
  // Token Methods
  // ---------------------------------------------------------------------------

  /// Check if a stored token exists.
  ///
  /// ```dart
  /// if (await Auth.hasToken()) {
  ///   await Auth.restore();
  /// }
  /// ```
  static Future<bool> hasToken() => guard().hasToken();

  /// Get the stored token.
  ///
  /// ```dart
  /// final token = await Auth.getToken();
  /// headers['Authorization'] = 'Bearer $token';
  /// ```
  static Future<String?> getToken() => guard().getToken();

  // ---------------------------------------------------------------------------
  // Configuration Methods
  // ---------------------------------------------------------------------------

  /// Register the user model factory.
  ///
  /// ```dart
  /// Auth.registerModel<User>(User.fromMap);
  /// ```
  static void registerModel<T>(
    Authenticatable Function(Map<String, dynamic> data) factory,
  ) {
    _manager.setUserFactory(factory);
  }

  // ---------------------------------------------------------------------------
  // Token Refresh
  // ---------------------------------------------------------------------------

  /// Manually refresh the authentication token.
  ///
  /// Returns `true` if refresh was successful. With a guard that extends
  /// [BaseGuard], a refresh the interceptor or a user sync already runs for the
  /// session is shared, not repeated.
  ///
  /// ```dart
  /// final success = await Auth.refreshToken();
  /// ```
  static Future<bool> refreshToken() {
    final current = guard();

    return current is BaseGuard
        ? current.refreshForRequest()
        : current.refreshToken();
  }

  // ---------------------------------------------------------------------------
  // Session Methods
  // ---------------------------------------------------------------------------

  /// Restore session from storage.
  ///
  /// Called on app boot to restore user from stored token.
  ///
  /// ```dart
  /// await Auth.restore();
  /// if (Auth.check()) {
  ///   MagicRoute.to('/dashboard');
  /// } else {
  ///   MagicRoute.to('/login');
  /// }
  /// ```
  static Future<void> restore() => guard().restore();

  /// Read the signed-in user again from the backend, for a change the server
  /// made on its own: a purchase, an accepted invitation, a verified email.
  ///
  /// Answers the new user, or null when nothing was applied. A failed request
  /// leaves the user alone; a 401 or a 403 ends the session, as it does for
  /// [restore], except a 401 whose token refresh nobody answered, which keeps
  /// the user. See `BaseGuard.refreshUser` for what drops an answer.
  ///
  /// Throws an [UnsupportedError] when the guard does not implement
  /// [RefreshesUser], which every guard that extends `BaseGuard` does.
  ///
  /// ```dart
  /// await Http.post('/purchases', data: receipt);
  /// final user = await Auth.refreshUser<User>();
  /// ```
  static Future<T?> refreshUser<T extends Model>() async {
    final Object current = guard();
    if (current is! RefreshesUser) {
      throw UnsupportedError(
        'Auth.refreshUser needs a guard that implements RefreshesUser, and '
        '${current.runtimeType} does not.',
      );
    }

    return current.refreshUser<T>();
  }

  /// Put [user], the account a write answered, in place of the signed-in user
  /// and in the cache the next start reads, without a second request.
  ///
  /// Answers false and changes nothing when nobody is signed in, when another
  /// account is, or while a sign-in is storing its token or a sign-out is
  /// running, so an answer that arrives late is dropped. Answers false as well
  /// when either began before [user] was cached. `stateNotifier` moves once
  /// and no `AuthRestored` is dispatched; see `BaseGuard.replaceUser` for why.
  ///
  /// Throws an [UnsupportedError] when the guard does not implement
  /// [ReplacesUser], which every guard that extends `BaseGuard` does.
  ///
  /// ```dart
  /// final response = await Http.put('/user/profile', data: form);
  /// if (response.successful) {
  ///   await Auth.replaceUser(User.fromMap(response['data']));
  /// }
  /// ```
  static Future<bool> replaceUser(Authenticatable user) async {
    final Object current = guard();
    if (current is! ReplacesUser) {
      throw UnsupportedError(
        'Auth.replaceUser needs a guard that implements ReplacesUser, and '
        '${current.runtimeType} does not.',
      );
    }

    return current.replaceUser(user);
  }

  // ---------------------------------------------------------------------------
  // Reactive State
  // ---------------------------------------------------------------------------

  /// Notifier that bumps on every auth state change.
  ///
  /// Listen to this in layout widgets to automatically rebuild
  /// when the user logs in, logs out, or auth is restored.
  ///
  /// ```dart
  /// Auth.stateNotifier.addListener(() => setState(() {}));
  /// ```
  static ValueNotifier<int> get stateNotifier => guard().stateNotifier;

  // ---------------------------------------------------------------------------
  // Testing
  // ---------------------------------------------------------------------------

  /// Replace the auth manager with a [FakeAuthManager] for testing.
  ///
  /// Optionally pre-authenticates with the given [user].
  ///
  /// ```dart
  /// final fake = Auth.fake(user: myUser);
  /// expect(Auth.check(), isTrue);
  /// fake.assertLoggedIn();
  /// ```
  static FakeAuthManager fake({Authenticatable? user}) {
    _disposeFake();
    final driver = FakeAuthManager(user: user);
    Magic.app.setInstance('auth', driver);
    return driver;
  }

  /// Remove the fake and restore normal auth resolution.
  static void unfake() {
    _disposeFake();
    Magic.app.removeInstance('auth');
  }

  /// Only a fake is disposed: the real manager comes back after [unfake], with
  /// the guards the router may already listen to.
  static void _disposeFake() {
    if (!Magic.bound('auth')) return;

    if (Magic.make<Object>('auth') case final FakeAuthManager fake) {
      fake.dispose();
    }
  }
}
