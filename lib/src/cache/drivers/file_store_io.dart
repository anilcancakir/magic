import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:flutter/foundation.dart';

import '../cache_store.dart';
import '../stores_forever.dart';
import '../../facades/config.dart';
import '../../support/magic_paths.dart';

/// Native File-based Cache Driver (IO Implementation).
class FileStore implements CacheStore, StoresForever {
  /// The in-memory cache.
  Map<String, dynamic> _memory = {};

  /// The file where data is persisted.
  File? _file;

  /// Where a write goes before it is renamed over [_file].
  File? _temporary;

  /// The writes under way, null when there are none. Never fails.
  Future<void>? _writing;

  /// One per change the next write will carry.
  ///
  /// Not one future for all of them: an error does not cross into another
  /// error zone, so a caller in one would never hear of a failed write.
  List<Completer<void>> _waiting = [];

  /// The number the last store opened on each path took for its temporary file.
  ///
  /// Two stores on one file must not write to the same one. Counted, not
  /// random, so the next start overwrites what a killed write left behind. It
  /// tells the stores of one isolate apart, not two isolates or processes.
  static final Map<String, int> _storesOf = {};

  /// The name of the file (without extension).
  final String fileName;

  FileStore({this.fileName = 'magic_cache'});

  /// Constants for storage keys
  static const String _keyPayload = 'payload';
  static const String _keyExpireAt = 'expire_at';

  @override
  Future<void> init() async {
    final dir = await MagicPaths.appData();
    final path = p.join(dir.path, '$fileName.json');

    // A second init reads the file again, so a change still on its way there
    // would be lost from memory.
    while (_writing != null) {
      await _writing;
    }

    if (_file?.path != path) {
      final int number = _storesOf.update(
        path,
        (n) => n + 1,
        ifAbsent: () => 0,
      );
      _file = File(path);
      _temporary = File('$path.$number.tmp');
    }

    // Read in the turn the wait above ended: a change stored while an
    // asynchronous read ran would be replaced by the older content.
    if (_file!.existsSync()) {
      try {
        // An empty file fails to decode as well, so it is reported too.
        final content = _file!.readAsStringSync();
        _memory = json.decode(content) as Map<String, dynamic>;
      } catch (e) {
        // Starting fresh is the right answer for a cache: the data is by
        // definition reproducible, and refusing to boot over it would be
        // worse than losing it. But doing it silently means a file that is
        // corrupt on every launch looks exactly like a cache that is merely
        // cold, so the reason is printed rather than swallowed.
        debugPrint('FileStore: cache file unreadable, starting fresh ($e)');
        _memory = {};
      }
    } else {
      _memory = {};
    }
  }

  @override
  dynamic get(String key, {dynamic defaultValue}) {
    if (!_memory.containsKey(key)) {
      return defaultValue;
    }

    final data = _memory[key];

    if (data is! Map) {
      // Evicted from memory only. `get` is synchronous, so the write this used
      // to fire could not be awaited: a failure had nowhere to go and became
      // an unhandled async error, and reading N stale keys rewrote the whole
      // file N times. Correctness does not need it, because expiry and shape
      // are re-checked on every read, so a row left on disk is inert. The next
      // write persists the map without it.
      _memory.remove(key);
      return defaultValue;
    }

    final int? expireAt = data[_keyExpireAt] as int?;
    if (expireAt != null) {
      if (DateTime.now().millisecondsSinceEpoch > expireAt) {
        _memory.remove(key);
        return defaultValue; // Expired
      }
    }

    return data[_keyPayload];
  }

  @override
  Future<void> put(String key, dynamic value, {Duration? ttl}) async {
    // defaults to 1 hour if not set
    final duration = ttl ?? Duration(seconds: Config.get('cache.ttl', 3600)!);
    final int expireAt = DateTime.now().add(duration).millisecondsSinceEpoch;

    await _store(key, {_keyPayload: value, _keyExpireAt: expireAt});
  }

  @override
  Future<void> forever(String key, dynamic value) async {
    // `get` reads an entry without an expiry as one that never expires.
    await _store(key, {_keyPayload: value});
  }

  @override
  bool has(String key) {
    return get(key) != null;
  }

  @override
  Future<void> forget(String key) async {
    _memory.remove(key);
    await _persist();
  }

  @override
  Future<void> flush() async {
    _memory.clear();
    await _persist();
  }

  /// Puts [entry] in memory and on disk.
  ///
  /// Throws a [JsonUnsupportedObjectError] before the entry is in memory when
  /// it cannot be encoded: kept there, it would fail every later write of the
  /// whole map, whichever key that write is for.
  Future<void> _store(String key, Map<String, dynamic> entry) async {
    json.encode(entry);
    _memory[key] = entry;

    await _persist();
  }

  /// Persist the in-memory cache to disk.
  ///
  /// Completes once a write that began after this call has ended, with the
  /// error of that write if it failed. Changes made while a write is under way
  /// share the next one.
  Future<void> _persist() {
    if (_file == null) return Future<void>.value();

    final waiting = Completer<void>();
    _waiting.add(waiting);
    // The root zone, because a write begun in the fake time of a widget test
    // would stop with that test and hold up every later one of this store.
    _writing ??= Zone.root.run(_writeWaiting);

    return waiting.future;
  }

  /// Writes until no change is waiting, one write at a time.
  Future<void> _writeWaiting() async {
    while (_waiting.isNotEmpty) {
      final List<Completer<void>> carried = _waiting;
      _waiting = [];

      try {
        await _write();
        for (final change in carried) {
          change.complete();
        }
      } catch (error, stackTrace) {
        for (final change in carried) {
          change.completeError(error, stackTrace);
        }
      }
    }

    _writing = null;
  }

  /// Replaces the cache file in one step, so a process that ends at any point
  /// leaves the old content or the new one, never a cut file.
  Future<void> _write() async {
    await _temporary!.writeAsString(json.encode(_memory), flush: true);
    await _temporary!.rename(_file!.path);
  }
}
