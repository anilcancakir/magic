import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

class _MapLoader implements TranslationLoader {
  _MapLoader(this._sentences);

  final Map<String, dynamic> _sentences;

  @override
  Future<Map<String, dynamic>> load(Locale locale) async =>
      Map<String, dynamic>.from(_sentences);
}

class _Controller extends MagicController
    with MagicStateMixin<bool>, ValidatesRequests {}

/// A response with the text `DioNetworkDriver` writes on a refused status.
MagicResponse _refused(
  int statusCode,
  Object? data, {
  Map<String, dynamic> headers = const <String, dynamic>{},
}) => MagicResponse(
  data: data,
  statusCode: statusCode,
  headers: headers,
  message:
      'This exception was thrown because the response has a status code of '
      '$statusCode and RequestOptions.validateStatus was configured to throw '
      'for this status code.',
);

MagicResponse _unanswered(MagicNetworkFailure failure) => MagicResponse(
  data: null,
  statusCode: 0,
  failure: failure,
  message: "The connection errored: Failed host lookup: 'api.example.com'",
);

void main() {
  late _Controller controller;

  /// What the person reads once [response] went through `handleApiError`.
  String? shown(MagicResponse response, {String? fallback}) {
    controller.handleApiError(response, fallback: fallback);

    return controller.rxStatus.message;
  }

  setUp(() {
    MagicApp.reset();
    Magic.flush();
    Translator.reset();
    controller = _Controller();
  });

  tearDown(() {
    controller.dispose();
    Translator.reset();
  });

  /// Each kind of failure whose own text is not for a person, with the
  /// catalogue key and the English default that stand in for it.
  final Map<String, (MagicResponse, String, String)> withheld = {
    'a connection failure': (
      _unanswered(MagicNetworkFailure.connection),
      'magic.connection_failed',
      'Could not reach the server. Check your internet connection.',
    ),
    'a timeout': (
      _unanswered(MagicNetworkFailure.timeout),
      'magic.timed_out',
      'The server took too long to answer.',
    ),
    'a refused certificate': (
      _unanswered(MagicNetworkFailure.certificate),
      'magic.request_failed',
      'An error occurred',
    ),
    'a 429 with the framework text and a Retry-After': (
      _refused(
        429,
        <String, dynamic>{'message': 'Too Many Attempts.'},
        headers: <String, dynamic>{'retry-after': '42'},
      ),
      'magic.too_many_requests',
      'Too many attempts. Please wait a moment and try again.',
    ),
    'a 500': (
      _refused(500, <String, dynamic>{'message': 'Server Error'}),
      'magic.server_error',
      'Something went wrong on our side. Please try again later.',
    ),
    'a 500 with a debug body': (
      _refused(500, <String, dynamic>{
        'message': 'SQLSTATE[42S02]: Base table or view not found',
        'exception': r'Illuminate\Database\QueryException',
        'errors': <String, dynamic>{
          'sql': <dynamic>['select * from users'],
        },
      }),
      'magic.server_error',
      'Something went wrong on our side. Please try again later.',
    ),
    'a 502 with an HTML page': (
      _refused(502, '<html>502 Bad Gateway</html>'),
      'magic.server_error',
      'Something went wrong on our side. Please try again later.',
    ),
    'a 503 in maintenance': (
      _refused(503, <String, dynamic>{'message': 'Service Unavailable'}),
      'magic.unavailable',
      'The service is temporarily unavailable. Please try again later.',
    ),
    'a 403 with an HTML page': (
      _refused(403, '<html>403 Forbidden</html>'),
      'magic.request_failed',
      'An error occurred',
    ),
    'a 404 with a blank message': (
      _refused(404, <String, dynamic>{'message': ''}),
      'magic.request_failed',
      'An error occurred',
    ),
    'a 422 with an unreadable body': (
      _refused(422, '<html>422</html>'),
      'magic.request_failed',
      'An error occurred',
    ),
  };

  group('handleApiError withholds the text of', () {
    withheld.forEach((String kind, (MagicResponse, String, String) expected) {
      final (MagicResponse response, String key, String english) = expected;

      test('$kind, for the fallback of the caller', () {
        expect(
          shown(response, fallback: 'Giriş yapılamadı'),
          'Giriş yapılamadı',
        );
      });

      test('$kind, for the English default without a fallback', () {
        expect(shown(response), english);
      });

      test('$kind, for $key when the catalogue has it', () async {
        Translator.instance.setLoader(
          _MapLoader(<String, dynamic>{key: 'Çevrilmiş metin'}),
        );
        await Translator.instance.load(const Locale('tr'));

        expect(shown(response), 'Çevrilmiş metin');
      });
    });

    test(
      'a real refused connection, which the response still carries',
      () async {
        final ServerSocket socket = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final int port = socket.port;
        await socket.close();

        final MagicResponse response = await DioNetworkDriver(
          baseUrl: 'http://127.0.0.1:$port',
        ).get('/orders');

        expect(shown(response, fallback: 'Yüklenemedi'), 'Yüklenemedi');
        expect(response.errorMessage, contains('connection errored'));
        expect(response.firstError, response.errorMessage);
      },
    );
  });

  group('handleApiError shows the sentence of the server on', () {
    for (final int status in <int>[400, 401, 403, 404, 409, 422, 423, 429]) {
      test('a $status', () {
        final MagicResponse response = _refused(status, <String, dynamic>{
          'message': 'Your plan allows three projects.',
        });

        expect(
          shown(response, fallback: 'Could not create the project'),
          'Your plan allows three projects.',
        );
      });
    }

    test('a 409 with field errors, the first of them', () {
      final MagicResponse response = _refused(409, <String, dynamic>{
        'message': 'Conflict on the order.',
        'errors': <String, dynamic>{
          'slot': <dynamic>['This slot was just taken.'],
        },
      });

      expect(shown(response), 'This slot was just taken.');
    });
  });

  test('a 422 with field errors and no message still ends empty', () {
    controller.handleApiError(
      _refused(422, <String, dynamic>{
        'errors': <String, dynamic>{
          'email': <dynamic>['Already taken.'],
        },
      }),
      fallback: 'Could not sign up',
    );

    expect(controller.getError('email'), 'Already taken.');
    expect(controller.isEmpty, isTrue);
  });

  group('MagicResponse.userMessage', () {
    test('is the sentence of the server on a 4xx', () {
      expect(
        _refused(403, <String, dynamic>{
          'message': 'Ask an owner.',
        }).userMessage,
        'Ask an owner.',
      );
    });

    test('is null for a message that is not a sentence', () {
      expect(
        _refused(400, <String, dynamic>{
          'message': <String, dynamic>{'code': 12},
        }).userMessage,
        isNull,
      );
    });

    test('is null for a 429 with the reason phrase, whatever its case', () {
      for (final String text in <String>[
        'Too Many Attempts.',
        'Too many requests',
        ' TOO MANY REQUESTS. ',
      ]) {
        expect(
          _refused(429, <String, dynamic>{'message': text}).userMessage,
          isNull,
          reason: text,
        );
      }
    });

    test('leaves the raw text of a 500 on errorMessage and firstError', () {
      final MagicResponse response = _refused(500, <String, dynamic>{
        'message': 'Server Error',
      });

      expect(response.userMessage, isNull);
      expect(response.errorMessage, 'Server Error');
      expect(response.firstError, 'Server Error');
    });
  });

  test('AuthResult.fromResponse keeps the raw text on its response only', () {
    final MagicResponse response = _refused(500, <String, dynamic>{
      'message': 'Server Error',
    });

    final AuthResult result = AuthResult.fromResponse(response);

    expect(result.message, isNull);
    expect(result.response?.errorMessage, 'Server Error');
  });
}
