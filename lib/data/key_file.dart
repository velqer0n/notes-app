/// What a file of an electronic signature says about itself: whose it is
/// and until when it works. Read here, with its password; the secret key
/// inside is not touched.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

class KeyInfo {
  final String owner, issuer;
  final DateTime from, until;
  const KeyInfo(this.owner, this.issuer, this.from, this.until);
}

/// The password does not fit.
class KeyPassword implements Exception {
  const KeyPassword();
}

/// Not a key, or one of a kind that is not read.
class KeyUnread implements Exception {
  const KeyUnread();
}

bool isKeyName(String name) => RegExp(
  r'\.(p12|pfx|cer|crt|pem|der|jks|key|p7b)$',
  caseSensitive: false,
).hasMatch(name);

/// [KeyPassword] and [KeyUnread] are what can go wrong.
KeyInfo readKeyFile(Uint8List bytes, String password) {
  try {
    final text = latin1.decode(bytes.take(200000).toList());
    final pem = RegExp('-----BEGIN CERTIFICATE-----([^-]+)-----END')
        .allMatches(text);
    if (pem.isNotEmpty) {
      return _own([
        for (final m in pem)
          _Der.read(base64Decode(m[1]!.replaceAll(RegExp(r'\s'), ''))),
      ]);
    }
    final top = _Der.read(bytes);
    // A certificate by itself has no version number in front.
    if (top.kids.first.tag == 0x30) return _own([top]);
    return _own(_pfx(top, password));
  } on KeyPassword {
    rethrow;
  } catch (_) {
    throw const KeyUnread();
  }
}

// ------------------------------------------------------------------- DER

/// One value of ASN.1; the kind with no length (BER) is understood too.
class _Der {
  final int tag;
  final Uint8List body, whole;

  /// Bytes it took.
  final int size;
  _Der(this.tag, this.body, this.whole, this.size);

  static _Der read(Uint8List b, [int at = 0]) {
    final tag = b[at];
    var p = at + 1;
    var len = b[p++];
    if (len == 0x80) {
      final start = p;
      while (b[p] != 0 || b[p + 1] != 0) {
        p += read(b, p).size;
      }
      return _Der(
        tag,
        Uint8List.sublistView(b, start, p),
        Uint8List.sublistView(b, at, p + 2),
        p + 2 - at,
      );
    }
    if (len > 0x80) {
      var n = len & 0x7f;
      if (n > 4) throw const FormatException();
      len = 0;
      while (n-- > 0) {
        len = len << 8 | b[p++];
      }
    }
    if (p + len > b.length) throw const FormatException();
    return _Der(
      tag,
      Uint8List.sublistView(b, p, p + len),
      Uint8List.sublistView(b, at, p + len),
      p + len - at,
    );
  }

  late final List<_Der> kids = () {
    final out = <_Der>[];
    for (var p = 0; p < body.length;) {
      final d = read(body, p);
      out.add(d);
      p += d.size;
    }
    return out;
  }();

  /// The bytes of an octet string, one cut into pieces too.
  Uint8List get octets {
    if (tag & 0x20 == 0) return body;
    final b = BytesBuilder();
    for (final k in kids) {
      b.add(k.octets);
    }
    return b.takeBytes();
  }

  int get number => body.fold(0, (a, x) => a << 8 | x);

  String get oid {
    final out = <int>[body[0] ~/ 40, body[0] % 40];
    var v = 0;
    for (final x in body.skip(1)) {
      v = v << 7 | x & 0x7f;
      if (x & 0x80 == 0) {
        out.add(v);
        v = 0;
      }
    }
    return out.join('.');
  }

  String get text => tag == 0x1e
      ? String.fromCharCodes([
          for (var i = 0; i + 1 < body.length; i += 2)
            body[i] << 8 | body[i + 1],
        ])
      : utf8.decode(body, allowMalformed: true);

