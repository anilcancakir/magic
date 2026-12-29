import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../routing/magic_overlay_page.dart';
import '../routing/magic_router.dart';
import '../routing/magic_shell.dart';
import '../routing/resource_controller.dart';
import '../routing/route_definition.dart';
import '../routing/title_manager.dart';

/// The Magic Route Facade.
///
/// This is your Laravel-style routing API. Define routes with a clean,
/// expressive syntax and navigate anywhere without needing BuildContext.
///
/// ## Defining Routes
///
/// ```dart
/// // Simple route
/// MagicRoute.page('/', () => HomePage());
///
/// // With path parameters (Laravel's {id} → Magic's :id)
/// MagicRoute.page('/users/:id', (id) => UserPage(id: id));
///
/// // Fluent API
/// MagicRoute.page('/dashboard', DashboardController.index)
///     .name('dashboard')
///     .middleware([AuthMiddleware()])
///     .transition(RouteTransition.fade);
/// ```
///
/// ## Route Groups
///
/// ```dart
/// MagicRoute.group(
///   prefix: '/admin',
///   middleware: [AdminMiddleware()],
///   routes: () {
///     MagicRoute.page('/users', AdminUsersPage.new);
///     MagicRoute.page('/settings', AdminSettingsPage.new);
///   },
/// );
/// ```
///
/// ## Navigation (Context-Free!)
///
/// ```dart
/// // From anywhere - controllers, services, callbacks
/// MagicRoute.to('/dashboard');
/// MagicRoute.to('/users/42');
/// MagicRoute.back();
/// MagicRoute.replace('/home');
/// ```
class MagicRoute {
  // Prevent instantiation
  MagicRoute._();

  /// Current group context (for nested groups).
  static RouteGroup? _currentGroup;

  // ---------------------------------------------------------------------------
  // Route Registration
  // ---------------------------------------------------------------------------

  /// Register a page route.
  ///
  /// This is the primary way to define navigation routes.
  ///
  /// ```dart
  /// // Simple route
  /// MagicRoute.page('/home', () => HomePage());
  ///
  /// // With parameters
  /// MagicRoute.page('/users/:id', (id) => UserPage(id: id));
  ///
  /// // Fluent chaining
  /// MagicRoute.page('/profile', ProfilePage.new)
  ///     .name('profile')
  ///     .transition(RouteTransition.slideRight);
  /// ```
  static RouteDefinition page(String path, Function handler) {
    final route = RouteDefinition(path: path, handler: handler, method: 'PAGE');

    // Apply group context if inside a group
    if (_currentGroup != null) {
      route.groupPrefix = _currentGroup!.prefix;
      if (_currentGroup!.middleware.isNotEmpty) {
        route.middleware(_currentGroup!.middleware);
      }
    }

    MagicRouter.instance.addRoute(route);
    return route;
  }

  /// Register the page shown for a path no route matches.
  ///
  /// It answers `to()`, a deep link and a cold start alike, under the address
  /// that was asked for, so [back], a reload and the browser's history work as
  /// on any page. [handler] gets the asked path, decoded and without its
  /// query. The definition takes `title()`, `middleware()`, `transition()` and
  /// `stacked()`, and a group gives it a layout and middleware; a group's
  /// `prefix` does not apply, since there is one page for the whole app. The
  /// last registration wins, so an app can replace a plugin's.
  ///
  /// Without one a missed path is only logged, and the page showing stays. A
  /// middleware that throws while redirecting is logged either way.
  ///
  /// ```dart
  /// MagicRoute.group(
  ///   layoutId: 'app',
  ///   layout: (child) => AppLayout(child: child),
  ///   routes: () {
  ///     MagicRoute.notFound((path) => NotFoundView(path: path))
  ///         .title('Page not found');
  ///   },
  /// );
  /// ```
  static RouteDefinition notFound(Widget Function(String path) handler) {
    final route = RouteDefinition.notFound(handler);
    final List<dynamic> middleware = _currentGroup?.middleware ?? const [];
    if (middleware.isNotEmpty) route.middleware(middleware);

    MagicRouter.instance.addRoute(route);
    return route;
  }

  /// DEPRECATED: Use [page] instead.
  /// Kept for basic compatibility during refactor.
  @Deprecated('Use MagicRoute.page() instead')
  static RouteDefinition get(String path, Function handler) =>
      page(path, handler);

