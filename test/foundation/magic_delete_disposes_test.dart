import 'package:flutter/foundation.dart';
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

/// A controller that implements the class, as a hand-written fake does.
class _ImplementingController implements MagicController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
  });

  group('Magic.put over a registered type', () {
    late FakeLogManager log;

    setUp(() {
      log = Log.fake();
    });

    test('warns about a replaced instance and leaves it alive', () {
      final first = Magic.put(_CountingController());

      Magic.put(_CountingController());

      log.assertLoggedCount(1);
      log.assertLogged(
        'warning',
        'Magic.put<_CountingController> replaced a _CountingController that '
            'is not disposed. Magic.put does not dispose it: the caller does, '
            'with Magic.delete<_CountingController>() before the put.',
      );
      expect(first.isDisposed, isFalse);
      expect(_notifierDisposed(first), isFalse);
      first.dispose();
    });

    test('warns about a replaced plain ChangeNotifier', () {
      final notifier = Magic.put(_PlainNotifier());

      Magic.put(_PlainNotifier());

      log.assertLoggedCount(1);
      notifier.dispose();
    });

    test('says nothing for the same instance put again', () {
      final controller = Magic.put(_CountingController());

      Magic.put(controller);

      log.assertNothingLogged();
    });

    test('says nothing after Magic.delete', () {
      Magic.put(_CountingController());
      Magic.delete<_CountingController>();

      Magic.put(_CountingController());

      log.assertNothingLogged();
    });

    test('says nothing when the caller disposed it first', () {
      Magic.put(_CountingController()).dispose();
      Magic.put(_CountingController());
      Magic.put(_PlainNotifier()).dispose();
      Magic.put(_PlainNotifier());

      log.assertNothingLogged();
    });

    test('says nothing for one still registered under another type', () {
      final controller = Magic.put(_CountingController());
      Magic.put<MagicController>(controller);

      Magic.put<MagicController>(_CountingController());

      log.assertNothingLogged();
    });

    test('warns about a class that implements the controller', () {
      Magic.put<MagicController>(_ImplementingController());

      Magic.put<MagicController>(_CountingController());

      log.assertLoggedCount(1);
    });

    test('says nothing for an instance with nothing to dispose', () {
      Magic.put(_PlainService());
      Magic.put(_PlainService());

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
