/// Stories voiced beforehand: every phrase made once, packed small and kept
/// encrypted, so that listening needs no computing. Not in backups: it can
/// be made again.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../data/models.dart';
import '../data/speech.dart';
import '../data/story.dart';
import '../data/vault.dart';
import 'background_work.dart';
import 'platform_services.dart';
import 'read_aloud.dart';
import 'voice_store.dart';

/// How a phrase sounds: when anything of it changes, it is made again.
String voicedKey(Phrase p, Cast cast) {
  final role = cast.roleOf(p.who, her: p.her, part: p.partId);
  final voice = VoiceStore.instance.orOther(
    role.voice,
    her: cast.byId(p.who)?.her ?? p.her,
  );
  final what =
      '${p.say}|$voice|${role.speed}|${role.pitch}|${p.mood.name}|${p.gap}';
  // FNV-1a in 64 bits, enough to tell the phrases of a story apart.
  var h = 0xcbf29ce484222325;
  for (final b in utf8.encode(what)) {
    h = (h ^ b) * 0x100000001b3;
  }
  return '${h.toRadixString(36)}_${what.length}';
}

/// The phrases of one story kept in a file: pieces one after another, and
/// an index beside it of where each is.
class VoicedPack {
  final Vault vault;
  final File file;
  final File index;

  /// Key → (offset, length, how long it sounds in ms).
  final Map<String, (int, int, int)> pieces;
  VoicedPack._(this.vault, this.file, this.index, this.pieces);

  static Directory folder(Vault v) => Directory('${v.store.root.path}/voiced');

  static Future<VoicedPack> open(Vault v, String nodeId) async {
    final d = folder(v).path;
    final file = File('$d/$nodeId.pack'), index = File('$d/$nodeId.idx');
    final pieces = <String, (int, int, int)>{};
    try {
      if (await index.exists() && await file.exists()) {
        final size = await file.length();
        final j = jsonDecode(
          await v.cipher.decryptString(await index.readAsBytes()),
        );
        for (final MapEntry(:key, :value) in (j as Map).entries) {
          final [at as int, n as int, ms as int] = value as List;
          if (at + n <= size) pieces['$key'] = (at, n, ms);
        }
      }
    } catch (_) {
      // Spoiled: made anew.
    }
    return VoicedPack._(v, file, index, pieces);
  }

  Future<Uint8List?> read(String key) async {
    final p = pieces[key];
    if (p == null) return null;
    try {
      final f = await file.open();
      try {
        await f.setPosition(p.$1);
        return await vault.cipher.decrypt(await f.read(p.$2));
      } finally {
        await f.close();
      }
    } catch (_) {
      pieces.remove(key);
      return null;
    }
  }

  Future<void> add(String key, List<int> sound, int ms) async {
    final b = await vault.cipher.encrypt(sound);
    await file.parent.create(recursive: true);
    final f = await file.open(mode: FileMode.append);
    try {
      final at = await f.length();
      await f.writeFrom(b);
      pieces[key] = (at, b.length, ms);
    } finally {
      await f.close();
    }
  }

  Future<void> keep() async {
    if (pieces.isEmpty) return;
    final b = await vault.cipher.encryptString(
      jsonEncode({
        for (final MapEntry(:key, :value) in pieces.entries)
          key: [value.$1, value.$2, value.$3],
      }),
    );
    await index.parent.create(recursive: true);
    final t = File('${index.path}.part');
    await t.writeAsBytes(b, flush: true);
    await t.rename(index.path);
  }

  /// Sounds not in [keys] any more go, when they take a notable share.
  Future<void> tidy(Set<String> keys) async {
    pieces.removeWhere((k, _) => !keys.contains(k));
    if (!await file.exists()) return;
    final live = pieces.values.fold(0, (a, p) => a + p.$2);
    if (await file.length() - live > live ~/ 5) {
      final t = File('${file.path}.part');
      final from = await file.open();
      final to = await t.open(mode: FileMode.write);
      final moved = <String, (int, int, int)>{};
      var at = 0;
      try {
        for (final MapEntry(:key, :value) in pieces.entries) {
          await from.setPosition(value.$1);
          await to.writeFrom(await from.read(value.$2));
          moved[key] = (at, value.$2, value.$3);
          at += value.$2;
        }
      } finally {
        await from.close();
        await to.close();
      }
      // A stop between the two leaves an index that does not fit: then the
      // pieces do not open, and are made anew.
      await t.rename(file.path);
      pieces
        ..clear()
        ..addAll(moved);
    }
    await keep();
  }

