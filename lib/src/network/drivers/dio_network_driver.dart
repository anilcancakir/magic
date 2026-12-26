import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../storage/magic_file.dart';
import '../contracts/keeps_credential.dart';
import '../contracts/network_driver.dart';
import '../contracts/magic_network_interceptor.dart';
import '../contracts/sends_requests.dart';
import '../magic_request_options.dart';
import '../magic_response.dart';

/// The Dio-based Network Driver.
///
/// Translates between Dio types and Magic types for interceptors.
class DioNetworkDriver implements NetworkDriver, LeavesSessionOut, ReadsBytes {
  /// Where a request's id travels in [RequestOptions.extra], so every hop
  /// that only sees Dio's options (an error, a response) can still name it.
  static const String _requestIdKey = 'magic.request_id';

  /// Where a request's [_CredentialNote] travels in [RequestOptions.extra].
  static const String _credentialKey = 'magic.credential';

  /// Where [MagicRequest.withoutSession] travels in [RequestOptions.extra],
  /// which every interceptor, attempt and error of the request shares.
  static const String _withoutSessionKey = 'magic.without_session';

  /// Where [MagicRequest.wantsBytes] travels in [RequestOptions.extra]. Read
  /// instead of the response type, which an app may set for every request.
  static const String _wantsBytesKey = 'magic.wants_bytes';

  /// Where the [MagicNetworkFailure] of an interceptor's own answer travels in
  /// [Response.extra]: Dio's response has nowhere else to say why it is empty.
  static const String _failureKey = 'magic.failure';

  /// How `dart:io` words a connection lost after it was made, which Dio leaves
  /// as [DioExceptionType.unknown]. Matched as text because naming the types
  /// would import `dart:io` into the web build. An `HttpException` carries the
  /// words of `dart:io` itself or those of the operating system.
  static final RegExp _lostConnection = RegExp(
    '^(SocketException: |(Http|Handshake)Exception: '
    '(Connection |Software caused connection abort|Read failed|Write failed|'
    'Operation timed out|Broken pipe|Bad file descriptor))',
  );

  /// Process-wide rather than per driver: two drivers must never hand the
  /// same id to two different requests a consumer is pairing.
  static int _lastRequestId = 0;

  late final Dio _dio;

  /// The interceptor that is asked for the credential of each request as it is
  /// made.
  KeepsCredential? _credentials;

  /// The interceptors that note the session around their work.
  final Set<Interceptor> _chained = {};

  final String baseUrl;
  final int timeout;
  final Map<String, String> defaultHeaders;

