import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Hands the [GoRouterState] a page or a layout was built with to what is
/// under it, for as long as it is mounted.
///
/// `GoRouterState.of` asks the registry above the navigator instead, and inside
/// a layout it never returns for a page that registry does not know. A layout
/// that changes its frame while one of its pages leaves, for example, makes
/// that registry anew with the leaving page still mounted under it.
class PageStateScope extends InheritedWidget {
  const PageStateScope({super.key, required this.state, required super.child});

  /// What the page or the layout was last built with.
  final GoRouterState state;

  /// The state of the nearest page or layout above [context], which then
  /// follows its changes, or null outside both.
  static GoRouterState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageStateScope>()?.state;

  @override
  bool updateShouldNotify(PageStateScope oldWidget) => state != oldWidget.state;
}
