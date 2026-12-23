import 'dart:async';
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

/// Like a provider that lets 16 KB through on each connection and then
/// goes silent, without closing it. Pieces asked for by range come whole.
Future<(ServerSocket, List<int>, List<String>)> _stallingServer({
  int limit = 16 * 1024,
}) async {
  final body = List<int>.generate(60 * 1024, (i) => (i * 7) % 253);
  final ranges = <String>[];
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((sock) {
    final got = <int>[];
    sock.listen((data) {
      got.addAll(data);
      final head = String.fromCharCodes(got);
      if (!head.contains('\r\n\r\n')) return;
      final m = RegExp(
        r'range: bytes=(\d+)-(\d*)',
        caseSensitive: false,
      ).firstMatch(head);
      final from = m == null ? 0 : int.parse(m.group(1)!);
      final to = (m == null || m.group(2)!.isEmpty)
          ? body.length - 1
          : int.parse(m.group(2)!).clamp(0, body.length - 1);
      ranges.add(m == null ? '' : 'bytes=$from-${m.group(2)}');
      final status = m != null ? '206 Partial Content' : '200 OK';
      final send = body.sublist(from, to + 1);
      sock.add(
        ('HTTP/1.1 $status\r\n'
                'content-length: ${send.length}\r\n'
                '${m != null ? 'content-range: bytes $from-$to/${body.length}\r\n' : ''}'
                '\r\n')
            .codeUnits,
      );
      // 16 KB, then silence: the connection stays open with nothing on it.
      sock.add(send.take(limit).toList());
      if (send.length <= limit) sock.flush().then((_) => sock.destroy());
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
    'a line that goes silent after 16 KB: the rest comes in pieces',
    () async {
      final (server, body, ranges) = await _stallingServer();
      final dir = await tempDir();
      final f = File('${dir.path}/poster2.jpg');
      try {
        await RealPlatformServices().download(
          'http://127.0.0.1:${server.port}/poster2.jpg',
          f,
        );
      } finally {
        await server.close();
      }
      expect(f.readAsBytesSync(), body);
      // Whole first (it stalls), then 8 KB pieces from where it stopped.
      expect(ranges.first, '');
      expect(ranges[1], 'bytes=16384-24575');
      // Pieces that come whole grow (twice as big each time) up to just
      // under the size that stalled: fewer connections than 8 KB each.
      expect(ranges[2], 'bytes=24576-40959');
      expect(ranges.length, lessThan(1 + (60 - 16) ~/ 8 + 1));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the line is fine again (a VPN on): big pictures at once again',
    () async {
      final (bad, _, _) = await _stallingServer();
      final s = RealPlatformServices();
      final log = <String>[];
      s.netLog = log.add;
      final dir = await tempDir();
      try {
        await s.download(
          'http://127.0.0.1:${bad.port}/a.jpg',
          File('${dir.path}/a.jpg'),
        );
      } finally {
        await bad.close();
      }
      final url = 'http://127.0.0.1:${bad.port}/b.jpg';
      expect(s.lineCuts(url), isTrue);
      // A size that stalled holds pieces under it only for a while.
      RealPlatformServices.ceilFor = Duration.zero;
      addTearDown(
        () => RealPlatformServices.ceilFor = const Duration(seconds: 20),
      );
      // The same site, now answering whole and quickly.
      final (good, body, ranges) = await _stallingServer(limit: 1 << 30);
      final f = File('${dir.path}/b.jpg');
      try {
        await s.download('http://127.0.0.1:${good.port}/b.jpg', f);
      } finally {
        await good.close();
      }
      expect(f.readAsBytesSync(), body);
      expect(s.lineCuts(url), isFalse);
      expect(log.join('\n'), contains('связь снова в порядке'));
      // Pieces still (the line was cut a moment ago), but they grew past
      // what used to stall, and that proves the line.
      expect(ranges, hasLength(lessThan(6)));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('a line too tight even for a piece: the pieces get smaller', () async {
    // The provider counts the connection's start and headers too, so on
    // a real line a piece can stall where a picture of that size passes.
    final (server, body, ranges) = await _stallingServer(limit: 6 * 1024);
    final dir = await tempDir();
    final f = File('${dir.path}/poster3.jpg');
    try {
      await RealPlatformServices().download(
        'http://127.0.0.1:${server.port}/poster3.jpg',
        f,
      );
    } finally {
      await server.close();
    }
    expect(f.readAsBytesSync(), body);
    final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(ranges.last)!;
    expect(int.parse(m.group(2)!) - int.parse(m.group(1)!) + 1, 4096);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('given up halfway, the next try goes on from there', () async {
    final (server, body, ranges) = await _stallingServer();
    final s = RealPlatformServices();
    final f = File('${(await tempDir()).path}/poster4.jpg');
    s.goOn.add(f.path);
    final url = 'http://127.0.0.1:${server.port}/poster4.jpg';
    var got = 0;
    try {
      await expectLater(
        s.download(
          url,
          f,
          onProgress: (n, _) => got = n,
          cancelled: () => got >= 24 * 1024,
        ),
        throwsA(anything),
      );
      final had = File('${f.path}.part').lengthSync();
      expect(had, greaterThan(0));
      final before = ranges.length;
      await s.download(url, f);
      expect(ranges[before], startsWith('bytes=$had-'));
    } finally {
      await server.close();
    }
    expect(f.readAsBytesSync(), body);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('small boxes ask Shikimori for small pictures', () {
    const big = 'https://shikimori.io/system/animes/original/33.jpg?1';
    expect(shikiSized(big), 'https://shikimori.io/system/animes/x96/33.jpg?1');
    expect(
      shikiSized(big, size: 'preview'),
      'https://shikimori.io/system/animes/preview/33.jpg?1',
    );
    expect(shikiSized(null), isNull);
    // Pictures from elsewhere stay as they are.
    expect(shikiSized('https://e.org/original/1.jpg'), contains('original'));
  });

  test('a silent address: the next one is asked too, and kept', () async {
    shikiHedge = const Duration(milliseconds: 50);
    addTearDown(() {
      shikiHedge = const Duration(seconds: 5);
      shikiBase = shikiMirrors.first;
    });
    final s = _Silent(Directory.systemTemp);
    final j = await shikiFetch(s, shikiSearchUrl('блич'));
    expect(j, ['ok']);
    expect(shikiBase, shikiMirrors[1]);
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

/// The first address never answers; the second does.
class _Silent extends FakeServices {
  _Silent(super.dir);
  @override
  Future<Object?> fetchJson(String url) {
    if (url.startsWith(shikiMirrors.first)) return Completer<Object?>().future;
    return Future.value(['ok']);
  }
}
