import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
// The barrel re-exports intl's `TextDirection`, which would win over Flutter's.
import 'package:magic/magic.dart' hide TextDirection;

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

    expect(
      find.byKey(const ValueKey<String>('magic-boot-loading')),
      findsOneWidget,
    );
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
        expect(
          find.byKey(const ValueKey<String>('magic-boot-loading')),
          findsOneWidget,
        );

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

  group('the boot screen', () {
    const Key home = Key('home');
    const Key mark = Key('boot-mark');
    const ValueKey<String> loading = ValueKey<String>('magic-boot-loading');

    final Map<Brightness, Color> grounds = <Brightness, Color>{
      Brightness.light: const Color(0xFFF9FAFB),
      Brightness.dark: const Color(0xFF07090C),
    };

    WindThemeData theme() => WindThemeData(
      aliases: const <String, String>{
        'bg-surface': 'bg-[#F9FAFB] dark:bg-[#07090C]',
      },
    );

    void usePlatform(WidgetTester tester, Brightness brightness) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    }

    /// Holds the theme preference read, which keeps the app booting.
    _HeldVault holdVault() {
      final _HeldVault vault = _HeldVault();
      Magic.app.setInstance('vault', vault);
      MagicRoute.page('/', () => const SizedBox(key: home));

      return vault;
    }

    Future<void> finishBoot(WidgetTester tester, _HeldVault vault) async {
      vault.answer.complete();
      await tester.pumpAndSettle();
    }

    /// The colour the boot screen's page paints behind its content.
    Color? ground(WidgetTester tester) => tester
        .widget<Material>(
          find
              .descendant(
                of: find.byKey(loading),
                matching: find.byType(Material),
              )
              .first,
        )
        .color;

    testWidgets('shows the bootBuilder over the whole screen until the app has '
        'booted', (tester) async {
      final _HeldVault vault = holdVault();

      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          bootBuilder: (context) => const ColoredBox(
            key: mark,
            color: Color(0xFF000000),
            child: SizedBox(width: 10, height: 10),
          ),
        ),
      );

      expect(find.byKey(mark), findsOneWidget);
      expect(
        tester.getSize(find.byKey(mark)),
        tester.view.physicalSize / tester.view.devicePixelRatio,
      );

      await finishBoot(tester, vault);

      expect(find.byKey(mark), findsNothing);
      expect(find.byKey(home), findsOneWidget);
    });

    testWidgets('builds the bootBuilder under the Wind theme, dark with the '
        'platform', (tester) async {
      usePlatform(tester, Brightness.dark);
      final _HeldVault vault = holdVault();
      Brightness? seen;

      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          windTheme: theme(),
          bootBuilder: (context) {
            seen = context.windTheme.brightness;

            return const WText('mark', className: 'text-black dark:text-white');
          },
        ),
      );

      expect(seen, Brightness.dark);
      expect(
        tester.widget<Text>(find.text('mark')).style?.color,
        const Color(0xFFFFFFFF),
      );
      expect(ground(tester), grounds[Brightness.dark]);

      await finishBoot(tester, vault);
    });

    for (final Brightness brightness in Brightness.values) {
      testWidgets('is the empty ${brightness.name} ground of the theme without '
          'a bootBuilder', (tester) async {
        usePlatform(tester, brightness);
        final _HeldVault vault = holdVault();

        await tester.pumpWidget(
          MagicApplication(title: 'test', windTheme: theme()),
        );

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(ground(tester), grounds[brightness]);

        await finishBoot(tester, vault);
      });
    }

    testWidgets('stays on the platform ground when the parent rebuilds with a '
        'new theme', (tester) async {
      usePlatform(tester, Brightness.dark);
      final _HeldVault vault = holdVault();

      await tester.pumpWidget(
        MagicApplication(title: 'test', windTheme: theme()),
      );
      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          windTheme: theme().copyWith(baseSpacingUnit: 8),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      expect(ground(tester), grounds[Brightness.dark]);

      await finishBoot(tester, vault);
    });

    /// Binds what `LocalizationServiceProvider` does, with [locale] loaded as
    /// its boot leaves it.
    Future<void> bootLocalisation(Locale locale) async {
      Magic.singleton('translator', () => Translator.instance);
      Magic.app.setInstance('localization.enabled', true);
      Config.set('localization.supported_locales', <String>['en', 'ar', 'tr']);
      addTearDown(Config.flush);
      Translator.instance.setLoader(const _EmptyLoader());
      await Translator.instance.load(locale);
    }

    testWidgets('gives way to the first page with no frame without a '
        'Navigator, in a localised app', (tester) async {
      await bootLocalisation(const Locale('en'));
      final _HeldVault vault = holdVault();

      await tester.pumpWidget(const MagicApplication(title: 'test'));
      vault.answer.complete();
      await tester.idle();

      for (int frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.byType(Navigator),
          findsWidgets,
          reason: 'frame $frame after the boot is blank',
        );
      }

      expect(find.byKey(loading), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byKey(home), findsOneWidget);
    });

    testWidgets('lays the bootBuilder out right to left in Arabic', (
      tester,
    ) async {
      Config.set('localization.locale', 'ar');
      Config.set('localization.supported_locales', <String>['en', 'ar']);
      addTearDown(Config.flush);
      final _HeldVault vault = holdVault();
      TextDirection? seen;

      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          bootBuilder: (context) {
            seen = Directionality.of(context);

            return const SizedBox();
          },
        ),
      );

      expect(seen, TextDirection.rtl);

      await finishBoot(tester, vault);
    });

    testWidgets('draws the capitals of the loaded locale in the bootBuilder', (
      tester,
    ) async {
      await bootLocalisation(const Locale('tr'));
      final _HeldVault vault = holdVault();

      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          bootBuilder: (context) =>
              const WText('izleyici', className: 'uppercase'),
        ),
      );

      expect(find.text('İZLEYİCİ'), findsOneWidget);

      await finishBoot(tester, vault);
    });

    testWidgets('reports nothing for a language material_ui has no texts for', (
      tester,
    ) async {
      Config.set('localization.locale', 'ku');
      Config.set('localization.supported_locales', <String>['ku', 'en']);
      addTearDown(Config.flush);
      holdVault();

      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          bootBuilder: (context) => const SizedBox(key: mark),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(mark), findsOneWidget);
    });

    testWidgets('leaves a deep link to the router', (tester) async {
      tester.binding.platformDispatcher.defaultRouteNameTestValue = deepPath;
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );
      MagicRoute.page('/', () => const Text('home'));
      MagicRoute.page(deepPath, () => const Text('incident form'));

      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          bootBuilder: (context) => const SizedBox(key: mark),
        ),
      );

      expect(find.byKey(mark), findsOneWidget);
      expect(isInitialRouteError(tester.takeException()), isFalse);

      await tester.pumpAndSettle();
      expect(find.text('incident form'), findsOneWidget);
    });

    testWidgets('keeps its theme to itself: no callback, nothing saved, and '
        'the app starts on the saved choice', (tester) async {
      usePlatform(tester, Brightness.light);
      final _HeldVault vault = holdVault();
      await vault.put('theme_mode', 'dark');
      final List<Brightness> changes = <Brightness>[];

      await tester.pumpWidget(
        MagicApplication(
          title: 'test',
          windTheme: theme(),
          onThemeChanged: changes.add,
        ),
      );
      usePlatform(tester, Brightness.dark);
      await tester.pump();
      usePlatform(tester, Brightness.light);
      await tester.pump();
      await finishBoot(tester, vault);

      final WindThemeController controller = WindTheme.of(
        tester.element(find.byKey(home)),
      );
      expect(controller.brightness, Brightness.dark);
      expect(controller.data.syncWithSystem, isFalse);
      expect(changes, isEmpty);
      expect(
        vault.recorded.where((entry) => entry.operation == 'put'),
        hasLength(1),
        reason: 'only the choice this test stored',
      );
    });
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

/// Keeps [Translator.load] off the asset bundle.
class _EmptyLoader implements TranslationLoader {
  const _EmptyLoader();

  @override
  Future<Map<String, dynamic>> load(Locale locale) async => <String, dynamic>{};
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
