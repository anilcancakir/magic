import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

/// The vault items of an app that `flutter run -d flutter-tester` runs, in one
/// plain-text file.
///
/// The file lies in the directory `flutter run` makes in the system temp
/// directory for this one process. That name is new on every run, so no other
/// process finds the file, a reused process id included; it stays the same over
/// a hot restart; and `flutter run` deletes the directory when it ends, unless
/// it was killed or its terminal closed.
///
/// Every operation reads or writes the whole file at once, and throws a
/// [FileSystemException] or a [ProcessException] when it cannot. No message
/// carries a key or a value.
final class TesterVaultFile {
  /// The file in [directory], which has to exist and be private to this user.
  const TesterVaultFile(this.directory);

  /// The file of the running process.
  factory TesterVaultFile.ofProcess() => TesterVaultFile(
    debugDirectory ?? runDirectory(Platform.executableArguments),
  );

  static const String _directoryArgument = '--flutter-assets-dir=';

  /// The permission bits of the group and of everyone else.
  static const int _sharedBits = 0x3F;

  /// Replaces the directory [TesterVaultFile.ofProcess] uses. `null` reads it
  /// from the process.
  @visibleForTesting
  static String? debugDirectory;

  final String directory;

  String get _path => '$directory/magic_vault.json';

  /// The directory `flutter run` made for the process with these [arguments].
  @visibleForTesting
  static String runDirectory(List<String> arguments) {
    for (final String argument in arguments) {
      if (argument.startsWith(_directoryArgument)) {
        return argument.substring(_directoryArgument.length);
      }
    }

    throw const FileSystemException(
      'The Flutter tester was started without $_directoryArgument',
    );
  }

  String? read(String key) => _load()[key];

  void write(String key, String value) => _save(_load()..[key] = value);

  void remove(String key) => _save(_load()..remove(key));

  void clear() => _save(_load()..clear());

  Map<String, String> _load() {
    _requirePrivate(directory, FileSystemEntityType.directory);
    if (FileSystemEntity.typeSync(_path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return <String, String>{};
    }

    _requirePrivate(_path, FileSystemEntityType.file);
    final String content = File(_path).readAsStringSync();
    try {
      return Map<String, String>.from(jsonDecode(content) as Map);
    } on FormatException {
      // The FormatException quotes the text around the fault, a token
      // included, so it must not travel with this one.
      throw FileSystemException('The vault file is not valid JSON', _path);
    }
  }

  void _save(Map<String, String> items) {
    // 1. A hot restart can stop the write half way. The items go to a second
    // file first, and one left behind by such a write is dropped.
    final File next = File('$_path.new');
    if (FileSystemEntity.typeSync(next.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      next.deleteSync();
    }

    // 2. Close the file to other users while it is still empty.
    next.createSync(exclusive: true);
    _restrictToOwner(next.path);

    // 3. The rename swaps the old items for the new ones in one step.
    next.writeAsStringSync(jsonEncode(items));
    next.renameSync(_path);
  }

  void _restrictToOwner(String path) {
    // Windows has no mode bits; its temp directory belongs to the user.
    if (Platform.isWindows) {
      return;
    }

    final ProcessResult result = Process.runSync('chmod', <String>[
      '600',
      path,
    ]);
    if (result.exitCode != 0) {
      throw FileSystemException('chmod 600 failed: ${result.stderr}', path);
    }
  }

  /// Throws unless [path] is a [type] itself, not a link to one, and closed to
  /// every other user.
  ///
  /// dart:io does not tell who owns a file. Something closed to everyone but
  /// its owner that this process can still use is this user's own.
  void _requirePrivate(String path, FileSystemEntityType type) {
    if (FileSystemEntity.typeSync(path, followLinks: false) != type) {
      throw FileSystemException('Not a $type, or a link to one', path);
    }

    if (!Platform.isWindows &&
        FileStat.statSync(path).mode & _sharedBits != 0) {
      throw FileSystemException('Open to other users', path);
    }
  }
}
