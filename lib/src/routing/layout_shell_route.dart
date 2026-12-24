import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// The go_router shell of a layout without branches, whose navigator is new
/// every time the layout opens.
///
/// go_router keeps one navigator key per shell. A shell that was left stays
/// mounted until the page over it has finished its entrance, so coming back
/// within that time (a deep link that arrives during a redirect) put the same
/// key in the tree twice. The new shell then took the navigator out of the old
/// one, and a page in it that reads `GoRouterState.of` froze the app: that
/// loop never ends for a page the registry around it does not know.
class LayoutShellRoute extends ShellRoute {
  LayoutShellRoute({
    required this.isInStack,
    required super.pageBuilder,
    required super.clipBehavior,
    required super.routes,
  });

  /// Whether the stack the router holds has a shell with this navigator.
  final bool Function(GlobalKey<NavigatorState> navigator) isInStack;

  final _OpenNavigator _open = _OpenNavigator();

  /// go_router asks this for every location it matches, several times each, so
  /// the key changes only when the navigator it belongs to is on its way out.
  /// Leaving the stack is not enough: a second navigation in the same frame may
  /// bring the layout back before its page has begun to leave, and that page
  /// goes on with what is typed in it.
  @override
  GlobalKey<NavigatorState> navigatorKeyForSubRoute(RouteBase subRoute) {
    assert(routes.contains(subRoute));
    final BuildContext? mounted = _open.key.currentContext;
    if (mounted != null && !isInStack(_open.key) && _isLeaving(mounted)) {
      _open.key = GlobalKey<NavigatorState>();
    }

    return _open.key;
  }

  /// Whether the page around [navigator] is on its way out.
  ///
  /// `Magic.reload()` takes the whole app out of the tree and matches the
  /// location again within the same build. The old navigator is detached by
  /// then, and Flutter forbids looking up its page.
  static bool _isLeaving(BuildContext navigator) {
    final RenderObject? drawn = (navigator as Element).renderObject;
    if (drawn != null && !drawn.attached) return true;

    return !(ModalRoute.of(navigator)?.isActive ?? false);
  }
}

/// The navigator key a [LayoutShellRoute] hands out now. A route is immutable,
/// so the key that changes sits in an object of its own.
class _OpenNavigator {
  GlobalKey<NavigatorState> key = GlobalKey<NavigatorState>();
}
