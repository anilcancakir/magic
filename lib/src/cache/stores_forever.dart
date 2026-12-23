/// A cache store that can keep a value until it is removed.
///
/// Separate from `CacheStore` because a member added there breaks every class
/// that implements it. `Cache.forever` needs a store that implements both, and
/// throws an [UnsupportedError] on one that does not.
abstract interface class StoresForever {
  /// Store [value] under [key] with no expiry, replacing any entry and expiry
  /// it had: it is gone only after `forget`, `flush` or a later `put`.
  Future<void> forever(String key, dynamic value);
}
