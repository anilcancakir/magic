import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// What this pins: a rebuild of the whole app while a page covers a layout with
/// `branches:` asks nothing of the tree it has just deactivated.
void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
    MagicRouter.reset();
  });

  Future<void> boot(WidgetTester tester) async {
    await tester.pumpWidget(
      MagicApplication(
        title: 'App',
        onInit: () {
          MagicRoute.group(
            layoutId: 'app',
            layout: (child) => child,
            branches: ['/'],
            routes: () {
              MagicRoute.page('/', () => const Text('home'));
              MagicRoute.page(
                '/details',
                () => const Text('details'),
              ).stacked();
            },
          );
          MagicRoute.page('/language', () => const Text('language'));
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (String path, String page) in const [
    ('/language', 'language'),
    ('/details', 'details'),
  ]) {
    testWidgets('the app reloads with $path pushed over the layout', (
      tester,
    ) async {
      await boot(tester);
      MagicRoute.push(path);
      await tester.pumpAndSettle();

      Magic.reload();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(page), findsOneWidget);

      MagicRoute.back();
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
    });
  }
}
