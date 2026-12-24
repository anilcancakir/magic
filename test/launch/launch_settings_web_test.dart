@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';

// Run with `flutter test --platform chrome test/launch/launch_settings_web_test.dart`.
// A phone browser reports iOS or Android as its target platform, so only a
// browser run proves the web is refused.
void main() {
  MagicTest.init();

  test('has no settings to open and says so without throwing', () async {
    final log = Log.fake();
    Magic.app.setInstance('launch', LaunchService());

    expect(Launch.canOpenSettings, isFalse);
    expect(await Launch.settings(), isFalse);
    expect(await Launch.settings(LaunchSettings.connection), isFalse);
    expect(log.entries, isEmpty);
  });
}
