import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../data/models.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';

import 'photo_paint.dart';
import 'sound_edit.dart';
import 'sound_engine.dart';
import 'sound_store.dart';
import 'video_edit.dart';
import 'video_paint.dart';

/// A stretch of a file turned backwards.
typedef Turned = ({File file, int from, int to});

/// The files a video editor works on, unpacked into a folder of its own that
/// goes away with it.
class VideoStore {
  final Vault vault;
  final PlatformServices services;

  /// The sounds of the videos, and the music.
  final SoundStore sound;
  final infos = <String, VideoInfo>{};
  final files = <String, File>{};
  final photos = <String, ui.Image>{};
  final _photoFiles = <String, File>{};
  final _turned = <String, List<Turned>>{};
  bool _closed = false;

  VideoStore(this.vault, this.services) : sound = SoundStore(vault, services);

  Future<Directory> dir() => sound.dir();
  Future<File> fresh(String ext) async =>
      File('${(await dir()).path}/${newId()}$ext');

  /// Longest side of a photo among the clips.
  static const photoSide = 2560;

  /// Unpacks the stored file [id] as [key]; false: cannot be opened.
  Future<bool> load(String key, String id, {bool photo = false}) async {
    if (has(key)) return true;
    final f = await fresh('');
    if (photo) {
      // One the phone cannot draw comes as one it can.
      await f.writeAsBytes(await vault.readAttachment(id));
    } else {
      await vault.exportAttachment(id, f);
    }
    return loadFile(key, f, photo: photo);
  }

  bool has(String key) => infos.containsKey(key) || photos.containsKey(key);

  /// Takes [f] over: it goes away with the others.
  Future<bool> loadFile(String key, File f, {bool photo = false}) async {
    if (photo) {
      try {
        photos[key] = await PhotoRenderer.decode(
          await f.readAsBytes(),
          side: photoSide,
        );
      } catch (_) {
        return false;
      } finally {
        if (await f.exists()) await f.delete();
      }
      return !_closed;
    }
    final i = await services.videoInfo(f.path);
    if (i == null || i.us < 1000 || i.width < 2 || i.height < 2) {
      if (await f.exists()) await f.delete();
      return false;
    }
    infos[key] = i;
    files[key] = f;
    if (i.sound) await sound.loadFile(key, f);
    return !_closed;
  }

  bool heard(String src) => sound.sounds.containsKey(src);

  int lengthOf(String src) => samplesOf(infos[src]?.us ?? 0);

  ui.Size sizeOf(Clip c) {
    final p = photos[c.src], i = infos[c.src];
    return c.photo && p != null
        ? ui.Size(p.width.toDouble(), p.height.toDouble())
        : i != null
        ? ui.Size(i.width.toDouble(), i.height.toDouble())
        : const ui.Size(16, 9);
  }

  /// The picture of a photo clip as a file.
  Future<File> photoFile(String key) async {
    final had = _photoFiles[key];
    if (had != null) return had;
    final f = await fresh('.png');
    await writePng(photos[key]!, f);
    return _photoFiles[key] = f;
  }

  static Future<void> writePng(ui.Image img, File to) async {
    final b = await img.toByteData(format: ui.ImageByteFormat.png);
    await to.writeAsBytes(b!.buffer.asUint8List(), flush: true);
  }

  // ------------------------------------------------------------ backwards

  /// The turned file that has all of [c]; null: it has to be made.
  Turned? turnedOf(Clip c) {
    for (final t in _turned[c.src] ?? const <Turned>[]) {
      if (t.from <= c.from && t.to >= c.to) return t;
    }
    return null;
  }

  bool needsTurn(Clip c) => c.back && !c.photo && turnedOf(c) == null;

  /// 'ok', 'stopped' or what went wrong.
  Future<String> turn(Clip c) async {
    if (!needsTurn(c)) return 'ok';
    final i = infos[c.src]!;
    final out = await fresh('.mp4');
    final side = math.min(i.width, i.height);
    final small = side > 1080 ? 1080 : 0;
    final k = small == 0 ? 1.0 : small / side;
    // Every frame stands on its own: much bigger than usual.
    final bits = i.width * i.height * k * k * math.min(i.fps, 60) * 0.35;
    final r = await services.videoReverse(
      files[c.src]!.path,
      out,
      from: usOf(c.from),
      to: usOf(c.to),
      side: small,
      bits: bits.clamp(4e6, 80e6).round(),
    );
    if (r == 'ok') {
      _turned.putIfAbsent(c.src, () => []).add((
        file: out,
        from: c.from,
        to: c.to,
      ));
    } else if (await out.exists()) {
      await out.delete();
    }
    return r;
  }

