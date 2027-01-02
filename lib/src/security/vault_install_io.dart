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

  /// Application Support: deleted with the app, and never purged by the
  /// system as the caches are.
  final Directory support;

  /// Where the app and its plugins write.
  final List<Directory> roots;

  final DateTime Function() _now;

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
  /// Only files count: the system makes the directories as it installs. A
  /// plugin may have written files already in this launch, so a new one proves
  /// nothing. Files that cannot be read answer true, since the other answer
  /// removes what the person stored.
  bool get hasRunBefore {
    final DateTime started = _now().subtract(_launch);

    try {
      return roots
          .where((Directory root) => root.existsSync())
          .expand(
            (Directory root) =>
                root.listSync(recursive: true, followLinks: false),
          )
          .whereType<File>()
          .any((File file) => file.statSync().modified.isBefore(started));
    } on FileSystemException {
      return true;
    }
  }

  void markPrepared() => _marker.createSync(recursive: true);
}
