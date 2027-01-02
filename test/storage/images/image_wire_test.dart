import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/src/storage/images/image_exception.dart';
import 'package:magic/src/storage/images/image_wire_io.dart';

// No test binding in this file: the binding's HttpOverrides answers every
// request with a 400, and these tests talk to a real loopback server.

const List<int> _jpeg = <int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 0x4A, 0x46];
const List<int> _png = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
const List<int> _gif = <int>[0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0];
const List<int> _webp = <int>[
  0x52, 0x49, 0x46, 0x46, 1, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, //
];

/// A client that refuses a request the way a platform with a transport policy
/// does, naming the address in its message.
class _Refusing implements HttpClient {
  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      throw UnsupportedError('Non-https connection "$url" is not allowed');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Sends every request of a client built under it through the proxy on [port],
/// and takes the test server's own certificate.
class _Proxied extends HttpOverrides {
  _Proxied(this.port);

  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..findProxy = ((Uri _) => 'PROXY 127.0.0.1:$port')
      ..badCertificateCallback = (_, _, _) => true;
  }
}

/// A proxy that answers a CONNECT with a tunnel to the server on [target], and
/// never answers the first [silent] of them.
Future<ServerSocket> _connectProxy(int target, {int silent = 0}) async {
  final ServerSocket proxy = await ServerSocket.bind(
    InternetAddress.loopbackIPv4,
    0,
  );
  int taken = 0;

  proxy.listen((Socket client) {
    if (taken++ < silent) {
      client.listen(null, onError: (Object _) => client.destroy());

      return;
    }

    final List<int> head = <int>[];
    Socket? server;
    late final StreamSubscription<Uint8List> fromClient;

    fromClient = client.listen(
      (Uint8List data) async {
        if (server != null) {
          server!.add(data);

          return;
        }

        head.addAll(data);

        if (!String.fromCharCodes(head).contains('\r\n\r\n')) return;

        fromClient.pause();
        server = await Socket.connect(InternetAddress.loopbackIPv4, target);
        server!.listen(
          client.add,
          onError: (Object _) => client.destroy(),
          onDone: client.destroy,
        );
        client.write('HTTP/1.1 200 Connection established\r\n\r\n');
        fromClient.resume();
      },
      onError: (Object _) => server?.destroy(),
      onDone: () => server?.destroy(),
    );
  });

  return proxy;
}