  /// The file and the place in it, in samples, for the place [at] of the
  /// file of [c]; null: not ready.
  ({File file, int at})? placeOf(Clip c, int at) {
    if (!c.back) {
      final f = files[c.src];
      return f == null ? null : (file: f, at: at);
    }
    final t = turnedOf(c);
    return t == null ? null : (file: t.file, at: t.to - at);
  }

  // --------------------------------------------------------------- frames

  final _frames = <String, Future<ui.Image?>>{};

  /// The frame of a file at [at], in full size.
  Future<ui.Image?> frame(Clip c, int at) {
    if (c.photo) return Future.value(photos[c.src]);
    final len = lengthOf(c.src);
    final ms =
        (at.clamp(0, math.max(0, len - soundRate ~/ 30)) * 1000) ~/ soundRate;
    final key = '${c.src} $ms';
    if (_frames.length > 12 && !_frames.containsKey(key)) {
      _frames.remove(_frames.keys.first);
    }
    return _frames.putIfAbsent(key, () async {
      try {
        final f = await fresh('.jpg');
        final ok = await services.videoFrame(
          files[c.src]!.path,
          Duration(milliseconds: ms),
          f,
        );
        if (!ok || _closed) return null;
        final img = await PhotoRenderer.decode(await f.readAsBytes());
        await f.delete();
        return img;
      } catch (_) {
        return null;
      }
    });
  }

  /// The last frame seen of [c].
  Future<ui.Image?> lastFrame(Clip c) =>
      frame(c, c.back ? c.from : c.to - soundRate ~/ 30);

  /// Pictures of the strip, one for each second, asked for in small lots.
  final _thumbs = <String, Map<int, ui.Image>>{};
  final _asked = <String, Set<int>>{};
  void Function()? onThumbs;
  Future<void> _thumbWork = Future.value();

  static const thumbHeight = 96;

  /// The nearest picture there is for the second [s] of [src].
  ui.Image? thumb(String src, int s) {
    final p = photos[src];
    if (p != null) return p;
    final all = _thumbs[src];
    if (all?[s] case final t?) return t;
    if (!_closed && infos.containsKey(src)) {
      final asked = _asked.putIfAbsent(src, () => {});
      if (asked.add(s)) {
        final lot = _next.putIfAbsent(src, () => []);
        lot.add(s);
        if (lot.length == 1) scheduleMicrotask(() => _askThumbs(src));
      }
    }
    if (all == null || all.isEmpty) return null;
    final near = all.keys.reduce(
      (a, b) => (a - s).abs() <= (b - s).abs() ? a : b,
    );
    return all[near];
  }

  final _next = <String, List<int>>{};

  void _askThumbs(String src) {
    final all = _next.remove(src) ?? const [];
    for (var i = 0; i < all.length; i += 6) {
      final lot = all.sublist(i, math.min(i + 6, all.length));
      _thumbWork = _thumbWork.then((_) async {
        if (_closed) return;
        try {
          final d = await Directory('${(await dir()).path}/${newId()}')
              .create();
          final us = infos[src]!.us;
          final ms = {
            for (final s in lot) s: math.min(s * 1000 + 300, us ~/ 1000 - 1),
          };
          await services.videoStrip(
            files[src]!.path,
            ms.values.toList(),
            height: thumbHeight,
            dir: d,
          );
          for (final e in ms.entries) {
            final f = File('${d.path}/${e.value}.jpg');
            if (_closed || !await f.exists()) continue;
            _thumbs.putIfAbsent(src, () => {})[e.key] =
                await PhotoRenderer.decode(await f.readAsBytes());
          }
          await d.delete(recursive: true);
          if (!_closed) onThumbs?.call();
        } catch (_) {
          // The strip stays without some pictures.
        }
      });
    }
  }

  Future<void> close() async {
    _closed = true;
    onThumbs = null;
    await services.videoStop();
    await _thumbWork;
    await sound.close();
  }
}

/// What the saved file is to be.
class MakeOptions {
  /// The shorter side.
  final int side;

  /// Bits for a pixel of a frame; 0: as good as the videos themselves are.
  final double quality;

