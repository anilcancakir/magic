import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:meta/meta.dart' show internal;
import 'package:wind_kit/wind_kit.dart';

import '../facades/gate.dart';
import '../facades/http.dart';
import '../perf/magic_perf_hooks.dart';
import '../ui/defers_while_building.dart';
import '../validation/exceptions/authorization_exception.dart';
import 'load_failure.dart';
import 'rx_status.dart';

/// The Base Controller for Magic MVC.
///
/// Extends [ChangeNotifier] and provides lifecycle methods similar to Laravel.
///
/// ## Usage
///
/// ```dart
/// class UserController extends MagicController with MagicStateMixin<User> {
///   @override
///   void onInit() {
///     super.onInit();
///     fetchUser();
///   }
///
///   Future<void> fetchUser() async {
///     setLoading();
///     final user = await api.getUser();
///     setSuccess(user);
///   }
/// }
/// ```
abstract class MagicController extends ChangeNotifier {
  /// Records the controller as one whose release [dispose] reports; a class
  /// that implements the interface never runs this.
  MagicController() {
    _extending[this] = true;
    assert(() {
      _releasedNotifiers[this] = false;
      return true;
    }());
  }

  bool _initialized = false;
  bool _disposed = false;

  /// Whether [dispose] has started, so a second call returns at once.
  bool _disposing = false;

  /// Set on a controller `Magic.put` replaced while something listened to it.
  bool _releaseWhenUnwatched = false;

  /// Whether the controller has been initialized.
  bool get initialized => _initialized;

  /// Whether the controller has been disposed.
  bool get isDisposed => _disposed;

  /// Called when the controller is first created.
  ///
  /// Override this to perform initialization logic (fetch data, etc).
  @mustCallSuper
  void onInit() {
    _initialized = true;
  }

  /// Called when the controller is about to be disposed.
  ///
  /// Override this to clean up resources (cancel streams, etc).
  @mustCallSuper
  void onClose() {
    _disposed = true;
  }

  /// Runs [onClose] if it has not run yet, then releases the notifier.
  ///
  /// Safe to call twice: `Magic.delete` disposes the controller it removes,
  /// and an owner that also disposes it must not trip the notifier's
  /// used-after-dispose assertion. The controller reads as closed and the
  /// notifier is released even when [onClose] throws (an override that fails
  /// before its `super.onClose()` included), and the error still propagates.
  @override
  void dispose() {
    if (_disposing) return;
    _disposing = true;

    try {
      if (!_disposed) {
        onClose();
      }
    } finally {
      _disposed = true;
      super.dispose();
      assert(() {
        _releasedNotifiers[this] = true;
        return true;
      }());
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);

    // Asked a microtask later: a removal from inside a notification is
    // counted only when it ends, and `dispose()` is not allowed within it.
    if (_releaseWhenUnwatched && !_disposing) {
      scheduleMicrotask(_releaseIfUnwatched);
    }
  }

  void _releaseIfUnwatched() {
    // The flag is off when the controller was registered again meanwhile.
    if (!_releaseWhenUnwatched || hasListeners) return;
    if (_disposing || magicControllerNotifierReleased(this)) return;

    dispose();
  }

  /// Refresh the UI by notifying listeners.
  ///
  /// The single seam every controller notification goes through, which is
  /// why [ValidatesRequests] routes its own notifications back here rather
  /// than calling `notifyListeners()` directly: a [ControllerNotified] built
  /// here is the only record a diagnostic has of a controller repainting.
  void refreshUI() {
    if (_disposed) return;

    if (MagicPerfHooks.sink != null) {
      MagicPerfHooks.emit(
        ControllerNotified(this, MagicPerfHooks.currentCause),
      );
    }
    notifyListeners();
  }

  /// Authorize an action against the current [Auth.user] via the [Gate].
  ///
  /// Mirrors Laravel's `$this->authorize('update', $model)` helper inside
  /// controllers. Delegates to `Gate.allows(ability, arguments)`; on denial
  /// it throws [AuthorizationException] so the caller can route to a 403
  /// view or surface a feedback toast.
  ///
  /// ```dart
  /// Future<Monitor?> update(String id, MonitorFormValues values) async {
  ///   final monitor = await Monitor.find(id);
  ///   authorize('update', monitor);
  ///   ...
  /// }
  /// ```
  void authorize(String ability, [Object? arguments]) {
    if (!Gate.allows(ability, arguments)) {
      throw AuthorizationException('This action is unauthorized: $ability');
    }
  }
}

