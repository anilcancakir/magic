import 'dart:math' show max;

import 'package:dio/dio.dart' show FormData;

import '../network/magic_response.dart';
import '../network/contracts/keeps_credential.dart';
import '../network/contracts/magic_network_interceptor.dart';
import '../facades/auth.dart';
import '../facades/config.dart';
import '../facades/http.dart';
import '../facades/log.dart';
import 'guards/base_guard.dart';
import 'guards/token_refresh_outcome.dart';

/// Auth Interceptor.
///
/// - Attaches auth headers to requests
/// - Handles 401 responses with automatic token refresh
class AuthInterceptor extends MagicNetworkInterceptor
    implements KeepsCredential {
  bool _isRefreshing = false;

  /// The highest [MagicRequest.id] handed to [onRequest].
  int _lastRequestId = 0;

  /// The value of [_lastRequestId] when the last refresh that decided nothing
  /// ended. The refresh was made for every request up to it: refused later, one
  /// of them starts no other, or each request of a page would ask a server that
  /// is down again. A request sent after it does.
  int _undecidedThrough = 0;

  /// The credential a retry was sent with, which [onRequest] leaves in place.
  ///
  /// Dio runs the retry's interceptor chain on a later turn, and a sign-in
  /// landing in that turn would otherwise have [onRequest] send this session's
  /// request under the new session's token. One at a time: [_isRefreshing]
  /// serialises the refreshes that set it.
  String? _pinnedCredential;

  /// The header carrying the token, as `auth.token.header` names it.
  String get _header {
    final authConfig = Config.get<Map<String, dynamic>>('auth', {});
    final tokenConfig = authConfig?['token'] as Map<String, dynamic>?;

    return tokenConfig?['header'] as String? ?? 'Authorization';
  }

  /// The scheme written before the token, as `auth.token.prefix` names it.
  String get _prefix {
    final authConfig = Config.get<Map<String, dynamic>>('auth', {});
    final tokenConfig = authConfig?['token'] as Map<String, dynamic>?;

    return tokenConfig?['prefix'] as String? ?? 'Bearer';
  }

  /// Tells a replaced session from a rotated token by the guard's session, so
  /// a token refreshed after the call still reaches the request.
  @override
  String? Function()? noteCredential() {
    final BaseGuard guard;
    try {
      final current = Auth.guard();
      if (current is! BaseGuard) return null;

      guard = current;
    } catch (_) {
      // [onRequest] meets the same error inside the driver's chain, which
      // answers it as a failed request. Thrown here, it would reach the caller.
      return null;
    }

    final credential = _currentCredential;
    if (credential == null) return null;

    final epoch = guard.sessionEpoch;

    return () => guard.sessionEpoch == epoch ? null : credential;
  }

  /// Attach the guard's token, or the credential the request was made with
  /// when its session was replaced on the way here. After a sign-out the guard
  /// holds no token, and neither is attached. A request sent through
  /// `Http.withoutSession` passes as the caller made it.
  @override
  dynamic onRequest(MagicRequest request) {
    if (request.withoutSession) return request;

    _lastRequestId = max(_lastRequestId, request.id ?? 0);

    final guard = Auth.guard();
    final pinned = _pinnedCredential;

    if (pinned != null && _presentedCredential(request) == pinned) {
      return request;
    }

    if (guard is BaseGuard) {
      final token = guard.cachedToken;
      if (token != null && token.isNotEmpty) {
        request.headers[_header] = request.keptCredential ?? '$_prefix $token';
      }
    }

    return request;
  }

  @override
  dynamic onResponse(MagicResponse response) => response;

  /// Judge a 401 on the credential the refused request actually presented.
  ///
  /// A 401 only speaks about the guard's token when the request carried it.
  /// A request dispatched BEFORE a sign-in completed goes out with no auth
  /// header at all, and its refusal arrives after the session exists: read as
  /// a rejection, it ends a session the server never saw. Measured in a
  /// browser against a consumer app, where an unauthenticated call made during
  /// bootstrap logged out the guest session that had just been opened.
  ///
  /// A request that carried an OLDER token is the same race with a credential
  /// in it, so against a [BaseGuard] the presented value has to be the one
  /// [onRequest] would write now. Such a request is handed back refused and
  /// NOT replayed with the newer token: from here a rotation and a different
  /// account signing in look identical, and a replay would answer a screen
  /// still rendering one account with another account's data. The caller that
  /// asked is the one that knows whether its question still stands. A guard
  /// that keeps no token of its own can only be judged on whether one was
  /// presented at all.
  ///
  /// A request sent through `Http.withoutSession` is handed back whatever it
  /// presented: an auth header on it is the caller's own, even one that equals
  /// the guard's token, and its refusal is the caller's to read.
  ///
  /// The rule is that of [BaseGuard]: only the server may end a session, and
  /// only about a credential it was actually shown. A refresh the server
  /// refused (a 4xx) therefore signs out, while one that got no answer, a 5xx,
  /// a 408, a 429 or an answer without a token leaves the session as it is. The
  /// caller gets its 401, and the next request to be refused refreshes again.
  @override
  dynamic onError(MagicError error) async {
    if (!error.isUnauthorized) return error;

    final request = error.request;
    if (request == null || request.withoutSession) return error;
    if (_presentedCredential(request) == null) return error;

    if (Auth.guard() is BaseGuard &&
        _presentedCredential(request) != _currentCredential) {
      return error;
    }

    return _refreshOrLogout(error, request);
  }

  /// Run the refresh-or-logout ladder for a 401 on the current credential.
  ///
  /// Against a [BaseGuard], the session the request was refused under is
  /// captured before the refresh starts. When a sign-in, a sign-out or a
  /// restore of another token replaced it by the time the refresh returns,
  /// the refusal is handed back as it is: neither a logout (it would end the
  /// new session) nor a retry (it would send this request with the new
  /// session's token). A retry answered after such a change is handed back
  /// refused too, since it may have gone out under the new session's token.
  ///
  /// A refused refresh signs out, unless the guard found a token another tab
  /// had stored for the session: nobody has refused that one yet, so the retry
  /// decides. After an undecided one that token is retried as well, but neither
  /// refusal signs out. A guard that does not extend [BaseGuard] cannot say
  /// why it failed, so its false is a refusal.
  ///
  /// The 401 of a request made inside a running refresh is that refresh's to
  /// read, also when it has opened another session meanwhile.
  Future<dynamic> _refreshOrLogout(
    MagicError error,
    MagicRequest request,
  ) async {
    final guard = Auth.guard();
    if (_isRefreshing || (guard is BaseGuard && guard.isInsideRefresh)) {
      return error;
    }

    final id = request.id;
    if (id != null && id <= _undecidedThrough) return error;

    _isRefreshing = true;

    try {
      final epoch = guard is BaseGuard ? guard.sessionEpoch : null;
      bool sameSession() => guard is! BaseGuard || guard.sessionEpoch == epoch;

      final TokenRefreshOutcome outcome;
      try {
        if (guard is BaseGuard) {
          outcome = await guard.refreshOutcome();
        } else {
          outcome = await guard.refreshToken()
              ? TokenRefreshOutcome.refreshed
              : TokenRefreshOutcome.refused;
        }
      } catch (_) {
        // Undecided too, so the requests sent before it start no other.
        if (sameSession()) _undecidedThrough = _lastRequestId;
        rethrow;
      }
      final refused = outcome == TokenRefreshOutcome.refused;

      if (!sameSession()) {
        Log.debug('Auth: session changed during the refresh; not retrying');

        return error;
      }

      if (outcome == TokenRefreshOutcome.undecided) {
        _undecidedThrough = _lastRequestId;
      }

      final current = guard is BaseGuard ? _currentCredential : null;
      final untried =
          current != null && current != _presentedCredential(request);

      if (refused && !untried) {
        Log.warning('Auth: Token refresh refused, logging out');
        await Auth.logout();

        return error;
      }

      final hasTokenToTry = untried || outcome == TokenRefreshOutcome.refreshed;
      if (current == null || !hasTokenToTry) return error;

      Log.info('Auth: Retrying the request with the token held now');

      _pinnedCredential = current;
      final retried = await _retryRequest(_withCredential(request, current));
      if (!sameSession()) return error;

      if (refused && (retried?.unauthorized ?? false)) {
        Log.warning('Auth: Token refresh refused, logging out');
        await Auth.logout();
      }

      return retried ?? error;
    } catch (e) {
      Log.error('Auth: Error during token refresh: $e');

      return error;
    } finally {
      _pinnedCredential = null;
      _isRefreshing = false;
    }
  }

  /// The credential [request] presented, or null when it carried none.
  ///
  /// The lookup ignores case because header names do, and because Dio keeps
  /// the casing of a key's first insertion: a caller that passed
  /// `authorization` still owns that key after [onRequest] writes into it.
  String? _presentedCredential(MagicRequest? request) {
    if (request == null) return null;

    final header = _header.toLowerCase();
    final presented = request.headers.entries
        .where((entry) => entry.key.toLowerCase() == header)
        .map((entry) => entry.value?.toString() ?? '')
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');

    return presented.isEmpty ? null : presented;
  }

  /// The credential [onRequest] would attach now, or null when the guard
  /// holds no token. Only meaningful against a [BaseGuard].
  String? get _currentCredential {
    final token = (Auth.guard() as BaseGuard).cachedToken;

    return token == null || token.isEmpty ? null : '$_prefix $token';
  }

  /// A copy of [request] carrying [credential] as its only auth header.
  ///
  /// A copy, so the refused request handed back when the retry yields nothing
  /// still shows the header it was actually sent with. The refused request's
  /// map is a plain, case-sensitive copy of Dio's, so a key the caller spelled
  /// differently has to go too, or it would carry the refused token beside
  /// the fresh one. A [FormData] body is single use (Dio throws on a second
  /// `finalize()`), so an upload's body is cloned rather than re-sent.
  MagicRequest _withCredential(MagicRequest request, String credential) {
    final header = _header.toLowerCase();
    final data = request.data;

    return MagicRequest(
      url: request.url,
      method: request.method,
      headers: {
        for (final entry in request.headers.entries)
          if (entry.key.toLowerCase() != header) entry.key: entry.value,
        _header: credential,
      },
      data: data is FormData ? data.clone() : data,
      queryParameters: request.queryParameters,
      wantsBytes: request.wantsBytes,
    );
  }

  /// Retry the original request.
  Future<MagicResponse?> _retryRequest(MagicRequest request) async {
    try {
      switch (request.method.toUpperCase()) {
        case 'GET':
          final read = request.wantsBytes ? Http.bytes : Http.get;

          return await read(
            request.url,
            query: request.queryParameters,
            headers: _stringHeaders(request.headers),
          );
        case 'POST':
          return await Http.post(
            request.url,
            data: request.data,
            headers: _stringHeaders(request.headers),
          );
        case 'PUT':
          return await Http.put(
            request.url,
            data: request.data,
            headers: _stringHeaders(request.headers),
          );
        case 'PATCH':
          return await Http.patch(
            request.url,
            data: request.data,
            headers: _stringHeaders(request.headers),
          );
        case 'DELETE':
          return await Http.delete(
            request.url,
            data: request.data,
            query: request.queryParameters,
            headers: _stringHeaders(request.headers),
          );
        default:
          return null;
      }
    } catch (e) {
      Log.error('Auth: Retry failed: $e');
      return null;
    }
  }

  Map<String, String>? _stringHeaders(Map<String, dynamic> headers) {
    if (headers.isEmpty) return null;
    return headers.map((k, v) => MapEntry(k, v.toString()));
  }
}
