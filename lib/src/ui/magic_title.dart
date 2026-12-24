import 'package:flutter/widgets.dart';

import '../routing/magic_router.dart';
import '../routing/title_manager.dart';

/// A widget that applies a temporary title override through [TitleManager]
/// while mounted. The configured suffix is applied automatically.
///
/// In a layout with branches the title belongs to the branch the widget sits
/// in: while another one is open a change waits, and shows with the branch.
class MagicTitle extends StatefulWidget {
  /// The page title to display.
  final String title;

  /// The child widget.
  final Widget child;

  const MagicTitle({required this.title, required this.child, super.key});

  @override
  State<MagicTitle> createState() => _MagicTitleState();
}

class _MagicTitleState extends State<MagicTitle> {
  /// The branch the widget sits in, read on mount because `dispose` has no
  /// ancestors to ask any more.
  late final GlobalKey<NavigatorState>? _branch;

  @override
  void initState() {
    super.initState();
    _branch = MagicRouter.instance.branchOf(context);
    _setOverride(widget.title);
  }

  void _setOverride(String? title) => MagicRouter.instance.setTitleOverride(
    title,
    branch: _branch,
    owner: this,
  );

  @override
  void didUpdateWidget(covariant MagicTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title) {
      _setOverride(widget.title);
    }
  }

  @override
  void dispose() {
    _setOverride(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