  /// Define a group of routes with shared options.
  ///
  /// Routes inside the callback inherit the group's prefix and middleware.
  ///
  /// ```dart
  /// MagicRoute.group(
  ///   prefix: '/api/v1',
  ///   middleware: [ApiAuthMiddleware()],
  ///   routes: () {
  ///     MagicRoute.page('/users', ApiUsersController.index);
  ///     MagicRoute.page('/posts', ApiPostsController.index);
  ///   },
  /// );
  /// ```
  ///
  /// Groups can be nested:
  ///
  /// ```dart
  /// MagicRoute.group(prefix: '/admin', routes: () {
  ///   MagicRoute.group(prefix: '/users', routes: () {
  ///     MagicRoute.page('/', AdminUsersController.index);     // /admin/users
  ///     MagicRoute.page('/:id', AdminUsersController.show);   // /admin/users/:id
  ///   });
  /// });
  /// ```
  ///
  /// With a [layout], [wrapPage] wraps each page of the shell inside its own
  /// route, with that page's state ([LayoutPageWrapper]). Groups merged by
  /// [layoutId] share the first wrapper any of them declares. A wrapper with
  /// no [layout] has no shell to wrap pages in, and fails an assertion.
  ///
  /// [clipBehavior] is how the shell's navigator clips its pages
  /// ([LayoutDefinition.clipBehavior]); it defaults to go_router's
  /// [Clip.hardEdge]. Like the layout builder, groups merged by [layoutId]
  /// take the clip of the first group registered. A clip other than the
  /// default with no [layout] has no shell to clip, and fails an assertion.
  ///
  /// [transparentPages] draws the pages of the shell over the layout with no
  /// ground of their own, for a layout that paints a backdrop (a poster wall
  /// behind a sign-in form). Every other page keeps the opaque ground the
  /// router gives it, which exists so the outgoing page does not show through
  /// a push. In a see-through shell nothing paints under the incoming page, so
  /// during an animated push inside the shell (a `.stacked()` route) the
  /// outgoing page shows through for the length of the push; the Navigator
  /// still offstages it once the push ends, because the pushed route stays
  /// opaque to it. `to()` replaces the page list, so a plain navigation never
  /// has a second page underneath. Groups merged by [layoutId] make the shell
  /// see-through when any of them asks, since a group that registers its pages
  /// into another's shell has no say over the backdrop. The flag with no
  /// [layout] has no pages to apply to, and fails an assertion.
  ///
  /// [branches] are the tabs of the layout, each named by the path of its
  /// first page, in tab order. The pages of a branch stay mounted while
  /// another one is open, and the layout switches with [MagicShell]:
  ///
  /// ```dart
  /// MagicRoute.group(
  ///   layoutId: 'app',
  ///   layout: (child) => AppLayout(child: child),
  ///   branches: ['/', '/orders', '/settings'],
  ///   routes: () {
  ///     MagicRoute.page('/', HomePage.new);
  ///     MagicRoute.page('/orders', OrdersPage.new);
  ///     MagicRoute.page('/orders/:id', (id) => OrderPage(id: id)).stacked();
  ///     MagicRoute.page('/settings', SettingsPage.new);
  ///   },
  /// );
  /// ```
  ///
  /// A branch is named by the full path of its first page: [prefix], and the
  /// prefix of a group around this one, are not added.
  ///
  /// Every page of the shell, one another group registers under [layoutId]
  /// included, belongs to the branch with the longest path its own starts
  /// with, compared by whole segments. A page no branch claims belongs to
  /// `'/'`, or to the first branch without one; a stacked one opens in the
  /// open branch with [to], so [back] returns there. Declare the list on one
  /// group:
  /// two different lists for one [layoutId], or a list with no [layout], fail
  /// an assertion, and a branch that names no page of the shell stops the
  /// router build with a [StateError].
  static void group({
    String? prefix,
    List<dynamic> middleware = const [],
    String? as,
    Widget Function(Widget child)? layout,
    String? layoutId,
    LayoutPageWrapper? wrapPage,
    Clip clipBehavior = Clip.hardEdge,
    bool transparentPages = false,
    List<String> branches = const [],
    required void Function() routes,
  }) {
    assert(
      wrapPage == null || layout != null,
      'MagicRoute.group: wrapPage wraps the pages of a layout; pass layout: '
      'too, or join the shell by its layoutId from a group that has one.',
    );
    assert(
      clipBehavior == Clip.hardEdge || layout != null,
      'MagicRoute.group: clipBehavior clips the shell of a layout; pass '
      'layout: too, or set it on the group of the layoutId that has one.',
    );
    assert(
      !transparentPages || layout != null,
      'MagicRoute.group: transparentPages applies to the pages of a layout; '
      'pass layout: too, or set it on a group of the layoutId that has one.',
    );
    assert(
      branches.isEmpty || layout != null,
      'MagicRoute.group: branches are the tabs of a layout; pass layout: '
      'too, or declare them on the group of the layoutId that has one.',
    );

    // If layout is provided, start collecting routes
    if (layout != null) {
      MagicRouter.instance.startCollection();
    }

    final previousGroup = _currentGroup;

    // Build new group, merging with parent if nested
    _currentGroup = RouteGroup(
      prefix: _combinePrefixes(previousGroup?.prefix, prefix),
      middleware: [...?previousGroup?.middleware, ...middleware],
      as: as,
    );

    // Execute callback to register routes. The previous group comes back
    // however it ends: a throw that left this group current would put its
    // prefix and middleware on every route registered afterwards, and a
    // layout's collection left open would swallow them.
    try {
      routes();
    } catch (_) {
      if (layout != null) {
        MagicRouter.instance.stopCollection();
      }

      rethrow;
    } finally {
      _currentGroup = previousGroup;
    }

    // If layout was provided, register it with collected routes
    if (layout != null) {
      final collected = MagicRouter.instance.stopCollection();
      MagicRouter.instance.addLayout(
        LayoutDefinition(
          id: layoutId,
          builder: layout,
          wrapPage: wrapPage,
          clipBehavior: clipBehavior,
          transparentPages: transparentPages,
          branches: branches,
          children: collected,
        ),
      );
    }
  }

