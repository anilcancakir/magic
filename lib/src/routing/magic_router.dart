import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../http/kernel.dart';
import '../http/middleware/magic_middleware.dart';
import '../facades/auth.dart';
import '../facades/log.dart';
import 'branched_shell_route.dart';
import 'grow_origin.dart';
import 'magic_grow_page.dart';
import 'browser_history_stub.dart'
    if (dart.library.js_interop) 'browser_history_web.dart'
    as browser_history;
import 'layout_shell_route.dart';
import 'magic_overlay_page.dart';
import 'magic_platform_page.dart';
import 'magic_shell.dart';
import 'screen_orientation.dart';
import 'not_found_route.dart';
import 'page_state_scope.dart';
import 'route_definition.dart';
import 'title_manager.dart';
import '../ui/magic_feedback.dart';

/// The Magic Router.
///
/// This is the central routing service that wraps `GoRouter` with a
/// Laravel-style API. It manages all route definitions and provides
/// context-free navigation methods.
///
/// ## Registration
///
/// Routes are registered using the `MagicRoute` facade:
///
/// ```dart
/// MagicRoute.page('/', () => HomePage());
/// MagicRoute.page('/users/:id', (id) => UserPage(id: id));
/// ```
///
/// ## Navigation (Context-Free!)
///
/// Navigate from anywhere - controllers, services, or pure Dart classes:
///
/// ```dart
/// MagicRoute.to('/dashboard');
/// MagicRoute.back();
/// MagicRoute.replace('/home');
/// ```
///
/// ## Setup
///
/// Use `routerConfig` with `MaterialApp.router`:
///
/// ```dart
/// MaterialApp.router(
///   routerConfig: MagicRouter.instance.routerConfig,
/// )
/// ```
class MagicRouter {
  // ---------------------------------------------------------------------------
  // Singleton Pattern
  // ---------------------------------------------------------------------------

  MagicRouter._();

  static MagicRouter? _instance;

  /// Access the global router instance.
  static MagicRouter get instance {
    _instance ??= MagicRouter._();
    return _instance!;
  }

  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------

  /// The global navigator key for context-free navigation.
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  /// Registered route definitions.
  final List<RouteDefinition> _routes = [];

  /// Registered layout definitions.
  final List<LayoutDefinition> _layouts = [];

  /// The page for a path no route matches, the last one registered.
  RouteDefinition? _notFoundRoute;

  /// Hears a link before go_router does.
  PlatformLinkObserver? _linkObserver;

  /// The location a platform link was opened from, until the router moves, a
  /// page refuses to be left for it, or magic starts a navigation of its own.
  /// A link to the page already showing moves nothing.
  String? _linkedFrom;

  /// Registered navigator observers.
  final List<NavigatorObserver> _observers = [];

  /// Debug only: the shell that first built each layout widget type.
  ///
  /// The shell's slot in [_mergeLayouts] and its layout id; see
  /// [_checkDuplicateShell].
  final Map<Type, ({int slot, String? id})> _shellSlotByWidgetType = {};

  /// Debug only: the widget types already reported as built by two shells.
  final Set<Type> _reportedDuplicateShells = {};

  /// The built GoRouter instance (lazily created).
  GoRouter? _router;

  /// The stack the delegate held after its last notification.
  RouteMatchList _heldStack = RouteMatchList.empty;

  /// Current route state (for parameter access).
  GoRouterState? _currentState;

  /// Current route definition (for title resolution).
  RouteDefinition? _currentRoute;

  /// Whether the router has been built.
  bool _isBuilt = false;

  /// Saved intended URL for redirect-after-login pattern.
  String? _intendedUrl;

  /// Navigation history for back() fallback when canPop() is false.
  ///
  /// Populated by [to] and [toNamed] before each `go()` call.
  /// Consumed by [back] when native pop is unavailable, and emptied by a
  /// navigation asked for with `clearHistory: true`.
  final List<String> _history = [];

  /// Maximum number of entries retained in the navigation history.
  static const int _maxHistorySize = 50;

  /// Whether the navigation being applied was refused by an exit guard. Reset
  /// and read around one navigation, which go_router applies synchronously.
  bool _isNavigationRefused = false;

  /// Whether the navigation being applied failed: no such route, or a guard
  /// that threw. Reset and read like [_isNavigationRefused].
  bool _isNavigationFailed = false;

  /// The browser entry whose stack holds a pushed page a guard redirected;
  /// null again in the microtask after go_router followed the redirect.
  RouteInformation? _refusedEntry;

  /// The pushed page whose guard threw while [_redirectForRestored] asked it.
  /// go_router reports the failure for the page at the base of the stack.
  Uri? _failedPage;

  /// What [_currentState] was when [_toClearingHistory] emptied the history.
  ///
  /// While the two are the same object no page has built since, so
  /// [currentLocation] may still name the page left. It guards that window
  /// only: a page pushed over a layout can leave the page beneath it as the
  /// one built last, and [currentLocation] then names that page as usual.
  GoRouterState? _stateLeftBehind;

  /// The transition a route takes when it does not name one.
  ///
  /// Set once in a service provider rather than on every route:
  ///
  /// ```dart
  /// MagicRouter.instance.defaultTransition = RouteTransition.platform;
  /// ```
  ///
  /// Left at [RouteTransition.none] so nothing changes for an app that does
  /// not ask. A route's own `.transition()` always wins.
  RouteTransition defaultTransition = RouteTransition.none;

  /// How a [RouteTransition.grow] page moves, for a route that does not say.
  GrowMotion growMotion = const GrowMotion();

  /// Whether [to] pushes rather than replaces, for a route that does not say.
  ///
  /// Off by default, and worth leaving off on web: `go()` already produces a
  /// working browser Back, and pushing adds Navigator pages on top of that.
  /// A route's own `.stacked()` always wins, which is the way to opt in a
  /// drill-down without opting in the tabs around it.
  bool defaultStacked = false;

  /// Picks the frame each overlay route opens in; null keeps every overlay a
  /// bottom sheet.
  ///
  /// Asked once each time an overlay opens, with the root navigator's
  /// context, so the answer can follow the window width the app goes by.
  /// Set once in a service provider, through
  /// `MagicRoute.useOverlayPresentation`.
  MagicOverlayPresentation Function(BuildContext context)? overlayPresentation;

  /// What a page draws while a middleware's `handle` has not answered; null
  /// draws nothing.
  ///
  /// Set once in a service provider, through `MagicRoute.usePendingPage`.
  WidgetBuilder? pendingPage;

  /// An overlay location reached cold, pushed over its base once that builds.
  ///
  /// Set by [_handleRedirect], consumed by [_pushPendingOverlay].
  String? _pendingOverlay;

  /// The concrete base location [_pendingOverlay] waits to land on.
  String? _pendingBase;

  /// How each layout in the stack was opened, by the key of its page.
  final Map<LocalKey, _LayoutOpening> _layoutOpenings = {};

  /// The go_router routes built for overlay definitions.
  final Set<GoRoute> _overlayGoRoutes = {};

  /// The dismiss guard of every route that has one, by its go_router route.
  ///
  /// These are the only routes with a go_router `onExit`, on every platform.
  final Map<GoRoute, bool Function()> _exitGuards = {};

  /// Page keys whose exit the guard granted in the current event.
  ///
  /// go_router finishes a guarded pop in a microtask, so two pops in one
  /// handler both reach the same page; the second is refused here instead
  /// of completing the page's result a second time.
  final Set<LocalKey> _grantedExits = {};

  /// Steps the browser history back by a number of entries; null off the web.
  ///
  /// On the web a close magic itself drives (`back()`, `backTo()`, a sheet's
  /// scrim or drag) of pages this router pushed goes through the browser's
  /// own Back rather than a new history entry. A test that stands in for the
  /// browser sets it before the router builds.
  @visibleForTesting
  void Function(int steps)? browserBack = browser_history.browserHistoryBack;

  /// Pushed pages whose push the browser recorded as an entry of its own,
  /// directly after the entry of the stack beneath them.
  ///
  /// Insertion ordered and bounded by [_maxOwnEntries]; a key can come back
  /// through browser Forward, so it is not dropped when its page closes.
  final Set<LocalKey> _ownEntries = <LocalKey>{};

  /// How many page keys [_ownEntries] keeps, oldest dropped first.
  static const int _maxOwnEntries = 50;

  /// The key [_pushRecordingEntry] recorded last, dropped again when the
  /// next push finds it was never reported on its own.
  LocalKey? _lastOwnedPush;

  /// The run of browser entries the router can vouch for, ending at the
  /// current one: each entry sits directly after the one before it here.
  ///
  /// `record` is what [_history] was given when the entry was added by a
  /// `go()`, null for any other. The last entry is the browser's current one
  /// only while its `info` is the very object the provider holds: every
  /// report and every move of the browser brings a new object, so a change
  /// made behind the router's back is told apart even when it shows an equal
  /// stack.
  final List<({RouteInformation info, String? record})> _trail = [];

  /// The provider's value for the last navigation of [_navigateOnTrail], or the
  /// entry [_takeBackFailedStep] waits after; dropped by any other navigation
  /// before the entry is reported.
  RouteInformation? _pendingEntry;

  /// The step back [_landStep] just followed, until it is applied: the entry
  /// it landed on, and the records and the last [_trail] record from before.
  ({RouteInformation entry, List<String> history, String? record})? _landedStep;

  /// The browser entry a step back left, while the browser has not answered.
  RouteInformation? _stepFrom;

  /// How many entries the step back in flight goes over.
  int _stepCount = 0;

  /// Navigations [_whenSettled] put off, in the order they were asked for.
  /// [back] takes the last one away before it runs.
  final List<VoidCallback> _putOff = [];

  /// Runs when a step back is given up, set by the close that started it.
  VoidCallback? _onStepGivenUp;

  /// Fires [_giveUpStep] when the browser does not answer a step back.
  Timer? _stepTimer;

  /// How long a step back waits for the browser before giving up on it.
  static const Duration _stepTimeout = Duration(seconds: 1);

  /// Notifies on every change of the auth state, or null without auth.
  Listenable? _authState;

  /// Passes [_authState] on to go_router, or null without auth.
  _RefreshSignal? _refreshSignal;

  /// The [_RefreshSignal.changes] the page at the base of the next stack was
  /// asked under: [_shownChanges] again for a push and after a failure, which
  /// both leave the base as it is.
  int _askedChanges = 0;

  /// The [_RefreshSignal.changes] the stack on screen was let through under.
  /// A later change has not reached it yet.
  int _shownChanges = 0;

  /// Whether a layout declares branches; nothing below moves without one.
  bool _hasBranches = false;

  /// The navigator of the open branch, or null outside a layout with branches.
  GlobalKey<NavigatorState>? _openBranch;

  /// The open branch while nothing covers its shell, or null.
  GlobalKey<NavigatorState>? _shownBranch;

  /// Every branch visited since its shell mounted, by its navigator, which no
  /// two shells share, with the stack it shows or was left with.
  final Map<GlobalKey<NavigatorState>, RouteMatchList> _branchPlaces = {};

  /// Every title a page or a layout has, the one set last at the end, by its
  /// [TitleManager.overrideOwner]: the State of a mounted `MagicTitle`, or for
  /// one set by hand the [_PageId] of the page it was set over.
  final Map<Object, _Title> _titles = {};

  /// The page on top of the stack the delegate took last, or null before the
  /// first one.
  _PageId? _topPage;

  /// Counts the times another branch opened, for the middleware guard of the
  /// page that shows again. Late, so a router nothing navigated owns no
  /// notifier a test would have to release with [reset].
  late final ValueNotifier<int> _branchOpenings = ValueNotifier<int>(0);

  /// Counts the stacks [_keepHeldStack] put back, so pages and layouts draw
  /// again: go_router keeps the pages it built for an equal stack.
  late final ValueNotifier<int> _stackRestores = ValueNotifier<int>(0);

  /// active route collector stack for group layouts.
  final List<List<RouteDefinition>> _collectionStack = [];

  /// Start collecting routes for a layout group.
  void startCollection() {
    _collectionStack.add([]);
  }

  /// Stop collecting routes and return them.
  List<RouteDefinition> stopCollection() {
    if (_collectionStack.isEmpty) return [];
    return _collectionStack.removeLast();
  }

  // ---------------------------------------------------------------------------
  // Route Registration
  // ---------------------------------------------------------------------------

  /// Add a route definition.
  ///
  /// Usually called via `MagicRoute.page()`.
  void addRoute(RouteDefinition route) {
    if (_isBuilt) {
      throw StateError(
        'Cannot add routes after the router has been built. '
        'Register all routes before accessing routerConfig.',
      );
    }

    if (route.isNotFound) _notFoundRoute = route;

    if (_collectionStack.isNotEmpty) {
      _collectionStack.last.add(route);
    } else {
      _routes.add(route);
    }
  }

  /// Add a layout (shell) definition.
  ///
  /// Usually called via `MagicRoute.layout()` or `MagicRoute.group(layout:)`.
  void addLayout(LayoutDefinition layout) {
    if (_isBuilt) {
      throw StateError(
        'Cannot add layouts after the router has been built. '
        'Register all routes before accessing routerConfig.',
      );
    }
    // `MagicRoute.layout(routes: [...])` builds its list with
    // `MagicRoute.page`, which already put each route in the top-level table.
    // go_router matches top-level routes before the shell, so a route left
    // there would render without its layout.
    _routes.removeWhere(layout.children.contains);
    _layouts.add(layout);
  }

  /// Get all registered routes.
  List<RouteDefinition> get routes => List.unmodifiable(_routes);

  /// Every registered route, including those declared inside a layout group.
  ///
  /// [routes] holds the top-level table only; a route registered through
  /// `MagicRoute.group(layout: ...)` lives under its layout and appears here.
  List<RouteDefinition> get allRoutes => List.unmodifiable(_allRoutes());

  /// Get all registered navigator observers.
  List<NavigatorObserver> get observers => List.unmodifiable(_observers);

  /// Add a navigator observer.
  ///
  /// Must be called before the router is built (before [routerConfig] is accessed).
  void addObserver(NavigatorObserver observer) {
    if (_isBuilt) {
      throw StateError(
        'Cannot add observers after the router has been built. '
        'Register all observers before accessing routerConfig.',
      );
    }
    _observers.add(observer);
  }

  // ---------------------------------------------------------------------------
  // Router Configuration
  // ---------------------------------------------------------------------------

  /// Whether [routerConfig] has been read, so the router exists and can
  /// navigate. False again after [reset].
  ///
  /// `Magic.init` reads it after every provider has booted, so code that can
  /// run during boot (a listener for a logout `Auth.restore()` causes) asks
  /// this to choose between [to] and [setInitialLocation]; before the build
  /// every navigation method throws.
  ///
  /// A deep link the platform opens at a cold start competes with both. On
  /// Android and the web (where it is the address the browser is on) it is
  /// there when the router builds: it wins over [setInitialLocation] unless
  /// the platform reports exactly `/`, with no host, query or fragment
  /// (Android passes the full URL), while a [to] issued after the build wins
  /// over it, mounted or not. On iOS with Flutter's own deep linking the
  /// engine sends the link after the first frame, so it replaces either
  /// choice once the router is mounted; `MagicApplication` holds one that
  /// arrives while it is still loading.
  bool get isBuilt => _isBuilt;

  /// Get the GoRouter configuration for MaterialApp.router.
  ///
  /// ```dart
  /// MaterialApp.router(
  ///   routerConfig: MagicRouter.instance.routerConfig,
  /// )
  /// ```
  GoRouter get routerConfig {
    if (_router == null) {
      _router = _buildRouter();
      _isBuilt = true;
      _launchInformation = _router!.routeInformationProvider.value;
      _router!.routerDelegate.addListener(_onRouteChanged);
      // Added before go_router's provider has a listener, and so before the
      // provider observes the binding: the first observer is asked first.
      _linkObserver = PlatformLinkObserver(_onPlatformLink);
      WidgetsBinding.instance.addObserver(_linkObserver!);
      if (browserBack != null) {
        _router!.routeInformationProvider.addListener(_onRouteInformation);
      }
    }
    return _router!;
  }

  /// Note where [link] is opened from, and open it here when it does not
  /// decode: go_router fails on its query, and any other observer of the
  /// binding decodes the whole address on its way there.
  Future<bool> _onPlatformLink(RouteInformation link) async {
    _linkedFrom = _topLocation();
    if (PageGoRoute.isDecodable(link.uri.toString())) return false;

    // Not heard by go_router yet: `MagicApplication` holds the link.
    if (browserBack == null && navigatorKey.currentContext == null) {
      return false;
    }

    return _router!.routeInformationProvider.didPushRouteInformation(
      RouteInformation(uri: PageGoRoute.withReadableQuery(link.uri)),
    );
  }

  /// [location] with a query go_router can decode.
  static String _withReadableQuery(String location) {
    final Uri uri = Uri.parse(location);
    final Uri readable = PageGoRoute.withReadableQuery(uri);

    return identical(readable, uri) ? location : readable.toString();
  }

  /// The initial route location, or null while nothing has chosen one.
  String? _initialLocation;

  /// What the provider of a freshly built router holds. Every navigation, and
  /// a route the platform pushes, replaces it.
  RouteInformation? _launchInformation;

  /// Open [location] first, unless something else already chose where the app
  /// starts: [setInitialLocation], a navigation since the build, or a link the
  /// platform reports. `MagicApplication.initialRoute` asks through this.
  @internal
  void applyInitialRoute(String location) {
    if (_initialLocation != null) return;
    if (!_isBuilt) {
      _initialLocation = location;
      return;
    }

    // `Magic.init` builds the router before the app can ask, so go there
    // instead. Unmounted, this is what the `Router` parses first.
    final RouteInformation current = _router!.routeInformationProvider.value;
    if (!identical(current, _launchInformation)) return;
    if (current.uri.toString() != '/') return;

    _router!.go(_withReadableQuery(location));
  }

  /// Set the initial route location.
  ///
  /// This must be called before the router is accessed (e.g. in main.dart).
  void setInitialLocation(String location) {
    if (_isBuilt) {
      debugPrint(
        'Warning: setInitialLocation called after router was built. '
        'It has no effect.',
      );
      return;
    }
    _initialLocation = location;
  }

