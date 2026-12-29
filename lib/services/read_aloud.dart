import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../data/breath.dart';
import '../data/models.dart';
import '../data/sayable.dart';
import '../data/score.dart';
import '../data/speech.dart';
import '../data/story.dart';
import '../data/vault.dart';
import '../ui/widgets/now_playing.dart';
import 'directed.dart';
import 'platform_services.dart';
import 'voice_engine.dart';
import 'voice_store.dart';
import 'voiced_store.dart';

/// A piece said in one breath, and where it stands in the story.
class Phrase {
  final int part;
  final String partId;

  /// [StoryItem.index]; −1 = the name of the part.
  final int item;
  final int from, to;

  /// How long the paragraph is.
  final int size;

  /// The first words of the paragraph ([Place.quote]).
  final String quote;
  final String say;
  final String who;
  final bool? her;
  final Mood mood;

  /// Silence after it, seconds.
  final double gap;

  /// The words as they are written.
  final String raw;

  /// Which piece of the paragraph: a reply, a thought, the author's words.
  final int bit;

  /// By the score: another voice just here, and a gag in the mouth.
  final VoiceRole? role;
  final bool gag;
  const Phrase({
    required this.part,
    required this.partId,
    required this.item,
    required this.from,
    required this.to,
    required this.size,
    required this.quote,
    required this.say,
    required this.who,
    required this.her,
    required this.mood,
    required this.gap,
    this.raw = '',
    this.bit = 0,
    this.role,
    this.gag = false,
  });
  Phrase but({
    String? who,
    Mood? mood,
    double? gap,
    VoiceRole? role,
    bool? gag,
  }) => Phrase(
    part: part,
    partId: partId,
    item: item,
    from: from,
    to: to,
    size: size,
    quote: quote,
    say: say,
    who: who ?? this.who,
    her: who == null ? her : null,
    mood: mood ?? this.mood,
    gap: gap ?? this.gap,
    raw: raw,
    bit: bit,
    role: role ?? this.role,
    gag: gag ?? this.gag,
  );
  Place get place =>
      Place(partId, item, into: size == 0 ? 0 : from / size, quote: quote);
}

/// «еще» → «ещё»: the dictionary packs endings, «тепл(о|ый)».
Map<String, String> openYo(List<int> packed) {
  final out = <String, String>{};
  void add(String w) => out[w.replaceAll('ё', 'е').replaceAll('Ё', 'Е')] = w;
  for (final line in const LineSplitter().convert(
    utf8.decode(gzip.decode(packed)),
  )) {
    final at = line.indexOf('(');
    if (at < 0) {
      if (line.isNotEmpty) add(line);
      continue;
    }
    final stem = line.substring(0, at);
    final tail = line.substring(line.indexOf(')') + 1);
    for (final e in line.substring(at + 1, line.indexOf(')')).split('|')) {
      add('$stem$e$tail');
    }
  }
  return out;
}

/// Names the dictionary leaves out as doubtful; in a story they are names.
final _yoNames = {
  for (final (stem, yo, ends) in const [
    ('Ален', 'Алён', 'а ы е у ой'),
    ('Семен', 'Семён', 'а у ом е'),
    ('Артем', 'Артём', 'а у ом е'),
    ('Федор', 'Фёдор', 'а у ом е'),
    ('Петр', 'Пётр', ''),
    ('Матрен', 'Матрён', 'а ы е у ой'),
  ]) ...{
    if (stem != 'Ален' && stem != 'Матрен') stem: yo,
    for (final e in ends.split(' '))
      if (e.isNotEmpty) stem + e: yo + e,
  },
};

String withYo(String text, Map<String, String> yo) =>
    text.replaceAllMapped(RegExp('[а-яА-Я]*[еЕ][а-яА-Я]*'), (m) {
      final w = m[0]!;
      final got = yo[w] ?? _yoNames[w];
      if (got != null) return got;
      final low = w.toLowerCase();
      final l = yo[low];
      if (l == null) return w;
      if (w == low) return l;
      return w == w.toUpperCase() && w.length > 1
          ? l.toUpperCase()
          : l[0].toUpperCase() + l.substring(1);
    });

/// The ordinary words for this isolate.
void openPlain(Uint8List packed) =>
    ordinary ??= Ordinary(Uint8List.fromList(gzip.decode(packed)));

/// The whole story cut into phrases, each with who says it.
List<Phrase> phrasesOf(
  List<StoryLine> story,
  List<(String id, String name)> parts, {
  List<Person> people = const [],
  Map<String, String> fixes = const {},
  Map<String, String> words = const {},
  Map<String, String> yo = const {},
  Set<String> not = const {},
  List<List<String>> quotes = const [],
}) {
  final out = <Phrase>[];
  final lines = readStory(story, people: people, fixes: fixes, not: not).lines;
  var part = -1;
  void heading(int p) {
    final (id, name) = parts[p];
    final say = sayable(name, words);
    if (say.isEmpty) return;
    out.add(
      Phrase(
        part: p,
        partId: id,
        item: -1,
        from: 0,
        to: 0,
        size: 0,
        quote: '',
        say: withYo(say, yo),
        who: byAuthor,
        her: null,
        mood: Mood.plain,
        gap: 0.9,
      ),
    );
  }

  for (final l in lines) {
    if (l.part != part) {
      part = l.part;
      heading(part);
    }
    if (l.scene) {
      if (out.isNotEmpty) out.add(out.removeLast().but(gap: 1.3));
      continue;
    }
    final quote = l.text.length <= 40 ? l.text : l.text.substring(0, 40);
    var at = 0;
    for (final (n, b) in l.bits.indexed) {
      final i = l.text.indexOf(b.text, at);
      final start = i < 0 ? at : i;
      at = start + (i < 0 ? 0 : b.text.length);
      for (final (from, to) in cutAtQuotes(b.text, sayPieces(b.text), quotes)) {
        final say = sayable(b.text.substring(from, to), words);
        if (say.isEmpty) continue;
        out.add(
          Phrase(
            part: part,
            partId: parts[part].$1,
            item: l.item,
            from: start + from,
            to: start + to,
            size: l.text.length,
            quote: quote,
            say: withYo(say, yo),
            who: b.thought
                ? byThoughts
                : b.speech
                ? l.who ?? byOthers
                : byAuthor,
            her: l.her,
            mood: b.mood,
            gap: 0.12,
            raw: b.text.substring(from, to),
            bit: n,
          ),
        );
      }
    }
    if (out.isNotEmpty && out.last.item == l.item) {
      out.add(out.removeLast().but(gap: 0.35));
    }
  }
  return out;
}

