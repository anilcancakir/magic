import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../session/session_scope.dart';
import 'not_found_route.dart';
import 'route_definition.dart';

/// The go_router shell of a layout with branches: one navigator per branch,
/// each kept mounted while another one shows.
class BranchedShellRoute extends StatefulShellRoute {
  BranchedShellRoute._({
    required super.branches,
    required super.pageBuilder,
    required this._inOrder,
    required this._unclaimed,
    required GlobalKey<StatefulNavigationShellState> super.key,
  }) : _state = key,
       super.indexedStack();

  /// Sort [pages], built from [definitions] in the same order, into the
  /// branches [layout] declares.
  ///
  /// Throws a [StateError] when a branch names no page of the layout that can
  /// be opened by that path alone, and when a page names a branch it cannot be
  /// in: one the layout has not, or another than the one it is the first of.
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
        if (!definition.isNotFound &&
            !definition.fullPath.contains(':') &&
            PageGoRoute.isDecodable(definition.fullPath))
          definition.fullPath,
    };
    for (final (int index, String path) in firstPages.indexed) {
      if (!paths.contains(path)) {
        throw StateError(
          'Branch ${layout.branches[index]} of a layout is not the path of a '
          'page registered in it. A branch is named by the full path of its '
          'first page, the prefix of its group included, which takes no path '
          'parameter and is not an overlay. The layout has: '
          '${paths.join(', ')}.',
        );
      }
      if (firstPages.indexOf(path) != index) {
        throw StateError('Branch $path of a layout is declared twice.');
      }
    }

    final Map<String, int> claims = {
      for (final (int index, String path) in firstPages.indexed) path: index,
    };
    for (final definition in definitions) {
      final String? name = definition.declaredBranch;
      if (name == null) continue;

      final int branch = firstPages.indexOf(
        RouteConfiguration.normalizeUri(Uri.parse(name)).path,
      );
      if (branch < 0) {
        throw StateError(
          'The page ${definition.fullPath} names the branch $name, which its '
          'layout does not have. A branch is named by the full path of its '
          'first page, the prefix of its group included. The layout has: '
          '${firstPages.join(', ')}.',
        );
      }
      final int claimed = claims.putIfAbsent(definition.fullPath, () => branch);
      if (claimed != branch && firstPages.contains(definition.fullPath)) {
        throw StateError(
          'The page ${definition.fullPath} names the branch $name, but it is '
          'the first page of a branch of its own.',
        );
      }
    }

    final int root = firstPages.indexOf('/');
    final List<List<GoRoute>> sorted = [for (final _ in firstPages) []];
    final Set<GoRoute> unclaimed = {};
    for (final (int index, RouteDefinition definition) in definitions.indexed) {
      final int? branch = _claimantOf(definition.fullPath, claims);
      if (branch == null) unclaimed.add(pages[index]);
      sorted[branch ?? (root < 0 ? 0 : root)].add(pages[index]);
    }

    return BranchedShellRoute._(
      key: GlobalKey<StatefulNavigationShellState>(),
      pageBuilder: pageBuilder,
      inOrder: pages,
      unclaimed: unclaimed,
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

  final Set<GoRoute> _unclaimed;

  /// The key of the shell's [BranchHost]. A layout that moves its child in the
  /// frame the identity changes would otherwise mount a second host, which
  /// takes the branches of the person before over from the first.
  final GlobalKey hostKey = GlobalKey();

  final GlobalKey<StatefulNavigationShellState> _state;

  /// The pages as they were registered, which is the order go_router matches
  /// them in. The super class lists them branch by branch, and a catch-all in
  /// the first branch would then take the paths of the branches after it.
  @override
  List<RouteBase> get routes => _inOrder;

  /// The state that holds the branches, or null while the shell is not mounted.
  StatefulNavigationShellState? get state => _state.currentState;

  /// Whether [page] names its branch, or its path starts with one that belongs
  /// to a branch.
  bool claims(GoRoute page) => !_unclaimed.contains(page);

  /// The index of the branch whose navigator is [key].
  int indexOf(GlobalKey<NavigatorState> key) =>
      branches.indexWhere((branch) => branch.navigatorKey == key);

  /// The path of the first page of the branch at [index].
  String firstPageOf(int index) => branches[index].initialLocation!;

  /// The branch of the longest path in [claims] that [path] starts with, by
  /// whole segments, or null when there is none; `/` claims nothing but itself.
  ///
  /// [claims] holds the paths of the first pages and of the pages that name
  /// their branch.
  static int? _claimantOf(String path, Map<String, int> claims) {
    final int? same = claims[path];
    if (same != null) return same;

    final List<String> segments = _segments(path);
    int? longest;
    int length = 0;
    for (final MapEntry(key: claim, value: branch) in claims.entries) {
      final List<String> claimed = _segments(claim);
      if (claimed.length <= length || claimed.length > segments.length) {
        continue;
      }
      if (claimed.indexed.every((entry) => segments[entry.$1] == entry.$2)) {
        longest = branch;
        length = claimed.length;
      }
    }

    return longest;
  }

  static final RegExp _parameter = RegExp(r'^:\w+$');

  /// The segments of [path], every plain parameter as `:`, so that
  /// `/orders/:order/lines` lies below `/orders/:id`.
  static List<String> _segments(String path) => [
    for (final segment in path.split('/'))
      if (segment.isNotEmpty) _parameter.hasMatch(segment) ? ':' : segment,
  ];
}

