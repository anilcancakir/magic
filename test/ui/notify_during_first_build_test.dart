import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart' hide TextDirection;

/// A controller notified during the app's first build (#503).
///
/// That build runs outside any frame. Only a plain `test` reaches it, and only
/// before anything else attached a root widget, hence a file of its own.
void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();

  test('a view told during the first build does not call setState', () {
    MagicApp.reset();
    Magic.flush();
    final _Items items = Magic.put(_Items());
    final List<Object> errors = <Object>[];
    final FlutterExceptionHandler? handler = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details.exception);
    addTearDown(() => FlutterError.onError = handler);
    expect(SchedulerBinding.instance.schedulerPhase, SchedulerPhase.idle);
    expect(binding.rootElement, isNull);

    // The slot builds on its own, after [_View], so the view is not below
    // what is being built.
    binding.attachRootWidget(
      binding.wrapWithDefaultView(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              const _View(),
              Builder(builder: (_) => _Notifies(items)),
            ],
          ),
        ),
      ),
    );

    expect(errors, isEmpty);
  });
}

class _Items extends MagicController with MagicStateMixin<int> {}

class _View extends MagicStatefulView<_Items> {
  const _View();

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends MagicStatefulViewState<_Items, _View> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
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
    widget.items.setSuccess(1);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
