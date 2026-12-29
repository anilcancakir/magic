import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Lets a listener wait out the frame that is being built.
///
/// A notification that arrives while the framework builds (a widget mounted by
/// that build tells a shared controller from its `initState`) may not call
/// `setState`: Flutter reports it for every listener outside what is being
/// built.
mixin DefersWhileBuilding<W extends StatefulWidget> on State<W> {
  bool _isDeferred = false;

  /// Whether the framework is building. [listener] then runs once after the
  /// frame, however often it was deferred, unless the state is gone by then.
  bool deferWhileBuilding(VoidCallback listener) {
    final SchedulerBinding binding = SchedulerBinding.instance;
    // The app's first build runs outside any frame, before the root is
    // attached.
    if (binding.schedulerPhase != SchedulerPhase.persistentCallbacks &&
        WidgetsBinding.instance.isRootWidgetAttached) {
      return false;
    }

    if (!_isDeferred) {
      _isDeferred = true;
      binding.addPostFrameCallback((_) {
        _isDeferred = false;
        if (mounted) listener();
      });
    }

    return true;
  }
}

/// A [ListenableBuilder] whose [listenable] may notify while the framework
/// builds.
class BuildSafeListenableBuilder extends StatefulWidget {
  const BuildSafeListenableBuilder({
    super.key,
    required this.listenable,
    required this.builder,
  });

  final Listenable listenable;

  final WidgetBuilder builder;

  @override
  State<BuildSafeListenableBuilder> createState() =>
      _BuildSafeListenableBuilderState();
}

class _BuildSafeListenableBuilderState extends State<BuildSafeListenableBuilder>
    with DefersWhileBuilding<BuildSafeListenableBuilder> {
  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_onNotified);
  }

  @override
  void didUpdateWidget(BuildSafeListenableBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.listenable, widget.listenable)) return;

    oldWidget.listenable.removeListener(_onNotified);
    widget.listenable.addListener(_onNotified);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_onNotified);
    super.dispose();
  }

  void _onNotified() {
    if (!mounted || deferWhileBuilding(_onNotified)) return;

    setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
