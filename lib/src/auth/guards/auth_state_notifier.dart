import 'package:flutter/foundation.dart';

/// The `stateNotifier` of the guards magic builds.
///
/// A guard can be disposed while a restore, a sign-in or a user sync of it is
/// still in the air. What lands afterwards still counts in [value], which the
/// guard compares, but notifies nobody instead of throwing. A disposed one
/// ignores a new listener too: a router or a widget built before `Auth.fake()`
/// replaced the guard still holds the old notifier.
class AuthStateNotifier extends ValueNotifier<int> {
  AuthStateNotifier() : super(0);

  bool _isDisposed = false;

  /// How many [notifyListeners] calls are running, one inside the other.
  int _notifying = 0;

  @override
  void addListener(VoidCallback listener) {
    if (!_isDisposed) super.addListener(listener);
  }

  @override
  void notifyListeners() {
    if (_isDisposed) return;

    _notifying++;
    super.notifyListeners();
    _notifying--;

    if (_isDisposed && _notifying == 0) super.dispose();
  }

  /// Safe to call again: a custom driver may answer one guard under two names,
  /// and both are dropped together. A listener may call it as well: Flutter
  /// refuses a disposal while it notifies, so that one waits for the end.
  @override
  void dispose() {
    if (_isDisposed) return;

    _isDisposed = true;
    if (_notifying == 0) super.dispose();
  }
}
