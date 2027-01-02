import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../facades/log.dart';
import '../foundation/magic.dart';
import '../support/magic_platform.dart';
import 'tester_vault_file.dart'
    if (dart.library.io) 'tester_vault_file_io.dart';
import 'vault_install.dart' if (dart.library.io) 'vault_install_io.dart';

/// Exception thrown when a Vault operation fails.
class MagicVaultException implements Exception {
  /// `errSecMissingEntitlement`: the macOS Security framework refused a data
  /// protection keychain operation because the app carries no
  /// `keychain-access-groups` entitlement, which an ad-hoc or unprofiled
  /// build cannot have.
  static const int missingEntitlementStatus = -34018;

  final String message;
  final dynamic originalError;

  MagicVaultException(this.message, [this.originalError]);

  /// The platform status behind this failure, or `null` when the wrapped
  /// error carries none.
  ///
  /// On macOS and iOS this is the `OSStatus` the Security framework
  /// returned (`flutter_secure_storage_darwin` puts it in
  /// `PlatformException.details`; the exception `code` is the same fixed
  /// string for every status, so it cannot tell two failures apart).
  int? get statusCode {
    if (originalError case PlatformException(details: final int status)) {
      return status;
    }

    return null;
  }

  /// Whether the keychain refused the operation for want of the
  /// `keychain-access-groups` entitlement ([missingEntitlementStatus]).
  bool get isMissingEntitlement => statusCode == missingEntitlementStatus;

  @override
  String toString() =>
      'MagicVaultException: $message ${originalError != null ? "($originalError)" : ""}';
}

/// The Magic Vault Service.
///
/// Provides a secure, hardware-backed storage for sensitive data using
/// [FlutterSecureStorage].
///
/// The one exception is an app under `flutter run -d flutter-tester`
/// ([MagicPlatform.isFlutterTester]), where no secure storage exists: the
/// items lie in plain text in a temporary file ([TesterVaultFile]).
class MagicVaultService {
  /// An item the probe writes and removes again; never read by anyone.
  static const String _probeKey = 'magic.vault.keychain_probe';

  /// The macOS keychain this instance was told to use, or `null` to let it
  /// choose on first use (see the constructor).
  final bool? macOsUsesDataProtectionKeychain;

  /// Whether a new install of an iOS app reads what an earlier one stored.
  final bool keepsItemsAcrossInstalls;

  /// How earlier versions stored on iOS. An Apple TV still does: its plugin
  /// finds an item only under the accessibility it was written with.
  static const KeychainAccessibility _earlierAccessibility =
      KeychainAccessibility.first_unlock;

  /// The store as earlier versions opened it, to find what they left.
  late final FlutterSecureStorage _earlier = _build(
    dataProtection: true,
    accessibility: _earlierAccessibility,
  );

  VaultInstall? _install;
  FlutterSecureStorage? _storage;
  Future<FlutterSecureStorage>? _resolving;
  bool? _usesDataProtection;

  /// The operations issued so far, settled in issue order (see [_run]).
  Future<void> _tail = Future<void>.value();

