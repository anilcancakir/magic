import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

/// A link into the app can carry a credential in its query (a password reset,
/// a one-time sign-in), so a route that fails is logged by its path alone.
void main() {
  MagicTest.init();

  late FakeLogManager log;

  setUp(() {
    log = Log.fake();
    Kernel.flush();
    TitleManager.reset();
    MagicRouter.reset();
    Auth.fake();
    MagicRoute.page('/', () => const SizedBox());
  });

  tearDown(() {
    Auth.unfake();
    Log.unfake();
    Kernel.flush();
  });

  testWidgets('an address no route matches is logged without its query', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();

    MagicRoute.to('/reset?token=secret#part');
    await tester.pumpAndSettle();

    log.assertLogged(
      'warning',
      'Route /reset failed: GoException: no routes for location: /reset',
    );
  });
}
