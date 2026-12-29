import 'package:flutter/services.dart' show DeviceOrientation;

/// What `ScreenOrientation` asked of the platform, in order.
///
/// ```dart
/// final orientation = ScreenOrientation.fake();
/// MagicRoute.to('/video');
/// await tester.pumpAndSettle();
/// expect(orientation.current, DeviceOrientation.values);
/// ```
class FakeScreenOrientation {
  /// Every list asked for. An empty one gives the choice back to the system.
  final List<List<DeviceOrientation>> calls = [];

  /// The list asked for last, or null when the platform was never asked.
  List<DeviceOrientation>? get current => calls.lastOrNull;

  /// Note a request.
  void record(List<DeviceOrientation> devices) => calls.add(devices);
}
