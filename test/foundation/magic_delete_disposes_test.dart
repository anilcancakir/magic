import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/src/http/magic_controller.dart'
    show magicControllerNotifierReleased;

class _ThrowingCloseController extends MagicController {
  @override
  void onClose() {
    super.onClose();
    throw StateError('close failed');
  }
}

/// Throws before it reaches `super.onClose()`, as an override that cleans up
/// first and fails there would.
class _ThrowingBeforeSuperController extends MagicController {
  final bool failClose = true;

  @override
  void onClose() {
    if (failClose) throw StateError('close failed');
    super.onClose();
  }
}

class _CountingController extends MagicController {
  int closeCount = 0;

  @override
  void onClose() {
    closeCount++;
    super.onClose();
  }
}

class _PlainService {}

/// A bare [ChangeNotifier], not a [MagicController]: its dispose is NOT
/// idempotent, so pinning [Magic.delete]'s behaviour on it also pins that a
/// caller must not dispose it again.
class _PlainNotifier extends ChangeNotifier {}

/// True once [ChangeNotifier.dispose] has run: a disposed notifier refuses
/// new listeners in debug mode. The framework throws a [FlutterError] up to
/// Flutter 3.49 and a [StateError] from `package:listen` on 3.50.
bool _notifierDisposed(ChangeNotifier notifier) {
  try {
    notifier.addListener(() {});
  } on FlutterError {
    return true;
  } on StateError {
    return true;
  }

  return false;
}

class _View extends MagicStatefulView<_CountingController> {
  const _View();

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends MagicStatefulViewState<_CountingController, _View> {
  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
  });

  group('Magic.put over a registered type', () {
    test('disposes the controller it replaces, once', () {
      final first = Magic.put(_CountingController());
      final second = Magic.put(_CountingController());

      expect(first.closeCount, 1);
      expect(_notifierDisposed(first), isTrue);
      expect(second.isDisposed, isFalse);
    });

    test('never disposes the instance put again', () {
      final controller = Magic.put(_CountingController());

      Magic.put(controller);

      expect(controller.isDisposed, isFalse);
    });

    test('disposes a plain ChangeNotifier', () {
      final notifier = Magic.put(_PlainNotifier());

      Magic.put(_PlainNotifier());

      expect(_notifierDisposed(notifier), isTrue);
    });

    test('keeps an instance still registered under another type', () {
      final controller = Magic.put(_CountingController());
      Magic.put<MagicController>(controller);

      Magic.put<MagicController>(_CountingController());

      expect(controller.isDisposed, isFalse);
    });

    test('a listened controller is disposed after its last listener', () async {
      final first = Magic.put(_CountingController());
      void one() {}
      void two() {}
      first
        ..addListener(one)
        ..addListener(two);

      Magic.put(_CountingController());
      first.removeListener(one);
      await pumpEventQueue();
      expect(first.isDisposed, isFalse);

      first.removeListener(two);
      await pumpEventQueue();
      expect(first.closeCount, 1);
      expect(_notifierDisposed(first), isTrue);
    });

    test('a listener leaving inside a notification is safe', () async {
      final first = Magic.put(_CountingController());
      late final VoidCallback once;
      once = () => first.removeListener(once);
      first.addListener(once);

      Magic.put(_CountingController());
      first.refreshUI();
      await pumpEventQueue();

      expect(first.closeCount, 1);
    });

    test('a controller registered again is not disposed later', () async {
      final first = Magic.put(_CountingController());
      void listener() {}
      first.addListener(listener);

      Magic.put(_CountingController());
      Magic.put(first);
      first.removeListener(listener);
      await pumpEventQueue();

      expect(first.isDisposed, isFalse);
    });

    testWidgets('a mounted view keeps its controller until it leaves', (
      tester,
    ) async {
      final first = Magic.put(_CountingController());
      await tester.pumpWidget(const _View());

      Magic.put(_CountingController());
      await tester.pump();
      expect(first.isDisposed, isFalse);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(first.closeCount, 1);
    });

    test('warns when the type is not the runtime type', () {
      final log = Log.fake();

      Magic.put<MagicController>(_CountingController());
      Magic.put<MagicController>(_CountingController());

      log.assertLoggedCount(1);
    });

    test('does not warn for the concrete type', () {
      final log = Log.fake();

      Magic.put(_CountingController());
      Magic.put(_CountingController());

      log.assertNothingLogged();
    });
  });

  group('Magic.delete', () {
    test('removes and disposes a MagicController', () {
      final controller = Magic.put(_CountingController());

      Magic.delete<_CountingController>();

      expect(Magic.isRegistered<_CountingController>(), isFalse);
      expect(controller.isDisposed, isTrue);
      expect(controller.closeCount, 1);
      expect(_notifierDisposed(controller), isTrue);
    });

    test('a second dispose after delete is a no-op', () {
      final controller = Magic.put(_CountingController());

      Magic.delete<_CountingController>();
      controller.dispose();

      expect(controller.closeCount, 1);
    });

    test('disposes a plain ChangeNotifier that is not a MagicController', () {
      final notifier = Magic.put(_PlainNotifier());

      Magic.delete<_PlainNotifier>();

      expect(Magic.isRegistered<_PlainNotifier>(), isFalse);
      expect(_notifierDisposed(notifier), isTrue);
      expect(
        () => notifier.dispose(),
        throwsA(anyOf(isA<FlutterError>(), isA<StateError>())),
      );
    });

    test('removes a value that is not a MagicController', () {
      Magic.put(_PlainService());

      Magic.delete<_PlainService>();

      expect(Magic.isRegistered<_PlainService>(), isFalse);
    });

    test('deleting an unregistered type does nothing', () {
      expect(() => Magic.delete<_CountingController>(), returnsNormally);
    });
  });

  group('MagicController.dispose', () {
    test('runs onClose and the notifier dispose exactly once', () {
      final controller = _CountingController();

      controller.dispose();
      controller.dispose();

      expect(controller.closeCount, 1);
      expect(_notifierDisposed(controller), isTrue);
    });

    test('still disposes the notifier after a manual onClose', () {
      final controller = _CountingController();

      controller.onClose();
      expect(_notifierDisposed(controller), isFalse);
      expect(controller.isDisposed, isTrue);
      expect(magicControllerNotifierReleased(controller), isFalse);

      controller.dispose();
      controller.dispose();

      expect(controller.closeCount, 1);
      expect(_notifierDisposed(controller), isTrue);
      expect(magicControllerNotifierReleased(controller), isTrue);
    });

    test('still releases the notifier when onClose throws', () {
      final controller = _ThrowingCloseController();

      expect(controller.dispose, throwsStateError);

      expect(_notifierDisposed(controller), isTrue);
      expect(magicControllerNotifierReleased(controller), isTrue);
    });

    test('marks the controller closed when onClose throws before its super '
        'call, so a late refreshUI does nothing', () {
      final controller = _ThrowingBeforeSuperController();

      expect(controller.dispose, throwsStateError);

      expect(controller.isDisposed, isTrue);
      // A refresh landing after disposal (an awaited request finishing) would
      // notify a released notifier if the controller still read as open.
      controller.refreshUI();
    });
  });
}