  /// Smaller files; a few old devices do not play them.
  final bool hevc;
  const MakeOptions({
    required this.side,
    this.quality = 0.12,
    this.hevc = false,
  });
}

/// What goes wrong while a video is made.
class MakeFailed implements Exception {
  final String why;
  const MakeFailed(this.why);
  @override
  String toString() => why;
}

/// Makes the file of an edit.
class VideoMaker {
  final VideoStore store;
  final VideoPaint paint;
  final VideoEdit edit;
  final MakeOptions options;
  final void Function(String what, double? part) onProgress;
  final _stop = Completer<void>();
  VideoMaker(this.store, this.paint, this.edit, this.options, this.onProgress);

  PlatformServices get _s => store.services;

  bool get stopped => _stop.isCompleted;

  void stop() {
    if (!_stop.isCompleted) _stop.complete();
    unawaited(_s.videoStop());
    unawaited(_s.soundStop());
  }

  ui.Size get size => edit.outSize(store.sizeOf, options.side);

  double get fps {
    var f = 0.0;
    for (final c in edit.line) {
      if (!c.photo) f = math.max(f, store.infos[c.src]?.fps ?? 0);
    }
    return f == 0 ? 30 : f.clamp(12, 60);
  }

  /// Packing it anew always loses a little: twice what the source spends on
  /// the same piece of a frame leaves nothing of it to be seen.
  int? get _asSource {
    final s = size;
    var most = 0.0;
    for (final c in edit.line) {
      final i = store.infos[c.src];
      if (c.photo || i == null || i.bits <= 0) continue;
      final k = s.width * s.height / (i.width * i.height);
      most = math.max(most, i.bits * k.clamp(0.25, 1.5) * 2);
    }
    return most == 0 ? null : most.clamp(2e6, 80e6).round();
  }

  int get bits {
    if (options.quality == 0) {
      if (_asSource case final b?) return b;
    }
    final s = size;
    var b =
        s.width *
        s.height *
        fps *
        (options.quality == 0 ? 0.25 : options.quality);
    // No use in many more than the videos had themselves.
    var had = 0.0;
    var photo = false;
    for (final c in edit.line) {
      photo |= c.photo;
      final i = store.infos[c.src];
      if (i != null && i.bits > 0) {
        final k = s.width * s.height / (i.width * i.height);
        had = math.max(had, i.bits * math.max(1, k) * 1.4);
      }
    }
    if (had > 0 && !photo) b = math.min(b, had);
    if (options.hevc) b *= 0.65;
    return b.clamp(600000, 60000000).round();
  }

  /// About how many bytes the file will be.
  int get weight =>
      ((bits + (_loud ? 192000 : 0)) / 8 * (edit.length / soundRate)).round();

  bool get _loud =>
      edit.music.isNotEmpty ||
      edit.line.any((c) => !c.photo && c.volume > 0 && store.heard(c.src));

