import 'package:flutter/foundation.dart' show internal;
import 'package:flutter/services.dart';

import '../facades/lang.dart';

/// Manages page titles across routing, widgets, and facades.
///
/// Follows the singleton pattern used by [MagicRouter]. Computes the effective
/// title from a priority stack (override → route → app) and optionally appends
/// a shared suffix. Invokes an injectable callback on every change so tests can
/// capture updates without mocking [SystemChrome].
///
/// Priority (highest → lowest):
///   1. [setOverride] — set from `MagicTitle` widget or `setTitle` facade call
///   2. [setRouteTitle] — set from GoRouter route listener
///   3. [setAppTitle] — set from application bootstrap
class TitleManager {
  // ---------------------------------------------------------------------------
  // Singleton Pattern
  // ---------------------------------------------------------------------------

  TitleManager._({this._onTitleChanged});

  static TitleManager? _instance;

  /// Access the global [TitleManager] instance.
  static TitleManager get instance {
    _instance ??= TitleManager._();
    return _instance!;
  }

  /// Create or replace the instance with a custom callback (for testing).
  ///
  /// Calls [reset] first so all accumulated state is cleared before the new
  /// instance is installed.
  static void configure({
    void Function(String title, int? primaryColor)? onTitleChanged,
  }) {
    reset();
    _instance = TitleManager._(onTitleChanged: onTitleChanged);
  }

  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------

  String? _suffix;
  String? _appTitle;
  String? _routeTitle;
  String? _overrideTitle;
  Object? _overrideOwner;

  /// The glue inserted between a resolved title and the suffix.
  ///
  /// Defaults to `' - '` and is configurable via [setSeparator].
  String _separator = ' - ';

  /// The ARGB color sent with every title, or `null` until [setPrimaryColor].
  int? _primaryColor;

  /// Callback invoked whenever the effective title changes.
  ///
  /// Defaults to [SystemChrome.setApplicationSwitcherDescription] when not
  /// provided via [configure].
  final void Function(String title, int? primaryColor)? _onTitleChanged;

  // ---------------------------------------------------------------------------
  // Mutators
  // ---------------------------------------------------------------------------

  /// Set the global title suffix (e.g. the app name appended to page titles).
  ///
  /// Passing `null` removes the suffix. Triggers a title recomputation.
  TitleManager setSuffix(String? suffix) {
    _suffix = suffix;
    _applyTitle();
    return this;
  }

  /// Set the application-level title used as the final fallback.
  ///
  /// Triggers a title recomputation.
  TitleManager setAppTitle(String? appTitle) {
    _appTitle = appTitle;
    _applyTitle();
    return this;
  }

  /// Set the route-level title, typically sourced from a [RouteDefinition].
  ///
  /// Triggers a title recomputation.
  TitleManager setRouteTitle(String? routeTitle) {
    if (_routeTitle == routeTitle) return this;
    _routeTitle = routeTitle;
    _applyTitle();
    return this;
  }

  /// Set an explicit override title from `MagicTitle` or the `setTitle` facade.
  ///
  /// Passing `null` clears the override and falls back to route/app title.
  /// Triggers a title recomputation. [owner] is what the router keeps the title
  /// by; leave it out for a title set by hand, which names the page on top.
  TitleManager setOverride(String? overrideTitle, {Object? owner}) {
    _overrideTitle = overrideTitle;
    _overrideOwner = overrideTitle == null ? null : owner;
    _applyTitle();
    return this;
  }

  /// Set the separator placed between the title and the suffix.
  ///
  /// Only affects how the suffix is glued to a title (e.g. `' | '` yields
  /// `"Home | Site"`). Triggers a title recomputation.
  TitleManager setSeparator(String separator) {
    _separator = separator;
    _applyTitle();
    return this;
  }

