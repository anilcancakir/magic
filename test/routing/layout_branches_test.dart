import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// A page long enough to scroll, which records every State it was given.
class _Scrolling extends StatefulWidget {
  const _Scrolling(this.label);

  final String label;

  static final List<String> mounted = <String>[];

  @override
  State<_Scrolling> createState() => _ScrollingState();
}

class _ScrollingState extends State<_Scrolling> {
  /// Who was signed in when this State was made: what a page that loads its
  /// data on mount goes on showing.
  final Object? person = Auth.id();

  @override
  void initState() {
    super.initState();
    _Scrolling.mounted.add(widget.label);
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    itemExtent: 100,
    itemCount: 50,
    itemBuilder: (_, int i) =>
        Text(i == 0 ? '${widget.label} of $person' : '${widget.label} row $i'),
  );
}

/// A layout with a tab bar, as an app writes it.
class _TabLayout extends StatelessWidget {
  const _TabLayout({required this.tabs, required this.child});

  final int tabs;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final MagicShell shell = MagicShell.of(context);

    return Column(
      children: [
        Expanded(child: child),
        Text('open ${shell.branch}'),
        Row(
          children: [
            for (int i = 0; i < tabs; i++)
              TextButton(onPressed: () => shell.open(i), child: Text('tab $i')),
          ],
        ),
      ],
    );
  }
}

/// Sends a signed-out person to the sign-in page.
class _Auth extends MagicMiddleware {
  @override
  String? redirectTarget(String location) {
    if (Auth.check()) return null;
    MagicRouter.instance.setIntendedUrl(location);
    return '/login';
  }

  @override
  Future<void> handle(void Function() next) async => next();
}

/// Refuses or redirects while [closed], and counts its runs.
class _Gate extends MagicMiddleware {
  static bool closed = false;
  static String? redirect;
  static int runs = 0;
  static int asked = 0;

  @override
  String? redirectTarget(String location) {
    asked++;
    return closed ? redirect : null;
  }

  @override
  Future<void> handle(void Function() next) async {
    runs++;
    if (!closed) next();
  }
}

/// Throws while it is asked for a redirect.
class _Broken extends MagicMiddleware {
  static bool isBroken = false;

  @override
  String? redirectTarget(String location) =>
      isBroken ? throw StateError('broken') : null;

  @override
  Future<void> handle(void Function() next) async => next();
}

/// Notes every location it is asked to redirect.
class _Asked extends MagicMiddleware {
  static final List<String> locations = <String>[];

  @override
  String? redirectTargetFor(Uri uri, String location) {
    locations.add(location);
    return null;
  }

  @override
  Future<void> handle(void Function() next) async => next();
}

/// Answers `handle()` when the test completes the last of [answers].
class _Slow extends MagicMiddleware {
  _Slow(this.answers);

  final List<Completer<bool>> answers;

  @override
  Future<void> handle(void Function() next) async {
    final Completer<bool> answer = Completer<bool>();
    answers.add(answer);
    if (await answer.future) next();
  }
}

/// Ends the session once [isExpired], from its redirect.
class _Expiry extends MagicMiddleware {
  static bool isExpired = false;

  @override
  String? redirectTarget(String location) {
    if (isExpired && Auth.check()) Auth.logout();

    return Auth.check() ? null : '/login';
  }

  @override
  Future<void> handle(void Function() next) async => next();
}

class _User extends Model with Authenticatable {
  _User(int id) {
    fill({'id': id});
    exists = true;
  }

  @override
  String get table => 'users';

  @override
  String get resource => 'users';

  @override
  List<String> get fillable => ['id'];
}

