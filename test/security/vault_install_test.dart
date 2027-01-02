import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/src/security/vault_install_io.dart';

const MethodChannel _channel = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);

const String _earlier = 'first_unlock';
const String _current = 'first_unlock_this_device';

typedef _Item = ({String value, String accessibility, bool isEnveloped});

/// The keychain of a phone as the plugin shows it: it outlives the app, every
/// item keeps the accessibility it was written with, and a key is unique.
final class _Keychain {
  final Map<String, _Item> items = <String, _Item>{};

  final List<String> calls = <String>[];

  /// Fails a read, as a phone not unlocked since its start does.
  bool isLocked = false;

  /// Whether a delete leaves an enveloped item behind and still succeeds.
  bool keepsEnveloped = false;

  /// Refuses an item of this version, as an add that fails once the old item
  /// is gone does.
  bool refusesCurrent = false;

  /// Leaves an item of an earlier version. One plugin release wrote it inside
  /// an access control envelope, which is found only under the accessibility
  /// it was written with.
  void leave(
    String key,
    String value, {
    String accessibility = _earlier,
    bool isEnveloped = false,
  }) => items[key] = (
    value: value,
    accessibility: accessibility,
    isEnveloped: isEnveloped,
  );

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments as Map<Object?, Object?>;
    final options = args['options'] as Map<Object?, Object?>;
    final String accessibility = options['accessibility']! as String;
    final String key = (args['key'] as String?) ?? '';
    calls.add(call.method);

    bool isFound(_Item item) =>
        !item.isEnveloped || item.accessibility == accessibility;

    switch (call.method) {
      case 'write' when refusesCurrent && accessibility == _current:
        throw PlatformException(code: 'refused', details: -34018);
      case 'write':
        if (items[key] case final _Item old when !isFound(old)) {
          throw PlatformException(code: 'duplicate', details: -25299);
        }
        leave(key, args['value']! as String, accessibility: accessibility);
      case 'read' || 'readAll' when isLocked:
        throw PlatformException(code: 'locked', details: -25308);
      case 'read':
        return switch (items[key]) {
          final _Item item when isFound(item) => item.value,
          _ => null,
        };
      case 'readAll':
        return <String, String>{
          for (final MapEntry(:key, value: item) in items.entries)
            if (isFound(item)) key: item.value,
        };
      case 'delete':
        if (!keepsEnveloped || !(items[key]?.isEnveloped ?? false)) {
          items.remove(key);
        }
      case 'deleteAll':
        fail('deleteAll reaches the items an app shares through iCloud');
    }

    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory container;
  late _Keychain keychain;

  Directory folder(String name) => Directory('${container.path}/$name');

  File marker() =>
      File('${folder('Library/Application Support').path}/magic_vault_install');

  /// The app's files as the system leaves them after an install.
  VaultInstall install() => VaultInstall(
    support: folder('Library/Application Support'),
    roots: <Directory>[folder('Documents'), folder('Library')],
  );