  /// Define a persistent layout with nested routes.
  ///
  /// Use this for tabs, navigation rails, or any UI that should persist
  /// while child routes change.
  ///
  /// ```dart
  /// MagicRoute.layout(
  ///   builder: (child) => DashboardLayout(child: child),
  ///   routes: [
  ///     MagicRoute.page('/dashboard', DashboardHome.new),
  ///     MagicRoute.page('/settings', SettingsPage.new),
  ///   ],
  /// );
  /// ```
  ///
  /// The routes in the list leave the top-level table and live under the
  /// layout only. `MagicRoute.group(layout: ...)` is the same with a prefix,
  /// middleware and a shared `layoutId`.
  ///
  /// The layout widget should include a `MagicRouterOutlet` or use
  /// the `child` parameter to render nested content. [wrapPage],
  /// [clipBehavior], [transparentPages] and [branches] are the per-page hook,
  /// the shell clip, the see-through pages and the tabs [group] describes.
  static void layout({
    String? id,
    required Widget Function(Widget child) builder,
    LayoutPageWrapper? wrapPage,
    Clip clipBehavior = Clip.hardEdge,
    bool transparentPages = false,
    List<String> branches = const [],
    required List<RouteDefinition> routes,
  }) {
    final layout = LayoutDefinition(
      id: id,
      builder: builder,
      wrapPage: wrapPage,
      clipBehavior: clipBehavior,
      transparentPages: transparentPages,
      branches: branches,
      children: routes,
    );

    MagicRouter.instance.addLayout(layout);
  }