  /// Every registered route whose middleware list names something the
  /// [Kernel] cannot resolve, checked once when the router builds.
  ///
  /// This is where an unresolvable alias actually reaches a developer.
  /// `Kernel.resolveAll` throws at navigation too, but that throw happens
  /// inside GoRouter's `redirect` callback, which routes it to `onException`:
  /// measured, the app renders nothing and the log says `Route not found`,
  /// naming the wrong problem. Here the throw escapes `Magic.init` and stops
  /// the app at bootstrap, before a build ships with an ungated route.
  ///
  /// [Kernel.unresolvable] constructs nothing, so this costs one map lookup
  /// per declared middleware and fires no factory.
  ///
  /// It walks [_allRoutes], not `_routes`. A route declared inside
  /// `MagicRoute.group(layout: ...)` is diverted into the layout's children by
  /// [startCollection] and never reaches `_routes`, while `_resolveRoute`
  /// still finds it at navigation: so checking `_routes` alone left every
  /// route under a tab or shell layout ungated, which is where a gated screen
  /// usually lives.
  ///
  /// The identity set keeps one route instance from being reported twice when
  /// it is reachable from two places, such as a list passed to two
  /// `MagicRoute.layout` calls. ([addLayout] takes a standalone layout's
  /// routes out of `_routes`, so that path no longer doubles them.)
  void _assertMiddlewareResolvable() {
    final problems = <String>[];
    final seen = <RouteDefinition>{};
    var offending = 0;

    for (final route in _allRoutes()) {
      if (!seen.add(route)) continue;

      final entries = Kernel.unresolvable(route.middlewares);
      if (entries.isEmpty) continue;

      // Counted per route rather than per problem: one route naming two
      // unregistered aliases is one route with two lines under it, and a
      // header saying "2 routes" over a single path is the same miscount the
      // identity set removes from the other direction.
      offending++;

      for (final entry in entries) {
        // `fullPath`, not `path`: a route inside `MagicRoute.group(prefix:)`
        // carries the bare `/users` in `path` while the app answers at
        // `/admin/users`. The error exists to be searched for, so it has to
        // name the address that exists.
        problems.add('${route.fullPath}: ${Kernel.unresolvableMessage(entry)}');
      }
    }

    if (problems.isEmpty) return;

    throw StateError(
      'Unresolvable route middleware on $offending '
      'route${offending == 1 ? '' : 's'}:\n  ${problems.join('\n  ')}',
    );
  }

  /// Every overlay's base names a registered page, checked when the router
  /// builds.
  ///
  /// A base that matches nothing would only surface on a cold entry, as a
  /// `Route not found` for the base rather than for the declaration that
  /// named it, so it stops the app at bootstrap instead. A base that is
  /// itself an overlay is refused too: the cold entry would chain to its base
  /// and drop the first sheet.
  void _assertOverlayBasesRegistered() {
    final problems = <String>[];

    for (final route in _allRoutes()) {
      final String? base = route.overlayBase;
      if (base == null) continue;

      final RouteDefinition? target = _findRoute(base);
      if (target == null) {
        problems.add('${route.fullPath}: base $base is not a registered route');
      } else if (target.isOverlay) {
        problems.add('${route.fullPath}: base $base is itself an overlay');
      }

      // A cold entry fills the base's parameters from the overlay's own
      // location, so the overlay has to carry every one of them.
      final Set<String> own = _parameterNames(route.fullPath).toSet();
      for (final name in _parameterNames(base)) {
        if (!own.contains(name)) {
          problems.add(
            '${route.fullPath}: base $base needs :$name, which the overlay '
            'path does not declare',
          );
        }
      }
    }

    if (problems.isEmpty) return;

    throw StateError(
      'Invalid overlay base:\n  ${problems.toSet().join('\n  ')}',
    );
  }

  /// Build the GoRouter from registered definitions.
  GoRouter _buildRouter() {
    _assertMiddlewareResolvable();
    _assertOverlayBasesRegistered();

    // A `.stacked()` route is PUSHED by `to()`, and go_router reports a push to
    // the engine under the address of the page beneath it unless this is on.
    // On the web that is the address bar: a detail screen kept the list's URL
    // and could not be copied, shared or reloaded. go_router discourages the
    // flag because a pushed page's URL is not always deep-linkable; here every
    // route is a full path the router matches on its own, stacked or not, so
    // the reported address always matches a route. It covers every push, not
    // only `to()` on a stacked route: `MagicRoute.push()`, `replace()` over a
    // pushed page and a raw go_router `push` report their own address too.
    // Global to go_router and read on every platform, but only the web shows
    // it, as the address; set where the one router is built.
    GoRouter.optionURLReflectsImperativeAPIs = true;

    // go_router reads the address the platform launched the app at by itself,
    // so one with a query it cannot decode has to be handed over instead.
    final String launched = WidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .defaultRouteName;
    final String readable = _withReadableQuery(launched);
    final bool isRepaired = readable != launched;

    final Listenable? authState = _authState = _resolveAuthRefreshListenable();
    _refreshSignal = authState == null ? null : _RefreshSignal(authState);

    return GoRouter(
      navigatorKey: navigatorKey,
      initialLocation: isRepaired
          ? readable
          : _withReadableQuery(_initialLocation ?? '/'),
      overridePlatformDefaultLocation: isRepaired,
      observers: _observers,
      routes: _buildRoutes(),
      redirect: _handleRedirect,
      refreshListenable: _refreshSignal,
      // GoRouter sends EVERY exception here, not only a missed match: a throw
      // from the `redirect` callback above lands in this callback too. Saying
      // `Route not found` for all of them named the wrong problem, and was
      // measured doing exactly that for an unresolvable middleware alias.
      //
      // A link into the app can carry a credential in its query (a password
      // reset, a one-time sign-in) and GoRouter's own messages repeat the
      // address, so both are logged up to their `?` or `#`.
      onException: (context, state, router) {
        _isNavigationFailed = true;
        _refusedInStack.clear();
        // What the failed pages answered says nothing about the stack that
        // stays, and a pop or a push applies that one next.
        _askedChanges = _shownChanges;

        // The page beneath a failed push or replace stays, and no refresh asks
        // it for a change that came on the way.
        if (browserBack != null &&
            _isAskingPushedPage() &&
            _refreshSignal?.isHeld == false &&
            _refreshSignal?.changes != _shownChanges) {
          scheduleMicrotask(_followAuthChange);
        }

        final error = state.error;
        final path = (_failedPage ?? state.uri).path;
        _failedPage = null;
        if (!_isOnEntryBeneathTop()) _disownUnreported();
        final reason = '$error'.replaceAll(RegExp(r'(?<=\S)[?#]\S+'), '');

        Log.warning(
          error == null
              ? 'Route not found: $path'
              : 'Route $path failed: $reason',
        );
      },
    );
  }

  /// Resolve the auth guard's state notifier as the router's refresh signal.
  ///
  /// GoRouter re-runs [_handleRedirect] whenever the returned [Listenable]
  /// notifies. The default guard's `stateNotifier` bumps on every login,
  /// logout, and session restore, so a passive 401 (expired or revoked token)
  /// that triggers a logout re-evaluates the redirect chain and ejects the
  /// user from a protected screen to the login route, with no explicit
  /// navigation call.
  ///
  /// This only adds a re-evaluation trigger: it does not force any redirect.
  /// The middleware chain still decides the target, returning `null` (allow)
  /// once the user is on the correct side, so a logged-out user resting on the
  /// login route does not loop.
  ///
  /// Resolution is defensive. The router may be built before auth is fully
  /// configured (no `auth` binding in the container, missing guard config), in
  /// which case reaching the notifier throws. We then return `null` (no refresh
  /// signal) rather than crashing router construction, mirroring the tolerance
  /// in [AuthServiceProvider.boot].
  Listenable? _resolveAuthRefreshListenable() {
    try {
      return Auth.stateNotifier;
    } catch (e, stackTrace) {
      // Use debugPrint, not the Log facade: this runs at router-build time,
      // which can precede the container binding of the log service (and of
      // auth itself). Resolving Log here would throw the very "service not
      // registered" error we are guarding against, mirroring the
      // container-free warning in [setInitialLocation]. The stack trace is
      // included: a misconfiguration here (missing guard, wrong binding order)
      // is otherwise hard to trace back to its origin from the message alone.
      debugPrint(
        'MagicRouter: auth state notifier unavailable; redirects will not '
        're-run on auth-state changes ($e).\n$stackTrace',
      );
      return null;
    }
  }

  /// Convert route definitions to GoRouter routes.
  List<RouteBase> _buildRoutes() {
    final goRoutes = <RouteBase>[];

    // Add standard routes
    for (final route in _routes) {
      if (!route.isNotFound) goRoutes.add(_buildGoRoute(route));
    }

    final RouteDefinition? notFound = _notFoundRoute;
    int? notFoundShell;

    // Add layouts (ShellRoutes) - each layout wraps its children
    final mergedLayouts = _mergeLayouts();
    for (final page in [
      ..._routes,
      for (final layout in mergedLayouts)
        if (layout.branches.isEmpty) ...layout.children,
    ]) {
      assert(
        page.declaredBranch == null || page.isOverlay,
        'MagicRouter: ${page.fullPath} names the branch '
        '${page.declaredBranch}, but is not in a layout with branches; '
        'register it in the group that declares them, or join its layoutId.',
      );
    }
    for (var slot = 0; slot < mergedLayouts.length; slot++) {
      final layout = mergedLayouts[slot];

      // An overlay declared in a layout group keeps the group's prefix and
      // middleware but is lifted out of the shell: it opens on the root
      // navigator, and go_router refuses a shell child that names the root
      // key. An overlay still in `_routes` was added above and is not added
      // twice.
      final pages = <RouteDefinition>[];
      for (final child in layout.children) {
        if (child.isNotFound) continue;
        if (!child.isOverlay) {
          pages.add(child);
        } else if (!_routes.contains(child)) {
          goRoutes.add(_buildGoRoute(child));
        }
      }

      // It takes every path, so it is the last page of its shell, and yields
      // to the routes after the shell below. A shell of its own would not do:
      // go_router merges a push into a shell only when it is the same route.
      if (notFound != null &&
          !notFound.isOverlay &&
          layout.children.contains(notFound)) {
        pages.add(notFound);
        notFoundShell = goRoutes.length;
      }
      if (pages.isEmpty) continue;

      if (layout.branches.isNotEmpty) {
        goRoutes.add(_buildBranchedShell(slot, layout, pages));
        continue;
      }

      goRoutes.add(
        LayoutShellRoute(
          isInStack: _holdsNavigator,
          clipBehavior: layout.clipBehavior,
          // The page is named here: with only a `builder` go_router picks a
          // `MaterialPage` or a `NoTransitionPage` by looking for a
          // `MaterialApp`, and go_router 18 recognises material_ui's alone.
          pageBuilder: (context, state, shellChild) => _buildShellPage(
            _drawnAgainOnRestore(() {
              final shell = layout.builder(shellChild);
              if (kDebugMode) _checkDuplicateShell(slot, layout.id, shell);

              return shell;
            }),
            state,
          ),
          routes: pages
              .map(
                (child) => _buildGoRoute(
                  child,
                  wrapPage: layout.wrapPage,
                  transparentPages: layout.transparentPages,
                ),
              )
              .toList(),
        ),
      );
    }

    if (notFoundShell != null) {
      (goRoutes[notFoundShell].routes.last as NotFoundGoRoute).yieldTo(
        goRoutes.sublist(notFoundShell + 1),
        navigatorKey,
      );
    } else if (notFound != null) {
      goRoutes.add(_buildGoRoute(notFound));
    }

    return goRoutes;
  }

  /// The layout [build] makes, made again when [_keepHeldStack] put a stack
  /// back.
  Widget _drawnAgainOnRestore(Widget Function() build) =>
      ListenableBuilder(listenable: _stackRestores, builder: (_, _) => build());

  /// The page a [shell] sits in on the root navigator.
  ///
  /// It opens the way the route that opens the layout declares, and as a
  /// [MaterialPage] when that route declares nothing: `defaultTransition` is
  /// for pages alone.
  Page<dynamic> _buildShellPage(Widget shell, GoRouterState state) {
    final RouteDefinition? first = _firstInLayout(state.pageKey);
    final _LayoutOpening opening = _openingOf(state.pageKey, first);
    final RouteDefinition? opener = opening.route;
    final String? name = state.name ?? state.path;
    final Map<String, String> arguments = {
      ...state.pathParameters,
      ...state.uri.queryParameters,
    };
    final Widget child = PageStateScope(
      key: opening.scope,
      state: state,
      child: shell,
    );

    // A `MaterialPage` cannot refuse the gesture; the platform's page, which
    // moves the same way, can.
    final RouteTransition? transition =
        opener?.declaredTransition ??
        (opener?.isSwipeBackAllowed == false ? RouteTransition.platform : null);
    if (transition == null) {
      return MaterialPage<void>(
        key: state.pageKey,
        name: name,
        arguments: arguments,
        restorationId: state.pageKey.value,
        child: child,
      );
    }

    return _pageOf(
      transition,
      key: state.pageKey,
      name: name,
      arguments: arguments,
      restorationId: state.pageKey.value,
      swipeBack: first?.isSwipeBackAllowed ?? true,
      motion: opener?.declaredGrowMotion ?? growMotion,
      ground: _pageGround,
      child: child,
    );
  }

  /// How the layout whose page is keyed [key] was opened: by [first], unless
  /// that page is open already.
  ///
  /// The page is built again on every navigation inside the layout, and the
  /// Navigator replaces one that changes its type, with every state in it. So
  /// the answer stays the same until the page is on its way out.
  _LayoutOpening _openingOf(LocalKey key, RouteDefinition? first) {
    _layoutOpenings.removeWhere(
      (LocalKey page, _LayoutOpening opening) =>
          page == key ? !opening.isOpen : _layoutInStack(page) == null,
    );

    return _layoutOpenings.putIfAbsent(key, () => _LayoutOpening(first));
  }

  /// The route of the first page in the layout whose page is keyed [key].
  ///
  /// Read from the stack: while the layout is built, [_currentRoute] is the
  /// page that was left, and the top route may be a sheet over the layout.
  RouteDefinition? _firstInLayout(LocalKey key) {
    final RouteMatchBase? first = _layoutInStack(key)?.matches.first;

    return first is RouteMatch ? _definitionOf(first.route) : null;
  }

  /// The layout in the stack whose page is keyed [key], or null.
  ShellRouteMatch? _layoutInStack(LocalKey key) => _router
      ?.routerDelegate
      .currentConfiguration
      .matches
      .whereType<ShellRouteMatch>()
      .where((ShellRouteMatch layout) => layout.pageKey == key)
      .firstOrNull;

  /// What an opaque page is painted on.
  static Color _pageGround(BuildContext context) =>
      Theme.of(context).scaffoldBackgroundColor;

  /// The shell of a [layout] that declares branches, around [pages].
  BranchedShellRoute _buildBranchedShell(
    int slot,
    LayoutDefinition layout,
    List<RouteDefinition> pages,
  ) {
    _hasBranches = true;

    return BranchedShellRoute.of(
      layout,
      definitions: pages,
      pages: [
        for (final page in pages)
          _buildGoRoute(
            page,
            wrapPage: layout.wrapPage,
            transparentPages: layout.transparentPages,
          ),
      ],
      pageBuilder: (context, state, navigationShell) {
        bool isInStack() => _router != null && _isInStack(state.pageKey);
        Widget buildLayout() {
          final shell = layout.builder(
            BranchPlace(
              stackChanges: Listenable.merge([_router?.routerDelegate]),
              isInStack: isInStack,
              isOnTop: () => _topRootPageKey == state.pageKey,
              child: BranchHost(
                key: (navigationShell.route as BranchedShellRoute).hostKey,
                shell: navigationShell,
                authState: () => _authState ??= _resolveAuthRefreshListenable(),
                isInStack: isInStack,
                onMounted: () => _forgetBranches(
                  navigationShell.route as BranchedShellRoute,
                ),
                onDropped: _forgetBranches,
              ),
            ),
          );
          if (kDebugMode) _checkDuplicateShell(slot, layout.id, shell);

          return shell;
        }

        return _buildShellPage(
          MagicShell(
            branch: navigationShell.currentIndex,
            onOpen: (index) => _chooseBranch(
              navigationShell.route as BranchedShellRoute,
              index,
            ),
            child: _drawnAgainOnRestore(buildLayout),
          ),
          state,
        );
      },
    );
  }

  /// Debug only: say so when two distinct shells build the same widget type.
  ///
  /// A host that gives two groups different (or no) `layoutId` while their
  /// layouts build the same widget gets two ShellRoutes, and every crossing
  /// between them tears the shell down and rebuilds it. Two different explicit
  /// ids are the documented way to keep two shells apart on purpose (an
  /// immersive route beside the app shell), so only a pair where one side has
  /// no id is reported. Recorded lazily at build, because a layout builder
  /// must not run at router build time, and reported once per type.
  /// `debugPrint`, not the Log facade, for the reason given in
  /// [_resolveAuthRefreshListenable].
  void _checkDuplicateShell(int slot, String? id, Widget shell) {
    final type = shell.runtimeType;
    final first = _shellSlotByWidgetType.putIfAbsent(
      type,
      () => (slot: slot, id: id),
    );
    if (first.slot == slot) return;
    if (first.id != null && id != null) return;
    if (!_reportedDuplicateShells.add(type)) return;

    debugPrint(
      'MagicRouter: two groups build $type as separate shells; give them the '
      'same layoutId to share one shell, or a unique id to keep them separate '
      'on purpose.',
    );
  }

  /// Merge layouts sharing the same [LayoutDefinition.id].
  ///
  /// Shells come out in first-registration order, anonymous ones where they
  /// were registered: go_router matches ShellRoutes top to bottom, so a named
  /// shell holding a catch-all must not jump ahead of a guest shell that was
  /// registered before it. A named group joins the slot of its id's first
  /// registration. Layouts without an ID remain separate ShellRoutes. When
  /// multiple layouts share an ID, children are concatenated in registration
  /// order and the first builder wins, with its clip. `transparentPages` is
  /// true when any of them sets it, so a group that declares nothing cannot
  /// undo another's opt-in.
  List<LayoutDefinition> _mergeLayouts() {
    final slots = <LayoutDefinition>[];
    final slotById = <String, int>{};

    for (final layout in _layouts) {
      final id = layout.id;
      if (id == null) {
        slots.add(layout);
        continue;
      }

      final slot = slotById[id];
      if (slot == null) {
        slotById[id] = slots.length;
        slots.add(layout);
        continue;
      }

      // One shell wraps its pages one way: a second wrapper would be dropped
      // without a word, and the pages of its group would not get it.
      assert(
        slots[slot].wrapPage == null ||
            layout.wrapPage == null ||
            identical(slots[slot].wrapPage, layout.wrapPage),
        'MagicRouter: two groups of layoutId "$id" declare different '
        'wrapPage functions; declare it on one group only.',
      );
      assert(
        slots[slot].branches.isEmpty ||
            layout.branches.isEmpty ||
            listEquals(slots[slot].branches, layout.branches),
        'MagicRouter: two groups of layoutId "$id" declare different '
        'branches; declare them on one group only.',
      );
      slots[slot] = LayoutDefinition(
        id: id,
        builder: slots[slot].builder,
        // A wrapper may come from any group of the id: a plugin registering
        // its pages into the app's shell declares none, and its pages still
        // live in that shell.
        wrapPage: slots[slot].wrapPage ?? layout.wrapPage,
        clipBehavior: slots[slot].clipBehavior,
        // Any group of the id may make the shell see-through, for the reason a
        // wrapper may come from any of them.
        transparentPages:
            slots[slot].transparentPages || layout.transparentPages,
        branches: slots[slot].branches.isEmpty
            ? layout.branches
            : slots[slot].branches,
        children: [...slots[slot].children, ...layout.children],
      );
    }

    return slots;
  }