  DateTime get time {
    var s = ascii.decode(body);
    // Two digits of the year in the old form.
    if (tag == 0x17) s = '${int.parse(s.substring(0, 2)) < 50 ? 20 : 19}$s';
    int n(int a, int b) => int.parse(s.substring(a, b));
    return DateTime.utc(
      n(0, 4),
      n(4, 6),
      n(6, 8),
      n(8, 10),
      n(10, 12),
      s.length > 13 ? n(12, 14) : 0,
    ).toLocal();
  }
}

// ----------------------------------------------------------- certificates

/// Of several (the key's own and those who vouch for it) the key's own: the
/// one that vouches for nobody.
KeyInfo _own(List<_Der> certs) {
  ({KeyInfo info, String subject, String issuer}) read(_Der c) {
    final t = c.kids.first.kids;
    final i = t.first.tag == 0xa0 ? 1 : 0;
    final issuer = t[i + 2], when = t[i + 3], subject = t[i + 4];
    return (
      info: KeyInfo(
        _name(subject),
        _name(issuer),
        when.kids[0].time,
        when.kids[1].time,
      ),
      subject: base64Encode(subject.whole),
      issuer: base64Encode(issuer.whole),
    );
  }

  final all = [for (final c in certs) read(c)];
  if (all.isEmpty) throw const KeyUnread();
  return all
      .firstWhere(
        (c) => !all.any((o) => o != c && o.issuer == c.subject),
        orElse: () => all.first,
      )
      .info;
}

String _name(_Der name) {
  final parts = <String, String>{};
  for (final set in name.kids) {
    for (final p in set.kids) {
      parts.putIfAbsent(p.kids[0].oid, () => p.kids[1].text.trim());
    }
  }
  return parts['2.5.4.3'] ?? parts['2.5.4.10'] ?? '';
}

// ---------------------------------------------------------------- PKCS#12

const _data = '1.2.840.113549.1.7.1';
const _encrypted = '1.2.840.113549.1.7.6';

List<_Der> _pfx(_Der top, String password) {
  final safe = top.kids[1];
  if (safe.kids[0].oid != _data) throw const KeyUnread();
  final content = safe.kids[1].kids.first.octets;
  // No password at all may be written in two ways.
  final words = [_bmp(password), if (password.isEmpty) Uint8List(0)];
  var word = words.first;
  if (top.kids.length > 2) {
    bool? fits;
    for (final w in words) {
      fits = _macFits(top.kids[2], content, w);
      if (fits ?? false) word = w;
      if (fits != false) break;
    }
    if (fits == false) throw const KeyPassword();
  }
  final certs = <_Der>[];
  for (final part in _Der.read(content).kids) {
    final Uint8List open;
    switch (part.kids[0].oid) {
      case _data:
        open = part.kids[1].kids.first.octets;
      case _encrypted:
        // EncryptedData: version, then what it is, how it is closed, bytes.
        final e = part.kids[1].kids.first.kids[1].kids;
        final sealed = e[2].tag == 0xa0 ? e[2].kids.first.octets : e[2].octets;
        open = _unseal(e[1], sealed, password, word);
      default:
        continue;
    }
    _bags(_Der.read(open), certs);
  }
  return certs;
}

void _bags(_Der list, List<_Der> out) {
  for (final bag in list.kids) {
    final inside = bag.kids[1].kids.first;
    switch (bag.kids[0].oid) {
      case '1.2.840.113549.1.12.10.1.3':
        if (inside.kids[0].oid == '1.2.840.113549.1.9.22.1') {
          out.add(_Der.read(inside.kids[1].kids.first.octets));
        }
      case '1.2.840.113549.1.12.10.1.6':
        _bags(inside, out);
    }
  }
}

/// The password as this format wants it: two bytes a letter, two at the end.
Uint8List _bmp(String s) {
  final out = Uint8List(s.length * 2 + 2);
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    out[i * 2] = c >> 8;
    out[i * 2 + 1] = c & 255;
  }
  return out;
}

Digest? _digest(String oid) => switch (oid) {
  '1.3.14.3.2.26' => SHA1Digest(),
  '2.16.840.1.101.3.4.2.4' => SHA224Digest(),
  '2.16.840.1.101.3.4.2.1' => SHA256Digest(),
  '2.16.840.1.101.3.4.2.2' => SHA384Digest(),
  '2.16.840.1.101.3.4.2.3' => SHA512Digest(),
  _ => null,
};

