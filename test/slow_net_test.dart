import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Answers a picture like a provider that cuts every connection to the
/// site after 16 KB: each request gets at most that much, then the line
/// goes dead (closed here, to keep the test quick).
Future<(ServerSocket, List<int>, List<String>)> _cuttingServer() async {
  final body = List<int>.generate(100 * 1024, (i) => i % 251);
  final ranges = <String>[];
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((sock) {
    final got = <int>[];
    sock.listen((data) {
      got.addAll(data);
      final head = String.fromCharCodes(got);
      if (!head.contains('\r\n\r\n')) return;
      final m = RegExp(
        r'range: bytes=(\d+)-',
        caseSensitive: false,
      ).firstMatch(head);
      final from = m == null ? 0 : int.parse(m.group(1)!);
      ranges.add(m == null ? '' : 'bytes=$from-');
      final status = from > 0 ? '206 Partial Content' : '200 OK';
      sock.add(
        ('HTTP/1.1 $status\r\n'
                'content-length: ${body.length - from}\r\n'
                '${from > 0 ? 'content-range: bytes $from-${body.length - 1}/${body.length}\r\n' : ''}'
                '\r\n')
            .codeUnits,
      );
      sock.add(body.sublist(from, (from + 16 * 1024).clamp(0, body.length)));
      // The connection is dropped with the rest of the picture untold.
      sock.flush().then((_) => sock.destroy());
    });
  });
  return (server, body, ranges);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every request with 400; this one needs the
  // real network stack, against a server on this machine.
  setUp(() => HttpOverrides.global = null);
  test('a picture cut after every 16 KB still comes whole', () async {
    final (server, body, ranges) = await _cuttingServer();
    final dir = await tempDir();
    final f = File('${dir.path}/poster.jpg');
    try {
      await RealPlatformServices().download(
        'http://127.0.0.1:${server.port}/poster.jpg',
        f,
      );
    } finally {
      await server.close();
    }
    expect(f.readAsBytesSync(), body);
    // Seven pieces, each going on where the last stopped.
    expect(ranges.length, 7);
    expect(ranges[1], 'bytes=16384-');
  });

  test(
    'a picture Shikimori does not have is not asked of the others',
    () async {
      final s = _NotThere(Directory.systemTemp);
      await expectLater(
        shikiFetch(s, '${shikiMirrors.first}/api/animes/999999'),
        throwsA(isA<HttpException>()),
      );
      expect(s.tried, hasLength(1));
      expect(shikiMirrors, isNot(contains('https://shikimori.me')));
    },
  );
}

class _NotThere extends FakeServices {
  _NotThere(super.dir);
  final tried = <String>[];
  @override
  Future<Object?> fetchJson(String url) async {
    tried.add(url);
    throw const HttpException('HTTP 404');
  }
}