  /// Merged layout definitions. Exposed for testing layout merging behavior.
  @visibleForTesting
  List<LayoutDefinition> get mergedLayouts => _mergeLayouts();

  /// Build a single GoRoute from a RouteDefinition.
  ///
  /// [wrapPage] is the wrapper of the layout the route lives in, applied
  /// inside the page so it rides the page's own transition. [transparentPages]
  /// is the same layout's flag for drawing the page with no ground of its own.
  GoRoute _buildGoRoute(
    RouteDefinition route, {
    LayoutPageWrapper? wrapPage,
    bool transparentPages = false,
  }) {
    final bool Function()? canDismiss = route.overlayCanDismiss;

    late final GoRoute goRoute;
    goRoute = (route.isNotFound ? NotFoundGoRoute.new : PageGoRoute.new)(
      path: route.fullPath,
      name: route.routeName,
      // An overlay belongs above every shell: inside a layout's navigator the
      // sheet and its scrim would cover only the content area.
      parentNavigatorKey: route.isOverlay ? navigatorKey : null,
      // go_router asks this before a pop it runs (a drag, a scrim tap, the
      // system back, `back()`) and before a new location replaces the page
      // (browser Back, a `to()` that replaces the stack). A push over the
      // sheet is not an exit and asks nothing. Only a guarded route takes
      // one: go_router then answers every pop of the page false and finishes
      // it in a microtask, which a `popUntil` over the page cannot get past.
      onExit: canDismiss == null
          ? null
          : (context, state) => _allowExit(state.pageKey, canDismiss),
      pageBuilder: (context, state) {
        // Store current state and route for Request.route() access.
        //
        // Skipped for a page under an open overlay. The root navigator builds
        // the sheet first and a layout's nested navigator builds the page
        // beneath it after, so the page would otherwise overwrite the sheet:
        // `currentPath` and the same-path check in `to()` would answer for
        // the page, and a second `to()` would stack a second sheet. The same
        // goes for a page under an open branch, which mounts again with the
        // stack of its tab, while [_followBranches] recorded the page on top.
        // Any other page pushed over a shell keeps the documented last-built
        // answer.
        if (route.isOverlay ||
            !(_isOverlayOnTop() || _isUnderOpenBranch(state.pageKey))) {
          _currentState = state;
          _currentRoute = route;
        }

        // Wrap widget with middleware guard. go_router keys the page by its
        // route, so `/items/1` to `/items/2` would update the same element and
        // keep the page's state, and a view that loads on mount would go on
        // showing item 1. Keying the guard by the matched location (path
        // parameters included, query excluded) mounts the page again.
        final widget = _MiddlewareGuard(
          key: ValueKey<String>(state.matchedLocation),
          route: route,
          pathParameters: state.pathParameters,
          pageKey: state.pageKey,
        );
        return _buildPage(
          PageStateScope(
            state: state,
            child: wrapPage == null ? widget : wrapPage(widget, state),
          ),
          route,
          state,
          transparentPages: transparentPages,
        );
      },
    );
    if (route.isOverlay) _overlayGoRoutes.add(goRoute);
    if (canDismiss != null) _exitGuards[goRoute] = canDismiss;

    return goRoute;
  }

  /// The location of the top page in the delegate's stack, or null before the
  /// router is built and before anything is mounted.
  ///
  /// A pushed page's location lives on its [ImperativeRouteMatch]; the list's
  /// own `uri` stays the one the stack was built from.
  String? _topLocation() {
    final RouteMatchList? stack = _router?.routerDelegate.currentConfiguration;
    final RouteMatch? top = stack?.lastOrNull;
    if (stack == null || top == null) return null;
    if (top is ImperativeRouteMatch) return top.matches.uri.toString();

    return stack.uri.toString();
  }

  /// Whether the top of the page stack the router is building is an overlay.
  bool _isOverlayOnTop() {
    final RouteMatch? top =
        _router?.routerDelegate.currentConfiguration.lastOrNull;

    return top != null && _overlayGoRoutes.contains(top.route);
  }

  /// Whether the page keyed [key] lies beneath the one the open branch shows.
  bool _isUnderOpenBranch(LocalKey key) =>
      _shownBranch != null &&
      _router!.routerDelegate.currentConfiguration.last.pageKey != key;

  /// Build the page with appropriate transition.
  ///
  /// [transparentPages] leaves the page with no ground of its own, for a
  /// layout that paints a backdrop behind its pages.
  Page<dynamic> _buildPage(
    Widget child,
    RouteDefinition route,
    GoRouterState state, {
    bool transparentPages = false,
  }) {
    // The name a NavigatorObserver will read off this page.
    //
    // `GoRoute.name` names the ROUTE and never reaches `RouteSettings`, so
    // without this every observer sees null and cannot tell one screen from
    // another. That silently disables anything screen-aware: analytics,
    // breadcrumb trails, and Sentry's web release health, which starts a
    // session only when it sees this value change and otherwise reports zero
    // sessions forever with nothing in any log to explain it.
    //
    // Falls back to the path because `.name()` is optional and most routes
    // skip it, so keying only on `routeName` would leave the common case as
    // broken as before. The path is always present and already unique.
    final pageName = route.routeName ?? route.fullPath;

    // An overlay is a frame over the page below, so it takes neither the
    // opaque background nor a page transition.
    if (route.isOverlay) {
      return MagicOverlayPage<dynamic>(
        key: state.pageKey,
        name: pageName,
        presentation: overlayPresentation,
        canDismiss: route.overlayCanDismiss,
        closesThroughBrowser: browserBack == null
            ? null
            : () => _ownsCurrentEntry(state.pageKey),
        stepBrowserBack: _stepBrowserBack,
        child: child,
      );
    }

    // An opaque background, so a page under a transition does not show through
    // the page on top of it.
    //
    // This used to be `Material(type: MaterialType.canvas)`, which paints
    // `Theme.canvasColor` (material_ui `material.dart:455`), and `wind_kit` sets
    // that to `Colors.transparent` on purpose (`wind_theme_data.dart:604`) so
    // a Material surface never paints over a Wind `bg-*` className. Every page
    // in every wind app was therefore transparent, and the comment on this line
    // claimed the opposite for as long as it has existed.
    //
    // Nothing showed it until routes started stacking. `to()` calls `go()`,
    // which replaces the whole page list, so there was never a second page
    // underneath to show through. A `.stacked()` route puts one there, and the
    // outgoing page is then visible THROUGH the incoming one for the length of
    // the push: on iOS it sits at the Cupertino parallax offset with the new
    // page drawn over it, and only disappears when the animation ends and the
    // Navigator offstages the route below an opaque one.
    //
    // `scaffoldBackgroundColor` rather than `canvasColor`, because it is what
    // wind fills from its `background` color and is opaque. An explicit color
    // also stops `MaterialType.canvas` reading the theme at all. A host that
    // makes this color transparent is saying its pages are transparent, which
    // is a choice rather than an accident.
    //
    // Read through a `Builder` so the theme comes from inside `MaterialApp`.
    // The `pageBuilder` context go_router hands us sits above the app's own
    // `Theme`, and reading there would find the default rather than the host's.
    //
    // A page of a layout declared `transparentPages` gets a transparent
    // `Material` instead. The layout paints a backdrop the page is drawn over,
    // and an opaque ground would cover it. The `Material` itself stays, since
    // a page's `InkWell` or `ListTile` throws without a `Material` ancestor
    // and it supplies the default text style; only the paint goes. The cost is
    // the one this ground exists to prevent: during an animated push inside
    // the layout the outgoing page shows through the incoming one. `to()`
    // never has that second page, and the Navigator offstages it once the
    // push ends because the route stays opaque.
    final Widget opaqueChild = transparentPages
        ? Material(type: MaterialType.transparency, child: child)
        : Builder(
            builder: (context) =>
                Material(color: _pageGround(context), child: child),
          );

    // Null means the route named nothing, which is the only case the default
    // covers. A route that explicitly asks for `none` is opting OUT of an
    // app-wide default rather than failing to have an opinion, and a sentinel
    // value cannot tell those two apart.
    return _pageOf(
      route.declaredTransition ?? defaultTransition,
      key: state.pageKey,
      name: pageName,
      swipeBack: route.isSwipeBackAllowed ?? true,
      motion: route.declaredGrowMotion ?? growMotion,
      ground: transparentPages ? null : _pageGround,
      child: opaqueChild,
    );
  }

  /// The page that opens [child] with [transition].
  ///
  /// [swipeBack] means something for `platform` and `grow` alone, the only ones
  /// that install a gesture; [motion] and [ground] for `grow`.
  Page<dynamic> _pageOf(
    RouteTransition transition, {
    required LocalKey key,
    required String? name,
    Object? arguments,
    String? restorationId,
    required bool swipeBack,
    required GrowMotion motion,
    required Color? Function(BuildContext context)? ground,
    required Widget child,
  }) {
    switch (transition) {
      case RouteTransition.platform:
        return MagicPlatformPage<dynamic>(
          key: key,
          name: name,
          arguments: arguments,
          restorationId: restorationId,
          swipeBack: swipeBack,
          child: child,
        );

      case RouteTransition.grow:
        return MagicGrowPage<dynamic>(
          key: key,
          name: name,
          arguments: arguments,
          restorationId: restorationId,
          swipeBack: swipeBack,
          motion: motion,
          ground: ground,
          child: child,
        );

      case RouteTransition.fade:
        return CustomTransitionPage(
          key: key,
          name: name,
          arguments: arguments,
          restorationId: restorationId,
          child: child,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        );

      case RouteTransition.slideRight:
        return CustomTransitionPage(
          key: key,
          name: name,
          arguments: arguments,
          restorationId: restorationId,
          child: child,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            // Incoming page slides from right
            final slideIn =
                Tween<Offset>(
                  begin: const Offset(1, 0),
                  end: Offset.zero,
                ).animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                );

            // Outgoing page slides to left
            final slideOut =
                Tween<Offset>(
                  begin: Offset.zero,
                  end: const Offset(-0.3, 0),
                ).animate(
                  CurvedAnimation(
                    parent: secondaryAnimation,
                    curve: Curves.easeOutCubic,
                  ),
                );

            return SlideTransition(
              position: slideOut,
              child: SlideTransition(position: slideIn, child: child),
            );
          },
        );