/// How a mood is said by a voice that cannot act: (loudness, speed, pitch).
(double, double, double) moodSound(Mood m) => switch (m) {
  Mood.plain => (1, 1, 1),
  Mood.loud => (1.6, 1.06, 1.03),
  Mood.angry => (1.45, 1.1, 0.97),
  Mood.whisper => (0.45, 0.92, 1),
  Mood.sad => (0.8, 0.87, 0.98),
  Mood.laugh => (1.1, 1.05, 1.02),
  Mood.smile => (1.05, 1.03, 1.02),
  Mood.tired => (0.8, 0.88, 0.98),
  Mood.scared => (0.95, 1.13, 1.04),
  Mood.tender => (0.8, 0.92, 1.01),
  Mood.thought => (0.55, 0.95, 1),
  Mood.order => (1.25, 0.92, 0.98),
  Mood.threat => (0.9, 0.86, 0.96),
  Mood.mock => (1.05, 0.93, 1.03),
  Mood.praise => (0.95, 0.92, 1.01),
  Mood.plead => (0.9, 0.98, 1.04),
  Mood.ask => (0.85, 0.96, 1.02),
  Mood.shame => (0.7, 0.9, 1),
  Mood.obey => (0.75, 0.93, 1),
  Mood.shiver => (0.8, 1.06, 1.04),
};

/// The voice [p] is said in: by the score, else by who speaks.
(VoiceRole, String?) voiceOf(Phrase p, Cast cast) {
  final role = p.role ?? cast.roleOf(p.who, her: p.her, part: p.partId);
  return (
    role,
    VoiceStore.instance.orOther(
      role.voice,
      her: p.role == null ? cast.byId(p.who)?.her ?? p.her : null,
    ),
  );
}

/// Words the user taught it: «слово» or «сло*» (any ending) → how to say.
Map<String, String> wordsOf(Map<String, dynamic> speech) => {
  for (final MapEntry(:key, :value)
      in ((speech['words'] as Map?) ?? const {}).entries)
    '$key': '$value',
};

/// A story ready to be read: its phrases, voices, names of parts.
class _Book {
  final String id;
  final String title;
  Cast cast = Cast();
  List<Phrase> phrases = const [];
  List<String> names = const [];

  /// How the score fell on it.
  Directed? directed;

  /// What was voiced beforehand.
  VoicedPack? pack;
  _Book(this.id, this.title);
}

/// Reads a story aloud: one for the whole app. While one phrase sounds, the
/// next are being made, so there is no waiting between them; at a pause
/// nothing is made.
class ReadAloud extends ChangeNotifier {
  ReadAloud._();
  static final instance = ReadAloud._();

  @visibleForTesting
  static VoiceEngine Function(Directory dir) makeEngine = OnnxVoice.new;

  Vault? _vault;
  VoiceEngine? _engine;
  SoundPlayer? _p;
  final _subs = <StreamSubscription<Object?>>[];

  _Book? _book;
  String? get nodeId => _book?.id;
  String get title => _book?.title ?? '';
  Cast get cast => _book?.cast ?? Cast();
  List<Phrase> get phrases => _book?.phrases ?? const [];
  List<String> get partNames => _book?.names ?? const [];

  /// Stories to be read after this one (a folder in a row).
  List<String> queue = const [];

  /// Those of [queue] taken out of the vault before it was locked.
  final _stash = <_Book>[];
  int index = 0;

  bool playing = false;

  /// Asked to sound, but the phrase is not made yet.
  bool waiting = false;

  /// Text, voices, words are being gathered.
  bool opening = false;
  String? error;

  double rate = 1;
  bool _fine = true;

  bool get active => nodeId != null;

  /// Locked: what is read has no name.
  bool get private => _vault == null;
  Phrase? get now =>
      index >= 0 && index < phrases.length ? phrases[index] : null;
  String get partLabel {
    final p = now?.part ?? 0;
    return p < partNames.length ? partNames[p] : '';
  }

  /// Who speaks now, for the bar.
  String get speaker {
    final w = now?.who;
    if (w == null || w == byAuthor) return 'Автор';
    if (w == byThoughts) return 'Мысли';
    return cast.byId(w)?.name ?? 'Кто-то';
  }

  /// Seconds of sound made in a second, by what was made last.
  double? pace;

  /// Readers showing this story: no bar at the bottom then.
  int _shown = 0;
  bool get shown => _shown > 0;
  void show(bool on) {
    _shown += on ? 1 : -1;
    scheduleMicrotask(notifyListeners);
  }

  Directory? _dir;

