import 'dart:math';

import 'package:flutter/foundation.dart' show immutable;

import 'magic_response.dart';

/// How one request is sent, where that differs from the driver's defaults.
///
/// `PendingRequest` builds it and a `SendsRequests` driver obeys it.
@immutable
class MagicRequestOptions {
  /// The longest a `Retry-After` may ask for and still be waited out.
  static const Duration _longestRetryAfter = Duration(seconds: 10);

  static final Random _random = Random();

  /// The limit on connecting, on sending and on each wait for data (the first
  /// byte, then the next chunk), per attempt. Null keeps the driver's own.
  final Duration? timeout;

  /// How many times the request may be sent in total. Null when no retry was
  /// asked for, which sends it once.
  final int? attempts;

  /// The wait after the first attempt; it doubles after each further one.
  final Duration retryDelay;

  const MagicRequestOptions({
    this.timeout,
    this.attempts,
    this.retryDelay = const Duration(milliseconds: 200),
  }) : assert(attempts == null || attempts > 0, 'attempts must be positive');

  /// A copy with the given values replaced.
  MagicRequestOptions copyWith({
    Duration? timeout,
    int? attempts,
    Duration? retryDelay,
  }) {
    return MagicRequestOptions(
      timeout: timeout ?? this.timeout,
      attempts: attempts ?? this.attempts,
      retryDelay: retryDelay ?? this.retryDelay,
    );
  }

  /// How long to wait before sending again after [answer], or null when
  /// [answer] is final.
  ///
  /// [attempt] counts from 1 and names the attempt [answer] came from. The
  /// wait is [retryDelay] doubled per attempt plus up to half of that again,
  /// so clients that failed together do not come back together. A
  /// `Retry-After` in seconds replaces it, and one longer than ten seconds
  /// makes [answer] final: nobody is still looking at the screen by then. The
  /// date form of the header is ignored.
  Duration? delayBeforeRetry(MagicResponse answer, {required int attempt}) {
    // 1. Stop when the attempts are spent or another one cannot help.
    if (attempt >= (attempts ?? 1) || !_isTransient(answer)) return null;

    // 2. The server knows better than a formula when it will be back.
    final int? retryAfter = _retryAfter(answer.headers);
    if (retryAfter != null && retryAfter >= 0) {
      final Duration asked = Duration(seconds: retryAfter);

      return asked > _longestRetryAfter ? null : asked;
    }

    // 3. Otherwise back off.
    return retryDelay * (pow(2, attempt - 1) * (1 + _random.nextDouble() / 2));
  }

  /// The seconds a `Retry-After` asks for, or null without one. Header names
  /// ignore case, and a stub or another adapter may not lower it.
  static int? _retryAfter(Map<String, dynamic> headers) {
    for (final MapEntry(:key, :value) in headers.entries) {
      if (key.toLowerCase() == 'retry-after') return int.tryParse('$value');
    }

    return null;
  }

  /// Whether the same request may well succeed a moment later.
  static bool _isTransient(MagicResponse answer) {
    return switch (answer.failure) {
      MagicNetworkFailure.connection || MagicNetworkFailure.timeout => true,
      MagicNetworkFailure.certificate || MagicNetworkFailure.unknown => false,
      null => const <int>{502, 503, 504}.contains(answer.statusCode),
    };
  }
}
