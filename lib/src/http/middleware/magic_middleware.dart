/// The Base Middleware for Magic.
///
/// Middleware intercepts navigation and can allow, block, or redirect.
/// This mimics Laravel's `$next($request)` pattern.
///
/// ## Redirect-style guards
///
/// Override [redirectTarget] so the redirect resolves BEFORE the route builds.
/// The destination view then mounts exactly once.
///
/// ```dart
/// class EnsureAuthenticated extends MagicMiddleware {
///   @override
///   String? redirectTarget(String location) {
///     if (!Auth.check() && location != '/login') return '/login';
///     return null;
///   }
/// }
/// ```
///
/// A guard that needs the query string overrides [redirectTargetFor], which
/// receives the full navigated URI as well.
///
/// ## Blocking / async guards
///
/// Override [handle] for async, non-redirecting concerns. Call `next()` to
/// allow navigation; skip it to block.
///
/// ```dart
/// class LogNavigation extends MagicMiddleware {
///   @override
///   Future<void> handle(void Function() next) async {
///     Log.info('navigating');
///     next();
///   }
/// }
/// ```
///
/// Register in Kernel:
/// ```dart
/// Kernel.register('auth', () => EnsureAuthenticated());
/// ```
///
/// Use in routes:
/// ```dart
/// MagicRoute.page('/dashboard', () => controller.index())
///     .middleware(['auth']);
/// ```
abstract class MagicMiddleware {
  /// Resolve a redirect target for [location] BEFORE the route builds.
  ///
  /// This is the redirect-guard hook. Return a path to redirect to, or `null`
  /// to allow the navigation. It is evaluated synchronously inside the router's
  /// `redirect` callback, so a redirect-style guard resolves before any page
  /// is built and the destination view mounts exactly once. Prefer this over
  /// an imperative `MagicRoute.to()` inside [handle]: redirecting from [handle]
  /// runs post-mount and remounts the destination.
  ///
  /// Always return `null` when [location] already equals the target, otherwise
  /// the redirect loops.
  ///
  /// ```dart
  /// class EnsureAuthenticated extends MagicMiddleware {
  ///   @override
  ///   String? redirectTarget(String location) {
  ///     if (!Auth.check() && location != '/login') return '/login';
  ///     return null;
  ///   }
  /// }
  /// ```
  ///
  /// The default returns `null` (no redirect), so non-redirecting middleware
  /// only need to implement [handle].
  String? redirectTarget(String location) => null;

  /// Resolve a redirect target from the full [uri] of the navigation.
  ///
  /// The router calls this, not [redirectTarget], for every guard. [uri] is
  /// the whole navigated URI, path and query (`/approve?code=ABC`); [location]
  /// is the matched location [redirectTarget] receives (`/approve`). The
  /// default returns `redirectTarget(location)`, so a guard that needs only
  /// the path keeps overriding [redirectTarget].
  ///
  /// Override this when the decision or a side effect needs the query, such
  /// as an auth guard that must send the reader back to the exact link after
  /// login. The loop rule is the same: return `null` on the target itself.
  ///
  /// Compare `uri.path` or [location], not `uri.pathSegments`: that throws a
  /// [FormatException] on a path with an escape that is not UTF-8
  /// (`/items/%FF`), which reaches a guard on its way to the not-found page.
  /// Such a guard is logged and asked once more, with a [uri] whose path reads
  /// as the text of the escape (`/items/%25FF`).
  ///
  /// ```dart
  /// class EnsureAuthenticated extends MagicMiddleware {
  ///   @override
  ///   String? redirectTargetFor(Uri uri, String location) {
  ///     if (Auth.check() || uri.path == '/login') return null;
  ///     MagicRouter.instance.setIntendedUrl(uri.toString());
  ///     return '/login';
  ///   }
  /// }
  /// ```
  String? redirectTargetFor(Uri uri, String location) =>
      redirectTarget(location);

  /// Handle the navigation request.
  ///
  /// Call [next] to allow navigation to proceed.
  /// If [next] is NOT called, navigation stops.
  ///
  /// Use this for async, non-redirecting concerns (logging, feature gating
  /// that shows a blocked state). For redirect-style guards, override
  /// [redirectTarget] instead so the redirect resolves pre-build.
  ///
  /// The default allows navigation, so a redirect-only guard can override
  /// just [redirectTarget] and leave this alone.
  ///
  /// ```dart
  /// @override
  /// Future<void> handle(void Function() next) async {
  ///   if (canProceed) {
  ///     next();
  ///   }
  /// }
  /// ```
  Future<void> handle(void Function() next) async => next();
}

/// A simple middleware that always allows navigation.
///
/// Useful as a base or for testing.
class AllowAllMiddleware extends MagicMiddleware {
  @override
  Future<void> handle(void Function() next) async {
    next();
  }
}
