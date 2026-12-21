import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leak_tracker_flutter_testing/leak_tracker_flutter_testing.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';

class _ListenedController extends MagicController {}

void main() {
  // Enabled before the tests are declared, as a flutter_test_config.dart would:
  // the tracker reports the leaks it collected in a tearDownAll, so a
  // controller MagicTest.init() left undisposed fails this file.
  LeakTesting.enable();
  MagicTest.init();

  testWidgets('a registered controller a widget listened to does not leak', (
    tester,
  ) async {
    final controller = Magic.put(_ListenedController());

    // A ChangeNotifier reports its creation to the leak tracker on its first
    // listener, so the controller has to be listened to to be tracked.
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: controller,
        builder: (context, child) => const SizedBox(),
      ),
    );
  });
}
