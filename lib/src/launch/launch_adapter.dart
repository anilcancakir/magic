import 'package:app_settings/app_settings.dart';
import 'package:url_launcher/url_launcher.dart';

import 'launch_settings.dart';

/// The Launch Adapter contract.
///
/// This contract defines the interface for URL launching operations.
/// It is used to decouple the framework from the `url_launcher` package,
/// allowing for easier testing and alternative implementations.
abstract class LaunchAdapter {
  /// Launch the given [url].
  ///
  /// Returns `true` if the launch was successful, `false` otherwise.
  ///
  /// The [mode] parameter determines how the URL is opened.
  /// Defaults to [LaunchMode.externalApplication].
  ///
  /// [webOnlyWindowName] is the browsing context the web opens the URL in
  /// (`_self`, `_blank`, a named window); every other platform ignores it.
  Future<bool> launch(
    Uri url, {
    LaunchMode mode = LaunchMode.externalApplication,
    String? webOnlyWindowName,
  });

  /// Check if the given [url] can be launched.
  ///
  /// Returns `true` if the URL can be launched, `false` otherwise.
  Future<bool> canLaunch(Uri url);
}

/// Default implementation of the [LaunchAdapter] using `url_launcher`.
///
/// This implementation delegates all calls to the `url_launcher` package.
class DefaultLaunchAdapter implements LaunchAdapter {
  /// Launches the given [url] using the specified [mode].
  ///
  /// Returns `true` if the launch was successful, `false` otherwise.
  @override
  Future<bool> launch(
    Uri url, {
    LaunchMode mode = LaunchMode.externalApplication,
    String? webOnlyWindowName,
  }) => launchUrl(url, mode: mode, webOnlyWindowName: webOnlyWindowName);

  /// Checks whether the given [url] can be launched on this device.
  ///
  /// Returns `true` if the URL can be handled, `false` otherwise.
  @override
  Future<bool> canLaunch(Uri url) => canLaunchUrl(url);
}

/// The contract for opening a settings screen.
///
/// Apart from [LaunchAdapter] so a class that implements that one keeps
/// compiling.
abstract class LaunchSettingsAdapter {
  /// Open the screen for [target], throwing when the platform cannot.
  Future<void> open(LaunchSettings target);
}

/// Default implementation of the [LaunchSettingsAdapter] using `app_settings`.
class DefaultLaunchSettingsAdapter implements LaunchSettingsAdapter {
  @override
  Future<void> open(LaunchSettings target) => AppSettings.openAppSettings(
    type: switch (target) {
      LaunchSettings.app => AppSettingsType.settings,
      LaunchSettings.connection => AppSettingsType.wireless,
    },
  );
}
