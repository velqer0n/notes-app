import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/shikimori.dart';
import 'package:notty/ui/shikimori_import.dart';

import 'fakes.dart';

/// The first address is blocked: only the second one answers.
class _Blocked extends FakeServices {
  _Blocked() : super(Directory.systemTemp);
  final tried = <String>[];
  @override
  Future<Object?> fetchJson(String url) async {
    tried.add(url);
    if (!url.startsWith(shikiMirrors[1])) {
      throw const HttpException('HTTP 403');
    }
    return [
      {'id': 1, 'name': 'Bleach', 'russian': 'Блич', 'kind': 'tv'},
    ];
  }
}

void main() {
  tearDown(() => shikiBase = shikiMirrors.first);

  test('shikimori.io first: .one answers 403 to everyone now', () {
    expect(shikiMirrors.first, 'https://shikimori.io');
  });

  test('a blocked address: the next one is tried and then kept', () async {
    final s = _Blocked();
    final json = await shikiFetch(s, shikiSearchUrl('блич'));
    expect(parseShikiList(json).single.title, 'Блич');
    expect(s.tried.first, startsWith('${shikiMirrors[0]}/api/animes'));
    expect(s.tried.last, startsWith('${shikiMirrors[1]}/api/animes'));
    expect(shikiBase, shikiMirrors[1]);
    s.tried.clear();
    await shikiFetch(s, shikiSearchUrl('кагуя'));
    expect(s.tried.length, 1);
    expect(
      shikiOn('https://shikimori.io/system/a.jpg', shikiBase),
      '${shikiMirrors[1]}/system/a.jpg',
    );
    expect(shikiTries('https://example.com/x'), ['https://example.com/x']);
  });

  test('error text says what happened', () {
    expect(shikiErrorText(const HttpException('HTTP 403')), contains('403'));
    expect(shikiErrorText(const SocketException('x')), contains('интернет'));
    expect(
      shikiErrorText(const FormatException('<html>')),
      contains('проверка на бота'),
    );
  });
}