  /// Made and not heard yet: the phrase → its file.
  final _made = <int, String>{};
  int _turn = 0;

  /// Something is being made now.
  Completer<void>? _work;
  int _hungry = 0;
  Timer? _rest;
  DateTime _kept = DateTime(0);

  /// Phrases come by turns through isolates: the last asked for wins.
  Future<void> start(
    PlatformServices services,
    Vault vault,
    Node node, {
    Place? from,
    List<String> queue = const [],
  }) async {
    await stop();
    final turn = ++_turn;
    _vault = vault;
    vault.beforeClose.add(_takeOut);
    _book = _Book(node.id, node.displayTitle);
    this.queue = queue;
    index = 0;
    opening = true;
    error = null;
    _hungry = 0;
    rate = (vault.settings.speech['rate'] as num?)?.toDouble() ?? 1;
    _fine = vault.settings.speech['fine'] as bool? ?? true;
    unawaited(NowPlaying.instance.pause());
    NowPlaying.instance.quiet = pause;
    notifyListeners();
    try {
      final d = _dir = Directory('${(await services.tempDir()).path}_say');
      if (await d.exists()) await d.delete(recursive: true);
      await d.create(recursive: true);
      if (VoiceStore.instance.dir == null) {
        await VoiceStore.instance.look(services);
      }
      if (VoiceStore.instance.ready) {
        unawaited((_engine ??= makeEngine(VoiceStore.instance.dir!)).warm());
      }
      final at = from ?? placeOf(node);
      if (await _beginSoon(vault, node, at, turn)) return;
      final book = await _open(vault, node);
      if (turn != _turn) return;
      _book = book;
      index = _find(at);
      opening = false;
      if (phrases.isEmpty) {
        error = 'В рассказе нет текста';
        playing = false;
      } else {
        playing = true;
        waiting = true;
      }
      notifyListeners();
      _go();
    } catch (_) {
      if (turn != _turn) return;
      opening = false;
      playing = waiting = false;
      error = 'Не вышло начать чтение';
      notifyListeners();
    }
  }

  /// Only the part being read is cut into phrases yet; the rest of a long
  /// book comes in while it sounds ([_widen]).
  bool _partly = false;

  /// That part is over, or another was asked for, before the rest came.
  bool _due = false;
  Place? _aim;
  Completer<void>? _filling;

  /// Fewer letters than this are cut whole in no time.
  @visibleForTesting
  static int longBook = 40000;

  /// A long book: the part at hand first, so nobody waits for a hundred
  /// chapters to be gone through before the first word. False when it is to
  /// be opened as usual.
  Future<bool> _beginSoon(Vault v, Node node, Place? at, int turn) async {
    final parts = storyParts(node);
    if (parts.length < 2 || scoreOf(node).isNotEmpty) return false;
    final lines = storyLines(node);
    if (lines.fold(0, (a, l) => a + l.text.length) < longBook) return false;
    // Who speaks is told by the whole book, once; then it is known.
    var cast = castOf(v, node);
    final known = cast.people.isNotEmpty && cast.author.voice.isNotEmpty;
    if (!known) cast = await gatherCast(v, node);
    if (turn != _turn) return true;
    final id = lines.any((l) => l.id == at?.part) ? at!.part : lines.first.id;
    final some = await _cut(v, node, cast, only: id);
    if (turn != _turn) return true;
    if (some.phrases.isEmpty) return false;
    final filling = _filling = Completer<void>();
    _partly = true;
    _book = some;
    index = _find(at);
    opening = false;
    playing = waiting = true;
    notifyListeners();
    _go();
    try {
      final book = known ? await _open(v, node) : await _cut(v, node, cast);
      if (turn == _turn) _widen(book);
    } catch (_) {
      // The part goes on; at its end the reading is over.
      if (turn == _turn) _widen(some);
    } finally {
      filling.complete();
    }
    return true;
  }

  /// The whole book in place of its one part, not a word interrupted.
  void _widen(_Book book) {
    final was = now, old = _book!;
    _partly = false;
    _turn++; // what is being made now is made anew under its new number
    final at = was == null
        ? -1
        : book.phrases.indexWhere(
            (p) =>
                p.partId == was.partId &&
                p.item == was.item &&
                p.from == was.from &&
                p.say == was.say,
          );
    final shift = at - index;
    final made = {..._made};
    _made.clear();
    for (final MapEntry(key: i, value: path) in made.entries) {
      final k = i + shift;
      // The whole book may know better who says it.
      if (at >= 0 &&
          k < book.phrases.length &&
          voicedKey(old.phrases[i], old.cast) ==
              voicedKey(book.phrases[k], book.cast)) {
        _made[k] = path;
      } else {
        unawaited(File(path).delete().then((_) {}, onError: (_) {}));
      }
    }
    _book = book;
    index = at >= 0 ? at : _find(was?.place);
    final aim = _aim, due = _due;
    _aim = null;
    _due = false;
    if (aim != null) {
      unawaited(jump(_find(aim)));
      return;
    }
    if (due) {
      // The part ended meanwhile: on, as after any other phrase.
      _sounding = true;
      _ended();
      return;
    }
    notifyListeners();
    _go();
  }

  /// A story listened to before is on the screen: the network opens now, not
  /// when the button is pressed.
  void prepare() {
    final d = VoiceStore.instance.dir;
    if (keep == Duration.zero || active || d == null) return;
    if (!VoiceStore.instance.ready) return;
    unawaited((_engine ??= makeEngine(d)).warm());
    _restSoon();
  }

