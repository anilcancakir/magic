import 'package:url_launcher/url_launcher.dart';

import '../launch/launch_adapter.dart';
import '../launch/launch_service.dart';
import '../launch/launch_settings.dart';

/// Fake [LaunchService] for testing: opens nothing.
///
/// [settings] records its target; the other launches answer true.
///
/// ```dart
/// final fake = Launch.fake();
/// await Launch.settings();
/// fake.assertOpenedSettings(LaunchSettings.app);
/// Launch.unfake();
/// ```
class FakeLaunchService extends LaunchService {
  /// Pass [canOpenSettings] false to stand for a platform without settings,
  /// such as the web. The platform the test runs on does not matter.
  FakeLaunchService({this.canOpenSettings = true})
    : super(adapter: _SilentLaunchAdapter());

  @override
  final bool canOpenSettings;

  final List<LaunchSettings> _openedSettings = [];

  /// The targets [settings] opened, in order.
  List<LaunchSettings> get openedSettings => List.unmodifiable(_openedSettings);

  @override
  Future<bool> settings([LaunchSettings target = LaunchSettings.app]) async {
    if (!canOpenSettings) return false;
    _openedSettings.add(target);

    return true;
  }

  /// Assert that [target] was opened at least once.
  void assertOpenedSettings(LaunchSettings target) {
    if (!_openedSettings.contains(target)) {
      throw AssertionError(
        'Expected the ${target.name} settings to have been opened, '
        'but they were not.',
      );
    }
  }
}

class _SilentLaunchAdapter implements LaunchAdapter {
  @override
  Future<bool> launch(
    Uri url, {
    LaunchMode mode = LaunchMode.externalApplication,
    String? webOnlyWindowName,
  }) async => true;

  @override
  Future<bool> canLaunch(Uri url) async => true;
}
