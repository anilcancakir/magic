import 'dart:ui' show AccessibilityFeatures;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent;
import 'package:material_ui/material_ui.dart';

import 'grow_origin.dart';
import 'pops_in_front.dart';

/// How a `RouteTransition.grow` page moves.
///
/// ```dart
/// MagicRouter.instance.growMotion = const GrowMotion(
///   duration: Duration(milliseconds: 450),
/// );
/// ```
@immutable
class GrowMotion {
  const GrowMotion({
    this.duration = const Duration(milliseconds: 350),
    this.reverseDuration,
    this.reducedDuration,
    this.curve = Curves.easeInOutCubicEmphasized,
    this.reverseCurve,
    this.contentCurve = const Interval(0.3, 1),
  });

  /// How long the page takes to open.
  final Duration duration;

  /// How long it takes to close; [duration] when null.
  final Duration? reverseDuration;

  /// How long the cross-fade that stands in for the growth under reduced
  /// motion takes, each way; null keeps [duration] and [reverseDuration].
  ///
  /// Read once, as the page opens.
  final Duration? reducedDuration;

  /// The curve the card grows along.
  final Curve curve;

  /// The curve it shrinks along; [curve] run backwards when null.
  final Curve? reverseCurve;

  /// When the page's content fades in, over the growth [curve] describes.
  final Curve contentCurve;
}

/// A page that grows out of the [GrowOrigin] tapped to open it, and shrinks
/// back into it.
///
/// Without one it is the platform's page: its transition and its back
/// gestures. With one it keeps those gestures, which move the page towards the
/// card, and under reduced motion it cross-fades instead.
@internal
class MagicGrowPage<T> extends Page<T> {
  const MagicGrowPage({
    required this.child,
    required this.motion,
    this.ground,
    this.swipeBack = true,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
  });

  final Widget child;

  final GrowMotion motion;

  /// What fills the growing card behind its content; null leaves it clear.
  final Color? Function(BuildContext context)? ground;

  /// Whether a back gesture may pop this page.
  final bool swipeBack;

  @override
  Route<T> createRoute(BuildContext context) => _MagicGrowPageRoute<T>(
    this,
    GrowOriginState.take(),
    reducedDuration: _asksForLessMotion(context)
        ? motion.reducedDuration
        : null,
  );
}

bool _asksForLessMotion(BuildContext context) {
  final AccessibilityFeatures features = View.of(context)
      .platformDispatcher
      .accessibilityFeatures;

  return MediaQuery.disableAnimationsOf(context) || features.reduceMotion;
}

