import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'sound_dsp.dart';
import 'sound_edit.dart';

/// A file ready for the editor.
class Sound {
  final String path;
  final int frames;
  final Uint8List peaks;
  final Float64List? noise;
  const Sound(this.path, this.frames, this.peaks, this.noise);

  SoundSource get source => (path: path, frames: frames, noise: noise);
}

/// Unpacked samples made ready: one rate, two channels, its loudness and
/// noise. [raw] is not deleted.
Future<Sound> prepareSound(
  String raw,
  String to, {
  required int rate,
  required int channels,
}) => Isolate.run(() {
  final r = takeIn(raw, to, rate: rate, channels: channels);
  return Sound(to, r.frames, r.peaks, noiseOf(to, r.frames));
});

/// Writes [edit] whole into [out] (16-bit, two channels).
/// [stop] completes to give it up; false then.
Future<bool> renderSound(
  SoundEdit edit,
  Map<String, SoundSource> sources,
  String out, {
  void Function(double part)? onProgress,
  Future<void>? stop,
  bool wav = false,
}) async {
  final port = ReceivePort();
  final iso = await Isolate.spawn(_render, (
    port.sendPort,
    edit,
    sources,
    out,
    wav,
  ), onError: port.sendPort);
  final done = Completer<bool>();
  port.listen((m) {
    if (m is double) {
      onProgress?.call(m);
    } else if (!done.isCompleted) {
      m == true ? done.complete(true) : done.completeError('$m');
    }
  });
  unawaited(
    stop?.then((_) {
      if (done.isCompleted) return;
      iso.kill(priority: Isolate.immediate);
      done.complete(false);
    }),
  );
  try {
    return await done.future;
  } finally {
    port.close();
  }
}

void _render((SendPort, SoundEdit, Map<String, SoundSource>, String, bool) a) {
  final (port, edit, sources, out, wav) = a;
  final f = File(out).openSync(mode: FileMode.write);
  final m = Mixer(edit, sources);
  try {
    if (wav) f.writeFromSync(wavHead(edit.length));
    const n = soundRate ~/ 2;
    final buf = Float32List(n * 2);
    var done = 0;
    for (;;) {
      final k = m.read(buf, n);
      if (k == 0) break;
      f.writeFromSync(toPcm(buf, k));
      done += k;
      port.send(done / edit.length);
    }
    f.closeSync();
    port.send(true);
  } catch (e) {
    port.send('$e');
  } finally {
    m.close();
  }
}

/// The start of a .wav with [frames] after it.
Uint8List wavHead(int frames) {
  final b = ByteData(44), size = frames * 4;
  void text(int at, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  b.setUint32(4, 36 + size, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 2, Endian.little);
  b.setUint32(24, soundRate, Endian.little);
  b.setUint32(28, soundRate * 4, Endian.little);
  b.setUint16(32, 4, Endian.little);
  b.setUint16(34, 16, Endian.little);
  text(36, 'data');
  b.setUint32(40, size, Endian.little);
  return b.buffer.asUint8List();
}

/// Mixes on the side while it plays: asked for one bit after another.
class SoundMixer {
  final Isolate _iso;
  final SendPort _to;
  final ReceivePort _from;
  final _waiting = <Completer<Uint8List?>>[];
  SoundMixer._(this._iso, this._to, this._from);

  static Future<SoundMixer> start() async {
    final from = ReceivePort();
    final iso = await Isolate.spawn(_live, from.sendPort);
    final ready = Completer<SendPort>();
    late final SoundMixer mixer;
    from.listen((m) {
      if (m is SendPort) {
        ready.complete(m);
      } else if (mixer._waiting.isNotEmpty) {
        mixer._waiting
            .removeAt(0)
            .complete(
              m is TransferableTypedData ? m.materialize().asUint8List() : null,
            );
      }
    });
    return mixer = SoundMixer._(iso, await ready.future, from);
  }

  /// From here on [next] gives [edit], beginning at [at].
  void cue(SoundEdit edit, Map<String, SoundSource> sources, int at) =>
      _to.send((edit, sources, at));

  /// The next [frames] of it; null at the end.
  Future<Uint8List?> next(int frames) {
    final c = Completer<Uint8List?>();
    _waiting.add(c);
    _to.send(frames);
    return c.future;
  }

  void close() {
    _iso.kill(priority: Isolate.immediate);
    _from.close();
    for (final c in _waiting) {
      c.complete(null);
    }
    _waiting.clear();
  }
}

void _live(SendPort to) {
  final from = ReceivePort();
  to.send(from.sendPort);
  Mixer? m;
  from.listen((msg) {
    if (msg is (SoundEdit, Map<String, SoundSource>, int)) {
      m?.close();
      m = Mixer(msg.$1, msg.$2, at: msg.$3);
    } else if (msg is int) {
      try {
        final buf = Float32List(msg * 2);
        final k = m?.read(buf, msg) ?? 0;
        to.send(
          k == 0 ? null : TransferableTypedData.fromList([toPcm(buf, k)]),
        );
      } catch (_) {
        to.send(null);
      }
    }
  });
}
