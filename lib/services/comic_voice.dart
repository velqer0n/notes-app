import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/manga.dart';
import '../data/models.dart';
import '../data/page_words.dart';
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show sealed;
import '../data/photo_look.dart' show Pixels;
import '../data/sayable.dart';
import '../data/speech.dart';
import '../data/translate_text.dart';
import '../data/vault.dart';
import '../ui/widgets/now_playing.dart';
import 'comic_words.dart';
import 'extra_part.dart';
import 'platform_services.dart';
import 'read_aloud.dart';
import 'voice_store.dart';

/// Languages the voices speak.
const spokenLangs = {'ru', 'en', 'ja'};

/// One phrase of a page, or a page with nothing to say ([bubble] is null).
class ComicLine {
  final String chapter;
  final int page;
  final PageBubble? bubble;
  final String say, lang;
  const ComicLine(this.chapter, this.page, this.bubble, this.say, this.lang);
}

/// What can be told to the user as it is.
class SayTrouble implements Exception {
  final String text;
  const SayTrouble(this.text);
}

/// How the phrase [b] is said: its translation, or what is on the page.
String comicSay(
  PageBubble b,
  String lang, {
  required bool translated,
  Map<String, String> words = const {},
}) {
  final t = translated
      ? b.out
      : calmCapitals(b.text.replaceAll('\n', lang == 'ja' ? '' : ' ').trim());
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(t)) return '';
  return lang == 'ru' ? sayable(t, words) : t.trim();
}

/// Reads a comic aloud page by page: the phrases in the order of the
/// frames, the translation when it is shown and what is drawn when not.
class ComicVoice extends ChangeNotifier {
  ComicVoice._();
  static final instance = ComicVoice._();

  PlatformServices? _s;
  Vault? _v;
  Node? _node;
  final _lines = <ComicLine>[];
  int _index = 0;
  bool playing = false;

  /// Playing, but the phrase is still being made.
  bool waiting = false;
  String? error;
  double rate = 1;

  bool get active => _node != null;
  String? get nodeId => _node?.id;
  ComicLine? get now => _index < _lines.length ? _lines[_index] : null;

  int _turn = 0;
  final _made = <int, String>{};
  bool _making = false, _sounding = false, _over = false, _held = false;
  (String, int)? _next;
  Directory? _dir;
  SoundPlayer? _p;
  StreamSubscription<void>? _sub;
  Timer? _still;
  (Chapter, PageZip, List<ZipEntry>)? _open;

  String get voice =>
      VoiceStore.instance.orOther(
        '${_v?.settings.views['comicVoice'] ?? 'F1'}',
      ) ??
      '';

  Future<void> start(
    PlatformServices s,
    Vault v,
    Node n,
    String chapter,
    int page,
  ) async {
    await stop();
    _s = s;
    _v = v;
    _node = n;
    rate = (v.settings.views['comicRate'] as num?)?.toDouble() ?? 1;
    v.beforeClose.add(stop);
    unawaited(ReadAloud.instance.pause());
    unawaited(NowPlaying.instance.pause());
    NowPlaying.instance.quiet = pause;
    ReadAloud.instance.holdEngine();
    _held = true;
    final p = _p = NowPlaying.newPlayer();
    _sub = p.completed.listen((_) => _ended());
    playing = true;
    goPage(chapter, page);
  }

  /// On from the first phrase of that page.
  void goPage(String chapter, int page) {
    if (!active) return;
    _clear();
    _next = (chapter, page);
    _over = false;
    waiting = playing;
    error = null;
    notifyListeners();
    _go();
  }

  void _clear() {
    _turn++;
    _still?.cancel();
    _sounding = false;
    unawaited(_p?.stop());
    for (final f in _made.values) {
      _drop(f);
    }
    _made.clear();
    _lines.clear();
    _index = 0;
  }

  static void _drop(String f) =>
      unawaited(File(f).delete().then((_) {}, onError: (_) {}));

  Future<void> stop() async {
    if (!active) return;
    _v?.beforeClose.remove(stop);
    _clear();
    playing = waiting = false;
    error = null;
    _node = null;
    _v = null;
    _open = null;
    _next = null;
    final p = _p, sub = _sub;
    _p = null;
    _sub = null;
    if (_held) ReadAloud.instance.releaseEngine();
    _held = false;
    notifyListeners();
    await sub?.cancel();
    await p?.dispose();
  }