class _MagicGrowPageRoute<T> extends PageRoute<T>
    with MaterialRouteTransitionMixin<T>, PopsInFront<T> {
  _MagicGrowPageRoute(
    MagicGrowPage<T> page,
    this._origin, {
    required this._reducedDuration,
  }) : super(settings: page);

  final GrowOriginState? _origin;

  /// The duration of a page that opened as a cross-fade, or null for the one
  /// of the growth.
  final Duration? _reducedDuration;

  /// Whether the page moves towards its card, and not as the platform's does.
  late bool _isGrown = _origin != null;

  /// Where the card was last seen.
  Rect? _lastCard;

  MagicGrowPage<T> get _page => settings as MagicGrowPage<T>;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  bool get maintainState => true;

  @override
  bool get allowsSwipeBack => _page.swipeBack;

  @override
  Duration get transitionDuration => _origin == null
      ? super.transitionDuration
      : _reducedDuration ?? _page.motion.duration;

  @override
  Duration get reverseTransitionDuration => _origin == null
      ? super.reverseTransitionDuration
      : _reducedDuration ??
            _page.motion.reverseDuration ??
            _page.motion.duration;

  /// The page beneath a growing card stays where it is.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) =>
      _origin == null && super.canTransitionFrom(previousRoute);

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      _origin == null ? super.delegatedTransition : null;

  /// Flutter shrinks a committed back gesture from full size again; a grown
  /// page goes on from where the finger left it.
  @override
  void handleCommitBackGesture() {
    final double left = controller!.value;
    super.handleCommitBackGesture();
    if (_isGrown && controller!.isAnimating) {
      controller!.reverse(from: left);
    }
  }

  /// A platform that asks for no animations runs one at a twentieth of its
  /// length, which would leave no cross-fade to see.
  @override
  AnimationController createAnimationController() => _origin == null
      ? super.createAnimationController()
      : AnimationController(
          duration: transitionDuration,
          reverseDuration: reverseTransitionDuration,
          debugLabel: debugLabel,
          vsync: navigator!,
          animationBehavior: AnimationBehavior.preserve,
        );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final GrowOriginState? origin = _origin;
    final bool isStill = origin != null && _asksForLessMotion(context);
    // Each way has its own listener for Android's back gesture. Changing it
    // during one would drop the listener that has to end the gesture, and the
    // navigator takes no touch until then.
    final bool isHeld =
        popGestureInProgress &&
        Theme.of(context).platform == TargetPlatform.android;
    if (!isHeld) {
      // A cross-fade needs no card to go to, so it outlasts one.
      _isGrown = isStill || origin?.rect != null;
    }
    if (origin == null || !_isGrown) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }

    final Widget grown = AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        if (isStill) return Opacity(opacity: animation.value, child: child);

        return _grow(context, origin, animation, child!);
      },
    );

    return switch (Theme.of(context).platform) {
      // The edge swipe lives inside the Cupertino transition. Handed an
      // animation that has ended it moves nothing, and still drags this
      // route's own, which [grown] follows.
      TargetPlatform.iOS || TargetPlatform.macOS =>
        Theme.of(context).pageTransitionsTheme.buildTransitions<T>(
          this,
          context,
          kAlwaysCompleteAnimation,
          secondaryAnimation,
          grown,
        ),
      TargetPlatform.android => _PredictiveBack(route: this, child: grown),
      _ => grown,
    };
  }

  /// [child] clipped to the card on its way between [origin] and the page, and
  /// scaled to its width.
  Widget _grow(
    BuildContext context,
    GrowOriginState origin,
    Animation<double> animation,
    Widget child,
  ) {
    final GrowMotion motion = _page.motion;
    final double value = animation.value;
    // A back gesture moves the card with the finger, so it takes no curve.
    final double grown = popGestureInProgress
        ? value
        : animation.status == AnimationStatus.reverse &&
              motion.reverseCurve != null
        ? 1 - motion.reverseCurve!.transform(1 - value)
        : motion.curve.transform(value);

    // A card that goes while a finger drags the page is still where it goes.
    final Rect? card = _lastCard = origin.rect ?? _lastCard;
    final RenderObject? area = navigator?.context.findRenderObject();
    if (card == null || area is! RenderBox) return child;

    final Rect from = card.shift(-area.localToGlobal(Offset.zero));
    final ShapeBorder shape = ShapeBorder.lerp(
      origin.shape,
      const RoundedRectangleBorder(),
      grown.clamp(0, 1),
    )!;

    return LayoutBuilder(
      builder: (context, constraints) {
        final Size page = constraints.biggest;
        final Rect now = Rect.lerp(from, Offset.zero & page, grown)!;
        final double scale = now.width / page.width;

        return Opacity(
          // The card's own face dissolves into the page's ground.
          opacity: const Interval(0, 0.2).transform(value),
          child: ClipPath(
            clipper: _CardClipper(now, shape),
            clipBehavior: value == 1 ? Clip.none : Clip.antiAlias,
            child: ColoredBox(
              color: _page.ground?.call(context) ?? const Color(0x00000000),
              child: Opacity(
                opacity: motion.contentCurve.transform(value),
                child: Transform(
                  transform: Matrix4.identity()
                    ..translateByDouble(now.left, now.top, 0, 1)
                    ..scaleByDouble(scale, scale, 1, 1),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CardClipper extends CustomClipper<Path> {
  const _CardClipper(this.card, this.shape);

  final Rect card;

  final ShapeBorder shape;

  @override
  Path getClip(Size size) => shape.getOuterPath(card);

  @override
  bool shouldReclip(_CardClipper oldClipper) =>
      oldClipper.card != card || oldClipper.shape != shape;
}

/// Android's back gesture over a grown page: it drags the route's animation,
/// and so the page towards its card.
class _PredictiveBack extends StatefulWidget {
  const _PredictiveBack({required this.route, required this.child});

  final PageRoute<Object?> route;

  final Widget child;

  @override
  State<_PredictiveBack> createState() => _PredictiveBackState();
}

class _PredictiveBackState extends State<_PredictiveBack>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent || !widget.route.popGestureEnabled) {
      return false;
    }

    widget.route.handleStartBackGesture(progress: 1 - backEvent.progress);

    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) => widget
      .route
      .handleUpdateBackGestureProgress(progress: 1 - backEvent.progress);

  @override
  void handleCommitBackGesture() => widget.route.handleCommitBackGesture();

  @override
  void handleCancelBackGesture() => widget.route.handleCancelBackGesture();

  @override
  Widget build(BuildContext context) => widget.child;
}
