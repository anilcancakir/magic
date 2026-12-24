import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show ServicesBinding;

import 'magic_platform_io.dart'
    if (dart.library.js_interop) 'magic_platform_web.dart';

/// The one place magic and its plugins ask which platform they run on when
/// `TargetPlatform` cannot tell.
///
/// flutter-tvos reports an Apple TV as iOS (`Platform.isIOS`,
/// `defaultTargetPlatform`), so every iOS gate also fires on tvOS. Ask
/// [isTvOS] before the iOS check wherever tvOS differs: only `Library/Caches`
/// and `tmp` are writable there, and several native SDKs are absent.
///
/// ```dart
/// if (MagicPlatform.isTvOS) {
///   return;
/// }
/// ```
abstract final class MagicPlatform {
  /// Replaces the platform answer in tests. `null` reads the platform.
  ///
  /// Restore it in the test's teardown:
  /// `addTearDown(() => MagicPlatform.debugTvOSOverride = null)`.
  @visibleForTesting
  static bool? debugTvOSOverride;

  /// Whether the app runs on tvOS. Always false on web.
  static bool get isTvOS => debugTvOSOverride ?? readIsTvOS();

  /// Replaces the tester answer in tests. `null` reads the platform.
  ///
  /// Restore it in the test's teardown:
  /// `addTearDown(() => MagicPlatform.debugFlutterTesterOverride = null)`.
  @visibleForTesting
  static bool? debugFlutterTesterOverride;

  /// Whether `flutter run -d flutter-tester` runs this app: Flutter's headless
  /// tester, where no native plugin exists.
  ///
  /// The vault keeps its items in plain text there, so a wrong yes would leak a
  /// session. Three conditions have to hold, each enough to keep a real app
  /// out: a debug build (in profile and release the whole answer compiles to
  /// false), a process only that command starts ([readIsFlutterTester]), and an
  /// app's binding ([hasAppBinding]). The process rules out a `flutter test`
  /// run whose test installs an app binding; the binding rules out integration
  /// tests, which `flutter test` runs in such a process. False before the app
  /// has a binding, and always false on web.
  static bool get isFlutterTester =>
      kDebugMode &&
      (debugFlutterTesterOverride ?? (readIsFlutterTester() && hasAppBinding));

  /// Whether the binding is an app's, a custom one included, and not a test's.
  ///
  /// Every `TestWidgetsFlutterBinding` replaces the platform dispatcher with
  /// its own, and that tells it apart without `flutter_test` in an app's code.
  /// An app binding that did the same would only answer false. Debug builds
  /// only: elsewhere Flutter does not record the binding and this is false.
  @visibleForTesting
  static bool get hasAppBinding =>
      BindingBase.debugBindingType() != null &&
      identical(
        ServicesBinding.instance.platformDispatcher,
        PlatformDispatcher.instance,
      );
}
