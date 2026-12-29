import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../facades/config.dart';
import '../testing/fake_screen_orientation.dart';

/// Which ways the screen may turn.
@immutable
class Orientations {
  /// A fixed list, the same on every device.
  const Orientations(this.devices) : _isPhonePortrait = false;

  const Orientations._phonePortrait()
    : devices = const [DeviceOrientation.portraitUp],
      _isPhonePortrait = true;

  /// Every way the platform allows.
  static const Orientations any = Orientations(DeviceOrientation.values);

  static const Orientations portrait = Orientations([
    DeviceOrientation.portraitUp,
  ]);

  static const Orientations landscape = Orientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  /// Upright on a phone, every way on a tablet.
  ///
  /// A phone is a display whose shortest side is under 600 logical pixels. The
  /// display counts and not the window, so a tablet stays free in split
  /// screen, and a foldable is asked again as it opens.
  static const Orientations phonePortrait = Orientations._phonePortrait();

  /// What a device may turn to; for [phonePortrait], what a phone may.
  final List<DeviceOrientation> devices;

  final bool _isPhonePortrait;

  /// The policy a `routing.orientations` config value names: an
  /// [Orientations], a list of [DeviceOrientation], one of `any`, `portrait`,
  /// `landscape` and `phonePortrait`, or null for none.
  ///
  /// Throws an [ArgumentError] on anything else.
  static Orientations? fromConfig(Object? value) {
    return switch (value) {
      null => null,
      Orientations() => value,
      List<Object?>() => Orientations(value.cast<DeviceOrientation>().toList()),
      'any' => any,
      'portrait' => portrait,
      'landscape' => landscape,
      'phonePortrait' => phonePortrait,
      _ => throw ArgumentError.value(value, 'routing.orientations'),
    };
  }
}

/// Tells the platform which ways the screen may turn.
///
/// The policy in force is the last one still held through [acquire], else that
/// of the page on top (`RouteDefinition.orientations`), else the
/// `routing.orientations` config value. While none of the three was ever set,
/// the platform is never asked. Nothing is asked on the web.
///
/// iOS turns only to what `UISupportedInterfaceOrientations` in `Info.plist`
/// lists, so list the widest set there and narrow it here.
class ScreenOrientation {
  ScreenOrientation._();

  static Orientations? _route;

  static final List<({Orientations policy})> _claims = [];

  /// What the platform was last asked for, or null before the first time.
  static List<DeviceOrientation>? _sent;

  static _DisplayObserver? _observer;

  static FakeScreenOrientation? _fake;

  /// Whether this is the web, where the platform is left alone.
  @visibleForTesting
  static bool isWeb = kIsWeb;

  /// Hold [policy] until the returned callback runs, for a part of a page that
  /// turns on its own, such as a video player.
  ///
  /// The last one acquired counts. Releasing one brings back the one before
  /// it; releasing it again does nothing.
  ///
  /// ```dart
  /// late final VoidCallback _release = ScreenOrientation.acquire(
  ///   Orientations.landscape,
  /// );
  /// // in onClose:
  /// _release();
  /// ```
  static VoidCallback acquire(Orientations policy) {
    // A record of its own per call: two claims of one policy are two.
    final claim = (policy: policy);
    _claims.add(claim);
    _apply();

    return () {
      final int index = _claims.indexWhere((held) => identical(held, claim));
      if (index < 0) return;

      _claims.removeAt(index);
      _apply();
    };
  }

  /// Record what is asked of the platform instead of asking it.
  static FakeScreenOrientation fake() {
    _sent = null;

    return _fake = FakeScreenOrientation();
  }

  /// Ask the platform again.
  static void unfake() {
    _fake = null;
    _sent = null;
  }

  /// Ask for the policy in force now, the configured default included.
  @internal
  static void apply() => _apply();

  /// Follow the page now on top; null where it names no policy.
  @internal
  static void followRoute(Orientations? policy) {
    _route = policy;
    _apply();
  }

  /// Forget every policy, without asking the platform for anything.
  @internal
  static void reset() {
    _route = null;
    _claims.clear();
    _sent = null;
    _fake = null;
    isWeb = kIsWeb;
    final _DisplayObserver? observer = _observer;
    if (observer != null) WidgetsBinding.instance.removeObserver(observer);
    _observer = null;
  }

  static void _apply() {
    if (isWeb) return;

    final Orientations? policy =
        _claims.lastOrNull?.policy ??
        _route ??
        Orientations.fromConfig(Config.get('routing.orientations'));
    // Nothing was ever asked for, so there is nothing to give back either.
    if (policy == null && _sent == null) return;

    List<DeviceOrientation> devices = policy?.devices ?? const [];
    if (policy != null && policy._isPhonePortrait) {
      _observe();
      final double? side = _shortestSide();
      // Not known before the platform reported its display, which the
      // observer hears.
      if (side == null) return;
      if (side >= 600) devices = DeviceOrientation.values;
    }
    if (listEquals(devices, _sent)) return;

    _sent = devices;
    final FakeScreenOrientation? fake = _fake;
    if (fake != null) {
      fake.record(devices);
      return;
    }

    WidgetsFlutterBinding.ensureInitialized();
    unawaited(SystemChrome.setPreferredOrientations(devices));
  }

  static void _observe() {
    if (_observer != null) return;

    WidgetsFlutterBinding.ensureInitialized().addObserver(
      _observer = _DisplayObserver(),
    );
  }

  static double? _shortestSide() {
    final display =
        WidgetsBinding.instance.platformDispatcher.views.firstOrNull?.display;
    if (display == null || display.size.isEmpty) return null;

    return display.size.shortestSide / display.devicePixelRatio;
  }
}

class _DisplayObserver with WidgetsBindingObserver {
  @override
  void didChangeMetrics() => ScreenOrientation._apply();
}