  /// Register Laravel-style resource routes for a controller.
  ///
  /// Wires up to four canonical routes, scoped under `/{name}`:
  ///
  /// | Path                 | Method        |
  /// | -------------------- | ------------- |
  /// | `/{name}`            | `index()`     |
  /// | `/{name}/create`     | `create()`    |
  /// | `/{name}/:id`        | `show(id)`    |
  /// | `/{name}/:id/edit`   | `edit(id)`    |
  ///
  /// Only methods declared in the controller's [ResourceController.resourceMethods]
  /// set are registered. Use [only] or [except] to further filter the set.
  ///
  /// ```dart
  /// MagicRoute.resource('monitors', MonitorController.instance);
  /// MagicRoute.resource(
  ///   'status-pages',
  ///   StatusPagesController.instance,
  ///   only: ['index', 'show'],
  /// );
  /// MagicRoute.resource(
  ///   'metrics-library',
  ///   MetricsLibraryController.instance,
  ///   except: ['create', 'edit'],
  /// );
  /// ```
  ///
  /// Each route is auto-titled using the `{name}.{method}` translation key
  /// pattern (e.g. `monitors.index`, `monitors.show`). Override with
  /// `.title()` on the returned definitions if needed.
  ///
  /// Returns the list of registered [RouteDefinition]s in registration order.
  static List<RouteDefinition> resource(
    String name,
    ResourceController controller, {
    List<String>? only,
    List<String>? except,
  }) {
    const allMethods = ['index', 'create', 'show', 'edit'];
    const allMethodsSet = {'index', 'create', 'show', 'edit'};

    final supported = controller.resourceMethods;
    final onlySet = only?.toSet();
    final exceptSet = except?.toSet() ?? const <String>{};

    // Reject unknown method names early so typos surface as errors,
    // not silently dropped routes.
    final unknownOnly = onlySet?.difference(allMethodsSet) ?? const <String>{};
    if (unknownOnly.isNotEmpty) {
      throw ArgumentError.value(
        only,
        'only',
        'Unknown resource method(s): ${unknownOnly.join(', ')}. '
            'Supported: ${allMethods.join(', ')}.',
      );
    }
    final unknownExcept = exceptSet.difference(allMethodsSet);
    if (unknownExcept.isNotEmpty) {
      throw ArgumentError.value(
        except,
        'except',
        'Unknown resource method(s): ${unknownExcept.join(', ')}. '
            'Supported: ${allMethods.join(', ')}.',
      );
    }

    final selected = allMethods.where((method) {
      if (!supported.contains(method)) return false;
      if (onlySet != null && !onlySet.contains(method)) return false;
      if (exceptSet.contains(method)) return false;
      return true;
    }).toList();

    // Normalize: collapse repeated slashes, trim leading/trailing.
    final slug = name
        .replaceAll(RegExp(r'/+'), '/')
        .replaceFirst(RegExp(r'^/'), '')
        .replaceFirst(RegExp(r'/$'), '');
    final registered = <RouteDefinition>[];

    for (final method in selected) {
      final RouteDefinition route;
      switch (method) {
        case 'index':
          route = page('/$slug', controller.index);
        case 'create':
          route = page('/$slug/create', controller.create);
        case 'show':
          route = page('/$slug/:id', (String id) => controller.show(id));
        case 'edit':
          route = page('/$slug/:id/edit', (String id) => controller.edit(id));
        default:
          continue;
      }
      route.title('$slug.$method').name('$slug.$method');
      registered.add(route);
    }

    return registered;
  }

  /// Combine parent and child prefixes.
  static String? _combinePrefixes(String? parent, String? child) {
    if (parent == null && child == null) return null;
    if (parent == null) return child;
    if (child == null) return parent;
    return '$parent$child';
  }

  // ---------------------------------------------------------------------------
  // Navigation (Context-Free!)
  // ---------------------------------------------------------------------------

  /// Navigate to a path.
  ///
  /// Can be called from anywhere - controllers, services, callbacks.
  /// No BuildContext required!
  ///
  /// ```dart
  /// MagicRoute.to('/dashboard');
  /// MagicRoute.to('/users/42');
  /// MagicRoute.to('/search', query: {'q': 'flutter'});
  /// ```
  ///
  /// [clearHistory] empties the router's history once the navigation is
  /// applied, so [back] on the new page takes its `fallback` or does nothing.
  /// A stacked page is still pushed over the page beneath it, and the
  /// browser's own history on the web is not touched. See [MagicRouter.to].
  ///
  /// ```dart
  /// MagicRoute.to('/signed-out', clearHistory: true);
  /// ```
  static void to(
    String path, {
    Map<String, String>? query,
    bool clearHistory = false,
  }) {
    MagicRouter.instance.to(
      path,
      queryParameters: query,
      clearHistory: clearHistory,
    );
  }

  /// Navigate to a named route.
  ///
  /// [clearHistory] works as it does for [to].
  ///
  /// ```dart
  /// MagicRoute.toNamed('users.show', params: {'id': '42'});
  /// ```
  static void toNamed(
    String name, {
    Map<String, String> params = const {},
    Map<String, String> query = const {},
    bool clearHistory = false,
  }) {
    MagicRouter.instance.toNamed(
      name,
      pathParameters: params,
      queryParameters: query,
      clearHistory: clearHistory,
    );
  }

  /// Push a route onto the navigation stack.
  ///
  /// Unlike `to()`, this preserves the back stack.
  ///
  /// ```dart
  /// MagicRoute.push('/details');
  /// ```
  static void push(String path) {
    MagicRouter.instance.push(path);
  }