void main() {
  late HttpServer server;
  late Uri base;
  late MagicImageWire wire;
  final List<String> paths = <String>[];
  int open = 0;
  int mostOpen = 0;

  setUp(() async {
    wire = MagicImageWire();
    paths.clear();
    open = 0;
    mostOpen = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((HttpRequest request) async {
      paths.add(request.uri.toString());

      switch (request.uri.path) {
        case '/poster.jpg':
          request.response.add(_jpeg);
        case '/missing.jpg':
          request.response.statusCode = HttpStatus.notFound;
        case '/page.html':
          request.response
            ..headers.contentType = ContentType.html
            ..write('<html>blocked</html>');
        case '/huge.jpg':
          request.response.add(<int>[..._jpeg, ...List<int>.filled(100, 1)]);
        case '/moved.jpg':
          request.response
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, '/poster.jpg');
        case '/busy.jpg':
          request.response.statusCode = int.parse(
            request.uri.queryParameters['status']!,
          );
        case '/slow.jpg':
          open++;
          mostOpen = math.max(mostOpen, open);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          open--;
          request.response.add(_jpeg);
        case '/silent.jpg':
          // Never answers: the client has to give up on its own.
          return;
      }

      await request.response.close();
    });
  });

  tearDown(() async {
    wire.close();
    await server.close(force: true);
  });

  group('get', () {
    test('answers the bytes of an image', () async {
      final Uint8List bytes = await wire.get(base.resolve('/poster.jpg'));

      expect(bytes, _jpeg);
    });

    test('follows a redirect to the image', () async {
      final Uint8List bytes = await wire.get(base.resolve('/moved.jpg'));

      expect(bytes, _jpeg);
      expect(paths, <String>['/moved.jpg', '/poster.jpg']);
    });

    test('refuses a status other than 200', () async {
      await expectLater(
        wire.get(base.resolve('/missing.jpg')),
        throwsA(isA<MagicImageException>()),
      );
    });

    test('refuses a 200 that is not an image, a host error page', () async {
      await expectLater(
        wire.get(base.resolve('/page.html')),
        throwsA(isA<MagicImageException>()),
      );
    });

    test('refuses a body over the cap', () async {
      await expectLater(
        wire.get(base.resolve('/huge.jpg'), maxBytes: 50),
        throwsA(isA<MagicImageException>()),
      );
    });

    test('gives up on a server that never answers', () async {
      await expectLater(
        wire.get(
          base.resolve('/silent.jpg'),
          idle: const Duration(milliseconds: 200),
        ),
        throwsA(isA<MagicImageException>()),
      );
    });

    test('refuses a scheme other than http and https', () async {
      for (final String url in <String>[
        'file:///etc/passwd',
        'ftp://host.example/p.jpg',
        'p.jpg',
        'http:///p.jpg',
      ]) {
        await expectLater(
          wire.get(Uri.parse(url)),
          throwsA(isA<MagicImageException>()),
          reason: url,
        );
      }

      expect(paths, isEmpty);
    });

    test(
      'a request the platform refuses fails without naming the url',
      () async {
        final MagicImageWire refused = MagicImageWire(client: _Refusing());

        Object? failure;
        try {
          await refused.get(
            Uri.parse('http://host.example/p.jpg?token=hunter2'),
          );
        } on MagicImageException catch (error) {
          failure = error;
        }

        expect(failure, isA<MagicImageException>());
        expect(failure.toString(), isNot(contains('hunter2')));
        expect(failure.toString(), isNot(contains('host.example')));
      },
    );

    test('a refused connection fails without naming the url', () async {
      final int port = server.port;
      await server.close(force: true);

      Object? failure;
      try {
        await wire.get(Uri.parse('http://127.0.0.1:$port/p.jpg?token=hunter2'));
      } on MagicImageException catch (error) {
        failure = error;
      }

      expect(failure, isA<MagicImageException>());
      expect(failure.toString(), isNot(contains('hunter2')));
      expect(failure.toString(), isNot(contains('127.0.0.1')));
    });
  });

  group('temporary failures', () {
    Future<Duration?> retryInOf(Future<Uint8List> asked) async {
      try {
        await asked;
      } on MagicImageException catch (error) {
        return error.retryIn;
      }

      fail('Expected a MagicImageException.');
    }

    test('408, 429 and 5xx are temporary', () async {
      for (final int status in <int>[408, 429, 500, 503, 599]) {
        expect(
          await retryInOf(wire.get(base.resolve('/busy.jpg?status=$status'))),
          Duration.zero,
          reason: '$status',
        );
      }
    });

    test('a status about the picture or the caller is not', () async {
      for (final int status in <int>[401, 403, 404, 410]) {
        expect(
          await retryInOf(wire.get(base.resolve('/busy.jpg?status=$status'))),
          isNull,
          reason: '$status',
        );
      }
      expect(await retryInOf(wire.get(base.resolve('/page.html'))), isNull);
    });

    test('a server that never answers and a refused connection are', () async {
      expect(
        await retryInOf(
          wire.get(
            base.resolve('/silent.jpg'),
            idle: const Duration(milliseconds: 100),
          ),
        ),
        Duration.zero,
      );

      final ServerSocket closed = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final int port = closed.port;
      await closed.close();

      expect(
        await retryInOf(wire.get(Uri.parse('http://127.0.0.1:$port/a.jpg'))),
        Duration.zero,
      );
    });
  });

  group('connections', () {
    test('a burst to one host opens no more than six at once', () async {
      await Future.wait(<Future<Uint8List>>[
        for (int i = 0; i < 20; i++) wire.get(base.resolve('/slow.jpg?i=$i')),
      ]);

      expect(mostOpen, MagicImageWire.maxConnectionsPerHost);
    });

    test('one full host does not hold back another', () async {
      final List<Future<void>> held = <Future<void>>[
        for (int i = 0; i < MagicImageWire.maxConnectionsPerHost; i++)
          expectLater(
            wire.get(
              base.resolve('/silent.jpg?i=$i'),
              idle: const Duration(seconds: 2),
            ),
            throwsA(isA<MagicImageException>()),
          ),
      ];
      final Stopwatch waited = Stopwatch()..start();

      await wire.get(Uri.parse('http://localhost:${server.port}/poster.jpg'));

      expect(waited.elapsed, lessThan(const Duration(seconds: 2)));
      await Future.wait(held);
    });

    test('a failed request gives its connection back', () async {
      // More failures than there are connections, of each kind that ends a
      // request early.
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 8; i++)
          for (final Future<Uint8List> asked in <Future<Uint8List>>[
            wire.get(base.resolve('/missing.jpg?i=$i')),
            wire.get(base.resolve('/huge.jpg?i=$i'), maxBytes: 10),
            wire.get(
              base.resolve('/silent.jpg?i=$i'),
              idle: const Duration(milliseconds: 100),
            ),
          ])
            expectLater(asked, throwsA(isA<MagicImageException>())),
      ]);

      expect(await wire.get(base.resolve('/poster.jpg')), _jpeg);
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  group('behind a proxy', () {
    late Directory folder;
    late HttpServer secure;
    late ServerSocket proxy;

    setUp(() async {
      // A throwaway certificate, made here so no private key is committed.
      folder = Directory.systemTemp.createTempSync('magic_image_wire');
      final String key = '${folder.path}/key.pem';
      final String certificate = '${folder.path}/cert.pem';
      final ProcessResult made = await Process.run('openssl', <String>[
        'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1', //
        '-subj', '/CN=localhost', '-keyout', key, '-out', certificate,
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');

      secure = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChain(certificate)
          ..usePrivateKey(key),
      );
      secure.listen((HttpRequest request) async {
        open++;
        mostOpen = math.max(mostOpen, open);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        open--;
        request.response.add(_jpeg);
        await request.response.close();
      });
      proxy = await _connectProxy(secure.port);
    });

    tearDown(() async {
      await proxy.close();
      await secure.close(force: true);
      folder.deleteSync(recursive: true);
    });

    test('a burst over https all finishes, six at a time', () async {
      final List<Uint8List> answered = await HttpOverrides.runWithHttpOverrides(
        () => Future.wait(<Future<Uint8List>>[
          for (int i = 0; i < 20; i++)
            wire.get(Uri.parse('https://localhost:${secure.port}/$i.jpg')),
        ]),
        _Proxied(proxy.port),
      );

      expect(answered, hasLength(20));
      expect(mostOpen, MagicImageWire.maxConnectionsPerHost);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('one that never opens the tunnel gives the connection back', () async {
      final ServerSocket stalls = await _connectProxy(
        secure.port,
        silent: MagicImageWire.maxConnectionsPerHost,
      );
      addTearDown(stalls.close);

      await HttpOverrides.runWithHttpOverrides(() async {
        await Future.wait(<Future<void>>[
          for (int i = 0; i < MagicImageWire.maxConnectionsPerHost; i++)
            expectLater(
              wire.get(
                Uri.parse('https://localhost:${secure.port}/$i.jpg'),
                opening: const Duration(milliseconds: 300),
              ),
              throwsA(
                isA<MagicImageException>().having(
                  (MagicImageException error) => error.retryIn,
                  'retryIn',
                  Duration.zero,
                ),
              ),
            ),
        ]);

        expect(
          await wire.get(
            Uri.parse('https://localhost:${secure.port}/next.jpg'),
          ),
          _jpeg,
        );
      }, _Proxied(stalls.port));
    }, timeout: const Timeout(Duration(seconds: 10)));
  });

  group('isImage', () {
    test('knows jpeg, png, gif and webp by their first bytes', () {
      for (final List<int> bytes in <List<int>>[_jpeg, _png, _gif, _webp]) {
        expect(MagicImageWire.isImage(Uint8List.fromList(bytes)), isTrue);
      }
    });

    test('does not take a page, an empty body or a short one for an image', () {
      expect(MagicImageWire.isImage(Uint8List(0)), isFalse);
      expect(
        MagicImageWire.isImage(Uint8List.fromList(<int>[0xFF, 0xD8])),
        isFalse,
      );
      expect(
        MagicImageWire.isImage(Uint8List.fromList('<html>'.codeUnits)),
        isFalse,
      );
      // RIFF without the WEBP tag is a wav, not a picture.
      expect(
        MagicImageWire.isImage(
          Uint8List.fromList(<int>[
            0x52, 0x49, 0x46, 0x46, 1, 0, 0, 0, 0x57, 0x41, 0x56, 0x45, //
          ]),
        ),
        isFalse,
      );
    });
  });
}
