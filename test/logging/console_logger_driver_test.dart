import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// Every `print` call [body] makes, one entry each.
List<String> writesOf(void Function() body) {
  final List<String> writes = <String>[];
  runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => writes.add(line),
    ),
  );

  return writes;
}

void main() {
  const List<String> levels = [
    'emergency',
    'alert',
    'critical',
    'error',
    'warning',
    'notice',
    'info',
    'debug',
  ];

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('ConsoleLoggerDriver', () {
    for (final String level in levels) {
      test('writes $level once, with its level and context', () {
        final List<String> writes = writesOf(
          () => ConsoleLoggerDriver().log(level, 'Paid', {'order': 7}),
        );

        expect(writes, ['[${level.toUpperCase()}] Paid\n{order: 7}']);
      });
    }

    test('writes a message without context on its own', () {
      expect(writesOf(() => ConsoleLoggerDriver().info('Ready')), [
        '[INFO] Ready',
      ]);
    });

    test('writes nothing below the minimum level', () {
      final ConsoleLoggerDriver driver = ConsoleLoggerDriver(minLevel: 'error');

      final List<String> writes = writesOf(() {
        for (final String level in levels) {
          driver.log(level, level);
        }
      });

      expect(writes, [
        '[EMERGENCY] emergency',
        '[ALERT] alert',
        '[CRITICAL] critical',
        '[ERROR] error',
      ]);
    });

    test('treats an unknown level as debug', () {
      expect(writesOf(() => ConsoleLoggerDriver().log('trace', 'Step')), [
        '[TRACE] Step',
      ]);
      expect(
        writesOf(() => ConsoleLoggerDriver(minLevel: 'info').log('trace', 'x')),
        isEmpty,
      );
    });

    test('takes an unknown minimum level as debug', () {
      expect(
        writesOf(() => ConsoleLoggerDriver(minLevel: 'loud').debug('Step')),
        ['[DEBUG] Step'],
      );
    });

    // logcat keeps 1023 bytes of one write.
    test('cuts nothing on Android: a long message is written in parts', () {
      final String lines = List.generate(
        200,
        (i) => 'line $i ığ€😀',
      ).join('\n');
      final String unbroken = 'é😀' * 1000;

      for (final String message in [lines, unbroken]) {
        final List<String> writes = writesOf(
          () => ConsoleLoggerDriver().info(message),
        );

        expect(writes.length, greaterThan(1));
        for (final String write in writes) {
          expect(utf8.encode(write).length, lessThanOrEqualTo(1000));
        }
        final String separator = message == lines ? '\n' : '';
        expect(writes.join(separator), '[INFO] $message');
      }
    });

    test('writes a long message once elsewhere', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

      expect(
        writesOf(() => ConsoleLoggerDriver().info('a' * 5000)),
        hasLength(1),
      );
    });
  });
}
