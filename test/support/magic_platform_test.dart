import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/src/support/magic_platform_io.dart';

void main() {
  group('MagicPlatform.isTvOS', () {
    test('is false on a host that is not an Apple TV', () {
      expect(MagicPlatform.isTvOS, isFalse);
    });

    test('follows the debug override when it is true', () {
      addTearDown(() => MagicPlatform.debugTvOSOverride = null);

      MagicPlatform.debugTvOSOverride = true;

      expect(MagicPlatform.isTvOS, isTrue);
    });

    test('follows the debug override when it is false', () {
      addTearDown(() => MagicPlatform.debugTvOSOverride = null);

      MagicPlatform.debugTvOSOverride = false;

      expect(MagicPlatform.isTvOS, isFalse);
    });

    test('reads the platform again once the override is cleared', () {
      MagicPlatform.debugTvOSOverride = true;
      MagicPlatform.debugTvOSOverride = null;

      expect(MagicPlatform.isTvOS, isFalse);
    });
  });

  group('MagicPlatform.isFlutterTester', () {
    test('is false under flutter test, with and without a binding', () {
      expect(MagicPlatform.isFlutterTester, isFalse);

      TestWidgetsFlutterBinding.ensureInitialized();

      expect(MagicPlatform.isFlutterTester, isFalse);
    });

    test('does not take a test binding for an app', () {
      TestWidgetsFlutterBinding.ensureInitialized();

      expect(MagicPlatform.hasAppBinding, isFalse);
    });

    test('follows the debug override and reads the platform without it', () {
      addTearDown(() => MagicPlatform.debugFlutterTesterOverride = null);

      MagicPlatform.debugFlutterTesterOverride = true;
      expect(MagicPlatform.isFlutterTester, isTrue);

      MagicPlatform.debugFlutterTesterOverride = null;
      expect(MagicPlatform.isFlutterTester, isFalse);
    });
  });

  group('isFlutterRunOnTester', () {
    const List<String> runArguments = <String>[
      '--run-forever',
      '--non-interactive',
      '--flutter-assets-dir=/tmp/flutter_tools.a/flutter_tester.b',
    ];

    test('is true for the tester started by flutter run', () {
      expect(
        isFlutterRunOnTester('/flutter/bin/flutter_tester', runArguments),
        isTrue,
      );
      expect(
        isFlutterRunOnTester('/flutter/bin/flutter_tester.exe', runArguments),
        isTrue,
      );
    });

    test('is false for the tester started by flutter test', () {
      expect(
        isFlutterRunOnTester('/flutter/bin/flutter_tester', const <String>[
          '--disable-vm-service',
          '--non-interactive',
          '--use-test-fonts',
        ]),
        isFalse,
      );
    });

    test('is false for an app binary, whatever it was started with', () {
      expect(
        isFlutterRunOnTester('/Applications/Gym.app/Gym', runArguments),
        isFalse,
      );
    });
  });
}
