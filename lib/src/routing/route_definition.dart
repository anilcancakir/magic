import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'magic_grow_page.dart';
import 'screen_orientation.dart';

/// Transition types for route animations.
enum RouteTransition {
  /// No animation; the page switches instantly. The default.
  ///
  /// This used to be documented as the platform transition and never was:
  /// it builds a `NoTransitionPage`, which is the right answer on web and the
  /// reason the default is not being changed. Use [platform] for the
  /// per-platform animation and the gestures that come with it.
  none,

  /// The platform's own page transition, and its back gestures with it.
  ///
  /// Routes to Flutter's `PageTransitionsTheme`, so iOS and macOS get the
  /// Cupertino slide plus the left-edge swipe back, Android gets predictive
  /// back, and Windows and Linux get the zoom. The other values here build a
  /// bare `PageRoute` with a custom transition, which carries no gesture at
  /// all: Flutter installs the back-swipe detector inside the Cupertino
  /// transition, not beside it.
  ///
  /// A gesture still needs something to pop, so this only does anything on a
  /// route reached by a push. See [RouteDefinition.stacked].
  platform,

  /// Fade in/out animation.
  fade,

  /// Slide in from right.
  slideRight,

  /// Slide in from bottom.
  slideUp,

  /// Scale and fade animation.
  scale,

  /// The tapped card grows into the page, and the page shrinks back into it.
  ///
  /// The card is a `GrowOrigin`. Without one (a deep link, a cold start, a
  /// card that left the tree) this is [platform]; with one it keeps the back
  /// gestures of iOS and Android, and cross-fades under reduced motion. Like
  /// [platform], a gesture needs a page beneath: see
  /// [RouteDefinition.stacked]. `GrowMotion` sets its duration and curves.
  grow,
}

/// A fluent route definition builder.
///
/// This class represents a single route and supports method chaining
/// for a clean, expressive API similar to Laravel's routing.
///
/// ## Basic Usage
///
/// ```dart
/// MagicRoute.page('/users', () => UsersPage());
/// MagicRoute.page('/users/:id', (id) => UserDetailPage(id: id));
/// ```
///
/// ## Fluent Chaining
///
/// ```dart
/// MagicRoute.page('/dashboard', () => controller.index())
///     .name('dashboard')
///     .middleware(['auth'])
///     .transition(RouteTransition.fade);
/// ```
class RouteDefinition {
  /// The URL path pattern (e.g., '/users/:id').
  final String path;

  /// The handler function that returns a Widget.
  final Function handler;

  /// HTTP method (GET, POST, etc.) - primarily for documentation.
  final String method;

  /// Whether this is a page `MagicRoute.notFound` registered.
  final bool isNotFound;

  /// Optional route name for named navigation.
  String? _name;

  /// Middleware applied to this route.
  /// Can contain String aliases or direct MagicMiddleware factories.
  List<dynamic> _middlewares = [];

  /// Page transition animation type.
  ///
  /// Null means "follow the router's default". Distinct from an explicit
  /// [RouteTransition.none], which is a route asking for no animation and has
  /// to beat an app-wide default rather than be indistinguishable from
  /// silence.
  RouteTransition? _transition;

  /// How the route moves under [RouteTransition.grow], or null to follow the
  /// router's motion.
  GrowMotion? _growMotion;

  /// The policy [orientations] set, or null to take the app's.
  Orientations? _orientations;

  /// Page title for browser tab / app switcher.
  String? _title;

  /// Parent group prefix (set by MagicRoute.group).
  String? _groupPrefix;

  /// Whether navigating here pushes a page rather than replacing the stack.
  ///
  /// Null means "follow the router's default", which is what almost every
  /// route does; [stacked] sets it per route.
  bool? _stacked;

  /// The branch [branch] named, or null to let the path decide.
  String? _branch;

  /// Whether a back gesture may pop this route.
  ///
  /// Null means "whatever the transition implies", which is on for
  /// [RouteTransition.platform] and off for the rest, since no other value
  /// installs a gesture in the first place.
  bool? _swipeBack;

  /// The full path of the page an overlay opens over; null for a page.
  String? _overlayBase;

  /// The overlay's dismiss guard; null lets every dismissal through.
  bool Function()? _canDismiss;

  /// Create a new route definition.
  RouteDefinition({
    required this.path,
    required this.handler,
    this.method = 'GET',
  }) : isNotFound = false;

  /// The page for a path no other route matches.
  ///
  /// Its pattern takes every path; the router matches it after every other
  /// route and hands [handler] the path that was asked for.
  RouteDefinition.notFound(Widget Function(String path) this.handler)
    : path = '/:notFound(.*)',
      method = 'PAGE',
      isNotFound = true;

