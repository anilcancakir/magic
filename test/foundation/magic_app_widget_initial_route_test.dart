import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// Where [MagicApplication] starts: `initialRoute`, and the boot-phase
/// [MaterialApp]s ignoring the browser's deep path.
///
/// On web the platform's default route name is the URL path. A [MaterialApp]
/// built with `home` receives it as its initial route, finds no named route
/// for it and makes Flutter's debug assert report "Could not navigate to
/// initial route". The loading and failure screens have no routes at all, and
/// GoRouter has already captured the deep link by then, so they must show
/// their home page whatever the platform asks for.
void main() {
  const String deepPath = '/incidents/new';

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    MagicRouter.reset();
    Translator.reset();
    Magic.singleton('log', () => LogManager());
  });

  tearDown(() {
    MagicApp.reset();
    Magic.flush();
    MagicRouter.reset();
    Translator.reset();
  });

  /// Whether [error] is Flutter's "Could not navigate to initial route" report.
  bool isInitialRouteError(Object? error) =>
      error.toString().contains('Could not navigate to initial route');

  testWidgets('the loading screen shows its own page on a deep link without an '
      'initial route error', (tester) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = deepPath;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page(deepPath, () => const Text('incident form'));

    await tester.pumpWidget(const MagicApplication(title: 'test'));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final Object? error = tester.takeException();
    expect(
      isInitialRouteError(error),
      isFalse,
      reason: 'the loading screen must not take the deep path as its route',
    );

    await tester.pumpAndSettle();
    expect(
      find.text('incident form'),
      findsOneWidget,
      reason: 'GoRouter still receives the deep link once boot completes',
    );
  });

  group('initialRoute', () {
    final _RecordingMiddleware recording = _RecordingMiddleware();

    void registerPages() {
      recording.handled = 0;
      Kernel.flush();
      Kernel.register('signed-in', () => _RedirectToLogin());
      Kernel.register('record', () => recording);
      MagicRoute.page('/', () => const Text('home'));
      MagicRoute.page('/dashboard', () => const Text('dashboard'));
      MagicRoute.page(
        '/login',
        () => const Text('login'),
      ).middleware(['record']);
      MagicRoute.page('/invite', () => const Text('invite'));
      MagicRoute.page('/session-ended', () => const Text('session ended'));
      MagicRoute.page(
        '/account',
        () => const Text('account'),
      ).middleware(['signed-in']);
    }

    /// What `Magic.init` does last, before the app's `runApp`.
    void buildRouter() => MagicRouter.instance.routerConfig;

    Future<void> pumpApp(
      WidgetTester tester, {
      String initialRoute = '/dashboard',
      Key? key,
    }) async {
      await tester.pumpWidget(
        MagicApplication(key: key, title: 'test', initialRoute: initialRoute),
      );
      await tester.pumpAndSettle();
    }

    String? location() => MagicRouter.instance.currentPath;

    /// A link the platform sends to the running app.
    Future<void> pushLink(WidgetTester tester, String link) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(
          MethodCall('pushRouteInformation', <String, dynamic>{
            'location': link,
          }),
        ),
        (_) {},
      );
    }

    testWidgets('opens when Magic.init has already built the router', (
      tester,
    ) async {
      registerPages();
      buildRouter();

      await pumpApp(tester);

      expect(location(), '/dashboard');
      expect(find.text('dashboard'), findsOneWidget);
    });

    testWidgets('opens when the router is not built yet', (tester) async {
      registerPages();

      await pumpApp(tester);

      expect(location(), '/dashboard');
    });

    testWidgets('meets the guards and middleware', (tester) async {
      registerPages();
      buildRouter();

      await pumpApp(tester, initialRoute: '/account');

      expect(location(), '/login');
      expect(recording.handled, 1);
    });

    testWidgets('loses to a link the platform reports', (tester) async {
      tester.binding.platformDispatcher.defaultRouteNameTestValue = '/invite';
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );
      registerPages();
      buildRouter();

      await pumpApp(tester);

      expect(location(), '/invite');
    });

    testWidgets('keeps a link sent while a localization delegate loads', (
      tester,
    ) async {
      // `Localizations` leaves the router out until every delegate has loaded.
      final _HeldDelegate delegate = _HeldDelegate();
      registerPages();
      buildRouter();
      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          initialRoute: '/dashboard',
          localizationsDelegates: [
            delegate,
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
        ),
      );
      await tester.pump();
      expect(MagicRouter.instance.navigatorKey.currentContext, isNull);

      await pushLink(tester, 'https://example.com/invite');
      delegate.answer.complete();
      await tester.pumpAndSettle();

      expect(location(), '/invite');
    });

    testWidgets('keeps a link sent while the builder holds the router back', (
      tester,
    ) async {
      final ValueNotifier<bool> ready = ValueNotifier<bool>(false);
      addTearDown(ready.dispose);
      registerPages();
      buildRouter();
      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          initialRoute: '/dashboard',
          builder: (context, child) => ValueListenableBuilder<bool>(
            valueListenable: ready,
            builder: (context, isReady, _) =>
                isReady ? child! : const Text('splash'),
          ),
        ),
      );
      for (int frame = 0; frame < 3; frame++) {
        tester.binding.scheduleFrame();
        await tester.pump();
      }
      expect(find.text('splash'), findsOneWidget);

      await pushLink(tester, 'https://example.com/invite');
      ready.value = true;
      await tester.pumpAndSettle();

      expect(location(), '/invite');

      // The router is up, so later links go straight to it.
      await pushLink(tester, 'https://example.com/session-ended');
      await tester.pumpAndSettle();

      expect(location(), '/session-ended');
    });

    for (final (String link, String shown, String? query) in [
      ('https://example.com/items/%FF', 'missing /items/%FF', null),
      ('https://example.com/invite?q=%FF', 'invite', '%FF'),
    ]) {
      testWidgets('keeps $link, sent to the loading screen', (tester) async {
        final _HeldVault vault = _HeldVault();
        Magic.app.setInstance('vault', vault);
        registerPages();
        MagicRoute.page('/items/:id', (String id) => Text('item $id'));
        MagicRoute.notFound((path) => Text('missing $path'));
        buildRouter();
        await tester.pumpWidget(const MagicApplication(title: 'test'));

        await pushLink(tester, link);
        // The View's own observer, asked before the application's, throws on
        // the link; the binding reports that and asks the next one.
        tester.takeException();
        vault.answer.complete();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text(shown), findsOneWidget);
        expect(MagicRouter.instance.queryParameter('q'), query);

        await pushLink(tester, 'https://example.com/session-ended');
        await tester.pumpAndSettle();
        expect(location(), '/session-ended');
      });
    }

    testWidgets('is not opened again when the widget rebuilds or remounts', (
      tester,
    ) async {
      registerPages();
      buildRouter();
      await pumpApp(tester);
      MagicRoute.to('/invite');
      await tester.pumpAndSettle();

      await pumpApp(tester);
      expect(location(), '/invite');

      await pumpApp(tester, key: UniqueKey());
      expect(location(), '/invite');
    });

    testWidgets('ignores a setInitialLocation too late to take effect', (
      tester,
    ) async {
      registerPages();
      buildRouter();
      MagicRouter.instance.setInitialLocation('/session-ended');

      await pumpApp(tester);

      expect(location(), '/dashboard');
    });

    for (final bool builtFirst in [true, false]) {
      final String when = builtFirst ? 'a built router' : 'an unbuilt router';

      testWidgets('keeps a link sent to the loading screen, with $when', (
        tester,
      ) async {
        // The loading screen stays up until the theme preference is read.
        final _HeldVault vault = _HeldVault();
        Magic.app.setInstance('vault', vault);
        registerPages();
        if (builtFirst) buildRouter();
        await tester.pumpWidget(
          const MagicApplication(title: 'test', initialRoute: '/dashboard'),
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        await pushLink(tester, 'https://example.com/invite');
        vault.answer.complete();
        await tester.pumpAndSettle();

        expect(location(), '/invite');

        // Later links go straight to the router again.
        await pushLink(tester, 'https://example.com/session-ended');
        await tester.pumpAndSettle();

        expect(location(), '/session-ended');
      });

      testWidgets(
        'keeps a link sent before the router has mounted, with $when',
        (tester) async {
          final _HeldVault vault = _HeldVault();
          Magic.app.setInstance('vault', vault);
          registerPages();
          if (builtFirst) buildRouter();
          await tester.pumpWidget(
            const MagicApplication(title: 'test', initialRoute: '/dashboard'),
          );
          // Boot finishes, but no frame has swapped the loading screen out.
          vault.answer.complete();
          await tester.idle();

          await pushLink(tester, 'https://example.com/invite');
          await tester.pumpAndSettle();

          expect(location(), '/invite');
        },
      );

      testWidgets('keeps a location set before the build, with $when', (
        tester,
      ) async {
        registerPages();
        MagicRouter.instance.setInitialLocation('/session-ended');
        if (builtFirst) buildRouter();

        await pumpApp(tester);

        expect(location(), '/session-ended');
      });
    }

    for (final String target in ['/session-ended', '/']) {
      testWidgets('keeps a to($target) issued after the build', (tester) async {
        registerPages();
        buildRouter();
        MagicRoute.to(target);

        await pumpApp(tester);

        expect(location(), target);
      });
    }
  });

  testWidgets('the failure screen shows its own page on a deep link without an '
      'initial route error', (tester) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = deepPath;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );

    await tester.pumpWidget(
      MagicApplication(
        title: 'test',
        onInit: () => throw StateError('boot failed'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Failed to initialize app'), findsOneWidget);
    final Object? error = tester.takeException();
    expect(
      isInitialRouteError(error),
      isFalse,
      reason: 'the failure screen must not take the deep path as its route',
    );
  });
}

/// A delegate whose load waits for [answer].
class _HeldDelegate extends LocalizationsDelegate<String> {
  final Completer<void> answer = Completer<void>();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<String> load(Locale locale) async {
    await answer.future;

    return 'loaded';
  }

  @override
  bool shouldReload(_HeldDelegate old) => false;
}

/// A vault whose reads wait for [answer].
class _HeldVault extends FakeVaultService {
  final Completer<void> answer = Completer<void>();

  @override
  Future<String?> get(String key) async {
    await answer.future;

    return super.get(key);
  }
}

class _RedirectToLogin extends MagicMiddleware {
  @override
  String? redirectTarget(String location) => '/login';

  @override
  Future<void> handle(void Function() next) async => next();
}

class _RecordingMiddleware extends MagicMiddleware {
  int handled = 0;

  @override
  Future<void> handle(void Function() next) async {
    handled++;
    next();
  }
}
