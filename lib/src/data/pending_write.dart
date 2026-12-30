import 'package:flutter/foundation.dart';

/// What `PendingWrites.judge` makes of a send, or an undo, that threw.
enum PendingWriteVerdict {
  /// The write stays and the pass ends: the link or the session is the
  /// matter, so the writes behind it would fail the same way.
  endPass,

  /// The write stays and the pass goes on, so it blocks none behind it.
  keep,

  /// The server said no. The write is not tried again until it is replaced.
  refuse,
}

/// One write a `PendingWrites` queue holds.
@immutable
class PendingWrite<T> {
  const PendingWrite({
    required this.key,
    required this.input,
    required this.heldAt,
    this.refused = false,
    this.refusal,
    this.errors = const <String, String>{},
  });

  /// The idempotency key the first try carried, sent again on every later one.
  final String key;

  /// What is to be written.
  final T input;

  /// When the key was first held.
  final DateTime heldAt;

  /// Whether the server refused it. False means it is still waiting, whatever
  /// [refusal] says.
  final bool refused;

  /// The server's sentence for the person, or the first field error. Null when
  /// it sent none, which a refused write may well have.
  final String? refusal;

  /// The first message per field of a refusal.
  final Map<String, String> errors;
}