  // ---------------------------------------------------------------------------
  // Fluent API Methods
  // ---------------------------------------------------------------------------

  /// Assign a name to this route for named navigation.
  ///
  /// ```dart
  /// MagicRoute.page('/users/:id', (id) => UserPage(id))
  ///     .name('users.show');
  /// ```
  RouteDefinition name(String routeName) {
    _name = routeName;
    return this;
  }

  /// Apply middleware to this route.
  ///
  /// Accepts:
  /// - String aliases registered in Kernel (e.g., 'auth', 'guest')
  /// - Direct middleware factories
  ///
  /// ```dart
  /// // Using alias
  /// MagicRoute.page('/admin', () => AdminPage())
  ///     .middleware(['auth', 'admin']);
  ///
  /// // Using factory
  /// MagicRoute.page('/log', () => LogPage())
  ///     .middleware([() => LoggingMiddleware()]);
  /// ```
  RouteDefinition middleware(List<dynamic> middlewares) {
    _middlewares = middlewares;
    return this;
  }

  /// Set the page transition animation.
  ///
  /// The first page of a layout opened from outside it opens the layout with
  /// it. What `MagicRouter.defaultTransition` says does not reach a layout.
  ///
  /// ```dart
  /// MagicRoute.page('/modal', () => ModalPage())
  ///     .transition(RouteTransition.slideUp);
  /// ```
  RouteDefinition transition(RouteTransition type) {
    _transition = type;
    return this;
  }

  /// Set how this route moves under [RouteTransition.grow]; without it the
  /// route follows `MagicRouter.growMotion`.
  ///
  /// ```dart
  /// MagicRoute.page('/items/:id', (id) => ItemView(id))
  ///     .stacked()
  ///     .transition(RouteTransition.grow)
  ///     .growMotion(const GrowMotion(duration: Duration(milliseconds: 450)));
  /// ```
  RouteDefinition growMotion(GrowMotion motion) {
    _growMotion = motion;
    return this;
  }

  /// Turn the screen the ways of [policy] while this page is on top.
  ///
  /// A page over it decides for itself, so a covered page gives way; a sheet
  /// that names no policy keeps the one of the page beneath. See
  /// `ScreenOrientation`.
  ///
  /// ```dart
  /// MagicRoute.page('/video/:id', (id) => VideoView(id))
  ///     .orientations(Orientations.any);
  /// ```
  RouteDefinition orientations(Orientations policy) {
    _orientations = policy;
    return this;
  }

  /// Push this route onto the stack instead of replacing it.
  ///
  /// `to()` calls `go()`, which replaces the Navigator's whole page list, so
  /// an app that only ever calls `to()` never has more than one page and
  /// nothing can pop. That is not only a missing swipe: Flutter reports
  /// `canHandlePop` to the platform, so on Android the system back button
  /// leaves the app rather than going back.
  ///
  /// Mark the routes a reader drills INTO, and leave the ones they switch
  /// BETWEEN alone: a tab or a nav destination that pushes grows the stack
  /// every time it is tapped.
  ///
  /// ```dart
  /// MagicRoute.page('/monitors', () => MonitorsPage());
  /// MagicRoute.page('/monitors/:id', (id) => MonitorPage(id))
  ///     .stacked()
  ///     .transition(RouteTransition.platform);
  /// ```
  RouteDefinition stacked([bool value = true]) {
    _stacked = value;
    return this;
  }

  /// Keep this page in the branch [firstPage] of its layout, whatever its own
  /// path says.
  ///
  /// For a page people reach from a tab whose address does not start with the
  /// tab's: it opens in that tab, which stays the open one in the bar and
  /// returns to the page. [firstPage] is the branch as the layout's `branches:`
  /// spells it, the full path of its first page, with no group prefix added.
  ///
  /// The path of the page then claims for the branch as the branch's own path
  /// does, so the pages below it (`/history/:id`) follow, unless a longer path
  /// claims them or they name a branch themselves.
  ///
  /// ```dart
  /// MagicRoute.page('/library', LibraryPage.new);
  /// MagicRoute.page('/history', HistoryPage.new)
  ///     .branch('/library')
  ///     .stacked();
  /// ```
  ///
  /// The router build throws a [StateError] when [firstPage] is no branch of
  /// the layout, or when this page is the first one of another branch. Outside
  /// a layout with branches it fails an assertion. An overlay ignores it.
  RouteDefinition branch(String firstPage) {
    _branch = firstPage;
    return this;
  }

