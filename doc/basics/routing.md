# Routing

Magic's routing wraps `go_router` with a Laravel-style fluent API: define routes with `MagicRoute.page()`, group them with middleware and layouts, and navigate without `BuildContext`.

- [Introduction](#introduction)
- [Basic Routing](#basic-routing)
    - [The Initial Route](#the-initial-route)
- [Route Parameters](#route-parameters)
- [Query Parameters](#query-parameters)
- [Named Routes](#named-routes)
- [Resource Routes](#resource-routes)
- [Route Groups](#route-groups)
    - [Middleware](#middleware)
    - [Prefixes](#prefixes)
    - [Layouts (Shell Routes)](#layouts-shell-routes)
        - [Wrapping Each Page](#wrapping-each-page)
        - [Shell Clipping](#shell-clipping)
        - [See-Through Pages](#see-through-pages)
        - [Tabs That Keep Their Place](#tabs-that-keep-their-place)
- [Standalone Layouts](#standalone-layouts)
- [Not-Found Page](#not-found-page)
- [A Layer Above Every Page](#a-layer-above-every-page)
- [Context-Free Navigation](#context-free-navigation)
    - [Navigating During Boot](#navigating-during-boot)
- [Back Gestures and the Stack](#back-gestures-and-the-stack)
    - [Transitions](#transitions)
    - [Growing a Card into its Page](#growing-a-card)
    - [Turning the Gesture Off](#turning-the-gesture-off)
    - [Changing What `platform` Looks Like](#changing-what-platform-looks-like)
- [Bottom Sheet Routes](#bottom-sheet-routes)
- [Route Middleware](#route-middleware)
- [Screen Orientation](#screen-orientation)
- [URL Strategy](#url-strategy)
    - [URL Strategy (Path vs Hash)](#url-strategy-path-vs-hash)
- [Navigator Observers](#navigator-observers)
- [Page Titles](#page-titles)
- [Router Config](#router-config)
- [Gotchas](#gotchas)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

The most basic Magic routes accept a URI and a closure, providing a very simple and expressive method of defining routes and behaviour without complicated routing configuration files.

All routes for your application are defined in the `lib/routes` directory. These files are loaded by the `RouteServiceProvider`, which is included in your `config/app.dart` by default.

<a name="basic-routing"></a>
## Basic Routing

The most basic route definitions involve calling a method on the `MagicRoute` facade:

```dart
MagicRoute.page('/', () => HomePage());
```

### Route Methods

Use the `page` method to define full-screen page routes:

```dart
// Simple page
MagicRoute.page('/greeting', () => Text('Hello World'));

// Controller action
MagicRoute.page('/dashboard', () => DashboardController.instance.index());

// Inline widget
MagicRoute.page('/about', () => AboutPage());
```

<a name="the-initial-route"></a>
### The Initial Route

Configure your application's initial route via `MagicApplication`:

```dart
runApp(
  MagicApplication(
    initialRoute: '/dashboard',
    // ...
  ),
);
```

`initialRoute` is where the app opens when nothing else has chosen. A `MagicRouter.instance.setInitialLocation()` made before the router is built, a navigation issued after `Magic.init()` built the router (a boot-time listener's `to()`, see [Navigating During Boot](#navigating-during-boot)) and a deep link the platform opens the app on all win over it. The route's middleware applies as it does anywhere else, and a rebuild of `MagicApplication` does not navigate again. An app that already passes `initialRoute` now opens there, on the web also when the address is exactly `/`; remove it if that is not wanted.

<a name="route-parameters"></a>
## Route Parameters

### Required Parameters

Sometimes you need to capture segments of the URI. For example, to capture a user's ID:

```dart
MagicRoute.page('/user/:id', (id) {
  return UserProfileView(userId: id);
});
```

You may define as many route parameters as required:

```dart
MagicRoute.page('/posts/:postId/comments/:commentId', (postId, commentId) {
  return CommentView(postId: postId, commentId: commentId);
});
```

> [!NOTE]
> Magic uses `:param` syntax instead of Laravel's `{param}` syntax.

A change of path parameter mounts the page again. Going from `/user/1` to `/user/2` gives the screen a fresh `State`: `initState` runs, `RefetchesOnMount` refetches, and the route's middleware runs again before the page shows. Magic keys each page by its matched location (the path with its parameters, without the query string), because go_router on its own keys a page by its route and would keep user 1's state under user 2's address. A query-only change on the same path (`/user/2` to `/user/2?tab=posts`) keeps the same instance; see [Reading Query Parameters](#reading-query-parameters).

### Reading Parameters From a Widget

`MagicRouter.instance.pathParameter()` answers from the page whose builder ran last, which is not always the page on screen. When a page is pushed across layout shells, go_router builds it before the shell underneath, so the static reader hands the pushed page the parameters of the page beneath it. A widget that has a `BuildContext` should ask the page it sits in instead:

```dart
class _ThreadViewState extends State<ThreadView> {
  String? _id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _id = MagicRouter.instance.pathParameterOf(context, 'id');
  }
}
```

`queryParameterOf(context, key)` is the query counterpart. Call both from `didChangeDependencies` or `build`, never `initState`: they subscribe the context to the router, which a context still being created cannot do. A page on its way out goes on answering with the parameters it last had. go_router's own `GoRouterState.of` can freeze the app inside a layout, for example when the layout changes its frame for the next page, so do not call it there. Both throw a `GoError` when no route page sits above the context (a widget pumped on its own), and neither falls back to the static reader, because that fallback is the wrong page's value. Keep `pathParameter()`, `queryParameter()` and the `Request` facade for code with no `BuildContext`, such as a controller or a middleware.

<a name="query-parameters"></a>
## Query Parameters

Query parameters are the key-value pairs that appear after the `?` in a URL (e.g., `/search?q=flutter&page=2`). Magic provides the `Request` facade to read them from the current route.

### Reading Query Parameters

Use `Request.query()` to retrieve a single query parameter by key. It returns `null` when the key is absent:

```dart
// URL: /search?q=flutter&page=2
final term = Request.query('q');    // 'flutter'
final page = Request.query('page'); // '2'
final sort = Request.query('sort'); // null
```

> [!IMPORTANT]
> Read the query where a REBUILD can see it, which means `build()` and not `initState()`. Navigating from `/search?q=a` to `/search?q=b` does not remount the screen: go_router keys a page on the matched path and the query is not part of it, so the same `State` is reused and `initState` never runs a second time. A screen that reads its query once at mount renders the first one forever while the address bar shows the second.
>
> The same applies to a `const` page widget. `MagicRoute.page('/search', () => const SearchPage())` hands back one identical instance every time, so the element never updates and nothing rebuilds at all. Take the path parameter (`(id) => SearchPage(id: id)`) or read the query in `build()`, through `MagicRouter.instance.queryParameterOf(context, 'q')` where the page may be pushed across layout shells.

Use `Request.queryParams` to retrieve all query parameters as a `Map<String, String>`:

```dart
// URL: /search?q=flutter&sort=desc
final params = Request.queryParams;
// {'q': 'flutter', 'sort': 'desc'}
```

### Navigating With Query Parameters

Pass a `query` map to `MagicRoute.to()` or `MagicRoute.toNamed()` to append query parameters to the URL:

```dart
// By path
MagicRoute.to('/search', query: {'q': 'flutter'});

// By name
MagicRoute.toNamed('search', query: {'q': 'flutter', 'page': '2'});
```

> [!NOTE]
> Query parameters are always `String` values. Convert to other types after reading (e.g., `int.tryParse(Request.query('page') ?? '')`).

<a name="named-routes"></a>
## Named Routes

Named routes allow convenient generation of URLs or redirects for specific routes. Specify a name by chaining the `name` method:

```dart
MagicRoute.page('/user/profile', () => ProfileView())
    .name('profile');

MagicRoute.page('/user/:id', (id) => UserView(id: id))
    .name('user.show');
```

### Navigating To Named Routes

Once you have assigned a name to a route, you may use it when navigating:

```dart
// Navigate to named route
MagicRoute.toNamed('profile');

// With path parameters
MagicRoute.toNamed('user.show', params: {'id': '42'});

// With query parameters
MagicRoute.toNamed('search', query: {'q': 'flutter'});
```

<a name="resource-routes"></a>
## Resource Routes

`MagicRoute.resource()` wires the four canonical GET routes for a resource in a single line. The target controller must mix in `ResourceController` and implement the view-building methods it supports.

| Path                 | Method       |
|:---|:---|
| `/{name}`            | `index()`    |
| `/{name}/create`     | `create()`   |
| `/{name}/:id`        | `show(id)`   |
| `/{name}/:id/edit`   | `edit(id)`   |

```dart
class MonitorController extends MagicController with ResourceController {
  @override
  Widget index() => const MonitorsIndexView();

  @override
  Widget create() => const MonitorCreateView();

  @override
  Widget show(String id) => MonitorShowView(id: id);

  @override
  Widget edit(String id) => MonitorEditView(id: id);
}

// Register all four routes at once
MagicRoute.resource('monitors', MonitorController.instance);

// Only a subset
MagicRoute.resource(
  'status-pages',
  StatusPagesController.instance,
  only: ['index', 'show'],
);

// All except a few
MagicRoute.resource(
  'metrics-library',
  MetricsLibraryController.instance,
  except: ['create', 'edit'],
);
```

Controllers that only expose a subset can override `resourceMethods`:

```dart
class DocsController extends MagicController with ResourceController {
  @override
  Set<String> get resourceMethods => const {'index', 'show'};

  @override
  Widget index() => const DocsIndexView();

  @override
  Widget show(String id) => DocsShowView(slug: id);
}
```

Each registered route receives the name and title key `{slug}.{method}` (for example `monitors.index`, `monitors.show`). Override with the usual fluent API when needed.

Mutating actions (`store`, `update`, `destroy`) stay as regular controller methods invoked via `Http.post` / `put` / `delete`. They are not routes.

<a name="route-groups"></a>
## Route Groups

Route groups allow you to share route attributes, such as middleware or prefixes, across multiple routes.

<a name="middleware"></a>
### Middleware

Assign middleware to all routes within a group:

```dart
MagicRoute.group(
  middleware: ['auth'],
  routes: () {
    MagicRoute.page('/dashboard', () => DashboardView());
    MagicRoute.page('/profile', () => ProfileView());
  },
);
```

<a name="prefixes"></a>
### Prefixes

Add a path prefix to all routes in a group:

```dart
MagicRoute.group(
  prefix: '/admin',
  middleware: ['auth', 'admin'],
  routes: () {
    MagicRoute.page('/', () => AdminDashboard());       // /admin
    MagicRoute.page('/users', () => AdminUsers());      // /admin/users
    MagicRoute.page('/settings', () => AdminSettings()); // /admin/settings
  },
);
```

### Nested Groups

Groups can be nested. Child groups inherit parent attributes:

```dart
MagicRoute.group(
  prefix: '/admin',
  middleware: ['auth'],
  routes: () {
    MagicRoute.group(
      prefix: '/users',
      routes: () {
        MagicRoute.page('/', () => UserList());     // /admin/users
        MagicRoute.page('/:id', (id) => UserShow(id: id)); // /admin/users/:id
      },
    );
  },
);
```

<a name="layouts-shell-routes"></a>
### Layouts (Shell Routes)

Assign a persistent layout to all routes within a group. The layout persists while child pages change, which suits tab bars, navigation rails and sidebars:

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(child: child),
  middleware: ['auth'],
  routes: () {
    MagicRoute.page('/', () => DashboardView());
    MagicRoute.page('/monitors', () => MonitorsView());
    MagicRoute.page('/settings', () => SettingsView());
  },
);
```

Your layout widget should accept and render the `child` parameter:

```dart
class AppLayout extends StatelessWidget {
  final Widget child;
  
  const AppLayout({required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          AppSidebar(),
          Expanded(child: child), // Child pages render here
        ],
      ),
    );
  }
}
```

#### One Group, One Shell

Every group with a `layout:` compiles to its own go_router `ShellRoute`. Groups that share a `layoutId` share one persistent shell: their routes are concatenated in registration order under the first builder. A group without a `layoutId`, or with a different one, is a separate shell, even when it builds the same layout widget:

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(child: child),
  middleware: ['auth'],
  routes: () {
    MagicRoute.page('/', () => DashboardView());
  },
);

MagicRoute.group(
  layoutId: 'app', // Same id, same shell as the group above.
  layout: (child) => AppLayout(child: child),
  prefix: '/billing',
  middleware: ['auth'],
  routes: () {
    MagicRoute.page('/', () => BillingView());
  },
);
```

Moving between two shells rebuilds the layout and plays its entrance animation again, so the sidebar flashes and loses its state. Put every route that shows the same layout in groups with one `layoutId`.

Shells are emitted in registration order of their first group, after every top-level route, and go_router tries them in that order: a top-level catch-all shadows every layout page. In debug builds, `MagicRouter` prints a note once per layout widget type when a group without a `layoutId` builds the same layout widget as another group (two different explicit ids are taken as deliberate), and suggests the same `layoutId` to share one shell or a unique id to keep them apart on purpose.

<a name="wrapping-each-page"></a>
#### Wrapping Each Page

The layout builder runs once for the shell and knows only the page on top. During an animated push or pop the page below and the page on top are on screen together, so anything that differs per page (room under a header that only some pages run under) cannot be decided there: the page underneath would move when the top page changes. Pass `wrapPage:` to wrap each page inside its own route, with that page's own `GoRouterState`:

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(child: child),
  wrapPage: (page, state) => AppPage(path: state.uri.path, child: page),
  routes: () {
    MagicRoute.page('/', () => HomeView());
    MagicRoute.page('/search', () => SearchView()).stacked();
  },
);
```

The wrapper rides the page's transition, inside the opaque page background. Groups merged by one `layoutId` share the first wrapper any of them declares, so pages a plugin registers into the app's shell are wrapped too; declare it on one group only, since two different wrappers on one shell fail an assertion, as does a `wrapPage` on a group with no `layout:`. An overlay route opens above the shell and is not wrapped. `MagicRoute.layout()` takes the same `wrapPage:`.

<a name="shell-clipping"></a>
#### Shell Clipping

The shell's navigator clips its pages to the box the layout gives it, go_router's `Clip.hardEdge` default. A layout that sizes the shell to its content, such as a sign-in card centred on the screen, therefore cuts off anything a page paints outside that box: the outset focus ring of a button or link flush with the card's edge loses that side. Pass `clipBehavior: Clip.none` to let the pages paint past it:

```dart
MagicRoute.group(
  layoutId: 'guest',
  layout: (child) => GuestCard(child: child),
  clipBehavior: Clip.none,
  routes: () {
    MagicRoute.page('/login', () => LoginView());
  },
);
```

The value goes to the `ShellRoute` and from there to its nested `Navigator`. Groups merged by one `layoutId` take the clip of the first group registered, as they take its builder. A `clipBehavior:` other than the default on a group with no `layout:` fails an assertion, since there is no shell to clip. `MagicRoute.layout()` takes the same `clipBehavior:`.

<a name="see-through-pages"></a>
#### See-Through Pages

The router puts an opaque `Material` under every page, so the page below does not show through while a push animates. A layout that paints its own backdrop, such as a poster wall behind a sign-in form, is covered by that ground. Pass `transparentPages: true` to draw the pages of the shell over the layout instead:

```dart
MagicRoute.group(
  layoutId: 'guest',
  layout: (child) => PosterWall(child: child),
  transparentPages: true,
  routes: () {
    MagicRoute.page('/login', () => LoginView());
  },
);
```

The page keeps a transparent `Material`, so ink, `ListTile` and the default text style work as before; only the paint goes. Pages outside such a group keep the opaque ground.

During an animated push inside the shell (a `.stacked()` route) nothing paints under the incoming page, so the outgoing page shows through it for the length of the push. When the push ends the Navigator offstages the page below, because the pushed route is still opaque to it. `to()` replaces the page list, so a plain navigation has no second page and shows nothing through. A stacked route that takes `RouteTransition.none` has no animated frames, so nothing shows through.

Groups merged by one `layoutId` make the shell see-through when any of them passes the flag, since a group that registers its pages into another's shell has no say over its backdrop. The flag on a group with no `layout:` fails an assertion. An overlay route opens above the shell and keeps its own presentation. `MagicRoute.layout()` takes the same `transparentPages:`.

<a name="tabs-that-keep-their-place"></a>
#### Tabs That Keep Their Place

A layout shows one page at a time, so leaving a tab disposes its page: the scroll offset and the page open inside it are gone on return. Name the tabs with `branches:`, each by the path of its first page and in tab order, and every tab stays mounted while another one is open:

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(child: child),
  branches: ['/', '/orders', '/settings'],
  routes: () {
    MagicRoute.page('/', HomePage.new);
    MagicRoute.page('/orders', OrdersPage.new);
    MagicRoute.page('/orders/:id', (id) => OrderPage(id: id)).stacked();
    MagicRoute.page('/settings', SettingsPage.new);
  },
);
```

The layout asks `MagicShell` which branch is open and switches with it:

```dart
class AppLayout extends StatelessWidget {
  const AppLayout({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final MagicShell shell = MagicShell.of(context);

    return Scaffold(
      body: child,
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: shell.branch,
        onTap: shell.open,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
          BottomNavigationBarItem(icon: Icon(Icons.list), label: 'Orders'),
          BottomNavigationBarItem(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}
```

| Call | Result |
|------|--------|
| `shell.open(1)` from another branch | the branch where it was left, or its first page when it was not opened yet |
| `shell.open(1)` when it is open | the pages above its first page close |
| `MagicRoute.to('/orders')` | the first page of the branch, whatever was open in it |
| `MagicRoute.to('/orders/7')`, a `.stacked()` page | opened over the place the branch was left at, so `back()` returns there |
| `MagicRoute.to('/history')`, a plain page of another branch | opened in its branch in place of the pages left there; `MagicRoute.back()` returns to the page before |
| `MagicRoute.to('/help')`, a `.stacked()` page no branch claims | pushed in the branch that is open, so `back()` returns to where the person was |
| `MagicRoute.push('/orders/7')` | pushed in the branch that is open, whichever that is |

**Which branch a page belongs to.** Every page of the shell takes part, one another group registers under the same `layoutId` included. It belongs to the branch with the longest path its own starts with, compared by whole segments: `/orders/7` is in `/orders`, `/ordersheet` is not. A page no branch claims belongs to `'/'`, or to the first branch when there is no `'/'`; a link to it, or `to()` when it is not `.stacked()`, opens it there. A deep link opens the page in its branch and builds no other branch until it is opened. Declare the list on one group; two different lists for one `layoutId` fail an assertion.

**A page whose address says otherwise.** Name the branch of a page people reach from a tab but whose path does not start with the tab's, and its address stays as it is:

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(child: child),
  branches: ['/', '/library'],
  routes: () {
    MagicRoute.page('/', HomePage.new);
    MagicRoute.page('/library', LibraryPage.new);
    MagicRoute.page('/history', HistoryPage.new).branch('/library').stacked();
    MagicRoute.page('/history/:id', (id) => VisitPage(id: id)).stacked();
  },
);
```

- `/history` then counts as a page of `/library`: for `to()`, a link, `shell.open()`, titles and middleware. `push()` still opens it in the open branch, as it does any page, and so does `replace()` over a pushed page; over the only page of the stack `replace()` opens it in `/library`.
- Its path is one more path of that branch in the rule above, so the pages below it follow: `/history/7` is in `/library` too. A branch or a placed page with a longer path takes its own pages back, and a page that names its own branch goes there. A plain parameter matches one of any name, so `/orders/:order/lines` follows `/orders/:id`; `/orders/new` does not. One with a pattern (`:id(\d+)`) matches only the same text. When two pages share an address, the one registered first opens, and its branch counts.
- Add `.stacked()` when Android's back button and the edge swipe must lead to the page beneath it. `to()` on a plain page replaces the pages of the tab, so the Android button leaves the app there; `MagicRoute.back()` returns to the page before, and choosing the tab again opens its first page.
- `.branch('/')` puts a `.stacked()` page in `'/'`, where one no branch claims opens in the open branch.
- The name is spelled as in `branches:`, the group `prefix` included. One that is not a branch of the layout throws a `StateError` when the router is built, and so does the first page of a branch placed in another one. On a page outside a layout with branches it fails an assertion. An overlay ignores it.

**What names a branch.** The full path of its first page, the `prefix` of its group included: inside `prefix: '/app'`, the page `'/orders'` is the branch `'/app/orders'`. The page is one of the shell, takes no path parameter and is not an overlay; anything else throws a `StateError` when the router is built.

**When the signed-in person changes.** Every branch is dropped, the open one included, as soon as `SessionScope.identity()` answers something else: a sign-out, or another account. A title set with `MagicRoute.setTitle()` goes too, and a `MagicTitle` sets its own again as its page mounts. An app that includes the team in the identity gets fresh branches on a team switch as well. A new token or a refreshed user of the same person keeps them.

**Middleware.** Opening a branch again, by the browser's Back or Forward too, asks the `redirectTarget` of every page kept in it before one shows, and a redirect is followed; the branch then opens on its first page the next time. The `handle()` of the page on top runs again while that page shows, and one that does not call `next()` takes the page down. A guard that must answer before a kept page is seen therefore belongs in `redirectTarget`.

**Mounted is not visible.** A page in a hidden tab is still mounted, so `mounted` does not say that the person is still looking at it. `MagicRoute.back()` closes the page on screen, whoever calls it. After an `await`, compare the path before leaving the page:

```dart
final String? here = MagicRouter.instance.currentPath;
await controller.save();
if (mounted && MagicRouter.instance.currentPath == here) MagicRoute.back();
```

Do not close a hidden page with `Navigator.of(context).pop()`: the router does not hear of it and goes on naming the closed page as the place of its tab.

**Titles.** `currentPath`, `currentRoute` and the page title follow the open branch. A title set with `MagicTitle` or `MagicRoute.setTitle()` comes back with the branch it was set in. A `MagicTitle` that changes in a hidden tab shows when the tab does; `setTitle()` names the page on screen, whoever calls it. A page or an overlay above the shell shows its own title, or the app's when it has none, and the one of the tab beneath waits until it closes. A page above the layout gets its title back when another layout with `branches:` that covered it closes.

**Back.** Android's back button and the iOS edge swipe close pages of the open branch. On its first page the Android button leaves the app; it does not go to the tab opened before. On the web, opening a branch adds a browser entry, so the browser's Back and Forward go through the tabs in the order they were visited, each with its state.

**Pages above the shell.** An overlay, or a page outside the layout, can cover the shell. Opening a page of a branch from there with `to()` or `push()` closes what covers the shell first, and asks its `canDismiss`; `replace()` closes only what lies between the page it replaces and the shell. A page of a branch cannot sit above something that covers its own shell.

> [!TIP]
> Use layouts for any UI that should persist across page navigation, such as sidebars, bottom navigation bars, or headers.

<a name="standalone-layouts"></a>
## Standalone Layouts

When you need to define a persistent layout outside of a `group()` call, use `MagicRoute.layout()`. This is useful when you want to build layouts programmatically or pass a list of already-registered route definitions:

```dart
final dashboardRoutes = [
  MagicRoute.page('/dashboard', () => DashboardView()).name('dashboard'),
  MagicRoute.page('/monitors', () => MonitorsView()).name('monitors'),
  MagicRoute.page('/settings', () => SettingsView()).name('settings'),
];

MagicRoute.layout(
  builder: (child) => AppLayout(child: child),
  routes: dashboardRoutes,
);
```

Pass an optional `id` to identify the layout. Layouts that share an `id` merge into one shell, exactly like groups sharing a `layoutId`; a layout without one is its own shell:

```dart
MagicRoute.layout(
  id: 'admin-shell',
  builder: (child) => AdminLayout(child: child),
  routes: adminRoutes,
);
```

The routes you pass leave the top-level table and live under the layout only, as a group's routes do; an overlay route in the list is the exception and opens on the root navigator, above the shell (see [Bottom Sheet Routes](#bottom-sheet-routes)). go_router takes the first match, trying every top-level route first and then each shell in registration order. A catch-all such as `MagicRoute.page('/:slug', ...)` therefore captures every path it can match that is tried after it: at the top level it shadows every layout page, and last in an app shell it still captures `/login` from a guest shell registered later. Register a catch-all after every route it could shadow, in the last shell tried.

> [!TIP]
> For most cases, the `layout:` parameter on `MagicRoute.group()` is more convenient. Use `MagicRoute.layout()` when you need to reference a list of routes that are built separately.

<a name="not-found-page"></a>
## Not-Found Page

`MagicRoute.notFound()` registers the page for a path no route matches: a stale deep link, a shared link to content that moved, a mistyped web address. Register it in a group to give it a layout and middleware:

```dart
MagicRoute.group(
  layoutId: 'app',
  layout: (child) => AppLayout(child: child),
  routes: () {
    MagicRoute.notFound((path) => NotFoundView(path: path))
        .title('Page not found');
  },
);
```

The handler gets the path that was asked for, decoded and without its query; `MagicRouter.instance.currentLocation` holds the whole address. Without a registration a missed path is only logged: the page showing stays, and a cold start shows no page of the app's own.

- The page opens under the address that was asked for, from `to()`, from a link opened while the app runs and on a cold start. It has no address of its own, so on the web a reload or a shared link shows it again, and the browser's Back and Forward treat it as any page.
- `back()` returns to the page the person was on, a link the platform opened included. After a cold start there is none, so pass a `fallback`.
- It is tried after every other route, wherever it is registered, and shares the shell of its `layoutId`. A group's `prefix` does not apply: there is one page for the whole app.
- The last registration wins, so an app can replace the page a plugin registered.
- Its middleware runs as on any page and may redirect. A redirect to another path no route matches opens the page there.
- A missed path is an applied navigation, so `to(path, clearHistory: true)` empties the history for it too.
- A miss is still logged as a warning, by its path alone. A middleware that throws while redirecting is a developer error: it is logged, and the page is not shown.
- With the page registered, a missed path is tidied before it is given up: repeated and trailing slashes go, so `/settings//profile` opens `/settings/profile`. An address that starts with two slashes keeps one.
- A path with an escape that is not UTF-8, such as `/items/%FF` or a link cut inside a letter, matches no route: it opens the page even with `/items/:id` registered, under the address that was asked for, and the handler gets the path undecoded. In a query such an escape is read as text instead (`?q=%FF` is `%FF`), and the page of the path opens. A half-written escape is a literal percent sign in both: `/items/a%2` opens the item `a%2`, and `/items/caf%C3%A` shows as `/items/caf%C3%25A`.
- A guard compares `uri.path` or `location`: `uri.pathSegments` throws on such a path, and a guard it stops is logged and asked once more, with a path that decodes to the text of the escape.
- On the web with a Flutter engine before 3.50.0, such a path opened from inside the app is not recorded in the browser's history, so the next `back()` or the browser's own Back can step one page too far.

> [!NOTE]
> A catch-all of your own such as `/:path(.*)` matches first, and the not-found page never shows.

<a name="a-layer-above-every-page"></a>
## A Layer Above Every Page

A layout belongs to its routes: a `to()` to an unstacked route outside the group disposes it with them. When something has to survive every navigation, whatever the route, wrap the router itself with `MagicApplication`'s `builder`:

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

It is passed straight to `MaterialApp.builder`, so the builder runs inside the app's `Theme`, localisations, `Directionality` and `MediaQuery`, and `child` is the `Router`, which builds the root `Navigator`. Whatever you put around `child` sits above the Navigator and inside no route, so its State survives every `to()`, push and `back()`. That is the property a floating video player needs, since remounting its platform view would restart the stream.

The same position means `Navigator.of(context)` and `Overlay.of(context)` find nothing from the layer's own context. Navigate with `MagicRoute` and open a dialog with `Magic.dialog()`, which shows it on the root Navigator. A widget inside the layer that needs an `Overlay` of its own, such as a `Tooltip`, a `WPopover` or a `WSelect`, throws unless the layer puts an `Overlay` around it.

> [!WARNING]
> A soft restart is not a navigation. `Magic.reload()` rebuilds the whole `MaterialApp`, so the layer is remounted with a new State, and `Lang.setLocale()` calls it unless you pass `reload: false`.

Only the running app is wrapped: the loading and failure screens shown before `MagicApplication` finishes initialising are not. Leaving `builder` null changes nothing.

<a name="context-free-navigation"></a>
## Context-Free Navigation

You may navigate from anywhere in your application (controllers, services or pure Dart classes) without needing `BuildContext`:

```dart
// Replace current route
MagicRoute.to('/dashboard');

// Push onto navigation stack (back button works)
MagicRoute.push('/details');

// Go back
MagicRoute.back();

// Go back with an explicit fallback path
MagicRoute.back(fallback: '/home');

// Go back to an earlier page in the stack, closing every page above it
MagicRoute.backTo('/files/movies');

// Replace current route (no new history entry, in the browser either)
MagicRoute.replace('/home');

// With query parameters
MagicRoute.to('/search', query: {'q': 'flutter'});
```

### The Page on Top

Work that ends in a navigation may finish after the person has moved on. `MagicRoute.topLocation` (or `MagicRouter.instance.topLocation`) names the page on top of the stack, a pushed page included, so ask before covering another page:

```dart
final String? from = MagicRoute.topLocation;
final bool isOutdated = await check();

if (isOutdated && mounted && MagicRoute.topLocation == from) {
  MagicRoute.push('/update');
}
```

- A location does not identify one page instance: somebody who leaves `/a` and opens `/a` again before the check answers passes the comparison, although the screen that started the work is gone. So check `mounted` as well where a screen starts the work.
- It holds the path and the query, encoded as in the address (`/items/a%20b?q=1`), so the same page with another query is another location.
- `MagicRouter.instance.currentLocation` names the page built last instead. Over a layout that can be the page beneath a pushed one, and it changes only when a page builds.
- It changes as soon as a navigation is applied, for most before the call returns. Two take longer: every navigation away from a page with a `canDismiss` guard, `push()` included, is applied a moment later, and on the web `back()` waits for the browser. A navigation asked for while such a `back()` is pending runs after it, so there the comparison can still pass for a page that is about to close.
- It is `null` until the first page is open, also between a `to()` and the first frame. In a middleware's `redirectTarget` it still names the page being left.
- A dialog or a bottom sheet opened with `Magic.dialog`, `showDialog` or `showModalBottomSheet` is not a location: `topLocation` keeps naming the page under it. A [bottom sheet route](#bottom-sheet-routes) is one.

### Cross-Shell Back Navigation

`MagicRoute.back()` works reliably even when navigating across shell routes (layouts). Magic maintains a lightweight history stack automatically, with no setup. When the standard pop is not possible, it falls back to the last tracked history entry.

Pass an optional `fallback` path to control where navigation lands when the history stack is empty:

```dart
// Falls back to '/dashboard' if there is no navigation history
MagicRoute.back(fallback: '/dashboard');
```

> [!NOTE]
> The history stack is populated automatically by `MagicRoute.to()` and `MagicRoute.toNamed()` on an UNSTACKED route. A stacked one records nothing, deliberately: the push itself is the record, and `back()` prefers the native pop, so an entry there would leave a string naming the location the pop just landed on and make the next press look like a press that did nothing. `replace()` swaps the last entry without growing the stack, so back navigation after a replace lands at the entry before the replace.

`back()` goes back from the page the router is about to show, which within one frame is not yet the one on screen:

- A page asked for by `to()` or `push()` earlier in the same frame is taken back before it builds, and the browser gets no entry for it. A page pushed on top leaves the one beneath; after a `to()` that replaced the stack, the page it left opens again. `push('/a'); push('/b'); back();` leaves `/a`, and a second `back()` leaves the page both were pushed from.
- A navigation that is still waiting, because the page on top has a `canDismiss` guard or because the browser has not answered a `back()`, is taken back too: it never runs, and the page on top stays.
- A dialog, sheet or menu opened with `Magic.dialog`, `showDialog` or the like is closed before the page under it, on the web too. A `Magic.loading()` overlay goes together with the page.

On the web the browser's history keeps step with it:

- The browser's own Back and Forward ask the `redirectTarget` of every page in the stack they bring back, once each and before one shows. The page a redirect leads to, or the page that stays when a guard throws, is a new browser entry.
- `back()` and `backTo()` ask the pages beneath in the same way when they step the browser back. On a phone `back()` asks the page at the base only, and `backTo()` to a page in the stack, a swipe or `Navigator.pop` asks nothing.
- When a guard throws on the way of `back()`, the page stays and the history keeps its record, so `back()` can be called again.
- A change of the signed-in user while a page is being asked is followed: the pages are asked again, up to five times, and when a guard then throws, the page that stays is asked as on any auth change.
- `back()` from a page `to()` opened steps the browser back when the entry before is known to be the page it was opened from. Settings, `to('/auth/login')`, `back()` leaves `[/settings, /auth/login]` with `/settings` current, so the browser's Back does not reopen the sign-in page; Forward does.
- `replace()` overwrites the browser's current entry. Settings, `to('/auth/login')`, `replace('/auth/register')`, `back()` is one step to `/settings`, and the login page is nowhere in the browser's history.
- `back()` opens the recorded page as a new entry instead when the router cannot vouch for the entry before: the page came from the second of two navigations in one frame, which share an entry, the browser's own Back or Forward was used on the way, a go_router `context.go` or an in-app pop came in between, or the page has a `canDismiss` guard.
- The browser's own Back and Forward never touch the history: `back()` afterwards opens the last page recorded, which can be the page already showing or one the reader has left, and takes its `fallback` when there is no record, as after a reload.
- When the browser does not answer a step within a second, the page stays open and the history keeps its record, so `back()` can be called again.
- A `replace()` in the same frame as the `to()` before it adds one entry for both, since overwriting would lose the page the reader came from. A navigation in the same frame after a `replace()` takes the replaced page's entry, a `back()` too, so the browser then holds the page beneath twice.

### Opening a Page with an Empty History

A page that ends something, such as "you were signed out on every device", must not lead back to the screens before it. Pass `clearHistory: true` to `MagicRoute.to()` or `MagicRoute.toNamed()`, and `back()` on the new page takes its `fallback` or does nothing:

```dart
MagicRoute.to('/signed-out', clearHistory: true);
```

- The history is emptied when the navigation is applied, not when it is asked for, and the page being left is not recorded. A redirect on the way does not bring it back.
- A navigation that a `canDismiss` exit guard refuses, or that fails (no such route, a middleware whose `redirectTarget` throws), leaves the history as it was. A middleware's `handle()` runs after the page has opened, so the history is already empty when it blocks, throws or navigates.
- With no `Router` mounted, only a missing route is known in advance: a guard or middleware that refuses once it mounts finds the history already empty.
- Asking for the page already showing counts as applied: the history is emptied, even where a `.stacked()` page does not navigate.
- An unstacked page replaces the stack, so there is nothing left to pop. A `.stacked()` page or an `.overlay()` is still pushed, and `back()` pops to the page beneath it: open an unstacked page when the old screens have to go.
- The intended URL is left alone; drop a stale one with `MagicRouter.instance.pullIntendedUrl()`.

> [!WARNING]
> On the web the browser keeps its own history, which this cannot reach: the browser's Back button still returns to the earlier addresses. Guard those pages with a middleware.

<a name="navigating-during-boot"></a>
### Navigating During Boot

Some code can run before the router exists. `Magic.init()` builds it after every provider has booted, and `Auth.restore()` runs during that boot: a stored token the server refuses logs out there, so an `AuthLogout` listener may be heard before the build. Every navigation method (`to`, `toNamed`, `push`, `back`, `backTo`, `replace`) throws a `StateError` then. Ask `MagicRoute.isBuilt` (or `MagicRouter.instance.isBuilt`) and set the first location instead:

```dart
class OpenSessionEnded extends MagicListener<AuthLogout> {
  @override
  Future<void> handle(AuthLogout event) async {
    if (MagicRoute.isBuilt) {
      MagicRoute.to('/session-ended', clearHistory: true);
    } else {
      MagicRouter.instance.setInitialLocation('/session-ended');
    }
  }
}
```

- A location set this way goes through the same global and route middleware as any other, so the page must be open to a signed-out reader.
- On Android and the web, a deep link the platform opens at the same cold start wins over `setInitialLocation()`, unless the platform reports exactly `/`, with no host, query or fragment. Android passes the full URL, so a link to the root of a host wins too. On the web the address the browser is on counts as that link, a reload included.
- On Android and the web, a `to()` issued after the build wins over that link, even before the app has mounted. The same listener can therefore end on either page, depending on when the server answered.
- On iOS with Flutter's own deep linking, the engine sends the link after the first frame, so it replaces either choice once the router is mounted. One that arrives while `MagicApplication` still shows its loading screen is held and handed to the router when it mounts.
- Where one page must be shown whatever the platform and the timing, enforce it with a middleware.
- `isBuilt` is false again after `MagicRouter.reset()`, and after a hot restart until `Magic.init()` has run again. A hot reload keeps it.

### Back to an Earlier Page

`MagicRoute.backTo(path)` goes back to a page already in the stack, closing every page above it in one move. It is what a breadcrumb wants: the reader drilled into `/files/movies`, then `/files/movies%2F2024`, then a third folder, and the crumb for `/files/movies` returns there with that page, and every page under it, keeping its state and the data it loaded.

```dart
// Each folder is pushed: the route is stacked()
MagicRoute.to('/files/${Uri.encodeComponent(folder)}');

// A crumb returns to an ancestor that is already open
MagicRoute.backTo('/files/movies');

// An ancestor that is not open (the reader arrived by a deep link) opens as a fresh root
MagicRoute.backTo('/files/movies', fallback: '/files');
```

- The nearest matching page below the top wins. The location is compared as go_router stores it, so a trailing slash is ignored and an encoded segment matches whichever case its escapes are written in.
- A query in `path` must match the page's query, as a set of parameters (a repeated key must carry the same values in the same order); a `path` without one matches the page whatever its query.
- The page on top already being the one named does nothing.
- The `canDismiss` exit guard of each page being closed is asked, top first, and one refusal closes nothing. A `PopScope` or `MagicForm.onWillPop` inside a page is not asked, as it is for a Back press.
- A page that is not in the stack is always opened with go_router's `go()`, at `fallback` when given and at `path` otherwise (`back(fallback:)` reaches its fallback only when the history is empty): the stack is replaced, nothing is recorded in the history, and the history is cut back to before the last visit to that page, so the next `back()` leaves it.
- On the web, when each page above was pushed with an entry of its own (see [Back Gestures and the Stack](#back-gestures-and-the-stack)), the browser steps back over all of them in one `history.go(-n)`, so Forward reopens them one per press; otherwise they close in the app. The guards are asked again when the browser restores the target entry, as `back()` already does, so a guard that grants the first time and refuses the second leaves the app on the old page with the URL moved. A second call before the browser has answered does nothing, as with `back()`.

### From Controllers

```dart
class AuthController extends MagicController {
  Future<void> logout() async {
    await Auth.logout();
    MagicRoute.to('/login'); // No context needed!
  }
}
```

<a name="back-gestures-and-the-stack"></a>
## Back Gestures and the Stack

`MagicRoute.to()` calls `go()`, which REPLACES the Navigator's page list. That is the right default for a tabbed app and the reason two platform behaviours are off until you ask for them.

On iOS there is no left-edge swipe back, because a swipe pops a page and there is never more than one. On Android it is worse than a missing gesture: Flutter tells the platform whether the app handles back, with one page it answers no, and the embedder then unregisters its callback so the system back button LEAVES THE APP instead of going back.

Mark the routes a reader drills INTO with `stacked()`:

```dart
// Switched between: leave these alone, or every tap grows the stack.
MagicRoute.page('/monitors', () => MonitorsPage());
MagicRoute.page('/incidents', () => IncidentsPage());

// Drilled into: pushed, poppable, and back now means back.
MagicRoute.page('/monitors/:id', (id) => MonitorPage(id))
    .stacked()
    .transition(RouteTransition.platform);
```

`back()` is unchanged and still prefers the native pop, so the history fallback keeps covering every route you do not stack.

On the web a stacked route owns the address bar: opening `/monitors/42` shows `/monitors/42`, browser back returns to `/monitors`, and a reload reopens the monitor. go_router reports a push under the address of the page beneath it by default, so the router turns on `GoRouter.optionURLReflectsImperativeAPIs` when it is built. go_router discourages that flag because a pushed page's URL is not always deep-linkable; every Magic route is a full path the router matches on its own, so the address always matches a route. It applies to every push, not only stacked routes: `MagicRoute.push()`, `replace()` over a pushed page and a go_router `context.push` report their own address as well. A reload arrives with only the path, so a page pushed with go_router's `extra` gets no `extra` back, and the page that was underneath is gone, so `back()` needs a `fallback` there. The flag is global to go_router, so an app that sets it back to `false` after `Magic.init()` gets the list's address again.

On the web, `MagicRoute.back()` closes a pushed page through the browser's own Back instead of adding an entry. go_router reports every change of the page stack to the browser as a new entry, so `back()` from `/monitors/42` used to leave `[/monitors, /monitors/42, /monitors]` behind and the next browser Back reopened the monitor. Now the history stays `[/monitors, /monitors/42]` with `/monitors` current, and Forward reopens the monitor. A second `back()` before the browser has answered does nothing, and a `to()`, `push()` or `replace()` issued meanwhile runs once it has, so `MagicRoute.back(); MagicRoute.to('/monitors/7')` lands on `/monitors/7` with the history `[/monitors, /monitors/7]`. If the browser does not answer within a second the step is given up and the page stays open (a sheet a drag slid shut slides back up); nothing closes in the app then, so an answer the browser sends late closes the page like its own Back instead of stepping past an entry the app just added.

The router steps back only when it can vouch for the entry before: the page was pushed by `to()` or `push()` while the browser's current entry held exactly the stack beneath it, and the browser is still on the entry that push created (compared by its full encoded stack, page keys included, not only its address). A page swapped in by `MagicRoute.replace()` keeps that claim, since the replacement overwrites the entry and the one before is still the page beneath. The query swap `to()` does on the screen already showing gives it up: go_router keeps the page key and reports the swap as a new entry, so the entry before is the page as it was. Every other close happens in the app and adds an entry the old way, so the closed page can sit behind browser Back, one entry back, rather than the router stepping into an entry it cannot vouch for:

- `Navigator.pop` and `Navigator.popUntil` from app code, which keep go_router's synchronous pop on every route except a guarded bottom sheet;
- a page pushed by a go_router `context.push`, or two pushes in one frame (they share one entry, so neither owns it);
- any page after the app closed a page in the app, since the entry before no longer holds the stack beneath.

A refresh of the router (`refreshListenable`, the auth state notifier) does not re-run the redirect of a page pushed on top of the stack: go_router re-parses the browser's entry from the address of the stack's base, so a stacked page whose middleware now redirects stays on screen until the next navigation. That is go_router's behaviour on every platform, not something the web history work changed.

No route gains a go_router `onExit` for this; magic intercepts only the closes it drives itself.

One exception, and it is not one you can trigger by hand. A navigation issued before the `Router` widget has parsed a location replaces rather than pushes, whichever verb asked: `to()` on a `stacked()` route and `MagicRoute.push()` alike. go_router pushes onto `routerDelegate.currentConfiguration`, which is empty until the widget mounts, so pushing there leaves the delegate reporting an empty location that `currentLocation`, `pathParameter` and `queryParameter` all read afterwards (`pathParameterOf` and `queryParameterOf` read the page's own state and are not affected). The realistic way in is a deeplink or a tapped push notification on a cold start, and there is nothing underneath to pop back to at that point anyway: a link arriving from outside the app is where the reader arrives, not somewhere they stepped to.

`toNamed()` answers the same way. It resolves the name to a location and hands it to `to()`, so one route behaves one way whichever verb reaches it:

```dart
MagicRoute.page('/monitors/:id', (id) => MonitorPage(id)).name('monitors.show').stacked();

MagicRoute.toNamed('monitors.show', params: {'id': '42'}); // pushed, like to()
```

The page a stacked route builds is `MagicPlatformPage`, exported for a test or a type check that needs the name. Nothing asks you to construct one: the router builds it from the route's own `transition()` and `swipeBack()`.

Navigating to the path you are already on depends on whether you name a query:

| From | `to(...)` | Result |
|:---|:---|:---|
| `/monitors/42` | `'/monitors/42'` | nothing; a re-tapped destination does not stack a screen on itself |
| `/monitors/42?tab=checks` | `'/monitors/42'` | nothing; naming no query is asking for the screen, not asking to clear its tab |
| `/monitors/42?tab=overview` | `'/monitors/42', query: {'tab': 'checks'}` | the top page is swapped, so the screen rebuilds with the new tab and the pages under it survive |

That swap rebuilds rather than remounts, which is what every other navigation in Magic does with a query change. See [Reading Query Parameters](#query-parameters) for where a screen has to read its query for that to be visible.

"The path you are already on" is the top of the page stack, read the moment `to()` is called: over a page inside a layout, and for a second `to()` in the same frame (a double click), it is the pushed screen, so the swap and the re-tap rules above hold there too.

Set the default once when a whole app wants it:

```dart
// In a service provider's boot(), before the router is built.
MagicRouter.instance.defaultStacked = true;
MagicRouter.instance.defaultTransition = RouteTransition.platform;
```

> [!NOTE]
> Leave `defaultStacked` off on web. `go()` already produces a working browser Back, and pushing adds Navigator pages on top of that.

<a name="transitions"></a>
### Transitions

`RouteTransition.platform` is the one that carries gestures. It routes through Flutter's `PageTransitionsTheme`, so iOS and macOS get the Cupertino slide plus the edge swipe, Android gets predictive back, and Windows and Linux get the zoom.

`none`, `fade`, `slideRight`, `slideUp` and `scale` build a custom transition on a bare page route, which carries no gesture at all: Flutter installs the back-swipe detector inside the Cupertino transition rather than beside it. `RouteTransition.none`, the default, is an instant switch with no animation. [`grow`](#growing-a-card) keeps a back gesture of its own.

| Value | Animation | Back gesture |
|:---|:---|:---|
| `none` (default) | none | no |
| `platform` | the running platform's | yes |
| `fade`, `slideRight`, `slideUp`, `scale` | as named, every platform | no |
| `grow` | the tapped card [grows into the page](#growing-a-card); without a card, the running platform's | yes |

A [layout](#layouts-shell-routes) opened from a page outside it moves as a whole, and the page inside it does not move a second time. It opens with the `.transition()`, `.growMotion()` and `.swipeBack()` of the route it is opened with, in a layout with `branches:` too:

```dart
MagicRoute.group(
  layoutId: 'fullscreen',
  layout: (child) => FullScreenShell(child: child),
  routes: () {
    // From a page outside the group, the shell slides up with the page in it.
    MagicRoute.page('/compose', () => ComposePage())
        .stacked()
        .transition(RouteTransition.slideUp);
  },
);
```

The layout keeps that transition until it closes, whichever pages open inside it meanwhile, and each of those still moves by its own. `.swipeBack()` follows the first page the layout holds now. A route that declares no transition opens its layout with the platform's page transition: `defaultTransition` is for pages, not for layouts. Such a layout has the back swipe unless the route it opens with declares `.swipeBack(false)`; a page that comes first later cannot refuse it.

A side menu needs no arbitration with the swipe, even though both live on the left edge. Flutter refuses the gesture on a route with nothing under it, so the detector never enters the gesture arena on a drawer's own screen; on a pushed route both are armed and the deeper one wins.

<a name="growing-a-card"></a>
### Growing a Card into its Page

`RouteTransition.grow` opens a page out of the card that was tapped: the card grows in place to the page's rectangle and the page's content fades in after it. Closing it shrinks the page back to where the card is now, and the back gestures of iOS and Android drag it there.

```dart
MagicRoute.page('/items/:id', (id) => ItemView(id))
    .stacked()
    .transition(RouteTransition.grow);

// In the list: the card names itself on tap.
GrowOrigin(
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  child: ItemCard(onTap: () => MagicRoute.to('/items/7')),
);
```

A tap names the card for the next page only: the next touch anywhere, a navigation that opens another kind of page, or one second without a page forgets it, so an `onTap` that awaits longer than that before navigating gets the platform's transition. Without a card (a deep link, a cold start, an activation from the keyboard or a screen reader, or a card that has left the tree by the time the page closes) the route is `platform`. Under reduced motion a page opened from a card cross-fades, also once the card is gone.

When the page is the first one in a [layout](#layouts-shell-routes) opened from outside it, the whole layout grows out of the card and shrinks back into it; see [Transitions](#transitions).

The motion is yours: set `MagicRouter.instance.growMotion` once for the app, or `.growMotion()` on one route.

```dart
MagicRouter.instance.growMotion = const GrowMotion(
  duration: Duration(milliseconds: 450),
  reducedDuration: Duration(milliseconds: 200),
  curve: Curves.easeOutCubic,
);
```

`reducedDuration` is how long the cross-fade under reduced motion takes, both ways. Without it the cross-fade takes `duration` and `reverseDuration`.

<a name="turning-the-gesture-off"></a>
### Turning the Gesture Off

```dart
MagicRoute.page('/checkout/payment', () => PaymentPage())
    .stacked()
    .transition(RouteTransition.platform)
    .swipeBack(false);
```

`swipeBack(false)` refuses the GESTURE and nothing else: the route is still popped by the Android back button, by a back button in your own chrome, and by `MagicRoute.back()`.

When the answer is "this route should not be left yet at all", use `PopScope` instead. It covers every one of those, and Flutter's gesture already honours it, so you do not need both.

```dart
PopScope(
  canPop: !form.isDirty,
  child: EditMonitorPage(),
)
```

<a name="changing-what-platform-looks-like"></a>
### Changing What `platform` Looks Like

`RouteTransition.platform` has no animation of its own. It routes through `Theme.of(context).pageTransitionsTheme`, so leaving it alone gives every platform the animation its own operating system uses, which is the reason to reach for it. Most apps should stop here.

When one surface needs a different answer, `MagicApplication` takes the theme:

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

It is applied with `copyWith`, so your `wind_kit` theme's colours, typography and component defaults are untouched, and leaving it null changes nothing at all.

A per-route `RouteTransition` cannot express this, which is why the knob exists: the transition is chosen once at registration, and the case that comes up is the opposite shape, keep the mobile builds' native animation and give the desktop or web build none.

> [!NOTE]
> A partial map is a partial override. A platform you leave out of `builders` keeps its OWN default rather than falling through to a shared one, so omitting `TargetPlatform.iOS` leaves the Cupertino slide and its edge swipe exactly where they were. What removes the gesture is naming iOS and giving it a different builder, since Flutter installs the swipe detector inside the Cupertino transition rather than beside it.

Nothing else is affected: `fade`, `slideRight`, `slideUp` and `scale` build their own animation explicitly and never consult the theme.

<a name="bottom-sheet-routes"></a>
## Bottom Sheet Routes

A route marked `overlay()` opens as a modal bottom sheet over a page instead of replacing it, and keeps its own URL:

```dart
MagicRoute.page('/stock', () => StockPage()).title('Stock');

MagicRoute.page('/stock/add', () => AddItemSheet())
    .title('Add item')
    .overlay(base: '/stock', canDismiss: () => !form.isDirty);
```

- `MagicRoute.to('/stock/add')` always PUSHES the sheet over the page on screen, whoever calls it: a deep link that `magic_deeplink` routes through `to()`, or the redirect back to an intended URL after login, opens the sheet over whatever page is current. Closing it, `MagicRoute.back()`, the Android back button and browser Back return to that page with its state intact. On the web the address bar shows `/stock/add` while the sheet is open. Calling `to()` again for a sheet that is already on top does nothing, so a double click opens one sheet; `MagicRoute.push()` has no such guard.
- A location that replaces the whole stack builds `base` first and opens the sheet over it in the next frame, so closing it leaves a real page underneath. That is the initial location, route information the platform reports (a reload, a typed address, a link the platform hands to the router) and a go_router `go()`. On the web the sheet waits until the browser holds an entry for `base`, so a page loaded straight on `/stock/add` leaves the history as `[/stock, /stock/add]`: the first browser Back closes the sheet onto `/stock` and the second leaves the app. That is best effort on Chrome until the reader has interacted with the page: Chrome's history intervention lets its real Back button skip an entry a script added without a user gesture, so a cold load nobody touched may still leave the app on the first Back. A reload with the sheet open is a cold entry too, and since the browser hands a reloaded page only its path, the entry it reloaded becomes `/stock` and the sheet gets a new one, so the history then holds `/stock` twice and one Back in between shows no change. `MagicRoute.replace('/stock/add')` is not such an entry: it swaps the top page for the sheet, and when that page is the only one, nothing is left underneath.
- `base` is the full path of another registered page route (group prefix included). It may declare parameters, which a cold entry fills from the overlay's own location, so the overlay must declare each of them: `/locations/:id/count` over `/locations/:id` opens on location 42 for `/locations/42/count`. The router refuses to build when `base` names no route, names another overlay, or needs a parameter the overlay path lacks.
- `canDismiss` is asked before every close: a scrim tap, a drag down, the system back button, browser Back, `MagicRoute.back()`, and a `to()` that replaces the stack. A `to()` to a `stacked()` route pushes over the sheet and asks nothing. While it answers `false` the scrim and the drag are off and every other way out leaves the sheet open. It is read again on each attempt, so a guard that turns while the sheet is open is honoured; a drag that was already allowed slides the sheet back up. Browser Back refused this way keeps the sheet and the address bar stays on the sheet's URL.
- On the web, closing the sheet from inside the app steps the browser history back like the stacked pages in [Back Gestures and the Stack](#back-gestures-and-the-stack), under the same conditions, when the close is its own button calling `MagicRoute.back()`, a scrim tap or a drag. A later browser Back then leaves `/stock` instead of reopening the sheet, and Forward reopens it. A button that calls `Navigator.pop` closes in the app and adds an entry, so a later browser Back reopens the sheet: close with `MagicRoute.back()`, and to leave the sheet for another page write `MagicRoute.back(); MagicRoute.to('/stock/42')`, which lands on `/stock/42` with the sheet's entry gone.
- A panel that refuses the pop itself (`PopScope(canPop: false)`, a `Form` with `canPop: false`, a local history entry) keeps it: a scrim tap or Escape then leaves the sheet open and the browser history untouched, and the panel's own `onPopInvokedWithResult` runs once, as it would without the router. A drag is a `Navigator.pop` and is not stopped by `PopScope`, as with any Flutter bottom sheet; use `canDismiss` to stop it.
- A panel built on `DraggableScrollableSheet(shouldCloseOnMinExtent: true)` that closes by shrinking to its minimum closes in the app and adds an entry the old way: `BottomSheet` closes it from the extent change, not from a drag-end fling, which is what the router recognises.
- A guarded sheet (one with `canDismiss`) takes a go_router `onExit`, on every platform, so go_router finishes each pop of it in a microtask. Two consequences: a `Navigator.popUntil` over the open sheet never gets past it and must not be used, and every `to()`, `push()` or `replace()` issued while the sheet is on top runs one event later, whether or not a pop came first (and waits further for a browser step back started meanwhile), so `Navigator.pop(); MagicRoute.to('/places/5')` lands on `/places/5` instead of go_router dropping it with the closed sheet. A second pop of the same sheet in one event is refused.

The sheet is a frame only: a `ModalBottomSheetRoute` on the root navigator with a transparent background, `isScrollControlled`, no drag handle, no safe-area padding and no `constraints`, so Material 3's 640dp width cap applies. That is the frame `showModalBottomSheet(backgroundColor: Colors.transparent, isScrollControlled: true, useRootNavigator: true)` builds, so a panel widget that draws its own surface, handle and safe-area padding gets the same frame opened by URL or by hand. Whatever the route builds is the panel. A route page has no caller context to capture themes from, so the sheet inherits the app-level themes, not a `Theme` or `DefaultTextStyle` that a layout sets for its own pages.

The sheet slides in and out, or appears and goes at once when the person asked for less motion (Reduce Motion on iOS, Remove animations on Android).

An app can open its overlays as centred dialogs instead, typically on a wide window, by installing a resolver once in a service provider:

```dart
MagicRoute.useOverlayPresentation(
  (context) => MediaQuery.sizeOf(context).width >= 1024
      ? MagicOverlayPresentation.dialog
      : MagicOverlayPresentation.sheet,
);
```

The resolver is asked once each time an overlay opens, with the root navigator's context; the answer holds until that overlay closes, so resizing the window does not swap an open frame. Without a resolver every overlay is a sheet. Magic itself knows no breakpoint: the decision is the app's. The dialog is a frame as well: a `DialogRoute` on the root navigator with the sheet's scrim colour, no safe-area padding and no captured themes. Like the sheet's `BottomSheet`, it puts a Material above the panel, a transparent one, so a bare `Text` or `WText` in the panel gets the theme's text style instead of the debug fallback (a yellow double underline). That Material paints nothing and takes no tap of its own, so the scrim around the panel still closes the dialog; the panel still draws its own dialog surface and size. Everything above except the drag applies to it unchanged: the URL, the cold entry, `canDismiss` (a guard that says no turns the scrim and Escape off) and the browser history steps. `MagicRouter.reset()` drops the resolver with the rest of the router.

An overlay declared inside a layout group keeps the group's prefix and middleware but never renders inside the layout: it opens above the shell, scrim and all. It is also matched BEFORE the layout's pages, which is what lets it win over a catch-all such as `/:path(.*)` declared last in the group, and it means an overlay path must not also match a page path: an overlay at `/items/:id` would capture a `/items/new` page. Route middleware and titles behave as on any page: `redirectTarget` runs first (a guard that redirects wins over building the base), `handle()` runs when the sheet mounts, and the title follows the sheet while it is open. `transition()`, `stacked()` and `swipeBack()` do not apply to an overlay.

<a name="route-middleware"></a>
## Route Middleware

Assign middleware to individual routes using the `middleware` method:

```dart
MagicRoute.page('/profile', () => ProfileView())
    .middleware(['auth']);

MagicRoute.page('/admin', () => AdminPanel())
    .middleware(['auth', 'admin']);
```

See the [Middleware documentation](./middleware.md) for details on creating custom middleware.

A page is built in the frame that opens it unless a middleware's `handle` has to be waited for (see [The first frame](./middleware.md#first-frame)). Such a page draws nothing until the answer, or what the app supplies once, from a service provider:

```dart
MagicRoute.usePendingPage((context) => const Center(child: AppSpinner()));
```

<a name="screen-orientation"></a>
## Screen Orientation

Say once how the app stands, and free only the screens that need to turn. The default goes in `config/routing.dart`:

```dart
'routing': {
  'orientations': 'phonePortrait', // Upright on a phone, free on a tablet.
},
```

It takes `'phonePortrait'`, `'portrait'`, `'landscape'`, `'any'`, an `Orientations` or a list of `DeviceOrientation`. A phone is a display whose shortest side is under 600 logical pixels; the display counts and not the window, so a tablet stays free in split screen and a foldable is asked again as it opens.

A route names its own policy:

```dart
MagicRoute.page('/video/:id', (id) => VideoView(id))
    .stacked()
    .orientations(Orientations.any);
```

The policy of the page **on top** counts, so:

- a page pushed over the video decides for itself, and the video is free again once it closes;
- a pop, a `replace()` and a switch of a layout's branches follow the page that shows;
- a `.overlay()` sheet that names no policy keeps the one of the page beneath, and a dialog changes nothing.

A part of a page that turns on its own, such as a full-screen player, holds a policy itself and releases it when done. The last one held counts over the routes, and releasing one twice does nothing:

```dart
final VoidCallback release = ScreenOrientation.acquire(Orientations.landscape);
// later
release();
```

While no config value, no route and no `acquire` ever named a policy, `SystemChrome` is not called at all, and on the web it never is.

> [!IMPORTANT]
> iOS turns only to what `UISupportedInterfaceOrientations` in `ios/Runner/Info.plist` lists. List the widest set there (portrait and both landscapes) and narrow it from the policy. An iPad with multitasking enabled ignores the request, and Android 16 does so on large screens.

In a test, record what would be asked of the platform:

```dart
final orientation = ScreenOrientation.fake();

MagicRoute.to('/video/1');
await tester.pumpAndSettle();

expect(orientation.current, DeviceOrientation.values);
```

<a name="url-strategy"></a>
## URL Strategy

Flutter web defaults to hash-based URLs (`/#/path`). Magic can enable clean path-based URLs (`/path`) via config, with no code changes needed elsewhere.

<a name="url-strategy-path-vs-hash"></a>
### URL Strategy (Path vs Hash)

Set `url_strategy` in your `config/routing.dart`:

```dart
'routing': {
  'url_strategy': 'path', // 'path' | 'hash' | null (default: null, the hash strategy)
},
```

| Value | URL shape | Notes |
|:---|:---|:---|
| `null` (default) | `https://example.com/#/dashboard` | No web server config required |
| `'path'` | `https://example.com/dashboard` | Web server must rewrite all paths to `index.html` |
| `'hash'` | `https://example.com/#/dashboard` | Explicit hash; identical to `null` |

Magic applies `usePathUrlStrategy()` during bootstrap (before `runApp`) when the value is `'path'`.

> [!NOTE]
> This setting has no effect on iOS, Android or desktop: it is web-only.

**Web server rewrite requirement:** when using path-based URLs, every path must serve your Flutter app's `index.html`. Without this, a direct visit to `https://example.com/dashboard` returns a 404 from the server. Example nginx configuration:

```nginx
location / {
    try_files $uri $uri/ /index.html;
}
```

<a name="navigator-observers"></a>
## Navigator Observers

Register `NavigatorObserver` instances for analytics, monitoring, or performance tracking. Observers must be added before the router is built (typically in your `RouteServiceProvider`):

```dart
class ScreenLogObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    Log.debug('Screen: ${route.settings.name}');
  }
}

class RouteServiceProvider extends ServiceProvider {
  @override
  Future<void> boot() async {
    // Add observers before registering routes
    MagicRouter.instance.addObserver(ScreenLogObserver());

    registerAppRoutes();
  }

  void registerAppRoutes() {
    MagicRoute.page('/', () => HomePage());
    // ...
  }
}
```

Every page carries a name in its `RouteSettings`, which is what an observer
reads to tell one screen from another. It is the route's `.name()` when you set
one, and the route path otherwise:

```dart
MagicRoute.page('/orders', () => OrdersPage()).name('orders');  // -> 'orders'
MagicRoute.page('/settings', () => SettingsPage());             // -> '/settings'
```

> [!NOTE]
> `GoRoute.name` and `RouteSettings.name` are different things, and only the
> second one reaches an observer. Anything that identifies screens depends on
> it: analytics and breadcrumb trails.

Sentry's navigator observer is registered for you by the `magic_sentry` plugin (`flutter pub add magic_sentry`, then `dart run magic:dowel plugin:install magic_sentry`); see its [Boot and Provider page](https://anilcancakir.com/magic/docs/sentry/basics/boot-and-provider).

Pages inside a layout are named the same way and reach the same observers.
Layouts compile to `ShellRoute`, whose children push onto the shell's own
nested navigator, not the root one. go_router still forwards that navigator's
events to the observers you passed to the router, so they see every page.
Returning to a tab kept by [`branches:`](#tabs-that-keep-their-place) is the
exception: nothing is pushed or popped, so no observer is called. A listener on
`MagicRouter.instance.routerConfig.routerDelegate` runs for it, and
`MagicRouter.instance.currentPath` then names the page.

Observers are passed directly to GoRouter and receive all navigation events (`didPush`, `didPop`, `didReplace`, `didRemove`).

> [!NOTE]
> Observers must be registered before `routerConfig` is accessed. Adding observers after the router is built throws a `StateError`.

<a name="page-titles"></a>
## Page Titles

Magic provides automatic page title management via `SystemChrome.setApplicationSwitcherDescription`, which updates the browser tab title on web and the app switcher description on mobile.

On Android the switcher card also carries a colour, and on web the same value becomes the `theme-color` meta. `MagicApplication` hands its theme's `primaryColor` to `TitleManager.instance.setPrimaryColor()`, the colour `MaterialApp` uses, so once the app has built a title change keeps that colour.

Chrome keeps a tab title per history entry, and the Flutter engine swaps entries with `history.pushState` or `replaceState` after a page builds, which used to leave the tab showing the previous entry's title or the bare host (`app.example.com`) while `document.title` was correct. `MagicApplication` re-sends the title after every history entry change on the web (through the Navigation API), so nothing is needed in your app. Other platforms, and browsers without the Navigation API, are unaffected.

### Title Suffix

Set a global suffix via `MagicApplication`:

```dart
MagicApplication(
  title: 'My App',
  titleSuffix: 'Acme',
)
```

Page titles render as `"Dashboard - Acme"`. The suffix is only applied to route-level and override titles: when no page title is set, the fallback app title is shown without suffix.

### Static Route Titles

Assign titles to routes using the fluent `.title()` method:

```dart
MagicRoute.page('/dashboard', () => DashboardPage())
    .name('dashboard')
    .title('Dashboard')
    .middleware(['auth']);
```

The title is set automatically when the route becomes active.

### Dynamic Titles with MagicTitle Widget

For data-dependent titles that resolve after the route mounts, wrap your widget with `MagicTitle`:

```dart
class ProjectPage extends StatelessWidget {
  final String projectName;

  const ProjectPage({super.key, required this.projectName});

  @override
  Widget build(BuildContext context) {
    return MagicTitle(
      title: projectName,
      child: Scaffold(
        appBar: AppBar(title: Text(projectName)),
        body: ProjectContent(),
      ),
    );
  }
}
```

`MagicTitle` sets the title on mount, updates on rebuild, and clears on dispose (falling back to the route title). It never clears the title of another `MagicTitle`, so a page that replaces one keeps its own.

The page on top decides the title. A stacked page without a `MagicTitle` shows its own `.title()`, or the app's, never that of the page beneath, whose title waits and comes back as the pages above it close. Give a route whose page has a `MagicTitle` a `.title()` too: it shows until the page has mounted, where the app's title would. A `MagicTitle` inside a nested `Navigator` belongs to the page around that navigator, and one in a dialog to the page the dialog opened over.

### Imperative Title API

Set or read the title from anywhere (controllers, services, callbacks):

```dart
// Set title imperatively
MagicRoute.setTitle('User Profile: John');

// Read the current title (without suffix)
final title = MagicRoute.currentTitle;
```

`setTitle()` names the page on top as it is called and goes with that page: it waits while another page covers it, and is gone once the page closes. Call it from the page it names; `initState` works, except on a page a layout with `branches:` can cover: a tab change mounts that page again beneath the layout, so give it a `MagicTitle`. Beside a `to()` it is not safe: before it, it names the page being left, and so does one after it when the navigation has to wait, for a page with a `canDismiss` guard or for the browser's answer to a `back()`. Called before the first page opens, it names that one.

### Title Resolution Priority

Highest to lowest:

1. `MagicTitle` widget / `MagicRoute.setTitle()` on the page on top: explicit override, the one set last
2. `MagicTitle` around the layout of that page; in a layout with `branches:`, only in the branches that were open when it was set
3. `RouteDefinition.title()` of that page: static route title
4. `MagicApplication.title`: app-level fallback

When a higher-priority source is cleared (e.g., `MagicTitle` disposes), the next level takes over automatically.

<a name="router-config"></a>
## Router Config

`MagicRoute.config` exposes the underlying `GoRouter` instance as a `RouterConfig<Object>`, suitable for passing directly to `MaterialApp.router` (`MaterialApp` comes from `package:material_ui/material_ui.dart`):

```dart
@override
Widget build(BuildContext context) {
  return MaterialApp.router(
    routerConfig: MagicRoute.config,
    title: 'My App',
  );
}
```

`MagicRoute.config` builds the `GoRouter` on its first read; `Magic.init()` reads it once at the end of the bootstrap, after every provider has booted. Read it only after `Magic.init()` completes: an earlier read does not throw, it freezes the router with the routes registered so far, and every later route, layout or observer registration (`addRoute`, `addLayout`, `addObserver`) throws a `StateError`.

<a name="gotchas"></a>
## Gotchas

| Mistake | Fix |
|:---|:---|
| `back()` on the page opened after a sign-out returns to a screen of the ended session | `to()` recorded that screen; open the page with `clearHistory: true` |
| A listener that navigates logs `Router not initialized` on a cold start | It ran before `Magic.init()` built the router; check `MagicRoute.isBuilt` and use `setInitialLocation()` until then (see [Navigating During Boot](#navigating-during-boot)) |
| Reading `Request.query()` once in `initState()` | A query change does not remount the screen; read it in `build()` (or through `queryParameterOf(context, key)`) |
| Loading a screen's data by hand when only a path parameter changes | Not needed: a new path parameter mounts the page again, runs its middleware and fires `initState` and `RefetchesOnMount`; only a query-only change keeps the instance |
| A `const` page widget in `MagicRoute.page('/search', () => const SearchPage())` | It hands back one identical instance, so nothing rebuilds on a query change; take a path parameter or read the query in `build()` |
| Using `MagicRouter.instance.pathParameter()` from a widget | It answers for the page that built last, which may sit beneath the one on screen; use `pathParameterOf(context, key)` from `didChangeDependencies` or `build` |
| `MagicRoute.setTitle()` beside a `to()`, to name the page that opens | It names the page on top as it is called, which can still be the page being left; call it from the new page, or give its route a `.title()` |
| A breadcrumb calling `to()` for an ancestor folder | `to()` pushes a stacked route again, so the ancestor opens a second time with fresh state; `backTo(path)` closes the pages above the open one instead |
| Expecting a swipe back or a working Android back button on a `to()` route | `to()` replaces the page list; mark drill-down routes with `.stacked()` and `.transition(RouteTransition.platform)` |
| A route frees the screen with `.orientations()` but an iPhone does not turn | `Info.plist` lists portrait only; add both landscapes to `UISupportedInterfaceOrientations` |
| A `grow` route that replaces the list page with `to()` | The card leaves with the page, so there is nothing to shrink back into; mark the route `.stacked()` |
| Adding a `NavigatorObserver` after the router is built | `addObserver` throws a `StateError`; register observers in `boot()`, before `routerConfig` is read |
| Giving two groups the same layout widget but no shared `layoutId` | Each group compiles to its own shell, so moving between them rebuilds the layout; give the groups one `layoutId` |
| The bar jumps to another tab on a page opened from `/library`, whose address is `/history` | The path decides the tab; place the page with `.branch('/library')` |
| A tab bar that calls `MagicRoute.to()` in a layout with `branches:` | It opens the tab's first page every time; call `MagicShell.of(context).open(index)` to return to where the tab was left |
| Loading a tab's data in `initState()` or with `RefetchesOnMount` in a layout with `branches:` | The page stays mounted, so returning to the tab does not load again; refresh it from a listener or a pull to refresh |
| Checking only `mounted` before `MagicRoute.back()` after an `await`, in a layout with `branches:` | A page in a hidden tab is mounted too, and `back()` closes the page on screen; compare `MagicRouter.instance.currentPath` with the one before the `await` |
| Calling go_router's own `context.push()` in a layout with `branches:` | From a page or sheet above the shell it fails with a duplicate page key; `MagicRoute.push()` and `to()` close what covers the shell first |
| Counting screens with a `NavigatorObserver` in a layout with `branches:` | Returning to a kept tab pushes and pops nothing, so no observer hears of it; listen to `MagicRouter.instance.routerConfig.routerDelegate` as well |
| A focus ring or shadow cut off at the edge of a layout sized to its content | The shell's navigator clips to its own box by default; pass `clipBehavior: Clip.none` to the layout group |
| Wrapping a dialog overlay panel in a full-frame `Material` to fix its text style | The dialog already puts a transparent `Material` above the panel; add a `Material` only where the panel needs its own surface, and keep it off the scrim around the panel |

<a name="related-documentation"></a>
## Related Documentation

- [Middleware](./middleware.md)
- [Controllers](./controllers.md)
- [Views](./views.md)
- [Request Lifecycle](../architecture/request-lifecycle.md)
- [Configuration](../getting-started/configuration.md)
