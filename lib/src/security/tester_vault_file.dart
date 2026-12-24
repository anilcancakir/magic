/// The web side of the vault file: a browser has no file to keep items in.
///
/// It gives the web build a type to compile against and is never built there,
/// because `MagicPlatform.isFlutterTester` is always false in a browser. The
/// class that does the work is in `tester_vault_file_io.dart`.
final class TesterVaultFile {
  TesterVaultFile.ofProcess() {
    throw UnsupportedError('The vault file needs dart:io.');
  }

  String? read(String key) => null;

  void write(String key, String value) {}

  void remove(String key) {}

  void clear() {}
}