  void writeFile(String name, {required Duration age}) =>
      File('${container.path}/$name')
        ..createSync(recursive: true)
        ..setLastModifiedSync(DateTime.now().subtract(age));

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    container = Directory.systemTemp.createTempSync('magic_vault_install.');
    folder('Documents').createSync();
    folder('Library/Application Support').createSync(recursive: true);
    keychain = _Keychain();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, keychain.handle);
    VaultInstall.debugOverride = install();
  });

  tearDown(() {
    VaultInstall.debugOverride = null;
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    container.deleteSync(recursive: true);
  });

  test('a new install does not read what an earlier one stored', () async {
    keychain.leave('api_token', 'of the person before');

    expect(await MagicVaultService().get('api_token'), isNull);
    expect(keychain.items, isEmpty);
    expect(marker().existsSync(), isTrue);
  });

  test('a new install also removes what this version stored', () async {
    keychain
      ..leave('api_token', 'of the person before', accessibility: _current)
      ..leave('device_key', 'of the person before', isEnveloped: true);

    expect(await MagicVaultService().get('api_token'), isNull);
    expect(keychain.items, isEmpty);
  });

  test('a new install starts empty with the macOS keychain named', () async {
    keychain.leave('api_token', 'of the person before');
    final vault = MagicVaultService(macOsUsesDataProtectionKeychain: true);

    expect(await vault.get('api_token'), isNull);
  });

  test('files from before the first launch leave the install new', () async {
    keychain.leave('api_token', 'of the person before');
    writeFile('Library/Preferences/app.plist', age: Duration.zero);
    writeFile(
      'Library/SplashBoard/Snapshots/app/launch.ktx',
      age: const Duration(hours: 1),
    );

    expect(await MagicVaultService().get('api_token'), isNull);
  });

  test('a clock set back leaves an app that ran before its items', () async {
    keychain.leave('api_token', 'mine');
    writeFile('Library/Preferences/app.plist', age: const Duration(days: -1));

    expect(await MagicVaultService().get('api_token'), 'mine');
  });

  test('files that cannot be read leave the app its items', () async {
    keychain.leave('api_token', 'mine');
    final Directory closed = folder('Documents/closed')..createSync();
    Process.runSync('chmod', <String>['000', closed.path]);
    addTearDown(() => Process.runSync('chmod', <String>['700', closed.path]));

    expect(await MagicVaultService().get('api_token'), 'mine');
  });

  group('after an update', () {
    setUp(() {
      writeFile('Library/Preferences/app.plist', age: const Duration(hours: 1));
    });

    test('an item leaves the backups when it is read', () async {
      keychain.leave('api_token', 'mine');

      expect(await MagicVaultService().get('api_token'), 'mine');
      expect(keychain.items['api_token']?.accessibility, _current);
    });

    test('an item is moved once', () async {
      keychain.leave('api_token', 'mine');
      await MagicVaultService().get('api_token');

      VaultInstall.debugOverride = install();
      keychain.calls.clear();

      expect(await MagicVaultService().get('api_token'), 'mine');
      expect(keychain.calls, <String>['read']);
    });

    test('an item in an access control envelope is read and moved', () async {
      keychain.leave('device_key', 'key', isEnveloped: true);
      final vault = MagicVaultService();

      expect(await vault.get('device_key'), 'key');
      expect(await vault.get('device_key'), 'key');
      expect(keychain.items['device_key']?.accessibility, _current);
    });

    test('an item that will not move is still read, at every launch', () async {
      keychain
        ..leave('device_key', 'key', isEnveloped: true)
        ..keepsEnveloped = true;

      expect(await MagicVaultService().get('device_key'), 'key');
      VaultInstall.debugOverride = install();
      expect(await MagicVaultService().get('device_key'), 'key');
    });

    test('an item stays when its move fails after the delete', () async {
      keychain
        ..leave('device_key', 'key')
        ..refusesCurrent = true;

      expect(await MagicVaultService().get('device_key'), 'key');
      VaultInstall.debugOverride = install();
      expect(await MagicVaultService().get('device_key'), 'key');
    });

    test('a put that fails leaves the item it was to replace', () async {
      keychain
        ..leave('api_token', 'old')
        ..refusesCurrent = true;
      final vault = MagicVaultService();

      await expectLater(
        vault.put('api_token', 'new'),
        throwsA(isA<MagicVaultException>()),
      );

      keychain.refusesCurrent = false;
      expect(await vault.get('api_token'), 'old');
    });

    test('an item in an access control envelope can be replaced', () async {
      keychain.leave('api_token', 'old', isEnveloped: true);
      final vault = MagicVaultService();

      await vault.put('api_token', 'new');

      expect(await vault.get('api_token'), 'new');
    });

    test('an item the vault is not asked for stays as it is', () async {
      keychain
        ..leave('api_token', 'mine')
        ..leave('widget_token', 'of the app', accessibility: 'unlocked');

      await MagicVaultService().get('api_token');

      expect(keychain.items['widget_token']?.accessibility, 'unlocked');
    });

    test('a marker cut short moves the items again', () async {
      keychain.leave('api_token', 'mine');
      await MagicVaultService().get('api_token');
      marker().writeAsStringSync('');
      VaultInstall.debugOverride = install();

      expect(await MagicVaultService().get('api_token'), 'mine');
    });
  });

  test('an Apple TV stores and reads as it did', () async {
    MagicPlatform.debugTvOSOverride = true;
    addTearDown(() => MagicPlatform.debugTvOSOverride = null);
    VaultInstall.debugOverride = null;
    final vault = MagicVaultService();

    await vault.put('api_token', 'mine');

    expect(keychain.items['api_token']?.accessibility, _earlier);
  });

  test('an install made ready is left alone', () async {
    await MagicVaultService().put('api_token', 'mine');
    keychain.calls.clear();

    expect(await MagicVaultService().get('api_token'), 'mine');
    expect(keychain.calls, <String>['read']);
  });

  test('a keychain that refuses is asked again, before any read', () async {
    keychain
      ..leave('api_token', 'of the person before')
      ..isLocked = true;
    final vault = MagicVaultService();

    await expectLater(
      vault.get('api_token'),
      throwsA(
        isA<MagicVaultException>().having(
          (e) => e.statusCode,
          'status',
          -25308,
        ),
      ),
    );
    expect(marker().existsSync(), isFalse);

    // The launch's own files have grown old by the time it is unlocked.
    writeFile('Library/Preferences/app.plist', age: const Duration(hours: 1));
    keychain.isLocked = false;
    expect(await vault.get('api_token'), isNull);
    expect(marker().existsSync(), isTrue);
  });

  test('a marker that cannot be written does not close the vault', () async {
    folder('Library/Application Support').deleteSync();
    File(folder('Library/Application Support').path).createSync();

    final vault = MagicVaultService();
    await vault.put('api_token', 'mine');

    expect(await vault.get('api_token'), 'mine');
  });

  test('an app may keep the items across installs', () async {
    keychain.leave('api_token', 'mine');

    final vault = MagicVaultService(keepsItemsAcrossInstalls: true);

    expect(await vault.get('api_token'), 'mine');
  });

  test('the provider reads the setting', () async {
    addTearDown(Magic.flush);
    Config.set('security.vault.keep_across_installs', true);
    VaultServiceProvider(Magic.app).register();

    expect(
      Magic.make<MagicVaultService>('vault').keepsItemsAcrossInstalls,
      isTrue,
    );
  });
}