  /// Creates the service.
  ///
  /// [macOsUsesDataProtectionKeychain] chooses which of macOS's two
  /// keychains the items live in. Left `null`, the service decides on its
  /// first operation: it tries the data protection keychain (what
  /// `flutter_secure_storage` itself defaults to, `macos_options.dart:24`)
  /// with one write and delete of a throwaway item, and falls back to the
  /// legacy login keychain, with one warning in the log, when the keychain
  /// answers `errSecMissingEntitlement` (-34018). That is the answer an
  /// ad-hoc build or one without a provisioning profile gets, because the
  /// data protection keychain requires the restricted
  /// `keychain-access-groups` entitlement and therefore an App ID.
  ///
  /// The probe has to write: on such a build a READ of the data protection
  /// keychain does not fail, it finds nothing (`errSecItemNotFound`,
  /// measured), exactly as it would for an item never stored.
  ///
  /// Pass a value to skip the probe and force one keychain. Do that when an
  /// app already holds items in one of them and must keep reading them:
  /// THERE IS NO MIGRATION BETWEEN THE TWO. An item written to one is not
  /// visible from the other, and a miss is indistinguishable from "never
  /// stored" to every caller, including any caller that keeps an encryption
  /// key here and generates a fresh one on a null read, which thereby makes
  /// everything previously encrypted with the old key permanently unreadable. The same split opens when an app that fell back
  /// to the legacy keychain is later signed with a profile: the probe then
  /// picks the data protection keychain and the old items are not there.
  ///
  /// `false` does not set `kSecUseDataProtectionKeychain` to false, it OMITS
  /// the key from the query entirely (`flutter_secure_storage_darwin`
  /// `FlutterSecureStorage.swift:227-231`, guarded by
  /// `params.usesDataProtectionKeychain`), which lands the item in the
  /// legacy login keychain, and that one needs no entitlement.
  ///
  /// iOS keeps an app's items when the app is deleted. The first operation of
  /// a new install removes them, so nobody starts inside the session of the
  /// person who deleted it; [keepsItemsAcrossInstalls] leaves them.
  MagicVaultService({
    this.macOsUsesDataProtectionKeychain,
    this.keepsItemsAcrossInstalls = false,
  });

  /// Named constructor for testing: skips [FlutterSecureStorage] initialisation.
  ///
  /// Use this as the `super` constructor in [FakeVaultService] so that the
  /// `_storage` field is never assigned and therefore never accessed.
  MagicVaultService.forTesting()
    : macOsUsesDataProtectionKeychain = null,
      keepsItemsAcrossInstalls = false;

  /// The macOS keychain in use: the constructor's value when one was given,
  /// otherwise what the probe found.
  ///
  /// `null` until the first operation has resolved it, after a probe that
  /// failed for another reason (the next operation probes again), on every
  /// platform other than macOS when no value was given, and always on the
  /// Flutter tester, which uses no keychain.
  bool? get usesDataProtectionKeychain => _usesDataProtection;

  /// Store a value in the vault.
  Future<void> put(String key, String value) => _run(
    'Failed to write to vault',
    (storage) => _write(storage, key, value),
    onTester: (file) => file.write(key, value),
  );

  /// Retrieve a value from the vault.
  Future<String?> get(String key) => _run(
    'Failed to read from vault',
    (storage) => _read(storage, key),
    onTester: (file) => file.read(key),
  );

  /// Remove a value from the vault.
  Future<void> remove(String key) => _run(
    'Failed to remove from vault',
    (storage) => storage.delete(key: key),
    onTester: (file) => file.remove(key),
  );

  /// Flush all values from the vault.
  Future<void> flush() => _run(
    'Failed to flush vault',
    (storage) => storage.deleteAll(),
    onTester: (file) => file.clear(),
  );

  Future<void> _write(
    FlutterSecureStorage storage,
    String key,
    String value,
  ) async {
    if (!(_install?.mayHoldEarlier(key) ?? false)) {
      return storage.write(key: key, value: value);
    }

    await _replace(storage, key, value, old: await _earlier.read(key: key));
  }

  /// Stores [value] in place of [old], what an earlier version may have left
  /// under [key].
  ///
  /// The keychain allows one item per key whatever its accessibility, and a
  /// write does not find every old one, so the old one goes first. It comes
  /// back when the write fails.
  Future<void> _replace(
    FlutterSecureStorage storage,
    String key,
    String value, {
    required String? old,
  }) async {
    await storage.delete(key: key);
    try {
      await storage.write(key: key, value: value);
    } on PlatformException {
      if (old != null) {
        await _earlier.write(key: key, value: old);
      }
      rethrow;
    }
    _note((install) => install.markMoved(key));
  }

