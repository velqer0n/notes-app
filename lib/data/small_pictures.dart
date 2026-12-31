/// Small copies of photos for lists and grids: made once, kept sealed beside
/// the previews of videos and made again when missing, so that no backup
/// carries them. The photos themselves are not touched.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import '../core/avif.dart';
import '../core/image_size.dart';
import 'vault.dart';

/// [small] is the size of a small copy, null for the photo itself.
typedef Picture = ({Uint8List bytes, (int, int)? small});

class _Gone implements Exception {
  const _Gone();
}

class _Ask {
  final List<bool Function()?> wanted = [];
  final done = Completer<Picture>();
  bool get live => wanted.any((w) => w == null || w());
}

class SmallPictures {
  SmallPictures._(this._v);
  final Vault _v;

  static final _all = Expando<SmallPictures>();
  static SmallPictures of(Vault v) => _all[v] ??= SmallPictures._(v);

  /// The shorter side: enough for a third of the width of a phone.
  static const side = 480;

  /// Photos lighter than this are shown as they are.
  static const light = 220 << 10;

  /// Asked for by tiles, the newest last; two are made at once.
  final _asked = <String, _Ask>{};
  final _going = <String, _Ask>{};

  /// Moving ones, or not smaller when made small: always shown whole.
  final _whole = <String>{};

  Picture _asSmall(Uint8List b) => (bytes: b, small: imageSize(b));

  /// The picture [id], small when it is a heavy one. A tile that is gone
  /// ([wanted]) does not hold up those on the screen.
  Future<Picture> read(String id, {bool Function()? wanted}) async {
    if (_v.smallReady(id) case final b?) return _asSmall(b);
    if (_whole.contains(id) || _v.fileLength(id) <= light) {
      return (bytes: await drawable(await _v.readAttachment(id)), small: null);
    }
    if (await _v.readSmall(id) case final b?) return _asSmall(b);
    final ask = _going[id] ?? _asked.remove(id) ?? _Ask();
    ask.wanted.add(wanted);
    if (!_going.containsKey(id)) _asked[id] = ask;
    _next();
    try {
      return await ask.done.future;
    } on _Gone {
      // Another tile came for it just as it was given up.
      if (wanted == null || wanted()) return read(id, wanted: wanted);
      rethrow;
    }
  }

  void _next() {
    while (_going.length < 2 && _asked.isNotEmpty) {
      // The newest is what is on the screen now.
      final id = _asked.keys.last;
      final ask = _asked.remove(id)!;
      _going[id] = ask;
      unawaited(
        _make(id, ask)
            .then(ask.done.complete, onError: ask.done.completeError)
            .whenComplete(() {
              _going.remove(id);
              _next();
            }),
      );
    }
  }

  Future<Picture> _make(String id, _Ask ask) async {
    if (_v.isDisposed || !ask.live) {
      // Nobody looks at it: made when it is seen.
      ask.done.future.ignore();
      throw const _Gone();
    }
    Uint8List? b;
    try {
      b = await _v.makeSmall(id, shrink);
    } catch (_) {
      // Not a picture, or spoiled: the whole one says what is wrong.
    }
    if (b != null) return _asSmall(b);
    _whole.add(id);
    return (bytes: await drawable(await _v.readAttachment(id)), small: null);
  }

  /// Makes the missing ones of [ids] one after another while the phone has
  /// nothing else to do ([quiet]); [stopped] ends it.
  Future<int> fill(
    Iterable<String> ids, {
    required Future<void> Function() quiet,
    required bool Function() stopped,
  }) async {
    var made = 0;
    for (final id in ids) {
      if (stopped() || _v.isDisposed) break;
      if (_whole.contains(id) ||
          _v.fileLength(id) <= light ||
          _v.hasSmall(id)) {
        continue;
      }
      await quiet();
      if (stopped() || _v.isDisposed) break;
      try {
        final b = await _v.makeSmall(id, shrink);
        b == null ? _whole.add(id) : made++;
      } catch (_) {
        _whole.add(id);
      }
    }
    return made;
  }

  /// [b] made small; null when it moves or would hardly get lighter.
  static Future<Uint8List?> shrink(Uint8List b) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(await drawable(b));
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        // A long strip must not stay huge.
        final by = math.min(
          math.min(1, side / math.min(w, h)),
          2400 / math.max(w, h),
        );
        return ui.TargetImageSize(
          width: math.max(1, (w * by).round()),
          height: math.max(1, (h * by).round()),
        );
      },
    );
    final Uint8List rgba;
    final int w, h;
    try {
      if (codec.frameCount > 1) return null;
      final im = (await codec.getNextFrame()).image;
      (w, h) = (im.width, im.height);
      final d = await im.toByteData();
      im.dispose();
      if (d == null) return null;
      rgba = d.buffer.asUint8List();
    } finally {
      codec.dispose();
    }
    final out = await _pack(rgba, w, h);
    return out.length < b.length * 0.8 ? out : null;
  }

  static Future<Uint8List> _pack(Uint8List rgba, int w, int h) =>
      Isolate.run(() {
        final m = img.Image.fromBytes(
          width: w,
          height: h,
          bytes: rgba.buffer,
          numChannels: 4,
        );
        // See-through ones keep it.
        for (var i = 3; i < rgba.length; i += 4) {
          if (rgba[i] != 255) return img.encodePng(m, level: 4);
        }
        return img.encodeJpg(m, quality: 84);
      });
}
