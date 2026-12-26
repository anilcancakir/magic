import 'dart:typed_data';

import 'package:flutter/foundation.dart' show internal;

import '../facades/config.dart';

/// Why nobody answered a request.
///
/// Set on [MagicResponse.failure] and [MagicError.failure] exactly when no
/// server answered.
enum MagicNetworkFailure {
  /// No connection was made, or it was lost before the whole answer arrived.
  /// On the web a refused certificate and a CORS refusal land here too: the
  /// browser does not say which it was.
  connection,

  /// Connecting, sending or receiving took longer than the timeout.
  timeout,

  /// The server's certificate was refused, so nothing was sent.
  certificate,

  /// Anything else, a cancelled request included.
  unknown,
}

/// Magic Network Request.
///
/// Driver-agnostic request options for HTTP requests.
class MagicRequest {
  /// Request URL.
  String url;

  /// HTTP method (GET, POST, PUT, DELETE, etc.).
  String method;

  /// Request headers.
  Map<String, dynamic> headers;

  /// Request body data.
  dynamic data;

  /// Query parameters.
  Map<String, dynamic>? queryParameters;

  /// The id the driver stamped on this request, unique per process and higher
  /// than that of any request sent before it, and the same value the
  /// [MagicResponse] or [MagicError] it produces carries.
  /// Pairs concurrent requests with their answers regardless of completion
  /// order. Null for a request no driver has sent (a hand-built one).
  final int? id;

  /// The credential this request was made with, when the session was replaced
  /// before the next interceptor ran; null in every other case. Handed to
  /// `onRequest` only: afterwards the headers say what was sent.
  @internal
  final String? keptCredential;

  /// Whether the caller sent this through `Http.withoutSession`: it has
  /// nothing to do with the open session.
  ///
  /// An interceptor that attaches the credential of a session leaves such a
  /// request alone, and does not read its 401 as news about that session. Set
  /// in `onRequest` and on [MagicError.request], for reading only: a value on
  /// the request an interceptor returns changes nothing.
  final bool withoutSession;

  /// Whether the caller asked for the answer as bytes, through `Http.bytes`.
  ///
  /// Set in `onRequest` and on [MagicError.request], for reading only, as
  /// [withoutSession] is. An interceptor that sends the request again asks for
  /// bytes again when this is true.
  final bool wantsBytes;

  MagicRequest({
    required this.url,
    this.method = 'GET',
    this.headers = const {},
    this.data,
    this.queryParameters,
    this.id,
    @internal this.keptCredential,
    this.withoutSession = false,
    this.wantsBytes = false,
  });
}

/// Magic Network Error.
///
/// Driver-agnostic error wrapper for failed HTTP requests.
class MagicError {
  /// The original request.
  final MagicRequest? request;

  /// The response, or null when no server answered; see [failure].
  final MagicResponse? response;

  /// Error message.
  final String? message;

  /// Why no server answered, or null when one did. Read from [response] when
  /// it is not given.
  final MagicNetworkFailure? failure;

  /// HTTP status code (if available).
  int get statusCode => response?.statusCode ?? 0;

  /// Is this a 401 Unauthorized error?
  bool get isUnauthorized => statusCode == 401;

  /// The id of the request that failed; see [MagicRequest.id].
  int? get id => request?.id ?? response?.id;

  MagicError({
    this.request,
    this.response,
    this.message,
    MagicNetworkFailure? failure,
  }) : failure = failure ?? response?.failure;
}

/// The Magic Network Response wrapper.
///
/// This class wraps all HTTP responses, providing a consistent interface
/// regardless of the underlying HTTP client. It mimics Laravel's
/// `Illuminate\Http\Client\Response`.
class MagicResponse {
  /// The raw response data.
  final dynamic data;

  /// The HTTP status code.
  final int statusCode;

  /// The response headers.
  final Map<String, dynamic> headers;

  /// The id the server gave this request, for a person to quote to support:
  /// the `X-Request-Id` header, or the one that
  /// `network.drivers.api.request_id_header` names. Null when that header is
  /// missing or empty, and when no server answered.
  ///
  /// Not [id], which the app numbers itself. On the web a cross-origin server
  /// has to list the header in `Access-Control-Expose-Headers`.
  String? get requestId {
    if (statusCode == 0) return null;

    final String name = Config.get<String>(
      'network.drivers.api.request_id_header',
      'X-Request-Id',
    )!.toLowerCase();
    for (final MapEntry(:key, :value) in headers.entries) {
      if (key.toLowerCase() != name) continue;
      final String text = value?.toString() ?? '';

      return text.isEmpty ? null : text;
    }

    return null;
  }

  /// An optional message (useful for errors).
  final String? message;

  /// The id of the request this answers; see [MagicRequest.id]. Null for a
  /// response no driver produced (a fake, a hand-built one).
  final int? id;

  /// Why there is no answer to read: null for an answer of any status, set when
  /// [statusCode] is 0. A body the driver cannot decode (an HTML page labelled
  /// as JSON) is no answer either, whatever status it came with:
  /// [MagicNetworkFailure.unknown].
  final MagicNetworkFailure? failure;

  /// Creates a new MagicResponse instance.
  ///
  /// A [statusCode] of 0 without a [failure] gets
  /// [MagicNetworkFailure.unknown].
  MagicResponse({
    required this.data,
    required this.statusCode,
    this.headers = const {},
    this.message,
    this.id,
    MagicNetworkFailure? failure,
  }) : assert(
         failure == null || statusCode == 0,
         'A response a server answered has no transport failure.',
       ),
       failure =
           failure ?? (statusCode == 0 ? MagicNetworkFailure.unknown : null);

