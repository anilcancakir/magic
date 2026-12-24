import 'dart:async';
import 'dart:math';

import '../perf/magic_perf_hooks.dart';
import 'carbon.dart';

/// Per-key clock ticking down to zero once a second, replacing the manual
/// per-monitor cooldown timer `MonitorController` used to hand-roll
/// (`monitor_controller.dart:672-728`).
///
/// Each key owns its own remaining-seconds count and [Timer.periodic], so a
/// controller can run several independent countdowns (a "check now" cooldown
/// per monitor id, say) without one key's clock interfering with another's.
/// A key's countdown stops (and forgets its own state) the moment it reaches
/// zero; it never ticks into negative numbers or keeps a finished timer
/// running.
///
/// The seconds left are the smaller of the count the ticks reached and the
/// time until the end fixed at [start], so ticks a suspended app never got are
/// not added to the wait. The count stays because a widget test advances fake
/// timers while [Carbon.now] stands still.
class Countdown {
  /// Seconds remaining per running key, as counted by its ticks.
  final Map<Object, int> _remaining = {};

  /// The instant each running key's wait is over.
  final Map<Object, DateTime> _ends = {};

  /// The ticking [Timer] per running key.
  final Map<Object, Timer> _timers = {};

  /// Fired on every tick, including the tick that reaches zero, with the key
  /// and its seconds still remaining.
  void Function(Object key, int remaining)? onTick;

  /// Starts (or restarts) [key]'s countdown at [seconds], ticking once a
  /// second until it reaches zero. A negative [seconds] counts as zero.
  void start(Object key, int seconds) {
    _timers[key]?.cancel();
    _remaining[key] = max(0, seconds);
    _ends[key] = Carbon.now().toDateTime.add(Duration(seconds: seconds));

    _timers[key] = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      final int next = min((_remaining[key] ?? 1) - 1, _secondsToEnd(key));

      if (next <= 0) {
        timer.cancel();
        _timers.remove(key);
        _remaining.remove(key);
        _ends.remove(key);
        _tick(key, 0);
        return;
      }

      _remaining[key] = next;
      _tick(key, next);
    });
  }

  void _tick(Object key, int remaining) {
    final void Function(Object key, int remaining)? tick = onTick;
    if (tick == null) return;

    if (MagicPerfHooks.sink == null) {
      tick(key, remaining);
      return;
    }
    MagicPerfHooks.timerTick(Countdown, () => tick(key, remaining));
  }

  /// [key]'s remaining seconds, or null when it is not currently running.
  ///
  /// Reads 0 while still running when the end has passed and the tick that
  /// stops the key has not fired yet.
  int? remaining(Object key) {
    final int? count = _remaining[key];

    return count == null ? null : min(count, _secondsToEnd(key));
  }

  /// Whole seconds from now to [key]'s end, rounded up, never below zero.
  int _secondsToEnd(Object key) {
    final Duration left = _ends[key]!.difference(Carbon.now().toDateTime);

    return max(
      0,
      (left.inMicroseconds / Duration.microsecondsPerSecond).ceil(),
    );
  }

  /// Whether [key]'s countdown is currently running.
  bool isRunning(Object key) => _timers.containsKey(key);

  /// Cancels [key]'s countdown and forgets its remaining count, if running.
  void cancel(Object key) {
    _timers.remove(key)?.cancel();
    _remaining.remove(key);
    _ends.remove(key);
  }

  /// Cancels every currently running countdown.
  void cancelAll() {
    for (final Timer timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _remaining.clear();
    _ends.clear();
  }
}
