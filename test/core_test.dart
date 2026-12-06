import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/core/natural_sort.dart';
import 'package:notty/core/password_generator.dart';

import 'helpers.dart';

void main() {
  group('Cipher', () {
    late Cipher c;
    setUp(() async => c = await Cipher.fromBytes(randomBytes(32)));

    test('round trip and random nonce', () async {
      final a = await c.encryptString('привет');
      final b = await c.encryptString('привет');
      expect(a, isNot(equals(b)));
      expect(await c.decryptString(a), 'привет');
    });

    test('wrong key is rejected', () async {
      final other = await Cipher.fromBytes(randomBytes(32));
      final enc = await c.encryptString('secret');
      await expectLater(
        () => other.decryptString(enc),
        throwsA(isA<WrongPasswordException>()),
      );
    });

    test('tampering is detected', () async {
      final enc = await c.encryptString('secret');
      enc[enc.length - 20] ^= 1;
      await expectLater(
        () => c.decryptString(enc),
        throwsA(isA<WrongPasswordException>()),
      );
    });

    test('too short data', () async {
      await expectLater(
        () => c.decrypt([1, 2, 3]),
        throwsA(isA<CorruptDataException>()),
      );
    });

    for (final size in [0, 1, Cipher.chunkSize, Cipher.chunkSize * 2 + 123]) {
      test('chunked file round trip, $size bytes', () async {
        final dir = await tempDir();
        final data = Uint8List.fromList(
          List.generate(size, (i) => Random(i).nextInt(256)),
        );
        final src = File('${dir.path}/src')..writeAsBytesSync(data);
        final enc = File('${dir.path}/enc');
        expect(await c.encryptFile(src, enc), size);
        expect(enc.readAsBytesSync(), isNot(contains(data.take(64))));
        expect(await c.decryptFileToBytes(enc), data);
        final out = File('${dir.path}/out');
        await c.decryptFile(enc, out);
        expect(out.readAsBytesSync(), data);
      });
    }

    test('truncated attachment is detected', () async {
      final dir = await tempDir();
      final src = File('${dir.path}/src')
        ..writeAsBytesSync(List.filled(Cipher.chunkSize * 2 + 5, 7));
      final enc = File('${dir.path}/enc');
      await c.encryptFile(src, enc);
      // Drop the last chunk exactly at a chunk boundary.
      final bytes = enc.readAsBytesSync();
      final firstLen = ByteData.sublistView(bytes, 4, 8).getUint32(0);
      final secondStart = 8 + firstLen;
      final secondLen = ByteData.sublistView(
        bytes,
        secondStart,
        secondStart + 4,
      ).getUint32(0);
      enc.writeAsBytesSync(bytes.sublist(0, secondStart + 4 + secondLen));
      await expectLater(
        () => c.decryptFileToBytes(enc),
        throwsA(isA<CorruptDataException>()),
      );
    });

    test('folder password hash', () async {
      final h = await PasswordHash.create('1234');
      expect(await PasswordHash.verify('1234', h), isTrue);
      expect(await PasswordHash.verify('1235', h), isFalse);
    });
  });

  group('naturalCompare', () {
    List<String> sorted(List<String> l) => [...l]..sort(naturalCompare);

    test('numbers by value', () {
      expect(sorted(['item 10', 'item 2', 'item 1']), [
        'item 1',
        'item 2',
        'item 10',
      ]);
      expect(sorted(['10', '9', '100']), ['9', '10', '100']);
    });

    test('case-insensitive, Cyrillic, ё as е', () {
      expect(sorted(['банан', 'Арбуз', 'ёж', 'Енот']), [
        'Арбуз',
        'банан',
        'ёж',
        'Енот',
      ]);
      expect(sorted(['b', 'A', 'a']), ['A', 'a', 'b']);
    });

    test('numbers before words like in E-notty ("1 Games" first)', () {
      expect(sorted(['Hobby', '1 Self', '1 Games', 'Islam']), [
        '1 Games',
        '1 Self',
        'Hobby',
        'Islam',
      ]);
    });

    test('huge numbers do not overflow', () {
      expect(naturalCompare('87066451301234567890', '9'), greaterThan(0));
    });
  });

  group('PasswordGenerator', () {
    test('length and every group present', () {
      final g = PasswordGenerator(Random(1));
      for (var i = 0; i < 200; i++) {
        final p = g.generate(const PasswordOptions(length: 12));
        expect(p.length, 12);
        expect(p, matches(RegExp(r'[a-z]')));
        expect(p, matches(RegExp(r'[A-Z]')));
        expect(p, matches(RegExp(r'\d')));
        expect(p, matches(RegExp(r'[^a-zA-Z\d]')));
        expect(p, isNot(matches(RegExp(r'[Il1O0o]'))));
      }
    });

    test('only digits (PIN)', () {
      final p = PasswordGenerator().generate(
        const PasswordOptions(
          length: 6,
          lower: false,
          upper: false,
          symbols: false,
          avoidAmbiguous: false,
        ),
      );
      expect(p, matches(RegExp(r'^\d{6}$')));
    });

    test('strength', () {
      expect(PasswordGenerator.strength(''), 0);
      expect(PasswordGenerator.strength('1234'), 0);
      expect(PasswordGenerator.strength('Xk9#mQ2!vL7@pR4s'), 4);
    });
  });
}
