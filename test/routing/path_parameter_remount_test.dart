import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// Tests that a page mounts again when only its path parameters change.
///
/// go_router keys a page by its route, not its location, so `/items/1` to
/// `/items/2` updates the same element and keeps the page's state. A view that
/// loads on mount (`RefetchesOnMount`, or any `initState` load) then keeps
/// showing item 1 under the address of item 2.
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    TitleManager.reset();
    MagicRouter.reset();
  });

  testWidgets('a new path parameter mounts the page again', (tester) async {
    final List<String?> mounts = <String?>[];
    MagicRoute.page('/', () => const SizedBox());
    MagicRoute.page('/items/:id', () => _MountRecorder(mounts));

    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();

    MagicRoute.to('/items/1');
    await tester.pumpAndSettle();
    MagicRoute.to('/items/2');
    await tester.pumpAndSettle();

    expect(mounts, <String?>['1', '2']);
  });

  testWidgets('a query change on the same path keeps the page mounted', (
    tester,
  ) async {
    final List<String?> mounts = <String?>[];
    MagicRoute.page('/', () => const SizedBox());
    MagicRoute.page('/items/:id', () => _MountRecorder(mounts));

    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();

    MagicRoute.to('/items/1');
    await tester.pumpAndSettle();
    MagicRoute.to('/items/1?tab=units');
    await tester.pumpAndSettle();

    expect(mounts, <String?>['1']);
  });
}

class _MountRecorder extends StatefulWidget {
  const _MountRecorder(this.mounts);

  final List<String?> mounts;

  @override
  State<_MountRecorder> createState() => _MountRecorderState();
}

class _MountRecorderState extends State<_MountRecorder> {
  @override
  void initState() {
    super.initState();
    widget.mounts.add(Request.route('id'));
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
