import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// The route of a registered page.
class PageGoRoute extends GoRoute {
  PageGoRoute({
    required super.path,
    super.name,
    super.pageBuilder,
    super.parentNavigatorKey,
    super.onExit,
  });

  /// Refuses a path with an escape that is not UTF-8 (`%FF`), since go_router
  /// throws while decoding a parameter instead of reporting a miss.
  @override
  RegExpMatch? matchPatternAsPrefix(String loc) =>
      isDecodable(loc) ? super.matchPatternAsPrefix(loc) : null;

  /// Whether every escape in [encoded], a path or a query, is UTF-8.
  static bool isDecodable(String encoded) {
    try {
      Uri.decodeComponent(encoded);
      return true;
    } on FormatException {
      return false;
    }
  }

  /// [encoded], or what decodes to its very text when it is not decodable.
  static String readable(String encoded) =>
      isDecodable(encoded) ? encoded : encoded.replaceAll('%', '%25');

  /// [uri] with each query key and value [readable]; [uri] itself when all of
  /// them are.
  ///
  /// go_router decodes the query of the address it is on at every navigation,
  /// so one it cannot decode would fail the later ones too.
  static Uri withReadableQuery(Uri uri) {
    if (isDecodable(uri.query)) return uri;

    return uri.replace(
      query: uri.query.splitMapJoin(RegExp('[&=]'), onNonMatch: readable),
    );
  }
}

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
    if (loc.contains('//')) return null;

    final uri = Uri(path: loc);
    if (_later.any((takes) => takes(uri))) return null;

    return super.matchPatternAsPrefix(loc);
  }

  @override
  Map<String, String> extractPathParams(RegExpMatch match) =>
      _AskedPath(super.extractPathParams(match));

  /// Whether [uri] is an address such as `//gone/x`, which parses as the path
  /// `/x` on a host named `gone`.
  static bool namesHost(Uri uri) => uri.hasAuthority && !uri.hasScheme;

  /// [uri] with a path go_router can match.
  ///
  /// It drops repeated and trailing slashes when it rebuilds a location. A host
  /// that [namesHost] finds goes back into the path.
  static Uri carriable(Uri uri) {
    final bool hasHost = namesHost(uri);
    final asked = hasHost ? '/${uri.authority}${uri.path}' : uri.path;

    final joined = asked.replaceAll(RegExp('/{2,}'), '/');
    final path = joined.length > 1 && joined.endsWith('/')
        ? joined.substring(0, joined.length - 1)
        : joined;
    if (!hasHost) return uri.replace(path: path);

    return Uri(
      path: path,
      query: uri.hasQuery ? uri.query : null,
      fragment: uri.hasFragment ? uri.fragment : null,
    );
  }
}

/// The path parameters of a missed path, which may hold an escape that is not
/// UTF-8.
///
/// go_router reads them twice while matching: as they are, to rebuild the
/// address, and through [map], to decode them. Only the second is made
/// readable, so the page keeps the address that was asked for and a reload or
/// the browser's Back misses again. Escaped for good, `/items/%25FF` would open
/// the page of `/items/:id`.
class _AskedPath extends MapView<String, String> {
  _AskedPath(super.map);

  @override
  Map<K2, V2> map<K2, V2>(
    MapEntry<K2, V2> Function(String key, String value) transform,
  ) => super.map((key, value) => transform(key, PageGoRoute.readable(value)));
}

/// Hears a link the platform is about to open in the running app.
///
/// A browser's Back or Forward carries the state of its entry and is not
/// reported.
class PlatformLinkObserver with WidgetsBindingObserver {
  PlatformLinkObserver(this.onLink);

  /// Answers whether it opened the link; otherwise go_router does.
  final Future<bool> Function(RouteInformation link) onLink;

  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async {
    if (routeInformation.state != null) return false;

    return onLink(routeInformation);
  }
}
