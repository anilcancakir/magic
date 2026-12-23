import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// The last route of the table, which takes every path the others left.
///
/// Matching the path, instead of moving to a location of its own from
/// `onException`, keeps the address that was asked for: a reload, a shared
/// link and the browser's history work as on any page, and there is no
/// internal address to reach or bookmark.
class NotFoundGoRoute extends GoRoute {
  NotFoundGoRoute({
    required super.path,
    super.name,
    super.pageBuilder,
    super.parentNavigatorKey,
    super.onExit,
  });

  /// Refuses a path [carriable] has to change first: go_router fails while
  /// matching it instead of reporting a miss.
  @override
  RegExpMatch? matchPatternAsPrefix(String loc) {
    if (loc.contains('//') || !_isDecodable(loc)) return null;

    return super.matchPatternAsPrefix(loc);
  }

  /// [uri] with a path go_router can match and decode.
  ///
  /// It joins repeated slashes when it rebuilds a location, and throws on an
  /// escape that is not UTF-8 (`%FF`), which is escaped here to stay readable.
  static Uri carriable(Uri uri) {
    final String joined = uri.path.replaceAll(RegExp('/{2,}'), '/');

    return uri.replace(
      path: _isDecodable(joined) ? joined : joined.replaceAll('%', '%25'),
    );
  }

  static bool _isDecodable(String path) {
    try {
      Uri.decodeComponent(path);
      return true;
    } on FormatException {
      return false;
    }
  }
}

/// Reports that the platform is about to open a link in the running app.
///
/// A browser's Back or Forward carries the state of its entry and is not
/// reported. The link itself is left to go_router.
class PlatformLinkObserver with WidgetsBindingObserver {
  PlatformLinkObserver(this.onLink);

  final VoidCallback onLink;

  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async {
    if (routeInformation.state == null) onLink();

    return false;
  }
}
