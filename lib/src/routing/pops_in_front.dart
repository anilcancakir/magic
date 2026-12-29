import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// A page route that takes a back gesture only while it is the one on screen.
///
/// Android sends a back gesture to every listener, and Flutter asks a route
/// whether it is on top of its own navigator. The page on top of a layout's
/// navigator still is while another page or a dialog covers the layout, or
/// while another branch shows, and would close along with the page in front.
@internal
mixin PopsInFront<T> on PageRoute<T> {
  /// Whether the app lets a back gesture pop this page.
  bool get allowsSwipeBack;

  /// Narrowing only: `super` refuses the first route of a navigator, one that
  /// handles a pop itself, one a `PopScope` holds, and one still animating.
  @override
  bool get popGestureEnabled =>
      allowsSwipeBack && _isInFront && super.popGestureEnabled;

  bool get _isInFront {
    final NavigatorState? own = navigator;
    // A hidden branch has its tickers stopped.
    if (own == null ||
        !TickerMode.getValuesNotifier(own.context).value.enabled) {
      return false;
    }

    Route<Object?>? route = this;
    while (route != null) {
      if (!route.isCurrent) return false;

      final NavigatorState? navigator = route.navigator;
      route = navigator == null ? null : ModalRoute.of(navigator.context);
    }

    return true;
  }
}