void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
    Auth.fake(user: _User(1));
    Kernel.register('auth', () => _Auth());
    Kernel.register('gate', () => _Gate());
    _Scrolling.mounted.clear();
    _Gate.closed = false;
    _Gate.redirect = null;
    _Gate.runs = 0;
  });

  tearDown(Auth.unfake);

  const List<String> branches = ['/', '/orders', '/settings'];

  /// Joins the app's shell the way a plugin does: by its id, with no branches.
  void joinShell(
    void Function() routes, {
    List<dynamic> middleware = const [],
  }) {
    MagicRoute.group(
      layoutId: 'app',
      layout: (child) => _TabLayout(tabs: 3, child: child),
      middleware: middleware,
      routes: routes,
    );
  }

  void register({
    List<dynamic> middleware = const [],
    void Function()? more,
    LayoutPageWrapper? wrapPage,
    Clip clipBehavior = Clip.hardEdge,
    bool transparentPages = false,
  }) {
    MagicRoute.page('/login', () => const Text('login'));
    MagicRoute.group(
      layoutId: 'app',
      layout: (child) => _TabLayout(tabs: 3, child: child),
      branches: branches,
      wrapPage: wrapPage,
      clipBehavior: clipBehavior,
      transparentPages: transparentPages,
      middleware: middleware,
      routes: () {
        MagicRoute.page('/', () => const _Scrolling('home')).title('Home');
        MagicRoute.page(
          '/orders',
          () => const _Scrolling('orders'),
        ).title('Orders');
        MagicRoute.page(
          '/orders/:id',
          (String id) => _Scrolling('order $id'),
        ).name('orders.show').title('Order').stacked();
        more?.call();
      },
    );
    joinShell(() {
      MagicRoute.page('/settings', () => const _Scrolling('settings'));
      MagicRoute.page(
        '/settings/password',
        () => const _Scrolling('password'),
      ).stacked();
      MagicRoute.page(
        '/notifications',
        () => const _Scrolling('notifications'),
      ).stacked();
      MagicRoute.page('/settingsology', () => const _Scrolling('ology'));
    }, middleware: middleware);
  }

  Future<void> mount(WidgetTester tester, [String location = '/']) async {
    MagicRouter.instance.setInitialLocation(location);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, int index) async {
    await tester.tap(find.text('tab $index'));
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String path) async {
    MagicRoute.to(path);
    await tester.pumpAndSettle();
  }

  Finder page(String label, {bool skipOffstage = true}) =>
      find.byWidgetPredicate(
        (widget) => widget is _Scrolling && widget.label == label,
        skipOffstage: skipOffstage,
      );

  State stateOf(WidgetTester tester, String label) =>
      tester.state(page(label, skipOffstage: false));

  ScrollPosition scrollOf(WidgetTester tester, String label) => tester
      .state<ScrollableState>(
        find.descendant(
          of: page(label, skipOffstage: false),
          matching: find.byType(Scrollable, skipOffstage: false),
          skipOffstage: false,
        ),
      )
      .position;

  String? path() => MagicRouter.instance.currentPath;

  group('a branch keeps its place', () {
    testWidgets('its scroll offset and its State', (tester) async {
      register();
      await mount(tester);
      final State before = stateOf(tester, 'home');
      scrollOf(tester, 'home').jumpTo(730);

      await tab(tester, 1);
      expect(page('orders'), findsOneWidget);
      expect(page('home'), findsNothing);

      await tab(tester, 0);
      expect(stateOf(tester, 'home'), same(before));
      expect(scrollOf(tester, 'home').pixels, 730);
      expect(_Scrolling.mounted, ['home', 'orders']);
    });

    testWidgets('a page open in it, whose back leads to its first page', (
      tester,
    ) async {
      register();
      await mount(tester, '/orders');
      final State list = stateOf(tester, 'orders');
      await go(tester, '/orders/7');
      final State detail = stateOf(tester, 'order 7');

      await tab(tester, 0);
      expect(path(), '/');
      await tab(tester, 1);

      expect(page('order 7'), findsOneWidget);
      expect(stateOf(tester, 'order 7'), same(detail));
      expect(path(), '/orders/7');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(page('orders'), findsOneWidget);
      expect(stateOf(tester, 'orders'), same(list));
      expect(path(), '/orders');
    });

    testWidgets('chosen again it shows its first page, as it was', (
      tester,
    ) async {
      register();
      await mount(tester, '/orders');
      final State list = stateOf(tester, 'orders');
      scrollOf(tester, 'orders').jumpTo(500);
      await go(tester, '/orders/7');
      await go(tester, '/orders/8');

      await tab(tester, 1);

      expect(page('orders'), findsOneWidget);
      expect(page('order 7', skipOffstage: false), findsNothing);
      expect(page('order 8', skipOffstage: false), findsNothing);
      expect(stateOf(tester, 'orders'), same(list));
      expect(scrollOf(tester, 'orders').pixels, 500);

      // On its first page already, there is nothing left to do.
      await tab(tester, 1);
      expect(stateOf(tester, 'orders'), same(list));
    });

    testWidgets('chosen again after a deep link it shows its first page', (
      tester,
    ) async {
      register();
      await mount(tester, '/orders/7');

      await tab(tester, 1);

      expect(page('orders'), findsOneWidget);
      expect(path(), '/orders');
    });

    testWidgets('to() opens a path there and leaves the others alone', (
      tester,
    ) async {
      register();
      await mount(tester, '/orders');
      final State list = stateOf(tester, 'orders');
      await go(tester, '/orders/7');
      await go(tester, '/');
      await go(tester, '/orders');

      expect(page('orders'), findsOneWidget);
      expect(stateOf(tester, 'orders'), same(list));
      expect(page('order 7', skipOffstage: false), findsNothing);
      expect(find.text('open 1'), findsOneWidget);
    });
  });

  group('a second layout with branches', () {
    /// Another layout with tabs, whose pages open over the first, with
    /// [layoutTitle] on a `MagicTitle` around it when given.
    void registerShop({String? layoutTitle}) => MagicRoute.group(
      layout: (child) => layoutTitle == null
          ? _TabLayout(tabs: 2, child: child)
          : MagicTitle(
              title: layoutTitle,
              child: _TabLayout(tabs: 2, child: child),
            ),
      branches: ['/shop', '/shop/cart'],
      routes: () {
        MagicRoute.page(
          '/shop',
          () => const _Scrolling('shop'),
        ).title('Shop').stacked();
        MagicRoute.page('/shop/cart', () => const _Scrolling('cart'));
        MagicRoute.page(
          '/shop/cart/:id',
          (String id) => _Scrolling('item $id'),
        ).stacked();
      },
    );

    /// Order 7 kept in tab 1 of the first layout, with tab 0 open.
    Future<State> keepOrder(WidgetTester tester) async {
      await mount(tester, '/orders');
      await go(tester, '/orders/7');
      await tab(tester, 0);

      return stateOf(tester, 'order 7');
    }

    testWidgets('leaves the places of the first', (tester) async {
      register();
      registerShop();
      final State order = await keepOrder(tester);

      await go(tester, '/shop');
      expect(page('shop'), findsOneWidget);
      MagicRoute.back();
      await tester.pumpAndSettle();
      await tab(tester, 1);

      expect(page('order 7'), findsOneWidget);
      expect(stateOf(tester, 'order 7'), same(order));
    });

    testWidgets('leaves the title a page of the first set', (tester) async {
      register();
      registerShop();
      await mount(tester);
      MagicRoute.setTitle('Home of Ann');

      await go(tester, '/shop');
      expect(MagicRoute.currentTitle, isNot('Home of Ann'));
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Home of Ann');
    });

    /// A page above the first layout, with [title] on its `MagicTitle` when
    /// given, and a route title of its own name.
    void registerCover(String name, {String? title}) => MagicRoute.page(
      '/$name',
      () => title == null
          ? Text(name)
          : MagicTitle(title: title, child: Text(name)),
    ).title('Route $name').stacked();

    Future<void> back(WidgetTester tester) async {
      MagicRoute.back();
      await tester.pumpAndSettle();
    }

    for (final (String how, String? widgetTitle) in [
      ('a MagicTitle', 'Cover'),
      ('setTitle()', null),
    ]) {
      testWidgets('leaves the title $how set on a page above the first', (
        tester,
      ) async {
        registerCover('cover', title: widgetTitle);
        register();
        registerShop();
        await mount(tester);
        await go(tester, '/cover');
        if (widgetTitle == null) MagicRoute.setTitle('Cover');

        await go(tester, '/shop');
        expect(MagicRoute.currentTitle, isNot('Cover'));
        await back(tester);
        expect(MagicRoute.currentTitle, 'Cover');

        await back(tester);
        expect(MagicRoute.currentTitle, 'Home');
      });
    }

    testWidgets('gives each page above a layout its own title back', (
      tester,
    ) async {
      registerCover('cover', title: 'Cover');
      registerCover('second');
      register();
      registerShop();
      MagicRoute.group(
        layout: (child) => _TabLayout(tabs: 1, child: child),
        branches: ['/archive'],
        routes: () => MagicRoute.page(
          '/archive',
          () => const _Scrolling('archive'),
        ).stacked(),
      );
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      MagicRoute.setTitle('Shop of Ann');
      await go(tester, '/second');
      MagicRoute.setTitle('Second');
      await go(tester, '/archive');

      await back(tester);
      expect(MagicRoute.currentTitle, 'Second');
      await back(tester);
      expect(MagicRoute.currentTitle, 'Shop of Ann');
      await back(tester);
      expect(MagicRoute.currentTitle, 'Cover');
      await back(tester);
      expect(MagicRoute.currentTitle, 'Home');
    });

    testWidgets('keeps the title of a page as those above it close at once', (
      tester,
    ) async {
      registerCover('cover', title: 'Cover');
      registerCover('second', title: 'Second');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      await go(tester, '/second');

      MagicRoute.backTo('/cover');
      await tester.pumpAndSettle();

      expect(find.text('second'), findsNothing);
      expect(MagicRoute.currentTitle, 'Cover');
    });

    testWidgets('forgets the title of a page that closed while hidden', (
      tester,
    ) async {
      MagicRoute.page('/plain', () => const Text('plain')).title('Plain');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/plain');
      MagicRoute.setTitle('Plain of Ann');
      await go(tester, '/shop');
      expect(MagicRoute.currentTitle, isNot('Plain of Ann'));

      await go(tester, '/shop/cart');
      expect(find.text('plain', skipOffstage: false), findsNothing);
      await go(tester, '/plain');

      expect(MagicRoute.currentTitle, 'Plain');
    });

    for (final (String how, String? widgetTitle, String kept) in [
      ('drops the title set by hand on', null, 'Route cover'),
      ('keeps the MagicTitle of', 'Cover', 'Cover'),
    ]) {
      testWidgets('a sign-in $how a page it covers', (tester) async {
        registerCover('cover', title: widgetTitle);
        register();
        registerShop();
        await mount(tester);
        await go(tester, '/cover');
        if (widgetTitle == null) MagicRoute.setTitle('Cover of Ann');
        await go(tester, '/shop');

        await Auth.login(const {'token': 't'}, _User(2));
        await tester.pumpAndSettle();
        await back(tester);

        expect(MagicRoute.currentTitle, kept);
      });
    }

    testWidgets('never takes the title of a page still closing for the one '
        'beneath it', (tester) async {
      registerCover('cover', title: 'Cover');
      registerCover('second', title: 'Second');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/second');

      MagicRoute.back();
      await go(tester, '/shop');
      await back(tester);

      expect(find.text('cover'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Cover');
    });

    testWidgets('leaves the title of a covered page when another page of the '
        'same title closes', (tester) async {
      registerCover('cover', title: 'Product');
      registerCover('second', title: 'Product');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      await go(tester, '/second');

      await back(tester);
      await back(tester);

      expect(find.text('cover'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Product');
    });

    testWidgets('keeps the MagicTitle of a covered page over a sign-in after '
        'another titled page closed', (tester) async {
      registerCover('cover', title: 'Cover');
      registerCover('second', title: 'Second');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      await go(tester, '/second');
      await back(tester);

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      await back(tester);

      expect(MagicRoute.currentTitle, 'Cover');
    });

    testWidgets('leaves the page that got its title back to clear it', (
      tester,
    ) async {
      final ValueNotifier<bool> isTitled = ValueNotifier(true);
      addTearDown(isTitled.dispose);
      MagicRoute.page(
        '/cover',
        () => ValueListenableBuilder<bool>(
          valueListenable: isTitled,
          builder: (_, bool value, _) => value
              ? const MagicTitle(title: 'Cover', child: Text('cover'))
              : const Text('cover'),
        ),
      ).title('Route cover').stacked();
      registerCover('second', title: 'Second');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      await go(tester, '/second');
      await back(tester);
      await back(tester);
      expect(MagicRoute.currentTitle, 'Cover');

      isTitled.value = false;
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Route cover');
    });

    testWidgets('keeps the title on top when a page it covers drops its own', (
      tester,
    ) async {
      final ValueNotifier<bool> isTitled = ValueNotifier(true);
      addTearDown(isTitled.dispose);
      MagicRoute.page(
        '/cover',
        () => ValueListenableBuilder<bool>(
          valueListenable: isTitled,
          builder: (_, bool value, _) => value
              ? const MagicTitle(title: 'Cover', child: Text('cover'))
              : const Text('cover'),
        ),
      ).title('Route cover').stacked();
      registerCover('second', title: 'Second');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      await go(tester, '/second');

      isTitled.value = false;
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Second');
      await back(tester);
      await back(tester);

      expect(MagicRoute.currentTitle, 'Route cover');
    });

    testWidgets('keeps no title of a page opened later over the one that got '
        'its own back', (tester) async {
      registerCover('cover');
      registerCover('second', title: 'Second');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      await back(tester);

      await go(tester, '/second');
      MagicRoute.setTitle('Second by hand');
      await back(tester);

      expect(MagicRoute.currentTitle, 'Route cover');
    });

    testWidgets('leaves a tab the title it shares with a page that closes', (
      tester,
    ) async {
      registerCover('cover', title: 'Shared');
      registerCover('second', title: 'Second');
      register();
      await mount(tester);
      MagicRoute.setTitle('Shared');
      await go(tester, '/cover');
      await go(tester, '/second');

      await back(tester);
      await back(tester);

      expect(MagicRoute.currentTitle, 'Shared');
    });

    testWidgets('a sign-in drops a title set by hand that a page beneath '
        'shares', (tester) async {
      registerCover('cover', title: 'Shared');
      registerCover('second');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/second');
      MagicRoute.setTitle('Shared');
      await go(tester, '/shop');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      await back(tester);

      expect(MagicRoute.currentTitle, 'Route second');
    });

    testWidgets('a MagicTitle that mounts again on a page it covers waits', (
      tester,
    ) async {
      final ValueNotifier<int> version = ValueNotifier(1);
      addTearDown(version.dispose);
      MagicRoute.page(
        '/cover',
        () => ValueListenableBuilder<int>(
          valueListenable: version,
          builder: (_, int value, _) => MagicTitle(
            key: ValueKey(value),
            title: 'Cover $value',
            child: const Text('cover'),
          ),
        ),
      ).title('Route cover').stacked();
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      final String? over = MagicRoute.currentTitle;

      version.value = 2;
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, over);
      await back(tester);

      expect(MagicRoute.currentTitle, 'Cover 2');
    });

    for (final bool isSignIn in [false, true]) {
      testWidgets('a MagicTitle that changes on a page it covers waits'
          '${isSignIn ? ', also at a sign-in' : ''}', (tester) async {
        final ValueNotifier<String> title = ValueNotifier('Cover of Ann');
        addTearDown(title.dispose);
        MagicRoute.page(
          '/cover',
          () => ValueListenableBuilder<String>(
            valueListenable: title,
            builder: (_, String text, _) =>
                MagicTitle(title: text, child: const Text('cover')),
          ),
        ).title('Route cover').stacked();
        register();
        registerShop();
        await mount(tester);
        await go(tester, '/cover');
        await go(tester, '/shop');
        final String? over = MagicRoute.currentTitle;

        if (isSignIn) await Auth.login(const {'token': 't'}, _User(2));
        title.value = 'Cover of Bob';
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, over);
        await back(tester);

        expect(MagicRoute.currentTitle, 'Cover of Bob');
      });
    }

    /// Opens the shop over `/cover`, then its other tab and the shop again,
    /// which mounts `/cover` anew beneath it.
    Future<void> remountCover(WidgetTester tester) async {
      registerCover('cover', title: 'Cover');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      MagicRoute.setTitle('Shop of Ann');
      await tab(tester, 1);
      expect(find.text('cover', skipOffstage: false), findsNothing);
      await tab(tester, 0);
      expect(find.text('cover', skipOffstage: false), findsOneWidget);
    }

    testWidgets('a page that mounts again under an open tab keeps its title '
        'until the tab closes', (tester) async {
      await remountCover(tester);
      expect(MagicRoute.currentTitle, 'Shop of Ann');

      await back(tester);

      expect(find.text('cover'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Cover');
    });

    testWidgets('a page that mounts again under an open tab leaves the title '
        'of the layout to a later sign-in', (tester) async {
      registerCover('cover', title: 'Cover');
      register();
      registerShop(layoutTitle: 'Main layout');
      await mount(tester);
      await go(tester, '/cover');
      await go(tester, '/shop');
      await tab(tester, 1);
      await tab(tester, 0);
      expect(MagicRoute.currentTitle, 'Main layout');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Main layout');
    });

    testWidgets('a page opened again over the tab it mounted under takes its '
        'title along as it closes', (tester) async {
      await remountCover(tester);

      await go(tester, '/cover');
      expect(MagicRoute.currentTitle, 'Cover');
      await back(tester);

      expect(page('shop'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Shop of Ann');
      await back(tester);
      expect(MagicRoute.currentTitle, 'Cover');
    });

    /// A first layout inside a `MagicTitle` that shows [title], or in none
    /// while that is null, with a title of its own on `/orders`.
    ValueNotifier<String?> registerTitled() {
      final ValueNotifier<String?> title = ValueNotifier('Main layout');
      addTearDown(title.dispose);
      MagicRoute.group(
        layout: (child) => ValueListenableBuilder<String?>(
          valueListenable: title,
          child: _TabLayout(tabs: 2, child: child),
          builder: (_, String? text, Widget? tabs) =>
              text == null ? tabs! : MagicTitle(title: text, child: tabs!),
        ),
        branches: ['/', '/orders'],
        routes: () {
          MagicRoute.page('/', () => const _Scrolling('home')).title('Home');
          MagicRoute.page(
            '/orders',
            () => const MagicTitle(
              title: 'Orders of Ann',
              child: _Scrolling('orders'),
            ),
          ).title('Orders');
        },
      );

      return title;
    }

    /// Opens the shop over the first layout at [location], then its other tab
    /// and the shop again, which mounts the first layout anew beneath it.
    Future<void> remountFirst(
      WidgetTester tester, {
      String location = '/',
      String label = 'home',
    }) async {
      await mount(tester, location);
      await go(tester, '/shop');
      await tab(tester, 1);
      expect(page(label, skipOffstage: false), findsNothing);
      await tab(tester, 0);
      expect(page(label, skipOffstage: false), findsOneWidget);
    }

    testWidgets('keeps its title as the first mounts again beneath it', (
      tester,
    ) async {
      registerTitled();
      registerShop();
      await mount(tester);
      await go(tester, '/shop');
      MagicRoute.setTitle('Shop of Ann');

      await tab(tester, 1);
      await tab(tester, 0);
      expect(page('home', skipOffstage: false), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Shop of Ann');
      await back(tester);

      expect(page('home'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Main layout');
    });

    testWidgets('gives a page of the first its title back after it mounted '
        'again', (tester) async {
      registerTitled();
      registerShop();
      await remountFirst(tester, location: '/orders', label: 'orders');
      expect(MagicRoute.currentTitle, 'Shop');

      await back(tester);

      expect(MagicRoute.currentTitle, 'Orders of Ann');
    });

    for (final (String how, bool isCovered) in [
      ('while it covers it', true),
      ('after it closed', false),
    ]) {
      testWidgets('a sign-in $how leaves the title of a first layout that '
          'mounted again', (tester) async {
        registerTitled();
        registerShop(layoutTitle: 'Shop layout');
        await remountFirst(tester);
        expect(MagicRoute.currentTitle, 'Shop layout');

        if (!isCovered) await back(tester);
        await Auth.login(const {'token': 't'}, _User(2));
        await tester.pumpAndSettle();
        if (isCovered) {
          expect(MagicRoute.currentTitle, 'Shop layout');
          await back(tester);
        }

        expect(page('home'), findsOneWidget);
        expect(MagicRoute.currentTitle, 'Main layout');
      });
    }

    testWidgets('a sign-in drops a title set by hand in a first layout that '
        'mounted again', (tester) async {
      registerTitled();
      registerShop();
      await remountFirst(tester);
      await back(tester);
      MagicRoute.setTitle('Home of Ann');
      await go(tester, '/shop');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      await back(tester);

      expect(MagicRoute.currentTitle, isNot('Home of Ann'));
    });

    for (final (String how, String? text, String kept) in [
      ('changes waits', 'Second name', 'Second name'),
      ('goes does not come back', null, 'Home'),
    ]) {
      testWidgets('the title of a first layout that $how while it covers it', (
        tester,
      ) async {
        final ValueNotifier<String?> title = registerTitled();
        registerShop();
        await mount(tester);
        await go(tester, '/shop');

        title.value = text;
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'Shop');
        await back(tester);

        expect(MagicRoute.currentTitle, kept);
      });
    }

    testWidgets('the title of a first layout without branches waits as it '
        'mounts again beneath it', (tester) async {
      MagicRoute.group(
        layout: (child) => MagicTitle(title: 'Plain layout', child: child),
        routes: () =>
            MagicRoute.page('/', () => const _Scrolling('home')).title('Home'),
      );
      registerShop();
      await mount(tester);
      expect(MagicRoute.currentTitle, 'Plain layout');
      await go(tester, '/shop');
      expect(MagicRoute.currentTitle, 'Shop');

      await tab(tester, 1);
      expect(page('home', skipOffstage: false), findsNothing);
      await tab(tester, 0);
      expect(page('home', skipOffstage: false), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Shop');

      await back(tester);
      expect(page('home'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Plain layout');
    });

    testWidgets('the title of a layout that changes over another tab shows in '
        'each tab it was set in', (tester) async {
      final ValueNotifier<String?> title = registerTitled();
      await mount(tester);
      expect(MagicRoute.currentTitle, 'Main layout');
      await tab(tester, 1);

      title.value = 'Second name';
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Orders of Ann');

      await tab(tester, 0);
      expect(MagicRoute.currentTitle, 'Second name');
    });

    testWidgets('the title of a page set by hand waits as the pages of a tab '
        'close over it', (tester) async {
      register();
      await mount(tester, '/orders');
      MagicRoute.setTitle('Orders of Ann');
      await go(tester, '/orders/7');
      expect(MagicRoute.currentTitle, 'Order');
      await tab(tester, 0);
      await tab(tester, 1);
      expect(MagicRoute.currentTitle, 'Order');

      await back(tester);

      expect(MagicRoute.currentTitle, 'Orders of Ann');
    });

    for (final String location in ['/shop', '/shop/cart']) {
      testWidgets(
        'to() to $location and back() in one frame stay on the page',
        (tester) async {
          registerCover('cover', title: 'Cover');
          register();
          registerShop();
          await mount(tester);
          await go(tester, '/cover');

          MagicRoute.to(location);
          MagicRoute.back();
          await tester.pumpAndSettle();

          expect(find.text('cover'), findsOneWidget);
          expect(path(), '/cover');
          expect(page('shop', skipOffstage: false), findsNothing);
          expect(page('cart', skipOffstage: false), findsNothing);

          await go(tester, '/shop');
          expect(page('shop'), findsOneWidget);
          await back(tester);
          expect(find.text('cover'), findsOneWidget);
        },
      );
    }

    testWidgets('to() and back() in one frame keep the title of the page', (
      tester,
    ) async {
      registerCover('cover', title: 'Cover');
      registerCover('plain');
      register();
      registerShop();
      await mount(tester);

      for (final (String cover, String title) in [
        ('/cover', 'Cover'),
        ('/plain', 'Route plain'),
      ]) {
        await go(tester, cover);
        MagicRoute.to('/shop');
        MagicRoute.back();
        await tester.pumpAndSettle();

        expect(MagicRoute.currentTitle, title);
        await back(tester);
        expect(page('home'), findsOneWidget);
      }
    });

    testWidgets('to() and back() in one frame stay on a page that replaced '
        'the stack', (tester) async {
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/login');

      MagicRoute.to('/shop');
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('login'), findsOneWidget);
      expect(page('shop', skipOffstage: false), findsNothing);

      // The page it was opened from is still recorded.
      await back(tester);
      expect(page('home'), findsOneWidget);
    });

    testWidgets('to() and back() in one frame stay on the launch page, also '
        'with a fallback', (tester) async {
      registerCover('plain');
      register();
      registerShop();
      await mount(tester);

      for (final String? fallback in [null, '/plain']) {
        MagicRoute.to('/shop');
        MagicRoute.back(fallback: fallback);
        await tester.pumpAndSettle();

        expect(page('home'), findsOneWidget);
        expect(path(), '/');
        expect(page('shop', skipOffstage: false), findsNothing);
      }
    });

    testWidgets('to() and back() in one frame stay on a page stacked in a '
        'branch', (tester) async {
      registerCover('cover');
      register();
      await mount(tester, '/orders');
      await go(tester, '/orders/7');

      MagicRoute.to('/cover');
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(page('order 7'), findsOneWidget);
      expect(path(), '/orders/7');
      expect(find.text('cover', skipOffstage: false), findsNothing);

      await back(tester);
      expect(page('orders'), findsOneWidget);
    });

    testWidgets('back() one frame after a sign-in closes the page stacked in a '
        'branch', (tester) async {
      register();
      await mount(tester, '/orders');
      await go(tester, '/orders/7');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pump();
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(page('orders'), findsOneWidget);
      expect(path(), '/orders');
    });

    for (final (String kind, String location, String label) in [
      ('stacked', '/orders/7', 'order 7'),
      ('unstacked', '/orders', 'orders'),
    ]) {
      testWidgets('back() one frame after a sign-in closes the dialog over the '
          '$kind page', (tester) async {
        register();
        await mount(tester);
        await go(tester, '/orders');
        await go(tester, location);
        unawaited(
          showDialog<void>(
            context: MagicRouter.instance.navigatorKey.currentContext!,
            builder: (_) => const Text('dialog'),
          ),
        );
        await tester.pumpAndSettle();

        await Auth.login(const {'token': 't'}, _User(2));
        await tester.pump();
        MagicRoute.back();
        await tester.pumpAndSettle();

        expect(find.text('dialog'), findsNothing);
        expect(page(label), findsOneWidget);
        expect(path(), location);
      });
    }

    testWidgets('to() the page beneath and back() in one frame stay on the '
        'page stacked in a branch', (tester) async {
      register();
      await mount(tester, '/orders');
      await go(tester, '/orders/7');

      MagicRoute.to('/orders');
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(page('order 7'), findsOneWidget);
      expect(path(), '/orders/7');
      expect(MagicRouter.instance.historyDepth, 0);
    });

    testWidgets('to() and back() in one frame open nothing at a later sign-in '
        'either', (tester) async {
      registerCover('cover');
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/cover');

      MagicRoute.to('/shop');
      MagicRoute.back();
      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();

      expect(find.text('cover'), findsOneWidget);
      expect(page('shop', skipOffstage: false), findsNothing);
    });

    testWidgets('closes for a page of the first, over its place', (
      tester,
    ) async {
      register();
      registerShop();
      final State order = await keepOrder(tester);
      await go(tester, '/shop');

      await go(tester, '/orders/8');
      expect(page('order 8'), findsOneWidget);
      expect(page('shop', skipOffstage: false), findsNothing);
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(page('order 7'), findsOneWidget);
      expect(stateOf(tester, 'order 7'), same(order));
    });

    testWidgets('keeps places of its own until it closes', (tester) async {
      register();
      registerShop();
      await mount(tester);
      await go(tester, '/shop');
      await go(tester, '/shop/cart/3');
      final State item = stateOf(tester, 'item 3');
      MagicRoute.setTitle('Item of Ann');
      await tab(tester, 0);
      await tab(tester, 1);
      expect(stateOf(tester, 'item 3'), same(item));
      expect(page('item 3'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Item of Ann');

      await go(tester, '/');
      expect(page('item 3', skipOffstage: false), findsNothing);
      await go(tester, '/shop');
      await tab(tester, 1);
      expect(page('cart'), findsOneWidget);
      expect(MagicRoute.currentTitle, isNot('Item of Ann'));
    });

    testWidgets('that replaces the first takes its places and titles', (
      tester,
    ) async {
      register();
      registerShop();
      await keepOrder(tester);
      MagicRoute.setTitle('Home of Ann');
      await go(tester, '/shop');
      await go(tester, '/shop/cart');
      expect(page('home', skipOffstage: false), findsNothing);

      await go(tester, '/');
      expect(MagicRoute.currentTitle, 'Home');
      await tab(tester, 1);
      expect(page('orders'), findsOneWidget);
    });

    for (final (String how, Future<void> Function() change) in [
      ('a sign-out', () => Auth.logout()),
      (
        'another person signing in',
        () => Auth.login(const {'token': 't'}, _User(2)),
      ),
    ]) {
      testWidgets('$how drops the places of both', (tester) async {
        register();
        registerShop();
        await mount(tester);
        await go(tester, '/shop');
        await go(tester, '/shop/cart/3');
        await tab(tester, 0);
        // The entry of this tab holds the first layout beneath; leave an
        // order open in it and cover it again.
        MagicRoute.back();
        await tester.pumpAndSettle();
        await go(tester, '/orders/7');
        await tab(tester, 0);
        await go(tester, '/shop');

        await change();
        await tester.pump();
        expect(find.textContaining('of 1', skipOffstage: false), findsNothing);
        await tester.pumpAndSettle();
        MagicRoute.back();
        await tester.pumpAndSettle();
        await tab(tester, 1);
        expect(page('orders'), findsOneWidget);
        expect(page('order 7', skipOffstage: false), findsNothing);

        await go(tester, '/shop');
        await tab(tester, 1);
        expect(page('cart'), findsOneWidget);
        expect(page('item 3', skipOffstage: false), findsNothing);
        expect(find.textContaining('of 1', skipOffstage: false), findsNothing);
      });
    }

    testWidgets('a sign-out after the second closed drops the first', (
      tester,
    ) async {
      register();
      registerShop();
      await keepOrder(tester);
      await go(tester, '/shop');
      MagicRoute.back();
      await tester.pumpAndSettle();

      await Auth.logout();
      await tester.pumpAndSettle();
      await tab(tester, 1);

      expect(page('orders'), findsOneWidget);
      expect(page('order 7', skipOffstage: false), findsNothing);
    });

    testWidgets('that joins the first by its layoutId is the same one', (
      tester,
    ) async {
      register();
      joinShell(
        () => MagicRoute.page(
          '/settings/joined',
          () => const _Scrolling('joined'),
        ).stacked(),
      );
      final State order = await keepOrder(tester);

      await go(tester, '/settings/joined');
      expect(page('joined'), findsOneWidget);
      await tab(tester, 1);

      expect(stateOf(tester, 'order 7'), same(order));
      expect(page('order 7'), findsOneWidget);
    });

    /// A first layout that shows its pages while the answer is true.
    ValueNotifier<bool> registerFolding() {
      final ValueNotifier<bool> isOpen = ValueNotifier<bool>(true);
      addTearDown(isOpen.dispose);
      MagicRoute.group(
        layout: (child) => _TabLayout(
          tabs: 2,
          child: ListenableBuilder(
            listenable: isOpen,
            builder: (_, _) => isOpen.value ? child : const SizedBox(),
          ),
        ),
        branches: ['/', '/orders'],
        routes: () {
          MagicRoute.page('/', () => const _Scrolling('home'));
          MagicRoute.page('/orders', () => const _Scrolling('orders'));
          MagicRoute.page(
            '/orders/:id',
            (String id) => _Scrolling('order $id'),
          ).stacked();
        },
      );

      return isOpen;
    }

    testWidgets('a page it covers sets its title for a new person', (
      tester,
    ) async {
      register(
        more: () => MagicRoute.page(
          '/orders/secret/page',
          () => MagicTitle(title: 'Of ${Auth.id()}', child: const Text('x')),
        ),
      );
      registerShop();
      await mount(tester, '/orders/secret/page');
      await go(tester, '/shop');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, isNot(startsWith('Of ')));
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Of 2');
    });

    testWidgets('the first hears of a new person while its pages are away', (
      tester,
    ) async {
      final ValueNotifier<bool> isOpen = registerFolding();
      registerShop();
      await keepOrder(tester);
      MagicRoute.setTitle('Home of Ann');
      await go(tester, '/shop');
      isOpen.value = false;
      await tester.pumpAndSettle();

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, isNot('Home of Ann'));
    });

    testWidgets('a first one that mounts again beneath starts with none', (
      tester,
    ) async {
      final ValueNotifier<bool> isOpen = registerFolding();
      registerShop();
      await keepOrder(tester);
      await go(tester, '/shop');
      final State shop = stateOf(tester, 'shop');

      isOpen.value = false;
      await tester.pumpAndSettle();
      isOpen.value = true;
      await tester.pumpAndSettle();

      expect(stateOf(tester, 'shop'), same(shop));
      MagicRoute.back();
      await tester.pumpAndSettle();
      await tab(tester, 1);
      expect(page('orders'), findsOneWidget);
      expect(page('order 7', skipOffstage: false), findsNothing);
    });

    testWidgets('reset leaves nothing of either', (tester) async {
      register();
      registerShop();
      await keepOrder(tester);
      await go(tester, '/shop');
      await tester.pumpWidget(const SizedBox());

      MagicRouter.reset();
      register();
      registerShop();
      await mount(tester);
      await tab(tester, 1);

      expect(page('orders'), findsOneWidget);
    });
  });

  group('a page opens in the branch it belongs to', () {
    testWidgets('a deep link builds its branch and no other', (tester) async {
      register();
      await mount(tester, '/settings/password');

      expect(find.text('open 2'), findsOneWidget);
      expect(_Scrolling.mounted, ['password']);

      await tab(tester, 0);
      expect(_Scrolling.mounted, ['password', 'home']);
      await tab(tester, 2);
      expect(page('password'), findsOneWidget);
      expect(_Scrolling.mounted, ['password', 'home']);
    });

    testWidgets('a link opened while the app runs', (tester) async {
      register();
      await mount(tester);
      scrollOf(tester, 'home').jumpTo(300);

      await MagicRouter.instance.routerConfig.routeInformationProvider
          .didPushRouteInformation(
            RouteInformation(uri: Uri.parse('/settings/password')),
          );
      await tester.pumpAndSettle();
      expect(find.text('open 2'), findsOneWidget);
      expect(path(), '/settings/password');

      await tab(tester, 0);
      expect(scrollOf(tester, 'home').pixels, 300);
    });

    testWidgets('a stacked page over the first page of its branch', (
      tester,
    ) async {
      register();
      await mount(tester);

      await go(tester, '/settings/password');
      expect(find.text('open 2'), findsOneWidget);
      expect(page('password'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(page('settings'), findsOneWidget);
      expect(find.text('open 2'), findsOneWidget);
    });

    testWidgets('a stacked page over the place its branch was left at', (
      tester,
    ) async {
      register();
      await mount(tester, '/orders');
      await go(tester, '/orders/7');
      final State first = stateOf(tester, 'order 7');
      await tab(tester, 0);

      // The page the branch was left at is not opened a second time.
      await go(tester, '/orders/7');
      expect(stateOf(tester, 'order 7'), same(first));

      await tab(tester, 0);
      await go(tester, '/orders/8');
      expect(page('order 8'), findsOneWidget);
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(stateOf(tester, 'order 7'), same(first));
      expect(page('order 7'), findsOneWidget);
    });

    testWidgets('one no branch claims belongs to /', (tester) async {
      register();
      await mount(tester, '/orders');

      // Whole segments: `/settingsology` does not start with `/settings`.
      await go(tester, '/settingsology');
      expect(find.text('open 0'), findsOneWidget);
    });

    testWidgets('a stacked one no branch claims opens where the person is', (
      tester,
    ) async {
      register();
      await mount(tester, '/settings');
      final State settings = stateOf(tester, 'settings');

      await go(tester, '/notifications');
      expect(page('notifications'), findsOneWidget);
      expect(find.text('open 2'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(stateOf(tester, 'settings'), same(settings));
      expect(page('settings'), findsOneWidget);
    });

    testWidgets('a link to one no branch claims opens it in /', (tester) async {
      register();
      await mount(tester, '/notifications');
      expect(find.text('open 0'), findsOneWidget);

      await tab(tester, 0);
      expect(page('home'), findsOneWidget);
    });

    testWidgets('the longest path wins, and the first branch stands in for /', (
      tester,
    ) async {
      MagicRoute.group(
        layout: (child) => _TabLayout(tabs: 2, child: child),
        branches: ['/files', '/files/shared'],
        routes: () {
          MagicRoute.page('/files', () => const _Scrolling('files'));
          MagicRoute.page('/files/shared', () => const _Scrolling('shared'));
          MagicRoute.page('/files/shared/a', () => const _Scrolling('a'));
          MagicRoute.page('/files/b', () => const _Scrolling('b'));
          MagicRoute.page('/help', () => const _Scrolling('help'));
        },
      );
      await mount(tester, '/files/shared/a');
      expect(find.text('open 1'), findsOneWidget);
      await go(tester, '/files/b');
      expect(find.text('open 0'), findsOneWidget);
      await go(tester, '/files/shared');
      expect(find.text('open 1'), findsOneWidget);
      await go(tester, '/help');
      expect(find.text('open 0'), findsOneWidget);
    });

    testWidgets('/ may be any tab', (tester) async {
      MagicRoute.group(
        layout: (child) => _TabLayout(tabs: 2, child: child),
        branches: ['/files', '/'],
        routes: () {
          MagicRoute.page('/files', () => const _Scrolling('files'));
          MagicRoute.page('/', () => const _Scrolling('home'));
          MagicRoute.page('/help', () => const _Scrolling('help'));
        },
      );
      await mount(tester);
      expect(find.text('open 1'), findsOneWidget);
      await tab(tester, 0);
      await go(tester, '/help');
      expect(find.text('open 1'), findsOneWidget);
    });

    testWidgets('pages match in the order they were registered', (
      tester,
    ) async {
      // `/` comes first in tab order and holds the catch-all, which must not
      // take the paths of the branches after it.
      register(
        more: () {
          MagicRoute.page('/settings/about', () => const _Scrolling('about'));
          MagicRoute.page('/:slug/about', (s) => _Scrolling('about $s'));
        },
      );
      await mount(tester, '/settings/about');

      expect(page('about'), findsOneWidget);
      expect(find.text('open 2'), findsOneWidget);
    });

    testWidgets('push() stays in the open branch', (tester) async {
      register();
      await mount(tester);

      MagicRoute.push('/orders/7');
      await tester.pumpAndSettle();
      expect(page('order 7'), findsOneWidget);
      expect(find.text('open 0'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(page('home'), findsOneWidget);
    });
  });

  group('nothing of one person is shown to the next', () {
    void expectNothingOf(int person) => expect(
      find.textContaining('of $person', skipOffstage: false),
      findsNothing,
    );

    testWidgets('a sign-out that leaves the shell drops every branch', (
      tester,
    ) async {
      register(middleware: ['auth']);
      await mount(tester);
      await tab(tester, 1);
      await go(tester, '/orders/7');
      await tab(tester, 0);
      _Scrolling.mounted.clear();

      await Auth.logout();
      await tester.pump();
      expectNothingOf(1);
      await tester.pumpAndSettle();
      expect(find.text('login'), findsOneWidget);
      expectNothingOf(1);
      // A page mounted again on the way out would load for nobody.
      expect(_Scrolling.mounted, isEmpty);

      await Auth.login(const {'token': 't'}, _User(2));
      await go(tester, '/');
      await tab(tester, 1);
      expect(page('orders'), findsOneWidget);
      expect(find.text('orders of 2'), findsOneWidget);
      expect(page('order 7', skipOffstage: false), findsNothing);
      expectNothingOf(1);
    });

    testWidgets('a sign-out that stays in the shell drops them too', (
      tester,
    ) async {
      register();
      await mount(tester);
      await tab(tester, 1);
      await go(tester, '/orders/7');
      await tab(tester, 0);

      await Auth.logout();
      await tester.pump();
      expectNothingOf(1);
      await tester.pumpAndSettle();
      expect(page('home'), findsOneWidget);
      expectNothingOf(1);

      await tab(tester, 1);
      expect(page('orders'), findsOneWidget);
      expect(page('order 7', skipOffstage: false), findsNothing);
      expectNothingOf(1);
    });

    testWidgets('so does another person signing in in place', (tester) async {
      register();
      await mount(tester);
      await tab(tester, 1);

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      expectNothingOf(1);
      expect(find.text('orders of 2'), findsOneWidget);

      await tab(tester, 0);
      expectNothingOf(1);
    });

    testWidgets('a page covered by one opened from outside the shell', (
      tester,
    ) async {
      MagicRoute.page('/ended', () => const Text('ended'));
      register();
      await mount(tester);
      await tab(tester, 1);
      MagicRoute.push('/ended');
      await tester.pumpAndSettle();

      await Auth.logout();
      await tester.pumpAndSettle();

      expect(find.text('ended'), findsOneWidget);
      expectNothingOf(1);
    });

    testWidgets('a title set for the open page goes with the person', (
      tester,
    ) async {
      register();
      await mount(tester, '/orders');
      await go(tester, '/orders/7');
      MagicRoute.setTitle('Order of Ann');

      await Auth.login(const {'token': 't'}, _User(2));
      expect(MagicRoute.currentTitle, 'Order');
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Order');
    });

    testWidgets('a page that mounts again sets its own title', (tester) async {
      register(
        more: () => MagicRoute.page(
          '/orders/secret/page',
          () => MagicTitle(title: 'Of ${Auth.id()}', child: const Text('x')),
        ),
      );
      await mount(tester, '/orders/secret/page');
      expect(MagicRoute.currentTitle, 'Of 1');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Of 2');
    });

    testWidgets('a page above the shell keeps the title it shows', (
      tester,
    ) async {
      MagicRoute.page(
        '/ended',
        () => const MagicTitle(title: 'Ended', child: Text('ended')),
      ).stacked();
      register();
      await mount(tester);
      MagicRoute.setTitle('Home of Ann');
      await go(tester, '/ended');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      expect(find.text('ended'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Ended');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Home');
    });

    testWidgets('a page above the shell keeps the title it was given', (
      tester,
    ) async {
      MagicRoute.page(
        '/ended',
        () => const Text('ended'),
      ).title('Session').stacked();
      register();
      await mount(tester);
      MagicRoute.setTitle('Home of Ann');
      await go(tester, '/ended');
      expect(MagicRoute.currentTitle, 'Session');
      MagicRoute.setTitle('Session ended');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Session ended');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Home');
    });

    testWidgets('a covered tab that mounts again leaves the title above it', (
      tester,
    ) async {
      MagicRoute.page('/ended', () => const Text('ended')).stacked();
      register(
        more: () => MagicRoute.page(
          '/orders/secret/page',
          () => MagicTitle(title: 'Of ${Auth.id()}', child: const Text('x')),
        ),
      );
      await mount(tester, '/orders/secret/page');
      await go(tester, '/ended');
      MagicRoute.setTitle('Ended');

      await Auth.login(const {'token': 't'}, _User(2));
      expect(MagicRoute.currentTitle, 'Ended');
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Ended');

      // The title the tab set meanwhile waited for it.
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Of 2');
    });

    testWidgets('a page above the shell takes only its own title away', (
      tester,
    ) async {
      MagicRoute.page(
        '/cover',
        () => const MagicTitle(title: 'Cover', child: Text('cover')),
      ).stacked();
      MagicRoute.group(
        layout: (child) => _TabLayout(tabs: 1, child: child),
        branches: ['/'],
        routes: () => MagicRoute.page(
          '/',
          () => const MagicTitle(title: 'Order 7', child: _Scrolling('home')),
        ).title('Home'),
      );
      await mount(tester);

      for (final String title in ['Order 7', 'Set by hand']) {
        MagicRoute.setTitle(title);
        MagicRoute.push('/cover');
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'Cover');

        MagicRoute.back();
        await tester.pumpAndSettle();

        expect(MagicRoute.currentTitle, title);
      }
    });

    testWidgets('a title a tab shares with a page that closed over it goes '
        'with the person', (tester) async {
      MagicRoute.page(
        '/cover',
        () => const MagicTitle(title: 'Order of Ann', child: Text('cover')),
      ).stacked();
      MagicRoute.group(
        layout: (child) => _TabLayout(tabs: 1, child: child),
        branches: ['/'],
        routes: () =>
            MagicRoute.page('/', () => const _Scrolling('home')).title('Home'),
      );
      await mount(tester);
      MagicRoute.setTitle('Order of Ann');
      await go(tester, '/cover');
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Order of Ann');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Home');
    });

    testWidgets('the title of a layout comes back from under a page', (
      tester,
    ) async {
      MagicRoute.page(
        '/sign-in',
        () => const Text('sign in'),
      ).title('Sign in').overlay(base: '/');
      MagicRoute.group(
        layout: (child) => MagicTitle(title: 'Main layout', child: child),
        branches: ['/'],
        routes: () =>
            MagicRoute.page('/', () => const _Scrolling('home')).title('Home'),
      );
      await mount(tester);
      await go(tester, '/sign-in');
      expect(MagicRoute.currentTitle, 'Sign in');

      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(MagicRoute.currentTitle, 'Main layout');
    });

    testWidgets('the title of a layout does not replace the one of a tab', (
      tester,
    ) async {
      MagicRoute.group(
        layout: (child) => MagicTitle(
          title: 'Main layout',
          child: _TabLayout(tabs: 2, child: child),
        ),
        branches: ['/', '/orders'],
        routes: () {
          MagicRoute.page('/', () => const _Scrolling('home')).title('Home');
          MagicRoute.page(
            '/orders',
            () => const _Scrolling('orders'),
          ).title('Orders');
        },
      );
      await mount(tester);
      expect(MagicRoute.currentTitle, 'Main layout');
      await Auth.login(const {'token': 't'}, _User(2));
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Main layout');

      await tab(tester, 1);
      expect(MagicRoute.currentTitle, 'Orders');
      await Auth.login(const {'token': 't'}, _User(3));
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Orders');

      MagicRoute.setTitle('Orders of Ann');
      await Auth.login(const {'token': 't'}, _User(4));
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Orders');
    });

    testWidgets(
      'a sign-in over a tab does not bring up the title of a layout',
      (tester) async {
        MagicRoute.page(
          '/sign-in',
          () => const Text('sign in'),
        ).title('Sign in').overlay(base: '/');
        MagicRoute.group(
          layout: (child) => MagicTitle(
            title: 'Main layout',
            child: _TabLayout(tabs: 2, child: child),
          ),
          branches: ['/', '/orders'],
          routes: () {
            MagicRoute.page('/', () => const _Scrolling('home')).title('Home');
            MagicRoute.page(
              '/orders',
              () => const _Scrolling('orders'),
            ).title('Orders');
          },
        );
        await mount(tester);
        await tab(tester, 1);
        await go(tester, '/sign-in');
        expect(MagicRoute.currentTitle, 'Sign in');

        await Auth.login(const {'token': 't'}, _User(2));
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'Sign in');

        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(MagicRoute.currentTitle, 'Orders');
      },
    );

    testWidgets('a title a kept page set does not come back', (tester) async {
      register(
        more: () => MagicRoute.page(
          '/orders/secret/page',
          () => MagicTitle(title: 'Of ${Auth.id()}', child: const Text('x')),
        ),
      );
      await mount(tester, '/orders/secret/page');
      expect(MagicRoute.currentTitle, 'Of 1');
      await tab(tester, 0);
      await Auth.logout();
      await tester.pumpAndSettle();
      await tab(tester, 1);

      expect(MagicRoute.currentTitle, 'Orders');
    });

    for (final (String name, Widget Function(Widget child) place) in [
      (
        'wraps its pages only for a signed-in person',
        (child) =>
            Auth.check() ? Row(children: [Expanded(child: child)]) : child,
      ),
      (
        'keys its pages by the person',
        (child) => KeyedSubtree(key: ValueKey(Auth.id()), child: child),
      ),
    ]) {
      testWidgets('a layout that $name drops them too', (tester) async {
        MagicRoute.group(
          layout: (child) => _TabLayout(
            tabs: 2,
            child: ListenableBuilder(
              listenable: Auth.stateNotifier,
              builder: (_, _) => place(child),
            ),
          ),
          branches: ['/', '/orders'],
          routes: () {
            MagicRoute.page('/', () => const _Scrolling('home'));
            MagicRoute.page('/orders', () => const _Scrolling('orders'));
            MagicRoute.page(
              '/orders/:id',
              (String id) => _Scrolling('order $id'),
            ).stacked();
          },
        );
        await mount(tester);
        await go(tester, '/orders/7');
        await tab(tester, 0);

        await Auth.logout();
        await tester.pump();
        expectNothingOf(1);
        await tester.pumpAndSettle();
        expectNothingOf(1);

        await Auth.login(const {'token': 't'}, _User(2));
        await tester.pumpAndSettle();
        expect(find.text('home of 2'), findsOneWidget);
        await tab(tester, 1);
        expect(find.text('orders of 2'), findsOneWidget);

        await Auth.login(const {'token': 't'}, _User(3));
        await tester.pump();
        expectNothingOf(2);
        await tester.pumpAndSettle();
        expectNothingOf(2);
        expect(find.text('orders of 3'), findsOneWidget);
      });
    }

    testWidgets('a layout that takes its pages away forgets their titles', (
      tester,
    ) async {
      final ValueNotifier<bool> isOpen = ValueNotifier<bool>(true);
      addTearDown(isOpen.dispose);
      MagicRoute.group(
        layout: (child) => _TabLayout(
          tabs: 2,
          child: ListenableBuilder(
            listenable: isOpen,
            builder: (_, _) => isOpen.value ? child : const SizedBox(),
          ),
        ),
        branches: ['/', '/orders'],
        routes: () {
          MagicRoute.page('/', () => const _Scrolling('home')).title('Home');
          MagicRoute.page(
            '/orders',
            () => const _Scrolling('orders'),
          ).title('Orders');
        },
      );
      await mount(tester);
      await tab(tester, 1);
      MagicRoute.setTitle('Orders of 1');
      await tab(tester, 0);

      isOpen.value = false;
      await tester.pumpAndSettle();
      await Auth.login(const {'token': 't'}, _User(2));
      isOpen.value = true;
      await tester.pumpAndSettle();
      await tab(tester, 1);

      expect(MagicRoute.currentTitle, 'Orders');
    });

    testWidgets('a router built before auth was bound drops them too', (
      tester,
    ) async {
      Auth.unfake();
      register();
      MagicRouter.instance.routerConfig;
      Auth.fake(user: _User(1));
      await mount(tester);
      await tab(tester, 1);

      await Auth.logout();
      await tester.pumpAndSettle();

      expect(find.text('orders of null'), findsOneWidget);
      expectNothingOf(1);
    });

    testWidgets('a sign-out on the way to a page asks its guards again', (
      tester,
    ) async {
      Kernel.register('expiry', () => _Expiry());
      _Expiry.isExpired = false;
      register(middleware: ['auth']);
      joinShell(
        () => MagicRoute.page(
          '/orders/bank/page',
          () => const _Scrolling('bank'),
        ).stacked().middleware(['expiry']),
      );
      await mount(tester, '/orders');
      await go(tester, '/orders/bank/page');
      await tab(tester, 0);
      _Expiry.isExpired = true;

      await go(tester, '/orders/7');

      expect(find.text('login'), findsOneWidget);
      expect(_Scrolling.mounted, isNot(contains('order 7')));
    });

    testWidgets('a new token for the same person keeps the branches', (
      tester,
    ) async {
      register();
      await mount(tester);
      final State before = stateOf(tester, 'home');
      await tab(tester, 1);

      Auth.stateNotifier.value++;
      await tester.pumpAndSettle();

      await tab(tester, 0);
      expect(stateOf(tester, 'home'), same(before));
    });
  });

  group('middleware runs when a branch opens again', () {
    void registerGated() => register(
      more: () => MagicRoute.page(
        '/orders/gated/page',
        () => const _Scrolling('gated'),
      ).middleware(['gate']).stacked(),
    );

    testWidgets('handle() runs, and a refusal takes the page down', (
      tester,
    ) async {
      registerGated();
      await mount(tester, '/orders');
      await go(tester, '/orders/gated/page');
      final State before = stateOf(tester, 'gated');
      expect(_Gate.runs, 1);

      await tab(tester, 0);
      await tab(tester, 1);
      expect(_Gate.runs, 2);
      expect(stateOf(tester, 'gated'), same(before));

      await tab(tester, 0);
      _Gate.closed = true;
      await tab(tester, 1);
      expect(_Gate.runs, 3);
      expect(page('gated', skipOffstage: false), findsNothing);

      await tab(tester, 0);
      _Gate.closed = false;
      await tab(tester, 1);
      expect(page('gated'), findsOneWidget);
    });

    testWidgets('a guard of a page pushed in it redirects before it shows', (
      tester,
    ) async {
      registerGated();
      await mount(tester, '/orders');
      await go(tester, '/orders/gated/page');
      await tab(tester, 0);
      _Gate.closed = true;
      _Gate.redirect = '/login';

      await tester.tap(find.text('tab 1'));
      await tester.pump();
      expect(page('gated'), findsNothing);
      await tester.pumpAndSettle();

      expect(find.text('login'), findsOneWidget);
      expect(_Gate.runs, 1);
    });

    testWidgets('a redirect from a kept page does not lock its branch', (
      tester,
    ) async {
      registerGated();
      await mount(tester, '/orders');
      await go(tester, '/orders/gated/page');
      await tab(tester, 0);
      _Gate.closed = true;
      _Gate.redirect = '/';

      await tab(tester, 1);
      expect(page('home'), findsOneWidget);

      await tab(tester, 1);
      expect(page('orders'), findsOneWidget);
      expect(path(), '/orders');
    });

    testWidgets('nor does one from the page a link opened it with', (
      tester,
    ) async {
      registerGated();
      await mount(tester, '/orders/gated/page');
      await tab(tester, 0);
      _Gate.closed = true;
      _Gate.redirect = '/';

      await tab(tester, 1);
      expect(page('home'), findsOneWidget);

      await tab(tester, 1);
      expect(page('orders'), findsOneWidget);
    });

    testWidgets('a sheet that refuses to close keeps the place of a branch', (
      tester,
    ) async {
      bool canDismiss = false;
      register(
        more: () => MagicRoute.page(
          '/sheet/here',
          () => const SizedBox(height: 200, child: Text('sheet')),
        ).overlay(base: '/', canDismiss: () => canDismiss),
      );
      await mount(tester, '/orders');
      await go(tester, '/orders/7');
      final State detail = stateOf(tester, 'order 7');
      await tab(tester, 0);
      final MagicShell shell = MagicShell.of(
        tester.element(find.text('open 0')),
      );
      await go(tester, '/sheet/here');

      shell.open(1);
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsOneWidget);

      canDismiss = true;
      shell.open(1);
      await tester.pumpAndSettle();
      expect(stateOf(tester, 'order 7'), same(detail));
      expect(page('order 7'), findsOneWidget);
    });

    testWidgets('an answer that comes after another tab opened drops nothing', (
      tester,
    ) async {
      final List<Completer<bool>> answers = <Completer<bool>>[];
      Kernel.register('slow', () => _Slow(answers));
      register(
        more: () => MagicRoute.page(
          '/orders/slow/page',
          () => const _Scrolling('slow'),
        ).middleware(['slow']).stacked(),
      );
      await mount(tester, '/settings');
      await go(tester, '/settings/password');
      final State password = stateOf(tester, 'password');
      MagicRoute.to('/orders/slow/page');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      answers.single.complete(true);
      await tester.pumpAndSettle();
      await tab(tester, 0);
      await tab(tester, 1);
      expect(answers, hasLength(2));
      await tab(tester, 0);

      answers.last.complete(false);
      await tester.pumpAndSettle();
      expect(page('home'), findsOneWidget);

      await tab(tester, 2);
      expect(stateOf(tester, 'password'), same(password));
      expect(page('password'), findsOneWidget);
      await tab(tester, 1);
      answers.last.complete(true);
      await tester.pumpAndSettle();
      expect(path(), '/orders/slow/page');
      expect(page('slow'), findsOneWidget);
    });

    testWidgets('redirectTarget is asked once for each page', (tester) async {
      Kernel.register('asked', () => _Asked());
      register(middleware: ['asked']);
      await mount(tester);

      _Asked.locations.clear();
      await go(tester, '/orders/7');
      // The branch opens on its first page, and the page goes over it.
      expect(_Asked.locations, ['/orders/7', '/orders']);

      _Asked.locations.clear();
      MagicRoute.push('/orders/8');
      await tester.pumpAndSettle();
      expect(_Asked.locations, ['/orders/8']);

      _Asked.locations.clear();
      MagicRoute.replace('/orders/9');
      await tester.pumpAndSettle();
      expect(_Asked.locations, ['/orders/9']);

      await tab(tester, 0);
      _Asked.locations.clear();
      await tab(tester, 1);
      expect(_Asked.locations, ['/orders/7', '/orders/9', '/orders']);
    });

    testWidgets('a guard that refuses a kept page is asked once', (
      tester,
    ) async {
      registerGated();
      await mount(tester, '/orders');
      await go(tester, '/orders/gated/page');
      await tab(tester, 0);
      _Gate.closed = true;
      _Gate.redirect = '/login';
      _Gate.asked = 0;

      await tab(tester, 1);

      expect(find.text('login'), findsOneWidget);
      expect(_Gate.asked, 1);
    });

    testWidgets('a guard of its first page stores the intended URL', (
      tester,
    ) async {
      register();
      joinShell(
        () => MagicRoute.page('/settings/team', () => const _Scrolling('team')),
        middleware: ['auth'],
      );
      await mount(tester);
      await go(tester, '/settings/team');
      await tab(tester, 0);
      await Auth.logout();
      await tester.pumpAndSettle();

      await go(tester, '/settings/team');

      expect(find.text('login'), findsOneWidget);
      expect(MagicRouter.instance.pullIntendedUrl(), '/settings/team');
    });
  });

  group('the rest of the router works inside branches', () {
    testWidgets('currentPath, currentRoute, the title and the query', (
      tester,
    ) async {
      register();
      await mount(tester);
      expect(MagicRoute.currentTitle, 'Home');
      MagicRoute.to('/orders', query: {'tab': 'late'});
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Orders');

      await tab(tester, 0);
      expect(path(), '/');
      expect(MagicRoute.currentTitle, 'Home');
      expect(MagicRouter.instance.currentRoute?.fullPath, '/');
      expect(MagicRouter.instance.queryParameter('tab'), isNull);

      await tab(tester, 1);
      expect(MagicRouter.instance.currentLocation, '/orders?tab=late');
      expect(MagicRoute.currentTitle, 'Orders');
      expect(MagicRouter.instance.queryParameter('tab'), 'late');
    });

    testWidgets('a title a page set belongs to its branch', (tester) async {
      register(
        more: () => MagicRoute.page(
          '/orders/named/page',
          () => const MagicTitle(title: 'Order of Ann', child: Text('named')),
        ).stacked(),
      );
      await mount(tester, '/orders');
      await go(tester, '/orders/named/page');
      expect(MagicRoute.currentTitle, 'Order of Ann');

      await tab(tester, 0);
      expect(MagicRoute.currentTitle, 'Home');
      await tab(tester, 1);
      expect(MagicRoute.currentTitle, 'Order of Ann');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Orders');
    });

    testWidgets('a tab page gets its title back as a stacked page closes', (
      tester,
    ) async {
      final ValueNotifier<String> title = ValueNotifier<String>(
        'Orders of Ann',
      );
      addTearDown(title.dispose);
      register(
        more: () {
          MagicRoute.page(
            '/orders/all/open',
            () => ListenableBuilder(
              listenable: title,
              builder: (_, _) =>
                  MagicTitle(title: title.value, child: const Text('list')),
            ),
          );
          MagicRoute.page(
            '/orders/named/page',
            () => const MagicTitle(title: 'Order of Ann', child: Text('named')),
          ).stacked();
        },
      );
      await mount(tester, '/orders');
      await go(tester, '/orders/all/open');
      await go(tester, '/orders/named/page');

      title.value = 'Orders of Bob';
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Order of Ann');

      await tab(tester, 0);
      title.value = 'Orders of Cid';
      await tester.pumpAndSettle();
      await tab(tester, 1);
      expect(MagicRoute.currentTitle, 'Order of Ann');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Orders of Cid');
    });

    testWidgets('to() in a branch keeps the title of the new page', (
      tester,
    ) async {
      register(
        more: () {
          for (final String name in ['one', 'two']) {
            MagicRoute.page(
              '/orders/all/$name',
              () => MagicTitle(title: name, child: Text(name)),
            );
          }
        },
      );
      await mount(tester, '/orders/all/one');

      await go(tester, '/orders/all/two');

      expect(MagicRoute.currentTitle, 'two');
    });

    testWidgets('a title that changes in a hidden branch waits for it', (
      tester,
    ) async {
      final ValueNotifier<String> title = ValueNotifier<String>('Ann');
      addTearDown(title.dispose);
      register(
        more: () => MagicRoute.page(
          '/orders/named/page',
          () => ListenableBuilder(
            listenable: title,
            builder: (_, _) =>
                MagicTitle(title: title.value, child: const Text('named')),
          ),
        ).stacked(),
      );
      await mount(tester, '/orders');
      await go(tester, '/orders/named/page');
      await tab(tester, 0);

      title.value = 'Bob';
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'Home');

      await tab(tester, 2);
      await tab(tester, 0);
      expect(MagicRoute.currentTitle, 'Home');

      await tab(tester, 1);
      expect(MagicRoute.currentTitle, 'Bob');
    });

    testWidgets('a hidden page that goes away leaves the visible title', (
      tester,
    ) async {
      final ValueNotifier<bool> isTitled = ValueNotifier<bool>(true);
      addTearDown(isTitled.dispose);
      register(
        more: () {
          MagicRoute.page(
            '/orders/named/page',
            () => ListenableBuilder(
              listenable: isTitled,
              builder: (_, _) => isTitled.value
                  ? const MagicTitle(title: 'Ann', child: Text('named'))
                  : const Text('named'),
            ),
          ).title('Named').stacked();
          MagicRoute.page(
            '/about/us',
            () => const MagicTitle(title: 'About us', child: Text('about')),
          );
        },
      );
      await mount(tester, '/orders');
      await go(tester, '/orders/named/page');
      await go(tester, '/about/us');
      expect(MagicRoute.currentTitle, 'About us');

      isTitled.value = false;
      await tester.pumpAndSettle();
      expect(MagicRoute.currentTitle, 'About us');

      await tab(tester, 1);
      expect(find.text('named'), findsOneWidget);
      expect(MagicRoute.currentTitle, isNot('Ann'));
    });

    testWidgets('a page outside the shell keeps its title as the shell goes', (
      tester,
    ) async {
      MagicRoute.page(
        '/goodbye',
        () => const MagicTitle(title: 'Goodbye', child: Text('goodbye')),
      );
      register(
        more: () => MagicRoute.page(
          '/orders/named/page',
          () => const MagicTitle(title: 'Ann', child: Text('named')),
        ).stacked(),
      );
      await mount(tester, '/orders');
      await go(tester, '/orders/named/page');
      await go(tester, '/goodbye');

      expect(MagicRoute.currentTitle, 'Goodbye');
    });

    testWidgets('comparing currentPath keeps back() off another branch', (
      tester,
    ) async {
      // What the documentation tells a page to do after an await.
      register();
      await mount(tester, '/orders');
      await go(tester, '/orders/7');
      final String? here = path();
      await tab(tester, 2);
      await go(tester, '/settings/password');

      expect(stateOf(tester, 'order 7').mounted, isTrue);
      expect(path(), isNot(here));
      await tab(tester, 1);
      expect(path(), here);
    });

    testWidgets('toNamed() opens the branch of the page', (tester) async {
      register();
      await mount(tester);
      MagicRoute.toNamed('orders.show', params: {'id': '7'});
      await tester.pumpAndSettle();

      expect(page('order 7'), findsOneWidget);
      expect(find.text('open 1'), findsOneWidget);
    });

    testWidgets('an overlay opens over the branch and closes to it', (
      tester,
    ) async {
      register(
        more: () => MagicRoute.page(
          '/orders/add/sheet',
          () => const SizedBox(height: 200, child: Text('sheet')),
        ).title('Add').overlay(base: '/orders'),
      );
      await mount(tester);
      await tab(tester, 1);
      final State list = stateOf(tester, 'orders');

      await go(tester, '/orders/add/sheet');
      expect(find.text('sheet'), findsOneWidget);
      expect(path(), '/orders/add/sheet');
      expect(MagicRoute.currentTitle, 'Add');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsNothing);
      expect(stateOf(tester, 'orders'), same(list));
      expect(path(), '/orders');
      expect(MagicRoute.currentTitle, 'Orders');
    });

    testWidgets('an overlay reached cold opens over its base', (tester) async {
      register(
        more: () => MagicRoute.page(
          '/orders/add/sheet',
          () => const SizedBox(height: 200, child: Text('sheet')),
        ).overlay(base: '/orders'),
      );
      await mount(tester, '/orders/add/sheet');

      expect(find.text('sheet'), findsOneWidget);
      expect(page('orders'), findsOneWidget);
      expect(find.text('open 1'), findsOneWidget);
    });

    for (final (String verb, void Function(String) open) in [
      ('to()', MagicRoute.to),
      ('push()', MagicRoute.push),
      ('replace()', MagicRoute.replace),
    ]) {
      testWidgets('$verb from a sheet closes it and opens in the shell', (
        tester,
      ) async {
        bool canDismiss = false;
        register(
          more: () => MagicRoute.page(
            '/orders/add/sheet',
            () => const SizedBox(height: 200, child: Text('sheet')),
          ).overlay(base: '/orders', canDismiss: () => canDismiss),
        );
        await mount(tester, '/orders');
        final State list = stateOf(tester, 'orders');
        await go(tester, '/orders/add/sheet');

        if (verb != 'replace()') {
          open('/orders/7');
          await tester.pumpAndSettle();
          expect(find.text('sheet'), findsOneWidget, reason: 'it refused');
          expect(page('order 7'), findsNothing);
        }

        canDismiss = true;
        open('/orders/7');
        await tester.pumpAndSettle();
        expect(find.text('sheet'), findsNothing);
        expect(page('order 7'), findsOneWidget);

        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(stateOf(tester, 'orders'), same(list));
        expect(page('orders'), findsOneWidget);
      });
    }

    testWidgets('a page over the shell and a sheet over that close with it', (
      tester,
    ) async {
      MagicRoute.page('/player', () => const Text('player')).stacked();
      MagicRoute.page(
        '/player/queue',
        () => const SizedBox(height: 200, child: Text('queue')),
      ).overlay(base: '/player');
      register();
      await mount(tester);
      await go(tester, '/player');
      await go(tester, '/player/queue');

      MagicRoute.replace('/orders/7');
      await tester.pumpAndSettle();
      expect(page('order 7'), findsOneWidget);

      await go(tester, '/player');
      await go(tester, '/settings/password');
      expect(page('password'), findsOneWidget);
      expect(find.text('open 2'), findsOneWidget);
    });

    testWidgets(
      'a redirect into the shell from over a sheet closes the sheet',
      (tester) async {
        MagicRoute.page(
          '/offer',
          () => const Text('offer'),
        ).stacked().middleware(['gate']);
        register(
          more: () => MagicRoute.page(
            '/orders/add/sheet',
            () => const SizedBox(height: 200, child: Text('sheet')),
          ).overlay(base: '/orders'),
        );
        _Gate.closed = true;
        _Gate.redirect = '/orders/7';
        await mount(tester, '/orders/add/sheet');

        await go(tester, '/offer');

        expect(find.text('sheet'), findsNothing);
        expect(page('order 7'), findsOneWidget);
      },
    );

    testWidgets('a middleware that throws leaves the open branch', (
      tester,
    ) async {
      Kernel.register('broken', () => _Broken());
      register(
        more: () => MagicRoute.page(
          '/orders/broken/page',
          () => const _Scrolling('broken'),
        ).stacked().middleware(['broken']),
      );
      _Broken.isBroken = false;
      await mount(tester, '/orders');
      await go(tester, '/orders/broken/page');
      await tab(tester, 0);
      _Broken.isBroken = true;

      await tab(tester, 1);

      expect(page('home'), findsOneWidget);
      expect(find.text('open 0'), findsOneWidget);
    });

    /// A page of tab 1 whose guard throws once `_Broken.isBroken`.
    void registerBroken() {
      Kernel.register('broken', () => _Broken());
      register(
        more: () => MagicRoute.page(
          '/orders/broken/page',
          () => const _Scrolling('broken'),
        ).stacked().middleware(['broken']),
      );
      _Broken.isBroken = false;
      addTearDown(() => _Broken.isBroken = false);
    }

    for (final (String where, String start) in [
      ('a page pushed in it', '/orders'),
      ('the page a link opened it with', '/orders/broken/page'),
    ]) {
      testWidgets('a middleware of $where that throws does not lock a tab', (
        tester,
      ) async {
        final log = Log.fake();
        registerBroken();
        await mount(tester, start);
        await go(tester, '/orders/broken/page');
        await tab(tester, 2);
        await go(tester, '/settings/password');
        final State password = stateOf(tester, 'password');
        await tab(tester, 0);
        _Broken.isBroken = true;

        await tab(tester, 1);
        expect(page('home'), findsOneWidget);
        expect(
          log.entries.where((entry) => entry.message.contains('broken')),
          hasLength(1),
        );

        await tab(tester, 1);
        expect(page('orders'), findsOneWidget);
        expect(path(), '/orders');

        // The place of another tab is not the one the guard spoke of.
        await tab(tester, 2);
        expect(stateOf(tester, 'password'), same(password));
        expect(page('password'), findsOneWidget);
      });
    }

    testWidgets('to() a sound page of a tab whose kept page throws opens it', (
      tester,
    ) async {
      registerBroken();
      await mount(tester, '/orders');
      await go(tester, '/orders/broken/page');
      await tab(tester, 0);
      _Broken.isBroken = true;

      await go(tester, '/orders/7');
      expect(page('order 7'), findsOneWidget);
      final State order = stateOf(tester, 'order 7');

      await tab(tester, 0);
      await tab(tester, 1);
      expect(stateOf(tester, 'order 7'), same(order));
      expect(page('order 7'), findsOneWidget);
    });

    testWidgets('and clearHistory still empties the history on the way', (
      tester,
    ) async {
      registerBroken();
      await mount(tester, '/settings');
      await go(tester, '/orders');
      await go(tester, '/orders/broken/page');
      await tab(tester, 0);
      _Broken.isBroken = true;
      expect(MagicRouter.instance.historyDepth, isPositive);

      MagicRoute.to('/orders/7', clearHistory: true);
      await tester.pumpAndSettle();
      expect(page('order 7'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(page('settings'), findsNothing);
    });

    testWidgets('the not-found page keeps the open branch when it is pushed', (
      tester,
    ) async {
      register(
        more: () => MagicRoute.notFound((path) => Text('no $path')).stacked(),
      );
      await mount(tester);
      await tab(tester, 1);

      await go(tester, '/orders/7/nowhere');
      expect(find.text('no /orders/7/nowhere'), findsOneWidget);
      expect(find.text('open 1'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(page('orders'), findsOneWidget);
    });

    testWidgets('the not-found page opens cold and yields to later routes', (
      tester,
    ) async {
      register(more: () => MagicRoute.notFound((path) => Text('no $path')));
      MagicRoute.group(
        layout: (child) => child,
        routes: () => MagicRoute.page('/late', () => const Text('late')),
      );
      await mount(tester, '/settings/nowhere');
      expect(find.text('no /settings/nowhere'), findsOneWidget);
      expect(find.text('open 0'), findsOneWidget);

      await go(tester, '/late');
      expect(find.text('late'), findsOneWidget);
    });

    testWidgets('wrapPage, clipBehavior and transparentPages', (tester) async {
      register(
        wrapPage: (page, state) =>
            KeyedSubtree(key: ValueKey('at ${state.uri.path}'), child: page),
        clipBehavior: Clip.none,
        transparentPages: true,
      );
      await mount(tester);
      await tab(tester, 1);

      expect(find.byKey(const ValueKey('at /orders')), findsOneWidget);
      final Navigator navigator = tester.widget<Navigator>(
        find
            .ancestor(of: page('orders'), matching: find.byType(Navigator))
            .first,
      );
      expect(navigator.clipBehavior, Clip.none);
      final Material ground = tester.widget<Material>(
        find
            .ancestor(of: page('orders'), matching: find.byType(Material))
            .first,
      );
      expect(ground.type, MaterialType.transparency);
    });

    testWidgets('a page transition runs inside the branch', (tester) async {
      register(
        more: () => MagicRoute.page(
          '/orders/faded/page',
          () => const _Scrolling('faded'),
        ).stacked().transition(RouteTransition.fade),
      );
      await mount(tester, '/orders');

      MagicRoute.to('/orders/faded/page');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(page('orders'), findsOneWidget);
      expect(page('faded'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(page('orders'), findsNothing);
    });

    testWidgets('a hidden branch lets go of the keyboard', (tester) async {
      final FocusNode focus = FocusNode();
      addTearDown(focus.dispose);
      register(
        more: () => MagicRoute.page(
          '/orders/search/box',
          () => TextField(focusNode: focus),
        ),
      );
      await mount(tester, '/orders/search/box');
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);

      await tab(tester, 0);
      expect(focus.hasFocus, isFalse);
    });

    testWidgets('defaultStacked does not stack a branch on itself', (
      tester,
    ) async {
      MagicRouter.instance.defaultStacked = true;
      register();
      await mount(tester);

      await go(tester, '/orders');
      expect(find.text('open 1'), findsOneWidget);
      expect(MagicRouter.instance.routerConfig.canPop(), isFalse);
    });
  });

  group('an address that does not decode', () {
    /// Tab 1 with order 7 pushed over the list, in front or behind tab 2.
    Future<State> placeInOrders(WidgetTester tester) async {
      await mount(tester);
      await tab(tester, 1);
      await go(tester, '/orders/7');

      return stateOf(tester, 'order 7');
    }

    Future<void> openLink(WidgetTester tester, String link) async {
      await tester.binding.handlePushRoute(link);
      // The observer of the View the binding mounted before the test.
      tester.takeException();
      await tester.pumpAndSettle();
    }

    for (final (String verb, void Function(String) navigate) in [
      ('to()', MagicRoute.to),
      ('push()', MagicRoute.push),
    ]) {
      testWidgets('$verb to a stacked not-found page stays in the tab', (
        tester,
      ) async {
        register(
          more: () => MagicRoute.notFound((path) => Text('no $path')).stacked(),
        );
        final State order = await placeInOrders(tester);

        navigate('/settings/%FF');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('no /settings/%FF'), findsOneWidget);
        expect(find.text('open 1'), findsOneWidget);

        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(stateOf(tester, 'order 7'), same(order));
        expect(path(), '/orders/7');
        MagicRoute.back();
        await tester.pumpAndSettle();
        expect(page('orders'), findsOneWidget);
      });
    }

    for (final (String how, Future<void> Function(WidgetTester) open) in [
      ('to()', (tester) => go(tester, '/orders/%FF')),
      ('a link', (tester) => openLink(tester, '/orders/%FF')),
    ]) {
      testWidgets('$how to an unstacked one keeps the place of the tab', (
        tester,
      ) async {
        register(more: () => MagicRoute.notFound((path) => Text('no $path')));
        final State order = await placeInOrders(tester);

        await open(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('no /orders/%FF'), findsOneWidget);

        await tab(tester, 1);
        expect(stateOf(tester, 'order 7'), same(order));
        expect(page('order 7'), findsOneWidget);
      });

      testWidgets('back() after $how returns to the tab and the page', (
        tester,
      ) async {
        register(more: () => MagicRoute.notFound((path) => Text('no $path')));
        await placeInOrders(tester);

        await open(tester);
        MagicRoute.back();
        await tester.pumpAndSettle();

        expect(page('order 7'), findsOneWidget);
        expect(find.text('open 1'), findsOneWidget);
        expect(path(), '/orders/7');
      });
    }

    testWidgets('a link leaves the page a hidden tab holds', (tester) async {
      register(more: () => MagicRoute.notFound((path) => Text('no $path')));
      final State order = await placeInOrders(tester);
      await tab(tester, 2);

      await openLink(tester, '/orders/%FF?a=%FF');
      expect(find.text('no /orders/%FF'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(page('settings'), findsOneWidget);
      expect(find.text('open 2'), findsOneWidget);
      await tab(tester, 1);
      expect(stateOf(tester, 'order 7'), same(order));
      expect(page('order 7'), findsOneWidget);
    });

    testWidgets('without a not-found page every tab stays as it is', (
      tester,
    ) async {
      register();
      final State order = await placeInOrders(tester);

      await go(tester, '/orders/%FF');
      MagicRoute.push('/orders/%FF');
      await tester.pumpAndSettle();
      await openLink(tester, '/orders/%FF');

      expect(tester.takeException(), isNull);
      expect(stateOf(tester, 'order 7'), same(order));
      expect(page('order 7'), findsOneWidget);
      await tab(tester, 2);
      await tab(tester, 1);
      expect(page('order 7'), findsOneWidget);
    });

    testWidgets('at the root of a branch is a miss as well', (tester) async {
      register(more: () => MagicRoute.notFound((path) => Text('no $path')));
      await mount(tester, '/%FF');
      expect(find.text('no /%FF'), findsOneWidget);

      await go(tester, '/orders%FF');
      expect(find.text('no /orders%FF'), findsOneWidget);
      for (final (int index, String label) in ['orders', 'settings'].indexed) {
        await tab(tester, index + 1);
        expect(page(label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    for (final (int index, String start) in branches.indexed) {
      testWidgets('a redirect with such a query is followed from $start', (
        tester,
      ) async {
        _Gate.redirect = '/orders/9?q=%FF&n=%C3%A7';
        register(
          more: () => MagicRoute.page(
            '/orders/gated/:id',
            (String id) => _Scrolling('gated $id'),
          ).middleware(['gate']).stacked(),
        );
        await mount(tester, start);

        void expectRedirected() {
          expect(tester.takeException(), isNull);
          expect(page('order 9'), findsOneWidget);
          expect(find.text('open 1'), findsOneWidget);
          expect(MagicRouter.instance.queryParameter('q'), '%FF');
          expect(MagicRouter.instance.queryParameter('n'), 'ç');
        }

        // 1. Asked as the page opens.
        _Gate.closed = true;
        await go(tester, '/orders/gated/1');
        expectRedirected();

        // 2. Asked of a page the branch was left at.
        _Gate.closed = false;
        await go(tester, '/orders/gated/2');
        expect(page('gated 2'), findsOneWidget);
        await tab(tester, index == 1 ? 0 : index);
        _Gate.closed = true;
        await tab(tester, 1);
        expectRedirected();
      });
    }

    testWidgets('a redirect to one opens the not-found page', (tester) async {
      _Gate.redirect = '/settings/%FF';
      register(
        more: () {
          MagicRoute.page(
            '/orders/gated/:id',
            (String id) => Text(id),
          ).middleware(['gate']).stacked();
          MagicRoute.notFound((path) => Text('no $path')).stacked();
        },
      );
      final State order = await placeInOrders(tester);

      _Gate.closed = true;
      await go(tester, '/orders/gated/1');
      expect(find.text('no /settings/%FF'), findsOneWidget);
      expect(find.text('open 1'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(stateOf(tester, 'order 7'), same(order));
      expect(page('order 7'), findsOneWidget);
    });
  });

  group('system back', () {
    testWidgets('pops in the open branch, then leaves the app', (tester) async {
      final List<Object?> handled = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
            handled.add(call.arguments);
          }
          return null;
        },
      );
      register();
      await mount(tester, '/orders');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      final GoRouterDelegate delegate =
          MagicRouter.instance.routerConfig.routerDelegate;

      await go(tester, '/orders/7');
      expect(handled.last, isTrue);

      // The page open in the hidden branch does not hold the button.
      await tab(tester, 0);
      expect(handled.last, isFalse);
      expect(await delegate.popRoute(), isFalse);

      await tab(tester, 1);
      expect(handled.last, isTrue);
      expect(await delegate.popRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(page('orders'), findsOneWidget);
      expect(handled.last, isFalse);
      expect(await delegate.popRoute(), isFalse);
    });
  });

  group('on the web', () {
    late List<Map<Object?, Object?>> reports;
    late int steps;

    Future<void> mountWeb(WidgetTester tester, String location) async {
      reports = <Map<Object?, Object?>>[];
      steps = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        (MethodCall call) async {
          if (call.method == 'routeInformationUpdated') {
            reports.add(call.arguments as Map<Object?, Object?>);
          }
          return null;
        },
      );
      MagicRouter.instance.browserBack = (int count) => steps += count;
      await mount(tester, location);
    }

    RouteInformation entry() {
      final GoRouter router = MagicRouter.instance.routerConfig;

      return router.routeInformationParser.restoreRouteInformation(
        router.routerDelegate.currentConfiguration,
      )!;
    }

    Future<void> browserTo(WidgetTester tester, RouteInformation entry) async {
      await MagicRouter.instance.routerConfig.routeInformationProvider
          .didPushRouteInformation(entry);
      await tester.pumpAndSettle();
    }

    testWidgets('Back and Forward go through the branches in visit order', (
      tester,
    ) async {
      register();
      await mountWeb(tester, '/orders');
      await go(tester, '/orders/7');
      final State detail = stateOf(tester, 'order 7');
      final RouteInformation orders = entry();
      reports.clear();

      await tab(tester, 0);
      expect(reports.single['uri'], '/');
      expect(reports.single['replace'], isFalse);
      final RouteInformation home = entry();

      await browserTo(tester, orders);
      expect(stateOf(tester, 'order 7'), same(detail));
      expect(page('order 7'), findsOneWidget);
      expect(path(), '/orders/7');

      await browserTo(tester, home);
      expect(page('home'), findsOneWidget);
      expect(path(), '/');
    });

    testWidgets('Back into a kept branch asks the guards of its pages', (
      tester,
    ) async {
      register(
        more: () => MagicRoute.page(
          '/orders/gated/page',
          () => const _Scrolling('gated'),
        ).middleware(['gate']).stacked(),
      );
      await mountWeb(tester, '/orders');
      await go(tester, '/orders/gated/page');
      final RouteInformation gated = entry();
      await tab(tester, 0);
      _Gate.closed = true;
      _Gate.redirect = '/login';
      _Gate.asked = 0;

      await MagicRouter.instance.routerConfig.routeInformationProvider
          .didPushRouteInformation(gated);
      await tester.pump();
      expect(page('gated'), findsNothing);
      await tester.pumpAndSettle();

      expect(find.text('login'), findsOneWidget);
      expect(_Gate.asked, 1);
    });

    for (final (String where, String start) in [
      ('a page pushed in it', '/orders'),
      ('the page a link opened it with', '/orders/gated/page'),
    ]) {
      testWidgets('a tab opens on its first page after the guard of $where '
          'refused Back', (tester) async {
        register(
          more: () => MagicRoute.page(
            '/orders/gated/page',
            () => const _Scrolling('gated'),
          ).middleware(['gate']).stacked(),
        );
        await mountWeb(tester, start);
        await go(tester, '/orders/gated/page');
        final RouteInformation gated = entry();
        await tab(tester, 2);
        await go(tester, '/settings/password');
        final State password = stateOf(tester, 'password');
        await tab(tester, 0);
        _Gate.closed = true;
        _Gate.redirect = '/';

        await browserTo(tester, gated);
        expect(page('home'), findsOneWidget);
        expect(find.text('open 0'), findsOneWidget);

        await tab(tester, 1);
        expect(page('orders'), findsOneWidget);
        expect(path(), '/orders');
        await tab(tester, 2);
        expect(stateOf(tester, 'password'), same(password));
        expect(page('password'), findsOneWidget);
      });
    }

    testWidgets('so does one whose guard refused Back inside the open tab', (
      tester,
    ) async {
      register(
        more: () => MagicRoute.page(
          '/orders/gated/page',
          () => const _Scrolling('gated'),
        ).middleware(['gate']),
      );
      await mountWeb(tester, '/orders/gated/page');
      final RouteInformation gated = entry();
      await go(tester, '/orders/7');
      _Gate.closed = true;
      _Gate.redirect = '/';

      await browserTo(tester, gated);
      expect(page('home'), findsOneWidget);

      await tab(tester, 1);
      expect(page('orders'), findsOneWidget);
      expect(path(), '/orders');
    });

    testWidgets('a guard that throws on Back does not lock the tab either', (
      tester,
    ) async {
      Kernel.register('broken', () => _Broken());
      register(
        more: () => MagicRoute.page(
          '/orders/broken/page',
          () => const _Scrolling('broken'),
        ).stacked().middleware(['broken']),
      );
      _Broken.isBroken = false;
      addTearDown(() => _Broken.isBroken = false);
      await mountWeb(tester, '/orders');
      await go(tester, '/orders/broken/page');
      final RouteInformation broken = entry();
      await tab(tester, 0);
      _Broken.isBroken = true;

      await browserTo(tester, broken);
      await tab(tester, 0);
      await tab(tester, 1);

      expect(page('orders'), findsOneWidget);
      expect(path(), '/orders');
    });

    for (final (String where, bool isOpenTab) in [
      ('another tab', false),
      ('the open tab', true),
    ]) {
      testWidgets('a guard that throws on Back into $where keeps the page and '
          'the place of its tab', (tester) async {
        Kernel.register('broken', () => _Broken());
        register(
          more: () => MagicRoute.page(
            '/orders/broken/page',
            () => const _Scrolling('broken'),
          ).stacked().middleware(['broken']),
        );
        _Broken.isBroken = false;
        addTearDown(() => _Broken.isBroken = false);
        await mountWeb(tester, '/orders');
        await go(tester, '/orders/broken/page');
        final RouteInformation broken = entry();
        await go(tester, isOpenTab ? '/orders/7' : '/settings/password');
        final String label = isOpenTab ? 'order 7' : 'password';
        final State before = stateOf(tester, label);
        _Broken.isBroken = true;

        await browserTo(tester, broken);
        expect(stateOf(tester, label), same(before));
        expect(page(label), findsOneWidget);
        expect(find.text('open ${isOpenTab ? 1 : 2}'), findsOneWidget);

        _Broken.isBroken = false;
        await tab(tester, 0);
        await tab(tester, isOpenTab ? 1 : 2);
        expect(stateOf(tester, label), same(before));
        expect(page(label), findsOneWidget);
      });
    }

    for (final bool isThrown in [true, false]) {
      testWidgets(
        'a Back that ${isThrown ? 'throws' : 'is redirected to a '
                  'page that throws'} keeps the title of a page another layout '
        'covers',
        (tester) async {
          Kernel.register('gate', () => _Gate());
          Kernel.register('broken', () => _Broken());
          addTearDown(() => _Broken.isBroken = false);
          _Broken.isBroken = false;
          register(
            more: () => MagicRoute.page(
              '/orders/gated/page',
              () =>
                  const MagicTitle(title: 'Gated', child: _Scrolling('gated')),
            ).middleware([isThrown ? 'broken' : 'gate']).stacked(),
          );
          MagicRoute.page(
            '/failing',
            () => const Text('failing'),
          ).middleware(['broken']);
          MagicRoute.group(
            layout: (child) => _TabLayout(tabs: 1, child: child),
            branches: ['/shop'],
            routes: () {
              MagicRoute.page(
                '/shop',
                () => const _Scrolling('shop'),
              ).stacked();
            },
          );
          await mountWeb(tester, '/orders');
          await go(tester, '/orders/gated/page');
          final RouteInformation gated = entry();
          expect(MagicRoute.currentTitle, 'Gated');
          await go(tester, '/shop');
          _Broken.isBroken = true;
          _Gate.closed = true;
          _Gate.redirect = '/failing';

          await browserTo(tester, gated);
          expect(page('shop'), findsOneWidget);

          _Broken.isBroken = false;
          _Gate.closed = false;
          await browserTo(tester, gated);
          expect(page('gated'), findsOneWidget);
          expect(MagicRoute.currentTitle, 'Gated');
        },
      );
    }

    for (final bool canDismiss in [false, true]) {
      testWidgets(
        canDismiss
            ? 'a redirected Back that closes a sheet forgets the page beneath'
            : 'a redirected Back that a sheet refuses keeps the title beneath',
        (tester) async {
          bool isDismissible = canDismiss;
          register(
            more: () {
              MagicRoute.page(
                '/orders/gated/page',
                () => const MagicTitle(
                  title: 'Gated',
                  child: _Scrolling('gated'),
                ),
              ).title('Item').middleware(['gate']).stacked();
              MagicRoute.page(
                '/orders/add/sheet',
                () => const SizedBox(height: 200, child: Text('sheet')),
              ).overlay(base: '/orders', canDismiss: () => isDismissible);
            },
          );
          await mountWeb(tester, '/orders');
          await go(tester, '/orders/gated/page');
          final RouteInformation gated = entry();
          await go(tester, '/orders/add/sheet');
          expect(find.text('sheet'), findsOneWidget);
          _Gate.closed = true;
          _Gate.redirect = '/settings';

          await browserTo(tester, gated);
          expect(page('settings'), canDismiss ? findsOneWidget : findsNothing);

          _Gate.closed = false;
          isDismissible = true;
          if (canDismiss) {
            await tab(tester, 1);
            expect(page('orders'), findsOneWidget);
            return;
          }

          await browserTo(tester, gated);
          expect(find.text('sheet'), findsNothing);
          expect(page('gated'), findsOneWidget);
          expect(MagicRoute.currentTitle, 'Gated');
        },
      );
    }

    testWidgets('back() in a branch opened again does not leave it', (
      tester,
    ) async {
      // The entry before the current one is the other branch, not the page
      // beneath, although the page once owned an entry of its own.
      register();
      await mountWeb(tester, '/orders');
      await go(tester, '/orders/7');
      await tab(tester, 0);
      await tab(tester, 1);

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(steps, 0);
      expect(page('orders'), findsOneWidget);
      expect(find.text('open 1'), findsOneWidget);
    });

    testWidgets('a stacked page in another branch adds one entry', (
      tester,
    ) async {
      register();
      await mountWeb(tester, '/');
      reports.clear();

      await go(tester, '/settings/password');

      expect(reports.single['uri'], '/settings/password');
      expect(reports.single['replace'], isFalse);
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(steps, 0);
      expect(page('settings'), findsOneWidget);
    });
  });

  group('registration', () {
    test('a branch that names no page of the shell stops the build', () {
      for (final String branch in ['/gone', '/orders/:id', '/sheet', '/%FF']) {
        MagicRouter.reset();
        MagicRoute.page('/gone', () => const SizedBox());
        MagicRoute.group(
          layout: (child) => child,
          branches: ['/', branch],
          routes: () {
            MagicRoute.page('/', () => const SizedBox());
            MagicRoute.page('/orders/:id', (id) => const SizedBox());
            MagicRoute.page('/%FF', () => const SizedBox());
            MagicRoute.page(
              '/sheet',
              () => const SizedBox(),
            ).overlay(base: '/');
          },
        );

        expect(
          () => MagicRouter.instance.routerConfig,
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains(branch),
            ),
          ),
        );
      }
    });

    test('a branch in a group with a prefix is named by its full path', () {
      void build(String branch) {
        MagicRouter.reset();
        MagicRoute.group(
          prefix: '/app',
          layout: (child) => child,
          branches: [branch],
          routes: () => MagicRoute.page('/a', () => const SizedBox()),
        );
        MagicRouter.instance.routerConfig;
      }

      expect(
        () => build('/a'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('prefix'), contains('/app/a')),
          ),
        ),
      );
      build('/app/a');
    });

    test('a branch declared twice stops the build', () {
      MagicRoute.group(
        layout: (child) => child,
        branches: ['/a', '/a/'],
        routes: () => MagicRoute.page('/a', () => const SizedBox()),
      );

      expect(() => MagicRouter.instance.routerConfig, throwsStateError);
    });

    test('branches need a layout, and one list per shell', () {
      expect(
        () => MagicRoute.group(branches: ['/'], routes: () {}),
        throwsAssertionError,
      );

      for (final String path in ['/a', '/b']) {
        MagicRoute.layout(
          id: 'app',
          builder: (child) => child,
          branches: [path],
          routes: [MagicRoute.page(path, () => const SizedBox())],
        );
      }
      expect(() => MagicRouter.instance.mergedLayouts, throwsAssertionError);
    });

    test('a layout without branches is the same ShellRoute as before', () {
      MagicRoute.group(
        layout: (child) => child,
        routes: () => MagicRoute.page('/a', () => const SizedBox()),
      );

      expect(
        MagicRouter.instance.routerConfig.configuration.routes.single,
        isA<ShellRoute>(),
      );
    });

    testWidgets('MagicShell.maybeOf is null in a layout without branches', (
      tester,
    ) async {
      MagicShell? shell;
      MagicRoute.group(
        layout: (child) => Builder(
          builder: (context) {
            shell = MagicShell.maybeOf(context);
            return child;
          },
        ),
        routes: () => MagicRoute.page('/a', () => const Text('a')),
      );
      await mount(tester, '/a');

      expect(find.text('a'), findsOneWidget);
      expect(shell, isNull);
    });
  });
}