  /// Follows the phone's own work.
  Future<String> _follow(String what, Future<String> work) async {
    final t = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      final p = await _s.videoProgress();
      if (!_stop.isCompleted) onProgress(what, p);
    });
    try {
      return await work;
    } finally {
      t.cancel();
    }
  }

  /// Draws what lies over the frames; the spec for the phone. False: given
  /// up.
  Future<List<Map<String, Object?>>> _covers(Directory d) async {
    final out = <Map<String, Object?>>[];
    final s = size;
    for (final (n, c) in coversOf(edit).indexed) {
      final r = paint.boundsOf(c, s);
      if (r.isEmpty) continue;
      ui.Image? still;
      ColorTable? table;
      if (c.still != null) {
        final clip = edit.line[c.still!];
        still = await store.lastFrame(clip);
        if (!VideoPaint.plain(clip.look).isPlain) {
          table = await paint.tableOf(clip.look);
        }
        if (still == null) continue;
      }
      // A plain colour is one dot, stretched.
      final flat = c.color != null;
      final w = flat ? 2 : r.width.round(), h = flat ? 2 : r.height.round();
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec);
      if (!flat) canvas.translate(-r.left, -r.top);
      paint.cover(canvas, s, c, (canvas, i) {
        paint.frame(canvas, s, edit.line[i], still!, table);
      });
      final pic = rec.endRecording();
      final img = await pic.toImage(w, h);
      pic.dispose();
      final f = File('${d.path}/over_$n.png');
      await VideoStore.writePng(img, f);
      img.dispose();
      out.add({
        'path': f.path,
        'x': r.center.dx,
        'y': r.center.dy,
        'from': usOf(c.from),
        'to': usOf(c.to),
        'up': usOf(c.up),
        'down': usOf(c.down),
        'slides': c.slides,
        'whole': flat,
      });
    }
    return out;
  }

  Future<Map<String, Object?>> _clip(Clip c, Directory d, int n) async {
    String? look;
    if (!VideoPaint.plain(c.look).isPlain) {
      final t = await paint.tableOf(c.look);
      look = '${d.path}/look_$n.png';
      await VideoStore.writePng(t.image, File(look));
    }
    final place = c.photo
        ? (file: await store.photoFile(c.src), at: 0)
        : store.placeOf(c, c.back ? c.to : c.from)!;
    return {
      'path': place.file.path,
      'photo': c.photo,
      'from': usOf(place.at),
      'to': usOf(place.at + c.to - c.from),
      'fps': store.infos[c.src]?.fps ?? 30.0,
      'speeds': [
        for (final p in c.stretches) [usOf(p.to - p.from), p.speed],
      ],
      'turns': c.turns,
      'flip': c.flip,
      'crop': [c.crop.left, c.crop.top, c.crop.right, c.crop.bottom],
      'look': look,
      'fill': c.fill,
    };
  }

  /// Makes the video into [out]; false: it was given up.
  Future<bool> make(File out, {bool silent = false}) async {
    final d = await Directory('${(await store.dir()).path}/${newId()}')
        .create();
    try {
      String? wav;
      if (_loud && !silent) {
        onProgress('Свожу звук…', 0);
        wav = '${d.path}/sound.wav';
        final ok = await renderSound(
          edit.sound(store.heard),
          store.sound.sources,
          wav,
          wav: true,
          stop: _stop.future,
          onProgress: (p) => onProgress('Свожу звук…', p),
        );
        if (!ok) return false;
      }
      for (final c in edit.line) {
        if (!store.needsTurn(c)) continue;
        final r = await _follow('Готовлю обратный ход…', store.turn(c));
        if (_stop.isCompleted) return false;
        if (r != 'ok') throw MakeFailed(r);
      }
      onProgress('Готовлю кадры…', null);
      final s = size;
      final spec = {
        'w': s.width.round(),
        'h': s.height.round(),
        'fps': fps.round(),
        'bits': bits,
        'hevc': options.hevc,
        'sound': wav,
        'clips': [for (final (i, c) in edit.line.indexed) await _clip(c, d, i)],
        'covers': await _covers(d),
      };
      if (_stop.isCompleted) return false;
      onProgress('Собираю видео…', 0);
      final r = await _follow('Собираю видео…', _s.videoMake(spec, out));
      if (r == 'stopped' || _stop.isCompleted) return false;
      if (r != 'ok') {
        final free = await _s.freeSpace();
        throw MakeFailed(free != null && free < (1 << 24) ? 'No space' : r);
      }
      return true;
    } finally {
      await d.delete(recursive: true);
    }
  }

  /// The frame at [t] just as it would be saved.
  Future<ui.Image?> still(int t) async {
    final i = edit.clipAt(t), c = edit.line[i];
    final at = c.photo ? 0 : c.seen(t - edit.starts[i]).at;
    final img = await store.frame(c, c.back ? at - 1 : at);
    if (img == null) return null;
    final s = size;
    final tables = <int, ColorTable?>{};
    final stills = <int, ui.Image>{};
    Future<void> ready(int k) async {
      final look = edit.line[k].look;
      tables[k] = VideoPaint.plain(look).isPlain
          ? null
          : await paint.tableOf(look);
    }

    await ready(i);
    final covers = coversOf(edit);
    for (final x in covers) {
      if (x.still == null || x.seen(t) <= 0) continue;
      final f = await store.lastFrame(edit.line[x.still!]);
      if (f != null) stills[x.still!] = f;
      await ready(x.still!);
    }
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    canvas.drawRect(
      ui.Offset.zero & s,
      ui.Paint()..color = const ui.Color(0xFF000000),
    );
    paint.frame(canvas, s, c, img, tables[i]);
    paint.covers(canvas, s, covers, t, (canvas, k) {
      final f = stills[k];
      if (f != null) paint.frame(canvas, s, edit.line[k], f, tables[k]);
    });
    final pic = rec.endRecording();
    final res = await pic.toImage(s.width.round(), s.height.round());
    pic.dispose();
    return res;
  }
}
