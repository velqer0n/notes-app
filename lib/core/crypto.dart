import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// Thrown when a password (or key) does not open the vault.
class WrongPasswordException implements Exception {
  const WrongPasswordException();
  @override
  String toString() => 'Неверный пароль';
}

/// Thrown when stored data is damaged or was tampered with.
class CorruptDataException implements Exception {
  final String message;
  const CorruptDataException(this.message);
  @override
  String toString() => 'Повреждённые данные: $message';
}

final _random = Random.secure();

Uint8List randomBytes(int length) =>
    Uint8List.fromList(List<int>.generate(length, (_) => _random.nextInt(256)));

/// The work on a file was stopped by who asked for it.
class FileStoppedException implements Exception {
  const FileStoppedException();
}

/// Work on whole files beside the screen's own thread: a megabyte takes long
/// enough to be seen as a jerk. Null means it could not be done that way.
abstract class FileCrypt {
  Future<int?> seal(
    File source,
    File target,
    List<int> key, {
    bool Function(int done, int all)? onPart,
  });
  Future<bool> open(File source, File target, List<int> key);
  Future<Uint8List?> bytes(File source, List<int> key);
  Future<Uint8List?> chunk(File source, int index, List<int> key);
  Future<bool?> same(File plain, File sealed, List<int> key);

  /// Small blobs (notes) read and opened many at a time, in the order of
  /// [paths]; null for one that does not open.
  Future<List<Uint8List?>?> many(List<String> paths, List<int> key);
}

/// Key derivation + authenticated encryption used by the whole app.
///
/// Small blobs (notes, wrapped keys) are stored as `nonce(12) | ciphertext | mac(16)`.
/// Attachments use a chunked format so huge files never have to be held in memory.
class Cipher {
  static final AesGcm _aes = AesGcm.with256bits();
  static const nonceLength = 12;
  static const macLength = 16;

  /// Size of one plaintext chunk of an attachment.
  static const chunkSize = 1 << 20; // 1 MiB
  static const _attachmentMagic = [0x4E, 0x54, 0x41, 0x31]; // "NTA1"

  /// The phone's own threads; without them (tests, a computer) all is done
  /// here, in the same format.
  static FileCrypt? files;

  /// Files read whole up to this size go through [files] in one piece.
  static const _whole = 32 << 20;

  final SecretKey key;
  Cipher(this.key);

  static Future<Cipher> fromBytes(List<int> keyBytes) async =>
      Cipher(SecretKey(List<int>.unmodifiable(keyBytes)));

  /// Called first in an isolate: the phone's own ciphers answer only the
  /// main one.
  static void alone() =>
      Cryptography.instance = DartCryptography.defaultInstance;