  static Future<void> drop(Vault v, String nodeId) async {
    for (final e in ['pack', 'idx']) {
      final f = File('${folder(v).path}/$nodeId.$e');
      if (await f.exists()) await f.delete();
    }
  }

  /// Story → bytes, the biggest first; those of deleted notes go.
  static Future<List<(String, int)>> all(Vault v) async {
    final d = folder(v);
    if (!await d.exists()) return const [];
    final out = <(String, int)>[];
    await for (final f in d.list()) {
      if (f is! File || !f.path.endsWith('.pack')) continue;
      final id = f.uri.pathSegments.last.replaceAll('.pack', '');
      if (v.get(id) == null) {
        await drop(v, id);
      } else {
        out.add((id, await f.length()));
      }
    }
    return out..sort((a, b) => b.$2.compareTo(a.$2));
  }
}

/// What of a story is ready.
typedef VoicedState = ({int ready, int all, int bytes, Duration sound});

Future<VoicedState> voicedState(Vault v, Node node) async {
  final book = await phrasesOfNode(v, node);
  final pack = await VoicedPack.open(v, node.id);
  var ready = 0, bytes = 0, ms = 0;
  final seen = <String>{};
  for (final p in book.$1) {
    final key = voicedKey(p, book.$2);
    if (pack.pieces[key] case final x?) {
      ready++;
      // The same words said twice are kept once.
      if (seen.add(key)) bytes += x.$2;
      ms += x.$3;
    }
  }
  return (
    ready: ready,
    all: book.$1.length,
    bytes: bytes,
    sound: Duration(milliseconds: ms),
  );
}

/// The work of voicing beforehand; one at a time.
class Voicing {
  Voicing._();
  static final instance = Voicing._();

  WorkTask? task;
  bool get running => task?.running ?? false;
  bool _stop = false;
  Completer<void>? _done;

  /// Voices what is not ready in [stories]; stopped at any moment, it goes
  /// on from there next time. True when all is ready.
  Future<bool> make(
    PlatformServices s,
    Vault v,
    List<Node> stories, {
    required String title,
  }) async {
    if (running) return false;
    _stop = false;
    final work = BackgroundWork.instance;
    final t = task = work.start(
      s,
      'Озвучка: $title',
      onStop: () => _stop = true,
      beforeRetry: () => _stop = false,
    );
    final done = _done = Completer<void>();
    v.beforeClose.add(halt);
    final r = ReadAloud.instance..holdEngine();
    var made = 0, all = 0, had = 0;
    String? bad;
    final d = Directory('${(await s.tempDir()).path}_voiced');
    try {
      await d.create(recursive: true);
      work.update(t, line: 'Считаю фразы…');
      final jobs = <(Node, List<Phrase>, Cast)>[];
      for (final n in stories) {
        if (_stop) break;
        await gatherCast(v, n);
        final (phrases, cast) = await phrasesOfNode(v, n);
        jobs.add((n, phrases, cast));
        all += phrases.length;
      }
      final watch = Stopwatch()..start();
      for (final (n, phrases, cast) in jobs) {
        if (_stop) break;
        final pack = await VoicedPack.open(v, n.id);
        var unsaved = 0;
        // From where the reader is, then what is before it.
        final at = placeOf(n);
        final from = at == null
            ? 0
            : phrases.indexWhere((p) => p.partId == at.part).clamp(0, 1 << 30);
        try {
          for (var k = 0; k < phrases.length; k++) {
            if (_stop) break;
            final p = phrases[(from + k) % phrases.length];
            final key = voicedKey(p, cast);
            if (pack.pieces.containsKey(key)) {
              had++;
              continue;
            }
            if (made % 20 == 0) {
              final free = await s.freeSpace();
              if (free != null && free < 300 << 20) {
                bad = 'мало места на телефоне';
                _stop = true;
                break;
              }
            }
            final wav = await r.phraseWav(p, cast);
            final (bytes, ms) = await _small(s, d, wav, r.soundRate);
            await pack.add(key, bytes, ms);
            made++;
            if (++unsaved >= 20) {
              await pack.keep();
              unsaved = 0;
            }
            final left = all - had - made;
            final sec = watch.elapsedMilliseconds / 1000 / made * left;
            work.update(
              t,
              line:
                  '${stories.length > 1 ? '${n.displayTitle}: ' : ''}'
                  '${had + made} из $all'
                  '${made < 5 ? '' : ' · ещё ${_time(sec)}'}',
              progress: (had + made) / all,
            );
          }
          if (!_stop) {
            await pack.tidy({for (final p in phrases) voicedKey(p, cast)});
          }
        } finally {
          if (unsaved > 0) await pack.keep();
        }
      }
    } catch (_) {
      bad ??= 'голос не ответил';
    } finally {
      r.releaseEngine();
      v.beforeClose.remove(halt);
      try {
        await d.delete(recursive: true);
      } catch (_) {}
      if (!done.isCompleted) done.complete();
    }
    final ok = bad == null && !_stop;
    work.finish(
      t,
      result: ok
          ? 'Готово, можно слушать'
          : '${bad ?? 'Остановлено'}: готово ${had + made} из $all, '
                'остальное — в другой раз',
      failed: bad != null,
    );
    return ok;
  }

