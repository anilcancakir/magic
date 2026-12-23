import 'package:flutter/foundation.dart' show immutable;

import '../foundation/magic.dart';
import 'contracts/network_driver.dart';
import 'contracts/sends_requests.dart';
import 'magic_request_options.dart';
import 'magic_response.dart';

/// A request with its own timeout or retry, waiting for a verb to send it.
///
/// `Http.timeout` and `Http.retry` start one. It is immutable, so one instance
/// can be kept and sent from many times; the driver is resolved on each send.
///
/// ```dart
/// final response = await Http.timeout(const Duration(seconds: 4))
///     .retry(3)
///     .get('/orders');
/// ```
///
/// A verb throws an [UnsupportedError] when the bound driver does not
/// implement [SendsRequests].
@immutable
class PendingRequest {
  final MagicRequestOptions _options;

  const PendingRequest([this._options = const MagicRequestOptions()]);

  /// Limit connecting, sending and each wait for data to [duration], on every
  /// attempt. A body that keeps arriving may take longer in all.
  /// [Duration.zero] means no limit.
  PendingRequest timeout(Duration duration) =>
      PendingRequest(_options.copyWith(timeout: duration));

  /// Send a [get] up to [times] times in total, while it ends in a transport
  /// failure ([MagicNetworkFailure.connection] or
  /// [MagicNetworkFailure.timeout]) or a 502, 503 or 504.
  ///
  /// [delay] is the wait after the first attempt, 200 ms unless given; see
  /// [MagicRequestOptions.delayBeforeRetry] for how it grows. The last answer
  /// is returned as it is.
  PendingRequest retry(int times, {Duration? delay}) =>
      PendingRequest(_options.copyWith(attempts: times, retryDelay: delay));

  /// Perform a GET request.
  Future<MagicResponse> get(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    return _send(
      MagicRequest(
        url: url,
        headers: headers ?? const {},
        queryParameters: query,
      ),
    );
  }

  /// Perform a POST request. Throws a [StateError] after [retry].
  Future<MagicResponse> post(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) => _write('POST', url, data: data, headers: headers);

  /// Perform a PUT request. Throws a [StateError] after [retry].
  Future<MagicResponse> put(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) => _write('PUT', url, data: data, headers: headers);

  /// Perform a PATCH request. Throws a [StateError] after [retry].
  Future<MagicResponse> patch(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) => _write('PATCH', url, data: data, headers: headers);

  /// Perform a DELETE request. Throws a [StateError] after [retry].
  Future<MagicResponse> delete(
    String url, {
    dynamic data,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) => _write('DELETE', url, data: data, query: query, headers: headers);

  Future<MagicResponse> _write(
    String method,
    String url, {
    dynamic data,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    if (_options.attempts != null) {
      throw StateError(
        'Http.retry() is for GET, not $method $url: a write that timed out may '
        'have reached the server, so sending it again may act twice.',
      );
    }

    return _send(
      MagicRequest(
        url: url,
        method: method,
        headers: headers ?? const {},
        data: data,
        queryParameters: query,
      ),
    );
  }

  Future<MagicResponse> _send(MagicRequest request) async {
    final Object driver = Magic.make<NetworkDriver>('network');
    if (driver is! SendsRequests) {
      throw UnsupportedError(
        'Http.patch, Http.timeout, Http.retry and Http.delete with data or a '
        'query need a network driver that implements SendsRequests, and '
        '${driver.runtimeType} does not.',
      );
    }

    return driver.send(request, _options);
  }
}
