import 'package:flutter/widgets.dart';

/// The open branch of a layout declared with `branches:`, for the layout's
/// tab bar.
///
/// ```dart
/// final MagicShell shell = MagicShell.of(context);
///
/// BottomNavigationBar(
///   currentIndex: shell.branch,
///   onTap: shell.open,
///   items: items,
/// );
/// ```
///
/// It sits above the layout, so the layout and every page in it can read it;
/// an overlay opens above the layout and cannot. A widget that reads it
/// rebuilds when another branch opens.
class MagicShell extends InheritedWidget {
  /// The router provides one around a layout with branches. Build one by hand
  /// to pump such a layout on its own in a test.
  const MagicShell({
    super.key,
    required this.branch,
    required this.onOpen,
    required super.child,
  });

  /// The index of the open branch in the layout's `branches`.
  final int branch;

  /// Called by [open] with the index asked for.
  final ValueChanged<int> onOpen;

  /// Open the branch at [index] where it was left: the same pages, each with
  /// its state and scroll offset. One not opened before shows its first page.
  ///
  /// For the branch already open it closes the pages above its first page,
  /// which keeps its own state. `MagicRoute.to()` with the branch's path opens
  /// the first page from anywhere.
  ///
  /// Every redirecting middleware of the kept pages is asked before they show,
  /// and after one redirects, the branch opens on its first page the next
  /// time. The `handle()` of the page on top runs again while it shows: one
  /// that refuses takes the page down.
  void open(int index) => onOpen(index);

  /// The shell above [context], or null in a layout that declares no branches.
  static MagicShell? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MagicShell>();

  /// The shell above [context], which has to sit in a layout with branches.
  static MagicShell of(BuildContext context) {
    final MagicShell? shell = maybeOf(context);
    assert(
      shell != null,
      'MagicShell.of() found no layout with branches above this context. '
      'Declare them with MagicRoute.group(layout:, branches:), or use '
      'MagicShell.maybeOf().',
    );

    return shell!;
  }

  @override
  bool updateShouldNotify(MagicShell oldWidget) => branch != oldWidget.branch;
}