      case RouteTransition.slideUp:
        return CustomTransitionPage(
          key: key,
          name: name,
          arguments: arguments,
          restorationId: restorationId,
          child: child,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(0, 1),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeOutCubic,
                    ),
                  ),
              child: child,
            );
          },
        );

      case RouteTransition.scale:
        return CustomTransitionPage(
          key: key,
          name: name,
          arguments: arguments,
          restorationId: restorationId,
          child: child,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            );
          },
        );

      case RouteTransition.none:
        // No animation - instant page switch
        return NoTransitionPage(
          key: key,
          name: name,
          arguments: arguments,
          restorationId: restorationId,
          child: child,
        );
    }
  }

  /// Handle global redirects (sync only).
  ///
  /// Runs before any page builds. Redirect-style guards drive it: every
  /// global + route middleware's [MagicMiddleware.redirectTargetFor] is
  /// evaluated with the full URI and the matched location (which the default
  /// hands to [MagicMiddleware.redirectTarget]), and the first non-null
  /// target that differs from the matched location wins.
  /// Resolving redirects here (pre-build) instead of imperatively from a
  /// guard widget keeps the destination view mounting exactly once.
  String? _handleRedirect(BuildContext context, GoRouterState state) {
    // The not-found page takes every path but the ones go_router cannot carry,
    // and an address that starts with `//` would name a host in the browser.
    if (_notFoundRoute != null &&
        (state.error != null || NotFoundGoRoute.namesHost(state.uri))) {
      return NotFoundGoRoute.carriable(state.uri).toString();
    }

    final int changes = _isAskingPushedPage()
        ? _shownChanges
        : _refreshSignal?.changes ?? 0;
    _askedChanges = changes;

    // Evaluate redirect-style guards synchronously, pre-build.
    final location = state.matchedLocation;
    final route = _resolveRoute(state);
    final List<RouteMatchList>? pushed = _pushedInBrowserEntry(state.uri);
    final String? target;
    bool isAnswered = false;
    try {
      target = pushed == null
          ? _redirectFor(route, state.uri, location)
          : _redirectForRestored(route, state, pushed);
      isAnswered = true;
    } finally {
      // The page on screen stays when the guard throws or redirects to no page,
      // while a refresh for a changed auth state asks the entry that failed, so
      // that page is asked here. After a throw it is asked for any change it has
      // not seen, after an answer only for a change the guard made. A push says
      // nothing about the page at the base, and `onException` follows a failed
      // one.
      if (pushed == null &&
          browserBack != null &&
          _refreshSignal?.isHeld == false &&
          _refreshSignal?.changes != (isAnswered ? changes : _shownChanges) &&
          !_isAskingPushedPage()) {
        scheduleMicrotask(_followAuthChange);
      }
    }

    // A guard that changes the auth state has the router refreshed, and other
    // pages asked, before go_router applies this answer from before it.
    if (pushed == null) _askedChanges = changes;
    if (target != null) {
      if (pushed == null) _forgetRefusedByBrowser(state.uri);
      return target;
    }

    // go_router does not notify of a stack it lets through unchanged.
    if (_shownChanges != _askedChanges &&
        pushed == null &&
        state.uri == _router?.routerDelegate.currentConfiguration.uri &&
        _isReportedStack()) {
      _shownChanges = _askedChanges;
    }

    // Asked again on an auth change, while the page is already showing.
    if (route != null &&
        route.isNotFound &&
        state.uri.toString() != _topLocation()) {
      Log.warning('Route not found: $location');
    }

    // After the guards, so a guard that sends the reader elsewhere wins
    // over building a base they may not see either.
    final String? base = route?.overlayBase;
    if (base != null && _isReplacingNavigation()) {
      return _deferOverlay(
        _fillPattern(base, state.pathParameters),
        state.uri.toString(),
      );
    }

    return null;
  }

  /// Where the first middleware that redirects [route] at [uri] sends the
  /// reader, or null when every one lets it through.
  ///
  /// An answer [_branchedMatchOf], [_firstRefused] or [_redirectForRestored]
  /// already got in the same navigation is used once instead of asking again.
  String? _redirectFor(RouteDefinition? route, Uri uri, String location) {
    final Map<String, String?>? asked = _askedRedirects;
    final String key = uri.toString();
    if (asked != null && asked.containsKey(key)) return asked.remove(key);

    final middlewares = <MagicMiddleware>[
      ...Kernel.globalMiddleware,
      if (route != null) ...Kernel.resolveAll(route.middlewares),
    ];
    for (final middleware in middlewares) {
      String? target;
      try {
        target = middleware.redirectTargetFor(uri, location);
      } on FormatException {
        // `Uri.pathSegments` throws on a path that does not decode. The guard
        // is asked again with one that does, never skipped: the not-found page
        // may sit in a layout it protects. A second throw has another cause.
        if (PageGoRoute.isDecodable(uri.path)) rethrow;
        Log.warning(
          '${middleware.runtimeType} cannot decode the path ${uri.path}',
        );
        target = middleware.redirectTargetFor(
          uri.replace(path: PageGoRoute.readable(uri.path)),
          location,
        );
      }
      if (target != null && target != location) {
        return _withReadableQuery(target);
      }
    }

    return null;
  }

  /// The pages pushed over the one at [base] in the entry the browser's Back or
  /// Forward is restoring, bottom first; null when [base] is asked for by
  /// anything else, a refresh of the stack already showing included.
  ///
  /// go_router asks its redirect about the base of a restored stack only, and
  /// does not export the codec of the entry. The keys read here are its own
  /// (`RouteMatchListCodec`); go_router decodes the same map before it asks.
  List<RouteMatchList>? _pushedInBrowserEntry(Uri base) {
    final GoRouter? router = _router;
    final RouteInformation? entry = router?.routeInformationProvider.value;
    final Object? state = entry?.state;
    if (router == null || state is! Map<Object?, Object?>) return null;
    if (identical(entry, _refusedEntry) || _isReportedStack()) return null;

    Uri uriOf(Map<Object?, Object?> page) =>
        RouteConfiguration.normalizeUri(Uri.parse(page['location']! as String));
    if (uriOf(state) != base) return null;

    final pushed = state['imperativeMatches'] as List<Object?>? ?? const [];

    return [
      for (final page in pushed.whereType<Map<Object?, Object?>>())
        router.configuration.findMatch(uriOf(page)),
    ];
  }

  /// [_redirectFor] for every page of a stack the browser restores: the one at
  /// its base, which [state] describes, and those [pushed] over it.
  ///
  /// Asked before go_router applies the stack, so a refused page never builds.
  /// A redirect is followed as one of the base is. A guard that throws fails
  /// the whole navigation: the stack on screen was never left, and it is
  /// reported to the browser again. While a guard keeps changing the auth
  /// state, the pages are asked [_maxRestorePasses] times at most.
  /// [_followAuthChange] picks up a change no answer took into account.
  String? _redirectForRestored(
    RouteDefinition? base,
    GoRouterState state,
    List<RouteMatchList> pushed,
  ) {
    final Map<String, String?> asked = {};
    final Listenable? authState = _authState;
    final int changesBefore = _askedChanges;
    RouteMatchList? above;
    bool isStale = false;
    bool isHandedOver = false;
    void expire() {
      isStale = true;
      asked.clear();
    }

    authState?.addListener(expire);
    _refreshSignal?.isHeld = true;
    try {
      // 1. An answer given for one person does not hold for the next: a guard
      //    that ends the session has the pages before it asked again. That
      //    stands in for go_router's refresh, which would start this over from
      //    within itself. The last pass asks every page, and its answer counts.
      String? target;
      for (int pass = 1; pass <= _maxRestorePasses; pass++) {
        isStale = false;
        asked.clear();
        _askedChanges = _refreshSignal?.changes ?? 0;
        above = null;
        target = _redirectFor(base, state.uri, state.matchedLocation);
        asked[state.uri.toString()] = target;
        for (final RouteMatchList match in pushed) {
          if (target != null) break;
          if (isStale && pass < _maxRestorePasses) break;
          if (match.isError) continue;

          above = match;
          target = _redirectFor(
            _definitionOf(match.last.route),
            match.uri,
            match.last.matchedLocation,
          );
          asked[match.uri.toString()] = target;
        }
        if (target != null || !isStale) break;
      }
      if (target == null) return null;

      _forgetRefusedByBrowser(above?.uri ?? state.uri);
      if (above == null) return target;

      // go_router takes a redirect to the base for none and does not ask it
      // again, so an answer from before the change is replaced here.
      if (isStale && target == state.uri.toString()) {
        above = null;
        _askedChanges = _refreshSignal?.changes ?? 0;
        target = _redirectFor(base, state.uri, state.matchedLocation) ?? target;
      }

      // 2. go_router restores the whole stack when the redirect ends at its
      //    base, which [_dropRefusedPages] undoes, and asks a page of the
      //    stack the redirect leads to, which has answered already, unless
      //    the auth state changed or still changes on the way.
      if (isStale) asked.clear();
      _refusedEntry = _router!.routeInformationProvider.value;
      _askedRedirects = asked;
      isHandedOver = true;
      scheduleMicrotask(() {
        _refusedEntry = null;
        _askedRedirects = null;
        authState?.removeListener(expire);
      });

      return target;
    } catch (_) {
      _failedPage = above?.uri;
      _forgetRefusedByBrowser(above?.uri ?? state.uri);
      rethrow;
    } finally {
      _refreshSignal?.isHeld = false;
      if (!isHandedOver) authState?.removeListener(expire);

      // 3. Only once go_router is done is it known which stack is on screen:
      //    it asks the target of a redirect after this. Off the web a stack is
      //    restored by a refresh alone, which asks the base on screen itself.
      if (browserBack != null || _refreshSignal?.changes != changesBefore) {
        scheduleMicrotask(_followAuthChange);
      }
    }
  }

  /// How often the pages of one stack are asked while their guards keep
  /// changing the auth state.
  static const int _maxRestorePasses = 5;

  /// Ask the stack on screen again when the auth state changed after it was
  /// let through and no refresh reached it: the change was held back, or it
  /// refreshed the browser entry that failed instead.
  ///
  /// Held while it asks, so a guard that changes the auth state on every call
  /// is asked [_maxRestorePasses] times rather than from within itself.
  void _followAuthChange() {
    final GoRouter? router = _router;
    final _RefreshSignal? signal = _refreshSignal;
    if (router == null || signal == null) return;

    for (int pass = 1; pass <= _maxRestorePasses; pass++) {
      final RouteMatchList stack = router.routerDelegate.currentConfiguration;
      if (stack.isEmpty || signal.changes == _shownChanges) return;

      // A page that throws was asked too, and stays.
      _shownChanges = signal.changes;
      signal.isHeld = true;
      try {
        // A restore of a stack the browser holds would add an entry for it.
        if (_isReportedStack()) {
          router.refresh();
        } else {
          router.restore(stack);
        }
      } finally {
        signal.isHeld = false;
      }
    }
  }

  /// Take the pushed pages out of the stack the delegate just took, when the
  /// redirect of one of them ended at the page at its base.
  ///
  /// Runs in the first listener of the delegate, so no other sees them.
  void _dropRefusedPages() {
    final GoRouter router = _router!;
    final RouteInformation entry = router.routeInformationProvider.value;
    if (!identical(entry, _refusedEntry)) return;

    final RouteMatchList stack = router.routerDelegate.currentConfiguration;
    router.routerDelegate.currentConfiguration = router.configuration.findMatch(
      stack.uri,
      extra: stack.extra,
    );
  }

  /// Whether the location being parsed replaces the whole page list.
  ///
  /// A `go()`, the initial location, a URL the platform reports without
  /// state (a reload, a typed address, a deep link) are all a `go`. A push,
  /// a replace, and browser Back or Forward, which come back as a `restore`
  /// of a stack the router already reported, are not. go_router hands the
  /// redirect no navigation type, but the provider's value is the very
  /// information the `Router` widget is parsing.
  bool _isReplacingNavigation() {
    final Object? info = _router?.routeInformationProvider.value.state;

    return info is RouteInformationState && info.type == NavigatingType.go;
  }

  /// Whether the location being parsed goes on top of the stack on screen: a
  /// push or a replace, which leaves the page at the base unasked. A replace of
  /// the only page counts too, and at most has that page asked once more.
  bool _isAskingPushedPage() {
    final Object? info = _router?.routeInformationProvider.value.state;

    return info is RouteInformationState &&
        info.type != NavigatingType.go &&
        info.type != NavigatingType.restore;
  }

  /// Land a cold overlay entry on [base] and push [overlay] once it builds.
  ///
  /// go_router turns one location into one page unless the path nests, and
  /// an overlay's path need not extend its base's. So the replacing
  /// navigation is redirected to [base] and the overlay is pushed in the
  /// frame after, which is the stack a `to()` from the base would have
  /// built: closing the sheet leaves a real page underneath.
  String _deferOverlay(String base, String overlay) {
    final bool scheduled = _pendingOverlay != null;
    _pendingOverlay = overlay;
    // Compared with a `matchedLocation`, which carries no trailing slash.
    _pendingBase = _bareLocation(base);

    if (!scheduled) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _pushPendingOverlay(),
      );
    }

    return base;
  }

  /// Push the overlay [_deferOverlay] held back, once the navigation landed
  /// on its base.
  ///
  /// Anywhere else it is dropped: a guard on the base sent the reader to
  /// another page, or an open sheet refused to exit and the redirect to the
  /// base never applied. Pushing there would put the sheet over the wrong
  /// page, or stack a second sheet on the first.
  ///
  /// On the web it first waits, up to [_maxReportWaitFrames] frames, for the
  /// base to be reported to the browser. The `Router` reports in a post-frame
  /// callback registered after this one, and go_router's provider replaces
  /// the current entry on its first report. Pushing before it would make the
  /// sheet that first report, the only entry, and the first browser Back
  /// would leave the app instead of closing the sheet.
  void _pushPendingOverlay([int framesWaited = 0]) {
    final String? overlay = _pendingOverlay;
    final String? base = _pendingBase;
    if (overlay == null || _router == null) return;

    if (browserBack != null &&
        !_isReportedStack() &&
        framesWaited < _maxReportWaitFrames) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _pushPendingOverlay(framesWaited + 1),
      );
      WidgetsBinding.instance.scheduleFrame();
      return;
    }

    _pendingOverlay = null;
    _pendingBase = null;

    final RouteMatch? top =
        _router!.routerDelegate.currentConfiguration.lastOrNull;
    if (top == null || top.matchedLocation != base) return;

    _pushRecordingEntry(overlay);
  }

  /// How long a cold overlay entry waits for its base to reach the browser.
  ///
  /// The report lands in the first frame after the base builds; the bound
  /// only keeps a report that never comes from holding the sheet back.
  static const int _maxReportWaitFrames = 5;

  /// Whether the browser's current entry holds exactly the stack the router
  /// holds now.
  ///
  /// go_router's provider takes the information the router reported, or the
  /// one the browser restored, as its value; a navigation not reported yet
  /// carries a [RouteInformationState] instead. The entry's state is the
  /// encoded stack, page keys included, so two entries for the same address
  /// (a push of the location already shown) are told apart. The address is not
  /// compared: a browser may hand it back written differently, with a quote
  /// encoded, and the state names every location anyway.
  bool _isReportedStack() =>
      _isInCurrentEntry(_router!.routerDelegate.currentConfiguration);

  /// Whether the browser's current entry holds exactly [stack].
  bool _isInCurrentEntry(RouteMatchList stack) =>
      !_isNavigationUnreported &&
      _isInEntry(stack, _router!.routeInformationProvider.value);

  /// Whether [entry], one the browser holds, is exactly [stack].
  bool _isInEntry(RouteMatchList stack, RouteInformation entry) {
    final RouteInformation? encoded = _router!.routeInformationParser
        .restoreRouteInformation(stack);

    return encoded != null &&
        jsonEncode(encoded.state) == jsonEncode(entry.state);
  }

  /// Whether a navigation was applied that the `Router` has not reported yet,
  /// as it does at the end of the frame that builds it.
  bool get _isNavigationUnreported =>
      _router!.routeInformationProvider.value.state is RouteInformationState;

  /// The entry the browser is still on while navigations of this router wait
  /// to be reported, or null when there is none or another one came between.
  RouteInformation? get _entryBeforeReport {
    final RouteInformation value = _router!.routeInformationProvider.value;
    if (!_isNavigationUnreported || !identical(value, _pendingEntry)) {
      return null;
    }

    return _trail.lastOrNull?.info;
  }

  /// Whether the browser's current entry holds the stack beneath the pushed
  /// page on top.
  ///
  /// When a guard stops a move there, the stack on screen is reported right
  /// after that entry, so the page on top still owns the one it gets.
  bool _isOnEntryBeneathTop() {
    final RouteMatchList stack = _router!.routerDelegate.currentConfiguration;
    final RouteMatch? top = stack.lastOrNull;

    return top is ImperativeRouteMatch && _isInCurrentEntry(stack.remove(top));
  }

  /// Run [navigate] and note in [_trail] the browser entry it is reported as.
  ///
  /// [record] is the location a `go()` left in [_history]; it is kept only
  /// when the entry being left shows that location. [overwrites] is for a
  /// navigation reported over the current entry instead of after it.
  ///
  /// Nothing is noted when the browser's current entry is not the stack being
  /// left (two navigations in one frame share one report), or when anything
  /// else moves the router or the browser before the report. [_trail] then
  /// still ends at the entry the browser is on, for [_entryBeforeReport].
  void _navigateOnTrail(
    VoidCallback navigate, {
    String? record,
    bool overwrites = false,
  }) {
    if (browserBack == null) {
      navigate();
      return;
    }

    // 1. Start over when the browser is on an entry the trail does not end at,
    //    or may be: a navigation that did not come through here left it.
    final RouteInformation from = _router!.routeInformationProvider.value;
    if (_isNavigationUnreported) {
      if (!identical(from, _pendingEntry)) _trail.clear();
    } else if (!identical(_trail.lastOrNull?.info, from)) {
      _trail
        ..clear()
        ..add((info: from, record: null));
    }
    final bool isLeavingEntry = _isReportedStack();

    // 2. go_router applies the navigation here and the `Router` registers its
    //    report for the end of the frame, so the callback below runs after it.
    navigate();
    final RouteInformation pending = _router!.routeInformationProvider.value;
    _pendingEntry = pending;
    if (!isLeavingEntry) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_router == null || !identical(_pendingEntry, pending)) return;
      _pendingEntry = null;
      if (!_isReportedStack()) return;

      final String? kept = overwrites
          ? _trail.removeLast().record
          : (from.uri.toString() == record ? record : null);
      _trail.add((info: _router!.routeInformationProvider.value, record: kept));
      if (_trail.length > _maxOwnEntries) _trail.removeAt(0);
    });
  }

  /// Whether the entry before the browser's current one is the page the last
  /// [_history] record names, so leaving [top] can step back to it.
  ///
  /// Never for a page with an exit guard: the `go()` asks it once, before
  /// anything moves, while a step would ask when the browser has moved.
  bool _canStepToRecord(RouteMatch? top) {
    if (browserBack == null || _trail.length < 2) return false;
    if (top == null || _exitGuards.containsKey(top.route)) return false;

    return _trail.last.record == _history.last &&
        identical(_trail.last.info, _router!.routeInformationProvider.value) &&
        _isReportedStack();
  }

  /// Follow the step back the browser just answered: drop the entries it went
  /// over from [_trail], with the history records they consumed.
  ///
  /// An answer that is not the entry expected there (a navigation overtook
  /// the step) leaves the history alone. The address is not compared: the
  /// state names every location in the stack, and a browser may hand the
  /// address back without its fragment or with a quote encoded.
  ///
  /// go_router asks the guards only after this, so [_takeBackFailedStep] undoes
  /// it when one of them throws.
  void _landStep() {
    final RouteInformation landed = _router!.routeInformationProvider.value;
    final int index = _trail.length - 1 - _stepCount;
    if (index < 0 ||
        !identical(_trail.last.info, _stepFrom) ||
        landed.state is RouteInformationState ||
        jsonEncode(landed.state) != jsonEncode(_trail[index].info.state)) {
      return;
    }

    _landedStep = (
      entry: landed,
      history: List.of(_history),
      record: _trail.last.record,
    );
    _isNavigationFailed = false;
    scheduleMicrotask(_takeBackFailedStep);

    for (final entry in _trail.sublist(index + 1).reversed) {
      if (_history.isNotEmpty && _history.last == entry.record) {
        _history.removeLast();
      }
    }
    final String? record = _trail[index].record;
    _trail
      ..removeRange(index, _trail.length)
      ..add((info: landed, record: record));
  }

  /// Put back what [_landStep] took from the history when a guard that threw
  /// stopped the step, so the next [back] takes it again.
  ///
  /// The stack that stayed is reported as a new entry after the one the browser
  /// landed on, in place of those stepped over: [_trail] gets that one, with
  /// the record its page was opened with.
  void _takeBackFailedStep() {
    final step = _landedStep;
    _landedStep = null;
    if (step == null || !_isNavigationFailed) return;

    final GoRouteInformationProvider? provider =
        _router?.routeInformationProvider;
    if (!identical(provider?.value, step.entry)) return;

    _history
      ..clear()
      ..addAll(step.history);

    // The `Router` may register its report after this, so the entry is read
    // once every callback of the frame has run.
    _pendingEntry = step.entry;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => scheduleMicrotask(() {
        if (_router == null || !identical(_pendingEntry, step.entry)) return;
        _pendingEntry = null;

        final RouteInformation reported = provider!.value;
        if (identical(reported, step.entry) || !_isReportedStack()) return;

        _trail.add((info: reported, record: step.record));
      }),
    );
  }

  /// Push [location], noting it on the web when it gets an entry of its own.
  ///
  /// It does when the browser's current entry holds the stack underneath:
  /// the router then reports the push as a new entry right after it, so
  /// stepping back from it lands on the page underneath. A push that finds
  /// the previous one not reported yet shares one entry with it, so the
  /// previous one loses its claim too.
  void _pushRecordingEntry(String location) {
    final bool ownEntry = browserBack != null && _isReportedStack();
    if (!ownEntry && _lastOwnedPush != null) {
      _ownEntries.remove(_lastOwnedPush);
      _lastOwnedPush = null;
    }

    _navigateOnTrail(() => _router!.push(location));
    if (!ownEntry) return;

    final RouteMatch? top =
        _router!.routerDelegate.currentConfiguration.lastOrNull;
    if (top is! ImperativeRouteMatch) return;

    _ownEntries.add(top.pageKey);
    _lastOwnedPush = top.pageKey;
    while (_ownEntries.length > _maxOwnEntries) {
      _ownEntries.remove(_ownEntries.first);
    }
  }

  /// The guarded route's `onExit` answer.
  ///
  /// A page already granted its exit in this event, or already gone from the
  /// stack, is refused: go_router would otherwise complete it twice.
  bool _allowExit(LocalKey key, bool Function() canDismiss) {
    // Marked before the guard is asked: one that throws keeps its page too.
    final bool wasRefused = _isNavigationRefused;
    _isNavigationRefused = true;
    if (_grantedExits.contains(key) || !_isInStack(key)) return false;
    if (!canDismiss()) {
      _linkedFrom = null;
      return false;
    }

    _isNavigationRefused = wasRefused;
    _grantedExits.add(key);
    Timer.run(() => _grantedExits.remove(key));

    return true;
  }

  /// Whether a page with [key] is in the stack the router holds.
  bool _isInStack(LocalKey key) {
    return _containsPage(
      _router!.routerDelegate.currentConfiguration.matches,
      key,
    );
  }

  /// Whether [matches], or a shell or push nested in them, holds [key].
  static bool _containsPage(List<RouteMatchBase> matches, LocalKey key) {
    for (final RouteMatchBase match in matches) {
      if (match.pageKey == key) return true;
      if (match is ShellRouteMatch && _containsPage(match.matches, key)) {
        return true;
      }
      if (match is ImperativeRouteMatch &&
          _containsPage(match.matches.matches, key)) {
        return true;
      }
    }

    return false;
  }

  /// Whether the stack the router holds has a shell with [navigator].
  bool _holdsNavigator(GlobalKey<NavigatorState> navigator) {
    final RouteMatchList? stack = _router?.routerDelegate.currentConfiguration;

    return stack != null && _hasNavigator(stack.matches, navigator);
  }

  /// Whether [matches], or a push nested in them, holds a shell with
  /// [navigator].
  static bool _hasNavigator(
    List<RouteMatchBase> matches,
    GlobalKey<NavigatorState> navigator,
  ) {
    return matches.any(
      (RouteMatchBase match) => switch (match) {
        ShellRouteMatch() =>
          match.navigatorKey == navigator ||
              _hasNavigator(match.matches, navigator),
        ImperativeRouteMatch() => _hasNavigator(
          match.matches.matches,
          navigator,
        ),
        _ => false,
      },
    );
  }

  /// Whether closing the top page, keyed [key], should step the browser back.
  ///
  /// True on the web for a page [_pushRecordingEntry] saw get an entry of its
  /// own, while the browser's current entry is still exactly that one and no
  /// step back is already under way. Anything else closes in the app, which
  /// adds an entry the old way rather than stepping into one the router
  /// cannot vouch for.
  bool _ownsCurrentEntry(LocalKey key) {
    if (browserBack == null || _isStepInFlight) return false;

    final RouteMatch? top =
        _router!.routerDelegate.currentConfiguration.lastOrNull;
    if (top is! ImperativeRouteMatch || top.pageKey != key) return false;

    return _ownEntries.contains(key) && _isReportedStack();
  }

  /// Whether a step back left an entry the browser has not answered for.
  bool get _isStepInFlight =>
      _stepFrom != null &&
      identical(_router?.routeInformationProvider.value, _stepFrom);

  /// Close the top [steps] pages through the browser's Back instead of in
  /// the app.
  ///
  /// The browser answers with the entry [steps] back, which already holds
  /// the stack beneath, and go_router restores it exactly as for its own Back
  /// button, so no entry is added and Forward reopens the page.
  ///
  /// When no answer comes within [_stepTimeout] the step is given up and
  /// [onGivenUp] runs (a sheet a drag slid shut slides back up). Nothing
  /// closes in the app then: an in-app close would add an entry, and an
  /// answer the browser sends late would step back past it and reopen the
  /// page. A late answer is the browser's own restore of the entry before,
  /// applied like any browser Back.
  void _stepBrowserBack([VoidCallback? onGivenUp, int steps = 1]) {
    final RouteInformation from = _router!.routeInformationProvider.value;
    _stepFrom = from;
    _stepCount = steps;
    _onStepGivenUp = onGivenUp;
    _stepTimer?.cancel();
    _stepTimer = Timer(_stepTimeout, () => _giveUpStep(from));

    browserBack!(steps);
  }

  /// Stop waiting for the answer to a step back from [from].
  ///
  /// Settles whenever that step is still the current one, including when
  /// the provider's value moved without a notification (go_router updates
  /// it silently when the router reports, after an in-app pop); only a step
  /// the browser really left unanswered runs its give-up callback.
  void _giveUpStep(RouteInformation from) {
    if (!identical(_stepFrom, from)) return;

    final VoidCallback? onGivenUp = _isStepInFlight ? _onStepGivenUp : null;
    _settleStep();
    onGivenUp?.call();
  }

  /// Provider listener on the web: a value other than the one a step back
  /// left is the browser's answer (or a navigation that overtook it).
  void _onRouteInformation() {
    // A refresh of the router notifies the value it already holds.
    final RouteInformation value = _router!.routeInformationProvider.value;
    if (!identical(value, _pendingEntry)) _pendingEntry = null;

    // An auth change on the way of a redirect refreshes the router before
    // [_redirectForRestored] hears of it.
    if (identical(value, _refusedEntry)) _askedRedirects?.clear();
    if (_stepFrom == null || _isStepInFlight) return;

    _landStep();
    _settleStep();
  }

  /// End a step back and run what waited for it, after the restored stack
  /// has been applied.
  void _settleStep() {
    _stepFrom = null;
    _onStepGivenUp = null;
    _stepTimer?.cancel();
    _stepTimer = null;
    if (_putOff.isEmpty) return;

    final List<VoidCallback> pending = List.of(_putOff);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => pending.forEach(_runPutOff),
    );
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Run [navigate], unless it ran already, [back] took it away or [reset]
  /// dropped the router it was asked of.
  void _runPutOff(VoidCallback navigate) {
    if (_putOff.remove(navigate) && _router != null) navigate();
  }

  /// Run [navigate] once nothing that closes the top page is still pending.
  ///
  /// A step back is answered by the browser later, and the stack it restores
  /// would replace a page pushed meanwhile, so the navigation waits for it.
  /// A guarded page's exit finishes in a microtask, and go_router then drops
  /// every page above the closed one, so ANY navigation asked for while a
  /// guarded page is on top runs in the next event, after any pop issued
  /// just before it, and still waits for a step back started meanwhile.
  void _whenSettled(VoidCallback navigate) {
    _linkedFrom = null;

    if (_isStepInFlight) {
      _putOff.add(navigate);
      return;
    }

    final RouteMatch? top =
        _router?.routerDelegate.currentConfiguration.lastOrNull;
    if (top != null && _exitGuards.containsKey(top.route)) {
      _putOff.add(navigate);
      Timer.run(() {
        if (!_isStepInFlight) _runPutOff(navigate);
      });
      return;
    }

    navigate();
  }

  /// Give up the top page's claim to its own browser entry.
  ///
  /// For a replace that does not overwrite the browser's entry (a query swap,
  /// or a [replace] of a page not reported yet). It keeps the page key, and
  /// the router reports the new stack as a NEW entry, so the entry before is
  /// the replaced page rather than the page beneath: stepping back from it
  /// would reopen the replaced page.
  void _disownTop() {
    final RouteMatch? top =
        _router!.routerDelegate.currentConfiguration.lastOrNull;
    if (top != null) _ownEntries.remove(top.pageKey);
    _lastOwnedPush = null;
  }

  /// Matches a `:name` path parameter, with go_router's optional `(regex)`.
  static final RegExp _parameterPattern = RegExp(
    r':(\w+)(\((?:\\.|[^\\()])+\))?',
  );

  /// The parameter names [pattern] declares, in order.
  static Iterable<String> _parameterNames(String pattern) {
    return _parameterPattern.allMatches(pattern).map((m) => m.group(1)!);
  }

  /// [pattern] with every parameter replaced by its value in [parameters].
  ///
  /// [_assertOverlayBasesRegistered] guarantees an overlay's path declares
  /// every parameter its base does, so each one has a value here.
  static String _fillPattern(String pattern, Map<String, String> parameters) {
    return pattern.replaceAllMapped(
      _parameterPattern,
      (m) => Uri.encodeComponent(parameters[m.group(1)!]!),
    );
  }

  /// Resolve the [RouteDefinition] whose pattern matches [state].
  ///
  /// Searches top-level routes and every layout's children. Matches on the
  /// configured full path pattern (`state.fullPath`), so it works for static
  /// and parameterized routes alike. Returns `null` when no route matches.
  RouteDefinition? _resolveRoute(GoRouterState state) {
    final fullPath = state.fullPath;
    if (fullPath == null) return null;
    if (fullPath == _notFoundRoute?.fullPath) return _notFoundRoute;
    for (final route in _routes) {
      if (route.fullPath == fullPath) return route;
    }
    for (final layout in _layouts) {
      for (final child in layout.children) {
        if (child.fullPath == fullPath) return child;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Navigation Methods (Context-Free!)
  // ---------------------------------------------------------------------------

  /// Navigate to a path.
  ///
  /// ```dart
  /// MagicRoute.to('/dashboard');
  /// MagicRoute.to('/users/42');
  /// ```
  ///
  /// Replaces the page stack, which is what a tab or a nav destination wants.
  /// A route marked [RouteDefinition.stacked] is pushed instead, so it can be
  /// popped, swiped back, and reached by the Android back button.
  ///
  /// On a stacked route, navigating to the path already showing turns on the
  /// query rather than the path:
  ///
  /// - no [queryParameters]: nothing happens. Asking for the screen you are on
  ///   is a re-tapped destination, not a request to clear its query.
  /// - [queryParameters] given: the top page is swapped, so the pages under
  ///   it survive and back leaves the screen rather than stepping through
  ///   every query the reader passed through. The screen REBUILDS rather
  ///   than remounting, which is what a query change does everywhere in
  ///   Magic, so read the query in `build` (through [queryParameterOf] where
  ///   a [BuildContext] is at hand) and never in `initState`.
  ///
  /// [clearHistory] opens the page with an empty history, so [back] on it has
  /// nothing recorded to return to: it takes its `fallback` or does nothing.
  /// It is for a page that ends something, such as the one shown after a
  /// sign-out, from which the screens before must not be reachable.
  ///
  /// - The history is emptied when the navigation is applied, a redirect on
  ///   the way included. One that a page's `canDismiss` refuses, or that fails
  ///   (no such route, a middleware whose `redirectTarget` throws), leaves it
  ///   as it was. A middleware's `handle()` runs after the page has opened, so
  ///   the history is already empty when it blocks, throws or navigates.
  /// - With no `Router` mounted, only a missing route is known in advance: a
  ///   guard or middleware that refuses once it mounts finds the history
  ///   already empty.
  /// - Asking for the page already showing counts as applied: the history is
  ///   emptied, even where a stacked page does not navigate.
  /// - An unstacked page replaces the stack, so nothing is left to pop. A
  ///   stacked one is still pushed and [back] pops to the page beneath it, so
  ///   open an unstacked page when the old screens have to go.
  /// - The browser's own history is out of reach on the web: its Back button
  ///   still returns to the earlier entries, so guard those pages with a
  ///   middleware.
  /// - The intended URL ([setIntendedUrl]) is left alone.
  void to(
    String path, {
    Map<String, String>? queryParameters,
    bool clearHistory = false,
  }) {
    if (_router == null) {
      throw StateError(
        'Router not initialized. Make sure to use routerConfig with MaterialApp.router first.',
      );
    }

    final String location = _tidied(_withReadableQuery(path));
    _whenSettled(
      () => _askingOnce(
        () => clearHistory
            ? _toClearingHistory(location, queryParameters)
            : _to(location, queryParameters),
      ),
    );
  }

  /// [location] as [_handleRedirect] would send it on when no route takes it
  /// as it is, so [_to] decides for the route that opens in the end.
  String _tidied(String location) {
    if (_notFoundRoute == null) return location;

    final Uri uri = Uri.parse(location);
    final Uri carriable = NotFoundGoRoute.carriable(uri);

    return carriable == uri ? location : carriable.toString();
  }

  /// [_to] with nothing recorded, and the history emptied unless the
  /// navigation was refused.
  void _toClearingHistory(String path, Map<String, String>? queryParameters) {
    _isNavigationRefused = false;
    _isNavigationFailed = false;
    _to(path, queryParameters, recordsHistory: false);
    if (_isNavigationRefused || _isNavigationFailed || _isUnparsedMiss(path)) {
      return;
    }

    _history.clear();
    _stateLeftBehind = _currentState;
  }

  /// Whether [path] matches no route while nothing is mounted to say so: the
  /// `Router` parses a location, and refuses it, only once it is.
  bool _isUnparsedMiss(String path) =>
      navigatorKey.currentContext == null &&
      _router!.configuration.findMatch(Uri.parse(_bareLocation(path))).isError;

  /// Whether [currentLocation] still names the page a cleared history left,
  /// because no page has built since.
  ///
  /// The state alone does not say so: asking for the page already showing
  /// builds nothing, and that page is worth recording. With no Router mounted
  /// the stack does not move either, so there the state is all there is.
  bool get _isCurrentLeftBehind =>
      _stateLeftBehind != null &&
      identical(_currentState, _stateLeftBehind) &&
      (navigatorKey.currentContext == null ||
          currentLocation != _topLocation());

  /// [to], once nothing that closes the top page is still pending.
  void _to(
    String path,
    Map<String, String>? queryParameters, {
    bool recordsHistory = true,
  }) {
    final current = currentLocation;
    final target = queryParameters != null && queryParameters.isNotEmpty
        ? Uri(path: path, queryParameters: queryParameters).toString()
        : path;

    // 1. Decide before recording anything, because one branch navigates
    //    nowhere and would otherwise leave a history entry for a move that
    //    never happened.
    //
    //    `go()` replaces the whole page list, which is why a `to()`-only app
    //    never has anything to pop: no back gesture, and Flutter reports
    //    `canHandlePop: false` to the platform, so Android's system back
    //    leaves the app instead of going back. A route marked `.stacked()`
    //    pushes instead, and `back()` still prefers the native pop, so the
    //    history fallback keeps covering every route that does not.
    if (_shouldStack(path)) {
      if (!_enterBranchOf(target)) return;

      // Compared with the top of the stack the delegate holds, not with
      // `currentLocation`. That one names the page whose builder ran last,
      // which over a layout is the page BENEATH (the shell builds after the
      // pushed page), so a query swap pushed a second copy of the screen;
      // it also moves only when a page builds, so a second `to()` in the
      // same frame (a double click) stacked a second sheet. go_router
      // applies a push synchronously, so the delegate's top is right the
      // moment the first call returns.
      final String? onTop = _topLocation();

      // Same screen, and what to do turns on the QUERY rather than the path.
      // `currentLocation` always carries one; the target carries one only
      // when the caller passed `queryParameters`.
      if (onTop != null && _bareLocation(onTop) == _bareLocation(target)) {
        // The caller named no query, so this is a nav destination re-tapped:
        // asking for the screen you are on, not asking to clear its tab.
        // Pushing would stack the screen on itself and `go()` would replace
        // the page list and throw away the stack the reader built getting
        // here, so the honest answer is neither.
        if (Uri.parse(target).query.isEmpty) return;

        // A query the caller DID name is a move: switching a tab on the
        // page you are on. The top page is swapped rather than stacked, so
        // back leaves the screen instead of stepping through every tab the
        // reader looked at, and the pages underneath survive.
        //
        // `replace` rather than `pushReplacement`, and the reason is
        // consistency rather than preference. go_router keys a declarative
        // page on the matched PATH and not the query, so a query change
        // rebuilds the screen and never remounts it: that is what `go()` does
        // for every unstacked route in this framework today, measured.
        // `pushReplacement` would remount instead, and only when something
        // sits underneath, since it falls back to the declarative list when
        // the stack would empty. One verb behaving two ways by stack depth is
        // worse than every verb behaving one way.
        //
        // What this costs is that a screen has to read its query where a
        // rebuild can see it. `doc/basics/routing.md` says so.
        //
        // The identical query lands here too and needs no branch of its own:
        // a guard for it survived its own mutation test, which is the tell
        // that it was an optimisation wearing the clothes of a behaviour.
        _disownTop();
        _router!.replace(target);
        return;
      }

      // NOTHING IS MOUNTED YET, so there is nothing to push ONTO, and pushing
      // anyway poisons every later match. go_router pushes onto
      // `routerDelegate.currentConfiguration`, and before the `Router` widget
      // has parsed a location that is `RouteMatchList.empty`, whose `uri` is a
      // bare `Uri()` with an EMPTY path. `RouteMatchList.copyWith` keeps it, so
      // the delegate reports `location: ''` back to Flutter.
      //
      // go_router guards its other two verbs against exactly this and not this
      // one: `pushReplacement` and `replace` both open with
      // `if (baseRouteMatchList.isEmpty) return newMatchList;`. `push` is the
      // single verb with no such bail-out, which is why this guard belongs at
      // the caller.
      //
      // WHAT THE EMPTY URI COSTS DEPENDS ON THE go_router VERSION, so no line
      // numbers here: this package allows `^18.1.4`.
      //
      //   - On 17.3.0 the decode path calls `findMatch` WITHOUT
      //     `RouteConfiguration.normalizeUri`, so the matcher runs
      //     `''.substring(1)` and throws a `RangeError`. In a release build
      //     that replaces the whole `Router` subtree with an `ErrorWidget`: a
      //     flat grey page with no layout. MEASURED on an iPhone on 2026-09-18
      //     from a tapped push notification on a cold start. Debug never gets
      //     there, because an assert one line earlier fires first, which is why
      //     no test and no simulator run had ever seen it.
      //   - On 18.0.1 that path normalises an empty uri to `/` first, so there
      //     is no crash. The empty `currentConfiguration.uri` is still real and
      //     still wrong: `currentLocation`, `pathParameter` and
      //     `queryParameter` all read it.
      //
      // `go()` rather than `push()`, and it costs nothing a reader can feel: a
      // push this early has nothing underneath it to pop back to, and a link
      // arriving from outside the app is where the reader arrives rather than
      // somewhere they stepped to.
      if (_router!.routerDelegate.currentConfiguration.isEmpty) {
        _router!.go(target);
        return;
      }

      // No history entry, deliberately. The push IS the record: `back()`
      // prefers the native pop, which consumes the page and would leave a
      // string behind naming the location it just landed on, so the next
      // press would `go()` there and look like a press that did nothing.
      // The imperative `push()` records nothing for the same reason.
      _pushRecordingEntry(target);
      return;
    }

    // 2. Record current location before replacing it, unless that would bring
    //    back a location the history was just emptied of.
    final String? record = recordsHistory && !_isCurrentLeftBehind
        ? current
        : null;
    if (record != null) _recordHistory(record);

    _navigateOnTrail(() => _router!.go(target), record: record);
  }

  // ---------------------------------------------------------------------------
  // Branches of a Layout
  // ---------------------------------------------------------------------------

  /// The redirects asked ahead of the navigation that is running, by location;
  /// null outside one. go_router asks the same ones when the page opens, and a
  /// guard may count its calls or have side effects.
  Map<String, String?>? _askedRedirects;

  /// Run [navigate] so that a redirect asked ahead of it is not asked twice.
  void _askingOnce(VoidCallback navigate) {
    if (!_hasBranches) {
      navigate();
      return;
    }

    // An answer given for one person does not hold for the next: the guard of
    // a page kept in the branch may end an expired session on the way.
    final Map<String, String?> asked = {};
    final Map<String, String?>? outer = _askedRedirects;
    final Listenable? authState = _authState;
    authState?.addListener(asked.clear);
    _askedRedirects = asked;
    try {
      navigate();
    } finally {
      _askedRedirects = outer;
      authState?.removeListener(asked.clear);
    }
  }

  /// [_redirectFor], keeping the answer for go_router.
  String? _askAhead(GoRoute route, Uri uri, String location) {
    final String? target = _redirectFor(_definitionOf(route), uri, location);
    _askedRedirects?[uri.toString()] = target;

    return target;
  }

  /// The key of the page on top of the root navigator, a shell included.
  LocalKey? get _topRootPageKey =>
      _router?.routerDelegate.currentConfiguration.matches.lastOrNull?.pageKey;

  /// Follow the stack the delegate just took, in an app with branches.
  void _followBranches() {
    if (!_hasBranches) return;

    final RouteMatchList stack = _router!.routerDelegate.currentConfiguration;
    final ShellRouteMatch? shell = _branchedShellIn(stack);
    final GlobalKey<NavigatorState>? open = shell?.navigatorKey;

    // 1. A page kept in its branch shows again without building, so what the
    //    page builder records for a built one is recorded here.
    if (shell != null && identical(shell, stack.matches.last)) {
      _currentState = _router!.routerDelegate.state;
      _currentRoute = _definitionOf(stack.last.route);
    }

    // 2. Once a shell is out of the stack its branches are gone, and so are
    //    their places. One covered by another shell is still there.
    final GlobalKey<NavigatorState>? left = _openBranch;
    _openBranch = open;
    _shownBranch = shell != null && identical(shell, stack.matches.last)
        ? open
        : null;
    final List<BranchedShellRoute> held = [
      for (final RouteMatchBase match in stack.matches)
        if (match.route case final BranchedShellRoute route) route,
    ];
    _branchPlaces.removeWhere(
      (branch, _) => !held.any((route) => route.indexOf(branch) >= 0),
    );
    if (open == null) return;

    _branchPlaces[open] = stack;
    if (open == left) return;

    // 3. The browser's entry before this one holds the branch that was left,
    //    not the page beneath the one on top, unless the browser came back to
    //    the entry by itself.
    if (_router!.routeInformationProvider.value.state
        is RouteInformationState) {
      _ownEntries.clear();
      _lastOwnedPush = null;
    }

    _branchOpenings.value++;
  }

  /// Forget where the hidden branches were left, and the titles set in a
  /// branch, in [shell] when it is given and in all of them otherwise.
  ///
  /// A [BranchHost] that mounts has no pages yet, and says so for its own
  /// shell. One that sees the signed-in identity change speaks for all: no
  /// place or title of one person may show for the next. The branch each shell
  /// in the stack shows keeps its place, since the router still holds its
  /// pages: they mount again and set their titles. What stays mounted keeps
  /// its title: a `MagicTitle` outside the branches, and the page on top
  /// outside them, whose title may be set by hand.
  void _forgetBranches([BranchedShellRoute? shell]) {
    if (_router == null) return;

    final Set<GlobalKey<NavigatorState>> shown = _branchesInStack();
    _branchPlaces.removeWhere(
      (branch, _) =>
          !shown.contains(branch) &&
          (shell == null || shell.indexOf(branch) >= 0),
    );

    _noteTitleByHand(_topPage);
    if (shell == null) {
      final _PageId? kept = _shownBranch == null ? _topPage : null;
      _titles.removeWhere(
        (owner, title) =>
            title.isInBranch || (owner is _PageId && owner != kept),
      );
    } else {
      final List<_PageId> pages = _pageIdsOf(
        _router!.routerDelegate.currentConfiguration,
        within: shell,
      );
      _titles.removeWhere(
        (owner, _) => owner != _topPage && pages.contains(owner),
      );
      _forgetClosedPages();
    }
    _showTitle();
  }

  /// The branch each shell with branches in the stack on screen shows, covered
  /// shells included. A shell never sits inside another one.
  Set<GlobalKey<NavigatorState>> _branchesInStack() => {
    for (final RouteMatchBase match
        in _router!.routerDelegate.currentConfiguration.matches)
      if (match is ShellRouteMatch && match.route is BranchedShellRoute)
        match.navigatorKey,
  };

  /// The pages a guard refused to the browser while the stack on screen may
  /// still stay, for [_forgetRefusedInStack].
  final Set<Uri> _refusedInStack = {};

  /// Forget the branches that hold the page at [uri], which a guard refused to
  /// the browser's Back or Forward: opened again, they would meet the same
  /// guard.
  ///
  /// go_router follows a redirect by itself, and the branch never opens. The
  /// branches in the stack on screen count too, since Back can go to an earlier
  /// page of one, but only when another stack comes: a guard that throws, here
  /// or further along the redirect, leaves them mounted with their titles.
  void _forgetRefusedByBrowser(Uri uri) {
    final Object? state = _router?.routeInformationProvider.value.state;
    if (_router == null || state is RouteInformationState) return;

    // go_router applies the stack before this event ends, or an exit guard
    // refused it and the pages stay with their titles.
    _refusedInStack.add(uri);
    scheduleMicrotask(_refusedInStack.clear);
    final Set<GlobalKey<NavigatorState>> onScreen = _branchesInStack();
    _branchPlaces.removeWhere(
      (branch, place) =>
          !onScreen.contains(branch) &&
          _pagesOf(place).any((page) => page.$2 == uri),
    );
  }

  /// Forget the branches [_forgetRefusedByBrowser] spared, now that the
  /// delegate took another stack.
  void _forgetRefusedInStack() {
    if (_refusedInStack.isEmpty) return;

    _branchPlaces.removeWhere(
      (_, place) =>
          _pagesOf(place).any((page) => _refusedInStack.contains(page.$2)),
    );
    _refusedInStack.clear();
  }

  /// The match of the topmost shell with branches in [stack].
  static ShellRouteMatch? _branchedShellIn(
    RouteMatchList stack, [
    ShellRouteBase? route,
  ]) {
    for (final RouteMatchBase match in stack.matches.reversed) {
      if (match is ShellRouteMatch &&
          match.route is BranchedShellRoute &&
          (route == null || match.route == route)) {
        return match;
      }
    }

    return null;
  }

  /// The definition [route] was built from.
  RouteDefinition? _definitionOf(GoRoute route) {
    if (route is NotFoundGoRoute) return _notFoundRoute;

    return _allRoutes()
        .where((definition) => definition.fullPath == route.path)
        .firstOrNull;
  }

  /// `MagicShell.open`: the branch at [index] of [shell] where it was left, or
  /// its first page when it is the open one.
  void _chooseBranch(BranchedShellRoute shell, int index) {
    RangeError.checkValidIndex(index, shell.branches, 'index');

    _whenSettled(() {
      if (_openBranch == shell.branches[index].navigatorKey) {
        backTo(shell.firstPageOf(index));
      } else {
        _askingOnce(() => _switchBranch(shell, index));
      }
    });
  }

  /// Open the branch at [index] of [shell] where it was left.
  ///
  /// go_router asks the redirects of the page at the base of the stack it
  /// restores, not of the pages pushed over it, so those are asked here. One
  /// that redirects is navigated to as any page is, which follows the redirect
  /// and leaves the kept pages behind: the branch opens on its first page the
  /// next time, or every later try would meet the same guard.
  void _switchBranch(BranchedShellRoute shell, int index) {
    final GlobalKey<NavigatorState> branch = shell.branches[index].navigatorKey;
    final StatefulNavigationShellState? state = shell.state;
    final RouteMatchList? kept = _branchPlaces[branch];

    if (state == null || kept == null) {
      _navigateOnTrail(() => _router!.go(shell.firstPageOf(index)));
      return;
    }

    final String? refused = _firstRefused(kept, shell);
    _isNavigationRefused = false;
    _navigateOnTrail(
      () => refused == null ? state.goBranch(index) : _router!.go(refused),
    );

    // A page above the shell that refused to close says nothing about the
    // pages kept here. A guard that redirected or threw does.
    if (_openBranch != branch && !_isNavigationRefused) {
      _branchPlaces.remove(branch);
    }
  }

  /// The location of the first page pushed in [shell] that a middleware does
  /// not let through, or null.
  String? _firstRefused(RouteMatchList stack, BranchedShellRoute shell) {
    for (final (RouteMatch page, Uri uri) in _pagesOf(stack, within: shell)) {
      if (page is ImperativeRouteMatch &&
          _isRefused(page.route, uri, page.matchedLocation)) {
        return uri.toString();
      }
    }

    return null;
  }

  /// Make room for pushing [location]: when it is a page of the shell with
  /// branches in the stack, close what covers the shell and open the page's
  /// branch.
  ///
  /// False when there is nothing left to push: a page above the shell refused
  /// to close, or the branch could not open where it was left.
  bool _enterBranchOf(String location) {
    // The page on top already is not opened again, whichever branch it is in.
    final String? onTop = _topLocation();
    if (onTop != null && _bareLocation(onTop) == _bareLocation(location)) {
      return true;
    }

    final ShellRouteMatch? wanted = _branchedMatchOf(location);
    if (wanted == null) return true;
    if (!_uncover(wanted)) return false;
    final RouteMatchList stack = _router!.routerDelegate.currentConfiguration;
    final ShellRouteMatch? open = _branchedShellIn(stack, wanted.route);
    if (open == null || open.navigatorKey == wanted.navigatorKey) return true;

    final shell = wanted.route as BranchedShellRoute;
    _switchBranch(shell, shell.indexOf(wanted.navigatorKey));
    if (_openBranch == wanted.navigatorKey) return true;

    // A guard refused the pages kept there, not the one asked for, and one
    // that threw says nothing about how this navigation ends.
    _isNavigationFailed = false;
    _router!.go(location);

    return false;
  }

  /// [_uncover] for the shell [location] belongs to; true when there is none.
  bool _uncoverShellOf(String location, {int keep = 0}) {
    final ShellRouteMatch? wanted = _branchedMatchOf(location);

    return wanted == null || _uncover(wanted, keep: keep);
  }

  /// Close every page above the shell of [wanted], but the first [keep] of
  /// them; false when one refuses to close.
  ///
  /// go_router gives a second copy of a shell its own keys only for a plain
  /// `ShellRoute` (`RouteMatchList._cloneBranchAndInsertImperativeMatch`), so
  /// a page of this one pushed over something that covers it would put the
  /// same page and navigator keys in the tree twice.
  bool _uncover(ShellRouteMatch wanted, {int keep = 0}) {
    final GoRouterDelegate delegate = _router!.routerDelegate;
    final RouteMatchList stack = delegate.currentConfiguration;
    final ShellRouteMatch? shell = _branchedShellIn(stack, wanted.route);
    if (shell == null) return true;

    final int above = stack.matches.indexOf(shell) + 1 + keep;
    if (above >= stack.matches.length) return true;

    // Applied before the call returns: an exit guard answers synchronously.
    unawaited(delegate.setNewRoutePath(stack.remove(stack.matches[above])));

    return !identical(delegate.currentConfiguration, stack);
  }

  /// Whether a middleware does not let [uri] through.
  ///
  /// One that throws counts: the reader is then sent to [uri] itself, where
  /// go_router asks the middleware again, logs the error and stays.
  bool _isRefused(GoRoute route, Uri uri, String location) {
    try {
      return _askAhead(route, uri, location) != null;
    } catch (_) {
      return true;
    }
  }

  /// The shell and branch go_router puts [location] in once its redirects are
  /// followed, or null for a page outside a layout with branches and when no
  /// such layout is in the stack.
  ///
  /// A page no branch claims, as the not-found page is unless it names one, has
  /// no branch of its own: pushed, it opens in the one that is open, so back
  /// returns to it. A redirect that fails or never ends is null as well, since
  /// go_router finds the same and reports it instead of navigating.
  ShellRouteMatch? _branchedMatchOf(String location) {
    if (!_hasBranches) return null;

    final RouteMatchList current = _router!.routerDelegate.currentConfiguration;
    if (_branchedShellIn(current) == null) return null;

    final RouteConfiguration routes = _router!.configuration;
    String target = location;
    for (int hop = 0; hop <= _maxRedirects; hop++) {
      final Uri uri = NotFoundGoRoute.carriable(
        RouteConfiguration.normalizeUri(Uri.parse(target)),
      );
      final RouteMatchList stack = routes.findMatch(uri);
      if (stack.isError) return null;

      final RouteMatch page = stack.last;
      final String? redirect;
      try {
        redirect = _askAhead(page.route, uri, page.matchedLocation);
      } catch (_) {
        return null;
      }
      if (redirect != null) {
        target = redirect;
        continue;
      }

      final ShellRouteMatch? shell = _branchedShellIn(stack);
      if (shell == null) return null;
      final branched = shell.route as BranchedShellRoute;

      return branched.claims(page.route)
          ? shell
          : _branchedShellIn(current, branched);
    }

    return null;
  }

  /// How many redirects go_router follows before it reports a loop.
  static const int _maxRedirects = 5;

  /// Whether navigating to [path] should push rather than replace.
  ///
  /// Matches on the route's configured pattern, so `/monitors/:id` answers for
  /// `/monitors/42`. An unregistered path opens the not-found page and takes
  /// its answer, or the router default without one.
  ///
  /// An overlay always pushes: replacing the stack would take away the page
  /// it is meant to sit on.
  bool _shouldStack(String path) {
    final RouteDefinition? route =
        _findRoute(path) ?? (_opensNotFound(path) ? _notFoundRoute : null);
    if (route == null) return defaultStacked;
    if (route.isOverlay) return true;

    return route.isStacked ?? defaultStacked;
  }

  /// Whether go_router answers [path] with the not-found page.
  ///
  /// [_findRoute] cannot say: it does not read a `:name(regex)` pattern.
  bool _opensNotFound(String path) {
    if (_notFoundRoute == null) return false;

    final RouteMatchList match = _router!.configuration.findMatch(
      RouteConfiguration.normalizeUri(Uri.parse(path)),
    );

    return match.lastOrNull?.route is NotFoundGoRoute;
  }

  /// The first registered route whose pattern [path] is an instance of.
  RouteDefinition? _findRoute(String path) {
    if (!PageGoRoute.isDecodable(_bareLocation(path))) return null;

    for (final route in _allRoutes()) {
      if (route.isNotFound) continue;
      if (_pathMatchesPattern(path, route.fullPath)) return route;
    }

    return null;
  }

  /// Every registered route, top-level and inside a layout.
  Iterable<RouteDefinition> _allRoutes() sync* {
    yield* _routes;
    for (final layout in _layouts) {
      yield* layout.children;
    }
  }

  /// The path of [location] as go_router stores it: no query or fragment, a
  /// leading slash, no trailing one, so `/folder/a/` is the page `/folder/a`
  /// is.
  static String _bareLocation(String location) =>
      RouteConfiguration.normalizeUri(Uri.parse(location)).path;

  /// Whether a concrete [path] is an instance of a route [pattern].
  ///
  /// Segment by segment, with a `:param` segment matching any single non-empty
  /// one, over [_bareLocation], because `to()` is given a location and the
  /// table holds patterns.
  static bool _pathMatchesPattern(String path, String pattern) {
    final String bare = _bareLocation(path);
    if (bare == pattern) return true;

    final List<String> actual = bare.split('/');
    final List<String> expected = pattern.split('/');
    if (actual.length != expected.length) return false;

    for (int i = 0; i < expected.length; i++) {
      if (expected[i].startsWith(':')) {
        if (actual[i].isEmpty) return false;
        continue;
      }
      if (expected[i] != actual[i]) return false;
    }

    return true;
  }

  /// Navigate to a named route.
  ///
  /// Behaves exactly like [to] once the name is resolved, [RouteDefinition
  /// .stacked] included.
  ///
  /// ```dart
  /// MagicRouter.instance.toNamed('users.show', pathParameters: {'id': '42'});
  /// ```
  void toNamed(
    String name, {
    Map<String, String> pathParameters = const {},
    Map<String, String> queryParameters = const {},
    bool clearHistory = false,
  }) {
    if (_router == null) {
      throw StateError(
        'Router not initialized. Make sure to use routerConfig with MaterialApp.router first.',
      );
    }

    // The name is resolved to a location and handed to `to()`, so one route
    // behaves one way whichever verb reaches it. This used to call `goNamed()`
    // directly, which meant a route marked `.stacked()` pushed by path and
    // REPLACED by name: no back gesture, and Flutter reporting
    // `canHandlePop: false` so Android's system back left the app. Nothing at
    // the call site said the verb decided that.
    to(
      _router!.namedLocation(
        name,
        pathParameters: pathParameters,
        queryParameters: queryParameters,
      ),
      clearHistory: clearHistory,
    );
  }

  /// Push a new route onto the stack.
  ///
  /// Unlike `to()`, this preserves the navigation stack.
  ///
  /// ```dart
  /// MagicRoute.push('/details');
  /// ```
  void push(String path) {
    // The four sibling verbs all open with this and `push` did not, so a call
    // before `routerConfig` was ever read died on the `_router!` below with a
    // null-check message naming nothing. Review flagged it as pre-existing and
    // it is; it is fixed here because this method is being given a cold-start
    // guard in the same change, and the two states it can be in at cold start
    // should not report differently.
    if (_router == null) {
      throw StateError(
        'Router not initialized. Make sure to use routerConfig with MaterialApp.router first.',
      );
    }

    // The same empty-base hazard `to()` guards against, through the public
    // door. A cold-start deeplink routed through `MagicRoute.push` instead of
    // `MagicRoute.to` lands in the identical state, and this verb's whole
    // promise is to preserve a stack that does not exist yet.
    final String location = _withReadableQuery(path);
    if (_router!.routerDelegate.currentConfiguration.isEmpty) {
      _router!.go(location);

      return;
    }

    _whenSettled(
      () => _askingOnce(() {
        if (_uncoverShellOf(location)) _pushRecordingEntry(location);
      }),
    );
  }

  /// Go back to the previous route.
  ///
  /// Tries native pop first. When `canPop()` is false (e.g. after a
  /// cross-shell `go()` navigation), falls back to the internal history
  /// stack. If history is also empty, navigates to [fallback] when
  /// provided, otherwise does nothing.
  ///
  /// On the web, closing a page that `to()` or `push()` pushed over a page
  /// the browser already held an entry for steps the browser history back
  /// instead, so the browser adds no entry and its Back does not reopen the
  /// page. Leaving a page that `to()` opened by replacing the stack steps back
  /// as well, while the entry before is known to hold the page it was opened
  /// from; a page with a `canDismiss` guard is left through the history. A
  /// second call before the browser has answered does nothing, and when it
  /// never answers the page stays and the history keeps its record. It keeps it
  /// too when a middleware's `redirectTarget` throws on the way back, so the
  /// next call tries again.
  ///
  /// It goes back from the page the router is about to show, not from the one
  /// still on screen. A page asked for earlier in the same frame is taken back
  /// before it builds, and the browser gets no entry for it. A navigation that
  /// waits for the browser or for a guarded page never runs. A dialog, sheet or
  /// menu without a route of its own is closed before the page under it, and a
  /// `Magic.loading()` overlay together with it.
  ///
  /// ```dart
  /// MagicRoute.back();
  /// MagicRoute.back(fallback: '/home');
  /// ```
  void back({String? fallback}) {
    if (_router == null) {
      throw StateError(
        'Router not initialized. Make sure to use routerConfig with MaterialApp.router first.',
      );
    }

    _linkedFrom = null;

    // 1. A navigation still put off was asked for last, so it is the one to
    //    take back.
    if (_putOff.isNotEmpty) {
      _putOff.removeLast();
      return;
    }
    if (_isStepInFlight) return;

    // 2. The loading overlay only blocks the page, so it goes with it. What
    //    else lies over the page on top is closed instead of the page, through
    //    its own navigator: go_router looks for it in the layouts beneath,
    //    which may not be mounted.
    if (MagicFeedback.isLoadingInFront) MagicFeedback.closeLoading();
    final (:bool isTopBuilt, :NavigatorState? covered) = _front();
    if (covered != null) {
      covered.pop();
      return;
    }

    // 3. On the web, close through the browser when the top page owns its
    //    entry. The guard is asked first, so a refusal never moves the browser.
    final RouteMatch? top =
        _router!.routerDelegate.currentConfiguration.lastOrNull;
    if (top != null &&
        _ownsCurrentEntry(top.pageKey) &&
        (_exitGuards[top.route]?.call() ?? true)) {
      _stepBrowserBack();
      return;
    }

    // 4. A page asked for earlier in this frame is in the stack and not in its
    //    navigator yet, so a pop would close the page beneath it, or throw
    //    inside a layout that is not mounted either. One that replaced a page
    //    has the key of that page, whose pop go_router would not find in the
    //    stack. A pushed page always has one beneath it, whatever the
    //    navigators and the history hold.
    if (top is ImperativeRouteMatch &&
        (!isTopBuilt || _isNavigationUnreported)) {
      _takeBackPush(top);
      return;
    }

    // 5. Prefer GoRouter pop when available (syncs state + preserves
    //    custom page transitions on reverse animation).
    if (isTopBuilt && _router!.canPop()) {
      _router!.pop();
      return;
    }

    // 6. Fall back to history stack, through the browser when the entry
    //    before is the page recorded last. The step consumes the record once
    //    the browser has answered it. A browser that was not told of the page
    //    being left is on the entry of the one before it already.
    if (_history.isNotEmpty) {
      if (_canStepToRecord(top)) {
        _stepBrowserBack();
        return;
      }

      _isNavigationFailed = false;
      final previous = _history.removeLast();
      final RouteInformation? entry = _entryBeforeReport;
      if (entry != null && entry.uri.toString() == previous) {
        _handBack(entry);
      } else {
        _router!.go(previous);
      }
      if (_isNavigationFailed) _history.add(previous);
      return;
    }

    // 7. Use explicit fallback if provided.
    if (fallback != null) {
      _router!.go(_withReadableQuery(fallback));
    }
  }

  /// How far the navigators have followed the stack.
  ///
  /// `isTopBuilt` says whether the page on top is the one in front, and
  /// `covered` is the navigator where a route without a page (a dialog, a
  /// sheet, a menu) lies over it or over its layout.
  ({bool isTopBuilt, NavigatorState? covered}) _front() {
    NavigatorState? navigator = navigatorKey.currentState;
    RouteMatchBase? match =
        _router!.routerDelegate.currentConfiguration.matches.lastOrNull;
    while (navigator != null && match != null) {
      final RouteSettings? front = _frontOf(navigator)?.settings;
      if (front is! Page) {
        // Such a route goes with the page it was opened on, which is neither
        // the one on top while that one is not built, nor when a `go()` of this
        // frame led to a page further down.
        final LocalKey key = match.pageKey;
        final bool isOverTop =
            navigator.widget.pages.any((page) => page.key == key) &&
            (navigator.widget.pages.last.key == key ||
                !_isReplacingNavigation());

        return (isTopBuilt: false, covered: isOverTop ? navigator : null);
      }
      if (front.key != match.pageKey) break;
      if (match is! ShellRouteMatch) return (isTopBuilt: true, covered: null);

      navigator = match.navigatorKey.currentState;
      match = match.matches.last;
    }

    return (isTopBuilt: false, covered: null);
  }

  /// The route in front in [navigator], leaving out those being closed.
  static Route<dynamic>? _frontOf(NavigatorState navigator) {
    Route<dynamic>? front;
    navigator.popUntil((route) {
      front = route;

      return true;
    });

    return front;
  }

  /// Give the provider the [entry] the browser is on, so the navigations since
  /// are never reported.
  void _handBack(RouteInformation entry) => unawaited(
    _router!.routeInformationProvider.didPushRouteInformation(entry),
  );

  /// Take [pushed], the page on top, out of the stack before it is built,
  /// unless its exit guard refuses.
  void _takeBackPush(ImperativeRouteMatch pushed) {
    final GoRouterDelegate delegate = _router!.routerDelegate;
    final RouteMatchList stack = delegate.currentConfiguration;

    // 1. Applied before the call returns: an exit guard answers synchronously.
    unawaited(delegate.setNewRoutePath(stack.remove(pushed)));
    if (identical(delegate.currentConfiguration, stack)) return;
    pushed.complete();

    // 2. The page beneath was never left, so it does not build again to record
    //    itself as the open one.
    _currentState = delegate.state;
    _currentRoute = _definitionOf(delegate.currentConfiguration.last.route);

    // 3. The provider still holds the push, which a refresh would run again.
    //    Handed the entry the browser is on it reports none, or it would add
    //    one for a stack the browser holds already.
    final RouteInformation? entry = _entryBeforeReport;
    if (entry != null && _isInEntry(delegate.currentConfiguration, entry)) {
      _handBack(entry);
    } else {
      _navigateOnTrail(() => _router!.restore(delegate.currentConfiguration));
    }
  }

  /// Go back to an earlier page in the stack, closing every page above it in
  /// one move.
  ///
  /// The nearest page below the top opened at [path] is the one gone back
  /// to. Its location is compared as go_router stores it, so an encoded
  /// segment matches whichever case its escapes are written in and a trailing
  /// slash is ignored. A
  /// query in [path] is compared as a set of parameters; without one the
  /// page matches whatever query it carries. That page and every page under
  /// it keep their state, as when [back] closes one page at a time.
  ///
  /// The page on top already being the one asked for does nothing. The
  /// `canDismiss` exit guard of each page being closed is asked, top first,
  /// and one refusal closes nothing; a `PopScope` inside a page is not asked.
  /// On the web, when each page above owns its browser entry, the browser
  /// steps back over all of them in one traversal, as [back] does for one,
  /// and the guards are asked again when it restores the target entry;
  /// otherwise they close in the app. A call while such a step has not been
  /// answered does nothing. After a step a middleware's `redirectTarget` threw
  /// on, the next call closes them in the app too, which asks no middleware, as
  /// on a phone.
  ///
  /// A page not in the stack is opened as a fresh root with `go()`, at
  /// [fallback] when given and at [path] otherwise, however much history there
  /// is: the stack is replaced and nothing is recorded in the history. The
  /// history is cut back to before the last visit to the page opened, so the
  /// next [back] leaves it.
  ///
  /// ```dart
  /// MagicRoute.backTo('/files/movies');
  /// MagicRoute.backTo('/files/movies', fallback: '/files');
  /// ```
  void backTo(String path, {String? fallback}) {
    if (_router == null) {
      throw StateError(
        'Router not initialized. Make sure to use routerConfig with MaterialApp.router first.',
      );
    }
    if (_isStepInFlight) return;

    _linkedFrom = null;

    // 1. Find the page, nearest to the top first, so a location opened twice
    //    goes back to the copy closest to the reader.
    final RouteMatchList stack = _router!.routerDelegate.currentConfiguration;
    final List<(RouteMatch, Uri)> pages = _pagesOf(stack);
    final Uri wanted = RouteConfiguration.normalizeUri(
      PageGoRoute.withReadableQuery(Uri.parse(path)),
    );
    if (pages.isNotEmpty && _isLocation(pages.last.$2, wanted)) return;

    final int index = pages.lastIndexWhere(
      (page) => _isLocation(page.$2, wanted),
    );
    if (index < 0) {
      final String target = _withReadableQuery(fallback ?? path);
      final Uri opened = RouteConfiguration.normalizeUri(Uri.parse(target));
      _router!.go(target);

      // An earlier visit left in the history would make the next `back()` land
      // on the page it is already on. An exit guard that refused, or a
      // redirect, leaves the reader elsewhere, and then the history stands. The
      // page on top is asked: the stack's own uri skips the pages pushed on it.
      final Uri? landed = _pagesOf(_router!.routerDelegate.currentConfiguration)
          .lastOrNull
          ?.$2;
      if (landed == null || !_isLocation(landed, opened)) return;

      final int visit = _history.lastIndexWhere(
        (entry) => _isLocation(
          RouteConfiguration.normalizeUri(Uri.parse(entry)),
          opened,
        ),
      );
      if (visit >= 0) _history.removeRange(visit, _history.length);
      return;
    }

    // 2. On the web, step the browser back over the pages above when every
    //    one of them owns its entry. The guards are asked first, so a
    //    refusal never moves the browser.
    final List<RouteMatch> closing = [
      for (final (RouteMatch match, _) in pages.skip(index + 1)) match,
    ];
    if (_ownsEntriesOf(closing)) {
      for (final RouteMatch match in closing.reversed) {
        if (!(_exitGuards[match.route]?.call() ?? true)) return;
      }
      _stepBrowserBack(null, closing.length);
      return;
    }

    // 3. Otherwise drop the pages above in the app. The delegate asks each
    //    closing route's `onExit`, top first, and applies nothing on a
    //    refusal, which is what a guarded page needs and a `popUntil` over
    //    it cannot get past. A refusal below a granting page leaves that
    //    page open with its grant spent, so the grants this call made are
    //    dropped; a grant an in-flight pop holds stays.
    final Set<LocalKey> priorGrants = {..._grantedExits};
    unawaited(
      _router!.routerDelegate.setNewRoutePath(stack.remove(closing.first)).then(
        (_) {
          if (identical(_router!.routerDelegate.currentConfiguration, stack)) {
            _grantedExits.removeWhere((key) => !priorGrants.contains(key));
          }
        },
      ),
    );
  }

  /// Every page in [stack], bottom first, with the location it was opened at.
  ///
  /// A pushed page carries its own location; a page from the stack's base
  /// takes its matched path and the base's query. [within] leaves only the
  /// pages of that shell.
  static List<(RouteMatch, Uri)> _pagesOf(
    RouteMatchList stack, {
    ShellRouteBase? within,
  }) {
    final List<(RouteMatch, Uri)> pages = [];
    void collect(List<RouteMatchBase> matches) {
      for (final RouteMatchBase match in matches) {
        switch (match) {
          case ShellRouteMatch():
            collect(match.matches);
          case ImperativeRouteMatch():
            pages.add((match, match.matches.uri));
          case RouteMatch():
            pages.add((match, stack.uri.replace(path: match.matchedLocation)));
        }
      }
    }

    collect(
      within == null
          ? stack.matches
          : _branchedShellIn(stack, within)?.matches ?? const [],
    );

    return pages;
  }

  /// Whether a page opened at [location] is the one [wanted] names.
  static bool _isLocation(Uri location, Uri wanted) {
    if (location.path != wanted.path) return false;
    if (!wanted.hasQuery) return true;

    // `queryParameters` keeps only the last value of a repeated key.
    final Map<String, List<String>> actual = location.queryParametersAll;
    final Map<String, List<String>> expected = wanted.queryParametersAll;

    return actual.length == expected.length &&
        expected.entries.every(
          (entry) => listEquals(actual[entry.key], entry.value),
        );
  }

  /// Whether closing [pages], the top of the stack, should step the browser
  /// back over them: each owns the entry its push added, and the browser's
  /// current entry is exactly the stack the router holds.
  bool _ownsEntriesOf(List<RouteMatch> pages) {
    if (browserBack == null) return false;

    return pages.every((page) => _ownEntries.contains(page.pageKey)) &&
        _isReportedStack();
  }

  /// Replace the current route.
  ///
  /// History is left untouched — `back()` still returns to the route
  /// that was active *before* the replaced route, not the replaced route
  /// itself. This matches the "swap in place" semantic: the user never
  /// consciously visited the old route, so it shouldn't appear in history.
  /// On the web the browser's current entry is overwritten for the same
  /// reason, so [back] and the browser's Back both skip the replaced route.
  /// Only a route replaced before the browser was told of it, in the frame it
  /// opened in, gets a new entry: overwriting would lose the one before.
  ///
  /// ```dart
  /// MagicRoute.replace('/home');
  /// ```
  void replace(String path) {
    if (_router == null) {
      throw StateError(
        'Router not initialized. Make sure to use routerConfig with MaterialApp.router first.',
      );
    }

    final String location = _withReadableQuery(path);
    _whenSettled(() => _askingOnce(() => _replace(location)));
  }

  /// [replace], once nothing that closes the top page is still pending.
  void _replace(String path) {
    // The top page makes room by itself; one between it and the shell a
    // page of a branch belongs to does not.
    if (!_uncoverShellOf(path, keep: 1)) return;

    // The entry overwritten has to be the replaced page's own, or the one
    // lost would be the page before it.
    final BuildContext? context = navigatorKey.currentContext;
    if (browserBack == null || context == null || !_isReportedStack()) {
      _disownTop();
      _navigateOnTrail(() => _router!.replace(path));
      return;
    }

    // The browser keeps its Forward entries, and the one before them is now
    // the replacement: a page reopened from there no longer has the page
    // beneath it one step back.
    _ownEntries.removeWhere((key) => !_isInStack(key));
    _navigateOnTrail(
      () => Router.neglect(context, () => _router!.replace(path)),
      overwrites: true,
    );
  }

  // ---------------------------------------------------------------------------
  // Parameter Access
  // ---------------------------------------------------------------------------

  /// Get a path parameter from the current route.
  ///
  /// Reads the state of the page whose builder ran last, which is not always
  /// the page on screen: across layout shells a pushed page is built before the
  /// shell underneath, so this answers with the page UNDER it. Code that has a
  /// [BuildContext] should use [pathParameterOf]; this stays for code that has
  /// none (a controller, a middleware).
  ///
  /// ```dart
  /// // For route '/users/:id', accessing '/users/42':
  /// final id = MagicRouter.instance.pathParameter('id'); // '42'
  /// ```
  String? pathParameter(String key) {
    return _currentState?.pathParameters[key];
  }

  /// Get a query parameter from the current route.
  ///
  /// Shares [pathParameter]'s limit: it answers for the page built last. Use
  /// [queryParameterOf] where a [BuildContext] is at hand.
  ///
  /// ```dart
  /// // For '/search?q=flutter':
  /// final query = MagicRouter.instance.queryParameter('q'); // 'flutter'
  /// ```
  String? queryParameter(String key) {
    return _currentState?.uri.queryParameters[key];
  }

  /// Get a path parameter from the route page that [context] sits in.
  ///
  /// Unlike [pathParameter], this answers for the page the widget belongs to,
  /// not the page whose builder ran last. A page pushed across layout shells is
  /// built before the shell underneath is rebuilt, so the static reader hands
  /// the pushed page the parameters of the page under it.
  ///
  /// ```dart
  /// @override
  /// void didChangeDependencies() {
  ///   super.didChangeDependencies();
  ///   _id = MagicRouter.instance.pathParameterOf(context, 'id');
  /// }
  /// ```
  ///
  /// Call it from `didChangeDependencies` or `build`, never `initState`: it
  /// subscribes [context] to the router, which a context that is still being
  /// created cannot do.
  ///
  /// A page on its way out goes on answering with the values it last had.
  /// `GoRouterState.of` can freeze the app inside a layout, so prefer this one.
  ///
  /// Throws a [GoError] when no router page sits above [context] (a widget
  /// pumped on its own). There is no fallback to [pathParameter]: that is the
  /// wrong page's value, and a caller that has no [BuildContext] should use
  /// [pathParameter] on purpose.
  String? pathParameterOf(BuildContext context, String key) {
    return _stateOf(context).pathParameters[key];
  }

  /// Get a query parameter from the route page that [context] sits in.
  ///
  /// The query counterpart of [pathParameterOf], with the same contract: call
  /// it from `didChangeDependencies` or `build`, and it throws a [GoError]
  /// outside a router page rather than reading [queryParameter].
  String? queryParameterOf(BuildContext context, String key) {
    return _stateOf(context).uri.queryParameters[key];
  }

  /// The state of the page [context] sits in. go_router's own lookup is left
  /// for a context outside every page, which it answers with a [GoError].
  GoRouterState _stateOf(BuildContext context) =>
      PageStateScope.maybeOf(context) ?? GoRouterState.of(context);

  /// Get the current route location (path + query string).
  ///
  /// Returns `null` if no route state is available yet.
  ///
  /// ```dart
  /// final location = MagicRouter.instance.currentLocation;
  /// // e.g. '/invitations/abc123/accept'
  /// ```
  String? get currentLocation => _currentState?.uri.toString();

  /// The location (path and query, encoded) of the page on top of the stack, a
  /// pushed page included.
  ///
  /// [currentLocation] names the page built last: over a layout that can be
  /// the page beneath a pushed one, and it changes only when a page builds.
  /// This one changes the moment a navigation is applied. That is before the
  /// call returns, with two exceptions: every navigation away from a page with
  /// an exit guard (`canDismiss`), a push included, is applied a moment later,
  /// and on the web a `back()` waits for the browser, and so does a navigation
  /// asked for meanwhile.
  ///
  /// It is null before the first page is open, and while the `redirectTarget`
  /// of a middleware runs it still names the page being left. A dialog or sheet
  /// opened with `showDialog`, `Magic.dialog` or the like has no location and
  /// changes nothing here; a route declared with `.overlay()` has one.
  ///
  /// It does not identify a page instance: the same location opened again
  /// compares equal, so a screen checks `mounted` as well.
  ///
  /// ```dart
  /// final String? from = MagicRouter.instance.topLocation;
  /// final bool isOutdated = await check();
  /// if (isOutdated && mounted && MagicRouter.instance.topLocation == from) {
  ///   MagicRoute.push('/update');
  /// }
  /// ```
  String? get topLocation => _topLocation();

  /// Get the [RouteDefinition] resolved for the current location.
  ///
  /// Returns `null` when no route has resolved yet (the router has not
  /// been built, or the initial route has not finished its first build
  /// pass). Updates reactively as navigation advances — every successful
  /// `_buildGoRoute` page builder records the active definition before
  /// rendering the page.
  ///
  /// Consumers (e.g. the tapir middleware enricher) use this to walk the
  /// active route's `middlewares` list without depending on the private
  /// router state.
  ///
  /// ```dart
  /// final route = MagicRouter.instance.currentRoute;
  /// final names = route?.middlewares ?? const [];
  /// ```
  RouteDefinition? get currentRoute => _currentRoute;

  /// Get the current route path (without query string).
  ///
  /// Returns `null` if no route state is available yet.
  ///
  /// ```dart
  /// final path = MagicRouter.instance.currentPath;
  /// // e.g. '/profile'
  /// ```
  String? get currentPath => _currentState?.uri.path;

  // ---------------------------------------------------------------------------
  // Intended URL (Redirect-After-Login)
  // ---------------------------------------------------------------------------

  /// Save an intended URL before redirecting to login.
  ///
  /// Call this in auth middleware before sending the user to the login page.
  /// After successful login, use [pullIntendedUrl] to redirect back.
  ///
  /// ```dart
  /// MagicRouter.instance.setIntendedUrl('/invitations/abc/accept');
  /// MagicRoute.to('/auth/login');
  /// ```
  void setIntendedUrl(String url) => _intendedUrl = url;

  /// Get and clear the intended URL (one-time read).
  ///
  /// Returns `null` if no intended URL was saved.
  /// The URL is cleared after reading to prevent stale redirects.
  ///
  /// ```dart
  /// final intended = MagicRouter.instance.pullIntendedUrl();
  /// MagicRoute.to(intended ?? '/');
  /// ```
  String? pullIntendedUrl() {
    final url = _intendedUrl;
    _intendedUrl = null;
    return url;
  }

  /// Whether there is a pending intended URL.
  bool get hasIntendedUrl => _intendedUrl != null;

  /// Get all path parameters.
  Map<String, String> get pathParameters {
    return _currentState?.pathParameters ?? {};
  }

  /// Get all query parameters.
  Map<String, String> get queryParameters {
    return _currentState?.uri.queryParameters ?? {};
  }

  // ---------------------------------------------------------------------------
  // History
  // ---------------------------------------------------------------------------

  /// The number of entries in the navigation history.
  ///
  /// Primarily exposed for testing purposes.
  int get historyDepth => _history.length;

  /// Record a location in the navigation history.
  ///
  /// Deduplicates consecutive identical entries and evicts the oldest
  /// entry when the history exceeds [_maxHistorySize].
  void _recordHistory(String location) {
    if (_history.isNotEmpty && _history.last == location) {
      return;
    }

    if (_history.length >= _maxHistorySize) {
      _history.removeAt(0);
    }

    _history.add(location);
  }

  // ---------------------------------------------------------------------------
  // Title Management
  // ---------------------------------------------------------------------------

  /// Where [context] sits: the key of its page and whether that page is in a
  /// branch.
  ///
  /// The page of a `Navigator` an app nests in a page is not one of the
  /// router's, so the page around it counts. A dialog or a sheet has none
  /// either and belongs to the page on top as it opens. The key is null
  /// outside the router's navigators.
  @internal
  ({LocalKey? page, bool isInBranch}) titlePlaceOf(BuildContext context) {
    final Set<NavigatorState?> branches = {
      if (_hasBranches)
        for (final shell
            in _router!.configuration.routes.whereType<BranchedShellRoute>())
          for (final branch in shell.branches) branch.navigatorKey.currentState,
    };
    final Set<NavigatorState?> navigators = {
      ...branches,
      navigatorKey.currentState,
      if (_router case final GoRouter router)
        for (final RouteMatchBase match
            in router.routerDelegate.currentConfiguration.matches)
          if (match is ShellRouteMatch) match.navigatorKey.currentState,
    };

    BuildContext place = context;
    NavigatorState? navigator = place.findAncestorStateOfType<NavigatorState>();
    while (navigator != null && !navigators.contains(navigator)) {
      place = navigator.context;
      navigator = place.findAncestorStateOfType<NavigatorState>();
    }
    if (navigator == null) return (page: null, isInBranch: false);

    return (
      page: switch (ModalRoute.settingsOf(place)) {
        Page(:final LocalKey key) => key,
        _ => _topPage?.$1,
      },
      isInBranch: branches.contains(navigator),
    );
  }

  /// Set the title of the `MagicTitle` [owner], or drop it when [title] is
  /// null; [page] and [isInBranch] are its [titlePlaceOf].
  ///
  /// It shows as [_titleOnTop] decides: now, or once its page is on top.
  @internal
  void setTitleOverride(
    String? title, {
    required LocalKey? page,
    required bool isInBranch,
    required Object owner,
  }) {
    _noteTitleByHand(_topPage);

    final _Title? replaced = _titles.remove(owner);
    if (title != null) {
      _titles[owner] = (
        page: page,
        branches: {...?replaced?.branches, ?_branchShownBy(page)},
        isInBranch: isInBranch,
        title: title,
      );
    }
    _showTitle();
  }

  /// The branch the layout whose page is keyed [page] shows, on screen or
  /// covered, or null when [page] is not that of a layout with branches.
  GlobalKey<NavigatorState>? _branchShownBy(LocalKey? page) {
    if (!_hasBranches) return null;

    return _router!.routerDelegate.currentConfiguration.matches
        .whereType<ShellRouteMatch>()
        .where(
          (shell) => shell.route is BranchedShellRoute && shell.pageKey == page,
        )
        .firstOrNull
        ?.navigatorKey;
  }

  /// Follow the stack the delegate just took: its page on top decides the
  /// title.
  void _followTopPage() {
    final RouteMatch? match =
        _router!.routerDelegate.currentConfiguration.lastOrNull;
    if (match == null) return;

    // A title set by hand before the first page opened is that page's.
    final _PageId top = (match.pageKey, match.matchedLocation);
    _noteTitleByHand(_topPage ?? top);
    _topPage = top;
    // Once the stack is built: a `back()` in this frame may bring a page back
    // that never unmounted and so does not set its title again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_router != null) _forgetClosedPages();
    });

    TitleManager.instance.setRouteTitle(_definitionOf(match.route)?.routeTitle);
    _showTitle();
  }

  /// Keep a title set by hand since [_showTitle] ran for [page], the one on top
  /// meanwhile.
  ///
  /// `MagicRoute.setTitle()` hands it to [TitleManager] with no owner. No title
  /// there means that [page] has none by hand, or that it was cleared.
  void _noteTitleByHand(_PageId? page) {
    final TitleManager titles = TitleManager.instance;
    if (page == null || titles.overrideOwner != null) return;

    _titles.remove(page);
    final String? title = titles.overrideTitle;
    if (title == null) return;

    _titles[page] = (
      page: page.$1,
      branches: const {},
      isInBranch: false,
      title: title,
    );
  }

  /// Forget the title set by hand of every page that is neither in the stack
  /// nor kept in a hidden branch.
  void _forgetClosedPages() {
    final Set<_PageId> open = {
      ..._pageIdsOf(_router!.routerDelegate.currentConfiguration),
      // Only the pages in the branch are kept with it, not those beneath.
      for (final RouteMatchList kept in _branchPlaces.values)
        ..._pageIdsOf(kept, within: _branchedShellIn(kept)!.route),
    };
    _titles.removeWhere(
      (owner, _) => owner is _PageId && !open.contains(owner),
    );
  }

  /// Every page of [stack], bottom first, or of the shell [within] in it.
  static List<_PageId> _pageIdsOf(
    RouteMatchList stack, {
    ShellRouteBase? within,
  }) => [
    for (final (RouteMatch match, _) in _pagesOf(stack, within: within))
      (match.pageKey, match.matchedLocation),
  ];

  /// The title that goes over the route's: the one set last on the page on top,
  /// else the one of its layout, else the one of a `MagicTitle` around the
  /// router.
  ///
  /// A layout with branches titles only those it showed as its title was set.
  MapEntry<Object, _Title>? _titleOnTop() {
    MapEntry<Object, _Title>? last(bool Function(_Title title) isWanted) =>
        _titles.entries.where((entry) => isWanted(entry.value)).lastOrNull;

    final _PageId? top = _topPage;
    if (top != null) {
      // A title set by hand names one page, and the next one of the same route
      // has the same key.
      final ofPage = _titles.entries
          .where(
            (entry) =>
                entry.value.page == top.$1 &&
                (entry.key is! _PageId || entry.key == top),
          )
          .lastOrNull;
      if (ofPage != null) return ofPage;
    }

    final RouteMatchBase? base =
        _router?.routerDelegate.currentConfiguration.matches.lastOrNull;
    if (base is ShellRouteMatch) {
      final bool hasBranches = base.route is BranchedShellRoute;
      final ofLayout = last(
        (title) =>
            title.page == base.pageKey &&
            (!hasBranches || title.branches.contains(base.navigatorKey)),
      );
      if (ofLayout != null) return ofLayout;
    }

    return last((title) => title.page == null);
  }

  /// Hand [_titleOnTop] to [TitleManager], unless it shows already.
  void _showTitle() {
    final TitleManager titles = TitleManager.instance;
    final MapEntry<Object, _Title>? shown = _titleOnTop();
    if (titles.overrideOwner == shown?.key &&
        titles.overrideTitle == shown?.value.title) {
      return;
    }

    // Without a page there is none to keep a title set by hand for.
    if (shown == null && _topPage == null && titles.overrideOwner == null) {
      return;
    }

    titles.setOverride(shown?.value.title, owner: shown?.key);
  }

  /// Called when the router delegate notifies of a route change.
  ///
  /// Every title is decided here and not where a page builds: the page beneath
  /// a closed one does not build again, and one beneath a pushed page may build
  /// after it.
  void _onRouteChanged() {
    _landedStep = null;
    _shownChanges = _askedChanges;
    _keepHeldStack();
    // The page this stack opens takes a tapped card as it is built; after
    // that frame the card opens nothing.
    GrowOriginState.expireAfterFrame();
    _dropRefusedPages();
    _forgetRefusedInStack();
    _followBranches();
    _followTopPage();
    ScreenOrientation.followRoute(_orientationsOnTop());

    _recordLinkedFrom();
    _disownUnreported();
    _heldStack = _router!.routerDelegate.currentConfiguration;
  }

  /// The orientation policy of the page on top. A sheet that names none is no
  /// page of its own here, so the one beneath it answers.
  Orientations? _orientationsOnTop() {
    final RouteMatchList stack = _router!.routerDelegate.currentConfiguration;
    for (final (RouteMatch page, Uri _) in _pagesOf(stack).reversed) {
      final RouteDefinition? definition = _definitionOf(page.route);
      final Orientations? policy = definition?.declaredOrientations;
      if (policy != null || definition?.isOverlay != true) return policy;
    }

    return null;
  }

  /// Give the delegate back the stack it held, when the one it took is a copy
  /// of it read from the entry the router already reported.
  ///
  /// A refresh, for a changed auth state, decodes the stack from that entry
  /// into new matches and applies them at once, while the navigators show the
  /// pages of the matches before until the next frame. A pop in between names
  /// a match the copy does not hold: nothing is removed, the same stack is
  /// restored, and the popped page is back, under a navigator key that is
  /// still in the tree when it lies in a layout.
  void _keepHeldStack() {
    final GoRouterDelegate delegate = _router!.routerDelegate;
    final RouteMatchList taken = delegate.currentConfiguration;
    if (identical(taken, _heldStack) ||
        _heldStack.isEmpty ||
        _isNavigationUnreported) {
      return;
    }

    final RouteInformation entry = _router!.routeInformationProvider.value;
    if (_isInEntry(_heldStack, entry) && _isInEntry(taken, entry)) {
      delegate.currentConfiguration = _heldStack;
      _stackRestores.value++;
    }
  }

  /// Give up every page's claim to its browser entry when the browser is on
  /// one that does not hold the stack.
  ///
  /// While that entry is one already reported, this is a change the app made
  /// without a push (a pop in the app, or a redirect), or a Back or Forward
  /// stopped by a guard that threw, unless [_isOnEntryBeneathTop]. The stack
  /// is reported as a NEW entry after the browser's, so the entry before no
  /// longer holds the stack beneath any page, and no page may step back into
  /// it.
  void _disownUnreported() {
    if (browserBack == null ||
        _router!.routeInformationProvider.value.state
            is RouteInformationState ||
        _isReportedStack()) {
      return;
    }

    _ownEntries.clear();
    _lastOwnedPush = null;
  }

  /// Record the page a platform link was opened from, when the link missed.
  ///
  /// The platform's own navigation replaces the stack and records nothing. A
  /// missed link used to leave the page showing, so the not-found page that
  /// replaces it has to lead back there.
  void _recordLinkedFrom() {
    final String? from = _linkedFrom;
    _linkedFrom = null;
    if (from == null || from == _topLocation()) return;

    final RouteMatch? top =
        _router!.routerDelegate.currentConfiguration.lastOrNull;
    if (top?.route is NotFoundGoRoute) _recordHistory(from);
  }

  // ---------------------------------------------------------------------------
  // Reset (Testing)
  // ---------------------------------------------------------------------------

  /// Reset the router (useful for testing).
  static void reset() {
    _instance?._router?.routerDelegate.removeListener(
      _instance!._onRouteChanged,
    );
    // Dispose the GoRouter so it releases its internal subscription to the
    // refreshListenable (the auth state notifier). Dropping the reference alone
    // would leak that listener on the long-lived notifier, and the orphaned
    // router would keep reacting to auth changes.
    _instance?._router?.dispose();
    _instance?._refreshSignal?.dispose();
    _instance?._branchOpenings.dispose();
    _instance?._stackRestores.dispose();
    _instance?._routes.clear();
    _instance?._layouts.clear();
    _instance?._notFoundRoute = null;
    final PlatformLinkObserver? linkObserver = _instance?._linkObserver;
    if (linkObserver != null) {
      WidgetsBinding.instance.removeObserver(linkObserver);
    }
    _instance?._shellSlotByWidgetType.clear();
    _instance?._reportedDuplicateShells.clear();
    _instance?._observers.clear();
    _instance?._router = null;
    _instance?._currentRoute = null;
    _instance?._isBuilt = false;
    _instance?._intendedUrl = null;
    _instance?._history.clear();
    _instance?._pendingOverlay = null;
    _instance?._pendingBase = null;
    _instance?._overlayGoRoutes.clear();
    _instance?._exitGuards.clear();
    _instance?._stepTimer?.cancel();
    // Set by `_buildRouter` on a static, so it outlives the instance; back to
    // go_router's default with the rest of the router's state.
    GoRouter.optionURLReflectsImperativeAPIs = false;
    TitleManager.reset();
    _instance = null;
  }
}