/// The place of a [BranchHost] in one page of its shell, which lets go of it
/// when the shell opens again in a new page while this one is still leaving.
///
/// The host and the shell in it sit under global keys, so that the branches
/// move to the new page with everything in them. Without this the leaving page
/// would go on building the same keys.
class BranchPlace extends StatefulWidget {
  const BranchPlace({
    super.key,
    required this.stackChanges,
    required this.isInStack,
    required this.isOnTop,
    required this.child,
  });

  /// Notifies when the router's stack has changed, before the next frame.
  final Listenable stackChanges;

  /// Whether the router holds the shell.
  final bool Function() isInStack;

  /// Whether the shell is the topmost page the router holds.
  final bool Function() isOnTop;

  final Widget child;

  @override
  State<BranchPlace> createState() => _BranchPlaceState();
}

class _BranchPlaceState extends State<BranchPlace> {
  late final Listenable _stackChanges = widget.stackChanges;

  /// The page that let go. A layout may hold its child under a key of its own,
  /// and then this state moves to the page that shows the shell again.
  ModalRoute<Object?>? _left;

  /// The page this state is in, kept for [_compareStack]: the router notifies
  /// it also while it is deactivated, as `Magic.reload()` leaves it until the
  /// frame ends, and the context answers no ancestor then.
  ModalRoute<Object?>? _page;

  @override
  void initState() {
    super.initState();
    _stackChanges.addListener(_compareStack);
  }

  /// A layout that moves its child while its page is leaving mounts this state
  /// anew, after the change that let go of the page.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _page = ModalRoute.of(context);
    if (_hasToLetGo(_page)) _left = _page;
  }

  @override
  void dispose() {
    _stackChanges.removeListener(_compareStack);
    super.dispose();
  }

  void _compareStack() {
    if (_page != _left && _hasToLetGo(_page)) setState(() => _left = _page);
  }

  /// Whether [page] has to let go. One that is leaving never comes back: a
  /// shell in the stack is another page then, even under the same page key.
  bool _hasToLetGo(ModalRoute<Object?>? page) {
    if (page == null || page.isActive || !widget.isInStack()) return false;

    // Beneath another page the new one mounts only once that page has finished
    // its entrance, in the frame that takes this one away, unless this one was
    // popped and goes when its own animation ends. Letting go before would
    // leave the branches without a place, which ends them.
    final bool isPopped = !(page.animation?.isForwardOrCompleted ?? true);

    return isPopped || widget.isOnTop();
  }

  @override
  Widget build(BuildContext context) =>
      _left != null && _left == ModalRoute.of(context)
      ? const SizedBox.shrink()
      : widget.child;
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
    required this.onMounted,
    required this.onDropped,
  });

  final StatefulNavigationShell shell;

  /// Answers what notifies on every sign-in and sign-out, or null in an app
  /// without auth. Asked when the host mounts, since the router may be built
  /// before auth is bound.
  final Listenable? Function() authState;

  /// Whether the router still holds the shell.
  final bool Function() isInStack;

  /// Called when the host mounts, which starts with no branches. A host of
  /// another shell may be mounted already and keeps its own.
  final VoidCallback onMounted;

  /// Called when the branches are dropped because the identity changed, which
  /// concerns every shell.
  final VoidCallback onDropped;

  @override
  State<BranchHost> createState() => _BranchHostState();
}

class _BranchHostState extends State<BranchHost> {
  late final Listenable? _authState = widget.authState();

  String? _identity;

  bool _isDropped = false;

  /// Whether a frame went by without the shell, which is what ends its state.
  bool _isEmptied = false;

  @override
  void initState() {
    super.initState();
    widget.onMounted();
    if (_authState == null) return;

    _identity = SessionScope.identity();
    _authState.addListener(_compareIdentity);
  }

  /// A shell that opens again after the branches were dropped shows them, new:
  /// its page is built with this host, which it may take over from the page
  /// that is still leaving.
  @override
  void didUpdateWidget(BranchHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isEmptied && widget.isInStack()) _isDropped = _isEmptied = false;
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
    // stays empty until it opens again: its pages would mount, and load, for
    // nobody.
    setState(() {
      _isDropped = true;
      _isEmptied = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!widget.isInStack()) {
        _isEmptied = true;
        return;
      }
      setState(() => _isDropped = false);
    });
  }

  @override
  Widget build(BuildContext context) =>
      _isDropped ? const SizedBox.shrink() : widget.shell;
}
