import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../contracts/logger_driver.dart';

/// The Console Logger Driver.
///
/// Writes `[LEVEL] message`, with the context below it, to the console in one
/// write, so lines of two messages do not mix. Respects the configured minimum
/// log level.
///
/// It writes in debug builds only: a release or profile build prints nothing.
///
/// Android keeps about a thousand bytes of one write, so there a longer message
/// goes out as several writes, one directly after the other.
class ConsoleLoggerDriver extends LoggerDriver {
  final String minLevel;

  /// Log level priority (RFC 5424).
  static const Map<String, int> _levels = {
    'emergency': 0,
    'alert': 1,
    'critical': 2,
    'error': 3,
    'warning': 4,
    'notice': 5,
    'info': 6,
    'debug': 7,
  };

  /// The most UTF-8 bytes of one write on Android, under the 1023 logcat keeps.
  static const int _androidWriteBytes = 1000;

  /// Create a new console logger driver.
  ///
  /// [minLevel] is the minimum level to log (default: 'debug'). A level name
  /// that is none of the eight counts as 'debug', here and in [log].
  ConsoleLoggerDriver({this.minLevel = 'debug'});

  @override
  void log(String level, String message, [dynamic context]) {
    // A context may hold personal data: it stays off a released app's console.
    if (!kDebugMode) return;

    final int debug = _levels['debug']!;
    if ((_levels[level] ?? debug) > (_levels[minLevel] ?? debug)) return;

    final String head = '[${level.toUpperCase()}] $message';
    final String text = context == null ? head : '$head\n$context';

    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      debugPrintSynchronously(text);
      return;
    }

    _parts(text).forEach(debugPrintSynchronously);
  }

  /// [text] in parts of at most [_androidWriteBytes] bytes, cut at a line break
  /// where one fits and otherwise between two characters.
  static Iterable<String> _parts(String text) sync* {
    final List<int> bytes = utf8.encode(text);
    int start = 0;

    while (bytes.length - start > _androidWriteBytes) {
      int end = start + _androidWriteBytes;
      final int lineBreak = bytes.lastIndexOf(0x0A, end);

      if (lineBreak > start) {
        yield utf8.decode(bytes.sublist(start, lineBreak));
        start = lineBreak + 1;
        continue;
      }

      // A byte 10xxxxxx continues the character before it.
      while (bytes[end] & 0xC0 == 0x80) {
        end--;
      }
      yield utf8.decode(bytes.sublist(start, end));
      start = end;
    }

    yield utf8.decode(bytes.sublist(start));
  }
}
