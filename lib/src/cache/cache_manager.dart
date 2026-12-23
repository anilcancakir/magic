import '../events/event_dispatcher.dart';
import '../facades/config.dart';
import 'cache_store.dart';
import 'events/cache_events.dart';
import 'stores_forever.dart';

/// The Cache Manager.
///
/// This service acts as a manager for various cache drivers.
/// It resolves the active driver based on configuration and proxies calls to it.
class CacheManager implements CacheStore, StoresForever {
  /// Get a cache driver instance.
  ///
  /// [driver] The name of the driver to retrieve. If null, uses default config.
  CacheStore driver([String? driver]) {
    // If specific driver requested, resolve it
    // For now we primarily support the default one from config
    return _resolve(driver);
  }

  /// Get the default cache driver instance from config.
  CacheStore _getDefaultDriver() {
    final driver = Config.get('cache.driver');

    if (driver is CacheStore) {
      return driver;
    }

    throw Exception(
      'Cache driver must be an instance of CacheStore. '
      'Check your config/defaults.dart.',
    );
  }

  /// Resolve a driver instance (Legacy support or multi-driver map).
  ///
  /// Since we are now using instances in config, we just return the default reference.
  /// If we wanted named drivers in config, we'd look them up here.
  CacheStore _resolve(String? driverName) {
    if (driverName == null) {
      return _getDefaultDriver();
    }
    // Expand here if we add named driver support in config
    return _getDefaultDriver();
  }

  // ---------------------------------------------------------------------------
  // Proxy Methods (Forward to Default Driver)
  // ---------------------------------------------------------------------------

  @override
  Future<void> init() {
    return driver().init();
  }

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    // Presence decides hit/miss, not value-vs-default equality: a stored value
    // that happens to equal defaultValue (or a stored null) is still a hit.
    final present = driver().has(key);
    final value = driver().get(key, defaultValue: defaultValue);
    if (present) {
      EventDispatcher.instance.dispatch(CacheHit(key, value));
    } else {
      EventDispatcher.instance.dispatch(CacheMiss(key));
    }
    return value;
  }

  @override
  Future<void> put(String key, dynamic value, {Duration? ttl}) async {
    await driver().put(key, value, ttl: ttl);
    EventDispatcher.instance.dispatch(CachePut(key, value, ttl: ttl));
  }

  /// Throws an [UnsupportedError] when the driver does not implement
  /// [StoresForever]: a plain `put` would expire, or not, as that driver
  /// pleases.
  @override
  Future<void> forever(String key, dynamic value) async {
    final Object store = driver();
    if (store is! StoresForever) {
      throw UnsupportedError(
        'Cache.forever needs a cache driver that implements StoresForever, '
        'and ${store.runtimeType} does not.',
      );
    }

    await store.forever(key, value);
    EventDispatcher.instance.dispatch(CachePut(key, value, forever: true));
  }

  @override
  bool has(String key) {
    return driver().has(key);
  }

  @override
  Future<void> forget(String key) async {
    await driver().forget(key);
    EventDispatcher.instance.dispatch(CacheForget(key));
  }

  @override
  Future<void> flush() async {
    await driver().flush();
    EventDispatcher.instance.dispatch(CacheFlush());
  }
}