  /// Check if the response was successful (2xx status code).
  bool get successful => statusCode >= 200 && statusCode < 300;

  /// Check if the response failed: a 4xx or 5xx status code, or status 0.
  ///
  /// Status 0 is a transport failure (a timeout, a dead link, no connectivity):
  /// `DioNetworkDriver` answers it with no data because nobody answered. It is
  /// neither [successful] nor [clientError] nor [serverError], but a caller that
  /// asks whether the request failed has to get a yes. [failure] says which
  /// kind it was.
  bool get failed => statusCode == 0 || statusCode >= 400;

  /// Check if the response was a client error (4xx).
  bool get clientError => statusCode >= 400 && statusCode < 500;

  /// Check if the response was a server error (5xx).
  bool get serverError => statusCode >= 500;

  /// Check if the response was unauthorized (401).
  bool get unauthorized => statusCode == 401;

  /// Check if the response was forbidden (403).
  bool get forbidden => statusCode == 403;

  /// Check if the response was not found (404).
  bool get notFound => statusCode == 404;

  /// Check if the response is a validation error (422).
  bool get isValidationError => statusCode == 422;

  // ---------------------------------------------------------------------------
  // Validation Error Helpers
  // ---------------------------------------------------------------------------

  /// Get the validation errors map from a 422 response.
  Map<String, List<String>> get errors {
    if (data is! Map<String, dynamic>) return {};

    final errorsData = (data as Map<String, dynamic>)['errors'];
    if (errorsData is! Map<String, dynamic>) return {};

    final result = <String, List<String>>{};
    for (final entry in errorsData.entries) {
      if (entry.value is List) {
        result[entry.key] = (entry.value as List).cast<String>();
      }
    }
    return result;
  }

  /// Get all validation error messages as a flat list.
  List<String> get errorsList {
    final allErrors = <String>[];
    for (final fieldErrors in errors.values) {
      allErrors.addAll(fieldErrors);
    }
    return allErrors;
  }

  /// Get the first validation error message, else [errorMessage].
  ///
  /// Raw text: on a screen, show [userMessage] with a fallback instead.
  String? get firstError {
    final allErrors = errorsList;
    if (allErrors.isNotEmpty) return allErrors.first;
    if (data is Map<String, dynamic>) {
      return (data as Map<String, dynamic>)['message'] as String?;
    }
    return message;
  }

  /// Get the main error message: the body's `message`, or [message] when the
  /// body is not a JSON object.
  ///
  /// Raw text for a log or a test, the HTTP client's diagnosis and the
  /// framework's "Server Error" included. A screen shows [userMessage].
  String? get errorMessage {
    if (data is Map<String, dynamic>) {
      return (data as Map<String, dynamic>)['message'] as String?;
    }
    return message;
  }

  /// The sentence the server wrote for the person using the app, or null when
  /// there is none to show, so `userMessage ?? myCopy` is always safe on a
  /// screen.
  ///
  /// It is the JSON body's non-blank `message`. Null for:
  /// - an answer nobody gave ([failure] is set) and a body that is not JSON,
  ///   where [message] holds the HTTP client's own diagnosis;
  /// - every 5xx, whose body carries the framework's "Server Error", or the
  ///   exception itself while the backend runs in debug mode;
  /// - a sentence Laravel or HTTP wrote itself, such as "Unauthenticated.",
  ///   "This action is unauthorized." or "Too Many Attempts.". It is matched
  ///   whole, so "This action is unauthorized for guests." is the app's.
  ///
  /// [message], [errorMessage] and [firstError] keep the raw text for a log.
  String? get userMessage {
    if (failure != null || serverError) return null;

    final Object? body = data;
    if (body is! Map<String, dynamic>) return null;

    // `abort(404)` answers `{"message": ""}`: blank is no sentence.
    final Object? sentence = body['message'];
    if (sentence is! String || sentence.trim().isEmpty) return null;

    return _frameworkSentence.hasMatch(sentence.trim()) ? null : sentence;
  }

  /// What Laravel answers for an exception nobody worded, and the HTTP reason
  /// phrases, matched against a trimmed message.
  ///
  /// The last two carry a list (ids, supported methods) and are told by their
  /// opening alone. No branch has two repeats that can share a character, so a
  /// long body costs one pass.
  static final RegExp _frameworkSentence = RegExp(
    r'^(?:'
    r'(?:too many (?:attempts|requests)'
    r'|unauthenticated|unauthorized|forbidden|not found|bad request'
    r'|this action is unauthorized'
    r'|csrf token mismatch'
    r'|invalid signature'
    r'|the post data is too large'
    r'|the route \S+ could not be found'
    r')\.?$'
    r'|no query results for model \['
    r'|the [a-z]+ method is not supported for route '
    r')',
    caseSensitive: false,
  );

  /// The body of a successful `Http.bytes` answer, or null when [data] is not
  /// bytes: an error answer, which is decoded as JSON, among them.
  ///
  /// An interceptor's `onResponse` is shown the length in place of the bytes,
  /// so it reads null here.
  Uint8List? get bytes {
    final Object? body = data;

    return body is Uint8List ? body : null;
  }

  /// What stands for [body] wherever a response is printed or recorded.
  @internal
  static String describeBytes(Uint8List body) => '<${body.length} bytes>';

  /// Cast the data to a specific type.
  T dataAs<T>() => data as T;

  /// Get a value from the data map by key.
  dynamic operator [](String key) {
    if (data is Map) return (data as Map)[key];
    return null;
  }

  @override
  String toString() {
    final Uint8List? body = bytes;

    return 'MagicResponse(status: $statusCode, message: $message, '
        'data: ${body == null ? data : describeBytes(body)})';
  }
}
