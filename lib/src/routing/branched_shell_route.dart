import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../session/session_scope.dart';
import 'route_definition.dart';

/// The go_router shell of a layout with branches: one navigator per branch,
/// each kept mounted while another one shows.
class BranchedShellRoute extends StatefulShellRoute {
  BranchedShellRoute._({
    required super.branches,
    required super.pageBuilder,
    required this._inOrder,
    required GlobalKey<StatefulNavigationShellState> super.key,
  }) : _state = key,
       super.indexedStack();

  /// Sort [pages], built from [definitions] in the same order, into the
  /// branches [layout] declares.
  ///
  /// Throws a [StateError] when a branch names no page of the layout that can
  /// be opened by that path alone.
  factory BranchedShellRoute.of(
    LayoutDefinition layout, {
    required List<RouteDefinition> definitions,
    required List<GoRoute> pages,
    required StatefulShellRoutePageBuilder pageBuilder,
  }) {
    final List<String> firstPages = [
      for (final branch in layout.branches)
        RouteConfiguration.normalizeUri(Uri.parse(branch)).path,
    ];
    final Set<String> paths = {
      for (final definition in definitions)
        if (!definition.isNotFound && !definition.fullPath.contains(':'))
          definition.fullPath,
    };
    for (final (int index, String path) in firstPages.indexed) {
      if (!paths.contains(path)) {
        throw StateError(
          'Branch ${layout.branches[index]} of a layout is not the path of a '
          'page registered in it. A branch is named by its first page, which '
          'takes no path parameter and is not an overlay.',
        );
      }
      if (firstPages.indexOf(path) != index) {
        throw StateError('Branch $path of a layout is declared twice.');
      }
    }

    final List<List<GoRoute>> sorted = [for (final _ in firstPages) []];
    for (final (int index, RouteDefinition definition) in definitions.indexed) {
      sorted[_branchOf(definition.fullPath, firstPages)].add(pages[index]);
    }

    return BranchedShellRoute._(
      key: GlobalKey<StatefulNavigationShellState>(),
      pageBuilder: pageBuilder,
      inOrder: pages,
      branches: [
        for (final (int index, String path) in firstPages.indexed)
          StatefulShellBranch(
            initialLocation: path,
            clipBehavior: layout.clipBehavior,
            routes: sorted[index],
          ),
      ],
    );
  }

  final List<GoRoute> _inOrder;

  final GlobalKey<StatefulNavigationShellState> _state;

  /// The pages as they were registered, which is the order go_router matches
  /// them in. The super class lists them branch by branch, and a catch-all in
  /// the first branch would then take the paths of the branches after it.
  @override
  List<RouteBase> get routes => _inOrder;

  /// The state that holds the branches, or null while the shell is not mounted.
  StatefulNavigationShellState? get state => _state.currentState;

  /// The index of the branch whose navigator is [key].
  int indexOf(GlobalKey<NavigatorState> key) =>
      branches.indexWhere((branch) => branch.navigatorKey == key);

  /// The path of the first page of the branch at [index].
  String firstPageOf(int index) => branches[index].initialLocation!;

  /// The branch with the longest path that [path] starts with, by whole
  /// segments; `/` claims nothing but itself and what no other branch does.
  static int _branchOf(String path, List<String> firstPages) {
    final List<String> segments = _segments(path);
    int? longest;
    int length = 0;
    for (final (int index, String first) in firstPages.indexed) {
      final List<String> claimed = _segments(first);
      if (claimed.length <= length || claimed.length > segments.length) {
        continue;
      }
      if (claimed.indexed.every((entry) => segments[entry.$1] == entry.$2)) {
        longest = index;
        length = claimed.length;
      }
    }
    if (longest != null) return longest;

    final int root = firstPages.indexOf('/');
    return root < 0 ? 0 : root;
  }

  static List<String> _segments(String path) => [
    for (final segment in path.split('/'))
      if (segment.isNotEmpty) segment,
  ];
}

/// Holds the branches of a [BranchedShellRoute], and drops every one of them
/// when the signed-in identity changes.
///
/// The identity is `SessionScope.identity`, so an app that includes the team
/// in it gets fresh branches on a team switch as well.
class BranchHost extends StatefulWidget {
  const BranchHost({
    super.key,
    required this.shell,
    required this.authState,
    required this.isInStack,
    required this.onDropped,
  });

  final StatefulNavigationShell shell;

  /// Notifies on every sign-in and sign-out; null in an app without auth.
  final Listenable? authState;

  /// Whether the router still holds the shell.
  final bool Function() isInStack;

  /// Called when the branches are dropped.
  final VoidCallback onDropped;

  @override
  State<BranchHost> createState() => _BranchHostState();
}

class _BranchHostState extends State<BranchHost> {
  late final Listenable? _authState = widget.authState;

  String? _identity;

  bool _isDropped = false;

  @override
  void initState() {
    super.initState();
    if (_authState == null) return;

    _identity = SessionScope.identity();
    _authState.addListener(_compareIdentity);
  }

  @override
  void dispose() {
    _authState?.removeListener(_compareIdentity);
    super.dispose();
  }

  void _compareIdentity() {
    final String? identity = SessionScope.identity();
    if (identity == _identity) return;

    _identity = identity;
    widget.onDropped();

    // The shell keeps its state under a global key, which survives every
    // rebuild that still has the widget in it, so one frame goes without. A
    // shell the router has left by then (a guard sent the reader to sign in)
    // stays empty while it goes: its pages would mount again, and load, for
    // nobody.
    setState(() => _isDropped = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isInStack()) setState(() => _isDropped = false);
    });
  }

  @override
  Widget build(BuildContext context) =>
      _isDropped ? const SizedBox.shrink() : widget.shell;
}
