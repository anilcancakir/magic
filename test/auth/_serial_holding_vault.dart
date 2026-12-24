import 'dart:async';

import 'package:magic/testing.dart';

/// A vault whose operations land one at a time in the order they were issued,
/// as `MagicVaultService`'s do, and which holds the next write of [holdPut] or
/// the next delete of [holdRemove] until [release] completes.
class SerialHoldingVault extends FakeVaultService {
  String? holdPut;
  String? holdRemove;

  /// The key whose next read answers late, with the value it read at once.
  String? holdGet;

  /// The value whose write fails as a locked keychain's does, or null.
  String? refuseValue;

  /// The key whose delete fails, or null.
  String? refuseRemove;

  /// Completes when the held operation has started and is waiting.
  final Completer<void> started = Completer<void>();
  final Completer<void> release = Completer<void>();

  Future<void> _tail = Future<void>.value();

  @override
  Future<void> put(String key, String value) => _inOrder(() async {
    if (key == holdPut) await _hold();
    if (value == refuseValue) throw StateError('locked');

    await super.put(key, value);
  });

  @override
  Future<String?> get(String key) => _inOrder(() async {
    final value = await super.get(key);
    if (key == holdGet) await _hold();

    return value;
  });

  @override
  Future<void> remove(String key) => _inOrder(() async {
    if (key == holdRemove) await _hold();
    if (key == refuseRemove) throw StateError('locked');

    await super.remove(key);
  });

  Future<void> _hold() {
    if (!started.isCompleted) started.complete();

    return release.future;
  }

  Future<T> _inOrder<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _) {});

    return result;
  }
}
