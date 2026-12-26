import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// What this pins: [MagicResponse.requestId], the server's id for a request.
void main() {
  setUp(() {
    MagicApp.reset();
    Magic.flush();
    Config.flush();
  });

  MagicResponse answered(Map<String, dynamic> headers, {int status = 500}) =>
      MagicResponse(data: null, statusCode: status, headers: headers);

  test('is the X-Request-Id header, whatever its case', () {
    for (final String name in const [
      'x-request-id',
      'X-Request-Id',
      'X-REQUEST-ID',
    ]) {
      expect(answered(<String, dynamic>{name: 'abc'}).requestId, 'abc');
    }
  });

  test('is null without the header, and with an empty one', () {
    expect(answered(const <String, dynamic>{}).requestId, isNull);
    expect(
      answered(const <String, dynamic>{'x-request-id': ''}).requestId,
      isNull,
    );
  });

  test('is null when no server answered', () {
    expect(
      answered(const <String, dynamic>{
        'x-request-id': 'abc',
      }, status: 0).requestId,
      isNull,
    );
  });

  test('reads the header the config names', () {
    Config.set('network.drivers.api.request_id_header', 'X-Trace-Id');

    expect(
      answered(const <String, dynamic>{
        'x-trace-id': 'trace',
        'x-request-id': 'abc',
      }).requestId,
      'trace',
    );
  });
}
