import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// Hands out files whose writes a test can hold back, cut short or count.
base class _Disk extends IOOverrides {
  /// Runs instead of the real write when set.
  Future<void> Function(File file, String contents)? onWrite;

  /// Whether each write asked for a flush to the device.
  final List<bool> flushes = [];

  int _open = 0;

  /// The most writes that were ever open at the same time.
  int mostOpen = 0;

  @override
  File createFile(String path) => _DiskFile(this, super.createFile(path));

  Future<void> write(File file, String contents, {required bool flush}) async {
    flushes.add(flush);
    _open++;
    if (_open > mostOpen) mostOpen = _open;
    try {
      await (onWrite?.call(file, contents) ??
          file.writeAsString(contents, flush: flush));
    } finally {
      _open--;
    }
  }
}

class _DiskFile implements File {
  _DiskFile(this._disk, this._file);

  final _Disk _disk;
  final File _file;

  @override
  String get path => _file.path;

  @override
  bool existsSync() => _file.existsSync();

  @override
  String readAsStringSync({Encoding encoding = utf8}) {
    return _file.readAsStringSync(encoding: encoding);
  }

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    await _disk.write(_file, contents, flush: flush);

    return this;
  }

  @override
  Future<File> rename(String newPath) => _file.rename(newPath);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Leaves [file] as a write that ended half-way does.