  Future<void> pause() async {
    if (!playing) return;
    playing = waiting = false;
    _still?.cancel();
    notifyListeners();
    if (_sounding) await _p?.pause();
  }

  Future<void> toggle() async {
    if (playing) return pause();
    if (!active) return;
    unawaited(ReadAloud.instance.pause());
    unawaited(NowPlaying.instance.pause());
    playing = true;
    error = null;
    if (_sounding) {
      notifyListeners();
      await _p?.resume();
      return;
    }
    waiting = true;
    notifyListeners();
    _go();
  }

  /// To the next phrase or the one before.
  void step(int by) {
    final to = _index + by;
    if (to < 0 || !active) return;
    if (to >= _lines.length && _over) return;
    _still?.cancel();
    _sounding = false;
    unawaited(_p?.stop());
    _index = to;
    waiting = playing;
    notifyListeners();
    _go();
  }

  Future<void> setRate(double r) async {
    rate = r;
    notifyListeners();
    if (_sounding) await _p?.setRate(r);
  }

  /// The voice or the words became other: the same page from its beginning.
  void refresh() {
    final at = now;
    if (at != null) goPage(at.chapter, at.page);
  }

  void _go() {
    if (!active || !playing) return;
    if (waiting && !_sounding) {
      final l = now;
      if (l != null && l.bubble == null) {
        // Nothing is said here: time to look at the page.
        waiting = false;
        _sounding = true;
        notifyListeners();
        _still = Timer(const Duration(milliseconds: 2500), _ended);
      } else if (_made[_index] case final path?) {
        unawaited(_sound(path));
      }
    }
    unawaited(_make());
  }

  Future<void> _sound(String path) async {
    _sounding = true;
    waiting = false;
    final turn = _turn, at = _index;
    notifyListeners();
    try {
      await _p!.play(path);
      if (rate != 1) await _p?.setRate(rate);
      if (!playing) await _p?.pause();
    } catch (_) {
      if (turn == _turn && at == _index) _ended();
    }
  }

  void _ended() {
    if (!active || !_sounding) return;
    _sounding = false;
    if (_made.remove(_index) case final f?) _drop(f);
    _index++;
    if (_index >= _lines.length && _over) {
      _index = math.max(0, _lines.length - 1);
      playing = waiting = false;
      _over = false;
      final l = now;
      // Pressed again, it says the last page once more.
      if (l != null) {
        _clear();
        _next = (l.chapter, l.page);
      }
      notifyListeners();
      return;
    }
    waiting = true;
    notifyListeners();
    _go();
  }

  Future<void> _make() async {
    if (_making) return;
    _making = true;
    final turn = _turn;
    try {
      while (turn == _turn && playing && active) {
        if (!_over && _lines.length - _index < 4) {
          final had = _lines.length;
          await _load(turn);
          if (turn != _turn) break;
          if (waiting && _lines.length > had) scheduleMicrotask(_go);
          if (_lines.length == had && !_over) break;
          continue;
        }
        var i = _index;
        while (i < _lines.length &&
            i < _index + 4 &&
            (_lines[i].bubble == null || _made.containsKey(i))) {
          i++;
        }
        if (i >= _lines.length || i >= _index + 4) break;
        final l = _lines[i];
        final wav = await ReadAloud.instance.makeWav(
          l.say,
          voice,
          VoiceRole(voice),
          steps: 5,
          silence: 0.15,
          lang: l.lang,
        );
        if (turn != _turn || i < _index) continue;
        final d = _dir ??= Directory('${(await _s!.tempDir()).path}_comic');
        await d.create(recursive: true);
        final f = File('${d.path}/${turn}_$i.wav');
        await f.writeAsBytes(wav);
        if (turn != _turn || i < _index) {
          _drop(f.path);
          continue;
        }
        _made[i] = f.path;
        if (waiting) scheduleMicrotask(_go);
      }
    } on SayTrouble catch (e) {
      if (turn == _turn) _fail(e.text);
    } catch (_) {
      if (turn == _turn) _fail('Не вышло прочитать вслух');
    } finally {
      _making = false;
    }
    if (turn != _turn && playing) _go();
  }

  void _fail(String text) {
    error = text;
    playing = waiting = false;
    notifyListeners();
  }

