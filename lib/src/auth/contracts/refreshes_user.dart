import '../../database/eloquent/model.dart';

/// A guard that can read the signed-in user again from the backend.
///
/// Separate from `Guard` because a member added there breaks every class that
/// implements it. `Auth.refreshUser` needs a guard that implements both, and
/// throws an [UnsupportedError] on one that does not. `BaseGuard` does, so a
/// guard that extends it has nothing to add.
abstract interface class RefreshesUser {
  /// Ask the backend for the signed-in user and hold the answer.
  ///
  /// Answers the new user, or null when nothing was applied: nobody is signed
  /// in, the backend gave no user, or the session changed while the request
  /// ran. A backend that could not be reached leaves the held user as it is.
  Future<T?> refreshUser<T extends Model>();
}
