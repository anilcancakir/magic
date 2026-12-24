import 'package:flutter/widgets.dart';

import '../routing/magic_router.dart';
import '../routing/title_manager.dart';

/// A widget that applies a temporary title override through [TitleManager]
/// while mounted. The configured suffix is applied automatically.
///
/// The title belongs to the page the widget sits in: while another page is on
/// top, or another branch of the layout is open, it waits for its own.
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
  /// The page the widget sits in, read on mount because `dispose` has no
  /// ancestors to ask any more.
  late final ({LocalKey? page, bool isInBranch}) _place;

  bool _isMounting = true;

  /// Mounts here and not in `initState`, which may not look the page up.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isMounting) return;

    _isMounting = false;
    _place = MagicRouter.instance.titlePlaceOf(context);
    _setOverride(widget.title);
  }

  void _setOverride(String? title) => MagicRouter.instance.setTitleOverride(
    title,
    page: _place.page,
    isInBranch: _place.isInBranch,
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
