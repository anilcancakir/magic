import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../concerns/validates_requests.dart';
import '../foundation/magic.dart';
import '../http/magic_controller.dart';
import '../http/rx_status.dart';
import '../validation/contracts/rule.dart';
import '../validation/form_validator.dart';
import 'defers_while_building.dart';

/// The Base View for Magic MVC.
///
/// Provides automatic controller injection - just like accessing
/// `$controller` in a Laravel Blade file.
///
/// ## Usage
///
/// ```dart
/// class UserView extends MagicView<UserController> {
///   const UserView({super.key});
///
///   @override
///   Widget build(BuildContext context) {
///     return Scaffold(
///       body: controller.renderState(
///         (user) => WText(user.name),
///         onError: (msg) => WText('Error: $msg'),
///       ),
///     );
///   }
/// }
/// ```
///
/// The controller is automatically resolved from the Magic container.
/// Make sure to register your controller before using the view:
///
/// ```dart
/// Magic.put(UserController());
/// ```
abstract class MagicView<T extends MagicController> extends StatelessWidget {
  const MagicView({super.key});

  /// Get the controller instance.
  ///
  /// This auto-injects the controller from Magic's container,
  /// similar to accessing `$controller` in Blade.
  T get controller => Magic.find<T>();
}

/// A stateful version of MagicView.
///
/// Use this when you need Flutter lifecycle methods (initState, dispose)
/// or local widget state (TextEditingController, etc).
///
/// The view automatically listens to controller changes and rebuilds.
abstract class MagicStatefulView<T extends MagicController>
    extends StatefulWidget {
  const MagicStatefulView({super.key});

  @override
  StatefulElement createElement() => _MagicStatefulElement(this);
}

/// Puts a [_RouteListener] under what the view builds.
///
/// A dependency on the route rebuilds the element that holds it, and the view
/// must not rebuild when it is covered. The listener holds it instead: it
/// rebuilds alone, and its child is the same widget as before.
class _MagicStatefulElement extends StatefulElement {
  _MagicStatefulElement(MagicStatefulView super.widget);

  @override
  Widget build() {
    final Widget built = super.build();
    final State<StatefulWidget> view = state;
    if (view is! MagicStatefulViewState) return built;

    return _RouteListener(onChanged: view._onRouteChanged, child: built);
  }
}

/// Reports the [ModalRoute] around it, and again whenever its state changes.
class _RouteListener extends StatefulWidget {
  /// Runs during a build, with null outside any route.
  final ValueChanged<ModalRoute<Object?>?> onChanged;

  final Widget child;

  const _RouteListener({required this.onChanged, required this.child});

  @override
  State<_RouteListener> createState() => _RouteListenerState();
}

class _RouteListenerState extends State<_RouteListener> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.onChanged(ModalRoute.of(context));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// State for MagicStatefulView.
///
/// Automatically binds to the controller and rebuilds when it changes.
/// This is the "Magic" - you don't need to manually call setState or
/// wrap widgets in AnimatedBuilder for controller changes.
///
/// ## Usage
///
/// ```dart
/// class LoginView extends MagicStatefulView<AuthController> {
///   const LoginView({super.key});
///
///   @override
///   State<LoginView> createState() => _LoginViewState();
/// }
///
/// class _LoginViewState extends MagicStatefulViewState<AuthController, LoginView> {
///   final _email = TextEditingController();
///
///   @override
///   void onClose() {
///     _email.dispose();
///   }
///
///   @override
///   Widget build(BuildContext context) {
///     return MagicForm(
///       controller: controller,
///       child: Column(
///         children: [
///           WFormInput(
///             controller: _email,
///             // Use rules() helper - controller is auto-injected
///             validator: rules([Required(), Email()], field: 'email'),
///           ),
///           if (controller.hasError('email'))
///             Text(controller.getError('email')!),
///           FilledButton(
///             onPressed: controller.isLoading ? null : _submit,
///             child: controller.isLoading
///                 ? CircularProgressIndicator()
///                 : Text('Submit'),
///           ),
///         ],
///       ),
///     );
///   }
/// }
/// ```
abstract class MagicStatefulViewState<
  T extends MagicController,
  V extends MagicStatefulView<T>
