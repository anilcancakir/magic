import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// The route that takes every path the others left.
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

  /// The routes tried after the shell this one sits in, each as the question
  /// whether it takes a location.
  final List<bool Function(Uri uri)> _later = [];

  /// Leave the paths [later] takes to it, matched under the root navigator's
  /// [rootKey].
  ///
  /// go_router tries a shell with all its pages before the routes after it,
  /// and this route would take their paths.
  void yieldTo(List<RouteBase> later, GlobalKey<NavigatorState> rootKey) {
    for (final route in later) {
      _later.add(
        (uri) => RouteMatchBase.match(
          route: route,
          pathParameters: {},
          rootNavigatorKey: rootKey,
          uri: uri,
        ).isNotEmpty,
      );
    }
  }

  /// Refuses a path [carriable] has to change first, since go_router fails
  /// while matching it instead of reporting a miss, and one a later route
  /// takes.
  @override
  RegExpMatch? matchPatternAsPrefix(String loc) {
    if (loc.contains('//') || !_isDecodable(loc)) return null;

    final uri = Uri(path: loc);
    if (_later.any((takes) => takes(uri))) return null;

    return super.matchPatternAsPrefix(loc);
  }

  /// Whether [uri] is an address such as `//gone/x`, which parses as the path
  /// `/x` on a host named `gone`.
  static bool namesHost(Uri uri) => uri.hasAuthority && !uri.hasScheme;

  /// [uri] with a path go_router can match and decode.
  ///
  /// It drops repeated and trailing slashes when it rebuilds a location, and
  /// throws on an escape that is not UTF-8 (`%FF`), which is escaped here to
  /// stay readable. A host that [namesHost] finds goes back into the path.
  static Uri carriable(Uri uri) {
    final bool hasHost = namesHost(uri);
    final asked = hasHost ? '/${uri.authority}${uri.path}' : uri.path;

    final joined = asked.replaceAll(RegExp('/{2,}'), '/');
    final trimmed = joined.length > 1 && joined.endsWith('/')
        ? joined.substring(0, joined.length - 1)
        : joined;
    final path = _isDecodable(trimmed)
        ? trimmed
        : trimmed.replaceAll('%', '%25');
    if (!hasHost) return uri.replace(path: path);

    return Uri(
      path: path,
      query: uri.hasQuery ? uri.query : null,
      fragment: uri.hasFragment ? uri.fragment : null,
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
