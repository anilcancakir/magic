import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart' hide TextDirection;
import 'package:magic/testing.dart';

/// A controller notified while the framework is building (#503).
void main() {
  MagicTest.init();

  late _Items items;
  late ValueNotifier<bool> open;

  setUp(() {
    items = Magic.put(_Items());
    open = ValueNotifier<bool>(false);
  });

  Widget app(Widget child) =>
      Directionality(textDirection: TextDirection.ltr, child: child);

  /// [viewA], with a slot beside it that mounts [mounted] once [open] is set.
  /// The slot builds on its own, so [viewA] is not below what is being built.
  Widget beside(Widget viewA, Widget mounted) => app(
    Column(
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: open,
          builder: (_, isOpen, _) => isOpen ? mounted : const SizedBox.shrink(),
        ),
        viewA,
      ],
    ),
  );

  /// Mounts the slot, then runs the frame after it.
  Future<void> mount(WidgetTester tester) async {
    open.value = true;
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump();
  }

  testWidgets(
    'a view rebuilds once after the frame, however often it was told',
    (tester) async {
      int builds = 0;
      await tester.pumpWidget(
        beside(_ViewA(onBuild: () => builds++), _Notifies(items)),
      );
      builds = 0;

      open.value = true;
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(builds, 0);

      await tester.pump();

      expect(builds, 1);
      expect(find.text('view 3'), findsOneWidget);
    },
  );

  testWidgets('a view whose tickers go off meanwhile waits for them', (
    tester,
  ) async {
    int builds = 0;
    final Widget view = _ViewA(onBuild: () => builds++);
    final ValueNotifier<bool> shown = ValueNotifier<bool>(true);
    await tester.pumpWidget(
      beside(
        // Covered by the same change that mounts the slot, after it.
        ValueListenableBuilder<bool>(
          valueListenable: open,
          builder: (_, isOpen, _) => ValueListenableBuilder<bool>(
            valueListenable: shown,
            builder: (_, isShown, _) =>
                TickerMode(enabled: !isOpen || isShown, child: view),
          ),
        ),
        _Notifies(items),
      ),
    );
    builds = 0;

    shown.value = false;
    await mount(tester);

    expect(builds, 0);

    shown.value = true;
    await tester.pump();

    expect(builds, 1);
    expect(find.text('view 3'), findsOneWidget);
  });

  testWidgets('a view disposed before the frame ends is left alone', (
    tester,
  ) async {
    int builds = 0;
    await tester.pumpWidget(
      app(
        ValueListenableBuilder<bool>(
          valueListenable: open,
          builder: (_, isOpen, _) =>
              isOpen ? _Notifies(items) : _ViewA(onBuild: () => builds++),
        ),
      ),
    );
    builds = 0;

    await mount(tester);

    expect(tester.takeException(), isNull);
    expect(builds, 0);
  });

  testWidgets('renderState follows after the frame', (tester) async {
    items.setSuccess(0);
    final Widget view = items.renderState((int count) => Text('state $count'));
    await tester.pumpWidget(beside(view, _Notifies(items)));

    await mount(tester);

    expect(find.text('state 3'), findsOneWidget);
  });

  testWidgets('MagicSelector follows after the frame', (tester) async {
    final Widget view = MagicSelector<_Items, int>(
      controller: items,
      selector: (_Items items) => items.count,
      builder: (int count) => Text('selected $count'),
    );
    await tester.pumpWidget(beside(view, _Notifies(items)));

    await mount(tester);

    expect(find.text('selected 3'), findsOneWidget);
  });

  testWidgets('MagicBuilder follows after the frame', (tester) async {
    final Widget view = MagicBuilder<int>(
      listenable: items.counter,
      builder: (int count) => Text('built $count'),
    );
    await tester.pumpWidget(beside(view, _Notifies(items)));

    await mount(tester);

    expect(find.text('built 3'), findsOneWidget);
  });

  testWidgets('MagicPaginatedListView follows after the frame', (tester) async {
    final MagicPaginator<int> paginator = MagicPaginator<int>.fetcher(
      fetch: (_) async => const MagicPage<int>(items: [], hasMore: false),
    );
    addTearDown(paginator.dispose);
    final Widget view = SizedBox(
      height: 200,
      child: MagicPaginatedListView<int>(
        paginator: paginator,
        itemBuilder: (context, item, index) => Text('row $item'),
      ),
    );
    await tester.pumpWidget(beside(view, _Refreshes(paginator)));

    await mount(tester);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}

class _Items extends MagicController with MagicStateMixin<int> {
  int count = 0;
  final ValueNotifier<int> counter = ValueNotifier<int>(0);

  void bump() {
    for (int i = 0; i < 3; i++) {
      count++;
      counter.value = count;
      setSuccess(count);
    }
  }
}

class _ViewA extends MagicStatefulView<_Items> {
  const _ViewA({required this.onBuild});

  final VoidCallback onBuild;

  @override
  State<_ViewA> createState() => _ViewAState();
}

class _ViewAState extends MagicStatefulViewState<_Items, _ViewA> {
  @override
  Widget build(BuildContext context) {
    widget.onBuild();

    return Text('view ${controller.count}');
  }
}

class _Notifies extends StatefulWidget {
  const _Notifies(this.items);

  final _Items items;

  @override
  State<_Notifies> createState() => _NotifiesState();
}

class _NotifiesState extends State<_Notifies> {
  @override
  void initState() {
    super.initState();
    widget.items.bump();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _Refreshes extends StatefulWidget {
  const _Refreshes(this.paginator);

  final MagicPaginator<int> paginator;

  @override
  State<_Refreshes> createState() => _RefreshesState();
}

class _RefreshesState extends State<_Refreshes> {
  @override
  void initState() {
    super.initState();
    widget.paginator.refresh();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