  static Future<List<int>> deriveKey(
    String password,
    List<int> salt,
    int iterations,
  ) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    final key = await pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    return key.extractBytes();
  }

  Future<Uint8List> encrypt(List<int> plain, {List<int>? aad}) async {
    final box = await _aes.encrypt(
      plain,
      secretKey: key,
      nonce: randomBytes(nonceLength),
      aad: aad ?? const [],
    );
    return box.concatenation();
  }

  Future<Uint8List> decrypt(List<int> data, {List<int>? aad}) async {
    if (data.length < nonceLength + macLength) {
      throw const CorruptDataException('слишком короткий блок');
    }
    final box = SecretBox.fromConcatenation(
      data,
      nonceLength: nonceLength,
      macLength: macLength,
    );
    try {
      final plain = await _aes.decrypt(
        box,
        secretKey: key,
        aad: aad ?? const [],
      );
      return Uint8List.fromList(plain);
    } on SecretBoxAuthenticationError {
      throw const WrongPasswordException();
    }
  }

  Future<Uint8List> encryptString(String s) => encrypt(utf8.encode(s));
  Future<String> decryptString(List<int> d) async =>
      utf8.decode(await decrypt(d));

  /// Encrypts [source] into [target] chunk by chunk.
  /// Every chunk is bound to its index and to "is last" so chunks
  /// cannot be reordered, dropped or truncated unnoticed.
  /// [onPart] hears how many bytes are done; its false stops the work
  /// ([FileStoppedException], nothing is left behind).
  Future<int> encryptFile(
    File source,
    File target, {
    bool Function(int done, int all)? onPart,
  }) async {
    if (files case final f?) {
      final n = await f.seal(
        source,
        target,
        await key.extractBytes(),
        onPart: onPart,
      );
      if (n != null) return n;
    }
    final input = await source.open();
    final tmp = File('${target.path}.part');
    final out = await tmp.open(mode: FileMode.write);
    var total = 0;
    try {
      await out.writeFrom(_attachmentMagic);
      final length = await input.length();
      var index = 0;
      var offset = 0;
      do {
        final chunk = await input.read(chunkSize);
        offset += chunk.length;
        total += chunk.length;
        final last = offset >= length;
        final enc = await encrypt(chunk, aad: _chunkAad(index, last));
        await out.writeFrom(_u32(enc.length));
        await out.writeFrom(enc);
        index++;
        if (onPart != null && !onPart(offset, length)) {
          throw const FileStoppedException();
        }
        if (last) break;
      } while (true);
    } catch (_) {
      await input.close();
      await out.close();
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
    await input.close();
    // On the disk itself: the file it was made of may be deleted next.
    await out.flush();
    await out.close();
    await tmp.rename(target.path);
    return total;
  }

  /// Decrypts a file produced by [encryptFile].
  Future<void> decryptFile(File source, File target) async {
    if (files case final f?) {
      if (await f.open(source, target, await key.extractBytes())) return;
    }
    final out = await target.open(mode: FileMode.write);
    try {
      await for (final chunk in decryptFileChunks(source)) {
        await out.writeFrom(chunk);
      }
    } catch (_) {
      await out.close();
      if (await target.exists()) await target.delete();
      rethrow;
    }
    await out.close();
  }

  Future<Uint8List> decryptFileToBytes(File source) async {
    if (files case final f? when await source.length() <= _whole) {
      final b = await f.bytes(source, await key.extractBytes());
      if (b != null) return b;
    }
    final b = BytesBuilder(copy: false);
    await for (final chunk in decryptFileChunks(source)) {
      b.add(chunk);
    }
    return b.takeBytes();
  }

  /// Whether [sealed] holds just what [plain] does.
  Future<bool> sameAs(File plain, File sealed) async {
    if (files case final f?) {
      final r = await f.same(plain, sealed, await key.extractBytes());
      if (r != null) return r;
    }
    final raf = await plain.open();
    try {
      await for (final chunk in decryptFileChunks(sealed)) {
        if (!_listEq(chunk, await raf.read(chunk.length))) return false;
      }
      return (await raf.read(1)).isEmpty;
    } finally {
      await raf.close();
    }
  }

  Stream<Uint8List> decryptFileChunks(File source) async* {
    final input = await source.open();
    try {
      yield* decryptChunks(input.read, await input.length());
    } finally {
      await input.close();
    }
  }

  /// The same for a file inside another one: [read] gives the next bytes of
  /// its [length].
  Stream<Uint8List> decryptChunks(
    Future<Uint8List> Function(int count) read,
    int length,
  ) async* {
    {
      final magic = await read(4);
      if (!_listEq(magic, _attachmentMagic)) {
        throw const CorruptDataException('неизвестный формат вложения');
      }
      var at = 4;
      var index = 0;
      while (true) {
        final lenBytes = await read(4);
        if (lenBytes.length != 4) {
          throw const CorruptDataException('файл обрезан');
        }
        final len = ByteData.sublistView(Uint8List.fromList(lenBytes))
            .getUint32(0);
        // A spoiled length must not ask for gigabytes.
        if (len > length - at) throw const CorruptDataException('файл обрезан');
        final enc = await read(len);
        if (enc.length != len) throw const CorruptDataException('файл обрезан');
        at += 4 + len;
        final last = at >= length;
        final Uint8List plain;
        try {
          plain = await decrypt(enc, aad: _chunkAad(index, last));
        } on WrongPasswordException {
          throw const CorruptDataException('вложение повреждено');
        }
        yield plain;
        index++;
        if (last) break;
      }
    }
  }

  /// Bytes of a chunk on disk beside its content: length, nonce, mac.
  static const chunkExtra = 4 + nonceLength + macLength;

  /// How long the content of [source] is, without decrypting it.
  static Future<int> plainLength(File source) async {
    final body = await source.length() - 4;
    final full = chunkSize + chunkExtra;
    final chunks = (body / full).ceil();
    return body - chunks * chunkExtra;
  }

  /// One chunk of a file made by [encryptFile], alone: [index] of 1 MiB
  /// pieces of the content. For files looked into here and there.
  Future<Uint8List> decryptChunkAt(File source, int index) async {
    if (files case final f?) {
      final b = await f.chunk(source, index, await key.extractBytes());
      if (b != null) return b;
    }
    final f = await source.open();
    try {
      final length = await f.length();
      final at = 4 + index * (chunkSize + chunkExtra);
      if (at + chunkExtra > length) {
        throw const CorruptDataException('файл обрезан');
      }
      if (index == 0 && !_listEq(await f.read(4), _attachmentMagic)) {
        throw const CorruptDataException('неизвестный формат вложения');
      }
      await f.setPosition(at);
      final head = await f.read(4);
      final len = ByteData.sublistView(head).getUint32(0);
      if (at + 4 + len > length) {
        throw const CorruptDataException('файл обрезан');
      }
      final last = at + 4 + len == length;
      try {
        return await decrypt(await f.read(len), aad: _chunkAad(index, last));
      } on WrongPasswordException {
        throw const CorruptDataException('вложение повреждено');
      }
    } finally {
      await f.close();
    }
  }

  static List<int> get magic => _attachmentMagic;

  /// Where the piece [index] of a file made by [encryptFile] lies in it.
  static int chunkOffset(int index) => 4 + index * (chunkSize + chunkExtra);

  /// One piece as [encryptFile] writes it, its length before it.
  Future<Uint8List> sealChunk(Uint8List plain, int index, bool last) async {
    final enc = await encrypt(plain, aad: _chunkAad(index, last));
    return (BytesBuilder(copy: false)
          ..add(_u32(enc.length))
          ..add(enc))
        .takeBytes();
  }

  Future<Uint8List> openChunk(Uint8List sealed, int index, bool last) async {
    try {
      return await decrypt(
        Uint8List.sublistView(sealed, 4),
        aad: _chunkAad(index, last),
      );
    } on WrongPasswordException {
      throw const CorruptDataException('вложение повреждено');
    }
  }

  static List<int> _chunkAad(int index, bool last) => [
    ..._u32(index),
    last ? 1 : 0,
  ];

  static Uint8List _u32(int v) {
    final b = ByteData(4)..setUint32(0, v);
    return b.buffer.asUint8List();
  }

  static bool _listEq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Salted PBKDF2 hash for folder passwords (an extra lock inside the
/// already encrypted vault).
class PasswordHash {
  static const iterations = 60000;

  static Future<Map<String, String>> create(String password) async {
    final salt = randomBytes(16);
    final hash = await Cipher.deriveKey(password, salt, iterations);
    return {'salt': base64Encode(salt), 'hash': base64Encode(hash)};
  }

  static Future<bool> verify(
    String password,
    Map<String, dynamic> stored,
  ) async {
    final salt = base64Decode(stored['salt'] as String);
    final expected = base64Decode(stored['hash'] as String);
    final actual = await Cipher.deriveKey(password, salt, iterations);
    if (actual.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual[i] ^ expected[i];
    }
    return diff == 0;
  }
}
