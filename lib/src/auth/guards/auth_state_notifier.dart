import 'package:flutter/foundation.dart';

/// The `stateNotifier` of the guards magic builds.
///
/// A guard can be disposed while a restore, a sign-in or a user sync of it is
/// still in the air. What lands afterwards still counts in [value], which the
/// guard compares, but notifies nobody instead of throwing. Adding a listener
/// to a disposed one still throws.
class AuthStateNotifier extends ValueNotifier<int> {
  AuthStateNotifier() : super(0);

  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  /// Safe to call again: a custom driver may answer one guard under two names,
  /// and both are dropped together.
  @override
  void dispose() {
    if (_isDisposed) return;

    _isDisposed = true;
    super.dispose();
  }
}
