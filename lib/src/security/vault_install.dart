/// The web side of the install marker: a browser clears its storage itself.
///
/// The class that does the work is in `vault_install_io.dart`.
abstract final class VaultInstall {
  static Future<VaultInstall?> ofApp() async => null;

  bool get isPrepared;

  bool get hasRunBefore;

  void markPrepared({required bool keepsItems});

  bool mayHoldEarlier(String key);

  void markMoved(String key);
}