  /// The phrases of the page that comes next.
  Future<void> _load(int turn) async {
    final v = _v!, s = _s!, n = v.get(_node!.id);
    final next = _next;
    if (n == null || next == null) {
      _over = true;
      return;
    }
    final all = chaptersOf(n);
    final at = all.indexWhere((c) => c.id == next.$1);
    if (at < 0 || all[at].away) {
      _over = true;
      return;
    }
    final c = all[at];
    var o = _open;
    if (o == null || o.$1.att != c.att) {
      final z = await PageZip.open(sealed(v, c.att));
      if (turn != _turn) return;
      o = _open = (c, z, z.pages());
    }
    final (_, z, pages) = o;
    if (next.$2 >= pages.length) {
      final to = all.skip(at + 1).firstOrNull;
      _next = to == null ? null : (to.id, 0);
      if (to == null) _over = true;
      return _over ? null : _load(turn);
    }
    final got = await wordsToSay(v, s, n, c, z, pages[next.$2]);
    if (turn != _turn) return;
    final words = wordsOf(v.settings.speech);
    final l = [
      for (final b in got.words)
        if (b.aloud)
          if (comicSay(b, got.lang, translated: got.translated, words: words)
              case final say when say.isNotEmpty)
            ComicLine(c.id, next.$2, b, say, got.lang),
    ];
    if (l.isNotEmpty && !spokenLangs.contains(got.lang)) {
      throw const SayTrouble(
        'На китайском голоса не говорят. Переведите главу и включите показ '
        'перевода — прочитают его',
      );
    }
    _lines.addAll(l.isEmpty ? [ComicLine(c.id, next.$2, null, '', '')] : l);
    _next = (c.id, next.$2 + 1);
  }
}

/// The words of a page in the order they are said. Read off the page and
/// kept when nobody did it yet.
Future<({List<PageBubble> words, String lang, bool translated, String file})>
wordsToSay(
  Vault v,
  PlatformServices s,
  Node n,
  Chapter c,
  PageZip z,
  ZipEntry e,
) async {
  final key = wordsKey(e);
  Pixels? page;
  Future<Pixels?> look() async =>
      page ??= await readable(await z.read(e), await z.sizeOf(e) ?? (1, 1));
  final way = wayOf(v, n);
  Future<List<PageBubble>> ordered(String lang, ChapterWords w) async {
    final l = w.pages[key]!;
    if (w.isOrdered(key, way)) return l;
    final p = l.length < 2 ? null : await look();
    w.pages[key] = p == null ? l : inOrder(l, p, way);
    w.setOrder(key, way);
    if (l.length > 1) await saveWords(v, s, n, c.id, lang, w);
    return w.pages[key]!;
  }

  final shown = n.data['wordsLang'];
  if (shown is String) {
    final w = await readWords(v, c, shown);
    if (w != null && (w.pages[key]?.any((b) => b.out.isNotEmpty) ?? false)) {
      return (
        words: await ordered(shown, w),
        lang: shown,
        translated: true,
        file: shown,
      );
    }
  }
  for (final lang in [readOnly, ...c.words.keys.where((l) => l != readOnly)]) {
    final w = await readWords(v, c, lang);
    final l = w?.pages[key];
    if (w == null || l == null || lang != readOnly && l.isEmpty) continue;
    final words = await ordered(lang, w);
    return (
      words: words,
      lang: WordsMaker.langOf(words, known: w.from) ?? w.from,
      translated: false,
      file: lang,
    );
  }
  await ExtraPart.pages.look(s);
  final maker = ExtraPart.pages.ready ? WordsMaker.open(s)?.on(s) : null;
  if (maker == null) {
    throw const SayTrouble('Чтобы читать надписи, нужны файлы распознавания');
  }
  try {
    final p = await look();
    final w = await readWords(v, c, readOnly) ?? ChapterWords(readOnly);
    final l = p == null
        ? <PageBubble>[]
        : await maker.read(p, from: w.from.isEmpty ? null : w.from, way: way);
    final lang = WordsMaker.langOf(l, known: w.from) ?? w.from;
    if (w.from.isEmpty && l.length > 2) w.from = lang;
    w
      ..pages[key] = l
      ..setOrder(key, way);
    await saveWords(v, s, n, c.id, readOnly, w);
    return (words: l, lang: lang, translated: false, file: readOnly);
  } finally {
    await maker.close();
  }
}
