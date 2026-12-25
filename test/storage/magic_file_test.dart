import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/src/storage/magic_file.dart';
import 'package:magic/src/facades/config.dart';

void main() {
  group('MagicFile', () {
    test('extension returns file extension without dot', () {
      final file = MagicFile(name: 'photo.jpg');
      expect(file.extension, 'jpg');
    });

    test('extension handles multiple dots', () {
      final file = MagicFile(name: 'archive.tar.gz');
      expect(file.extension, 'gz');
    });

    test('extension returns empty for no extension', () {
      final file = MagicFile(name: 'README');
      expect(file.extension, '');
    });

    test('mimeTypeFor names the type of a file by its extension', () {
      expect(MagicFile.mimeTypeFor('photo.jpg'), 'image/jpeg');
      expect(MagicFile.mimeTypeFor('PHOTO.HEIC'), 'image/heic');
      expect(
        MagicFile.mimeTypeFor('reports/2026.final.pdf'),
        'application/pdf',
      );
      expect(
        MagicFile.mimeTypeFor('plan.docx'),
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      );
    });

    test('mimeTypeFor answers null for what it does not know', () {
      expect(MagicFile.mimeTypeFor('README'), isNull);
      expect(MagicFile.mimeTypeFor('data.unknown'), isNull);
      expect(MagicFile.mimeTypeFor('.pdf'), isNull);
      expect(MagicFile.mimeTypeFor(''), isNull);
    });

    // A browser reads what stands before a colon as the root of a URL, so this
    // one can only fail with `--platform chrome`.
    test('a colon in the name does not hide the extension', () {
      final file = MagicFile(name: 'Scan 12:30.png');

      expect(file.extension, 'png');
      expect(file.isImage, isTrue);
      expect(MagicFile.mimeTypeFor('Scan 12:30.png'), 'image/png');
      expect(MagicFile.mimeTypeFor('a:b.pdf'), 'application/pdf');
    });

    test('mimeTypeFor knows every image and video extension', () {
      const names = [
        'a.jpg',
        'a.jpeg',
        'a.png',
        'a.gif',
        'a.webp',
        'a.bmp',
        'a.heic',
        'a.mp4',
        'a.mov',
        'a.avi',
        'a.mkv',
        'a.webm',
        'a.m4v',
      ];

      for (final name in names) {
        final file = MagicFile(name: name);
        final kind = file.isImage ? 'image/' : 'video/';

        expect(file.isImage || file.isVideo, isTrue, reason: name);
        expect(MagicFile.mimeTypeFor(name), startsWith(kind), reason: name);
      }
    });

    test('isImage returns true for image extensions', () {
      expect(MagicFile(name: 'a.jpg').isImage, isTrue);
      expect(MagicFile(name: 'b.png').isImage, isTrue);
      expect(MagicFile(name: 'c.gif').isImage, isTrue);
      expect(MagicFile(name: 'd.webp').isImage, isTrue);
      expect(MagicFile(name: 'e.heic').isImage, isTrue);
    });

    test('isImage returns false for non-image extensions', () {
      expect(MagicFile(name: 'a.pdf').isImage, isFalse);
      expect(MagicFile(name: 'b.mp4').isImage, isFalse);
      expect(MagicFile(name: 'c.txt').isImage, isFalse);
    });

    test('isVideo returns true for video extensions', () {
      expect(MagicFile(name: 'a.mp4').isVideo, isTrue);
      expect(MagicFile(name: 'b.mov').isVideo, isTrue);
      expect(MagicFile(name: 'c.avi').isVideo, isTrue);
      expect(MagicFile(name: 'd.mkv').isVideo, isTrue);
    });

    test('isVideo returns false for non-video extensions', () {
      expect(MagicFile(name: 'a.jpg').isVideo, isFalse);
      expect(MagicFile(name: 'b.pdf').isVideo, isFalse);
    });

    test('readAsBytes returns cached bytes', () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final file = MagicFile(name: 'test.bin', bytes: bytes);

      final result = await file.readAsBytes();

      expect(result, equals(bytes));
    });

    test('readAsBytes calls bytesReader if no cached bytes', () async {
      final bytes = Uint8List.fromList([4, 5, 6]);
      var readerCalled = false;

      final file = MagicFile(
        name: 'test.bin',
        bytesReader: () async {
          readerCalled = true;
          return bytes;
        },
      );

      final result = await file.readAsBytes();

      expect(readerCalled, isTrue);
      expect(result, equals(bytes));
    });

    test('readAsBytes caches result from bytesReader', () async {
      var callCount = 0;
      final bytes = Uint8List.fromList([7, 8, 9]);

      final file = MagicFile(
        name: 'test.bin',
        bytesReader: () async {
          callCount++;
          return bytes;
        },
      );

      await file.readAsBytes();
      await file.readAsBytes();

      expect(callCount, 1);
    });

    test('readAsBytes returns null if no bytes and no reader', () async {
      final file = MagicFile(name: 'empty.bin');

      final result = await file.readAsBytes();

      expect(result, isNull);
    });

    test('toString includes name, size, and mimeType', () {
      final file = MagicFile(
        name: 'doc.pdf',
        size: 1024,
        mimeType: 'application/pdf',
      );

      expect(file.toString(), contains('doc.pdf'));
      expect(file.toString(), contains('1024'));
      expect(file.toString(), contains('application/pdf'));
    });

    group('store()', () {
      setUp(() {
        Config.set('filesystems.default', 'local');
        Config.set('filesystems.disks.local', {
          'driver': 'local',
          'root': 'test_storage',
        });
      });

      tearDown(() {
        Config.flush();
      });

      test('throws if bytes cannot be read', () async {
        final file = MagicFile(name: 'empty.bin');

        expect(() => file.store('path/to/file.bin'), throwsException);
      });
    });
  });
}