/// State mixin for reactive data management.
///
/// Provides state, status, and the `renderState` method for
/// declarative UI based on status.
///
/// ## Usage
///
/// ```dart
/// class UserController extends MagicController with MagicStateMixin<User> {
///   @override
///   void onInit() {
///     super.onInit();
///     fetchUser();
///   }
///
///   Future<void> fetchUser() async {
///     setLoading();
///     try {
///       final user = await api.getUser();
///       setSuccess(user);
///     } catch (e) {
///       setError(e.toString());
///     }
///   }
/// }
/// ```
mixin MagicStateMixin<T> on MagicController {
  /// The current state data.
  T? _state;

  /// The current status.
  RxStatus _status = const RxStatus.empty();

  /// Get the current state.
  T? get rxState => _state;

  /// Get the current status.
  RxStatus get rxStatus => _status;

  /// Check if currently loading.
  bool get isLoading => _status.isLoading;

  /// Check if successfully loaded.
  bool get isSuccess => _status.isSuccess;

  /// Check if an error occurred.
  bool get isError => _status.isError;

  /// Check if empty (no data).
  bool get isEmpty => _status.isEmpty;

  /// Update state and/or status.
  ///
  /// This is the low-level method. Prefer using the helper methods:
  /// - [setLoading] - Set loading state
  /// - [setSuccess] - Set success with data
  /// - [setError] - Set error with message
  /// - [setEmpty] - Set empty state
  ///
  /// Set [notify] to `false` to update state without triggering a rebuild.
  /// This is useful when clearing state during initState to avoid
  /// "setState called during build" errors.
  void setState(T? newState, {RxStatus? status, bool notify = true}) {
    _state = newState;
    if (status != null) {
      _status = status;
    }
    if (!notify) return;

    if (MagicPerfHooks.sink == null) {
      refreshUI();
      return;
    }
    MagicPerfHooks.runWithCause(MagicNotifyCause.setState, refreshUI);
  }

  // ---------------------------------------------------------------------------
  // State Helpers (Laravel-style)
  // ---------------------------------------------------------------------------

  /// Set loading state.
  ///
  /// ```dart
  /// Future<void> fetchUser() async {
  ///   setLoading();
  ///   final user = await api.getUser();
  ///   setSuccess(user);
  /// }
  /// ```
  void setLoading() {
    setState(null, status: const RxStatus.loading());
  }

  /// Set success state with data.
  ///
  /// ```dart
  /// setSuccess(user);
  /// ```
  void setSuccess(T data) {
    setState(data, status: const RxStatus.success());
  }

  /// Set error state with message.
  ///
  /// ```dart
  /// setError('Failed to load user');
  /// ```
  void setError(String message) {
    setState(null, status: RxStatus.error(message));
  }

  /// Set empty state (no data).
  ///
  /// ```dart
  /// setEmpty();
  /// ```
  void setEmpty() {
    setState(null, status: const RxStatus.empty());
  }

  // ---------------------------------------------------------------------------
  // Fetch Helpers
  // ---------------------------------------------------------------------------

  /// Fetch a list of resources and auto-manage loading/success/error/empty states.
  ///
  /// ```dart
  /// await fetchList<User>('api/users', User.fromMap);
  /// ```
  Future<void> fetchList<E>(
    String url,
    E Function(Map<String, dynamic>) fromMap, {
    String dataKey = 'data',
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    setLoading();
    final response = await Http.get(url, query: query, headers: headers);

    if (response.failed) {
      setError(response.userMessage ?? loadFailedMessage());
      return;
    }

    final Object? payload = response.data;
    if (payload is! Map<String, dynamic>) {
      setEmpty();
      return;
    }

    final rawList = payload[dataKey];

    if (rawList is! List || rawList.isEmpty) {
      setEmpty();
      return;
    }

    final validElements = rawList.whereType<Map<String, dynamic>>();

    if (validElements.isEmpty) {
      setEmpty();
      return;
    }

    final items = validElements.map(fromMap).toList();

    setSuccess(items as T);
  }

  /// Fetch a single resource and auto-manage loading/success/error states.
  ///
  /// ```dart
  /// await fetchOne('api/users/1', User.fromMap);
  /// ```
  Future<void> fetchOne(
    String url,
    T Function(Map<String, dynamic>) fromMap, {
    String dataKey = 'data',
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    setLoading();
    final response = await Http.get(url, query: query, headers: headers);

    if (response.failed) {
      setError(response.userMessage ?? loadFailedMessage());
      return;
    }

    final Object? payload = response.data;
    if (payload is! Map<String, dynamic>) {
      setError('Invalid response format');
      return;
    }

    final data = payload[dataKey];

    if (data == null) {
      setError('Resource not found');
      return;
    }

    if (data is! Map<String, dynamic>) {
      setError('Invalid response: "$dataKey" must contain a JSON object');
      return;
    }

    setSuccess(fromMap(data));
  }

  /// Render UI based on current status.
  ///
  /// This is the "Magic" - declarative UI like Blade's @if directives.
  ///
  /// ```dart
  /// controller.renderState(
  ///   (user) => WText(user.name), // Success
  ///   onLoading: WText('Loading...'),
  ///   onError: (msg) => WText('Error: $msg'),
  ///   onEmpty: WText('No data'),
  /// )
  /// ```
  Widget renderState(
    Widget Function(T state) onSuccess, {
    Widget? onLoading,
    Widget Function(String message)? onError,
    Widget? onEmpty,
  }) {
    return BuildSafeListenableBuilder(
      listenable: this,
      builder: (context) {
        switch (_status.type) {
          case RxStatusType.loading:
            return onLoading ?? _defaultLoading();

          case RxStatusType.success:
            if (_state != null) {
              return onSuccess(_state as T);
            }
            return onEmpty ?? _defaultEmpty();

          case RxStatusType.error:
            if (onError != null) {
              return onError(_status.message ?? 'Unknown error');
            }
            return _defaultError(_status.message ?? 'Unknown error');

          case RxStatusType.empty:
            return onEmpty ?? _defaultEmpty();
        }
      },
    );
  }

  /// Default loading widget (Wind spinner).
  Widget _defaultLoading() {
    return Center(
      child: WDiv(
        className: 'flex flex-col items-center gap-4',
        children: [
          const SizedBox(
            width: 40,
            height: 40,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          WText('Loading...', className: 'text-gray-500 text-sm'),
        ],
      ),
    );
  }

  /// Default error widget.
  Widget _defaultError(String message) {
    return Center(
      child: WDiv(
        className: 'flex flex-col items-center gap-4 p-6',
        children: [
          WIcon(Icons.error_outline, className: 'text-red-500 text-4xl'),
          WText(message, className: 'text-red-500 text-center'),
        ],
      ),
    );
  }

  /// Default empty widget.
  Widget _defaultEmpty() {
    return Center(
      child: WDiv(
        className: 'flex flex-col items-center gap-4 p-6',
        children: [
          WIcon(Icons.inbox_outlined, className: 'text-gray-400 text-4xl'),
          WText('No data', className: 'text-gray-400'),
        ],
      ),
    );
  }
}

/// A simple controller without state mixin.
///
/// Use this for controllers that don't need reactive state.
abstract class SimpleMagicController extends MagicController {
  SimpleMagicController() {
    onInit();
  }
}

/// Whether [MagicController.dispose] released each controller's notifier:
/// `false` from construction, `true` once it has, and no entry for a class
/// that implements [MagicController] instead of extending it.
///
/// Kept outside the instance, so such a class is read without touching
/// private state it does not have (that read throws). Written only with
/// asserts on: `MagicTest` alone reads it, so a release or profile build has
/// no entries and does not pay for them.
final Expando<bool> _releasedNotifiers = Expando<bool>();

/// Whether [controller] extends [MagicController], so
/// [magicControllerNotifierReleased] can tell when its notifier is released.
///
/// A class that implements the interface has a dispose of its own, which
/// nothing records; `MagicTest` leaves it to the test, like a plain
/// [ChangeNotifier].
@internal
bool magicControllerTracksRelease(MagicController controller) =>
    _releasedNotifiers[controller] != null;

/// Whether [MagicController.dispose] has released [controller]'s notifier.
///
/// Unlike [MagicController.isDisposed], a manual [MagicController.onClose]
/// leaves it false. A top-level function rather than a getter, so the
/// controller's interface gains no member; `MagicTest` reads it to dispose
/// each registered controller exactly once, and the barrel hides it.
@internal
bool magicControllerNotifierReleased(MagicController controller) =>
    _releasedNotifiers[controller] ?? false;

/// Set by the [MagicController] constructor, in every build mode: only such an
/// instance has the private members [releaseReplacedMagicController] needs.
final Expando<bool> _extending = Expando<bool>();

/// Disposes [controller], which `Magic.put` replaced: at once when nothing
/// listens to it, else after its last listener leaves, so a mounted view never
/// holds a disposed controller.
///
/// A class that implements [MagicController] instead of extending it cannot be
/// asked about its listeners and is disposed at once, as `Magic.delete` does.
@internal
void releaseReplacedMagicController(MagicController controller) {
  if (_extending[controller] == null) {
    controller.dispose();
    return;
  }

  controller
    .._releaseWhenUnwatched = true
    .._releaseIfUnwatched();
}

/// Calls off a disposal [releaseReplacedMagicController] put off, for a
/// [controller] that was registered again.
@internal
void keepMagicController(MagicController controller) {
  if (_extending[controller] != null) controller._releaseWhenUnwatched = false;
}