  /// The vault is being locked: the phrase being made is the last.
  Future<void> halt() async {
    _stop = true;
    await _done?.future;
  }

  static String _time(double s) => s < 90
      ? '${s.ceil()} с'
      : s < 5400
      ? '${(s / 60).ceil()} мин'
      : '${(s / 3600).toStringAsFixed(1).replaceAll('.', ',')} ч';

  /// The sound packed as .m4a; as it is when the phone cannot.
  static Future<(List<int>, int)> _small(
    PlatformServices s,
    Directory d,
    Uint8List wav,
    int rate,
  ) async {
    final ms = (wav.length - 44) ~/ 2 * 1000 ~/ rate;
    final raw = File('${d.path}/a.pcm'), out = File('${d.path}/a.m4a');
    await raw.writeAsBytes(Uint8List.sublistView(wav, 44));
    if (await s.soundEncode(raw, out, rate: rate, bits: 48000, channels: 1) &&
        await out.exists()) {
      final b = await out.readAsBytes();
      if (b.isNotEmpty) return (b, ms);
    }
    return (wav, ms);
  }

  /// Every part of [node] as a sound file of its own in [to]; null when
  /// not all of it is ready or the phone could not.
  Future<List<File>?> export(
    PlatformServices s,
    Vault v,
    Node node,
    Directory to, {
    void Function(int done, int all)? onPart,
  }) async {
    final (phrases, cast) = await phrasesOfNode(v, node);
    final pack = await VoicedPack.open(v, node.id);
    final parts = storyParts(node);
    final out = <File>[];
    final raw = File('${to.path}/part.pcm');
    final piece = File('${to.path}/piece.m4a');
    final plain = File('${to.path}/piece.pcm');
    try {
      final ids = [
        for (final p in parts)
          if (phrases.any((x) => x.partId == p.id)) p.id,
      ];
      for (final (k, id) in ids.indexed) {
        onPart?.call(k, ids.length);
        final sink = await raw.open(mode: FileMode.write);
        var rate = 44100;
        try {
          for (final p in phrases.where((x) => x.partId == id)) {
            final b = await pack.read(voicedKey(p, cast));
            if (b == null) return null;
            if (isWav(b)) {
              await sink.writeFrom(b, 44);
              continue;
            }
            await piece.writeAsBytes(b);
            final got = await s.soundDecode(piece.path, plain);
            if (got == null) return null;
            rate = got.rate;
            await sink.writeFrom(mono(await plain.readAsBytes(), got.channels));
          }
        } finally {
          await sink.close();
        }
        final i = parts.indexWhere((x) => x.id == id);
        final name = [
          node.displayTitle,
          if (ids.length > 1)
            '${'${k + 1}'.padLeft('${ids.length}'.length, '0')} '
                '${partName(i, parts[i])}',
        ].join(' - ').replaceAll(RegExp(r'[\\/:*?"<>|\n]+'), ' ');
        final f = File(
          '${to.path}/${name.length > 90 ? name.substring(0, 90) : name}.m4a',
        );
        if (!await s.soundEncode(
          raw,
          f,
          rate: rate,
          bits: 64000,
          channels: 1,
        )) {
          return null;
        }
        out.add(f);
      }
      return out;
    } finally {
      for (final f in [raw, piece, plain]) {
        if (await f.exists()) await f.delete();
      }
    }
  }
}

bool isWav(List<int> b) =>
    b.length > 44 && b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46;

/// 16-bit samples of [channels] as one channel.
Uint8List mono(Uint8List b, int channels) {
  if (channels == 1) return b;
  final x = b.buffer.asInt16List(b.offsetInBytes, b.length ~/ 2);
  final o = Int16List(x.length ~/ channels);
  for (var i = 0; i < o.length; i++) {
    o[i] = x[i * channels];
  }
  return o.buffer.asUint8List();
}