/// A page of the stack: its key and its matched location. go_router gives
/// `/items/1` and `/items/2` the same key, and they are two pages.
typedef _PageId = (LocalKey, String);

/// How a layout on screen was opened.
class _LayoutOpening {
  _LayoutOpening(this.route);

  /// The route of the page it was opened with.
  final RouteDefinition? route;

  /// Finds the page of the layout in the tree.
  final GlobalKey scope = GlobalKey();

  /// Whether that page is mounted and stays. One that is not mounted yet has
  /// no state a new answer could cost.
  bool get isOpen {
    final BuildContext? mounted = scope.currentContext;

    return mounted != null && !LayoutShellRoute.isLeaving(mounted);
  }
}

/// A title and where it belongs.
///
/// `page` is the key of its page, or null outside the router. `branches` are
/// those a layout that declares some showed as its title was set. `isInBranch`
/// marks a `MagicTitle` that goes with the signed-in person, as the branch
/// around it does.
typedef _Title = ({
  LocalKey? page,
  Set<GlobalKey<NavigatorState>> branches,
  bool isInBranch,
  String title,
});

/// The router's refresh signal: every change of [_source], but for those made
/// while it is held.
class _RefreshSignal extends ChangeNotifier {
  _RefreshSignal(this._source) {
    _source.addListener(_pass);
  }

