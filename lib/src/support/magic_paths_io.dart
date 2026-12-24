import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../security/tester_vault_file_io.dart';
import 'magic_platform.dart';

/// Where an app keeps its files on disk (IO implementation).
abstract final class MagicPaths {
  /// The directory the app keeps its own data in, created when missing.
  ///
  /// The documents directory everywhere except tvOS and flutter-tester. An
  /// Apple TV denies writes to Documents and cannot create Application Support,
  /// so the data lives in `app_data` under the cache directory instead. The
  /// system may purge `Library/Caches` when storage runs low, so what is kept
  /// there must be rebuildable.
  ///
  /// Under `flutter run -d flutter-tester` it is `app_data` in the directory
  /// that command makes for the run, beside the vault file: the documents
  /// directory there is the user's own, so every app and every run on the
  /// machine would open the same database.
  static Future<Directory> appData() async {
    if (MagicPlatform.isFlutterTester) {
      final String run = TesterVaultFile.ofProcess().directory;

      return Directory(p.join(run, 'app_data')).create();
    }

    if (!MagicPlatform.isTvOS) {
      final Directory documents = await getApplicationDocumentsDirectory();

      return documents.create(recursive: true);
    }

    final Directory cache = await getApplicationCacheDirectory();

    return Directory(p.join(cache.path, 'app_data')).create(recursive: true);
  }
}