  /// Allow or refuse the platform back gesture on this route.
  ///
  /// Only the gesture. Use `PopScope` when the answer is "this route should
  /// not be left yet at all", because that also covers the Android back
  /// button and any back affordance in the app's own chrome; Flutter's
  /// `popGestureEnabled` already honours it.
  ///
  /// ```dart
  /// MagicRoute.page('/checkout/payment', () => PaymentPage())
  ///     .stacked()
  ///     .transition(RouteTransition.platform)
  ///     .swipeBack(false);
  /// ```
  RouteDefinition swipeBack(bool value) {
    _swipeBack = value;
    return this;
  }

  /// Open this route as a bottom sheet over [base] instead of as a page.
  ///
  /// The route keeps its own URL. `to()` always pushes it over the page on
  /// screen, whoever calls it (a deep link handler, a redirect after login),
  /// so closing it, `MagicRoute.back()` and browser Back return to that page
  /// with its state. A location that replaces the whole stack (the initial
  /// location, a URL the platform reports such as a reload or a typed
  /// address, a go_router `go()`) builds [base] first and opens the sheet on
  /// top, so closing it leaves a real page underneath. `MagicRoute.replace()`
  /// to an overlay is not such an entry: it can replace the only page.
  ///
  /// [base] is the full path of another registered page route, `prefix`
  /// included for a route inside a group. It may declare parameters, filled
  /// from the overlay's location, so the overlay path must declare each of
  /// them (`/items/:id/edit` over `/items/:id`). The router refuses to build
  /// when [base] names no route, names another overlay, or needs a parameter
  /// the overlay lacks.
  ///
  /// An overlay inside a layout group is matched before that layout's pages,
  /// so its path must not also match a page path (`/items/:id` as an overlay
  /// captures a `/items/new` page).
  ///
  /// [canDismiss] is asked whenever the sheet would close by the user's hand
  /// or by the router: a scrim tap, a drag down, the system back button,
  /// browser Back, `MagicRoute.back()`, or a `to()` that replaces the stack.
  /// A `to()` to a `stacked()` route pushes over the sheet and asks nothing.
  /// Answer false to keep it open, say while a form has unsaved changes.
  /// Browser Back refused this way keeps the sheet and its URL. A guarded
  /// route takes a go_router `onExit`, so go_router finishes every pop of it
  /// in a microtask: a `Navigator.popUntil` over the open sheet never gets
  /// past it, and every `to()`, `push()` or `replace()` issued while the
  /// sheet is on top runs one event later, pop or no pop.
  ///
  /// The sheet is a frame only: a transparent, scroll-controlled
  /// `ModalBottomSheetRoute` on the root navigator, with no drag handle and
  /// no safe-area padding, so a layout never confines it. Whatever the route
  /// builds is the panel. It inherits the app-level themes, not a layout's
  /// own `Theme` or `DefaultTextStyle`. `transition()`, `stacked()`,
  /// `branch()` and `swipeBack()` do not apply to an overlay.
  ///
  /// A resolver installed with `MagicRoute.useOverlayPresentation` can open
  /// it as a centred dialog instead, decided each time it opens: a bare
  /// `DialogRoute` on the root navigator with the sheet's scrim and no
  /// safe-area padding, so the panel draws its own dialog surface. The URL,
  /// [canDismiss] (scrim, Escape, back, browser Back) and the browser
  /// history behave as for the sheet; a dialog has no drag.
  ///
  /// ```dart
  /// MagicRoute.page('/stock', () => StockPage());
  /// MagicRoute.page('/stock/add', () => AddItemSheet())
  ///     .title('Add item')
  ///     .overlay(base: '/stock', canDismiss: () => !form.isDirty);
  /// ```
  RouteDefinition overlay({required String base, bool Function()? canDismiss}) {
    _overlayBase = base;
    _canDismiss = canDismiss;
    return this;
  }

  /// Set the page title for this route.
  ///
  /// ```dart
  /// MagicRoute.page('/dashboard', () => DashboardPage())
  ///     .title('Dashboard');
  /// ```
  RouteDefinition title(String pageTitle) {
    _title = pageTitle;
    return this;
  }

  // ---------------------------------------------------------------------------
  // Internal Getters
  // ---------------------------------------------------------------------------

  /// Get the route name, if defined.
  String? get routeName => _name;

  /// Get the list of middleware (strings or factories).
  List<dynamic> get middlewares => _middlewares;