void _cutShort(File file, String contents) {
  file.writeAsStringSync(contents.substring(0, contents.length ~/ 2));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory directory;
  late File file;
  late File leftover;
  late _Disk disk;
  late FileStore store;

  Future<FileStore> open() async {
    final opened = FileStore(fileName: 'write_path');
    await opened.init();

    return opened;
  }

  setUp(() async {
    MagicApp.reset();
    Magic.flush();
    Config.set('cache.ttl', 3600);

    directory = Directory.systemTemp.createTempSync('magic_write_path_');
    file = File('${directory.path}/write_path.json');
    leftover = File('${file.path}.0.tmp');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);

    disk = _Disk();
    IOOverrides.global = disk;
    store = await open();
  });

  tearDown(() {
    IOOverrides.global = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  group('a write that ends half-way', () {
    test('leaves the old content and reaches its caller', () async {
      await store.put('draft', 'kept');
      final String before = file.readAsStringSync();

      disk.onWrite = (target, contents) async {
        _cutShort(target, contents);
        throw const FileSystemException('No space left on device');
      };

      await expectLater(
        store.put('other', 'v'),
        throwsA(isA<FileSystemException>()),
      );
      expect(file.readAsStringSync(), before);
      expect((await open()).get('draft'), 'kept');
    });

    test('does not stop the next write, which carries its change', () async {
      disk.onWrite = (_, _) async {
        throw const FileSystemException('No space left on device');
      };
      await expectLater(store.put('a', 1), throwsA(isA<FileSystemException>()));

      disk.onWrite = null;
      await store.put('b', 2);

      final reopened = await open();
      expect(reopened.get('a'), 1);
      expect(reopened.get('b'), 2);
    });

    test('fails only the callers whose change it carried', () async {
      final gate = Completer<void>();
      disk.onWrite = (_, _) async {
        await gate.future;
        throw const FileSystemException('No space left on device');
      };
      final Future<void> carried = store.put('a', 1);
      final Future<void> waiting = store.put('b', 2);
      final Future<void> refused = expectLater(
        carried,
        throwsA(isA<FileSystemException>()),
      );

      disk.onWrite = null;
      gate.complete();

      await refused;
      await waiting;
      expect((await open()).get('b'), 2);
    });

    test('reaches every caller that shared it, in any zone', () async {
      disk.onWrite = (_, _) async {
        await pumpEventQueue();
        throw const FileSystemException('No space left on device');
      };
      final heard = <String>[];
      Future<void> putAndHear(String key) async {
        try {
          await store.put(key, 1);
        } on FileSystemException {
          heard.add(key);
        }
      }

      final Future<void> first = putAndHear('first');
      final Future<void> shared = putAndHear('shared');
      // An error does not cross into another error zone, so a future shared
      // by both callers would leave this one waiting.
      final guarded = Completer<void>();
      final unhandled = <Object>[];
      runZonedGuarded(
        () => putAndHear('guarded').then((_) => guarded.complete()),
        (error, _) => unhandled.add(error),
      );

      await Future.wait([first, shared, guarded.future]);
      expect(heard, unorderedEquals(['first', 'shared', 'guarded']));
      expect(unhandled, isEmpty);
    });

    test('leaves a file that init ignores and a write replaces', () async {
      await store.put('k', 'old');
      leftover.writeAsStringSync('{"k":{"payl');

      expect((await open()).get('k'), 'old');

      await store.put('k', 'new');
      expect((await open()).get('k'), 'new');
      expect(directory.listSync().map((entry) => entry.path), [file.path]);
    });
  });

  group('overlapping changes', () {
    test('are written one at a time and all reach the disk', () async {
      await Future.wait([for (int i = 0; i < 50; i++) store.put('key_$i', i)]);

      expect(disk.mostOpen, 1);
      expect(disk.flushes, everyElement(isTrue));
      expect(disk.flushes, hasLength(2), reason: 'waiting changes share one');
      final reopened = await open();
      for (int i = 0; i < 50; i++) {
        expect(reopened.get('key_$i'), i);
      }
    });

    test('leave the last state on disk', () async {
      await Future.wait([
        store.put('k', 'first'),
        store.flush(),
        store.put('k', 'second'),
        store.put('gone', 'v'),
        store.forever('k', 'last'),
        store.forget('gone'),
      ]);

      expect(jsonDecode(file.readAsStringSync()), {
        'k': {'payload': 'last'},
      });
    });

    test('a caller waits for the write that holds its change', () async {
      final gates = <Completer<void>>[];
      disk.onWrite = (target, contents) async {
        final gate = Completer<void>();
        gates.add(gate);
        await gate.future;
        target.writeAsStringSync(contents);
      };
      bool secondIsDone = false;

      final Future<void> first = store.put('a', 1);
      final Future<void> second = store
          .put('b', 2)
          .then((_) => secondIsDone = true);
      expect(store.get('b'), 2, reason: 'readable before it is written');

      gates.single.complete();
      await first;
      await pumpEventQueue();
      expect(secondIsDone, isFalse);
      expect(file.readAsStringSync(), isNot(contains('"b"')));

      gates.last.complete();
      await second;
      expect(file.readAsStringSync(), contains('"b"'));
    });
  });

  group('a value that is not JSON', () {
    test('is refused alone and leaves the entry it would replace', () async {
      await store.put('k', 'old');

      final Future<void> good = store.put('good', 1);
      await expectLater(
        store.put('k', Object()),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      await expectLater(
        store.forever('k', Object()),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
      await good;
      await store.put('later', 2);

      expect(store.get('k'), 'old');
      final reopened = await open();
      expect(reopened.get('k'), 'old');
      expect(reopened.get('good'), 1);
      expect(reopened.get('later'), 2);
    });
  });

  test('two stores on one file never mix their writes', () async {
    final other = await open();
    disk.onWrite = (target, contents) async {
      _cutShort(target, contents);
      await pumpEventQueue();
      target.writeAsStringSync(
        contents.substring(contents.length ~/ 2),
        mode: FileMode.append,
      );
    };

    await Future.wait([store.put('mine', 'a' * 200), other.put('theirs', 'b')]);

    expect(
      jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
      hasLength(1),
    );
  });

  test('init again keeps a change that is still being written', () async {
    final gate = Completer<void>();
    disk.onWrite = (target, contents) async {
      await gate.future;
      target.writeAsStringSync(contents);
    };
    final Future<void> pending = store.put('a', 1);
    final Future<void> waiting = store.put('b', 2);

    final Future<void> again = store.init();
    await pumpEventQueue();
    gate.complete();
    await Future.wait([pending, waiting, again]);

    expect(store.get('a'), 1);
    expect(store.get('b'), 2);
  });

  test('init again keeps a change stored while it runs', () async {
    // The path comes from a channel, so the turn init reads in is not known.
    for (int turns = 0; turns < 40; turns++) {
      final Future<void> again = store.init();
      for (int turn = 0; turn < turns; turn++) {
        await Future<void>.delayed(Duration.zero);
      }
      await store.put('during_$turns', turns);
      await again;

      expect(store.get('during_$turns'), turns);
    }
  });

  testWidgets('a write begun in fake time does not hold up later ones', (
    tester,
  ) async {
    unawaited(store.put('fake', 1));
    expect(store.get('fake'), 1);

    await tester.runAsync(
      () => store.put('real', 2).timeout(const Duration(seconds: 5)),
    );

    expect(file.readAsStringSync(), contains('"real"'));
  });

  group('what init reports', () {
    late List<String?> printed;

    setUp(() {
      printed = [];
      final DebugPrintCallback original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) => printed.add(message);
      addTearDown(() => debugPrint = original);
    });

    test('an empty file is reported like an unreadable one', () async {
      file.writeAsStringSync('');

      final opened = await open();

      expect(opened.has('k'), isFalse);
      expect(
        printed.single,
        startsWith('FileStore: cache file unreadable, starting fresh'),
      );
    });

    test('an absent file is not reported', () async {
      await open();

      expect(printed, isEmpty);
    });
  });
}