  /// Reads [key]. An item keeps the accessibility it was written with, so one
  /// of an earlier version is written again here to stay out of backups. Only
  /// what the vault is asked for moves: an app may keep items of its own beside
  /// the vault's, with an accessibility or an access group it chose itself.
  Future<String?> _read(FlutterSecureStorage storage, String key) async {
    if (!(_install?.mayHoldEarlier(key) ?? false)) {
      return storage.read(key: key);
    }

    final String? value = await _earlier.read(key: key);
    if (value != null) {
      try {
        await _replace(storage, key, value, old: value);
      } on PlatformException catch (e) {
        // What was read stays good: an item that will not move must not keep
        // the person out. The next read tries again.
        _warn('an item could not be moved to this device only: $e');
      }
    }

    return value;
  }

  /// Writes to the install's marker. A full disk must not take the vault with
  /// it: what is not written down is done again at the next launch.
  void _note(void Function(VaultInstall install) write) {
    try {
      write(_install!);
    } on Exception catch (e) {
      _warn('the marker of this install was not written: $e');
    }
  }

  /// `Log` throws for an unbound `log`, which a service used before
  /// `Magic.init` has booted would otherwise let escape.
  void _warn(String message) {
    if (Magic.bound('log')) {
      Log.warning('Vault: $message');
    }
  }

  /// Runs [operation] once every operation issued before it has finished, or
  /// [onTester] in its place on the Flutter tester.
  ///
  /// The platforms do not keep issue order on their own: on the web a delete
  /// runs `removeItem` at once while a write first awaits its key and
  /// `subtle.encrypt`, so a token written before a sign-out's delete landed
  /// after it and was back on disk. A failure reaches its own caller through
  /// the returned future; the chain only waits for it to settle, so the next
  /// operation still runs. The order needs every operation to finish, so a
  /// platform call that never answers stalls every later Vault call.
  Future<T> _run<T>(
    String failure,
    Future<T> Function(FlutterSecureStorage storage) operation, {
    required T Function(TesterVaultFile file) onTester,
  }) {
    final result = _tail.then(
      (_) => MagicPlatform.isFlutterTester
          ? _performOnTester(failure, onTester)
          : _perform(failure, operation),
    );
    _tail = result.then<void>((_) {}, onError: (Object _) {});

    return result;
  }

  Future<T> _perform<T>(
    String failure,
    Future<T> Function(FlutterSecureStorage storage) operation,
  ) async {
    try {
      return await operation(await _ready());
    } on PlatformException catch (e) {
      throw MagicVaultException(_explain(failure, e), e);
    }
  }

  Future<T> _performOnTester<T>(
    String failure,
    T Function(TesterVaultFile file) operation,
  ) async {
    try {
      // The file answers at once. On an event of its own, as a platform call
      // is, the caller of the operation before this one hears its result first.
      return await Future<T>(() => operation(TesterVaultFile.ofProcess()));
    } on Exception catch (e) {
      throw MagicVaultException(failure, e);
    }
  }

  /// Names the cause when the keychain refused for want of an entitlement,
  /// which is otherwise a generic failure the caller cannot act on.
  String _explain(String failure, PlatformException error) {
    final bool onMacOs =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
    if (!onMacOs ||
        error.details != MagicVaultException.missingEntitlementStatus) {
      return failure;
    }

    return '$failure: the macOS data protection keychain needs the '
        'keychain-access-groups entitlement and a provisioning profile. Remove '
        'security.vault.macos_data_protection_keychain (or the '
        'macOsUsesDataProtectionKeychain argument) so the vault falls back to '
        'the legacy keychain on an unsigned build.';
  }

  /// The storage every operation goes through, resolved once.
  ///
  /// A failed resolution is not remembered: the next operation probes again.
  Future<FlutterSecureStorage> _ready() async {
    final ready = _storage;
    if (ready != null) {
      return ready;
    }

    final pending = _resolving ??= _resolve();

    try {
      return _storage = await pending;
    } finally {
      _resolving = null;
    }
  }

  Future<FlutterSecureStorage> _resolve() async {
    // 1. A value passed to the constructor is the caller's decision.
    final explicit = macOsUsesDataProtectionKeychain;
    if (explicit != null) {
      _usesDataProtection = explicit;

      return _prepare(_build(dataProtection: explicit));
    }

    // 2. Only macOS has two keychains to choose between.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) {
      return _prepare(_build(dataProtection: true));
    }

