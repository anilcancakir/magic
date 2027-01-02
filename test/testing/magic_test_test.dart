import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';

void main() {
  // ---------------------------------------------------------------------------
  // 1. MagicTest.init() sets up clean container
  // ---------------------------------------------------------------------------

  group('MagicTest.init() sets up clean container', () {
    MagicTest.init();

    test('container is clean at start of first test', () {
      expect(() => Magic.make<Object>('nonexistent'), throwsA(anything));
    });
  });

  // ---------------------------------------------------------------------------
  // 2. MagicTest.init() provides test isolation
  // ---------------------------------------------------------------------------

  group('MagicTest.init() provides test isolation', () {
    MagicTest.init();

    test('first test — registers a binding', () {
      MagicApp.instance.bind('isolation_key', () => Object());

      expect(MagicApp.instance.bound('isolation_key'), isTrue);
    });

    test('second test — binding from first test is gone', () {
      expect(MagicApp.instance.bound('isolation_key'), isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 3. MagicTest.init() tearDown flushes
  // ---------------------------------------------------------------------------

  group('MagicTest.init() tearDown flushes', () {
    MagicTest.init();

    test('bindings registered during test are cleaned up after', () {
      MagicApp.instance.singleton('teardown_key', () => Object());

      expect(MagicApp.instance.bound('teardown_key'), isTrue);
      // Verification of cleanup happens implicitly when subsequent tests
      // run with a clean container — tested by the isolation group above.
    });
  });

  // ---------------------------------------------------------------------------
  // 4. MagicTest.boot() initializes Magic with configs
  // ---------------------------------------------------------------------------

  group('MagicTest.boot() initializes Magic with configs', () {
    setUp(() {
      MagicApp.reset();
      Magic.flush();
    });

    tearDown(() {
      Magic.flush();
    });

    test('boot() completes without error', () async {
      await expectLater(
        MagicTest.boot(configs: const [], envFileName: '.env.testing'),
        completes,
      );
    });

    test('boot() with default parameters completes', () async {
      MagicApp.reset();
      Magic.flush();

      await expectLater(MagicTest.boot(), completes);
    });

    test('boot() resets container before initializing', () async {
      // Pre-pollute the container
      MagicApp.instance.bind('stale_key', () => Object());

      await MagicTest.boot();

      // Container was reset before init — stale binding should be gone
      expect(MagicApp.instance.bound('stale_key'), isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 5. Testing barrel — MagicTest importable from package:magic/testing.dart
  // ---------------------------------------------------------------------------

  group('Testing barrel — MagicTest importable', () {
    test('MagicTest type is accessible from testing barrel', () {
      expect(MagicTest, isNotNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 6. Testing barrel — all fake classes importable
  // ---------------------------------------------------------------------------

  group('Testing barrel — all fake classes importable', () {
    test('FakeAuthManager is accessible', () {
      expect(FakeAuthManager, isNotNull);
    });

    test('FakeCacheManager is accessible', () {
      expect(FakeCacheManager, isNotNull);
    });

    test('FakeVaultService is accessible', () {
      expect(FakeVaultService, isNotNull);
    });

    test('FakeLogManager is accessible', () {
      expect(FakeLogManager, isNotNull);
    });

    test('FakeNetworkDriver is accessible', () {
      expect(FakeNetworkDriver, isNotNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 7. MagicTest.init() resets Gate between tests
  // ---------------------------------------------------------------------------

  group('MagicTest.init() resets Gate between tests', () {
    MagicTest.init();

    test('first test: defines an ability', () {
      Gate.define('gate-isolation-key', (user, arguments) => true);

      expect(Gate.has('gate-isolation-key'), isTrue);
    });

    test('second test: ability from first test is gone', () {
      expect(Gate.has('gate-isolation-key'), isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 8. MagicTest.loadTranslations() loads a catalogue for trans()
  // ---------------------------------------------------------------------------

  group('MagicTest.loadTranslations() loads a catalogue for trans()', () {
    MagicTest.init();

    test(
      'nested key resolves after loading a temp directory catalogue',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'magic_test_translations_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        final trFile = File('${tempDir.path}/tr.json');
        await trFile.writeAsString(
          jsonEncode({
            'a': {'b': 'merhaba'},
          }),
        );

        await MagicTest.loadTranslations('tr', directory: tempDir.path);

        expect(trans('a.b'), 'merhaba');
      },
    );

    test('the next test starts on the default locale again', () {
      expect(Lang.current.languageCode, 'en');
      expect(trans('a.b'), 'a.b');
    });
  });

  // ---------------------------------------------------------------------------
  // 9. MagicTest.init() resets DateManager with the Translator
  // ---------------------------------------------------------------------------

  group('MagicTest.init() resets DateManager with the Translator', () {
    MagicTest.init();

    test(
      'first test: boots DateManager against this test\'s translator',
      () async {
        await DateManager.instance.boot();

        expect(DateManager.instance.isBooted, isTrue);
      },
    );

    test('second test: DateManager is fresh, so it re-subscribes on boot', () {
      // A booted singleton surviving into this test would keep its listener on
      // the translator the previous tearDown disposed, and Lang.setLocale would
      // stop reaching Carbon's locale.
      expect(DateManager.instance.isBooted, isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 10. MagicTest.init() disposes registered controllers on tearDown
  // ---------------------------------------------------------------------------

  group('MagicTest.init() disposes registered controllers on tearDown', () {
    var expected = <String>[];

    // Declared before MagicTest.init(): a group runs its tearDowns in reverse
    // order, so this one observes what init()'s tearDown left behind.
    tearDown(() {
      expect(_ProbeController.disposed, expected);
      expect(Magic.controllers, isEmpty);
    });

    MagicTest.init();

    setUp(() {
      _ProbeController.disposed.clear();
      expected = <String>[];
    });

    testWidgets('a registered MagicController is disposed', (tester) async {
      Magic.put(_ProbeController('a'));

      expected = ['a'];
    });

    test('newest first, so a dependent goes before what it uses', () {
      Magic.put<MagicController>(_ProbeController('a'));
      Magic.put<_ProbeController>(_ProbeController('b'));

      expected = ['b', 'a'];
    });

    test('a controller registered again counts as the newest', () {
      // Magic.put over an existing type used to keep the old map slot, so the
      // replacement went before a controller registered after the original.
      Magic.put<MagicController>(_ProbeController('a'));
      Magic.put<_ProbeController>(_ProbeController('b'));
      // The replaced one is disposed by put, the rest by the tearDown.
      Magic.put<MagicController>(_ProbeController('a2'));

      expected = ['a', 'a2', 'b'];
    });

    test('a controller under two types is disposed once, as the newest', () {
      final a = _ProbeController('a');
      Magic.put<MagicController>(a);
      Magic.put<_ProbeController>(_ProbeController('b'));
      Magic.put<Object>(a);

      expected = ['a', 'b'];
    });

    test('a controller the test disposed is not disposed again', () {
      // The base dispose() is idempotent, but an override runs its own work
      // before reaching that guard, so the tearDown must not call it twice.
      final a = _ProbeController('a');
      Magic.put(a);
      a.dispose();

      expected = ['a'];
    });

    test('a controller the test only closed is still disposed', () {
      // onClose() marks isDisposed without releasing the notifier, so the
      // tearDown still owes it a dispose().
      final a = _ProbeController('a');
      Magic.put(a);
      a.onClose();

      expected = ['a'];
    });

    test('a controller that implements MagicController is left to the test, '
        'like a plain notifier', () {
      // Its dispose() is its own, so the tearDown cannot tell whether it ran:
      // disposing it again after the test did would throw and skip the rest.
      Magic.put<MagicController>(_ProbeController('a'));
      final implementing = _ImplementingController();
      Magic.put<_ImplementingController>(implementing);
      implementing.dispose();

      expected = ['a'];
    });

    test('a registered plain ChangeNotifier is left to the test', () {
      final notifier = _PlainNotifier();
      Magic.put(notifier);
      // A second dispose() on a plain notifier throws, so the tearDown would
      // fail here if it disposed this one too.
      addTearDown(notifier.dispose);
    });
  });

  // ---------------------------------------------------------------------------
  // 11. A controller that throws on dispose does not stop the others
  // ---------------------------------------------------------------------------

  group('a controller that throws on dispose', () {
    MagicTest.init();

    test('leaves the older ones disposed and surfaces the first error', () {
      _ProbeController.disposed.clear();
      Magic.put<_ProbeController>(_ProbeController('quiet'));
      Magic.put<MagicController>(_ThrowingController('second'));
      Magic.put<_ThrowingController>(_ThrowingController('first'));

      expect(
        MagicTest.disposeBooted,
        throwsA(isA<StateError>().having((e) => e.message, 'message', 'first')),
      );
      expect(_ProbeController.disposed, ['quiet']);
    });
  });
}

/// Releases itself and then throws, as a broken override would.
class _ThrowingController extends MagicController {
  _ThrowingController(this.name);

  final String name;

  @override
  void dispose() {
    super.dispose();
    throw StateError(name);
  }
}

/// Logs its name on disposal, so the group's tearDown can read the order.
class _ProbeController extends MagicController {
  _ProbeController(this.name);

  static final List<String> disposed = [];

  final String name;

  @override
  void dispose() {
    disposed.add(name);
    super.dispose();
  }
}

class _PlainNotifier extends ChangeNotifier {}

/// Implements the controller's interface instead of extending it, as a test
/// double might; every member it does not write answers through
/// [noSuchMethod].
class _ImplementingController extends ChangeNotifier
    implements MagicController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