  static Future<Uint8List> _asset(String name) => rootBundle
      .load(name)
      .then((b) => b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
  static Uint8List? _yo, _plain;

  /// The ordinary words, packed: opened with [openPlain] where they are
  /// needed.
  static Future<Uint8List> get plainWords async =>
      _plain ??= await _asset('assets/say/words.txt.gz');
  static Future<_Book> _open(Vault v, Node node) async {
    final cast = await gatherCast(v, node);
    return _cut(v, node, cast);
  }

  static Future<_Book> _cut(
    Vault v,
    Node node,
    Cast cast, {
    String? score,
    String? only,
  }) async {
    score ??= scoreOf(node);
    final quotes = scoreQuotes(score);
    final lines = storyLines(node, only: only);
    final parts = storyParts(node);
    final names = partNamesOf(node);
    final ids = [for (final (i, s) in parts.indexed) (s.id, names[i])];
    final people = cast.people;
    final fixes = cast.fixes;
    final not = cast.not;
    final words = wordsOf(v.settings.speech);
    final packed = _yo ??= await _asset('assets/say/yo.txt.gz');
    final plain = await plainWords;
    final phrases = await Isolate.run(() {
      openPlain(plain);
      return phrasesOf(
        lines,
        ids,
        people: people,
        fixes: fixes,
        words: words,
        yo: openYo(packed),
        not: not,
        quotes: quotes,
      );
    });
    final book = _Book(node.id, node.displayTitle)
      ..pack = await VoicedPack.open(v, node.id)
      ..cast = cast
      ..names = names
      ..phrases = phrases;
    if (score.isNotEmpty) {
      final d = book.directed = direct(phrases, score, names, cast);
      book.phrases = d.phrases;
    }
    return book;
  }

  /// The app is about to lock itself while it reads with the screen off:
  /// the stories still to come are taken into memory.
  Future<void> _takeOut() async {
    // The rest of the book is being read out of the vault.
    if (_partly) await _filling?.future;
    final v = _vault;
    if (v == null || !playing || _front) return;
    for (final id in queue) {
      final n = v.get(id);
      if (n != null) _stash.add(await _open(v, n));
    }
  }

  static bool get _front =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// The next story of the folder; false when there is none.
  bool _nextBook() {
    final v = _vault;
    if (v == null) {
      if (_stash.isEmpty) return false;
      _book = _stash.removeAt(0);
      queue = queue.skip(1).toList();
      index = 0;
      waiting = playing = true;
      notifyListeners();
      _go();
      return true;
    }
    while (queue.isNotEmpty) {
      final n = v.get(queue.first);
      queue = queue.skip(1).toList();
      if (n == null) continue;
      final turn = ++_turn;
      opening = true;
      _book = _Book(n.id, n.displayTitle);
      index = 0;
      notifyListeners();
      unawaited(() async {
        try {
          final book = await _open(v, n);
          if (turn != _turn) return;
          _book = book;
          opening = false;
          waiting = playing;
          if (phrases.isEmpty && !_nextBook()) playing = waiting = false;
        } catch (_) {
          if (turn != _turn) return;
          opening = playing = waiting = false;
          error = 'Не вышло открыть следующий рассказ';
        }
        notifyListeners();
        _go();
      }());
      return true;
    }
    return false;
  }

  int _find(Place? at) {
    if (at == null) return 0;
    final part = [
      for (final (i, p) in phrases.indexed)
        if (p.partId == at.part) i,
    ];
    if (part.isEmpty) return 0;
    if (at.index < 0) return part.first;
    var best = part.first;
    for (final i in part) {
      final p = phrases[i];
      if (p.item < at.index ||
          p.item == at.index &&
              (p.size == 0 || p.from / p.size <= at.into + 0.001)) {
        best = i;
      }
    }
    return best;
  }

  /// The people, voices, corrections or words changed: what was made goes,
  /// reading goes on from the same words.
  Future<void> refresh() async {
    final v = _vault, id = nodeId;
    if (v == null || id == null || opening) return;
    final n = v.get(id);
    if (n == null) return stop();
    final at = now?.place;
    final turn = ++_turn;
    _fine = v.settings.speech['fine'] as bool? ?? true;
    final book = await _cut(v, n, castOf(v, n));
    if (turn != _turn) return;
    _book = book;
    _partly = _due = false;
    _aim = null;
    index = _find(at);
    _hop++;
    _sounding = _finished = false;
    _drop();
    await _p?.stop();
    if (turn != _turn) return;
    waiting = playing;
    notifyListeners();
    _go();
  }

  void _drop() {
    for (final f in _made.values) {
      unawaited(File(f).delete().then((_) {}, onError: (_) {}));
    }
    _made.clear();
  }

  SoundPlayer _player() {
    if (_p != null) return _p!;
    final p = NowPlaying.newPlayer();
    _subs
      ..add(p.completed.listen((_) => _ended()))
      ..add(p.position.listen(_watch));
    return _p = p;
  }

  /// Silent though it should sound: a call took the sound; it goes on by
  /// itself after it.
  Duration _pos = Duration.zero;
  DateTime? _still;
  bool _taken = false;
  void _watch(Duration d) {
    if (d != _pos) {
      _pos = d;
      _still = null;
      if (_taken) {
        _taken = false;
        playing = true;
        notifyListeners();
        _go();
      }
      return;
    }
    if (!playing || waiting || d == Duration.zero) return;
    final t = DateTime.now();
    _still ??= t;
    if (t.difference(_still!) > const Duration(seconds: 3)) {
      _still = null;
      _taken = true;
      playing = false;
      notifyListeners();
    }
  }

  bool _sounding = false;

  /// Grows with every jump: a start still under way gives up.
  int _hop = 0;
  bool _finished = false;

  /// Plays what is ready, makes what is not.
  void _go() {
    if (!active || opening || _due) return;
    if (playing && waiting && !_sounding) {
      // A slow phone gathers a few, or it would stop at every phrase.
      final need = _hungry > 1 && _can(_least) < 1.1 * rate ? 3 : 1;
      var have = 0;
      while (have < need &&
          (_made.containsKey(index + have) || index + have >= phrases.length)) {
        have++;
      }
      if (have >= need) unawaited(_sound(index));
    }
    unawaited(_make());
  }

  Future<void> _sound(int i) async {
    final path = _made[i];
    if (path == null) return;
    final hop = ++_hop;
    _sounding = true;
    waiting = false;
    _pos = Duration.zero;
    _still = null;
    _taken = false;
    notifyListeners();
    try {
      final p = _player();
      await p.play(path);
      if (rate != 1) await p.setRate(rate);
      if (hop == _hop && !playing) await p.pause();
    } catch (_) {
      // The phone cannot play it: on to the next one.
      if (hop == _hop) _ended();
    }
  }

  void _ended() {
    if (!active || !_sounding) return;
    _sounding = false;
    final was = now;
    final f = _made.remove(index);
    if (f != null) unawaited(File(f).delete().then((_) {}, onError: (_) {}));
    if (index + 1 >= phrases.length && _partly) {
      _due = waiting = true;
      notifyListeners();
      return;
    }
    if (index + 1 >= phrases.length) {
      if (was != null) _partRead(was.partId);
      _keep(end: true);
      if (_sleepOver(true)) return;
      if (_nextBook()) return;
      playing = waiting = false;
      _finished = true;
      notifyListeners();
      _restSoon();
      return;
    }
    index++;
    final next = now!;
    final part = was != null && was.partId != next.partId;
    if (part) _partRead(was.partId);
    if (_sleepOver(part)) return;
    waiting = true;
    if (!_made.containsKey(index)) _hungry++;
    if (part ||
        DateTime.now().difference(_kept) > const Duration(seconds: 20)) {
      _keep();
    }
    notifyListeners();
    _go();
  }

  /// How much is made ahead: seconds of sound.
  static const _ahead = 60;

  Future<void> _make() async {
    if (_work != null || !playing) return;
    final work = _work = Completer<void>();
    _rest?.cancel();
    final turn = _turn;
    try {
      while (turn == _turn && playing && active && !_due) {
        var i = index;
        var ready = 0.0;
        while (i < phrases.length && _made.containsKey(i)) {
          ready += phrases[i].say.length / 14;
          i++;
        }
        if (ready > 20) await _engine?.tune();
        if (i >= phrases.length || ready > _ahead * rate) break;
        final path = await _phrase(i, turn);
        if (path == null) continue;
        // Jumped away meanwhile.
        if (turn != _turn || i < index) {
          unawaited(File(path).delete().then((_) {}, onError: (_) {}));
          continue;
        }
        _made[i] = path;
        if (waiting) scheduleMicrotask(_go);
      }
    } catch (_) {
      if (turn == _turn) {
        error = 'Голос не отвечает — попробуйте ещё раз';
        playing = waiting = false;
        notifyListeners();
      }
    } finally {
      _work = null;
      work.complete();
    }
    // Asked for something else while this was being made.
    if (turn != _turn && playing) _go();
  }

  /// Milliseconds a step takes for a second of sound; null = not known yet.
  double? _cost;
  bool _opened = false;
  static const _least = 4;

  /// How many times faster than it sounds a phrase is made in [steps].
  double _can(int steps) => _cost == null ? 2 : 1000 / (_cost! * steps);

  /// More steps are a cleaner sound, but nobody should wait for it: as many
  /// as this phone has time for. [empty] — someone is listening to silence.
  int stepsNow(bool empty) {
    final most = _fine ? 8 : 5;
    if (_cost == null) return 5;
    for (var n = most; n > _least; n--) {
      if (_can(n) >= (empty ? 2.5 : 1.3) * rate) return n;
    }
    return _least;
  }

  Future<String?> _phrase(int i, int turn) async {
    final p = phrases[i];
    final (role, voice) = voiceOf(p, cast);
    if (voice == null) throw StateError('no voices');
    final t = Stopwatch()..start();
    // Voiced beforehand: nothing to compute.
    if (_book?.pack case final pack?) {
      final b = await pack.read(voicedKey(p, cast));
      if (turn != _turn) return null;
      if (b != null) {
        final f = File('${_dir!.path}/${turn}_$i.${isWav(b) ? 'wav' : 'm4a'}');
        await f.writeAsBytes(b);
        return f.path;
      }
    }
    t.reset();
    final steps = stepsNow(waiting && !_made.containsKey(index));
    final wav = await makeWav(
      p.say,
      voice,
      role,
      mood: p.mood,
      silence: p.gap,
      gag: p.gag,
      steps: steps,
    );
    final seconds = (wav.length - 44) / 2 / _engine!.rate;
    if (t.elapsedMilliseconds > 0) {
      final x = seconds * 1000 / t.elapsedMilliseconds;
      pace = pace == null ? x : pace! * 0.6 + x * 0.4;
      // The first one opens the network too: it tells nothing.
      if (_opened) {
        final c = 1000 / (x * steps);
        _cost = _cost == null ? c : _cost! * 0.6 + c * 0.4;
      }
      _opened = true;
    }
    if (turn != _turn) return null;
    final f = File('${_dir!.path}/${turn}_$i.wav');
    await f.writeAsBytes(wav);
    return f.path;
  }

  static Ordinary? _stress;

  /// The dictionary for the stress; kept open, it is 4 MB.
  static Future<Ordinary?> _dictionary() async {
    if (_stress != null) return _stress;
    try {
      final packed = await plainWords;
      return _stress = Ordinary(
        await Isolate.run(() => Uint8List.fromList(gzip.decode(packed))),
      );
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> makeWav(
    String say,
    String voice,
    VoiceRole role, {
    Mood mood = Mood.plain,
    double silence = 0,
    int steps = 8,
    bool gag = false,
    String lang = 'ru',
  }) async {
    final e = _engine ??= makeEngine(VoiceStore.instance.dir!);
    final (gain, speed, pitch) = moodSound(mood);
    final high = role.pitch * pitch;
    final words = lang == 'ru' ? await _dictionary() : null;
    // Cut first: a word with the mark in it is not known by its letters.
    final cut = lang == 'ru'
        ? [
            for (final b in breathsOf(say))
              (say: stressed(b.say, words), gap: b.gap),
          ]
        : [(say: say, gap: 0.0)];
    final slow = 1 / (role.speed * speed);
    final all = <Float32List>[];
    for (final (i, b) in cut.indexed) {
      final x = await e.say(
        switch (mood) {
          Mood.laugh when i == 0 => '<laugh> ${b.say}',
          Mood.tired when i == 0 => '<sigh> ${b.say}',
          _ => b.say,
        },
        voice,
        speed: 1.05 * role.speed * speed / high,
        steps: steps,
        lang: lang,
      );
      all.add(trimmed(x, e.rate));
      if (b.gap > 0) all.add(Float32List((b.gap * slow * e.rate).round()));
    }
    final x = Float32List(all.fold(0, (a, l) => a + l.length));
    var at = 0;
    for (final l in all) {
      x.setAll(at, l);
      at += l.length;
    }
    return wavOf(
      x,
      e.rate,
      pitch: high,
      gain: gain,
      // What is trimmed was a pause between the phrases too.
      silence: silence + 0.25 * slow,
      gag: gag,
    );
  }

  /// How a word or a voice sounds: made and played at once.
  Future<bool> tryOut(
    PlatformServices s,
    String text,
    VoiceRole role, {
    Mood mood = Mood.plain,
    Map<String, String> words = const {},
  }) async {
    await pause();
    unawaited(NowPlaying.instance.pause());
    final store = VoiceStore.instance;
    if (store.dir == null) await store.look(s);
    final voice = store.orOther(role.voice);
    final say = sayable(text, words);
    if (voice == null || !store.hasBase || say.isEmpty) return false;
    try {
      final wav = await makeWav(say, voice, role, mood: mood);
      final d = Directory('${(await s.tempDir()).path}_say');
      await d.create(recursive: true);
      final f = File(
        '${d.path}/try_${DateTime.now().microsecondsSinceEpoch}.wav',
      );
      await f.writeAsBytes(wav);
      await playFile(f.path);
      if (!active) _restSoon();
      return true;
    } catch (_) {
      return false;
    }
  }

  SoundPlayer? _tryPlayer;
  Future<void> playFile(String path) async =>
      (_tryPlayer ??= NowPlaying.newPlayer()).play(path);

  Future<void> toggle() async {
    if (playing) return pause();
    if (!active || opening) return;
    error = null;
    _taken = false;
    unawaited(NowPlaying.instance.pause());
    playing = true;
    if (_finished) index = 0;
    _finished = false;
    if (_sounding) {
      await _p?.resume();
    } else {
      waiting = true;
    }
    notifyListeners();
    _go();
  }

  Future<void> pause() async {
    if (!playing && !_taken) return;
    playing = waiting = _taken = false;
    notifyListeners();
    if (_sounding) await _p?.pause();
    _keep();
    _restSoon();
  }

  /// How long the network stays in memory with nothing to read; zero = not
  /// at all, for tests.
  @visibleForTesting
  static Duration keep = const Duration(minutes: 3);

  /// The memory of the network is given back after a long pause.
  void _restSoon() {
    _rest?.cancel();
    _rest = Timer(keep, () {
      if (!playing) unawaited(_closeEngine());
    });
  }

  /// Someone else speaks with the same network (voicing beforehand).
  int _holds = 0;
  void holdEngine() => _holds++;
  void releaseEngine() {
    _holds--;
    if (!active || !playing) _restSoon();
  }

  int get soundRate => _engine?.rate ?? 44100;

  /// [p] made in the best quality.
  Future<Uint8List> phraseWav(Phrase p, Cast cast) {
    final (role, voice) = voiceOf(p, cast);
    if (voice == null) throw StateError('no voices');
    return makeWav(
      p.say,
      voice,
      role,
      mood: p.mood,
      silence: p.gap,
      gag: p.gag,
    );
  }

  Future<void> _closeEngine() async {
    if (_holds > 0) return;
    final e = _engine;
    _engine = null;
    // The phrase being made is finished first.
    await _work?.future;
    try {
      await e?.close();
    } catch (_) {}
  }

  Future<void> jump(int to) async {
    if (!active || phrases.isEmpty) return;
    to = to.clamp(0, phrases.length - 1);
    final hop = ++_hop;
    _sounding = _finished = _due = false;
    _aim = null;
    index = to;
    notifyListeners();
    await _p?.stop();
    if (hop != _hop) return;
    // What is ahead of the new place is still good.
    for (final i in [..._made.keys]) {
      if (i >= to && i < to + 40) continue;
      final f = _made.remove(i)!;
      unawaited(File(f).delete().then((_) {}, onError: (_) {}));
    }
    waiting = playing;
    notifyListeners();
    _go();
  }

  Future<void> next() => jump(index + 1);
  Future<void> previous() => jump(index - 1);
  Future<void> goTo(Place at) async {
    if (_partly && !phrases.any((p) => p.partId == at.part)) {
      _aim = at;
      _hop++;
      _sounding = false;
      _due = waiting = true;
      notifyListeners();
      await _p?.stop();
      return;
    }
    await jump(_find(at));
  }

  Future<void> setRate(double r) async {
    rate = r;
    notifyListeners();
    if (_sounding) await _p?.setRate(r);
  }

  Future<void> stop() async {
    if (!active) return;
    _keep();
    _turn++;
    _hop++;
    _finished = false;
    _book = null;
    queue = const [];
    _stash.clear();
    _vault?.beforeClose.remove(_takeOut);
    playing = waiting = opening = _sounding = _taken = false;
    _partly = _due = false;
    _aim = null;
    error = null;
    cancelSleep();
    _drop();
    notifyListeners();
    _rest?.cancel();
    await _p?.stop();
    final d = _dir;
    // Not at once: often it is another story, or this one again, and opening
    // the network is the longest part of the wait.
    keep == Duration.zero ? await _closeEngine() : _restSoon();
    if (!active && d != null) {
      try {
        if (await d.exists()) await d.delete(recursive: true);
      } catch (_) {}
    }
  }

  // --------------------------------------------------------- the place

  /// Where the reading was, and parts read to the end, while locked.
  final _left = <String, Place>{};
  final _leftRead = <(String, String)>{};
  void _keep({bool end = false}) {
    final p = now, id = nodeId;
    if (p == null || id == null) return;
    _kept = DateTime.now();
    final v = _vault;
    final place = end
        ? Place(p.partId, p.item, into: 1, quote: p.quote)
        : p.place;
    if (v == null) {
      _left[id] = place;
      return;
    }
    _write(v, id, place);
  }

  static void _write(Vault v, String id, Place place) {
    final n = v.isDisposed ? null : v.get(id);
    if (n == null) return;
    setPlace(n, place);
    unawaited(v.save(n, touch: false));
  }

  void _partRead(String part) {
    final id = nodeId!;
    final v = _vault;
    if (v == null) {
      _leftRead.add((id, part));
    } else {
      _writeRead(v, id, part);
    }
  }

  static void _writeRead(Vault v, String id, String part) {
    final n = v.isDisposed ? null : v.get(id);
    if (n == null || readParts(n).contains(part)) return;
    setRead(n, part, true);
    unawaited(v.save(n, touch: false));
  }

  /// The app locked itself while it read with the screen off: it reads on
  /// (the text is in memory), and nothing is written. Locked by hand, it
  /// falls silent.
  void lockUp() {
    if (!active) return;
    _keep();
    if (_front || !playing) {
      unawaited(stop());
      _vault = null;
      return;
    }
    _vault = null;
    notifyListeners();
  }

  void unlocked(Vault v) {
    // Another vault (a false password) knows none of them: kept for later.
    _left.removeWhere((id, place) {
      if (v.get(id) == null) return false;
      _write(v, id, place);
      return true;
    });
    _leftRead.removeWhere((x) {
      if (v.get(x.$1) == null) return false;
      _writeRead(v, x.$1, x.$2);
      return true;
    });
    if (active && v.get(nodeId!) != null) {
      _vault = v;
      v.beforeClose.add(_takeOut);
      _stash.clear();
      notifyListeners();
    }
  }

  // ---------------------------------------------------------- the timer

  DateTime? sleepAt;
  bool sleepAtPart = false;
  bool get sleepOn => sleepAt != null || sleepAtPart;
  void sleepIn(Duration d) {
    sleepAtPart = false;
    sleepAt = DateTime.now().add(d);
    notifyListeners();
  }

  void sleepAfterPart() {
    sleepAt = null;
    sleepAtPart = true;
    notifyListeners();
  }

  void cancelSleep() {
    sleepAt = null;
    sleepAtPart = false;
    notifyListeners();
  }

  /// Falls silent between phrases, never in the middle of a word.
  bool _sleepOver(bool part) {
    final at = sleepAt;
    if (!(sleepAtPart && part) && !(at != null && DateTime.now().isAfter(at))) {
      return false;
    }
    cancelSleep();
    playing = waiting = false;
    _keep();
    notifyListeners();
    _restSoon();
    return true;
  }

  @visibleForTesting
  Future<void> reset() async {
    await stop();
    _rest?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    // A voice only tried out holds the network too.
    await _closeEngine();
    await _p?.dispose();
    await _tryPlayer?.dispose();
    _p = _tryPlayer = null;
    _vault = null;
    _left.clear();
    _leftRead.clear();
    _shown = 0;
    pace = _cost = null;
    _opened = false;
    rate = 1;
  }
}

/// Where the voices of [node] are kept: the nearest folder with voices
/// common for its stories, unless the story has its own.
Node castHome(Vault vault, Node node) {
  if (node.isFolder || node.data['castOwn'] == true) return node;
  for (final f in vault.path(node.parentId).reversed) {
    if (f.data['cast'] is Map) return f;
  }
  return node;
}

Cast castOf(Vault vault, Node node) => Cast.of(node, castHome(vault, node));

/// Stories with something to read among [nodes], in their order.
List<Node> storiesToHear(Iterable<Node> nodes) => [
  for (final n in nodes)
    if (isStory(n) && storyParts(n).any((s) => !s.isBlank)) n,
];

/// Those of [folder], its subfolders too, that read with its voices.
List<Node> storiesOfVoices(Vault vault, Node folder) => [
  for (final n in storiesToHear(vault.notesUnder(folder.id)))
    if (castHome(vault, n) == folder) n,
];

/// Makes the voices of [folder] common for all its stories; what was
/// already chosen in them is taken along.
void shareCast(Vault vault, Node folder, {Node? from}) {
  final casts = [
    for (final n in storiesToHear(vault.notesUnder(folder.id)))
      if (n != from && n.data['cast'] is Map && castHome(vault, n) == n)
        Cast.of(n),
  ]..sort((a, b) => b.people.length.compareTo(a.people.length));
  if (from != null) casts.insert(0, Cast.of(from));
  final cast = casts.firstOrNull ?? Cast();
  for (final c in casts.skip(1)) {
    cast.not.addAll(c.not);
    cast.people.addAll(c.people.where((p) => cast.byId(p.id) == null));
  }
  folder.data['cast'] = cast.toJson();
}

/// The voices of [node], with those found in its text; kept if it changed.
/// Of a folder — found in all its stories.
Future<Cast> gatherCast(Vault vault, Node node) async {
  if (node.isFolder && node.data['cast'] is! Map) shareCast(vault, node);
  final home = castHome(vault, node);
  final cast = Cast.of(node, home);
  String now() => jsonEncode([
    home.data['cast'],
    node.data['castFixes'],
    node.data['castSeen'],
  ]);
  final before = now();
  if (cast.author.voice.isEmpty) {
    cast.author.voice = vault.settings.speech['author'] as String? ?? '';
  }
  final texts = [
    for (final n in node.isFolder ? storiesOfVoices(vault, node) : [node])
      (storyLines(n), Cast.of(n).fixes),
  ];
  final not = cast.not;
  final plain = await ReadAloud.plainWords;
  // Whether a name is a stray one is told by all the stories it is kept for.
  final whole = home.isFolder && home != node
      ? [
          for (final n in storiesOfVoices(vault, home))
            for (final l in storyLines(n))
              if (!l.scene) l.text,
        ]
      : [
          for (final (text, _) in texts)
            for (final l in text)
              if (!l.scene) l.text,
        ];
  final kept = {
    for (final n in home.isFolder ? storiesOfVoices(vault, home) : [node])
      ...Cast.of(n).fixes.values,
  };
  final had = cast.people;
  final stray = await Isolate.run(() {
    openPlain(plain);
    return strayPeople(whole, had);
  });
  cast.people.removeWhere((p) => stray.contains(p.id) && !kept.contains(p.id));
  final people = cast.people;
  final found = await Isolate.run(() {
    openPlain(plain);
    final all = <String, Person>{};
    final lines = <String, int>{};
    for (final (text, fixes) in texts) {
      final l = readStory(text, people: people, fixes: fixes, not: not);
      for (final p in l.people) {
        // Those already known come back as the same objects.
        lines[p.id] = (lines[p.id] ?? 0) + p.lines;
        (all[p.id] ??= p).her ??= p.her;
      }
    }
    for (final p in all.values) {
      p.lines = lines[p.id]!;
    }
    return all.values.toList()..sort((a, b) => b.lines.compareTo(a.lines));
  });
  final store = VoiceStore.instance;
  List<String> of(bool her) {
    final l = store.of(her: her);
    return l.isNotEmpty
        ? l
        : [
            for (final v in VoiceStore.voices)
              if (v.her == her) v.id,
          ];
  }

  cast
    ..here = {for (final p in found) p.id: p.lines}
    ..meet(found, hers: of(true), his: of(false), some: home != node)
    ..keep(node);
  if (!node.isFolder) node.data['castSeen'] = storyParts(node).length;
  if (now() != before && !vault.isDisposed) await saveCast(vault, node, cast);
  return cast;
}

Future<void> saveCast(Vault vault, Node node, Cast cast) async {
  cast.keep(node);
  await vault.save(node, touch: false);
  if (cast.home case final h? when h != node) await vault.save(h, touch: false);
}

/// The voices of [node] as they were found before; the whole book is gone
/// through ([gatherCast]) only when it was not yet, or has other parts now.
Future<Cast> knownCast(Vault vault, Node node) async =>
    node.data['castSeen'] == storyParts(node).length
    ? castOf(vault, node)
    : await gatherCast(vault, node);

/// The phrases of [node], or of its part [only], with its voices as they are
/// now.
Future<(List<Phrase>, Cast)> phrasesOfNode(
  Vault v,
  Node node, {
  String? only,
}) async {
  final b = await ReadAloud._cut(v, node, castOf(v, node), only: only);
  return (b.phrases, b.cast);
}

/// The names of the parts as they are read.
List<String> partNamesOf(Node node) {
  final parts = storyParts(node);
  return [
    for (final (i, s) in parts.indexed)
      parts.length == 1 && s.title.trim().isEmpty
          ? node.displayTitle
          : partName(i, s),
  ];
}

/// The «Разметка» [text] tried on [node]: what of it found its place.
Future<Directed> tryScore(Vault v, Node node, String text) async {
  final b = await ReadAloud._cut(v, node, castOf(v, node), score: text);
  return b.directed!;
}

/// Every line of [node], or of its part [only], with who says it.
Future<List<Spoken>> linesOf(Node node, Cast cast, {String? only}) async {
  final lines = storyLines(node, only: only);
  final people = cast.people;
  final fixes = cast.fixes;
  final not = cast.not;
  final plain = await ReadAloud.plainWords;
  return Isolate.run(() {
    openPlain(plain);
    return readStory(lines, people: people, fixes: fixes, not: not).lines;
  });
}
