import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/pc_link.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final link = PcLink.instance;
  final web = HttpOverrides.runWithHttpOverrides(HttpClient.new, _Real());
  String? cookie;

  Future<(int, String, HttpHeaders)> ask(
    String method,
    String path, {
    Object? body,
    Map<String, String> headers = const {},
  }) async {
    final q = await web.openUrl(
      method,
      Uri.parse('http://${link.address}$path'),
    );
    if (cookie != null) q.headers.set('cookie', cookie!);
    headers.forEach(q.headers.set);
    if (body is List<int>) q.add(body);
    if (body is String) q.add(utf8.encode(body));
    final a = await q.close();
    final set = a.headers.value('set-cookie');
    if (set != null) cookie = set.split(';').first;
    return (a.statusCode, await a.transform(latin1.decoder).join(), a.headers);
  }

  late FakeServices services;
  setUp(() async {
    cookie = null;
    PcLink.findAddress = () async => '127.0.0.1';
    services = FakeServices(await tempDir());
  });
  tearDown(() => link.stop());

  test('without the code nothing is given or taken', () async {
    final (_, v) = await newVault();
    expect(await link.start(services, v), isNull);
    link.offer([Outgoing('a.txt', 1, _Bytes(Uint8List(1)))]);
    expect((await ask('GET', '/')).$1, 200);
    for (final (m, p) in [
      ('GET', '/list'),
      ('GET', '/get/${link.outgoing.single.id}'),
      ('POST', '/have'),
      ('PUT', '/put/x?from=0'),
    ]) {
      expect((await ask(m, p)).$1, 401, reason: p);
    }
    // Guessing changes the code.
    final code = link.code;
    final wrong = code == '111111' ? '222222' : '111111';
    for (var i = 0; i < 5; i++) {
      expect((await ask('POST', '/enter', body: wrong)).$1, 403);
    }
    expect(link.code, isNot(code));
    expect(link.joined, isFalse);
    expect(BackgroundWork.instance.running, isTrue);
    // The notebook is locked: the page is gone.
    for (final f in v.beforeClose.toList()) {
      await f();
    }
    expect(link.on, isFalse);
    expect(v.beforeClose, isEmpty);
    expect(BackgroundWork.instance.running, isFalse);
  });

  test('a file comes in pieces and goes on after a break', () async {
    final (_, v) = await newVault();
    await link.start(services, v);
    expect((await ask('POST', '/enter', body: link.code)).$1, 200);
    final bytes = Uint8List.fromList(
      List.generate(700000, (i) => i * 31 % 251),
    );
    final about = jsonEncode({
      'name': r'..\..\Мир: 1.notty',
      'size': bytes.length,
      'time': 5,
    });
    Future<Map> have() async =>
        jsonDecode((await ask('POST', '/have', body: about)).$2) as Map;
    final first = await have();
    expect(first['have'], 0);
    final id = first['id'];

    // The connection breaks in the middle of a piece.
    final s = await Socket.connect(
      link.address!.split(':').first,
      int.parse(link.address!.split(':').last),
    );
    s.write(
      'PUT /put/$id?from=0 HTTP/1.1\r\nHost: x\r\nCookie: $cookie\r\n'
      'Content-Length: ${bytes.length}\r\n\r\n',
    );
    s.add(bytes.sublist(0, 300000));
    await s.flush();
    while (link.incoming.single.have < 300000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    // The old connection still hangs: the new one takes over.
    expect((await have())['have'], 300000);
    // A piece from the wrong place is not written.
    final (st, wrong, _) = await ask(
      'PUT',
      '/put/$id?from=0',
      body: bytes.sublist(0, 10),
    );
    expect((st, jsonDecode(wrong)['have']), (409, 300000));
    // Closed and opened again (the app was restarted): still goes on.
    s.destroy();
    await link.stop();
    link.incoming = [];
    await link.start(services, v);
    expect((await ask('GET', '/list')).$1, 401);
    await ask('POST', '/enter', body: link.code);
    expect((await have())['have'], 300000);
    await ask('PUT', '/put/$id?from=300000', body: bytes.sublist(300000));
    final f = link.incoming.single;
    expect(f.whole, isTrue);
    expect(f.name, 'Мир_ 1.notty');
    expect(f.file.readAsBytesSync(), bytes);
    // More than was said is refused.
    expect(
      (await ask('PUT', '/put/$id?from=${bytes.length}', body: [1])).$1,
      isNot(200),
    );
    expect(f.file.lengthSync(), bytes.length);
    services.free = 1000;
    final big = jsonEncode({'name': 'b.mp4', 'size': 5000, 'time': 1});
    expect((await ask('POST', '/have', body: big)).$1, 507);
    await link.remove(f);
    expect(f.dir.existsSync(), isFalse);
  });

  test('a download, whole and from the middle', () async {
    final (_, v) = await newVault();
    await link.start(services, v);
    await ask('POST', '/enter', body: link.code);
    final bytes = Uint8List.fromList(List.generate(600000, (i) => i % 256));
    link.offer([Outgoing('Клип 1.mp4', bytes.length, _Bytes(bytes))]);
    final list = jsonDecode(
      utf8.decode(latin1.encode((await ask('GET', '/list')).$2)),
    );
    expect(list['files'].single['name'], 'Клип 1.mp4');
    final path = '/get/${list['files'].single['id']}';
    final (st, all, h) = await ask('GET', path);
    expect(st, 200);
    expect(latin1.encode(all), bytes);
    expect(h.value('content-disposition'), contains('.mp4'));
    final (st2, rest, h2) = await ask(
      'GET',
      path,
      headers: {'range': 'bytes=500000-', 'if-range': h.value('etag')!},
    );
    expect(st2, 206);
    expect(h2.value('content-range'), 'bytes 500000-599999/600000');
    expect(latin1.encode(rest), bytes.sublist(500000));
  });

  test('no Wi-Fi: said, not opened', () async {
    final (_, v) = await newVault();
    PcLink.findAddress = () async => null;
    expect(await link.start(services, v), contains('Wi-Fi'));
    expect(link.on, isFalse);
  });
}

class _Real extends HttpOverrides {}

class _Bytes implements ByteSource {
  final Uint8List b;
  _Bytes(this.b);
  @override
  Future<int> length() async => b.length;
  @override
  Future<Uint8List> read(int from, int count) async =>
      b.sublist(from, (from + count).clamp(0, b.length));
}
