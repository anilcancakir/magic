import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// Navigation asked for in the frame of a change of the signed-in user (#506).
void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
    MagicRouter.reset();
    Kernel.flush();
    Log.fake();
  });

  tearDown(Auth.unfake);

  Future<void> boot(WidgetTester tester, {required bool layouts}) async {
    Auth.fake(user: _User('A')).refreshUserUsing(() => _User('B'));

    void page(String id, String path) {
      void routes() => MagicRoute.page(path, () => Text('page $path'));
      layouts
          ? MagicRoute.group(
              layoutId: id,
              layout: (Widget child) => child,
              routes: routes,
            )
          : routes();
    }

    page('a', '/');
    page('b', '/edit');
    page('c', '/other');
    await tester.pumpWidget(
      WidgetsApp.router(
        color: const Color(0xFFFFFFFF),
        routerConfig: MagicRouter.instance.routerConfig,
      ),
    );
    await tester.pumpAndSettle();
    MagicRoute.push('/edit');
    await tester.pumpAndSettle();
  }

  Future<void> settlesOn(WidgetTester tester, String path) async {
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('page $path'), findsOneWidget);
    for (final other in ['/', '/edit', '/other']) {
      if (other != path) expect(find.text('page $other'), findsNothing);
    }
  }

  for (final bool layouts in <bool>[true, false]) {
    testWidgets('a refresh draws the new user on every open page, '
        'layouts: $layouts', (tester) async {
      Auth.fake(user: _User('A')).refreshUserUsing(() => _User('B'));
      Widget name(String of) =>
          Text('$of ${Auth.user<_User>()!.getAttribute('name')}');
      void routes() {
        MagicRoute.page('/', () => name('home'));
        MagicRoute.page('/edit', () => name('edit'));
      }

      layouts
          ? MagicRoute.group(
              layoutId: 'shell',
              layout: (Widget child) => Column(
                children: [
                  name('layout'),
                  Expanded(child: child),
                ],
              ),
              routes: routes,
            )
          : routes();
      await tester.pumpWidget(
        WidgetsApp.router(
          color: const Color(0xFFFFFFFF),
          routerConfig: MagicRouter.instance.routerConfig,
        ),
      );
      await tester.pumpAndSettle();
      MagicRoute.push('/edit');
      await tester.pumpAndSettle();

      await Auth.refreshUser<_User>();
      await tester.pumpAndSettle();

      expect(find.text('edit B'), findsOneWidget);
      if (layouts) expect(find.text('layout B'), findsOneWidget);
      MagicRoute.back();
      await tester.pumpAndSettle();
      expect(find.text('home B'), findsOneWidget);
    });

    for (final bool frame in <bool>[false, true]) {
      testWidgets('back(), layouts: $layouts, a frame between: $frame', (
        tester,
      ) async {
        await boot(tester, layouts: layouts);

        await Auth.refreshUser<_User>();
        if (frame) await tester.pump();
        MagicRoute.back();

        await settlesOn(tester, '/');
      });
    }

    testWidgets('backTo() straight after a refresh, layouts: $layouts', (
      tester,
    ) async {
      await boot(tester, layouts: layouts);

      await Auth.refreshUser<_User>();
      MagicRoute.backTo('/');

      await settlesOn(tester, '/');
    });

    testWidgets('replace() straight after a refresh, layouts: $layouts', (
      tester,
    ) async {
      await boot(tester, layouts: layouts);

      await Auth.refreshUser<_User>();
      MagicRoute.replace('/other');

      await settlesOn(tester, '/other');
      MagicRoute.back();
      await settlesOn(tester, '/');
    });

    testWidgets('push() straight after a refresh, layouts: $layouts', (
      tester,
    ) async {
      await boot(tester, layouts: layouts);

      await Auth.refreshUser<_User>();
      MagicRoute.push('/other');

      await settlesOn(tester, '/other');
      MagicRoute.back();
      await settlesOn(tester, '/edit');
    });
  }

  testWidgets(
    'a refresh whose guard refuses the page beneath still redirects',
    (tester) async {
      Auth.fake(user: _User('A')).refreshUserUsing(() => _User('B'));
      Kernel.register('a-only', () => _OnlyA());

      MagicRoute.page('/', () => const Text('page /')).middleware(['a-only']);
      MagicRoute.page('/edit', () => const Text('page /edit'));
      MagicRoute.page('/other', () => const Text('page /other'));
      await tester.pumpWidget(
        WidgetsApp.router(
          color: const Color(0xFFFFFFFF),
          routerConfig: MagicRouter.instance.routerConfig,
        ),
      );
      await tester.pumpAndSettle();
      MagicRoute.push('/edit');
      await tester.pumpAndSettle();

      await Auth.refreshUser<_User>();
      MagicRoute.back();

      await settlesOn(tester, '/other');
    },
  );
}

class _OnlyA extends MagicMiddleware {
  @override
  String? redirectTarget(String location) {
    final _User? user = Auth.user<_User>();

    return user?.getAttribute('name') == 'A' ? null : '/other';
  }
}

class _User extends Model with Authenticatable {
  _User(String name) {
    setRawAttributes(<String, dynamic>{'id': 1, 'name': name}, sync: true);
    exists = true;
  }

  @override
  String get table => 'users';

  @override
  String get resource => 'users';
}
