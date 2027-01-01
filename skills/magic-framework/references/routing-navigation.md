# Routing & Navigation

Comprehensive guide to route registration, context-free navigation, middleware, transitions, and persistent layouts in the Magic framework.

## Contents

- [Route Registration](#route-registration)
- [Fluent Route Definition API](#fluent-route-definition-api)
- [Route Groups](#route-groups)
- [Resource Routes (ResourceController)](#resource-routes-resourcecontroller)
- [Persistent Layouts (Shell Routes)](#persistent-layouts-shell-routes)
- [Not-Found Page](#not-found-page)
- [Route Transitions](#route-transitions)
- [Stacking and the Back Button](#stacking-and-the-back-button)
- [Bottom Sheet Routes](#bottom-sheet-routes)
- [Screen Orientation](#screen-orientation)
- [Context-Free Navigation](#context-free-navigation)
- [Path & Query Parameters](#path--query-parameters)
- [Named Routes](#named-routes)
- [Intended URL (Redirect-After-Login Pattern)](#intended-url-redirect-after-login-pattern)
- [Middleware Pipeline](#middleware-pipeline)
- [RouteServiceProvider Pattern](#routeserviceprovider-pattern)
- [Router Configuration](#router-configuration)
- [Key Patterns](#key-patterns)
- [URL Strategy (Web)](#url-strategy-web)
- [Navigator Observers](#navigator-observers)
- [Page Titles](#page-titles)
- [Gotchas](#gotchas)

## Route Registration

Routes are registered using the `MagicRoute.page()` method. Each route maps a path to a widget builder function.

```dart
import 'package:magic/magic.dart';

// Simple route
MagicRoute.page('/', () => HomePage());

// Route with path parameters (accessed via handler signature)
MagicRoute.page('/users/:id', (id) => UserPage(id: id));

// Fluent API for advanced configuration
MagicRoute.page('/dashboard', () => DashboardPage())
    .name('dashboard')
    .middleware(['auth'])
    .transition(RouteTransition.fade);
```

Path parameters are injected directly into the handler function signature. The framework matches parameter count and passes them in order.

```dart
// Single parameter
MagicRoute.page('/posts/:id', (id) => PostPage(id: id));

// Multiple parameters
MagicRoute.page('/users/:userId/posts/:postId', (userId, postId) {
  return PostDetailPage(userId: userId, postId: postId);
});
```

## Fluent Route Definition API

After calling `MagicRoute.page()`, chain these methods:

| Method | Purpose | Example |
|--------|---------|---------|
| `.name(String)` | Assign a name for named navigation | `.name('users.show')` |
| `.title(String)` | Set page title (document.title on web, app switcher on mobile) | `.title('Dashboard')` |
| `.middleware(List<dynamic>)` | Attach middleware (aliases or factories) | `.middleware(['auth', 'admin'])` |
| `.transition(RouteTransition)` | Set page transition animation | `.transition(RouteTransition.slideUp)` |
| `.stacked([bool])` | Push instead of replacing the stack, so the route can be popped | `.stacked()` |
| `.branch(String)` | Keep the page in this tab of a layout with `branches:`, whatever its path | `.branch('/library')` |
| `.swipeBack(bool)` | Allow or refuse the platform back gesture on this route | `.swipeBack(false)` |
| `.overlay(base:, canDismiss:)` | Open as a bottom sheet (or a dialog, per `MagicRoute.useOverlayPresentation`) over `base`, with its own URL | `.overlay(base: '/stock')` |

## Route Groups

Group related routes to share a prefix, middleware, or layout.

```dart
MagicRoute.group(
  prefix: '/admin',
  middleware: ['auth', 'admin'],
  routes: () {
    MagicRoute.page('/', () => AdminDashboard());
    MagicRoute.page('/users', () => AdminUsersPage());
    MagicRoute.page('/settings', () => AdminSettingsPage());
  },
);
```

Nested groups combine their prefixes and middleware:

```dart
MagicRoute.group(
  prefix: '/api',
  routes: () {
    MagicRoute.group(
      prefix: '/v1',
      middleware: ['api-auth'],
      routes: () {
        MagicRoute.page('/status', () => ApiStatusPage()); // /api/v1/status
      },
    );
  },
);
```

### Route Group Options

| Option | Type | Purpose |
|--------|------|---------|
| `prefix` | `String?` | URL prefix for all routes in the group |
| `middleware` | `List<dynamic>` | Middleware applied to all routes |
| `as` | `String?` | Named prefix (e.g., 'admin.') for route names |
| `layout` | `Widget Function(Widget)` | Persistent shell layout for grouped routes |
| `layoutId` | `String?` | Groups sharing a `layoutId` share one `ShellRoute`; without one, or with a different one, the group is a separate shell |
| `branches` | `List<String>` | The tabs of the layout, each the path of its first page, in tab order; every tab keeps its pages and scroll offset; needs `layout:`; declare it on one group of a `layoutId` |
| `wrapPage` | `Widget Function(Widget page, GoRouterState state)?` | Wraps each page of the layout inside its own route with that page's state; merged groups share the first one declared; overlays are not wrapped |
| `clipBehavior` | `Clip` | How the shell's navigator clips its pages, default `Clip.hardEdge` (go_router's); `Clip.none` lets a page paint past a layout sized to its content, such as a focus ring on a card's edge; merged groups take the first group's clip |
| `transparentPages` | `bool` | Draw the layout's pages over it with a transparent `Material` instead of the opaque page ground, for a layout that paints a backdrop; default `false`; merged groups are see-through when any group asks; an animated push inside shows the outgoing page through until it ends; needs `layout:` |
| `routes` | `void Function()` | Callback to register child routes |

## Resource Routes (ResourceController)

`MagicRoute.resource(name, controller, {only, except})` auto-wires up to four canonical GET routes to a controller that mixes in `ResourceController`. Each generated `RouteDefinition` gets an auto-assigned `{slug}.{method}` name and title (slug is the normalized `name`, so a nested path like `/admin/users` produces `admin/users.index`).

```dart
static List<RouteDefinition> MagicRoute.resource(
  String name,
  ResourceController controller, {
  List<String>? only,      // whitelist of methods
  List<String>? except,    // blacklist of methods
});
```

### Generated routes

| Path | HTTP-style method | ResourceController hook |
|------|-------------------|-------------------------|
| `GET /{name}` | `index` | `Widget index()` |
| `GET /{name}/create` | `create` | `Widget create()` |
| `GET /{name}/:id` | `show` | `Widget show(String id)` |
| `GET /{name}/:id/edit` | `edit` | `Widget edit(String id)` |

### ResourceController mixin

```dart
mixin ResourceController {
  /// Override to expose only a subset. Default: {'index', 'create', 'show', 'edit'}.
  Set<String> get resourceMethods => const {'index', 'create', 'show', 'edit'};

  Widget index() => throw UnimplementedError();
  Widget create() => throw UnimplementedError();
  Widget show(String id) => throw UnimplementedError();
  Widget edit(String id) => throw UnimplementedError();
}
```

### Usage

```dart
class UserRoutes with ResourceController {
  @override Set<String> get resourceMethods => {'index', 'create', 'show', 'edit'};
  @override Widget index() => const UserListView();
  @override Widget create() => const UserCreateView();
  @override Widget show(String id) => UserShowView(id: id);
  @override Widget edit(String id) => UserEditView(id: id);
}

// In RouteServiceProvider.register():
MagicRoute.resource('users', UserRoutes());                         // all four methods
MagicRoute.resource('posts', PostRoutes(), only: ['index', 'show']); // read-only
MagicRoute.resource('teams', TeamRoutes(), except: ['edit']);       // all except edit
```

Resolution rules:
- `name` is normalized: collapses repeated slashes, strips leading/trailing slashes.
- `only` / `except` narrow the set further, but only **within** `resourceMethods` (so a controller that lists `['index', 'show']` cannot expose `edit` even via `only`).
- Unknown method names in `only` or `except` throw `ArgumentError` at registration time, not at navigation.

## Persistent Layouts (Shell Routes)

Use layouts to maintain persistent UI (tabs, navigation rails, sidebars) while child routes change.

### Via Route Group

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(
    sidebar: NavigationSidebar(),
    child: child,
  ),
  routes: () {
    MagicRoute.page('/dashboard', () => DashboardPage());
    MagicRoute.page('/settings', () => SettingsPage());
  },
);
```

The layout builder receives the child widget and returns the wrapped layout.

Every group with a `layout:` compiles to its own go_router `ShellRoute`. Groups sharing a `layoutId` share one persistent shell; a group without one, or with a different one, is a separate shell even when it builds the same layout widget. Moving between shells rebuilds and re-animates the whole layout, so give every route that shows the same layout one `layoutId`. In debug builds MagicRouter prints once per layout widget type when a group without a `layoutId` builds the same layout widget as another group; two different explicit ids are taken as deliberate.

The layout builder knows only the top page, and during an animated push or pop two pages are on screen. Chrome that differs per page (an offset under a bar only some pages run under) goes in `wrapPage: (page, state) => ...`, which wraps each page inside its own route with its own `GoRouterState`; deciding it in the layout moves the page underneath mid-transition.

### Tabs That Keep Their Place

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(child: child),
  branches: ['/', '/orders', '/settings'], // first page of each tab, in tab order
  routes: () { /* pages */ },
);

// In AppLayout.build:
final MagicShell shell = MagicShell.of(context);
BottomNavigationBar(currentIndex: shell.branch, onTap: shell.open, items: items);
```

- A page, a plugin's under the same `layoutId` included, belongs to the branch with the longest path its own starts with, by whole segments; one no branch claims goes to `'/'`, or to the first branch, but a `.stacked()` one opens with `to()` in the open tab, so `back()` returns there. A branch is the full path of its first page (the group's `prefix` included); one that is not a parameterless, non-overlay page of the shell throws a `StateError` at router build.
- `MagicRoute.page('/history', HistoryPage.new).branch('/library').stacked()` keeps a page with its own address in the tab people reach it from. The argument is the branch as `branches:` spells it. Pages below it (`/history/:id`) follow, unless a longer path claims them or they name a branch themselves. Without `.stacked()` it replaces the tab's pages, so Android back leaves the app. An unknown branch, or the first page of another branch, throws a `StateError` at router build; outside a layout with branches it fails an assertion; an overlay ignores it.
- `shell.open(i)` returns to where the tab was left; on the open tab it closes the pages above the first page. `MagicRoute.to('/orders')` always opens the first page, so a tab bar uses `open`. A `.stacked()` page of another tab opens over the place that tab was left at; `push()` stays in the open tab.
- Kept pages do not remount: `initState` and `RefetchesOnMount` load once, so refresh from a listener. A `NavigatorObserver` hears nothing when a kept tab returns; listen to `MagicRouter.instance.routerConfig.routerDelegate`.
- `mounted` does not mean visible, and `MagicRoute.back()` closes the page on screen, whoever calls it. After an `await`, go back only when `MagicRouter.instance.currentPath` is still what it was before; never close a hidden page with `Navigator.of(context).pop()`.
- Push with `MagicRoute`, never go_router's `context.push()`: over a page or sheet that covers the shell the raw push fails with a duplicate page key.
- All branches are dropped when `SessionScope.identity()` changes (sign-out, another account). On reopening, by the browser's Back too, `redirectTarget` of every kept page is asked before it shows, and after a redirect the tab opens on its first page the next time; `handle()` of the top page runs again while it shows, so a guard that must answer first belongs in `redirectTarget`.
- Android back closes pages of the open tab and leaves the app on its first page. On the web each opened tab is a browser entry.
- A page of a branch opened from an overlay closes the overlay first (`canDismiss` is asked).

### Via Direct Layout Registration

```dart
MagicRoute.layout(
  id: 'main-layout',
  builder: (child) => AppLayout(child: child),
  routes: [
    MagicRoute.page('/dashboard', () => DashboardPage()),
    MagicRoute.page('/profile', () => ProfilePage()),
  ],
);
```

Multiple layout groups with the same ID merge their routes under a single layout shell: children are concatenated in registration order and the first builder wins. A layout without an ID is its own shell. Shells are emitted in registration order of their first group, after every top-level route, and go_router tries them in that order. The routes passed to `MagicRoute.layout` leave the top-level table and live under the layout only; an overlay route in the list opens on the root navigator instead. go_router takes the first match, so a catch-all such as `MagicRoute.page('/:slug', ...)` captures every path it can match that is tried after it: at the top level it shadows every layout page, and last in an app shell it still captures `/login` from a guest shell registered later. Register a catch-all after every route it could shadow, in the last shell tried.

### Above Every Route: `MagicApplication.builder`

A layout belongs to its routes, so a `to()` to an unstacked route outside the group disposes it. For a widget that must survive every navigation (a floating video player whose platform view must never be remounted, a global banner), wrap the router instead:

```dart
MagicApplication(
  builder: (context, child) => Stack(
    children: [
      child!,
      const FloatingPlayer(),
    ],
  ),
)
```

Passed straight to `MaterialApp.builder`: the builder runs inside `Theme`, localizations, `Directionality` and `MediaQuery`, `child` is the `Router` (which builds the root Navigator), and the layer's State survives every `to()`, push and `back()`. From the layer's own context `Navigator.of` and `Overlay.of` find nothing: navigate with `MagicRoute`, open dialogs with `Magic.dialog<T>()` (answer it with `Magic.closeDialog(result)`), and put an `Overlay` inside the layer around any `Tooltip`, `WPopover` or `WSelect`, which throw without one. `Magic.reload()` (and `Lang.setLocale()` without `reload: false`) remounts the layer with a new State. The loading and failure screens before init are not wrapped; null wraps nothing.

## Not-Found Page

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(child: child),
  routes: () {
    MagicRoute.notFound((path) => NotFoundView(path: path)).title('Page not found');
  },
);
```

- The handler gets the asked path (decoded, no query); `MagicRouter.instance.currentLocation` has the whole address.
- Shown for `to()`, a platform link while the app runs and a cold start, under the address asked for. It has no address of its own; web reload, Back and Forward work as on any page.
- `back()` returns to the page before, a platform link included; after a cold start pass `fallback:`.
- Tried after every other route wherever it is registered, sharing the shell of its `layoutId`. The group's `prefix` does not apply; the last registration wins. A catch-all of the app's own (`/:path(.*)`) matches first.
- `.title()`, `.middleware()`, `.transition()`, `.stacked()` and `.branch()` apply. A redirect to another unmatched path opens the page there.
- A miss is logged as a warning by path only. A middleware that throws in `redirectTarget` is logged and does not show the page. With no registration a miss is only logged and the page showing stays.
- With one registered, a missed path loses its repeated and trailing slashes and is matched again (`/a//b` opens `/a/b`); `//gone/x` opens `/gone/x`.
- `/items/%FF` (an escape that is not UTF-8) matches no route, `/items/:id` included: it is a miss as any other, with or without this page. In a query it is read as text (`?q=%FF` is `%FF`) and the page opens. A half-written escape is a literal percent sign (`/items/a%2` opens the item).
- A guard compares `uri.path` or `location`, never `uri.pathSegments`, which throws on such a path (the guard is then logged and asked once more, with the path as `/items/%25FF`).

## Route Transitions

Built-in transition animations via the `RouteTransition` enum:

| Value | Animation | Back gesture |
|-------|-----------|--------------|
| `RouteTransition.none` (default) | No animation (instant page switch) | no |
| `RouteTransition.platform` | The running platform's own | yes |
| `RouteTransition.fade` | Cross-fade effect | no |
| `RouteTransition.slideRight` | Slide in from right, slide out to left | no |
| `RouteTransition.slideUp` | Slide in from bottom | no |
| `RouteTransition.scale` | Scale up with fade | no |
| `RouteTransition.grow` | The tapped `GrowOrigin` grows into the page and it shrinks back; `platform` without one; cross-fade under reduced motion | yes |

```dart
MagicRoute.page('/items/:id', (id) => ItemView(id))
    .stacked()
    .transition(RouteTransition.grow)
    .growMotion(const GrowMotion(duration: Duration(milliseconds: 450))); // optional

GrowOrigin(
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  child: ItemCard(onTap: () => MagicRoute.to('/items/7')),
);
```

Only a pointer tap names the card; the next touch, a navigation that opens another page, or one second without a page forgets it, so navigate before awaiting anything slow. `MagicRouter.instance.growMotion` (`duration`, `reverseDuration`, `reducedDuration`, `curve`, `reverseCurve`, `contentCurve`) is the app-wide motion; `reducedDuration` is the cross-fade under reduced motion, both ways, and null keeps the other two.

```dart
MagicRoute.page('/modal', () => ModalPage())
    .transition(RouteTransition.slideUp);

MagicRoute.page('/details', () => DetailsPage())
    .transition(RouteTransition.slideRight);
```

A layout opened from a page outside it opens as a whole with the `.transition()`, `.growMotion()` and `.swipeBack()` of the route it is opened with (`branches:` too), so a card grows into the layout with its page; no wrapper or route outside the group is needed. It keeps that transition until it closes; pages pushed inside move by their own. A route that declares no transition opens the layout with the platform's page transition, and `defaultTransition` never reaches a layout.

Only `platform` and `grow` carry a gesture. Flutter installs the iOS back-swipe detector inside `CupertinoPageTransition`, so a custom transition on a bare page route never reaches it; `platform` routes through `PageTransitionsTheme` instead and picks up the Cupertino slide plus its swipe on iOS and macOS, predictive back on Android, and the zoom on Windows and Linux.

Override what `platform` looks like on `MagicApplication`, not per route:

```dart
MagicApplication(
  pageTransitionsTheme: const PageTransitionsTheme(
    builders: {
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
    },
  ),
)
```

Applied with `copyWith`, so the `wind_kit` theme is otherwise untouched, and null changes nothing. A per-route value cannot express the case this exists for: the transition is chosen once at registration, and what an app usually wants is the native animation on mobile and none on desktop or web.

A partial map is a partial override. A platform left out of `builders` keeps its own default, so omitting `TargetPlatform.iOS` leaves the Cupertino slide and its swipe in place; what removes the gesture is naming iOS and giving it a different builder.

## Stacking and the Back Button

`MagicRoute.to()` calls `go()`, which REPLACES the Navigator's page list. With one page there is nothing to pop, so there is no swipe, and on Android there is no back button either: Flutter reports `canHandlePop: false` and the embedder unregisters its back callback, so the system back leaves the app.

Mark the routes a reader drills INTO and leave the ones they switch BETWEEN alone, or a re-tapped nav destination grows the stack:

```dart
MagicRoute.page('/monitors', () => MonitorsPage());

MagicRoute.page('/monitors/:id', (id) => MonitorPage(id))
    .stacked()
    .transition(RouteTransition.platform);
```

App-wide defaults, set before the router is built:

```dart
MagicRouter.instance.defaultStacked = true;
MagicRouter.instance.defaultTransition = RouteTransition.platform;
```

The browser's Back and Forward ask the `redirectTarget` of every page in the stack they bring back, pushed ones included, once each and before one shows. A redirect is followed; a guard that throws is logged and the page that was showing stays, as a new browser entry. A guard that changes the auth state on the way has the pages asked again, five times at most, and the page that stays after a throw is asked too. An auth change still asks the page at the base only.

Leave `defaultStacked` off on web: `go()` already gives a working browser Back. A route you do stack still owns the address bar there, because the router turns on go_router's `optionURLReflectsImperativeAPIs`, so a pushed detail page shows its own url and can be deep-linked. That flag covers every push (`MagicRoute.push()`, a go_router `context.push`), and a reload brings back only the path: no go_router `extra`, and no page beneath for `back()` without a `fallback`. On the web `back()` closes a page pushed by `to()` / `MagicRoute.push()` through the browser's own Back rather than adding an entry, so a later browser Back does not reopen it, only while the router can vouch for the entry before (pushed over a reported stack, browser still on that push's entry). `Navigator.pop`/`popUntil`, a go_router `context.push`, two pushes in one frame, and anything after an in-app close close the old way and add an entry. No route gets an `onExit` for this.

`back()` still prefers the native pop (after the web step back above), so the history fallback keeps covering unstacked routes. A second `back()` before the browser answers a step back does nothing, and a `to()`/`push()`/`replace()` issued meanwhile waits for it.

`back()` goes by the stack about to be shown, not by the screen: in the same frame it takes back the last `to()`/`push()` before that page builds, with no browser entry, and a navigation still waiting (a `canDismiss` page on top, a step back the browser has not answered) never runs. A dialog, sheet or menu that is not a route is closed first, on the web too. A `Magic.loading()` overlay goes together with the page, and `Magic.closeLoading()` after it does nothing; `Magic.closeDialog()` after it would close a page.

On the web the browser's Back and Forward, and a `back()`/`backTo()` that steps the browser back, ask the `redirectTarget` of every page they bring back before one shows. A guard that throws keeps the page on screen, and `back()` can be called again. On a phone `back()` asks the page at the base only, and `backTo()` to a page in the stack, a swipe or `Navigator.pop` asks nothing.

`toNamed()` resolves the name to a location and hands it to `to()`, so a stacked route pushes whichever verb reaches it. The page type is `MagicPlatformPage`, exported for a type check and never constructed by hand.

Navigating to the path you are already on turns on the query: naming none is a re-tapped destination and does nothing, and naming one swaps the top page while the stack under it survives.

The swap REBUILDS the screen rather than remounting it, which is what a query change does everywhere in Magic: go_router keys a page on the matched path and the query is not part of it. So read the query in `build()`, never in `initState()`, and do not register the page as a `const` widget, or nothing rebuilds at all.

`swipeBack(false)` refuses the gesture ALONE; the route is still popped by Android back, by your own chrome and by `back()`. Use `PopScope` when the route should not be left at all, which Flutter's gesture already honours.

A drawer and the swipe do not fight over the left edge: the gesture is refused on a route with nothing under it, so the detector never enters the arena on the drawer's own screen.

## Bottom Sheet Routes

```dart
MagicRoute.page('/stock', () => StockPage());
MagicRoute.page('/stock/add', () => AddItemSheet())
    .title('Add item')
    .overlay(base: '/stock', canDismiss: () => !form.isDirty);
```

- `to()` always pushes the sheet over the page on screen, including from a deep link handler or a post-login intended-URL redirect; `back()`, Android back and browser Back return to that page with its state. The address bar shows the sheet's URL.
- A replacing arrival (initial location, platform route information such as a reload, go_router `go()`) builds `base` first, then pushes the sheet in the next frame. `MagicRoute.replace(overlay)` is not a cold entry (it can replace the only page).
- `base` is the full path of a registered page route (group prefix included). Parameters are allowed and filled from the overlay location, so the overlay path must declare them all (`/locations/:id/count` over `/locations/:id`). Unknown base, overlay base, or a missing parameter throws a `StateError` when the router builds.
- `canDismiss` is asked before every close (scrim, drag, system back, browser Back, `back()`, a `to()` that replaces the stack; a `to()` to a `stacked()` route pushes over the sheet and asks nothing); `false` turns scrim and drag off and keeps the sheet. A drag allowed before the guard turned slides back up. A refused browser Back keeps the sheet and its URL.
- Web history: a cold load on the sheet's URL leaves `[base, sheet]`, so Back #1 closes the sheet and Back #2 leaves, best effort until the user interacts (Chrome's Back button may skip a script-added entry); a reload with the sheet open leaves `base` twice. Closing with `MagicRoute.back()`, the scrim or a drag steps the browser back; `Navigator.pop` adds an entry, so close a sheet with `MagicRoute.back()` and leave it with `MagicRoute.back(); MagicRoute.to(...)`. A panel's `PopScope(canPop: false)` keeps a scrim tap or Escape off the browser; a `DraggableScrollableSheet` closing at its min extent adds an entry. A query swap gives up the page's claim (a `replace()` keeps it: it overwrites the entry); a step back unanswered for 1 s is given up and the page stays.
- A guarded sheet has a go_router `onExit` on every platform: never `popUntil` over it (it does not terminate), and a navigation issued while it is on top runs one event later.
- Frame only: a `ModalBottomSheetRoute` on the ROOT navigator, `backgroundColor: Colors.transparent`, `isScrollControlled: true`, no drag handle, no safe area, no `constraints` (M3 640dp cap). Same frame as `showModalBottomSheet(..., useRootNavigator: true)`, so a self-styled panel (`MSBottomSheet`) gets the same frame by URL or by hand. No captured themes: the sheet inherits app-level themes, not a layout's local `Theme`/`DefaultTextStyle`. Do not wrap the panel in a `Scaffold`.
- Dialog instead of sheet: `MagicRoute.useOverlayPresentation((context) => ... ? MagicOverlayPresentation.dialog : MagicOverlayPresentation.sheet)`, installed once in a provider. Asked once per open with the root navigator's context (has `MediaQuery`); an open frame never swaps. No resolver = sheet. Magic has no breakpoint logic, the app decides. The dialog is a `DialogRoute` (root navigator, sheet's scrim colour, `useSafeArea: false`, no themes) that puts a transparent `Material` above the panel, so a bare `Text` or `WText` gets the theme text style as it does in the sheet and the scrim still takes taps: the panel draws its own dialog surface and size. URL, cold entry, `canDismiss` (scrim + Escape off while false) and browser-history steps are identical; no drag. `MagicRouter.reset()` clears the resolver.
- Declared inside a layout group, it keeps prefix and middleware but opens above the shell, and it is matched before the layout's pages (so it beats a trailing `/:path(.*)` catch-all). An overlay path must not also match a page path. `transition()`, `stacked()`, `swipeBack()` do not apply.

## Screen Orientation

```dart
// config/routing.dart: 'phonePortrait' | 'portrait' | 'landscape' | 'any' | Orientations | List<DeviceOrientation> | null
'routing': {'orientations': 'phonePortrait'},

MagicRoute.page('/video/:id', (id) => VideoView(id)).stacked().orientations(Orientations.any);

final VoidCallback release = ScreenOrientation.acquire(Orientations.landscape); // beats the route until released
final fake = ScreenOrientation.fake(); // tests: fake.calls, fake.current
```

The page on top decides (a covered page gives way; an overlay without a policy keeps the one beneath). Phone = display shortest side under 600. Nothing is called while no policy was ever named, nor on the web. iOS needs the widest set in `Info.plist` `UISupportedInterfaceOrientations`. Do not call `SystemChrome.setPreferredOrientations` beside it.

## Context-Free Navigation

Navigate from anywhere without `BuildContext`: controllers, services, callbacks.

```dart
import 'package:magic/magic.dart';

// Navigate to a path
MagicRoute.to('/dashboard');
MagicRoute.to('/users/42');

// Navigate with query parameters
MagicRoute.to('/search', query: {'q': 'flutter'});

// Navigate to a named route
MagicRoute.toNamed('users.show', params: {'id': '42'});

// Open a page back() cannot leave for the screens before it (after a sign-out
// or an account deletion); toNamed() takes it too. The router history is
// emptied when the navigation is applied, a redirect on the way included; one
// refused by a canDismiss guard, or that fails (no such route, a middleware
// whose redirectTarget throws), keeps it. A middleware's handle() runs after
// the page has opened, so the history is already empty when it blocks, throws
// or navigates. With no Router mounted, only a missing route is known in
// advance. Asking for the page already showing empties the history too.
// Use an unstacked page: a stacked one is still pushed and back() pops to the
// page beneath it.
// Untouched: the intended URL, and the browser's own history on the web, so
// guard the old pages with a middleware.
MagicRoute.to('/signed-out', clearHistory: true);

// Push onto stack (preserves history). Before the router has mounted, this
// replaces instead: a cold-start deeplink has no stack to push onto, and
// pushing there leaves an empty location every later read answers from.
// `to()` on a `.stacked()` route behaves the same way.
MagicRoute.push('/details');

// Go back (works across shell routes: history-based fallback automatic)
MagicRoute.back();

// Go back with explicit fallback when history stack is empty
MagicRoute.back(fallback: '/home');

// Go back to an earlier page in the stack (a breadcrumb): closes every page
// above the nearest one opened at the path, which keeps its state. Query
// compared only when the path has one. Each closing page's canDismiss exit
// guard is asked, top first, and one refusal closes nothing; a PopScope or
// MagicForm.onWillPop is not asked.
// Not in the stack: go() to the fallback, else to the path, as a fresh root,
// however much history there is; the history is cut back to before the last
// visit to that page, so the next back() leaves it.
// Web: one history.go(-n) when every closing page owns its browser entry;
// Forward reopens them one per press, and the guards are asked again when the
// browser restores the target entry, so a guard that refuses then leaves the
// app on the old page with the URL moved.
MagicRoute.backTo('/files/movies');
MagicRoute.backTo('/files/movies', fallback: '/files');

// Replace current route (swaps last history entry, no stack growth; on the
// web it overwrites the browser's current entry)
MagicRoute.replace('/home');
```

Before `Magic.init()` has built the router, every navigation method throws a `StateError`. Code that can run during boot (an `AuthLogout` listener: `Auth.restore()` may end the session there) chooses:

```dart
if (MagicRoute.isBuilt) {
  MagicRoute.to('/session-ended', clearHistory: true);
} else {
  MagicRouter.instance.setInitialLocation('/session-ended');
}
```

The location set before the build goes through the same middleware. On Android and the web a cold-start deep link (on the web, the browser's address) wins over it unless the platform reports exactly `/`, with no host, query or fragment (Android passes the full URL), while a `to()` issued after the build wins over the link. On iOS with Flutter's own deep linking the link arrives after the first frame and replaces either choice once the router is mounted (`MagicApplication` holds one that arrives during its loading screen). Where one page must be shown, enforce it with a middleware. `isBuilt` is false again after `MagicRouter.reset()`.

## Path & Query Parameters

Access parameters from the current route:

```dart
// Extract from route definition
MagicRoute.page('/posts/:id', (id) {
  // `id` is injected directly
  return PostPage(id: id);
});

// Inside a widget: ask the page the widget sits in. Call from
// didChangeDependencies or build, never initState. Throws GoError when no
// route page is above the context; there is no fallback to the static reader.
// Not GoRouterState.of(context): inside a layout it can freeze the app, for
// example for a page that leaves while the layout changes frame. These two
// answer there.
final id = MagicRouter.instance.pathParameterOf(context, 'id');
final query = MagicRouter.instance.queryParameterOf(context, 'q');

// No BuildContext (controller, middleware): the static readers answer for the
// page built last. A page pushed across layout shells is built before the shell
// under it, so under shells they can return the other page's parameters.
final staticId = MagicRouter.instance.pathParameter('id');
final staticQuery = MagicRouter.instance.queryParameter('q');

// Get all parameters at once
final allPathParams = MagicRouter.instance.pathParameters;
final allQueryParams = MagicRouter.instance.queryParameters;

// The page on top of the stack, a pushed page included (path + query, encoded).
// Changes as soon as a navigation is applied; any navigation away from a
// canDismiss page is applied a moment later, and back() on the web waits for the
// browser. A dialog or sheet that is not a route changes nothing. Use it in a
// State to ask whether the person moved on; the same location opened again
// compares equal, so check mounted too:
final from = MagicRoute.topLocation;
final isOutdated = await check();
if (isOutdated && mounted && MagicRoute.topLocation == from) {
  MagicRoute.push('/update');
}

// Location of the page built last (path + query): under a layout it can be the
// page beneath a pushed one
final location = MagicRouter.instance.currentLocation;

// Current path only (without query string)
final path = MagicRouter.instance.currentPath;
```

## Named Routes

Assign names to routes for navigation without hardcoding paths.

```dart
MagicRoute.page('/users/:id', (id) => UserPage(id: id))
    .name('users.show');

MagicRoute.page('/posts/:id/edit', (id) => EditPostPage(id: id))
    .name('posts.edit');

// Navigate by name
MagicRoute.toNamed('users.show', params: {'id': '42'});
MagicRoute.toNamed('posts.edit', params: {'id': 'abc'}, query: {'tab': 'content'});
```

## Intended URL (Redirect-After-Login Pattern)

Save a user's intended destination before redirecting to login, then restore it after authentication.

```dart
// Inside auth middleware
if (!Auth.check()) {
  MagicRouter.instance.setIntendedUrl(currentPath);
  MagicRoute.replace('/login');
}

// Inside login success handler
final intended = MagicRouter.instance.pullIntendedUrl();
MagicRoute.to(intended ?? '/');
```

`pullIntendedUrl()` returns and clears the URL (one-time read).

## Middleware Pipeline

Middleware intercepts navigation to enforce authentication, authorization, logging, etc.

### Registration

Middleware must be registered in the `Kernel` (usually in `lib/app/kernel.dart`):

```dart
import 'package:magic/magic.dart';

class Kernel extends HttpKernel {
  @override
  void registerMiddleware() {
    // Named middleware (referenced by string alias)
    registerAll({
      'auth': () => EnsureAuthenticated(),
      'guest': () => RedirectIfAuthenticated(),
      'admin': () => EnsureAdmin(),
    });

    // Global middleware (runs on every route)
    global([
      () => LoggingMiddleware(),
    ]);
  }
}
```

### Attachment

Attach middleware to routes or groups:

```dart
// Route-level
MagicRoute.page('/admin', () => AdminPage())
    .middleware(['auth', 'admin']);

// Group-level
MagicRoute.group(
  middleware: ['auth'],
  routes: () {
    MagicRoute.page('/dashboard', () => DashboardPage());
  },
);
```

### Implementation

```dart
import 'package:magic/magic.dart';

class EnsureAuthenticated extends MagicMiddleware {
  @override
  String? redirectTarget(String location) {
    // Evaluated pre-build in the router redirect; the destination view
    // mounts exactly once. Return null to allow navigation.
    if (!Auth.check() && location != '/login') {
      MagicRouter.instance.setIntendedUrl(location);
      return '/login';
    }
    return null;
  }
}
```

A page is built in its first frame unless a middleware overrides `handle()` and `handleSync()` has no answer: such a page is not built until `handle()` answered, and draws nothing meanwhile, or `MagicRoute.usePendingPage((context) => ...)`. Override `bool? handleSync()` (true allow, false block, null ask `handle`) where the answer is often known already; keep it free of navigation and side effects, since it runs during a build. A class that `implements MagicMiddleware` declares it (`=> null`).

The `handle()` hook must call `next()` to proceed; if it doesn't, the pipeline halts and the route is blocked. Redirect-style guards (the example above) instead override `redirectTarget`, which resolves before the route builds and never interacts with `next()`. The router actually calls `redirectTargetFor(Uri uri, String location)`, whose default returns `redirectTarget(location)`; override it when the guard needs the query string (see Redirect After Login below).

## RouteServiceProvider Pattern

Organize routing in a `ServiceProvider`:

```dart
import 'package:magic/magic.dart';

import '../kernel.dart';
import '../../routes/app.dart';

class RouteServiceProvider extends ServiceProvider {
  RouteServiceProvider(super.app);

  @override
  void register() {
    registerKernel(); // Middleware aliases: synchronous, no other service needed
  }

  @override
  Future<void> boot() async {
    registerAppRoutes(); // Routes go in boot(), as the magic:install stub writes them
  }
}
```

`register()` only binds; routes go in `boot()`, after every provider has registered, and before the router pre-builds at the end of `Magic.init()`.

Then define routes in a dedicated file:

```dart
// lib/routes/app.dart
import 'package:magic/magic.dart';
import '../resources/views/home_page.dart';

void registerAppRoutes() {
  MagicRoute.page('/', () => HomePage());

  MagicRoute.group(
    prefix: '/admin',
    middleware: ['auth', 'admin'],
    routes: () {
      MagicRoute.page('/dashboard', () => AdminDashboardPage());
    },
  );
}
```

## Router Configuration

Access the `GoRouter` instance for `MaterialApp.router`:

```dart
import 'package:material_ui/material_ui.dart';
import 'package:magic/magic.dart';

void main() async {
  await Magic.init(configFactories: [() => appConfig]);

  runApp(MaterialApp.router(
    title: 'My App',
    routerConfig: MagicRoute.config,
    theme: ThemeData.light(),
  ));
}
```

## Key Patterns

**Redirect After Login**

`redirectTarget` gets the matched location, which has no query string; override `redirectTargetFor(uri, location)` to record the full URI so `/approve?code=ABC` survives the login.

```dart
// Middleware
class EnsureAuthenticated extends MagicMiddleware {
  @override
  String? redirectTargetFor(Uri uri, String location) {
    if (Auth.check() || uri.path == '/login') return null;
    MagicRouter.instance.setIntendedUrl(uri.toString());
    return '/login';
  }
}

// Login success
final intended = MagicRouter.instance.pullIntendedUrl();
MagicRoute.to(intended ?? '/');
```

**Nested Route Groups**

```dart
MagicRoute.group(
  prefix: '/api',
  middleware: ['api-rate-limit'],
  routes: () {
    MagicRoute.group(
      prefix: '/v1',
      middleware: ['api-auth'],
      routes: () {
        MagicRoute.page('/status', () => ApiStatusPage()); // /api/v1/status
      },
    );
  },
);
```

**Persistent Navigation Layout**

```dart
MagicRoute.layout(
  id: 'dashboard',
  builder: (child) => DashboardShell(
    navigation: BottomNavigationBar(items: [...]),
    child: child,
  ),
  routes: [
    MagicRoute.page('/dashboard', () => DashboardHome()),
    MagicRoute.page('/settings', () => SettingsPage()),
  ],
);
```

## URL Strategy (Web)

Flutter web defaults to hash-based URLs (`/#/path`). Set `url_strategy` in routing config to `'path'` for clean path-based URLs (`/path`), or `'hash'` to explicitly keep hash-based URLs:

```dart
'routing': {
  'url_strategy': 'path', // 'path' | 'hash' | null (default: null - hash strategy)
},
```

No effect on iOS, Android, or desktop. Requires server-side fallback to `index.html` for all routes (e.g., nginx `try_files $uri $uri/ /index.html`).

## Navigator Observers

Register `NavigatorObserver` instances for analytics, monitoring, or performance tracking. Observers must be registered before the router is built.

```dart
// In RouteServiceProvider.boot()
MagicRouter.instance.addObserver(SentryNavigatorObserver(
  enableAutoTransactions: true,
  setRouteNameAsTransaction: true,
));

MagicRouter.instance.addObserver(FirebaseAnalyticsObserver(
  analytics: FirebaseAnalytics.instance,
));
```

Read-only access to registered observers:

```dart
final observers = MagicRouter.instance.observers; // List<NavigatorObserver> (unmodifiable)
```

Observers are passed to GoRouter's `observers` parameter automatically. Adding observers after `routerConfig` is accessed throws `StateError`.

## Page Titles

Automatic page title management via `TitleManager` singleton. Uses `SystemChrome.setApplicationSwitcherDescription` which updates the browser tab title on web and the app switcher on mobile.

### Title Suffix

```dart
MagicApplication(
  title: 'My App',
  titleSuffix: 'Kodizm.AI',
)
// Page titles render as "Dashboard - Kodizm.AI"
```

### Static Route Titles

```dart
MagicRoute.page('/dashboard', () => DashboardPage())
    .title('Dashboard');
```

### MagicTitle Widget (Dynamic Titles)

```dart
MagicTitle(
  title: project.name, // data-dependent
  child: ProjectContent(),
)
```

Sets override on mount, updates on rebuild, clears its own on dispose (never another `MagicTitle`'s). The page on top decides the title: a stacked page without a `MagicTitle` shows its `.title()` or the app's, and the title beneath comes back as it closes.

### Imperative API

```dart
MagicRoute.setTitle('Custom Title');
final title = MagicRoute.currentTitle; // without suffix
```

`setTitle()` names the page on top as it is called and goes with that page: call it from the page itself (`initState` works, except on a page a layout with `branches:` can cover: use a `MagicTitle` there), not beside the `to()` that opens it: before it, and after it when the navigation waits (a `canDismiss` page on top, a `back()` the browser has not answered), it names the page being left.

### Resolution Priority

1. `MagicTitle` / `MagicRoute.setTitle()` on the page on top: override, the one set last
2. `MagicTitle` around its layout (with `branches:`, only in the branches open when it was set)
3. `RouteDefinition.title()` of that page: route-level
4. `MagicApplication.title`: fallback

### TitleManager (Internal)

- `TitleManager.instance`: singleton, lazy-initialized
- `TitleManager.configure(onTitleChanged: callback)`: injectable callback for testing; it receives the title and the ARGB switcher color
- `TitleManager.instance.setPrimaryColor(color)`: the task-switcher color; `MagicApplication` sets it from `theme.primaryColor`, and `0` (system default) is sent until it is set, because Android rejects a null color
- `TitleManager.reset()`: clears state, called by `MagicRouter.reset()`
- Route listener: `GoRouter.routerDelegate.addListener` - fires on all navigation types

## Gotchas

- **Observer Registration Timing:** Observers must be added before `routerConfig` is accessed, same as routes. Register in `RouteServiceProvider.boot()`.
- **Route Registration Timing:** Register routes in a provider's `boot()`. They cannot be added after `MagicRouter.instance.routerConfig` is first read: that read builds the router, so a `boot()` that reads it before `RouteServiceProvider.boot()` freezes the router early.
- **Middleware Next Required:** Middleware must call `next()` to allow the request to proceed. Failing to call it halts the pipeline.
- **Path Parameters:** Parameters are injected by position into the handler function. Ensure the function signature matches the number of parameters in the route.
- **Named Routes:** Only use named navigation if the route was explicitly named with `.name()`.
- **Replace vs. To:** `replace()` leaves history untouched - `back()` still returns to the route before the replaced one. Use for login redirects and splash screens where the replaced route should not appear in back navigation.
- **back() across shells:** `MagicRoute.back()` works across shell (layout) routes. Magic tracks navigation history automatically via `to()` and `toNamed()` on an unstacked route; a stacked one records nothing, because the pushed page IS the record and `back()` prefers the native pop. Use `fallback:` for guaranteed behavior when history is empty: `MagicRoute.back(fallback: '/home')`. On the web, leaving a page `to()` opened steps the browser back, so its Back does not reopen the page; the recorded page opens as a new entry instead when the entry before is not known (two navigations in one frame, the browser's own Back or Forward, a raw go_router `go`, an in-app pop) or the page has `canDismiss`.
- **Intended URL Cleanup:** `pullIntendedUrl()` is a one-time read that clears the stored URL. Call it only once per login flow.