>
    extends State<V>
    with DefersWhileBuilding<V> {
  /// Cached controller instance.
  late final T _controller;

  /// Get the controller instance.
  T get controller => _controller;

  @override
  void initState() {
    super.initState();
    _controller = Magic.find<T>();
    // Auto-listen to controller changes (Laravel-like binding)
    _controller.addListener(_onControllerChanged);
    // Auto-clear validation errors when new view initializes (Laravel-like)
    _clearValidationErrors();
    // Run the controller's onInit lifecycle hook the first time it backs a
    // view (data bootstrap, table creation, initial load live here). Guarded by
    // `initialized` so a SimpleMagicController that already ran onInit in its
    // constructor is not initialized twice, and a singleton controller reused
    // across re-mounts runs onInit exactly once per lifetime.
    if (!_controller.initialized) {
      _controller.onInit();
    }
    onInit();
  }

  /// Clear error states if controller supports them.
  ///
  /// This prevents error states from one page showing on another page.
  /// Laravel does this automatically per-request; we do it per-view.
  ///
  /// Clears:
  /// - Validation errors (from [ValidatesRequests] mixin)
  /// - RxStatus error state (from [MagicStateMixin])
  ///
  /// Note: Clears are done silently (without notifyListeners) to avoid
  /// "setState called during build" errors during initState.
  void _clearValidationErrors() {
    // Check if controller implements HasValidationErrors (ValidatesRequests mixin)
    // Clear silently without triggering rebuild during initState
    if (_controller is ValidatesRequests) {
      (_controller as ValidatesRequests).validationErrors = {};
    }

    // Clear RxStatus error state if controller uses MagicStateMixin
    // Use notify: false to avoid setState during build
    if (_controller is MagicStateMixin) {
      final mixin = _controller as MagicStateMixin;
      if (mixin.isError) {
        mixin.setState(null, status: const RxStatus.empty(), notify: false);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A build always follows, and it reads the controller fresh.
    _rebuildPending = false;
    _listenToTickerMode();
  }

  @override
  void didUpdateWidget(covariant V oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A build always follows, and it reads the controller fresh.
    _rebuildPending = false;
  }

  @override
  void activate() {
    super.activate();
    // The element rebuilds on activation, and a move can land the view under
    // a different TickerMode.
    _rebuildPending = false;
    _listenToTickerMode();
  }

  @override
  void dispose() {
    onClose();
    // Remove listener to prevent memory leaks
    _controller.removeListener(_onControllerChanged);
    _tickerMode?.removeListener(_onTickerModeChanged);
    super.dispose();
  }

  /// The [TickerMode] values of this view's current location.
  ///
  /// Read through [TickerMode.getValuesNotifier] rather than
  /// [TickerMode.valuesOf] on purpose: the latter registers a dependency, and
  /// the view would then rebuild every time it is covered or uncovered even
  /// with nothing to show.
  ValueListenable<TickerModeData>? _tickerMode;

  /// Whether the controller notified while tickers were disabled and no build
  /// has read the controller since.
  bool _rebuildPending = false;

  void _listenToTickerMode() {
    final ValueListenable<TickerModeData> next = TickerMode.getValuesNotifier(
      context,
    );
    if (identical(next, _tickerMode)) return;

    _tickerMode?.removeListener(_onTickerModeChanged);
    next.addListener(_onTickerModeChanged);
    _tickerMode = next;
    _scheduleCoverCheck();
  }

  /// Called when controller notifies listeners.
  ///
  /// Rebuilds the view, unless its tickers are disabled. Flutter disables
  /// tickers for content it does not paint: a route under an opaque route
  /// ([Overlay]), an inactive go_router shell branch, an offstage
  /// [IndexedStack] child, a hero placeholder. A rebuild there produces frames
  /// nobody sees, so the notification is remembered instead and built once
  /// when the tickers come back. A view under a dialog, a bottom sheet or a
  /// popover keeps its tickers and rebuilds as before.
  ///
  /// The contract is the ticker mode, not visibility: an app that wraps a
  /// painted view in `TickerMode(enabled: false)` (to freeze its animations)
  /// also freezes its controller rebuilds until the tickers are re-enabled.
  ///
  /// A notification that arrives while the framework is building never calls
  /// `setState` there: the view rebuilds once, after the frame.
  void _onControllerChanged() {
    if (!mounted) return;

    if (_tickerMode?.value.enabled == false) {
      _rebuildPending = true;
      return;
    }
    if (deferWhileBuilding(_onControllerChanged)) return;

    setState(() {});
  }

  /// Builds the notifications deferred while tickers were disabled.
  void _onTickerModeChanged() {
    _scheduleCoverCheck();
    if (!_rebuildPending || !mounted || !_tickerMode!.value.enabled) return;

    _rebuildPending = false;
    setState(() {});
  }

  /// The route this view is in, null outside any.
  ModalRoute<Object?>? _route;

  /// What the view was last told: true after [onCovered], false before it and
  /// after [onUncovered].
  bool _covered = false;

  /// Whether a [_checkCover] already waits for the end of this frame.
  bool _coverCheckScheduled = false;

  /// The top route whose end schedules a [_checkCover], null when none does.
  Route<Object?>? _watchedTop;

  void _onRouteChanged(ModalRoute<Object?>? route) {
    _route = route;
    _scheduleCoverCheck();
  }

  /// Checks the cover once the frame is built.
  ///
  /// Both signals arrive during a build, where a hook could not call
  /// `setState`. Waiting also lets the two settle when one frame changes both.
  void _scheduleCoverCheck() {
    if (_coverCheckScheduled) return;

    _coverCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _coverCheckScheduled = false;
      if (mounted) _checkCover();
    });
  }

  /// Calls the hook that is due, if the view was covered or uncovered.
  void _checkCover() {
    // 1. A route on its way out is not current either, but nothing covers it:
    //    [onClose] follows.
    final ModalRoute<Object?>? route = _route;
    if (route != null && !route.isActive) return;

    // 2. Either signal covers the view, and both have to clear to uncover it.
    final bool covered =
        !_tickerMode!.value.enabled ||
        (route != null && !route.isCurrent && _isUnderOpaqueRoute(route));
    if (covered == _covered) return;

    // 3. Remember it first, so a hook that throws is not called again.
    _covered = covered;
    covered ? onCovered() : onUncovered();
  }

  /// Whether the top route of [route]'s navigator hides what is below it.
  bool _isUnderOpaqueRoute(ModalRoute<Object?> route) {
    // The navigator offers no getter for its top route. A predicate that
    // accepts the first route it is shown reads it and pops nothing.
    late final Route<Object?> top;
    route.navigator!.popUntil((Route<Object?> candidate) {
      top = candidate;

      return true;
    });
    _watchEnd(top);

    return switch (top) {
      TransitionRoute<Object?>(:final bool opaque) => opaque,
      _ => false,
    };
  }

  /// Checks the cover again when [top] closes.
  ///
  /// With a dialog between the view and [top], the view's route is not current
  /// before and after, so nothing else reports the change in time. A dialog
  /// that closes as it opens a page would cover the view only after the
  /// transition. A page swiped back over a dialog would never uncover it: the
  /// tickers return when the drag starts, while that page is still on top.
  void _watchEnd(Route<Object?> top) {
    // Every cancelled drag checks again under the same page, and a listener on
    // a future cannot be removed: one per route is enough.
    if (identical(top, _watchedTop)) return;

    _watchedTop = top;
    unawaited(
      top.popped.whenComplete(() {
        if (identical(top, _watchedTop)) _watchedTop = null;
        _scheduleCoverCheck();
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // Form Validation Helpers
  // ---------------------------------------------------------------------------

  /// Create a form validator with automatic controller injection.
  ///
  /// This is a convenience method that wraps [FormValidator.rules] and
  /// automatically passes the controller for server-side error checking.
  ///
  /// Use this inside [MagicForm] to get automatic server-side error display:
  ///
  /// ```dart
  /// MagicForm(
  ///   controller: controller,
  ///   child: WFormInput(
  ///     validator: rules([Required(), Email()], field: 'email'),
  ///   ),
  /// )
  /// ```
  ///
  /// When the API returns a 422 error and you call `setErrorsFromResponse()`,
  /// the form will automatically display the error under the corresponding field.
  ///
  /// [attribute] and [messages] are passed to [FormValidator.rules] as they
  /// are: the field's display name for `:attribute`, and per-rule message
  /// overrides.
  String? Function(R?) rules<R>(
    List<Rule> validationRules, {
    required String field,
    Map<String, dynamic>? extraData,
    String? attribute,
    Map<String, String>? messages,
  }) {
    return FormValidator.rules<R>(
      validationRules,
      field: field,
      extraData: extraData,
      controller: _controller,
      attribute: attribute,
      messages: messages,
    );
  }

  /// Called when view is initialized.
  ///
  /// Controller is available at this point.
  void onInit() {}

  /// Called when a page covers the view, which stays mounted beneath it.
  ///
  /// Release a live resource here (a microphone, a camera, a socket) and take
  /// it back in [onUncovered]. The two alternate, one call per change, and run
  /// after the frame is built, so `setState` and a controller notification are
  /// safe in both. Being covered does not rebuild the view.
  ///
  /// A page on the view's own navigator covers it in the frame of the push. A
  /// page on an outer navigator, or another shell branch, is known only from
  /// the tickers Flutter disables for what it no longer paints: an outer page
  /// covers the view once its transition has ended. So does a page pushed on
  /// the view's own navigator while a dialog is open.
  ///
  /// Only an opaque route covers. A dialog, a bottom sheet, a popup menu and a
  /// `PageRoute` with `opaque: false` leave the view painted, on any navigator,
  /// and call nothing.
  ///
  /// A view that is visible from its first frame gets no call. One that is
  /// built already covered (an offstage branch, the lower page of a deep link)
  /// gets this after its first frame, since [onInit] may have opened the
  /// resource. A painted view inside `TickerMode(enabled: false)` counts as
  /// covered. A view inside a `Hero` is covered when a push starts a flight
  /// from it. In any other flight Flutter removes the view and builds it again,
  /// so it gets [onClose] and then a new [onInit].
  ///
  /// The view's own page closing, or being replaced, is no cover: only
  /// [onClose] runs, once the transition has ended. When an outer page replaces
  /// a whole layout with no transition, this may run before [onClose].
  void onCovered() {}

  /// Called when the view shows again after [onCovered].
  ///
  /// It runs as the covering page starts to leave, not when its transition has
  /// ended. A back gesture on the view's own navigator counts at the release,
  /// so a cancelled drag calls nothing. On an outer navigator it counts from
  /// the start of the drag, and a cancelled one calls this and then [onCovered]
  /// again.
  ///
  /// A view disposed while covered gets [onClose] and never this.
  void onUncovered() {}

  /// Called when view is disposed.
  ///
  /// Use this to clean up resources like TextEditingController.
  void onClose() {}
}
