import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../support/magic_platform.dart';

/// Which install of an iOS app the vault runs in.
///
/// iOS keeps the keychain items of an app that is deleted and removes its
/// files, so a file is what tells one install from the next.
final class VaultInstall {
  /// The install whose marker lies in [support], in an app that keeps its own
  /// files in [roots].
  VaultInstall({
    required this.support,
    required this.roots,
    this._now = DateTime.now,
  });

  /// Replaces what [ofApp] answers. Without it no test reaches the marker,
  /// since [ofApp] asks the operating system and not
  /// `defaultTargetPlatform`.
  @visibleForTesting
  static VaultInstall? debugOverride;

  /// A file older than this was not written by the launch that is starting.
  static const Duration _launch = Duration(minutes: 1);

  /// What the marker of an install without earlier items holds. Anything else,
  /// a file cut short included, is read as the keys moved so far.
  static const String _ownItems = 'own';

  /// Application Support: deleted with the app, and never purged by the
  /// system as the caches are.
  final Directory support;

  /// Where the app and its plugins write.
  final List<Directory> roots;

  final DateTime Function() _now;

  /// The keys moved so far, or `null` when no earlier version left any item.
  late Set<String>? _moved = _readMoved();

  /// The install this process runs in, or `null` where the system removes an
  /// app's secure items itself. An Apple TV keeps its files only in the cache,
  /// which may be purged, so a marker there would say nothing.
  static Future<VaultInstall?> ofApp() async {
    final VaultInstall? override = debugOverride;
    if (override != null || !Platform.isIOS || MagicPlatform.isTvOS) {
      return override;
    }

    final Directory support = await getApplicationSupportDirectory();

    return VaultInstall(
      support: support,
      roots: <Directory>[
        await getApplicationDocumentsDirectory(),
        support.parent,
      ],
    );
  }

  File get _marker => File(p.join(support.path, 'magic_vault_install'));

  /// Whether the vault was made ready in this install.
  bool get isPrepared => _marker.existsSync();

  /// Whether the app ran in this install before the launch that is starting,
  /// which a version from before the marker leaves no other trace of.
  ///
  /// Only files count: the system makes the directories as it installs, and
  /// the launch images in `Library/SplashBoard` before the first launch. A
  /// plugin may have written files already in this launch, so a new one proves
  /// nothing, while one dated in the future was written before the clock was
  /// set back. Files that cannot be read answer true, since the other answer
  /// removes what the person stored.
  ///
  /// Looked up once: a launch that has to try again finds its own files old.
  late final bool hasRunBefore = _findsEarlierFiles();

  /// Writes the marker. [keepsItems] says that an earlier version may have
  /// left items here, which are then moved one by one ([mayHoldEarlier]).
  void markPrepared({required bool keepsItems}) {
    _moved = keepsItems ? <String>{} : null;
    _save();
  }

  /// Whether the item under [key] may still be as an earlier version stored it.
  bool mayHoldEarlier(String key) => !(_moved?.contains(key) ?? true);

  /// Remembers that the item under [key] is stored as this version does.
  void markMoved(String key) {
    _moved?.add(key);
    _save();
  }

  void _save() => _marker
    ..createSync(recursive: true)
    ..writeAsStringSync(switch (_moved) {
      final Set<String> keys => jsonEncode(keys.toList()),
      null => _ownItems,
    }, flush: true);

  Set<String>? _readMoved() {
    try {
      final String held = _marker.readAsStringSync();

      return held == _ownItems
          ? null
          : (jsonDecode(held) as List<Object?>).whereType<String>().toSet();
    } on Exception {
      // Moving a key twice costs one write; leaving it out could lose it.
      return <String>{};
    }
  }

  bool _findsEarlierFiles() {
    final DateTime now = _now();
    final String launchImages = p.join(support.parent.path, 'SplashBoard');

    bool isEarlier(File file) {
      final FileStat stat = file.statSync();

      return stat.type != FileSystemEntityType.notFound &&
          (stat.modified.isBefore(now.subtract(_launch)) ||
              stat.modified.isAfter(now.add(_launch)));
    }

    try {
      return roots
          .where((Directory root) => root.existsSync())
          .expand(
            (Directory root) =>
                root.listSync(recursive: true, followLinks: false),
          )
          .whereType<File>()
          .where((File file) => !p.isWithin(launchImages, file.path))
          .any(isEarlier);
    } on FileSystemException {
      return true;
    }
  }
}
