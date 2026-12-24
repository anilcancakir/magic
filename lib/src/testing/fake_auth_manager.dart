import 'package:flutter/foundation.dart';

import '../auth/auth_manager.dart';
import '../auth/authenticatable.dart';
import '../auth/contracts/guard.dart';
import '../auth/contracts/refreshes_user.dart';
import '../auth/contracts/replaces_user.dart';
import '../auth/events/auth_events.dart';
import '../auth/guards/auth_state_notifier.dart';
import '../database/eloquent/model.dart';
import '../facades/event.dart';
import '../support/same_value.dart';

/// A fake [AuthManager] for testing.
///
/// Routes all guard operations through an in-memory [_FakeGuard] instead of
/// resolving real guards from config. Supports assertions and login tracking.
///
/// ```dart
/// final fake = Auth.fake(user: myUser);
///
/// expect(Auth.check(), isTrue);
/// expect(Auth.user<User>(), same(myUser));
///
/// await Auth.logout();
/// fake.assertLoggedOut();
/// ```
class FakeAuthManager extends AuthManager {
  /// The internal fake guard used for all guard resolutions.
  final _FakeGuard _fakeGuard;

  /// Creates a fake auth manager.
  ///
  /// Optionally pre-authenticates with the given [user].
  FakeAuthManager({Authenticatable? user})
    : _fakeGuard = _FakeGuard(user: user),
      super.forTesting();

  /// Always returns the internal [_FakeGuard], regardless of guard name.
  @override
  Guard guard([String? name]) => _fakeGuard;

  /// Clears the fake guard state.
  @override
  void forgetGuards() {
    _fakeGuard.reset();
  }

  /// [forgetGuards] keeps the fake guard, so only this releases its notifier.
  @override
  void dispose() {
    _fakeGuard.stateNotifier.dispose();
  }

  /// Script the backend's answer to every following `Auth.refreshUser()`.
  ///
  /// Null from [answer] stands for a backend that could not be reached. With
  /// nothing scripted the fake confirms the user it holds. A guest is never
  /// asked about, as with a real guard.
  ///
  /// ```dart
  /// Auth.fake(user: freeUser).refreshUserUsing(() => proUser);
  /// ```
  void refreshUserUsing(Authenticatable? Function() answer) {
    _fakeGuard._refreshAnswer = answer;
  }

  // ---------------------------------------------------------------------------
  // Assertions
  // ---------------------------------------------------------------------------

  /// Assert that a user is currently authenticated.
  ///
  /// Throws [AssertionError] if no user is set.
  void assertLoggedIn() {
    if (!_fakeGuard.check()) {
      throw AssertionError(
        'Expected a user to be authenticated but none was found.',
      );
    }
  }

  /// Assert that no user is currently authenticated.
  ///
  /// Throws [AssertionError] if a user is set.
  void assertLoggedOut() {
    if (_fakeGuard.check()) {
      throw AssertionError('Expected no authenticated user but one was found.');
    }
  }

  /// Assert that at least one login attempt was made.
  ///
  /// Throws [AssertionError] if no login calls were recorded.
  void assertLoginAttempted() {
    if (_fakeGuard._loginAttempts.isEmpty) {
      throw AssertionError(
        'Expected at least one login attempt but none were recorded.',
      );
    }
  }

  /// Assert that exactly [expected] login attempts were made.
  ///
  /// Throws [AssertionError] if the count does not match.
  void assertLoginCount(int expected) {
    final actual = _fakeGuard._loginAttempts.length;
    if (actual != expected) {
      throw AssertionError(
        'Expected $expected login attempt(s) but found $actual.',
      );
    }
  }

  /// Assert that `Auth.refreshUser()` was called exactly [expected] times,
  /// whether or not a call applied a user.
  ///
  /// Throws [AssertionError] if the count does not match.
  void assertUserRefreshCount(int expected) {
    final actual = _fakeGuard._userRefreshes;
    if (actual != expected) {
      throw AssertionError(
        'Expected $expected user refresh(es) but found $actual.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Reset
  // ---------------------------------------------------------------------------

  /// Clear all fake state: user, token, login attempts, user refreshes and
  /// the answer [refreshUserUsing] scripted.
  void reset() {
    _fakeGuard.reset();
  }
}

// ---------------------------------------------------------------------------
// Internal fake guard
// ---------------------------------------------------------------------------

class _FakeGuard implements Guard, RefreshesUser, ReplacesUser {
  Authenticatable? _user;
  String? _token;
  Authenticatable? Function()? _refreshAnswer;
  int _userRefreshes = 0;
  final List<Map<String, dynamic>> _loginAttempts = [];

  @override
  final ValueNotifier<int> stateNotifier = AuthStateNotifier();

  _FakeGuard({this._user});

  @override
  bool check() => _user != null;

  @override
  bool get guest => !check();

  @override
  T? user<T extends Model>() => _user as T?;

  @override
  dynamic id() => _user?.authIdentifier;

  @override
  void setUser(Authenticatable user) {
    _user = user;
    stateNotifier.value++;
  }

  @override
  Future<void> login(Map<String, dynamic> data, Authenticatable user) async {
    _user = user;
    _token = data['token'] as String?;
    _loginAttempts.add(data);
    stateNotifier.value++;

    await Event.dispatch(AuthLogin(user));
  }

  @override
  Future<void> logout() async {
    final previous = _user;
    _user = null;
    _token = null;
    stateNotifier.value++;

    await Event.dispatch(AuthLogout(previous));
  }

  @override
  Future<bool> hasToken() => Future<bool>.value(_token != null);

  @override
  Future<String?> getToken() => Future<String?>.value(_token);

  @override
  Future<bool> refreshToken() => Future<bool>.value(false);

  @override
  Future<void> restore() => Future<void>.value();

  @override
  Future<T?> refreshUser<T extends Model>() async {
    _userRefreshes++;

    final held = _user;
    if (held == null) return null;

    final answer = _refreshAnswer;
    final user = answer == null ? held : answer();
    if (user == null) return null;

    final changed = !sameValue(held.toMap(), user.toMap());
    setUser(user);

    await Event.dispatch(AuthRestored(user, changed: changed, refreshed: true));

    return user as T?;
  }

  /// Refuses what `BaseGuard.replaceUser` refuses. The fake stores nothing, so
  /// a sign-in or a sign-out is never found halfway.
  @override
  Future<bool> replaceUser(Authenticatable user) async {
    final held = id();
    if (held == null || '$held' != '${user.authIdentifier}') return false;

    setUser(user);

    return true;
  }

  /// Reset all internal state.
  void reset() {
    _user = null;
    _token = null;
    _refreshAnswer = null;
    _userRefreshes = 0;
    _loginAttempts.clear();
  }
}
