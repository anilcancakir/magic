import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

/// `MagicRoute.notFound`: the page for a path no route matches.
void main() {
  MagicTest.init();

  late FakeLogManager log;

  setUp(() {
    log = Log.fake();
    Kernel.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Auth.fake();
    _shellMounts = 0;
  });

  tearDown(() {
    MagicRouter.reset();
    Auth.unfake();
    Log.unfake();
    Kernel.flush();
  });

  Future<void> pumpRouter(WidgetTester tester, {String? initial}) async {
    if (initial != null) MagicRouter.instance.setInitialLocation(initial);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  void registerPages() {
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/plain', () => const Text('plain'));
    MagicRoute.page('/items/:id', (String id) => Text('item $id'));
  }

  RouteDefinition registerNotFound() =>
      MagicRoute.notFound((String path) => Text('missing $path'));

  /// The platform reports [location] while the app runs, as a deep link does.
  Future<void> openLink(WidgetTester tester, String location) async {
    await tester.binding.handlePushRoute(location);
    await tester.pumpAndSettle();
  }

  Iterable<String> warnings() => log.entries
      .where((entry) => entry.level == 'warning')
      .map((entry) => entry.message);

  group('shows the registered page', () {
    testWidgets('for a path to() was given', (tester) async {
      registerNotFound();
      registerPages();
      await pumpRouter(tester);

      MagicRoute.to('/no/such/path', query: {'token': 'secret'});
      await tester.pumpAndSettle();

      expect(find.text('missing /no/such/path'), findsOneWidget);
      expect(find.text('home'), findsNothing);
      expect(
        MagicRouter.instance.currentLocation,
        '/no/such/path?token=secret',
      );
      expect(MagicRouter.instance.currentPath, '/no/such/path');
      expect(warnings(), ['Route not found: /no/such/path']);
    });

    testWidgets('for a cold start', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester, initial: '/gone');

      expect(find.text('missing /gone'), findsOneWidget);

      MagicRoute.back(fallback: '/');
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('for the root when no page takes it', (tester) async {
      MagicRoute.page('/plain', () => const Text('plain'));
      registerNotFound();
      await pumpRouter(tester);

      expect(find.text('missing /'), findsOneWidget);
    });

    testWidgets('mounted again for another missed path', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester, initial: '/gone');

      MagicRoute.to('/gone-too');
      await tester.pumpAndSettle();
      expect(find.text('missing /gone-too'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('missing /gone'), findsOneWidget);
    });

    testWidgets('with its title, and the path decoded', (tester) async {
      registerPages();
      registerNotFound().title('Not found');
      await pumpRouter(tester);

      MagicRoute.to('/caf%C3%A9');
      await tester.pumpAndSettle();

      expect(find.text('missing /café'), findsOneWidget);
      expect(MagicRoute.currentTitle, 'Not found');
    });

    testWidgets('for a path go_router cannot carry as it is', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester, initial: '/a//b');
      expect(find.text('missing /a/b'), findsOneWidget);

      MagicRoute.to('/a/%FF/b');
      await tester.pumpAndSettle();
      expect(find.text('missing /a/%FF/b'), findsOneWidget);
    });

    testWidgets('for a path that ends in slashes', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester, initial: '/a//');
      expect(find.text('missing /a'), findsOneWidget);

      MagicRoute.to('/plain//?a=b');
      await tester.pumpAndSettle();
      expect(find.text('plain'), findsOneWidget);
      expect(MagicRouter.instance.currentLocation, '/plain?a=b');

      MagicRoute.to('/b//');
      await tester.pumpAndSettle();
      expect(find.text('missing /b'), findsOneWidget);
    });

    testWidgets('and to() pushes a stacked page behind slashes, once', (
      tester,
    ) async {
      registerPages();
      MagicRoute.page('/list', () => const Text('list')).stacked();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.to('/list//');
      await tester.pumpAndSettle();
      expect(find.text('list'), findsOneWidget);
      expect(MagicRouter.instance.routerConfig.canPop(), isTrue);

      MagicRoute.to('/list//');
      await tester.pumpAndSettle();
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('and opens a page behind slashes on a cold start', (
      tester,
    ) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester, initial: '/plain//?a=b');

      expect(find.text('plain'), findsOneWidget);
      expect(MagicRouter.instance.currentLocation, '/plain?a=b');
    });

    testWidgets('and the last registration wins', (tester) async {
      registerPages();
      MagicRoute.notFound((_) => const Text('from a plugin'));
      registerNotFound();
      await pumpRouter(tester, initial: '/gone');

      expect(find.text('missing /gone'), findsOneWidget);
    });
  });

  group('back() returns to where the person was', () {
    testWidgets('from a path to() was given', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);
      MagicRoute.to('/items/7');
      await tester.pumpAndSettle();
      MagicRoute.to('/gone');
      await tester.pumpAndSettle();

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('item 7'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('from a link opened while the app runs', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);
      MagicRoute.to('/items/7');
      await tester.pumpAndSettle();

      await openLink(tester, '/gone');
      expect(find.text('missing /gone'), findsOneWidget);
      await openLink(tester, '/gone');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('item 7'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a pushed page included, from a missed link', (tester) async {
      registerPages();
      MagicRoute.page('/detail', () => const Text('detail')).stacked();
      registerNotFound();
      await pumpRouter(tester);
      MagicRoute.to('/detail');
      await tester.pumpAndSettle();

      await openLink(tester, '/gone');
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(find.text('detail'), findsOneWidget);
    });

    testWidgets('unless to() was asked to clear the history', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.to('/gone', clearHistory: true);
      await tester.pumpAndSettle();
      MagicRoute.back(fallback: '/plain');
      await tester.pumpAndSettle();

      expect(find.text('plain'), findsOneWidget);
    });

    testWidgets('a link an open sheet refuses records nothing', (tester) async {
      registerPages();
      MagicRoute.page(
        '/sheet',
        () => const Text('sheet'),
      ).overlay(base: '/', canDismiss: () => false);
      registerNotFound();
      await pumpRouter(tester);
      MagicRoute.to('/sheet');
      await tester.pumpAndSettle();

      await openLink(tester, '/gone');

      expect(find.text('sheet'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });

    testWidgets('not to a page left since a link that opened nothing', (
      tester,
    ) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);
      MagicRoute.to('/plain');
      await tester.pumpAndSettle();
      await openLink(tester, '/plain');

      MagicRoute.replace('/gone');
      await tester.pumpAndSettle();
      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('and records no page a link opened nothing on', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester, initial: '/gone');
      MagicRoute.to('/plain');
      await tester.pumpAndSettle();
      await openLink(tester, '/plain');

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(find.text('missing /gone'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });

    testWidgets('nor does backTo() record one', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);
      MagicRoute.to('/plain');
      await tester.pumpAndSettle();
      await openLink(tester, '/plain');

      MagicRoute.backTo('/gone');
      await tester.pumpAndSettle();
      expect(find.text('missing /gone'), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('not to a sheet that refused a link and was closed since', (
      tester,
    ) async {
      var canDismiss = false;
      registerPages();
      registerNotFound();
      MagicRoute.page(
        '/sheet',
        () => const Text('sheet'),
      ).overlay(base: '/', canDismiss: () => canDismiss);
      await pumpRouter(tester, initial: '/gone');
      MagicRoute.to('/sheet');
      await tester.pumpAndSettle();
      await openLink(tester, '/plain');
      expect(find.text('sheet'), findsOneWidget);

      canDismiss = true;
      MagicRouter.instance.navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.text('missing /gone'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });

    testWidgets('and never bounces between two pages', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);
      await openLink(tester, '/gone');
      MagicRoute.to('/plain');
      await tester.pumpAndSettle();

      final List<String?> seen = [];
      for (var i = 0; i < 3; i++) {
        MagicRoute.back();
        await tester.pumpAndSettle();
        seen.add(MagicRouter.instance.currentLocation);
      }

      expect(seen, ['/gone', '/', '/']);
    });

    testWidgets('a link a route matches records nothing', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      await openLink(tester, '/plain');

      expect(find.text('plain'), findsOneWidget);
      expect(MagicRouter.instance.historyDepth, 0);
    });

    testWidgets('by a pop when the page is stacked', (tester) async {
      registerPages();
      registerNotFound().stacked();
      await pumpRouter(tester);

      MagicRoute.to('/plain');
      await tester.pumpAndSettle();
      expect(MagicRouter.instance.routerConfig.canPop(), isFalse);

      MagicRoute.to('/gone');
      await tester.pumpAndSettle();
      expect(find.text('missing /gone'), findsOneWidget);
      expect(MagicRouter.instance.routerConfig.canPop(), isTrue);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('plain'), findsOneWidget);
    });
  });

  group('in a layout', () {
    testWidgets('it renders in the shell it shares, without remounting it', (
      tester,
    ) async {
      MagicRoute.group(
        prefix: '/app',
        layoutId: 'app',
        layout: (child) => _Shell(child: child),
        routes: () {
          registerNotFound();
          MagicRoute.page('/inbox', () => const Text('inbox'));
        },
      );
      // A shell registered later must not be shadowed by the page.
      MagicRoute.group(
        layoutId: 'guest',
        layout: (child) => KeyedSubtree(child: child),
        routes: () => MagicRoute.page('/login', () => const Text('login')),
      );
      await pumpRouter(tester, initial: '/app/inbox');
      expect(find.text('inbox'), findsOneWidget);

      MagicRoute.to('/gone');
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(_Shell),
          matching: find.text('missing /gone'),
        ),
        findsOneWidget,
      );
      expect(_shellMounts, 1);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('inbox'), findsOneWidget);
      expect(_shellMounts, 1);

      MagicRoute.to('/login');
      await tester.pumpAndSettle();
      expect(find.text('login'), findsOneWidget);
    });

    testWidgets('a push to it and from it stays in the one shell', (
      tester,
    ) async {
      // The key makes a second mount of the shell throw.
      final key = GlobalKey();
      MagicRoute.group(
        layoutId: 'app',
        layout: (child) => _Shell(key: key, child: child),
        routes: () {
          MagicRoute.page('/', () => const Text('home'));
          registerNotFound();
          MagicRoute.page('/detail', () => const Text('detail')).stacked();
        },
      );
      MagicRoute.group(
        layoutId: 'guest',
        layout: (child) => KeyedSubtree(child: child),
        routes: () => MagicRoute.page('/login', () => const Text('login')),
      );
      await pumpRouter(tester);

      MagicRoute.push('/gone');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('missing /gone'), findsOneWidget);
      expect(_shellMounts, 1);

      MagicRoute.to('/detail');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('detail'), findsOneWidget);
      expect(_shellMounts, 1);

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('missing /gone'), findsOneWidget);
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(_shellMounts, 1);
    });

    testWidgets('a layout may hold nothing else', (tester) async {
      registerPages();
      MagicRoute.layout(
        builder: (child) => _Shell(child: child),
        routes: [registerNotFound()],
      );
      await pumpRouter(tester, initial: '/gone');

      expect(find.byType(_Shell), findsOneWidget);
      expect(find.text('missing /gone'), findsOneWidget);
    });
  });

  group('middleware', () {
    testWidgets('of the page sends the person elsewhere', (tester) async {
      registerPages();
      registerNotFound().middleware([() => _RedirectTo('/plain')]);
      await pumpRouter(tester, initial: '/gone');

      expect(find.text('plain'), findsOneWidget);
    });

    testWidgets('that sends to another missed path settles there', (
      tester,
    ) async {
      registerPages();
      registerNotFound().middleware([() => _RedirectTo('/also-gone')]);
      await pumpRouter(tester, initial: '/gone');

      expect(find.text('missing /also-gone'), findsOneWidget);
    });

    testWidgets('that navigates from handle() settles too', (tester) async {
      var handled = 0;
      registerPages();
      registerNotFound().middleware([
        () => _Navigates(() {
          handled++;
          MagicRoute.to('/also-gone');
        }),
      ]);
      await pumpRouter(tester, initial: '/gone');

      expect(find.text('missing /also-gone'), findsOneWidget);
      expect(handled, 2, reason: 'once for each path the page mounted for');
    });

    testWidgets('that throws in a redirect is logged, and shows no page', (
      tester,
    ) async {
      registerPages();
      MagicRoute.page(
        '/broken',
        () => const Text('broken'),
      ).middleware([() => _ThrowingRedirect()]);
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.to('/broken');
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
      expect(find.textContaining('missing'), findsNothing);
      expect(warnings().single, startsWith('Route /broken failed: '));
    });
  });

  group('on the web', () {
    late List<({String uri, bool replace, Object? state})> reports;

    Future<void> pumpWeb(WidgetTester tester, {String? initial}) async {
      reports = [];
      MagicRouter.instance.browserBack = (_) {};
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        (MethodCall call) async {
          if (call.method == 'routeInformationUpdated') {
            final arguments = call.arguments as Map<Object?, Object?>;
            reports.add((
              uri: arguments['uri']! as String,
              replace: arguments['replace']! as bool,
              state: arguments['state'],
            ));
          }
          return null;
        },
      );
      await pumpRouter(tester, initial: initial);
    }

    testWidgets('the address stays the one that was asked for', (tester) async {
      registerPages();
      registerNotFound();
      await pumpWeb(tester);

      MagicRoute.to('/gone', query: {'a': 'b'});
      await tester.pumpAndSettle();

      expect(
        [for (final report in reports) (report.uri, report.replace)],
        [('/', true), ('/gone?a=b', false)],
      );

      // The browser's Back answers with the entry before, its Forward with
      // the missed one again.
      final provider =
          MagicRouter.instance.routerConfig.routeInformationProvider;
      final entries = List.of(reports);
      await provider.didPushRouteInformation(
        RouteInformation(uri: Uri.parse('/'), state: entries.first.state),
      );
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);

      await provider.didPushRouteInformation(
        RouteInformation(uri: Uri.parse('/gone?a=b'), state: entries[1].state),
      );
      await tester.pumpAndSettle();
      expect(find.text('missing /gone'), findsOneWidget);
      expect(reports, hasLength(2));
    });

    testWidgets('no address starts with two slashes', (tester) async {
      // `//gone/x` parses as the path `/x` on a host named `gone`.
      registerPages();
      registerNotFound();
      await pumpWeb(tester, initial: '//gone/x?a=b');
      expect(find.text('missing /gone/x'), findsOneWidget);

      MagicRoute.to('//gone/plain');
      await tester.pumpAndSettle();
      expect(find.text('missing /gone/plain'), findsOneWidget);

      MagicRoute.to('///plain');
      await tester.pumpAndSettle();
      expect(find.text('plain'), findsOneWidget);

      expect(
        [for (final report in reports) report.uri],
        ['/gone/x?a=b', '/gone/plain', '/plain'],
      );
    });

    testWidgets('a cold load keeps one entry', (tester) async {
      registerPages();
      registerNotFound();
      await pumpWeb(tester, initial: '/gone');

      expect(
        [for (final report in reports) (report.uri, report.replace)],
        [('/gone', true)],
      );
    });
  });

  testWidgets('a sign-out while the page shows does not log it again', (
    tester,
  ) async {
    registerPages();
    registerNotFound();
    await pumpRouter(tester, initial: '/gone');
    expect(warnings(), hasLength(1));

    await Auth.logout();
    await tester.pumpAndSettle();

    expect(find.text('missing /gone'), findsOneWidget);
    expect(warnings(), hasLength(1));
  });

  testWidgets('without a registration the page showing stays', (tester) async {
    registerPages();
    await pumpRouter(tester);

    MagicRoute.to('/gone');
    await tester.pumpAndSettle();
    await openLink(tester, '/gone');

    expect(find.text('home'), findsOneWidget);
    expect(MagicRouter.instance.currentLocation, '/');
    expect(warnings(), everyElement(startsWith('Route /gone failed: ')));
  });

  testWidgets('an overlay base must still be a registered page', (
    tester,
  ) async {
    registerPages();
    registerNotFound();
    MagicRoute.page('/sheet', () => const Text('sheet')).overlay(base: '/gone');

    expect(() => MagicRouter.instance.routerConfig, throwsStateError);
  });
}

int _shellMounts = 0;

class _Shell extends StatefulWidget {
  const _Shell({super.key, required this.child});

  final Widget child;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  @override
  void initState() {
    super.initState();
    _shellMounts++;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RedirectTo extends MagicMiddleware {
  _RedirectTo(this.target);

  final String target;

  @override
  String? redirectTarget(String location) => target;
}

class _Navigates extends MagicMiddleware {
  _Navigates(this.navigate);

  final void Function() navigate;

  @override
  Future<void> handle(void Function() next) async {
    navigate();
    next();
  }
}

class _ThrowingRedirect extends MagicMiddleware {
  @override
  String? redirectTarget(String location) => throw StateError('no such alias');
}