  /// Set the color the OS shows behind this app in its task switcher.
  ///
  /// [MagicApplication] passes its theme's `primaryColor`, and the color is
  /// made opaque the way `MaterialApp` makes the one it gives its own `Title`,
  /// so once the app has built a page title keeps the recents card's color.
  /// Stored only: it rides the next title change rather than emitting one,
  /// because it is set while the app builds.
  TitleManager setPrimaryColor(Color? color) {
    _primaryColor = color?.withAlpha(0xFF).toARGB32();
    return this;
  }

  // ---------------------------------------------------------------------------
  // Accessors
  // ---------------------------------------------------------------------------

  /// The title [setOverride] installed, or null while the route's title shows.
  String? get overrideTitle => _overrideTitle;

  /// What the router keeps [overrideTitle] by, or null for one set by hand that
  /// it has not taken yet. Two titles may carry the same text.
  @internal
  Object? get overrideOwner => _overrideOwner;

  /// Returns the effective title **without** the suffix applied.
  ///
  /// Resolution order: override → routeTitle → appTitle. The chosen title is
  /// resolved through [trans] lazily at read time, so a stored translation key
  /// reflects the current locale. A plain literal (no matching key) passes
  /// through unchanged.
  String? get currentTitle {
    final title = _overrideTitle ?? _routeTitle ?? _appTitle;
    return title != null ? trans(title) : null;
  }

  /// Returns the computed title **with** the suffix applied.
  ///
  /// The resolved title is passed through [trans] lazily at read time (a plain
  /// literal passes through unchanged); the suffix stays literal and is never
  /// translated. When an override or route title is active and a NON-EMPTY
  /// suffix is present, the result is `"$title$_separator$suffix"`. A null or
  /// blank suffix (e.g. an unset `APP_NAME`) is treated as absent, so the title
  /// never trails a dangling separator (`"Home | "`) or an empty suffix. When
  /// the resolved title falls back to the application title, the suffix is
  /// omitted. When no title is available, an empty string is returned.
  String get effectiveTitle {
    final overrideTitle = _overrideTitle;
    if (overrideTitle != null) {
      final resolved = trans(overrideTitle);
      return _withSuffix(resolved);
    }

    final routeTitle = _routeTitle;
    if (routeTitle != null) {
      final resolved = trans(routeTitle);
      return _withSuffix(resolved);
    }

    final appTitle = _appTitle;
    return appTitle != null ? trans(appTitle) : '';
  }

  /// Glues the [_suffix] onto [title] with the [_separator], or returns [title]
  /// unchanged when the suffix is null or blank (so a missing app name never
  /// leaves a dangling `"$title$separator"`).
  String _withSuffix(String title) {
    final suffix = _suffix;
    if (suffix == null || suffix.trim().isEmpty) return title;
    return '$title$_separator$suffix';
  }

  // ---------------------------------------------------------------------------
  // Reset (Testing)
  // ---------------------------------------------------------------------------

  /// Reset all state and discard the singleton instance.
  ///
  /// Subsequent access to [instance] creates a fresh [TitleManager].
  static void reset() {
    _instance = null;
  }

  // ---------------------------------------------------------------------------
  // Internal
  // ---------------------------------------------------------------------------

  /// Re-push the current [effectiveTitle] through the change callback.
  ///
  /// Lets the foundation layer re-emit the title without a state change (e.g.
  /// on a locale switch, so translation keys re-resolve). [TitleManager] does
  /// not subscribe to locale changes itself; the caller triggers this.
  void reapply() => _applyTitle();

  /// Compute [effectiveTitle] and invoke [_onTitleChanged].
  ///
  /// Falls back to [SystemChrome.setApplicationSwitcherDescription] when no
  /// custom callback was provided via [configure].
  void _applyTitle() {
    final title = effectiveTitle;
    if (_onTitleChanged != null) {
      _onTitleChanged(title, _primaryColor);
    } else {
      // Never null: Android decodes this with `JSONObject.getInt`, which
      // throws on a null `primaryColor` and fails every title change with a
      // PlatformException. 0 is the engine's own "use the system default".
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(
          label: title,
          primaryColor: _primaryColor ?? 0,
        ),
      );
    }
  }
}
