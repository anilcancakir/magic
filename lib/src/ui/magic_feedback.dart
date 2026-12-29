import 'dart:async';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:wind_kit/wind_kit.dart';

import '../foundation/magic.dart';
import '../routing/magic_router.dart';
import '../facades/config.dart';
import '../facades/log.dart';
import 'magic_view_registry.dart';
import 'touch_target.dart';

/// The Magic Feedback Engine.
///
/// Internal helper class that provides context-free UI feedback using
/// `MagicRouter.navigatorKey`. Uses Wind widgets for styling with
/// Config-driven customization.
class MagicFeedback {
  MagicFeedback._();

  /// The route of the loading overlay shown last, open or not.
  static Route<dynamic>? _loadingRoute;

  // ---------------------------------------------------------------------------
  // Context Access
  // ---------------------------------------------------------------------------

  static BuildContext? get _context {
    return MagicRouter.instance.navigatorKey.currentContext;
  }

  static bool get _isMounted => _context != null;

  // ---------------------------------------------------------------------------
  // Config Helpers
  // ---------------------------------------------------------------------------

  static String _getConfig(String key, String defaultValue) {
    return Config.get<String>(key, defaultValue) ?? defaultValue;
  }

  static int _getIntConfig(String key, int defaultValue) {
    return Config.get<int>(key, defaultValue) ?? defaultValue;
  }

  static bool _getBoolConfig(String key, bool defaultValue) {
    return Config.get<bool>(key, defaultValue) ?? defaultValue;
  }

  /// Resolves the `bg-*` colour of the barrier className under [key] against
  /// the navigator's [WindTheme], so a `dark:` peer follows the brightness.
  ///
  /// Returns null when the className sets no background colour. `showDialog`
  /// (which the dialog, confirm and loading overlays all use) then takes the
  /// ambient `DialogTheme` barrier colour, then the `ThemeData.dialogTheme`
  /// one, and only then `Colors.black54`.
  static Color? _barrierColor(BuildContext context, String key) {
    final String className = _getConfig(key, 'bg-black/50 dark:bg-black/70');

    return WindParser.parse(className, context).decoration?.color;
  }

  // ---------------------------------------------------------------------------
  // Snackbar
  // ---------------------------------------------------------------------------

  /// Show a snackbar notification.
  static void showSnackbar(
    // Renamed from snackbar
    String title,
    String message, {
    String type = 'info', // Added
    Duration? duration, // Modified
  }) {
    if (_context == null) {
      _warn('MagicFeedback: Cannot show snackbar - context not mounted');
      return;
    }

    final durationMs =
        duration?.inMilliseconds ?? // Modified duration calculation
        _getIntConfig('view.snackbar.duration', 4000);
    final styleClass = _getConfig(
      'view.snackbar.style.$type',
      'bg-gray-900 text-white', // Modified default value
    );

    Widget snackbarContent;

    if (MagicViewRegistry.instance.hasSnackbarBuilder) {
      snackbarContent = MagicViewRegistry.instance.buildSnackbar(
        title,
        message,
        type,
      );
    } else {
      snackbarContent = _announced(
        WDiv(
          className: '$styleClass flex flex-col px-4 py-3 rounded-lg shadow-lg',
          children: [
            WText(title, className: 'font-bold text-sm'),
            if (message.isNotEmpty)
              WText(message, className: 'text-sm mt-1 opacity-90'),
          ],
        ),
      );
    }

    _showOverlayToast(
      snackbarContent,
      durationMs,
      atTop: _getConfig('view.snackbar.position', 'bottom') == 'top',
    );
  }

  /// Show a success snackbar.
  static void success(String title, String message) {
    showSnackbar(title, message, type: 'success');
  }

  /// Show an error snackbar.
  static void error(String title, String message) {
    showSnackbar(title, message, type: 'error');
  }

  /// Show an info snackbar.
  static void info(String title, String message) {
    showSnackbar(title, message, type: 'info');
  }

  /// Show a warning snackbar.
  static void warning(String title, String message) {
    showSnackbar(title, message, type: 'warning');
  }

  // ---------------------------------------------------------------------------
  // Dialog
  // ---------------------------------------------------------------------------

