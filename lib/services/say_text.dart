import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/sayable.dart';
import '../data/speech.dart';
import '../ui/widgets/now_playing.dart';
import 'platform_services.dart';
import 'read_aloud.dart';
import 'voice_store.dart';

/// Any text said aloud piece by piece, the next one made while this one
/// sounds.
class SayText extends ChangeNotifier {
  SayText._();
  static final instance = SayText._();

  /// What is being said; null = quiet.
  String? now;
  int _turn = 0;
  SoundPlayer? _p;
  bool _held = false;

  /// Null: said to the end or stopped; otherwise why it was not.
  Future<String?> say(
    PlatformServices s,
    String text, {
    required String lang,
    required String voice,
  }) async {
    await stop();
    final turn = ++_turn;
    final id = VoiceStore.instance.orOther(voice);
    final whole = lang == 'ru' ? sayable(text, const {}) : text.trim();
    if (id == null || whole.isEmpty) return 'Произнести нечего';
    final list = [
      for (final (a, b) in sayPieces(whole))
        if (RegExp(
          r'[\p{L}\p{N}]',
          unicode: true,
        ).hasMatch(whole.substring(a, b)))
          whole.substring(a, b),
    ];
    now = text;
    notifyListeners();
    unawaited(ReadAloud.instance.pause());
    unawaited(NowPlaying.instance.pause());
    ReadAloud.instance.holdEngine();
    _held = true;
    final dir = Directory('${(await s.tempDir()).path}_say');
    Future<String> make(int i) async {
      final wav = await ReadAloud.instance.makeWav(
        list[i],
        id,
        VoiceRole(id),
        lang: lang,
      );
      await dir.create(recursive: true);
      final f = File('${dir.path}/text_${turn}_$i.wav');
      await f.writeAsBytes(wav);
      return f.path;
    }

    try {
      final p = _p = NowPlaying.newPlayer();
      Future<String>? next;
      for (var i = 0; i < list.length && turn == _turn; i++) {
        final path = await (next ?? make(i));
        if (turn != _turn) break;
        next = i + 1 < list.length ? make(i + 1) : null;
        // Its failure is told when its turn comes.
        next?.ignore();
        final over = p.completed.first;
        await p.play(path);
        while (turn == _turn) {
          final ended = await over
              .then((_) => true)
              .timeout(
                const Duration(milliseconds: 200),
                onTimeout: () => false,
              );
          if (ended) break;
        }
        try {
          await File(path).delete();
        } on FileSystemException {
          // Cleared with the rest of the temporary files.
        }
      }
      return null;
    } catch (_) {
      return 'Не получилось произнести';
    } finally {
      if (turn == _turn) await stop();
    }
  }

  Future<void> stop() async {
    _turn++;
    final p = _p;
    _p = null;
    final was = now != null;
    now = null;
    if (_held) {
      _held = false;
      ReadAloud.instance.releaseEngine();
    }
    if (was) notifyListeners();
    await p?.stop();
    await p?.dispose();
  }
}
