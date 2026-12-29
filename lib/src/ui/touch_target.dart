import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The smallest side Android asks of something to be touched.
const double _minSide = 48;

/// Widens what a finger can hit of the [TouchTarget]s below it, on Android,
/// to 48 by 48. Nothing moves or changes size.
///
/// A touch on a drawn target goes to it, however near another one is; only a
/// touch beside them all goes to the nearest whose area holds it.
class TouchTargetScope extends SingleChildRenderObjectWidget {
  const TouchTargetScope({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTouchTargetScope();
}

/// A control drawn smaller than a finger needs; see [TouchTargetScope].
class TouchTarget extends SingleChildRenderObjectWidget {
  const TouchTarget({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTouchTarget();
}

class _RenderTouchTarget extends RenderProxyBox {}

class _RenderTouchTargetScope extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final _RenderTouchTarget? target =
        defaultTargetPlatform == TargetPlatform.android
        ? _besideIts(position)
        : null;
    if (target == null) return super.hitTest(result, position: position);

    // As Material's own buttons do: the target is hit at its centre.
    final Offset center = target.size.center(Offset.zero);

    return result.addWithRawTransform(
      transform: MatrixUtils.forceToPoint(center),
      position: center,
      hitTest: (BoxHitTestResult result, Offset position) =>
          target.hitTest(result, position: center),
    );
  }

  /// The target [position] lies beside and within reach of, or null when it
  /// lies on a drawn one or near none.
  _RenderTouchTarget? _besideIts(Offset position) {
    _RenderTouchTarget? nearest;
    double distance = double.infinity;
    bool isOnOne = false;

    void visit(RenderObject node) {
      if (node is! _RenderTouchTarget) {
        node.visitChildren(visit);
        return;
      }

      final Rect drawn = MatrixUtils.transformRect(
        node.getTransformTo(this),
        Offset.zero & node.size,
      );
      if (drawn.contains(position)) {
        isOnOne = true;
        return;
      }
      final Rect reach = Rect.fromCenter(
        center: drawn.center,
        width: math.max(drawn.width, _minSide),
        height: math.max(drawn.height, _minSide),
      );
      if (!reach.contains(position)) return;

      final double away = (position - drawn.center).distanceSquared;
      if (away < distance) {
        distance = away;
        nearest = node;
      }
    }

    visitChildren(visit);

    return isOnOne ? null : nearest;
  }
}