  /// Go back to the previous route.
  ///
  /// Tries native pop first, then the internal history stack.
  /// When both are empty, navigates to [fallback] if provided. On the web a
  /// page this router opened closes through the browser's Back instead, when
  /// the entry before is known to be the page it was opened from; see
  /// [MagicRouter.back].
  ///
  /// ```dart
  /// MagicRoute.back();
  /// MagicRoute.back(fallback: '/home');
  /// ```
  static void back({String? fallback}) {
    MagicRouter.instance.back(fallback: fallback);
  }

  /// Go back to an earlier page in the stack, closing every page above it.
  ///
  /// The page at [path] and the pages under it keep their state. Each closing
  /// page's `canDismiss` guard is asked top first, and one refusal closes
  /// nothing. A query in [path] is compared; none matches the page whatever
  /// its query. A page that is not in the stack
  /// is opened as a fresh root instead, at [fallback] when given. See
  /// [MagicRouter.backTo].
  ///
  /// ```dart
  /// MagicRoute.backTo('/files/movies');
  /// MagicRoute.backTo('/files/movies', fallback: '/files');
  /// ```
  static void backTo(String path, {String? fallback}) {
    MagicRouter.instance.backTo(path, fallback: fallback);
  }

  /// Replace the current route.
  ///
  /// The replaced route is left out of the history, and on the web its entry
  /// in the browser is overwritten; see [MagicRouter.replace].
  ///
  /// ```dart
  /// MagicRoute.replace('/home');
  /// ```
  static void replace(String path) {
    MagicRouter.instance.replace(path);
  }

  /// Choose the frame overlay routes open in, asked each time one opens.
  ///
  /// Without a resolver every `.overlay()` route is a bottom sheet. The
  /// resolver gets the root navigator's context, so it can answer by the
  /// window width the app goes by:
  ///
  /// ```dart
  /// MagicRoute.useOverlayPresentation(
  ///   (context) => MediaQuery.sizeOf(context).width >= 1024
  ///       ? MagicOverlayPresentation.dialog
  ///       : MagicOverlayPresentation.sheet,
  /// );
  /// ```
  static void useOverlayPresentation(
    MagicOverlayPresentation Function(BuildContext context) resolver,
  ) {
    MagicRouter.instance.overlayPresentation = resolver;
  }

  /// Draw [builder] on a page whose middleware has not answered yet; without
  /// one such a page draws nothing.
  ///
  /// Only a middleware that overrides `handle` and has to await is waited for.
  ///
  /// ```dart
  /// MagicRoute.usePendingPage((context) => const WSpinner());
  /// ```
  static void usePendingPage(WidgetBuilder builder) {
    MagicRouter.instance.pendingPage = builder;
  }

  // ---------------------------------------------------------------------------
  // Title Management
  // ---------------------------------------------------------------------------

  /// Set the page title imperatively from a controller or callback.
  ///
  /// Applies the configured suffix automatically. The title names the page on
  /// top as this is called and goes with that page, so call it from the page
  /// it names, never before a [to] that opens it.
  static void setTitle(String title) {
    TitleManager.instance.setOverride(title);
  }

  /// Get the current effective page title (without suffix).
  static String? get currentTitle => TitleManager.instance.currentTitle;

  // ---------------------------------------------------------------------------
  // Router Access
  // ---------------------------------------------------------------------------

  /// Get the router configuration for MaterialApp.
  ///
  /// ```dart
  /// MaterialApp.router(
  ///   routerConfig: MagicRoute.config,
  /// )
  /// ```
  static GoRouter get config => MagicRouter.instance.routerConfig;

  /// Whether the router has been built, without building it as reading
  /// [config] would. See [MagicRouter.isBuilt].
  static bool get isBuilt => MagicRouter.instance.isBuilt;

  /// The location of the page on top of the stack, a pushed page included, or
  /// null before the first page is open. See [MagicRouter.topLocation].
  ///
  /// ```dart
  /// // Ask before a push that follows an await: has the person moved on?
  /// final String? from = MagicRoute.topLocation;
  /// final bool isOutdated = await check();
  /// if (isOutdated && mounted && MagicRoute.topLocation == from) {
  ///   MagicRoute.push('/update');
  /// }
  /// ```
  static String? get topLocation => MagicRouter.instance.topLocation;
}