  /// Show a custom dialog.
  ///
  /// [barrierDismissible] falls back to `view.dialog.barrier_dismissible`
  /// when null; the barrier takes its colour from `view.dialog.barrier_color`.
  static Future<T?> showCustomDialog<T>(
    Widget content, {
    bool? barrierDismissible,
  }) {
    if (_context == null) {
      _warn('MagicFeedback: Cannot show dialog - context not mounted');
      return Future.value(null);
    }

    final dismissible =
        barrierDismissible ??
        _getBoolConfig('view.dialog.barrier_dismissible', true);
    final containerClass = _getConfig(
      'view.dialog.class',
      'bg-white dark:bg-gray-900 rounded-xl p-6 shadow-2xl max-w-lg',
    );

    return showDialog<T>(
      context: _context!,
      barrierDismissible: dismissible,
      barrierColor: _barrierColor(_context!, 'view.dialog.barrier_color'),
      builder: (context) {
        Widget dialogContent;

        if (MagicViewRegistry.instance.hasDialogBuilder) {
          dialogContent = MagicViewRegistry.instance.buildDialog(
            context,
            content,
          );
        } else {
          dialogContent = Center(
            child: Material(
              color: Colors.transparent,
              child: WDiv(className: containerClass, child: content),
            ),
          );
        }

        return dialogContent;
      },
    );
  }

  /// Close the currently open dialog, completing its future with [result].
  ///
  /// A loading overlay in front goes first, so a form that saves under one
  /// closes. With no dialog beneath the overlay the page stays.
  ///
  /// ```dart
  /// MagicFeedback.closeDialog();
  /// MagicFeedback.closeDialog('x'); // showCustomDialog<String> yields 'x'
  /// ```
  static void closeDialog<T>([T? result]) {
    if (!_isMounted) return;
    final NavigatorState navigator = Navigator.of(
      _context!,
      rootNavigator: true,
    );

    if (isLoadingInFront) {
      closeLoading();
      // A page of the router, or one pushed through the Navigator itself. A
      // full-screen dialog and a Cupertino sheet are a PageRoute too, and close.
      final Route<dynamic>? front = _frontOf(navigator);
      final bool isPage =
          front?.settings is Page ||
          (front is PageRoute && front.opaque && !front.fullscreenDialog);
      if (isPage) return;
    }
    navigator.pop<T>(result);
  }

  /// The route in front in [navigator], leaving out those being closed.
  static Route<dynamic>? _frontOf(NavigatorState navigator) {
    Route<dynamic>? front;
    navigator.popUntil((route) {
      front = route;

      return true;
    });

    return front;
  }