/// Null: not known how to check.
bool? _macFits(_Der mac, Uint8List content, Uint8List word) {
  final d = _digest(mac.kids[0].kids[0].kids[0].oid);
  if (d == null) return null;
  final want = mac.kids[0].kids[1].octets;
  final gen = PKCS12ParametersGenerator(d)
    ..init(
      word,
      mac.kids[1].octets,
      mac.kids.length > 2 ? mac.kids[2].number : 1,
    );
  final h = HMac(_digest(mac.kids[0].kids[0].kids[0].oid)!, _block(d))
    ..init(gen.generateDerivedMacParameters(d.digestSize));
  final got = h.process(content);
  if (got.length != want.length) return false;
  for (var i = 0; i < got.length; i++) {
    if (got[i] != want[i]) return false;
  }
  return true;
}

int _block(Digest d) => d.digestSize > 32 ? 128 : 64;

Uint8List _unseal(_Der how, Uint8List b, String password, Uint8List word) {
  final oid = how.kids[0].oid, p = how.kids[1].kids;
  final BlockCipher engine;
  final ParametersWithIV key;
  if (oid == '1.2.840.113549.1.5.13') {
    // The newer way: how the key is made of the password, then the cipher.
    final kdf = p[0].kids, cipher = p[1].kids;
    if (kdf[0].oid != '1.2.840.113549.1.5.12') throw const KeyUnread();
    final k = kdf[1].kids;
    final prf = k.last.tag == 0x30
        ? switch (k.last.kids[0].oid) {
            '1.2.840.113549.2.7' => SHA1Digest(),
            '1.2.840.113549.2.8' => SHA224Digest(),
            '1.2.840.113549.2.9' => SHA256Digest(),
            '1.2.840.113549.2.10' => SHA384Digest(),
            '1.2.840.113549.2.11' => SHA512Digest(),
            _ => throw const KeyUnread(),
          }
        : SHA1Digest();
    final (size, make) = switch (cipher[0].oid) {
      '2.16.840.1.101.3.4.1.2' => (16, AESEngine.new),
      '2.16.840.1.101.3.4.1.22' => (24, AESEngine.new),
      '2.16.840.1.101.3.4.1.42' => (32, AESEngine.new),
      '1.2.840.113549.3.7' => (24, DESedeEngine.new),
      _ => throw const KeyUnread(),
    };
    engine = make();
    final gen = PBKDF2KeyDerivator(HMac(prf, _block(prf)))
      ..init(Pbkdf2Parameters(k[0].octets, k[1].number, size));
    key = ParametersWithIV(
      KeyParameter(gen.process(utf8.encode(password))),
      cipher[1].octets,
    );
  } else {
    final (size, make) = switch (oid) {
      '1.2.840.113549.1.12.1.3' => (24, DESedeEngine.new),
      '1.2.840.113549.1.12.1.4' => (16, DESedeEngine.new),
      '1.2.840.113549.1.12.1.5' => (16, RC2Engine.new),
      '1.2.840.113549.1.12.1.6' => (5, RC2Engine.new),
      _ => throw const KeyUnread(),
    };
    engine = make();
    final gen = PKCS12ParametersGenerator(SHA1Digest())
      ..init(word, p[0].octets, p[1].number);
    key = gen.generateDerivedParametersWithIV(size, 8);
  }
  final c = CBCBlockCipher(engine)..init(false, key);
  if (b.isEmpty || b.length % c.blockSize != 0) throw const KeyUnread();
  final out = Uint8List(b.length);
  for (var i = 0; i < b.length; i += c.blockSize) {
    c.processBlock(b, i, out, i);
  }
  final pad = out.last;
  if (pad == 0 || pad > c.blockSize || out[0] != 0x30) {
    throw const KeyPassword();
  }
  return Uint8List.sublistView(out, 0, out.length - pad);
}
