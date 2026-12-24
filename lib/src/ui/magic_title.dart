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

  /// The key of the page the widget sits in, read on mount as [_branch] is.
  LocalKey? _page;

  bool _isMounting = true;

  /// Mounts here and not in `initState`, which may not look the page up.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isMounting) return;

    _isMounting = false;
    _branch = MagicRouter.instance.branchOf(context);
    if (ModalRoute.settingsOf(context) case Page(:final LocalKey? key)) {
      _page = key;
    }
    _setOverride(widget.title);
  }

  void _setOverride(String? title) => MagicRouter.instance.setTitleOverride(
    title,
    branch: _branch,
    page: _page,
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