  DioNetworkDriver({
    required this.baseUrl,
    this.timeout = 10000,
    this.defaultHeaders = const {},
  }) {
    _dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: Duration(milliseconds: timeout),
        receiveTimeout: Duration(milliseconds: timeout),
        headers: defaultHeaders,
        // Dio defaults this to false, so the IO adapter lowercases every
        // header key on the wire (e.g. `User-Agent` -> `user-agent`). A
        // case-sensitive consumer (ExoPlayer's header lookup) silently gets
        // the wrong value instead of an error, so preserve the caller's
        // casing rather than let Dio normalise it away.
        preserveHeaderCase: true,
      ),
    );

    // Added first so every interceptor after it, and every response or
    // error the request produces, sees the id. It is kept, and the credential
    // with it, when Dio re-runs the same options through the chain.
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (RequestOptions options, RequestInterceptorHandler handler) {
          final _CredentialNote? note = _noteOf(options);
          if (options.extra.containsKey(_requestIdKey)) {
            // Sent again later, by which time the session may have moved on.
            note?.renew();
          } else {
            options.extra[_requestIdKey] = ++_lastRequestId;
            note?.check();
          }
          handler.next(options);
        },
      ),
    );
    _chained.addAll(_dio.interceptors);
  }

  @override
  void addInterceptor(MagicNetworkInterceptor interceptor) {
    if (interceptor case final KeepsCredential keeper) _credentials = keeper;

    late final Interceptor wrapper;
    wrapper = InterceptorsWrapper(
      onRequest: (options, handler) async {
        final _CredentialNote? note = _noteOf(options);
        if (_followsOwn(wrapper)) {
          note?.check();
        } else {
          note?.renew();
        }
        note?.enter();

        // Convert Dio RequestOptions to MagicRequest
        final magicRequest = MagicRequest(
          url: options.path,
          method: options.method,
          headers: Map<String, dynamic>.from(options.headers),
          data: options.data,
          queryParameters: options.queryParameters,
          id: _requestId(options),
          keptCredential: note?.kept,
          withoutSession: _isWithoutSession(options),
          wantsBytes: _wantsBytes(options),
        );

        final result = await interceptor.onRequest(magicRequest);
        note?.leave();

        if (result is MagicRequest) {
          // Apply changes back to Dio options
          options.path = result.url;
          options.method = result.method;
          options.headers.addAll(result.headers);
          options.data = result.data;
          if (result.queryParameters != null) {
            options.queryParameters = result.queryParameters!;
          }
        }

        handler.next(options);
      },
      onResponse: (response, handler) async {
        // Convert Dio Response to MagicResponse and call interceptor
        final magicResponse = _toMagicResponse(response, forInterceptor: true);
        await interceptor.onResponse(magicResponse);
        handler.next(response);
      },
      onError: (error, handler) async {
        // Convert DioException to MagicError
        final magicRequest = MagicRequest(
          url: error.requestOptions.path,
          method: error.requestOptions.method,
          headers: Map<String, dynamic>.from(error.requestOptions.headers),
          data: error.requestOptions.data,
          queryParameters: error.requestOptions.queryParameters,
          id: _requestId(error.requestOptions),
          withoutSession: _isWithoutSession(error.requestOptions),
          wantsBytes: _wantsBytes(error.requestOptions),
        );

        MagicResponse? magicResponse;
        if (error.response != null) {
          magicResponse = _toMagicResponse(
            error.response!,
            forInterceptor: true,
          );
        }

        final magicError = MagicError(
          request: magicRequest,
          response: magicResponse,
          message: error.message,
          failure: _failureOf(error),
        );

        final result = await interceptor.onError(magicError);

        if (result is MagicResponse) {
          // Interceptor resolved the error (e.g., after retry)
          handler.resolve(
            Response(
              requestOptions: error.requestOptions,
              data: result.data,
              statusCode: result.statusCode,
              headers: Headers.fromMap(
                result.headers.map((k, v) => MapEntry(k, [v.toString()])),
              ),
              extra: {_failureKey: result.failure},
            ),
          );
        } else {
          // Continue with error
          handler.next(error);
        }
      },
    );
    _chained.add(wrapper);
    _dio.interceptors.add(wrapper);
  }

  /// Whether the interceptor ahead of [wrapper] is one of this driver's, and
  /// not one added to Dio itself, whose changes to the session nobody sees.
  bool _followsOwn(Interceptor wrapper) {
    final int index = _dio.interceptors.indexOf(wrapper);

    return index > 0 && _chained.contains(_dio.interceptors[index - 1]);
  }

  /// Configure the underlying Dio instance directly.
  ///
  /// Use this for SDK integrations that need raw Dio access
  /// (e.g., `sentry_dio`, certificate pinning, custom adapters).
  ///
  /// ```dart
  /// final driver = Magic.make<DioNetworkDriver>('network');
  /// driver.configureDriver((dio) {
  ///   dio.addSentry();
  /// });
  /// ```
  void configureDriver(void Function(Dio dio) configurator) {
    configurator(_dio);
  }

  // ---------------------------------------------------------------------------
  // RESTful Resource Methods
  // ---------------------------------------------------------------------------

  @override
  Future<MagicResponse> index(
    String resource, {
    Map<String, dynamic>? filters,
    Map<String, String>? headers,
  }) async {
    return get('/$resource', query: filters, headers: headers);
  }

  @override
  Future<MagicResponse> show(
    String resource,
    String id, {
    Map<String, String>? headers,
  }) async {
    return get('/$resource/$id', headers: headers);
  }

  @override
  Future<MagicResponse> store(
    String resource,
    Map<String, dynamic> data, {
    Map<String, String>? headers,
  }) async {
    return post('/$resource', data: data, headers: headers);
  }

  @override
  Future<MagicResponse> update(
    String resource,
    String id,
    Map<String, dynamic> data, {
    Map<String, String>? headers,
  }) async {
    return put('/$resource/$id', data: data, headers: headers);
  }

  @override
  Future<MagicResponse> destroy(
    String resource,
    String id, {
    Map<String, String>? headers,
  }) async {
    return delete('/$resource/$id', headers: headers);
  }

  // ---------------------------------------------------------------------------
  // Raw HTTP Methods
  // ---------------------------------------------------------------------------

  @override
  Future<MagicResponse> get(
    String url, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    try {
      final response = await _dio.get(
        url,
        queryParameters: query,
        options: Options(headers: headers, extra: _noteCredential()),
      );
      return _toMagicResponse(response);
    } on DioException catch (e) {
      return _handleError(e);
    }
  }

  @override
  Future<MagicResponse> post(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) async {
    try {
      final response = await _dio.post(
        url,
        data: data,
        options: Options(headers: headers, extra: _noteCredential()),
      );
      return _toMagicResponse(response);
    } on DioException catch (e) {
      return _handleError(e);
    }
  }

  @override
  Future<MagicResponse> put(
    String url, {
    dynamic data,
    Map<String, String>? headers,
  }) async {
    try {
      final response = await _dio.put(
        url,
        data: data,
        options: Options(headers: headers, extra: _noteCredential()),
      );
      return _toMagicResponse(response);
    } on DioException catch (e) {
      return _handleError(e);
    }
  }

  @override
  Future<MagicResponse> delete(
    String url, {
    Map<String, String>? headers,
  }) async {
    try {
      final response = await _dio.delete(
        url,
        options: Options(headers: headers, extra: _noteCredential()),
      );
      return _toMagicResponse(response);
    } on DioException catch (e) {
      return _handleError(e);
    }
  }

  @override
  Future<MagicResponse> upload(
    String url, {
    required Map<String, dynamic> data,
    required Map<String, dynamic> files,
    Map<String, String>? headers,
  }) async {
    // Before the files are read, which takes turns of its own.
    final Map<String, dynamic>? credential = _noteCredential();

    try {
      final processedFiles = await _processFiles(files);
      final formData = FormData.fromMap({...data, ...processedFiles});

      final response = await _dio.post(
        url,
        data: formData,
        options: Options(
          headers: {...?headers, 'Content-Type': 'multipart/form-data'},
          extra: credential,
        ),
      );
      return _toMagicResponse(response);
    } on DioException catch (e) {
      return _handleError(e);
    }
  }

  /// An app's interceptors hear a retried request once, however many attempts
  /// it took: one `onRequest`, then the final answer or the final error.
  @override
  Future<MagicResponse> send(
    MagicRequest request,
    MagicRequestOptions options,
  ) async {
    final Dio client = options.attempts == null ? _dio : _retrying(options);

    try {
      final response = await client.request<dynamic>(
        request.url,
        data: request.data,
        queryParameters: request.queryParameters,
        options: Options(
          method: request.method,
          headers: request.headers,
          extra: {
            // No credential is noted for a request that is to carry none.
            if (request.withoutSession)
              _withoutSessionKey: true
            else
              ...?_noteCredential(),
            if (request.wantsBytes) _wantsBytesKey: true,
          },
          responseType: request.wantsBytes ? ResponseType.bytes : null,
          connectTimeout: options.timeout,
          // Dio's web adapter warns about a send timeout with nothing to send.
          sendTimeout: request.data == null ? null : options.timeout,
          receiveTimeout: options.timeout,
        ),
      );
      return _toMagicResponse(response);
    } on DioException catch (e) {
      return _handleError(e);
    }
  }

  /// [_dio] with the repeat put where Dio puts its own dispatch: behind every
  /// request interceptor and ahead of every response and error one.
  ///
  /// Repeating the whole call instead would hand each attempt to the app's
  /// interceptors, so an error reporter would report a failure the next
  /// attempt cured. Resolving from an error interceptor would skip
  /// `onResponse`, and the request would never be seen to finish.
  Dio _retrying(MagicRequestOptions options) {
    final Dio transport = _sharingTransport();

    return _sharingTransport()
      ..interceptors.addAll([
        ..._dio.interceptors,
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            for (int attempt = 1; ; attempt++) {
              Response<dynamic>? response;
              DioException? error;
              try {
                response = await transport.fetch<dynamic>(request);
              } on DioException catch (e) {
                error = e;
              }

              final Duration? wait = options.delayBeforeRetry(
                error == null
                    ? _toMagicResponse(response!)
                    : _handleError(error),
                attempt: attempt,
              );
              if (wait == null) {
                return error == null
                    ? handler.resolve(response!, true)
                    : handler.reject(error, true);
              }

              await Future<void>.delayed(wait);
            }
          },
        ),
      ]);
  }

  /// A Dio with [_dio]'s options, adapter and transformer and no interceptors.
  /// Never closed: the adapter is [_dio]'s.
  Dio _sharingTransport() {
    return Dio(_dio.options)
      ..httpClientAdapter = _dio.httpClientAdapter
      ..transformer = _dio.transformer
      ..interceptors.clear(keepImplyContentTypeInterceptor: false);
  }

  /// Process files map to handle various input types.
  Future<Map<String, dynamic>> _processFiles(Map<String, dynamic> files) async {
    final result = <String, dynamic>{};

    for (final entry in files.entries) {
      result[entry.key] = await _toMultipartFile(entry.key, entry.value);
    }

    return result;
  }

  /// Convert various file types to MultipartFile.
  Future<MultipartFile> _toMultipartFile(
    String fieldName,
    dynamic value,
  ) async {
    if (value is MultipartFile) return value;

    if (value is String) {
      return MultipartFile.fromFileSync(value);
    }

    if (value is Uint8List) {
      return MultipartFile.fromBytes(value, filename: fieldName);
    }

    if (value is List<int>) {
      return MultipartFile.fromBytes(value, filename: fieldName);
    }

    // Type tests, never `runtimeType.toString()`: a release web build minifies
    // class names, so a name comparison refused every picked file in
    // production while every debug run and test accepted it.
    if (value is MagicFile) {
      final bytes = await value.readAsBytes();
      if (bytes == null) {
        throw ArgumentError('MagicFile has no bytes to upload');
      }
      return MultipartFile.fromBytes(
        bytes,
        filename: value.name,
        contentType: value.mimeType != null
            ? DioMediaType.parse(value.mimeType!)
            : null,
      );
    }

    throw ArgumentError(
      'Unsupported file type: ${value.runtimeType}. '
      'Expected String (path), MagicFile, Uint8List, or List<int>.',
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  int? _requestId(RequestOptions options) =>
      options.extra[_requestIdKey] as int?;

  static bool _isWithoutSession(RequestOptions options) =>
      options.extra[_withoutSessionKey] == true;

  static bool _wantsBytes(RequestOptions options) =>
      options.extra[_wantsBytesKey] == true;

  /// The [RequestOptions.extra] of a request being made now.
  Map<String, dynamic>? _noteCredential() {
    final KeepsCredential? keeper = _credentials;

    return keeper == null ? null : {_credentialKey: _CredentialNote(keeper)};
  }

  static _CredentialNote? _noteOf(RequestOptions options) =>
      options.extra[_credentialKey] as _CredentialNote?;

  /// An interceptor is shown the length of a binary body in place of the body,
  /// so that one which prints or records what it sees keeps the bytes out.
  MagicResponse _toMagicResponse(
    Response response, {
    bool forInterceptor = false,
  }) {
    final Object? body = _bodyOf(response);

    return MagicResponse(
      data:
          forInterceptor &&
              body is Uint8List &&
              _wantsBytes(response.requestOptions)
          ? MagicResponse.describeBytes(body)
          : body,
      statusCode: response.statusCode ?? 0,
      headers: response.headers.map.map((k, v) => MapEntry(k, v.join(', '))),
      message: response.statusMessage,
      id: _requestId(response.requestOptions),
      failure: response.extra[_failureKey] as MagicNetworkFailure?,
    );
  }

  /// The body of [response]. Dio leaves every answer to a bytes request as
  /// bytes, so one that is not a success is decoded here as Dio decodes it for
  /// any other request.
  static dynamic _bodyOf(Response response) {
    final Object? body = response.data;
    final int status = response.statusCode ?? 0;
    if (body is! Uint8List ||
        !_wantsBytes(response.requestOptions) ||
        (status >= 200 && status < 300)) {
      return body;
    }

    final String text = utf8.decode(body, allowMalformed: true);
    final String? type = response.headers[Headers.contentTypeHeader]?.first;
    if (!Transformer.isJsonMimeType(type)) return text;
    if (text.isEmpty) return null;

    try {
      return jsonDecode(text);
    } on FormatException {
      // Labelled as JSON and not JSON: the status still says what happened.
      return text;
    }
  }

  MagicResponse _handleError(DioException e) {
    final Response<dynamic>? response = e.response;

    return MagicResponse(
      data: response == null ? null : _bodyOf(response),
      statusCode: e.response?.statusCode ?? 0,
      headers:
          e.response?.headers.map.map((k, v) => MapEntry(k, v.join(', '))) ??
          {},
      message: e.message,
      id: _requestId(e.requestOptions),
      failure: _failureOf(e),
    );
  }

  /// Why nobody answered, or null when [e] carries an answer.
  static MagicNetworkFailure? _failureOf(DioException e) {
    if (e.response != null) return null;

    // A wildcard rather than a case per value: Dio adds values in a minor
    // release, which would stop an exhaustive switch from compiling.
    return switch (e.type) {
      DioExceptionType.connectionError => MagicNetworkFailure.connection,
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.transformTimeout => MagicNetworkFailure.timeout,
      DioExceptionType.badCertificate => MagicNetworkFailure.certificate,
      DioExceptionType.unknown => _failureOfCause('${e.error}'),
      _ => MagicNetworkFailure.unknown,
    };
  }

  /// What `dart:io` said went wrong, for the errors Dio passes on unnamed.
  static MagicNetworkFailure _failureOfCause(String cause) {
    if (cause.contains('CERTIFICATE_VERIFY_FAILED')) {
      return MagicNetworkFailure.certificate;
    }

    return _lostConnection.hasMatch(cause)
        ? MagicNetworkFailure.connection
        : MagicNetworkFailure.unknown;
  }
}

/// What one request knows of the session it was made in, on its way through
/// the interceptors.
///
/// Dio starts each interceptor on a turn of its own. A session replaced
/// between two of them belongs to somebody else, and the request keeps its
/// credential; one replaced while an interceptor runs is that interceptor's
/// work, and the request follows it.
class _CredentialNote {
  _CredentialNote(this._keeper) {
    renew();
  }

  final KeepsCredential _keeper;

  /// Answers the noted credential once its session was replaced.
  String? Function()? _replaced;

  /// Whether what the running interceptor signs in counts for the request.
  bool _isFollowing = false;

  /// The credential the request goes out with whatever the session is now.
  String? kept;

  /// Note the session held now.
  void renew() => _replaced = _keeper.noteCredential();

  /// Keep the noted credential when its session was replaced since.
  void check() => kept ??= _replaced?.call();

  /// An interceptor starts. A credential that came between two interceptors
  /// to a request made without one is not noted: such a request takes the
  /// token held when it is sent.
  void enter() {
    _isFollowing = _replaced != null || _keeper.noteCredential() == null;
  }

  /// The interceptor has returned.
  void leave() {
    if (_isFollowing) renew();
  }
}