  final Listenable _source;

  /// Whether a change is dropped, because the pages it would ask are being
  /// asked already.
  bool isHeld = false;

  /// How many changes there were, the held ones included.
  int get changes => _changes;
  int _changes = 0;

  void _pass() {
    _changes++;
    if (!isHeld) notifyListeners();
  }

  @override
  void dispose() {
    _source.removeListener(_pass);
    super.dispose();
  }
}

// ---------------------------------------------------------------------------
// Middleware Guard Widget
// ---------------------------------------------------------------------------

/// A widget that runs middleware before showing the route content.
///
/// This handles async middleware execution and either shows the
/// page content or blocks/redirects based on middleware results.
class _MiddlewareGuard extends StatefulWidget {
  final RouteDefinition route;
  final Map<String, String> pathParameters;

  /// The key of the page in the router's stack.
  final LocalKey pageKey;

  const _MiddlewareGuard({
    super.key,
    required this.route,
    required this.pathParameters,
    required this.pageKey,
  });

  @override
  State<_MiddlewareGuard> createState() => _MiddlewareGuardState();
}

class _MiddlewareGuardState extends State<_MiddlewareGuard> {
  /// Whether the middleware let the page through, or null while one is asked.
  bool? _isAllowed;

  /// Counts the runs, so a late answer of an earlier one is dropped.
  int _run = 0;

