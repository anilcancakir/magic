import 'package:flutter/foundation.dart';

import 'contracts/guard.dart';
import 'guards/base_guard.dart';

/// A guard's `stateNotifier` without the moment in which a sign-in to another
/// account holds nobody.
///
/// For a listener that acts on who is signed in and would undo its work a
/// moment later. Every such moment ends in a notification that does come
/// through: the new user, the earlier one after a failure, or a sign-out.
///
/// It listens to the guard only while somebody listens to it.
class SettledAuthState extends ChangeNotifier {
  SettledAuthState(this._guard);

  final Guard _guard;

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) _guard.stateNotifier.addListener(_relay);
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _guard.stateNotifier.removeListener(_relay);
  }

  void _relay() {
    final guard = _guard;
    if (guard is BaseGuard && guard.isSwitchingAccount) return;

    notifyListeners();
  }
}
