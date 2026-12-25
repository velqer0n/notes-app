import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/key_file.dart';

// Made for the test only: nobody's key.
final _files = (jsonDecode(
  File('test/data/keys.json').readAsStringSync(),
) as Map).map((k, v) => MapEntry('$k', base64Decode('$v')));

void main() {
  for (final name in ['new.p12', 'rc2.p12', 'des.p12']) {
    test('$name: whose, until when; a wrong password is said', () {
      final k = readKeyFile(_files[name]!, 'Qwerty12');
      expect((k.owner, k.issuer), ('ТЕСТОВ ТЕСТ', 'TEST CA'));
      expect(k.until.toUtc(), DateTime.utc(2027, 1, 15, 12));
      expect(k.from.toUtc(), DateTime.utc(2026));
      expect(
        () => readKeyFile(_files[name]!, 'qwerty12'),
        throwsA(isA<KeyPassword>()),
      );
    });
  }

  test('no password, a bare certificate, not a key at all', () {
    expect(readKeyFile(_files['empty.p12']!, '').owner, 'ТЕСТОВ ТЕСТ');
    expect(readKeyFile(_files['k.cer']!, '').until.year, 2027);
    expect(readKeyFile(_files['k.pem']!, '').until.year, 2027);
    for (final b in [
      Uint8List(0),
      Uint8List.fromList(utf8.encode('Просто текст')),
      Uint8List.sublistView(_files['new.p12']!, 0, 900),
    ]) {
      expect(() => readKeyFile(b, 'x'), throwsA(isA<KeyUnread>()));
    }
  });
}