  final MagicRouter _magic = MagicRouter.instance;

  @override
  void initState() {
    super.initState();
    _magic._branchOpenings.addListener(_runWhenOpenedAgain);
    _magic._stackRestores.addListener(_drawAgain);
    _askAtOnce();
  }

  void _drawAgain() => setState(() {});

  /// Take the answers the middleware have without waiting, in the frame that
  /// mounts the page, and wait for the rest from the first one that has none.
  void _askAtOnce() {
    final List<MagicMiddleware> middlewares = _middlewares();
    for (int index = 0; index < middlewares.length; index++) {
      final bool? answer = middlewares[index].handleSync();
      if (answer == null) {
        _runMiddleware(middlewares.sublist(index));
        return;
      }
      if (!answer) {
        _isAllowed = false;
        return;
      }
    }
    _isAllowed = true;
  }

  /// The global middleware, then the route's own.
  List<MagicMiddleware> _middlewares() {
    // No guard against `resolveAll` throwing here, deliberately. The router
    // validates every registered route's middleware when it builds
    // (`_assertMiddlewareResolvable`), so an unresolvable entry stops the app
    // at `Magic.init` and never reaches a navigation. A `try` here would be
    // handling a case that cannot occur, and a first version of this change
    // shipped one before the bootstrap check existed.
    //
    // "Every" is load-bearing and was briefly untrue: the check walked
    // `_routes`, and a route inside `MagicRoute.group(layout: ...)` lives in
    // the layout's children instead, so exactly the routes a shell or tab
    // layout holds could still arrive here unresolvable.
    return <MagicMiddleware>[
      ...Kernel.globalMiddleware,
      ...Kernel.resolveAll(widget.route.middlewares),
    ];
  }

