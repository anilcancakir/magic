import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

/// An address whose percent-encoding is not UTF-8, such as a link that was cut.
///
/// In the path it matches no route; in the query it is read as text.
void main() {
  MagicTest.init();

  late FakeLogManager log;

  setUp(() {
    log = Log.fake();
    Kernel.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Auth.fake();
  });

  tearDown(() {
    MagicRouter.reset();
    Auth.unfake();
    Log.unfake();
    Kernel.flush();
  });

  MagicRouter router() => MagicRouter.instance;

  void registerPages() {
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/plain', () => const Text('plain'));
    MagicRoute.page('/items/:id', (String id) => Text('item $id'));
    MagicRoute.page(
      '/files/:id',
      (String id) => Text('file $id'),
    ).name('files.show').stacked();
  }

  RouteDefinition registerNotFound() =>
      MagicRoute.notFound((String path) => Text('missing $path'));

  Future<void> pumpRouter(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: router().routerConfig),
    );
    await tester.pumpAndSettle();
  }

  /// The platform reports [location] as the address the app is launched at.
  void launchAt(WidgetTester tester, String location) {
    tester.platformDispatcher.defaultRouteNameTestValue = location;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
  }

  Future<void> openLink(WidgetTester tester, String location) async {
    await tester.binding.handlePushRoute(location);
    // The binding mounts a View before a test starts, and its observer throws
    // on the link. An app's View mounts after the router is built.
    tester.takeException();
    await tester.pumpAndSettle();
  }

  Iterable<String> warnings() => log.entries
      .where((entry) => entry.level == 'warning')
      .map((entry) => entry.message);

  group('in the path shows the not-found page', () {
    void expectMissing(String path) {
      expect(find.text('missing $path'), findsOneWidget);
      expect(router().currentLocation, path);
      expect(warnings(), ['Route not found: $path']);
    }

    for (final String launched in [
      '/items/%FF',
      '/items/%FF/x',
      '/items/%C3',
    ]) {
      testWidgets('on a cold start at $launched', (tester) async {
        launchAt(tester, launched);
        registerPages();
        registerNotFound();
        await pumpRouter(tester);

        expectMissing(launched);
      });
    }

    testWidgets('on a cold start at a full Android link', (tester) async {
      launchAt(tester, 'https://example.com/items/%FF?a=b');
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      expect(find.text('missing /items/%FF'), findsOneWidget);
      expect(warnings(), ['Route not found: /items/%FF']);
    });

    testWidgets('from setInitialLocation', (tester) async {
      router().setInitialLocation('/items/%FF');
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      expectMissing('/items/%FF');
    });

    testWidgets('from initialRoute, before and after the build', (
      tester,
    ) async {
      registerPages();
      registerNotFound();
      router().routerConfig;
      router().applyInitialRoute('/items/%FF');
      await pumpRouter(tester);

      expectMissing('/items/%FF');
    });

    testWidgets('from to(), and back() returns', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.to('/items/%FF');
      await tester.pumpAndSettle();
      expectMissing('/items/%FF');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('from to() on a stacked route, as the page is declared', (
      tester,
    ) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.to('/files/%FF');
      await tester.pumpAndSettle();

      expectMissing('/files/%FF');
      expect(router().routerConfig.canPop(), isFalse);
    });

    testWidgets('from push(), and back() returns', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.push('/files/%FF');
      await tester.pumpAndSettle();
      expectMissing('/files/%FF');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('from replace()', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.replace('/items/%FF');
      await tester.pumpAndSettle();

      expectMissing('/items/%FF');
    });

    testWidgets('from backTo() and the fallback of back()', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.backTo('/items/%FF');
      await tester.pumpAndSettle();
      expect(find.text('missing /items/%FF'), findsOneWidget);

      MagicRoute.back(fallback: '/files/%FF');
      await tester.pumpAndSettle();
      expect(find.text('missing /files/%FF'), findsOneWidget);
    });

    testWidgets('from a link while the app runs, and back() returns', (
      tester,
    ) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);
      MagicRoute.to('/items/7');
      await tester.pumpAndSettle();

      await openLink(tester, '/items/%FF');
      expectMissing('/items/%FF');

      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('item 7'), findsOneWidget);
    });

    testWidgets('from a link, which no later observer has to decode', (
      tester,
    ) async {
      final _LinkCounter later = _LinkCounter();
      registerPages();
      registerNotFound();
      router().routerConfig;
      tester.binding.addObserver(later);
      addTearDown(() => tester.binding.removeObserver(later));
      await pumpRouter(tester);

      await openLink(tester, '/items/%FF');

      expectMissing('/items/%FF');
      expect(later.links, 0);
    });

    testWidgets('in a layout tried before a route with a parameter', (
      tester,
    ) async {
      MagicRoute.group(
        layoutId: 'app',
        layout: (child) => KeyedSubtree(child: child),
        routes: () {
          MagicRoute.page('/', () => const Text('home'));
          registerNotFound();
        },
      );
      MagicRoute.group(
        layoutId: 'guest',
        layout: (child) => KeyedSubtree(child: child),
        routes: () => MagicRoute.page('/items/:id', (String id) => Text(id)),
      );
      await pumpRouter(tester);

      MagicRoute.to('/items/%FF');
      await tester.pumpAndSettle();

      expectMissing('/items/%FF');
    });

    testWidgets('with its slashes tidied', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.to('/items//%FF/');
      await tester.pumpAndSettle();

      expectMissing('/items/%FF');
    });
  });

  group('in the path, without a not-found page', () {
    testWidgets('shows the error page of go_router on a cold start', (
      tester,
    ) async {
      launchAt(tester, '/items/%FF');
      registerPages();
      await pumpRouter(tester);

      expect(find.text('Page Not Found'), findsOneWidget);
      expect(warnings().single, startsWith('Route /items/%FF failed: '));
    });

    testWidgets('keeps the page showing, as any missed path does', (
      tester,
    ) async {
      registerPages();
      await pumpRouter(tester);

      MagicRoute.to('/items/%FF');
      await tester.pumpAndSettle();
      MagicRoute.push('/files/%FF');
      await tester.pumpAndSettle();
      await openLink(tester, '/items/%FF');

      expect(find.text('home'), findsOneWidget);
      expect(router().currentLocation, '/');
      expect(warnings(), hasLength(3));

      MagicRoute.to('/items/7');
      await tester.pumpAndSettle();
      expect(find.text('item 7'), findsOneWidget);
    });
  });

  group('a middleware that decodes the path', () {
    setUp(() => Kernel.global([_ReadsSegments.new]));

    testWidgets('does not hide the not-found page', (tester) async {
      launchAt(tester, '/items/%FF?token=secret');
      registerPages();
      registerNotFound();
      await pumpRouter(tester);
      expect(find.text('missing /items/%FF'), findsOneWidget);
      expect(warnings().join(), isNot(contains('secret')));
      expect(warnings().first, contains('_ReadsSegments'));

      MagicRoute.to('/plain');
      await tester.pumpAndSettle();
      MagicRoute.to('/files/%FF');
      await tester.pumpAndSettle();
      expect(find.text('missing /files/%FF'), findsOneWidget);
    });

    testWidgets('does not keep the guards after it from redirecting', (
      tester,
    ) async {
      registerPages();
      registerNotFound().middleware([() => _RedirectTo('/plain')]);
      await pumpRouter(tester);

      MagicRoute.to('/items/%FF');
      await tester.pumpAndSettle();

      expect(find.text('plain'), findsOneWidget);
    });

    testWidgets('still stops a page when it throws on a path that decodes', (
      tester,
    ) async {
      registerPages();
      registerNotFound();
      MagicRoute.page('/locked', () => const Text('locked'));
      await pumpRouter(tester);

      MagicRoute.to('/locked');
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
      expect(find.text('locked'), findsNothing);
    });
  });

  group('a guard keeps a signed-out person out of the layout', () {
    void registerApp() {
      MagicRoute.page('/login', () => const Text('login'));
      MagicRoute.group(
        layoutId: 'app',
        layout: (child) => Column(children: [const Text('layout'), child]),
        routes: () {
          MagicRoute.page('/admin/:id', (String id) => Text('admin $id'));
          registerNotFound();
        },
      );
    }

    for (final (String kind, MagicMiddleware Function() guard) in [
      ('that decodes the path', _SignsIn.new),
      ('that fails for another reason', _ParsesStored.new),
    ]) {
      for (final (String verb, void Function(String)? navigate) in [
        ('a cold start', null),
        ('to()', MagicRoute.to),
        ('push()', MagicRoute.push),
        ('replace()', MagicRoute.replace),
        ('backTo()', MagicRoute.backTo),
      ]) {
        testWidgets('$kind, from $verb', (tester) async {
          Kernel.global([guard]);
          launchAt(tester, navigate == null ? '/admin/%FF' : '/login');
          registerApp();
          await pumpRouter(tester);

          navigate?.call('/admin/%FF');
          await tester.pumpAndSettle();

          expect(find.text('layout'), findsNothing);
          expect(find.textContaining('missing'), findsNothing);
          if (navigate != null || guard == _SignsIn.new) {
            expect(find.text('login'), findsOneWidget);
          }
        });
      }
    }
  });

  group('a half-written escape is a literal percent sign', () {
    for (final (String path, String shown) in [
      ('/items/a%', 'item a%'),
      ('/items/a%2', 'item a%2'),
      ('/items/caf%C3%A', 'missing /items/caf%C3%25A'),
    ]) {
      testWidgets('at $path', (tester) async {
        registerPages();
        registerNotFound();
        await pumpRouter(tester);

        MagicRoute.to(path);
        await tester.pumpAndSettle();
        expect(find.text(shown), findsOneWidget);
      });
    }
  });

  group('a well-formed escape opens the page, decoded', () {
    for (final (String path, String id) in [
      ('/items/%C3%A7ay', 'çay'),
      ('/items/100%25', '100%'),
      ('/items/%25FF', '%FF'),
    ]) {
      testWidgets('at $path', (tester) async {
        registerPages();
        registerNotFound();
        await pumpRouter(tester);

        MagicRoute.to(path);
        await tester.pumpAndSettle();
        expect(find.text('item $id'), findsOneWidget);
      });
    }

    testWidgets('from toNamed(), which encodes the value', (tester) async {
      registerPages();
      registerNotFound();
      await pumpRouter(tester);

      MagicRoute.toNamed('files.show', params: {'id': '%FF'});
      await tester.pumpAndSettle();

      expect(find.text('file %FF'), findsOneWidget);
    });
  });

  group('in the query opens the page, with the value as text', () {
    /// The router compares queries on each later navigation, so one it cannot
    /// read would fail there too.
    Future<void> expectReadable(WidgetTester tester, String page) async {
      expect(tester.takeException(), isNull);
      expect(find.text(page), findsOneWidget);
      expect(router().queryParameter('q'), '%FF');
      expect(router().queryParameter('name'), 'çay');

      final String path = router().currentPath!;
      MagicRoute.replace('$path?q=2');
      await tester.pumpAndSettle();
      expect(router().queryParameter('q'), '2');
    }

    const String query = 'q=%FF&name=%C3%A7ay';

    testWidgets('on a cold start', (tester) async {
      launchAt(tester, 'https://example.com/plain?$query');
      registerPages();
      await pumpRouter(tester);

      await expectReadable(tester, 'plain');
    });

    testWidgets('and leaves the key of the pair as it was', (tester) async {
      registerPages();
      await pumpRouter(tester);
      MagicRoute.to('/plain?a%20b=%FF=1&a%20b=%C3%A7');
      await tester.pumpAndSettle();

      final Uri uri = Uri.parse(router().currentLocation!);
      expect(uri.queryParametersAll, {
        'a b': ['%FF=1', 'ç'],
      });
    });

    testWidgets('from setInitialLocation', (tester) async {
      router().setInitialLocation('/plain?$query');
      registerPages();
      await pumpRouter(tester);

      await expectReadable(tester, 'plain');
    });

    testWidgets('from initialRoute', (tester) async {
      registerPages();
      router().routerConfig;
      router().applyInitialRoute('/plain?$query');
      await pumpRouter(tester);

      await expectReadable(tester, 'plain');
    });

    testWidgets('from a link while the app runs', (tester) async {
      registerPages();
      await pumpRouter(tester);
      await openLink(tester, '/plain?$query');

      await expectReadable(tester, 'plain');
    });

    testWidgets('from a redirect', (tester) async {
      registerPages();
      MagicRoute.page(
        '/gate',
        () => const Text('gate'),
      ).middleware([() => _RedirectTo('/plain?$query')]);
      await pumpRouter(tester);
      MagicRoute.to('/gate');
      await tester.pumpAndSettle();

      await expectReadable(tester, 'plain');
    });

    for (final (String verb, void Function(String) navigate) in [
      ('to()', MagicRoute.to),
      ('push()', MagicRoute.push),
      ('replace()', MagicRoute.replace),
      ('backTo()', MagicRoute.backTo),
      ('back()', (String path) => MagicRoute.back(fallback: path)),
    ]) {
      testWidgets('from $verb', (tester) async {
        registerPages();
        await pumpRouter(tester);
        navigate('/files/7?$query');
        await tester.pumpAndSettle();

        await expectReadable(tester, 'file 7');
      });
    }
  });

  testWidgets('the browser keeps the address, for Back and a reload', (
    tester,
  ) async {
    final List<({String uri, Object? state})> reports = [];
    router().browserBack = (_) {};
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      (MethodCall call) async {
        if (call.method == 'routeInformationUpdated') {
          final arguments = call.arguments as Map<Object?, Object?>;
          reports.add((
            uri: arguments['uri']! as String,
            state: arguments['state'],
          ));
        }
        return null;
      },
    );
    launchAt(tester, '/items/%FF');
    registerPages();
    registerNotFound();
    await pumpRouter(tester);
    MagicRoute.to('/plain');
    await tester.pumpAndSettle();
    MagicRoute.push('/files/%FF');
    await tester.pumpAndSettle();
    MagicRoute.replace('/items/7?q=%FF');
    await tester.pumpAndSettle();

    expect(
      [for (final report in reports) report.uri],
      ['/items/%FF', '/plain', '/files/%FF', '/items/7?q=%25FF'],
    );

    Future<void> browserMovesTo(({String uri, Object? state}) entry) async {
      await router().routerConfig.routeInformationProvider
          .didPushRouteInformation(
            RouteInformation(uri: Uri.parse(entry.uri), state: entry.state),
          );
      await tester.pumpAndSettle();
    }

    await browserMovesTo(reports[2]);
    expect(find.text('missing /files/%FF'), findsOneWidget);
    await browserMovesTo(reports[0]);
    expect(find.text('missing /items/%FF'), findsOneWidget);
    await browserMovesTo(reports[3]);
    expect(find.text('item 7'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _LinkCounter with WidgetsBindingObserver {
  int links = 0;

  @override
  Future<bool> didPushRouteInformation(RouteInformation _) async {
    links++;

    return false;
  }
}

/// Sends everyone to the sign-in page, by the first segment of the path.
class _SignsIn extends MagicMiddleware {
  @override
  String? redirectTargetFor(Uri uri, String location) =>
      uri.pathSegments.first == 'login' ? null : '/login';

  @override
  Future<void> handle(void Function() next) async => next();
}

/// Fails on every page but the sign-in one, whatever the path is.
class _ParsesStored extends MagicMiddleware {
  @override
  String? redirectTargetFor(Uri uri, String location) =>
      location == '/login' || int.parse('stored') == 1 ? null : '/login';

  @override
  Future<void> handle(void Function() next) async => next();
}

class _ReadsSegments extends MagicMiddleware {
  @override
  String? redirectTargetFor(Uri uri, String location) {
    if (uri.pathSegments.contains('locked')) {
      throw const FormatException('locked');
    }

    return null;
  }
}

class _RedirectTo extends MagicMiddleware {
  _RedirectTo(this.target);

  final String target;

  @override
  String? redirectTarget(String location) => target;
}
