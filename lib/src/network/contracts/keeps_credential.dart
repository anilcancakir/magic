/// A network interceptor that has to know which credential was in force when a
/// request was made.
///
/// A driver runs its interceptors on a later turn than the call that made the
/// request, and the session can be replaced in between.
abstract interface class KeepsCredential {
  /// Note the credential in force now, or answer null when there is none.
  ///
  /// The driver notes it as the request is made and again after each
  /// interceptor, and calls the result as the next one starts: the noted
  /// credential when the session was replaced meanwhile, otherwise null. The
  /// first one answered is `MagicRequest.keptCredential` from then on.
  String? Function()? noteCredential();
}