  /// The transition this route declared, or [RouteTransition.none].
  ///
  /// Deliberately ignores [MagicRouter.defaultTransition], because a caller
  /// asking a definition what IT says has no business being handed the
  /// router's answer. Use [declaredTransition] where the difference between
  /// "declared none" and "declared nothing" matters; the router resolves the
  /// default from that one.
  RouteTransition get transitionType => _transition ?? RouteTransition.none;

  /// The transition this route named, or null to take the router's default.
  RouteTransition? get declaredTransition => _transition;

  /// The motion [growMotion] set, or null to take the router's.
  GrowMotion? get declaredGrowMotion => _growMotion;

  /// The policy [orientations] set, or null to take the app's.
  Orientations? get declaredOrientations => _orientations;

  /// Whether [stacked] was set here, or null to take the router's default.
  bool? get isStacked => _stacked;

  /// The branch [branch] named, or null when the path decides.
  String? get declaredBranch => _branch;

  /// Whether [swipeBack] was set here, or null to take the transition's.
  bool? get isSwipeBackAllowed => _swipeBack;

  /// Whether [overlay] made this route a bottom sheet.
  bool get isOverlay => _overlayBase != null;

  /// The path [overlay] opens over, or null for a page.
  String? get overlayBase => _overlayBase;

  /// The dismiss guard given to [overlay], or null when there is none.
  bool Function()? get overlayCanDismiss => _canDismiss;

  /// Get the page title, if defined.
  String? get routeTitle => _title;

  /// Get the full path including any group prefix.
  String get fullPath {
    if (_groupPrefix != null && _groupPrefix!.isNotEmpty) {
      return '$_groupPrefix$path';
    }
    return path;
  }

  /// Set the group prefix (internal use).
  set groupPrefix(String? prefix) => _groupPrefix = prefix;

  /// Build the widget from the handler, passing parameters if needed.
  Widget buildWidget(Map<String, String> pathParameters) {
    if (handler is Widget Function()) {
      return (handler as Widget Function())();
    }

    final params = pathParameters.values.toList();

    switch (params.length) {
      case 1:
        return (handler as Widget Function(String))(params[0]);
      case 2:
        return (handler as Widget Function(String, String))(
          params[0],
          params[1],
        );
      case 3:
        return (handler as Widget Function(String, String, String))(
          params[0],
          params[1],
          params[2],
        );
      default:
        return (handler as Widget Function())();
    }
  }
}

/// A route group definition for shared options.
class RouteGroup {
  /// URL prefix for all routes in this group.
  final String? prefix;

  /// Middleware applied to all routes in this group.
  final List<dynamic> middleware;

  /// Named route prefix (e.g., 'admin.' makes routes 'admin.dashboard').
  final String? as;

  RouteGroup({this.prefix, this.middleware = const [], this.as});
}

/// Wraps one page of a layout inside its own route, given that page's state.
///
/// The shell lays out one frame for every page of its navigator, and during a
/// push or a pop the page below and the page on top are on screen together
/// while the shell knows only the top one. Chrome that depends on the page
/// (room under a bar that only some pages run under) belongs here, where each
/// page reads its own [GoRouterState].
typedef LayoutPageWrapper = Widget Function(Widget page, GoRouterState state);

/// A layout route definition for persistent shells.
class LayoutDefinition {
  /// Optional layout ID for merging multiple groups.
  final String? id;

  /// The layout widget builder.
  final Widget Function(Widget child) builder;

  /// Wraps each page of this layout inside its route, or null to leave the
  /// pages as their routes build them. Not applied to an overlay, which opens
  /// above the shell.
  final LayoutPageWrapper? wrapPage;

  /// How the shell's navigator clips its pages, forwarded to go_router's
  /// `ShellRoute`. The default [Clip.hardEdge] is go_router's own: the
  /// navigator cuts off anything a page paints outside the box the layout
  /// gives it, so a layout sized to its content (a centred card) loses the
  /// outset focus ring of a control on its edge unless it passes [Clip.none].
  final Clip clipBehavior;

  /// Whether the pages of this layout are drawn over it with no ground of their
  /// own, so what the layout paints behind them (a poster wall, a gradient)
  /// shows through. The default keeps the opaque page ground the router
  /// installs under every page; see `MagicRoute.group` for how a push behaves
  /// when it is set.
  final bool transparentPages;

  /// The paths of the first pages of this layout's branches, in tab order;
  /// empty for a layout without branches. See `MagicRoute.group`.
  final List<String> branches;

  /// Child routes rendered inside this layout.
  final List<RouteDefinition> children;

  LayoutDefinition({
    this.id,
    required this.builder,
    this.wrapPage,
    this.clipBehavior = Clip.hardEdge,
    this.transparentPages = false,
    this.branches = const [],
    required this.children,
  });
}
