import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// `isBuilt`, which lets code that can run during boot choose between
/// `to()` and `setInitialLocation`, and what a location chosen either way meets
/// at a cold start.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    MagicRouter.reset();
    TitleManager.reset();
    Kernel.flush();
    Log.fake();
  });

  tearDown(() {
    MagicRouter.reset();
    MagicApp.reset();
    Magic.flush();
  });

  Future<void> pumpRouter(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();
  }

  void coldStartOn(WidgetTester tester, String link) {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = link;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
  }

  void registerPages() {
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/session-ended', () => const Text('session ended'));
    MagicRoute.page('/invite', () => const Text('invite'));
  }

  test('isBuilt follows the first read of routerConfig and reset()', () {
    MagicRoute.page('/', () => const Text('home'));

    expect(MagicRouter.instance.isBuilt, isFalse);
    expect(MagicRoute.isBuilt, isFalse);

    MagicRouter.instance.routerConfig;

    expect(MagicRouter.instance.isBuilt, isTrue);
    expect(MagicRoute.isBuilt, isTrue);

    MagicRouter.reset();

    expect(MagicRouter.instance.isBuilt, isFalse);
    expect(MagicRoute.isBuilt, isFalse);
  });

  testWidgets('a token refused during Magic.init ends on the session page', (
    tester,
  ) async {
    Vault.fake({'auth_token': 'refused-token'});
    Http.fake((request) => Http.response({}, 401));
    final List<bool> builtWhenHeard = [];

    // Real async: the restore runs through the guard's own futures.
    await tester.runAsync(
      () => Magic.init(
        providers: [
          _SessionEvents(Magic.app, builtWhenHeard),
          _SessionApp(Magic.app, registerPages),
          AuthServiceProvider(Magic.app),
        ],
      ),
    );
    Auth.manager.forgetGuards();

    await pumpRouter(tester);

    expect(builtWhenHeard, [false]);
    expect(find.text('session ended'), findsOneWidget);
    expect(MagicRouter.instance.currentPath, '/session-ended');
  });

  testWidgets('a location set before the build meets its middleware', (
    tester,
  ) async {
    final _RecordingMiddleware recording = _RecordingMiddleware();
    Kernel.register('signed-in', () => _RedirectToLogin());
    Kernel.register('record', () => recording);
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/login', () => const Text('login')).middleware(['record']);
    MagicRoute.page(
      '/account',
      () => const Text('account'),
    ).middleware(['signed-in']);

    MagicRouter.instance.setInitialLocation('/account');
    await pumpRouter(tester);

    expect(MagicRouter.instance.currentPath, '/login');
    expect(find.text('login'), findsOneWidget);
    expect(recording.handled, 1);
  });

  testWidgets(
    'a platform deep link wins over a location set before the build',
    (tester) async {
      coldStartOn(tester, '/invite');
      registerPages();

      MagicRouter.instance.setInitialLocation('/session-ended');
      await pumpRouter(tester);

      expect(MagicRouter.instance.currentPath, '/invite');
    },
  );

  testWidgets(
    'to() on a built router not yet mounted wins over the deep link',
    (tester) async {
      coldStartOn(tester, '/invite');
      registerPages();

      MagicRouter.instance.routerConfig;
      MagicRoute.to('/session-ended');
      await pumpRouter(tester);

      expect(MagicRouter.instance.currentPath, '/session-ended');
    },
  );

  // iOS with Flutter's own deep linking: the link is not there at the build,
  // the engine pushes it once the first frame is up.
  for (final bool builtFirst in [false, true]) {
    final String choice = builtFirst ? 'to()' : 'setInitialLocation()';

    testWidgets('a link pushed after the first frame replaces $choice', (
      tester,
    ) async {
      registerPages();
      if (builtFirst) {
        MagicRouter.instance.routerConfig;
        MagicRoute.to('/session-ended');
      } else {
        MagicRouter.instance.setInitialLocation('/session-ended');
      }
      await pumpRouter(tester);
      expect(MagicRouter.instance.currentPath, '/session-ended');

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(
          const MethodCall('pushRouteInformation', <String, dynamic>{
            'location': '/invite',
          }),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();

      expect(MagicRouter.instance.currentPath, '/invite');
    });
  }
}

class _SessionUser extends Model with Authenticatable {
  @override
  String get table => 'users';

  @override
  String get resource => 'users';
}

/// The listener an app writes: it can hear the logout on either side of the
/// router's build.
class _OpenSessionEnded extends MagicListener<AuthLogout> {
  _OpenSessionEnded(this.builtWhenHeard);

  final List<bool> builtWhenHeard;

  @override
  Future<void> handle(AuthLogout event) async {
    builtWhenHeard.add(MagicRoute.isBuilt);

    if (MagicRoute.isBuilt) {
      MagicRoute.to('/session-ended');
    } else {
      MagicRouter.instance.setInitialLocation('/session-ended');
    }
  }
}

class _SessionEvents extends BaseEventServiceProvider {
  _SessionEvents(super.app, this.builtWhenHeard);

  final List<bool> builtWhenHeard;

  @override
  Map<Type, List<MagicListener Function()>> get listen => {
    AuthLogout: [() => _OpenSessionEnded(builtWhenHeard)],
  };
}

class _SessionApp extends ServiceProvider {
  _SessionApp(super.app, this.routes);

  final void Function() routes;

  @override
  void register() {}

  @override
  Future<void> boot() async {
    Auth.manager.forgetGuards();
    Auth.manager.setUserFactory(
      (data) => _SessionUser()..setRawAttributes(data, sync: true),
    );
    routes();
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