  /// Show a confirmation dialog.
  ///
  /// Its route is named by [title] for a screen reader to announce, except on
  /// iOS, where the focus moves to the title; a builder registered on
  /// [MagicViewRegistry] names its own dialog.
  ///
  /// On Android the two buttons take a touch within 48 by 48 around them.
  static Future<bool> confirm({
    required String title,
    required String message,
    String confirmText = 'Confirm',
    String cancelText = 'Cancel',
    bool isDangerous = false,
  }) async {
    if (!_isMounted) return false;

    final containerClass = _getConfig(
      'view.confirm.container_class',
      'bg-white dark:bg-gray-900 rounded-xl p-6 shadow-2xl w-80',
    );
    final titleClass = _getConfig(
      'view.confirm.title_class',
      'text-lg font-bold text-gray-900 dark:text-gray-100',
    );
    final messageClass = _getConfig(
      'view.confirm.message_class',
      'text-gray-600 dark:text-gray-400 mt-2',
    );
    final actionsClass = _getConfig(
      'view.confirm.actions_class',
      'flex flex-row justify-end gap-2 mt-6 w-full',
    );
    final cancelBtnClass = _getConfig(
      'view.confirm.button_cancel_class',
      'px-4 py-2 text-gray-600 dark:text-gray-400',
    );
    final confirmBtnClass = isDangerous
        ? _getConfig(
            'view.confirm.button_danger_class',
            'px-4 py-2 bg-red-500 text-white rounded-lg',
          )
        : _getConfig(
            'view.confirm.button_confirm_class',
            'px-4 py-2 bg-blue-500 text-white rounded-lg',
          );
    final confirmTextClass = isDangerous
        ? _getConfig('view.confirm.button_danger_text_class', 'text-white')
        : _getConfig('view.confirm.button_confirm_text_class', 'text-white');

    final result = await showDialog<bool>(
      context: _context!,
      barrierDismissible: _getBoolConfig(
        'view.dialog.barrier_dismissible',
        true,
      ),
      barrierColor: _barrierColor(_context!, 'view.dialog.barrier_color'),
      builder: (context) {
        if (MagicViewRegistry.instance.hasConfirmBuilder) {
          return MagicViewRegistry.instance.buildConfirm(
            context,
            title,
            message,
            confirmText,
            cancelText,
            isDangerous,
            (result) => Navigator.of(context).pop(result),
          );
        }

        // Names the route by its title, so a screen reader has a name to
        // announce. Not on iOS, where the focus lands on the title right after
        // and VoiceOver would read it twice (`AlertDialog` does the same).
        return Center(
          child: TouchTargetScope(
            child: Semantics(
              role: SemanticsRole.alertDialog,
              scopesRoute: true,
              namesRoute: defaultTargetPlatform != TargetPlatform.iOS,
              explicitChildNodes: true,
              label: title,
              child: Material(
                color: Colors.transparent,
                child: WDiv(
                  className: containerClass,
                  children: [
                    WText(title, className: titleClass),
                    WText(message, className: messageClass),
                    WDiv(
                      className: actionsClass,
                      children: [
                        TouchTarget(
                          child: WAnchor(
                            onTap: () => Navigator.of(context).pop(false),
                            child: WDiv(
                              className: cancelBtnClass,
                              child: WText(cancelText),
                            ),
                          ),
                        ),
                        TouchTarget(
                          child: WAnchor(
                            onTap: () => Navigator.of(context).pop(true),
                            child: WDiv(
                              className: confirmBtnClass,
                              child: WText(
                                confirmText,
                                className: confirmTextClass,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    return result ?? false;
  }

  // ---------------------------------------------------------------------------
  // Loading
  // ---------------------------------------------------------------------------

  /// Show a loading dialog.
  static void showLoading({String? message}) {
    if (_context == null) {
      _warn('MagicFeedback: Cannot show loading - context not mounted');
      return;
    }

    if (isLoading) {
      Log.info('MagicFeedback: Loading dialog already open');
      return;
    }

    final containerClass = _getConfig(
      'view.loading.container_class',
      'bg-white dark:bg-gray-900 rounded-xl p-6 shadow-2xl',
    );
    final spinnerClass = _getConfig(
      'view.loading.spinner_class',
      'text-blue-500',
    );
    final textClass = _getConfig(
      'view.loading.text_class',
      'text-gray-600 dark:text-gray-400 text-sm mt-4',
    );

    showDialog(
      context: _context!,
      barrierDismissible: false,
      barrierColor: _barrierColor(_context!, 'view.loading.barrier_class'),
      builder: (context) {
        if (MagicViewRegistry.instance.hasLoadingBuilder) {
          return MagicViewRegistry.instance.buildLoading(context, message);
        }

        return PopScope(
          canPop: false,
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: WDiv(
                className: '$containerClass flex flex-col items-center',
                children: [
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        _parseWindColor(spinnerClass),
                      ),
                    ),
                  ),
                  if (message != null) WText(message, className: textClass),
                ],
              ),
            ),
          ),
        );
      },
    );

    // The overlay is in front now, and showDialog() does not give its route.
    _loadingRoute = _frontOf(Navigator.of(_context!, rootNavigator: true));
  }

  /// Close the loading dialog, and nothing else: a dialog or page opened over
  /// it stays, and so does the page beneath when the overlay is gone already.
  static void closeLoading() {
    final Route<dynamic>? route = _loadingRoute;
    _loadingRoute = null;
    if (route == null || !route.isActive) return;

    if (route.isCurrent) {
      route.navigator!.pop();
    } else {
      route.navigator!.removeRoute(route);
    }
  }

  /// Check if loading is shown.
  static bool get isLoading => _loadingRoute?.isActive ?? false;

  /// Whether the loading dialog is shown with nothing opened over it.
  static bool get isLoadingInFront => _loadingRoute?.isCurrent ?? false;

  // ---------------------------------------------------------------------------
  // Toast
  // ---------------------------------------------------------------------------

  /// Show a toast message.
  static void toast(String message, {Duration? duration}) {
    if (!_isMounted) return;

    final durationMs =
        duration?.inMilliseconds ?? _getIntConfig('view.toast.duration', 2000);
    final toastClass = _getConfig(
      'view.toast.class',
      'bg-gray-800 dark:bg-gray-700 text-white px-6 py-3 rounded-full '
          'shadow-lg',
    );

    Widget toastContent;

    if (MagicViewRegistry.instance.hasToastBuilder) {
      toastContent = MagicViewRegistry.instance.buildToast(message);
    } else {
      toastContent = _announced(
        WDiv(
          className: toastClass,
          child: WText(message, className: 'text-sm text-center'),
        ),
      );
    }

    _showOverlayToast(toastContent, durationMs);
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// [content] as a live region: it takes no focus and goes by itself, so a
  /// screen reader would otherwise never speak it.
  static Widget _announced(Widget content) =>
      Semantics(container: true, liveRegion: true, child: content);

  /// The currently visible toast overlay entry and its auto-dismiss timer.
  ///
  /// Only one toast is shown at a time: a new toast replaces the current one
  /// (mirroring the old `hideCurrentSnackBar()` behaviour).
  static OverlayEntry? _activeToast;
  static Timer? _toastTimer;

  /// Renders [content] as a transient overlay toast for [durationMs], pinned
  /// to the bottom edge (above an open keyboard), or to the top edge when
  /// [atTop] is set (the snackbar reads it from `view.snackbar.position`).
  ///
  /// Delivery is via the router's [Navigator] overlay, NOT
  /// `ScaffoldMessenger.showSnackBar`: the whole magic UI layer is Wind-based
  /// (WDiv/WText) and registers no Material [Scaffold], so the ScaffoldMessenger
  /// path threw `_scaffolds.isNotEmpty` and every toast/error affordance was
  /// either invisible or crashed the caller (the AI-analyze step spun forever
  /// on a failed probe because its error toast threw before the flow could
  /// reset). The Navigator always builds an [Overlay], so a toast shows without
  /// a Scaffold. It is read from `navigatorKey.currentState.overlay` rather than
  /// `Overlay.maybeOf(navigatorContext)`, because that context sits ABOVE the
  /// Navigator's overlay (an ancestor lookup finds nothing). Degrades to a
  /// logged warning when no overlay is available (never throws into the
  /// caller). The toast is non-interactive ([IgnorePointer]) so it never blocks
  /// the UI beneath it.
  static void _showOverlayToast(
    Widget content,
    int durationMs, {
    bool atTop = false,
  }) {
    final OverlayState? overlay =
        MagicRouter.instance.navigatorKey.currentState?.overlay;
    if (overlay == null) {
      _warn('MagicFeedback: no Overlay available - toast skipped');
      return;
    }

    _dismissToast();

    final OverlayEntry entry = OverlayEntry(
      builder: (context) => Positioned(
        left: 0,
        right: 0,
        top: atTop ? 0 : null,
        bottom: atTop ? null : MediaQuery.viewInsetsOf(context).bottom,
        // The place above took the keyboard into account; content that pads
        // itself by it would be lifted twice.
        child: MediaQuery.removeViewInsets(
          context: context,
          removeBottom: !atTop,
          child: SafeArea(
            minimum: atTop
                ? const EdgeInsets.only(top: 24)
                : const EdgeInsets.only(bottom: 24),
            child: IgnorePointer(
              child: Align(
                alignment: atTop ? Alignment.topCenter : Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 180),
                      builder: (_, value, child) =>
                          Opacity(opacity: value, child: child),
                      // A transparent Material gives the overlay subtree a real
                      // DefaultTextStyle. Without it the toast text inherits the
                      // root fallback style (the yellow double-underline debug
                      // decoration), since the Navigator's Overlay sits above the
                      // route's Material. Matches the snackbar/dialog/loading
                      // builders, which already wrap their content in a Material.
                      child: Material(
                        type: MaterialType.transparency,
                        child: content,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    overlay.insert(entry);
    _activeToast = entry;
    _toastTimer = Timer(Duration(milliseconds: durationMs), _dismissToast);
  }

  /// Removes and disposes the active toast overlay entry and cancels its timer,
  /// if any.
  ///
  /// Never asks [OverlayEntry.mounted]: that is false until the entry is first
  /// built, and skipping such a one left it on the screen for good (two toasts
  /// in one frame, or a window that draws no frames until the time is up).
  /// `remove()` itself does nothing once the overlay is gone, and runs once
  /// per entry because [_activeToast] is cleared first.
  static void _dismissToast() {
    _toastTimer?.cancel();
    _toastTimer = null;
    final OverlayEntry? entry = _activeToast;
    _activeToast = null;
    if (entry != null) {
      entry.remove();
      entry.dispose();
    }
  }

  /// Logs a degradation warning through [Log] when the `log` service is bound,
  /// falling back to [debugPrint] otherwise.
  ///
  /// Feedback can be triggered before `Magic.init` binds the logging service
  /// (early startup, or a test that never registers it) or during teardown;
  /// calling [Log.warning] then throws a "Service [log] is not registered"
  /// error into the caller. Guarding on [Magic.bound] keeps the degrade path
  /// from turning a missing snackbar into a crash, without silently dropping
  /// the diagnostic.
  static void _warn(String message) {
    if (Magic.bound('log')) {
      Log.warning(message);
    } else {
      debugPrint(message);
    }
  }

  /// Parse Wind color class to Flutter Color.
  static Color _parseWindColor(String className) {
    if (className.contains('blue')) return const Color(0xFF3B82F6);
    if (className.contains('green')) return const Color(0xFF22C55E);
    if (className.contains('red')) return const Color(0xFFEF4444);
    if (className.contains('amber')) return const Color(0xFFF59E0B);
    if (className.contains('gray')) return const Color(0xFF6B7280);
    return const Color(0xFF3B82F6);
  }
}