    // 3. Prefer the data protection keychain when this build may use it.
    final dataProtection = _build(dataProtection: true);
    if (await _acceptsItems(dataProtection)) {
      _usesDataProtection = true;

      return dataProtection;
    }

    // 4. Otherwise the legacy keychain, which needs no entitlement. The
    // warning is guarded because `Log` throws for an unbound `log`
    // (`application.dart:269-274`), which a service used before
    // `Magic.init` has booted would otherwise let escape in place of the
    // decision it is reporting.
    if (Magic.bound('log')) {
      Log.warning(
        'Vault: the macOS data protection keychain refused a write '
        '(errSecMissingEntitlement): this build has no keychain-access-groups '
        'entitlement. Using the legacy keychain instead; items stored in the '
        'other keychain are not visible from it.',
      );
    }
    _usesDataProtection = false;

    return _build(dataProtection: false);
  }

  /// Makes [storage] the store of this install, once: a keychain that fails
  /// here leaves no marker, and the next operation tries again.
  Future<FlutterSecureStorage> _prepare(FlutterSecureStorage storage) async {
    final VaultInstall? install = _install ??= await VaultInstall.ofApp();
    if (install == null || install.isPrepared) {
      return storage;
    }

    final bool keepsItems = keepsItemsAcrossInstalls || install.hasRunBefore;
    if (!keepsItems) {
      // Key by key, since a `deleteAll` also takes the items an app shares
      // through iCloud off the person's other devices. Each store reports a
      // locked phone only for the accessibility it asks for itself.
      final Set<String> left = <String>{
        ...(await storage.readAll()).keys,
        ...(await _earlier.readAll()).keys,
      };
      for (final String key in left) {
        await storage.delete(key: key);
      }
    }
    _note((install) => install.markPrepared(keepsItems: keepsItems));

    return storage;
  }

  /// Whether [storage] can hold an item, tried with one write and delete.
  ///
  /// Only `errSecMissingEntitlement` answers `false`. Any other failure (a
  /// locked keychain, say) says nothing about the entitlement, so it
  /// surfaces instead of silently choosing the legacy keychain.
  Future<bool> _acceptsItems(FlutterSecureStorage storage) async {
    try {
      await storage.write(key: _probeKey, value: 'probe');
    } on PlatformException catch (e) {
      final failure = MagicVaultException(
        'Failed to probe the macOS keychain',
        e,
      );
      if (failure.isMissingEntitlement) {
        return false;
      }

      throw failure;
    }

    try {
      await storage.delete(key: _probeKey);
    } on PlatformException catch (e) {
      throw MagicVaultException('Failed to remove the keychain probe', e);
    }

    return true;
  }

  FlutterSecureStorage _build({
    required bool dataProtection,
    KeychainAccessibility? accessibility,
  }) {
    return FlutterSecureStorage(
      aOptions: const AndroidOptions(
        // encryptedSharedPreferences: true, // Deprecated in v10
      ),
      iOptions: IOSOptions(
        accessibility:
            accessibility ??
            (MagicPlatform.isTvOS
                ? _earlierAccessibility
                : KeychainAccessibility.first_unlock_this_device),
      ),
      // `first_unlock_this_device` rather than the package default
      // `unlocked` (`apple_options.dart:72`), here and
      // on iOS: a read that happens while the screen is
      // locked, such as a refresh on launch before anyone has touched the
      // machine, succeeds under `first_unlock` and fails under `unlocked`.
      // The `ThisDeviceOnly` half means the item does not come back from a
      // backup on another device, which is the right trade for a secret the user
      // can re-enter.
      //
      // On macOS it only bites on the data protection path. `kSecAttrAccessible` is
      // a data protection keychain attribute, so once the key above is
      // omitted the class is close to inert; iCloud Keychain roaming is
      // governed by `kSecAttrSynchronizable`, which is a separate option
      // this service does not pass.
      mOptions: MacOsOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
        usesDataProtectionKeychain: dataProtection,
      ),
    );
  }
}