  @override
  void dispose() {
    _magic._branchOpenings.removeListener(_runWhenOpenedAgain);
    _magic._stackRestores.removeListener(_drawAgain);
    super.dispose();
  }

  /// Runs the middleware again when a branch opened with this page on top.
  ///
  /// The page keeps showing until the answer: it was shown to the same person
  /// before, and hiding it would lose the state its branch is kept for.
  void _runWhenOpenedAgain() {
    final RouteMatch? top =
        _magic._router?.routerDelegate.currentConfiguration.lastOrNull;
    if (top?.pageKey != widget.pageKey ||
        ValueKey<String>(top!.matchedLocation) != widget.key) {
      return;
    }

    _runMiddleware(_middlewares());
  }

  Future<void> _runMiddleware(List<MagicMiddleware> middlewares) async {
    final int run = ++_run;

    // `handle` may navigate, which it cannot while the page is being built. A
    // microtask runs after that frame; a timer would not fire before a test's
    // `pumpAndSettle` returns, with nothing drawn to keep it pumping.
    await Future<void>.microtask(() {});

    final bool allowed = await Kernel.execute(middlewares);

    if (mounted && run == _run) {
      setState(() => _isAllowed = allowed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_isAllowed) {
      null => _magic.pendingPage?.call(context) ?? const SizedBox.shrink(),
      // Blocked: the middleware that refused redirects, if anything does.
      false => const SizedBox.shrink(),
      true => widget.route.buildWidget(widget.pathParameters),
    };
  }
}
