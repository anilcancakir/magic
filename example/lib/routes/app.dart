import 'package:magic/magic.dart';

import '../resources/views/list_detail_view.dart';
import '../resources/views/tabs_layout.dart';
import '../resources/views/welcome_sheet_view.dart';
import '../resources/views/welcome_view.dart';

/// Application Route Definitions.
///
/// Register all application routes here. This function is called by
/// [RouteServiceProvider.boot()] during the Magic bootstrap lifecycle.
///
/// See also: `lib/app/kernel.dart` for middleware registration.
void registerAppRoutes() {
  // A root route: switched to, never drilled into, so it is left unstacked.
  // `to()` replaces the page list, which is what a tab or a nav destination
  // wants and what keeps a re-tap from growing the stack.
  MagicRoute.page('/', () => const WelcomeView()).title('Welcome');

  // A detail route: pushed, so it can be popped. That is what gives it the
  // iOS edge-swipe back, and on Android it is what keeps the system back
  // button inside the app rather than closing it, since Flutter reports
  // whether the app has anything to pop and the answer with one page is no.
  //
  // `swipeBack(false)` would refuse the gesture alone; reach for `PopScope`
  // when the route should not be left at all, such as a dirty form.
  MagicRoute.page(
    '/welcome/details',
    () => const WelcomeView(),
  ).title('Welcome').stacked().transition(RouteTransition.platform);

  // An overlay route: opens as a bottom sheet (a centred dialog from 1024 px,
  // see `RouteServiceProvider`) over the welcome page and keeps its own URL,
  // so a deep link or a reload builds `/` first and the panel on top. Open it
  // with `MagicRoute.to('/welcome/tips')`, close it with `MagicRoute.back()`.
  MagicRoute.page(
    '/welcome/tips',
    () => const WelcomeSheetView(),
  ).title('Tips').overlay(base: '/');

  // A layout with tabs: each branch keeps its pages and scroll offset while
  // the other is open, and `/lists/:id` belongs to the first by its path.
  MagicRoute.group(
    layoutId: 'tabs',
    layout: (child) => TabsLayout(child: child),
    branches: ['/lists', '/notes'],
    routes: () {
      MagicRoute.page(
        '/lists',
        () => const RowsView(label: 'List', detailPath: '/lists'),
      ).title('Lists');
      // Grows out of the tapped row, and may turn: the rest of the app keeps
      // to `routing.orientations`.
      MagicRoute.page('/lists/:id', (String id) => ListDetailView(id: id))
          .title('List')
          .stacked()
          .transition(RouteTransition.grow)
          .orientations(Orientations.any);
      // Opened from a list, so it stays in that tab under its own address.
      MagicRoute.page(
        '/history',
        () => const RowsView(label: 'Visit'),
      ).title('History').branch('/lists').stacked();
      MagicRoute.page(
        '/notes',
        () => const RowsView(label: 'Note'),
      ).title('Notes');
    },
  );

  // Any other path, a mistyped address or a stale link, opens this page under
  // the address that was asked for.
  MagicRoute.notFound(
    (path) => WDiv(
      className: 'w-full h-full flex flex-col items-center justify-center p-6',
      child: WText(
        'There is no page at $path',
        className: 'text-sm text-gray-500 dark:text-gray-400 text-center',
      ),
    ),
  ).title('Page not found');
}
