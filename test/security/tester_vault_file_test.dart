import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/src/security/tester_vault_file_io.dart';

/// An app's own binding, as an error reporter installs one.
final class _CustomAppBinding extends WidgetsFlutterBinding {}

int _permissions(String path) => FileStat.statSync(path).mode & 0x1FF;

void _chmod(String mode, String path) {
  final ProcessResult result = Process.runSync('chmod', <String>[mode, path]);
  expect(result.exitCode, 0);
}

void main() {
  late Directory directory;
  late TesterVaultFile vault;

  File file() => directory.listSync().whereType<File>().single;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('tester_vault_test.');
    vault = TesterVaultFile(directory.path);
  });

  tearDown(() => directory.deleteSync(recursive: true));

  test('keeps items for the next reader', () {
    vault.write('token', 'a "quoted" ğ value');
    vault.write('other', '2');

    final TesterVaultFile next = TesterVaultFile(directory.path);
    expect(next.read('token'), 'a "quoted" ğ value');

    next.remove('token');
    expect(vault.read('token'), isNull);
    expect(vault.read('other'), '2');

    next.clear();
    expect(vault.read('other'), isNull);
  });

  test('a read before the first write finds nothing and creates nothing', () {
    expect(vault.read('token'), isNull);
    expect(directory.listSync(), isEmpty);
  });

  test('only the owner can read the file, after every write', () {
    vault.write('token', '1');
    expect(_permissions(file().path), 0x180);

    vault.write('token', '2');
    expect(_permissions(file().path), 0x180);
  }, testOn: '!windows');

  test('a write cut short by a hot restart leaves the items readable', () {
    vault.write('token', '1');
    File('${file().path}.new').writeAsStringSync('{"tok');

    expect(vault.read('token'), '1');
    vault.write('token', '2');

    expect(vault.read('token'), '2');
    expect(directory.listSync(), hasLength(1));
  });

  test('refuses a file that is a symbolic link', () {
    vault.write('token', '1');
    final String path = file().path;
    final File target = File(path).renameSync('${directory.path}/elsewhere');
    final String before = target.readAsStringSync();
    Link(path).createSync(target.path);

    expect(() => vault.read('token'), throwsA(isA<FileSystemException>()));
    expect(
      () => vault.write('token', '2'),
      throwsA(isA<FileSystemException>()),
    );
    expect(target.readAsStringSync(), before);
  });

  test('refuses a file another user could have written', () {
    vault.write('token', '1');
    _chmod('644', file().path);

    expect(() => vault.read('token'), throwsA(isA<FileSystemException>()));
  }, testOn: '!windows');

  test('refuses a directory other users can enter, or a link to one', () {
    final String link = '${directory.path}/link';
    final Directory real = Directory('${directory.path}/real')..createSync();
    _chmod('700', real.path);
    Link(link).createSync(real.path);
    expect(
      () => TesterVaultFile(link).write('token', '1'),
      throwsA(isA<FileSystemException>()),
    );

    _chmod('755', real.path);
    expect(
      () => TesterVaultFile(real.path).write('token', '1'),
      throwsA(isA<FileSystemException>()),
    );
    expect(real.listSync(), isEmpty);
  }, testOn: '!windows');

  test('an unreadable file fails without quoting its content', () {
    vault.write('token', 'secret_abc');
    file().writeAsStringSync('{"token": secret_abc}');

    expect(
      () => vault.read('token'),
      throwsA(
        isA<FileSystemException>().having(
          (e) => '$e',
          'text',
          isNot(contains('secret_abc')),
        ),
      ),
    );
  });

  test('finds the directory flutter run made for this process', () {
    expect(
      TesterVaultFile.runDirectory(const <String>[
        '--run-forever',
        '--flutter-assets-dir=/tmp/flutter_tools.a/flutter_tester.b',
        '/tmp/flutter_tools.a/flutter_tester.b/flutter-tester-app.dill',
      ]),
      '/tmp/flutter_tools.a/flutter_tester.b',
    );
    expect(
      () => TesterVaultFile.runDirectory(const <String>['--run-forever']),
      throwsA(isA<FileSystemException>()),
    );
  });

  test(
    'an app binding under flutter test does not switch the file on',
    () async {
      _CustomAppBinding();

      expect(MagicPlatform.hasAppBinding, isTrue);
      expect(MagicPlatform.isFlutterTester, isFalse);

      // A failed channel call stays a failure: only the platform decides.
      TesterVaultFile.debugDirectory = directory.path;
      addTearDown(() => TesterVaultFile.debugDirectory = null);
      await expectLater(
        MagicVaultService().put('token', '1'),
        throwsA(isA<MissingPluginException>()),
      );
      expect(directory.listSync(), isEmpty);
    },
  );
}
