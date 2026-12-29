import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart' show internal;

/// The card a `RouteTransition.grow` page grows out of.
///
/// ```dart
/// GrowOrigin(
///   shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
///   child: ItemCard(onTap: () => MagicRoute.to('/items/7')),
/// );
/// ```
///
/// A tap on [child] names it for the next page that opens. The next touch
/// anywhere, or a navigation that opens another kind of page, forgets it, so a
/// page opened later from elsewhere never grows from this card. An activation
/// without a pointer (a keyboard, a screen reader) names nothing, and the page
/// then takes the platform's transition.
///
/// The page shrinks back to where [child] is when it closes, which may have
/// scrolled meanwhile. Once the widget left the tree, or is no longer painted,
/// the page closes with the platform's transition.
class GrowOrigin extends StatefulWidget {
  const GrowOrigin({
    super.key,
    this.shape = const RoundedRectangleBorder(),
    required this.child,
  });

  /// The outline of [child], which the growing page starts from.
  final ShapeBorder shape;

  final Widget child;

  @override
  State<GrowOrigin> createState() => GrowOriginState();
}

/// Where a mounted [GrowOrigin] is, asked while a page grows out of it.
@internal
class GrowOriginState extends State<GrowOrigin> {
  static GrowOriginState? _tapped;

  Offset? _down;

  /// The origin tapped last, which is then forgotten: one page grows from it.
  static GrowOriginState? take() {
    final GrowOriginState? tapped = _tapped;
    _forget();

    return tapped;
  }

  /// Forget the tapped origin once the frame that opens a page has been built.
  static void expireAfterFrame() {
    final GrowOriginState? tapped = _tapped;
    if (tapped == null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_tapped, tapped)) _forget();
    });
  }

  static void _forget() {
    if (_tapped == null) return;

    _tapped = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onAnyPointer);
  }

  static void _onAnyPointer(PointerEvent event) {
    if (event is PointerDownEvent) _forget();
  }

  /// Where the card is now, in global coordinates, or null once it is gone.
  Rect? get rect {
    if (!mounted) return null;

    final RenderObject? box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;

    // An offstage subtree and a list item kept alive out of view keep their
    // size, and are not there to shrink into.
    for (RenderObject node = box; node.parent != null; node = node.parent!) {
      if (!node.parent!.paintsChild(node)) return null;
    }

    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  /// The outline [rect] has.
  ShapeBorder get shape => widget.shape;

  /// Runs before the gesture arena answers the tap, so the page its `onTap`
  /// opens finds the origin.
  void _onPointerUp(PointerUpEvent event) {
    final Offset? down = _down;
    _down = null;
    if (down == null || (event.position - down).distance > kTouchSlop) return;

    _forget();
    _tapped = this;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onAnyPointer);
  }

  @override
  void dispose() {
    if (identical(_tapped, this)) _forget();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (PointerDownEvent event) => _down = event.position,
    onPointerUp: _onPointerUp,
    child: widget.child,
  );
}
