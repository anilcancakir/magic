import 'package:flutter_test/flutter_test.dart';
import 'package:magic/src/support/carbon.dart';
import 'package:magic/src/support/countdown.dart';

/// [Countdown] follows its end as well as its ticks. `testWidgets` supplies
/// fake timers, which leave the clock alone, so each case moves it (or does
/// not) with [Carbon.setTestNow].
void main() {
  const Duration second = Duration(seconds: 1);
  final DateTime startedAt = DateTime.utc(2026, 1, 1, 12);

  void setClock(Duration sinceStart) =>
      Carbon.setTestNow(Carbon.fromDateTime(startedAt.add(sinceStart)));

  late List<int> ticks;
  late Countdown countdown;

  setUp(() {
    setClock(Duration.zero);
    ticks = <int>[];
    countdown = Countdown()
      ..onTick = (Object key, int remaining) => ticks.add(remaining);
  });

  tearDown(() {
    countdown.cancelAll();
    Carbon.setTestNow();
  });

  testWidgets('reports 0 once after ticks were missed for two minutes', (
    tester,
  ) async {
    countdown.start('retry', 58);

    setClock(const Duration(minutes: 2));
    await tester.pump(second);
    await tester.pump(second);

    expect(ticks, [0]);
    expect(countdown.isRunning('retry'), isFalse);
    expect(countdown.remaining('retry'), isNull);
  });

  testWidgets('counts down one per second in the foreground', (tester) async {
    countdown.start('retry', 58);
    expect(countdown.remaining('retry'), 58);

    for (int elapsed = 1; elapsed <= 58; elapsed++) {
      setClock(second * elapsed);
      await tester.pump(second);
    }

    expect(ticks, [for (int left = 57; left >= 0; left--) left]);
    expect(countdown.isRunning('retry'), isFalse);
  });

  testWidgets('remaining follows the clock between ticks, rounded up', (
    tester,
  ) async {
    countdown.start('retry', 58);

    setClock(const Duration(milliseconds: 20500));
    expect(countdown.remaining('retry'), 38);

    setClock(const Duration(minutes: 2));
    expect(countdown.remaining('retry'), 0);
    expect(countdown.isRunning('retry'), isTrue);

    countdown.cancelAll();
  });

  testWidgets('fake ticks count down while the clock stands still', (
    tester,
  ) async {
    countdown.start('retry', 3);

    await tester.pump(second);
    await tester.pump(second);
    await tester.pump(second);

    expect(ticks, [2, 1, 0]);
    expect(countdown.isRunning('retry'), isFalse);
  });

  testWidgets('a clock set back does not lengthen the wait', (tester) async {
    countdown.start('retry', 3);

    setClock(const Duration(hours: -1));
    expect(countdown.remaining('retry'), 3);

    await tester.pump(second);
    await tester.pump(second);
    await tester.pump(second);

    expect(ticks, [2, 1, 0]);
    expect(countdown.isRunning('retry'), isFalse);
  });

  testWidgets('a count below zero reads as zero', (tester) async {
    countdown.start('retry', -5);

    expect(countdown.remaining('retry'), 0);

    await tester.pump(second);

    expect(ticks, [0]);
  });
}
