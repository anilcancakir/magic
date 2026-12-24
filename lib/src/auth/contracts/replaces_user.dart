import '../authenticatable.dart';

/// A guard that can put the user a write answered in place of the signed-in
/// one.
///
/// Separate from `Guard` and `RefreshesUser` because a member added to either
/// breaks every class that implements it. `Auth.replaceUser` needs a guard
/// that implements both this and `Guard`, and throws an [UnsupportedError] on
/// one that does not. `BaseGuard` does, so a guard that extends it has nothing
/// to add.
abstract interface class ReplacesUser {
  /// Put [user] in place of the signed-in user and keep it for the next start.
  ///
  /// Answers false and changes nothing when [user] is not the account signed
  /// in, compared by id, or when nobody is. Answers false as well when the
  /// session ended or changed before [user] was stored, and leaves nothing of
  /// [user] in the session that followed.
  Future<bool> replaceUser(Authenticatable user);
}
