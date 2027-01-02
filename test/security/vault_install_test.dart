import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/src/security/vault_install_io.dart';

const MethodChannel _channel = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);

/// The keychain of a phone: it outlives the app, and every item keeps the
/// accessibility it was written with.
final class _Keychain {
  final Map<String, ({String value, String accessibility})> items =
      <String, ({String value, String accessibility})>{};

  final List<String> calls = <String>[];

  /// Fails the next `deleteAll`, as a phone not unlocked since its start does.
  bool isLocked = false;

  void leave(String key, String value) =>
      items[key] = (value: value, accessibility: 'first_unlock');

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments as Map<Object?, Object?>;
    final options = args['options'] as Map<Object?, Object?>;
    final String key = (args['key'] as String?) ?? '';
    calls.add(call.method);

    switch (call.method) {
      case 'write':
        items[key] = (
          value: args['value']! as String,
          accessibility: options['accessibility']! as String,
        );
      case 'read':
        return items[key]?.value;
      case 'readAll':
        return items.map((key, item) => MapEntry(key, item.value));
      case 'delete':
        items.remove(key);
      case 'deleteAll':
        if (isLocked) {
          throw PlatformException(code: 'locked', details: -25308);
        }
        items.clear();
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

  test('files the launch wrote itself leave the install new', () async {
    keychain.leave('api_token', 'of the person before');
    writeFile('Library/Preferences/app.plist', age: Duration.zero);

    expect(await MagicVaultService().get('api_token'), isNull);
  });

  test('an update keeps the items and takes them out of backups', () async {
    keychain
      ..leave('api_token', 'mine')
      ..leave('device_key', 'key');
    writeFile('Library/Preferences/app.plist', age: const Duration(hours: 1));

    expect(await MagicVaultService().get('api_token'), 'mine');
    expect(keychain.items.values.map((item) => item.accessibility), <String>[
      'first_unlock_this_device',
      'first_unlock_this_device',
    ]);
    expect(marker().existsSync(), isTrue);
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
