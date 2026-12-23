/// A network interceptor that has to know which credential was in force when a
/// request was made.
///
/// A driver runs its interceptors on a later turn than the call that made the
/// request, and the session can be replaced in between.
abstract interface class KeepsCredential {
  /// Note the credential in force now, as the request is made, or answer null
  /// when there is none.
  ///
  /// The driver calls the result once, just before its first interceptor. What
  /// that answers is `MagicRequest.keptCredential` from then on: the noted
  /// credential when the session was replaced meanwhile, otherwise null.
  String? Function()? noteCredential();
}
