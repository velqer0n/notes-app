import '../part_lock.dart';
import '../../data/translate_text.dart' show translateLangs;
import '../../services/text_translate.dart';
import 'translate_story.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../data/day_log.dart';
import '../../data/file_place.dart';
import '../../data/models.dart';
import '../../data/story.dart';
import '../../data/story_names.dart' show isNameIn;
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../../data/templates.dart';
import '../screens/bodies/note_body.dart' show openWikiLink;
import '../screens/editor_screen.dart';
import '../../data/speech.dart';
import '../../services/read_aloud.dart';
import 'cast_screen.dart';
import 'quote_card.dart';
import 'reader_look.dart';
import 'say_bar.dart';
import 'story_page.dart';
import 'story_recall.dart';
import 'phrase_sheet.dart';
import 'story_sheets.dart';
import 'words_screen.dart';
import 'writer_screen.dart';
import '../screens/replace_screen.dart';
import '../widgets/quiet_builder.dart';
import '../widgets/reading_line.dart';
import '../widgets/gone_page.dart';

/// Opens the story [node] for reading: at [at], else where it was left.
Future<void> openReader(
  BuildContext context,
  Node node, {
  Place? at,
  String find = '',
  bool fromCard = false,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) =>
        ReaderScreen(nodeId: node.id, at: at, find: find, fromCard: fromCard),
  ),
);

/// The note opened from the reader: reading goes on by going back.
const storyCardRoute = 'storyCard';

class ReaderScreen extends StatefulWidget {
  final String nodeId;
  final Place? at;

  /// Words shown lit (opened from a search).
  final String find;

  /// Opened from the story's note.
  final bool fromCard;
  const ReaderScreen({
    super.key,
    required this.nodeId,
    this.at,
    this.find = '',
    this.fromCard = false,
  });

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen>
    with WidgetsBindingObserver {
  late final Vault _vault = context.vault;
  late final _app = context.app;
  late final _services = context.services;
  late final Node node = _vault.get(widget.nodeId)!;
  final _scaffold = GlobalKey<ScaffoldState>();
  bool _ready = false;

  late bool _ownLook = node.data['look'] is Map;
  late ReaderLook _look = _keptLook();
  ReaderLook _keptLook() => ReaderLook.fromJson(switch (node.data['look']) {
    final Map m => m.cast<String, dynamic>(),
    _ => _vault.settings.reader,
  });
  late final _clock = ReadClock(_vault, node);

  /// Days since it was open last, told of once.
  int _gone = 0;
  late List<Section> _parts;
  final _items = <int, List<StoryItem>>{};
  final _tinted = <String, List<Tint>>{};
  final _booked = <String>{};
  late String _find = widget.find;

  /// Where the reader is: the part, the item in its list (0 = its name).
  int _part = 0;
  int _item = 0;
  double _into = 0;
  (int, int)? _page;

  /// The same for the bottom of the screen (scrolled text).
  int _low = 0;
  double _lowInto = 0;

  /// Moving there starts the text widget anew.
  int _rev = 0;
  PageController? _swipe;
  GlobalKey<PagedTextState> _paged = GlobalKey();

  /// Before the last jump, for the way back.
  Place? _cameFrom;

  bool _bars = false;
  bool _auto = false;
  Timer? _saveTimer;
  Timer? _lookTimer;
  Timer? _nightTimer;
  bool _wasDark = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    WidgetsBinding.instance.addObserver(this);
    addRecent(_vault, node);
    _app.beforeLock.add(_flush);
    _setKeys();
    _clock.touch();
    _nightTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      final dark = _look.page.dark;
      if (_look.night == null || dark == _wasDark) return;
      _wasDark = dark;
      if (mounted) setState(_readMarks);
    });
    _wasDark = _look.page.dark;
    if (placeOf(node) != null) _gone = daysAway(node, _vault.clock());
    unawaited(_services.keepScreenOn(true));
    if (_look.light != null) unawaited(_services.setBrightness(_look.light));
    _load();
    ReadAloud.instance.addListener(_heard);
    if (castHome(_vault, node).data['cast'] is Map) {
      ReadAloud.instance.prepare();
    }
    _slowTimer = Timer(
      Duration(
        seconds: math.min(
          30,
          _parts.fold(0, (a, s) => a + s.words) ~/ (readingSpeed / 15),
        ),
      ),
      () {
        _slow = true;
        if (_ended) _remember();
      },
    );
    // Read aloud now: right where it sounds.
    final at = widget.at ?? _saying?.place ?? placeOf(node);
    if (at != null) _aim(at);
    _heard();
    _bars = at == null;
  }

  // ------------------------------------------------------- read aloud

  final _aloud = ReadAloud.instance;
  bool _saysThis = false;
  Phrase? _said;

  /// The page was turned away from the words that sound.
  bool _away = false;

  /// What of this story sounds now.
  Phrase? get _saying => _aloud.nodeId == node.id ? _aloud.now : null;

  /// The phrase is on the screen.
  bool _sees(Phrase p) {
    final item = p.item < 0 ? 0 : p.item + 1;
    final into = p.size == 0 ? 0.0 : p.from / p.size;
    if (_look.mode == ReadMode.pages) {
      return _paged.currentState?.shows(p.part, item, into) ?? false;
    }
    if (p.part != _part) return false;
    final before = item < _item || item == _item && into < _into;
    final after = item > _low || item == _low && into > _lowInto - 0.02;
    return !before && !after;
  }

  void _heard() {
    final on = _aloud.nodeId == node.id;
    if (on != _saysThis) {
      _saysThis = on;
      _setKeys();
      // Under this screen the bar of the app is not needed.
      _aloud.show(on);
      if (on) _bars = _auto = false;
    }
    final p = _saying;
    if (identical(p, _said) || !mounted) {
      if (mounted) _redraw();
      return;
    }
    final was = _said;
    _said = p;
    if (p != null && !_sees(p)) {
      // Turned away by hand: it is not pulled back.
      final followed = was == null || !_away && _sees(was);
      if (followed) {
        _away = false;
        _toSaid(p);
      } else {
        _away = true;
      }
    } else {
      _away = false;
    }
    _redraw();
  }

  bool _asked = false;
  void _redraw() {
    if (_asked) return;
    _asked = true;
    scheduleMicrotask(() {
      _asked = false;
      if (mounted) setState(() {});
    });
  }

  void _toSaid(Phrase p) {
    _away = false;
    final item = p.item < 0 ? 0 : p.item + 1;
    final into = p.size == 0 ? 0.0 : p.from / p.size;
    scheduleMicrotask(() {
      if (!mounted) return;
      setState(() {
        _part = p.part;
        _item = item;
        _into = into;
        _restart();
      });
    });
  }

  void _load() {
    _parts = storyParts(node);
    _items.clear();
    _feedCache = null;
    _readMarks();
  }

  void _readMarks() {
    _tinted.clear();
    _booked.clear();
    for (final m in marksOf(node)) {
      final p = _parts.indexWhere((s) => s.id == m.part);
      if (p < 0) continue;
      // [0] is the part's name, the last one its end.
      final list = _of(p);
      final at = m.find(list.sublist(1, list.length - 1));
      if (at == null) continue;
      final key = '$p:${at.$1}';
      if (m.isBookmark) {
        _booked.add(key);
      } else {
        (_tinted[key] ??= []).add(
          Tint(
            at.$2,
            at.$2 + m.quote.length,
            Color(m.color!).withValues(alpha: _look.page.dark ? 0.35 : 0.5),
          ),
        );
      }
    }
  }

  List<StoryItem> _of(int part) => _items[part] ??= [
    StoryItem(ItemKind.heading, part: part),
    ...storyItems(_parts[part], part),
    StoryItem(ItemKind.end, part: part),
  ];

  List<StoryItem>? _feedCache;
  List<StoryItem> get _feed =>
      _feedCache ??= [for (var p = 0; p < _parts.length; p++) ..._of(p)];
  int _feedStart(int part) {
    var n = 0;
    for (var p = 0; p < part; p++) {
      n += _of(p).length;
    }
    return n;
  }

  void _aim(Place at) {
    final p = _parts.indexWhere((s) => s.id == at.part);
    if (p < 0) return;
    _part = p;
    final list = _of(p);
    final body = list.sublist(1, list.length - 1);
    // The very beginning shows the part's name too.
    final i = at.index < 0 || body.isEmpty ? 0 : at.find(body) + 1;
    _item = i == 1 && at.into == 0 ? 0 : i;
    _into = at.into;
  }

  Place get _here {
    if (_parts.isEmpty) return const Place('', 0);
    final list = _of(_part);
    final i = list[_item.clamp(0, list.length - 1)];
    final id = _parts[_part].id;
    if (i.kind == ItemKind.heading) return Place(id, -1);
    if (i.kind == ItemKind.end) {
      return list.length > 2
          ? Place.at(id, list[list.length - 2], 1)
          : Place(id, -1);
    }
    return Place.at(id, i, _into);
  }

  /// Goes there; the way back is offered.
  void _go(Place at, {bool back = true}) {
    if (back) _cameFrom = _here;
    setState(() {
      _aim(at);
      _restart();
    });
    _remember();
  }

  void _restart() {
    _rev++;
    _paged = GlobalKey();
    final old = _swipe;
    _swipe = null;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void _toPart(int part, {bool animate = false}) {
    if (part < 0 || part >= _parts.length) return;
    if (animate && _look.mode == ReadMode.scroll && _swipe != null) {
      _swipe!.animateToPage(
        part,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
      return;
    }
    _go(Place(_parts[part].id, -1), back: false);
  }

  void _moved(int part, int item, double into, {(int, int)? page}) {
    final show = part != _part || page != _page;
    _part = part;
    _item = item;
    _into = into;
    _page = page;
    _remember();
    // The line below follows; during layout it waits for the frame.
    _progress.value++;
    if (show && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  final _progress = ValueNotifier(0);

  void _remember() {
    if (_parts.isEmpty) return;
    _clock.touch();
    _dirty = true;
    _saveTimer ??= Timer(const Duration(seconds: 4), _flush);
  }

  bool _dirty = false;
  void _flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_dirty || _vault.isDisposed || _vault.get(node.id) == null) return;
    _dirty = false;
    setPlace(node, _here);
    setSeen(node, _vault.clock());
    _keepStatus();
    // Not an edit: no new date.
    unawaited(_vault.save(node, touch: false));
    if (_vault.isGuest(node)) keepFilePlace(_vault, node);
  }

  /// Looked through in a moment is not read.
  bool _slow = false;
  bool _ended = false;
  Timer? _slowTimer;

  /// «Хочу прочитать» → «Читаю» → «Прочитано» go by themselves; what the
  /// user chose otherwise stays.
  void _keepStatus() {
    if (isOwnStory(node)) return;
    final s = node.str('status');
    if (_ended && _slow) {
      if (const {'', storyToRead, storyReading}.contains(s)) {
        node.data['status'] = storyRead;
      }
    } else if (s == storyToRead && (_part > 0 || _here.index > 2)) {
      node.data['status'] = storyReading;
    }
  }

  void _done(int part) {
    if (part >= _parts.length || _parts[part].isBlank) return;
    if (part == _parts.length - 1 && !_ended) {
      _ended = true;
      _remember();
    }
    final id = _parts[part].id;
    if (readParts(node).contains(id)) return;
    setRead(node, id, true);
    _remember();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _clock.paused = state != AppLifecycleState.resumed;
    if (state != AppLifecycleState.resumed) {
      _flush();
      if (_auto) setState(() => _auto = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _aloud.removeListener(_heard);
    if (_saysThis) _aloud.show(false);
    _app.beforeLock.remove(_flush);
    _saveTimer?.cancel();
    _slowTimer?.cancel();
    _nightTimer?.cancel();
    _clock.dispose();
    if (_lookTimer?.isActive ?? false) {
      _lookTimer!.cancel();
      final (app, vault, look) = (_app, _vault, _look);
      final own = _ownLook ? node : null;
      Future.microtask(() => _keepLook(app, vault, look, own));
    }
    _keys.dispose();
    unawaited(_services.keepScreenOn(false));
    if (_look.light != null) unawaited(_services.setBrightness(null));
    // Listeners may not be told while the tree is being torn down.
    Future.microtask(_flush);
    _swipe?.dispose();
    _progress.dispose();
    super.dispose();
  }

  static void _keepLook(AppState app, Vault vault, ReaderLook look, Node? own) {
    if (vault.isDisposed) return;
    if (own != null) {
      if (vault.get(own.id) == null) return;
      own.data['look'] = look.toJson();
      unawaited(vault.save(own, touch: false));
      return;
    }
    unawaited(
      app.updateSettings(vault.settings.copyWith(reader: look.toJson())),
    );
  }

  void _setLook(ReaderLook l) {
    final old = _look;
    if (old.light != l.light) unawaited(_services.setBrightness(l.light));
    setState(() {
      _look = l;
      _setKeys();
      if (old.mode != l.mode) {
        _auto = false;
        _restart();
      }
      if (old.page.dark != l.page.dark) _readMarks();
    });
    _lookTimer?.cancel();
    _lookTimer = Timer(
      const Duration(milliseconds: 700),
      () => _keepLook(_app, _vault, _look, _ownLook ? node : null),
    );
  }

  Future<void> _openLook() async {
    setState(() => _bars = false);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // The page stays in sight, undimmed.
      barrierColor: Colors.transparent,
      builder: (_) => LookSheet(
        look: _look,
        onChanged: _setLook,
        own: _ownLook,
        onOwn: _setOwn,
      ),
    );
  }

  /// This book gets a look of its own (as it is now), or goes back to that
  /// of the others.
  ReaderLook _setOwn(bool on) {
    // What was changed a moment ago belongs where it was changed.
    if (_lookTimer?.isActive ?? false) {
      _lookTimer!.cancel();
      _keepLook(_app, _vault, _look, _ownLook ? node : null);
    }
    _ownLook = on;
    if (on) {
      node.data['look'] = _look.toJson();
    } else {
      node.data.remove('look');
    }
    unawaited(_vault.save(node, touch: false));
    if (!on) {
      final l = _keptLook();
      _setLook(l);
      return l;
    }
    return _look;
  }

  Future<void> _pictures() async {
    final at = await Navigator.push<Place>(
      context,
      MaterialPageRoute(
        builder: (_) => StoryPicturesScreen(
          node: node,
          parts: _parts,
          part: _part,
          index: _here.index,
        ),
      ),
    );
    if (at != null && mounted) _go(at);
  }

  bool get _hasPictures => _parts.any((s) => s.images.isNotEmpty);

  Future<void> _search() async {
    final r = await showStoryFind(context, node, initial: _find);
    if (r == null || !mounted) return;
    final (hit, q) = r;
    setState(() => _find = q);
    _go(Place.at(_parts[hit.part].id, _of(hit.part)[hit.index + 1]));
  }

  /// The note of the story: its cover, parts, author, marks.
  Future<void> _card() async {
    _flush();
    // Opened from there: it is right below.
    if (widget.fromCard) {
      Navigator.pop(context);
      return;
    }
    final to = await Navigator.push<Place>(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: storyCardRoute),
        builder: (_) => EditorScreen(nodeId: node.id),
      ),
    );
    if (!mounted || _vault.get(node.id) == null) return;
    final here = _here;
    setState(() {
      _load();
      if (_parts.isEmpty) return;
      _part = _part.clamp(0, _parts.length - 1);
      _aim(to ?? here);
      _restart();
    });
  }

  Future<void> _replace() async {
    _flush();
    await openReplace(
      context,
      node,
      find: _find,
      reread: () {
        if (!mounted || _vault.get(node.id) == null) return;
        final here = _here;
        setState(() {
          _load();
          if (_parts.isEmpty) return;
          _part = _part.clamp(0, _parts.length - 1);
          _aim(here);
          _restart();
        });
      },
    );
  }

  Future<void> _edit([Place? at]) async {
    _flush();
    final here = at ?? _here;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            WriterScreen(nodeId: node.id, at: here, fromReader: true),
      ),
    );
    if (!mounted || _vault.get(node.id) == null) return;
    setState(() {
      _load();
      if (_parts.isEmpty) return;
      _part = _part.clamp(0, _parts.length - 1);
      _aim(placeOf(node) ?? here);
      _restart();
    });
  }

  void _bookmark([StoryItem? item]) {
    final place = item == null ? _here : Place.at(_parts[item.part].id, item);
    final part = _parts.indexWhere((s) => s.id == place.part);
    if (part < 0) return;
    final body = storyItems(_parts[part], part);
    if (body.isEmpty) return;
    final index = place.index < 0 ? 0 : place.find(body);
    final marks = marksOf(node);
    final had = marks
        .where(
          (m) =>
              m.isBookmark && m.part == place.part && m.find(body)?.$1 == index,
        )
        .toList();
    if (had.isNotEmpty) {
      marks.removeWhere((m) => had.any((h) => h.id == m.id));
    } else {
      final at = Place.at(place.part, body[index]);
      marks.add(
        StoryMark(
          part: at.part,
          index: index,
          quote: at.quote,
          at: DateTime.now(),
        ),
      );
    }
    _keepMarks(marks);
    showSnack(context, had.isEmpty ? 'Закладка поставлена' : 'Закладка убрана');
  }

  void _keepMarks(List<StoryMark> marks) {
    setMarks(node, marks);
    setState(_readMarks);
    _dirty = true;
    _flush();
  }

  bool get _bookedHere {
    if (_parts.isEmpty) return false;
    return _booked.contains('$_part:${math.max(0, _here.index)}');
  }

  Future<void> _hold(StoryItem item, int offset) async {
    unawaited(HapticFeedback.selectionClick());
    final r = await showHoldSheet(
      context,
      item,
      offset,
      isName: (w) => isNameIn(_vault, node, _parts, w),
    );
    if (r == null || !mounted) return;
    switch (r) {
      case HoldCopy(:final text):
        await _services.copy(text);
        if (mounted) showSnack(context, 'Скопировано');
      case HoldName(:final word):
        final to = await showName(
          context,
          node,
          _parts,
          word,
          part: item.part,
          index: item.index,
        );
        if (to != null && mounted) _go(to);
      case HoldPicture(:final quote):
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => QuoteCardScreen(
              node: node,
              quote: quote,
              fontFamily: _look.style.fontFamily!,
            ),
          ),
        );
      case HoldBookmark():
        _bookmark(item);
      case HoldListen():
        await listen(
          context,
          node,
          from: Place.at(_parts[item.part].id, item, offset / item.size),
        );
      case HoldWord(:final word):
        await editWord(context, word: word);
      case HoldWho():
        await _who(item);
      case HoldHow():
        await tellHow(context, node, item.part, item.index, offset);
      case HoldEdit():
        await _edit(Place.at(_parts[item.part].id, item));
      case HoldMark(:final quote, :final color, :final note):
        if (quote.isEmpty) return;
        _keepMarks([
          ...marksOf(node),
          StoryMark(
            part: _parts[item.part].id,
            index: item.index,
            quote: quote,
            color: color,
            note: note,
            at: DateTime.now(),
          ),
        ]);
    }
  }

  /// «Это говорит…»: the one chosen is remembered, the lines after it are
  /// thought over again.
  Future<void> _who(StoryItem item) async {
    final part = _parts[item.part].id;
    final key = lineKey(part, item.text);
    final got = await whileWaiting(
      context,
      'Читаю рассказ…',
      knownCast(
        _vault,
        node,
      ).then((c) async => (c, await linesOf(node, c, only: part))),
    );
    if (got == null || !mounted) return;
    final (cast, lines) = got;
    final now = lines.where((l) => l.key == key).firstOrNull;
    final who = await pickSpeaker(
      context,
      cast,
      current: now == null || !now.talks ? byAuthor : now.who,
      fixed: cast.fixes.containsKey(key),
    );
    if (who == null || !mounted) return;
    await fixSpeaker(_vault, node, cast, key, who);
    if (mounted) showSnack(context, 'Запомнил');
  }

  void _recolor(StoryMark m, int color) {
    final marks = marksOf(node);
    for (final x in marks) {
      if (x.id == m.id) x.color = color;
    }
    _keepMarks(marks);
  }

  Future<void> _editMark(StoryMark m, {required bool remove}) async {
    if (remove) {
      _keepMarks([...marksOf(node)]..removeWhere((x) => x.id == m.id));
      Toasts.instance.show(
        'Убрано',
        action: ToastAction('ВЕРНУТЬ', () {
          if (mounted) return _keepMarks([...marksOf(node), m]);
          // The book was closed by now.
          if (_vault.isDisposed || _vault.get(node.id) == null) return;
          setMarks(node, [...marksOf(node), m]);
          unawaited(_vault.save(node, touch: false));
        }),
      );
      return;
    }
    final t = await promptText(context, 'Заметка', initial: m.note);
    if (t == null || !mounted) return;
    final marks = marksOf(node);
    for (final x in marks) {
      if (x.id == m.id) x.note = t.trim();
    }
    _keepMarks(marks);
  }

  List<Tint> _tints(StoryItem i) {
    final p = _saying;
    final own = [
      ...?_tinted['${i.part}:${i.index}'],
      if (p != null && p.part == i.part && p.item == i.index && p.size > 0)
        Tint(
          p.from,
          p.to.clamp(0, i.text.length),
          _look.page.dark ? const Color(0x5542A5F5) : const Color(0x6690CAF9),
        ),
    ];
    if (_find.isEmpty) return own;
    String norm(String s) => s.toLowerCase().replaceAll('ё', 'е');
    final t = norm(i.text);
    final q = norm(_find);
    if (t.length != i.text.length || !t.contains(q)) return own;
    return [
      ...own,
      for (var at = t.indexOf(q); at >= 0; at = t.indexOf(q, at + q.length))
        Tint(at, at + q.length, const Color(0x99FF9800)),
    ];
  }

  String _volumeAt(int part) {
    final vol = _parts[part].vol;
    if (vol.isEmpty || part > 0 && _parts[part - 1].vol == vol) return '';
    return volumesOf(node).where((v) => v.id == vol).firstOrNull?.name ?? '';
  }

  PageHost get _host => PageHost(
    look: _look,
    nameOf: (p) => _parts.length == 1 && _parts[p].title.trim().isEmpty
        ? node.displayTitle
        : partName(p, _parts[p]),
    volumeOf: _volumeAt,
    tints: _tints,
    bookmarked: (i) => _booked.contains('${i.part}:${i.index}'),
    onLink: (t) => openWikiLink(context, t, near: node),
    onHold: _hold,
    onImage: (id) => openNotePictures(context, node, id),
    ending: _ending,
  );

  Widget _ending(int part) {
    final last = part + 1 >= _parts.length;
    final feed = _look.mode == ReadMode.feed;
    final page = _look.page;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: _look.size * 2),
      child: Column(
        children: [
          if (_parts[part].isBlank)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                'Здесь пока пусто',
                style: TextStyle(color: page.dim),
              ),
            ),
          if (last)
            Text(
              _parts.length == 1 ||
                      const {
                        'Закончен',
                        storyRead,
                        'Любимое',
                      }.contains(node.str('status'))
                  ? 'Конец'
                  : 'Это последняя часть',
              style: TextStyle(color: page.dim),
            )
          else if (feed)
            Divider(color: page.dim)
          else
            OutlinedButton(
              key: const Key('nextPart'),
              style: OutlinedButton.styleFrom(
                foregroundColor: page.ink,
                side: BorderSide(color: page.dim),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
              ),
              onPressed: () => _toPart(part + 1, animate: true),
              child: Text(
                'Дальше: ${partName(part + 1, _parts[part + 1])}',
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }

  /// How much of the part's text stands before item [item], 0…1.
  double _behind(int item, double into) {
    var before = 0.0;
    var all = 0.0;
    for (final (i, x) in _of(_part).indexed) {
      if (x.index < 0) continue;
      all += x.size;
      if (i < item) before += x.size;
      if (i == item) before += x.size * into;
    }
    return all == 0 ? 0 : (before / all).clamp(0, 1);
  }

  /// How far in the part: 0 with its beginning on the screen, 1 with its
  /// end; and how much of it the screen holds.
  (double, double) get _seen {
    if (_page case (final p, final n)) {
      return (n < 2 ? 1 : p / (n - 1), 1 / n);
    }
    final top = _behind(_item, _into);
    final low = math.max(top, _behind(_low, _lowInto));
    final rest = top + 1 - low;
    return (rest <= 0 ? 1 : top / rest, low - top);
  }

  double get _share => _seen.$1;

  void _seek(double share) {
    final list = _of(_part);
    final all = list.where((x) => x.index >= 0).fold(0, (a, x) => a + x.size);
    var left = all * share * (1 - _seen.$2);
    for (final (i, x) in list.indexed) {
      if (x.index < 0) continue;
      if (left <= x.size || i == list.length - 2) {
        _go(
          share <= 0.001
              ? Place(_parts[_part].id, -1)
              : Place.at(_parts[_part].id, x, (left / x.size).clamp(0, 0.99)),
          back: false,
        );
        return;
      }
      left -= x.size;
    }
  }

  /// By parts: the next one is built before it is turned to.
  final _turners = <int, void Function(int way)>{};

  /// A page or a screenful on (1) or back (−1).
  void _turn(int way) => _look.mode == ReadMode.pages
      ? _paged.currentState?.turn(way)
      : _turners[_look.mode == ReadMode.scroll ? _part : -1]?.call(way);

  /// Being read aloud, the buttons are for the sound again.
  void _setKeys() => _keys.set(_look.keys && !_saysThis);
  late final _keys = TurnKeys(
    _services,
    () => context,
    (on) => _turn(on ? 1 : -1),
  );

  void _tap(TapUpDetails d) {
    if (_look.mode != ReadMode.pages && _look.taps && !_bars && !_auto) {
      final h = MediaQuery.sizeOf(context).height;
      if (d.globalPosition.dy < h * 0.25) return _turn(-1);
      if (d.globalPosition.dy > h * 0.75) return _turn(1);
    }
    if (_look.mode == ReadMode.pages && !_bars) {
      final w = MediaQuery.sizeOf(context).width;
      if (d.globalPosition.dx < w * 0.28) {
        _paged.currentState?.turn(-1);
        return;
      }
      if (d.globalPosition.dx > w * 0.72) {
        _paged.currentState?.turn(1);
        return;
      }
    }
    setState(() => _bars = !_bars);
  }

  Widget _text() {
    final host = _host;
    final auto = _auto ? 6.0 + _look.speed * 7 : 0.0;
    switch (_look.mode) {
      case ReadMode.pages:
        return PagedText(
          key: _paged,
          itemsOf: _of,
          parts: _parts.length,
          host: host,
          part: _part,
          start: _item,
          into: _into,
          onMove: (part, item, into, page, pages) {
            _moved(part, item, into, page: (page, pages));
            if (page + 1 == pages) _done(part);
          },
        );
      case ReadMode.feed:
        final all = _feed;
        return ScrollText(
          items: all,
          onTurner: (t) => _turners[-1] = t,
          host: host,
          start: _feedStart(_part) + _item,
          into: _into,
          auto: auto,
          onAutoEnd: () => setState(() => _auto = false),
          onMove: (i, into, atEnd, low, lowInto) {
            final part = all[i].part;
            _low = low - _feedStart(part);
            _lowInto = lowInto;
            if (part > _part) _done(part - 1);
            if (atEnd) _done(_parts.length - 1);
            _moved(part, i - _feedStart(part), into);
          },
        );
      case ReadMode.scroll:
        _swipe ??= PageController(initialPage: _part);
        return PageView.builder(
          key: ValueKey('parts$_rev'),
          controller: _swipe,
          itemCount: _parts.length,
          onPageChanged: (p) {
            _low = 0;
            _lowInto = 0;
            _moved(p, 0, 0);
          },
          itemBuilder: (_, p) => ScrollText(
            key: ValueKey('part$p'),
            items: _of(p),
            onTurner: (t) => _turners[p] = t,
            host: host,
            start: p == _part ? _item : 0,
            into: p == _part ? _into : 0,
            auto: p == _part ? auto : 0,
            onAutoEnd: () => setState(() => _auto = false),
            onMove: (i, into, atEnd, low, lowInto) {
              if (p != _part) return;
              _low = low;
              _lowInto = lowInto;
              if (atEnd) _done(p);
              _moved(p, i, into);
            },
          ),
        );
    }
  }

  Widget _status() => ValueListenableBuilder(
    valueListenable: _progress,
    builder: (context, _, _) {
      final share = _share;
      final left = _parts[_part].words * (1 - share);
      return Padding(
        padding: EdgeInsets.fromLTRB(_look.margin, 2, _look.margin, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                [
                  if (_parts.length > 1)
                    'Часть ${_part + 1} из ${_parts.length}',
                  '${(share * 100).round()}%',
                  if (left >= 20) 'ещё ${readingTime(left)}',
                ].join(' · '),
                key: const Key('readerStatus'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: _look.page.dim),
              ),
            ),
            if (_look.clock)
              ClockLine(style: TextStyle(fontSize: 11, color: _look.page.dim)),
            if (_page case (final p, final n))
              Text(
                '${_look.clock ? '  ·  ' : ''}${p + 1}/$n',
                style: TextStyle(fontSize: 11, color: _look.page.dim),
              ),
          ],
        ),
      );
    },
  );

  /// The same story in the other language.
  Node? get _other =>
      translatedFrom(_vault, node) ??
      [for (final l in translateLangs.keys) ?translatedStory(_vault, node, l)]
          .firstOrNull;

  Widget _topBar() => Material(
    elevation: 3,
    child: SafeArea(
      bottom: false,
      child: SizedBox(
        height: 52,
        child: Row(
          children: [
            IconButton(
              key: const Key('readerBack'),
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.maybePop(context),
            ),
            Expanded(
              child: InkWell(
                key: const Key('readerTitle'),
                onTap: _card,
                child: Text(
                  node.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17),
                ),
              ),
            ),
            if (_find.isNotEmpty)
              IconButton(
                key: const Key('findClear'),
                tooltip: 'Убрать подсветку поиска',
                icon: const Icon(Icons.search_off),
                onPressed: () => setState(() => _find = ''),
              ),
            IconButton(
              key: const Key('readerBookmark'),
              tooltip: 'Закладка',
              icon: Icon(_bookedHere ? Icons.bookmark : Icons.bookmark_border),
              onPressed: _parts.isEmpty ? null : _bookmark,
            ),
            IconButton(
              key: const Key('readerCard'),
              tooltip: 'О рассказе: части, автор, обложка',
              icon: const Icon(Icons.info_outline),
              onPressed: _card,
            ),
            IconButton(
              key: const Key('readerEdit'),
              tooltip: 'Править',
              icon: const Icon(Icons.edit),
              onPressed: _parts.isEmpty ? null : _edit,
            ),
            PopupMenuButton<String>(
              key: const Key('readerMore'),
              enabled: _parts.isNotEmpty,
              onSelected: (v) => unawaited(
                v == 'replace'
                    ? _replace()
                    : v == 'translate'
                    ? showTranslateStory(context, node, here: _here)
                    : v == 'other'
                    ? openOther(context, node, _other!, _here)
                    : v == 'pics'
                    ? _pictures()
                    : showBefore(context, _parts, _part, _here.index),
              ),
              itemBuilder: (_) => [
                if (_hasPictures)
                  const PopupMenuItem(
                    key: Key('readerPictures'),
                    value: 'pics',
                    child: Text('Все картинки'),
                  ),
                const PopupMenuItem(
                  key: Key('readerBefore'),
                  value: 'before',
                  child: Text('Что было перед этим'),
                ),
                const PopupMenuItem(
                  key: Key('readerReplace'),
                  value: 'replace',
                  child: Text('Найти и заменить'),
                ),
                const PopupMenuItem(
                  key: Key('readerTranslate'),
                  value: 'translate',
                  child: Locked({Needs.translate}, child: Text('Перевести')),
                ),
                if (_other != null)
                  PopupMenuItem(
                    key: const Key('readerOther'),
                    value: 'other',
                    child: Text(
                      translatedFrom(_vault, node) != null
                          ? 'Это место в оригинале'
                          : 'Это место в переводе',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _bottomBar() => Material(
    elevation: 3,
    child: SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder(
            valueListenable: _progress,
            builder: (_, _, _) => _Seek(
              value: _share,
              onPrev: _part > 0 ? () => _toPart(_part - 1) : null,
              onNext: _part + 1 < _parts.length
                  ? () => _toPart(_part + 1)
                  : null,
              onSeek: _seek,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconButton(
                key: const Key('readerToc'),
                tooltip: 'Оглавление и закладки',
                icon: const Icon(Icons.toc),
                onPressed: () => _scaffold.currentState?.openDrawer(),
              ),
              IconButton(
                key: const Key('readerFind'),
                tooltip: 'Найти',
                icon: const Icon(Icons.search),
                onPressed: _search,
              ),
              IconButton(
                key: const Key('readerListen'),
                tooltip: 'Слушать',
                icon: const Locked.icon({
                  Needs.voice,
                }, child: Icon(Icons.headphones)),
                onPressed: () async {
                  _flush();
                  await listen(context, node, from: _here);
                },
              ),
              if (_look.mode != ReadMode.pages)
                IconButton(
                  key: const Key('readerAuto'),
                  tooltip: 'Листать само',
                  icon: const Icon(Icons.keyboard_double_arrow_down),
                  onPressed: () => setState(() {
                    _auto = true;
                    _bars = false;
                  }),
                ),
              if (_cameFrom != null)
                IconButton(
                  key: const Key('readerReturn'),
                  tooltip: 'Туда, где был',
                  icon: const Icon(Icons.undo),
                  onPressed: () {
                    final to = _cameFrom!;
                    _cameFrom = null;
                    _go(to, back: false);
                  },
                ),
              TextButton(
                key: const Key('readerLook'),
                onPressed: _openLook,
                child: const Text('Аа', style: TextStyle(fontSize: 18)),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  /// Long not opened: the last lines are offered.
  Widget _goneBar() => Positioned(
    left: 12,
    right: 12,
    bottom: 36,
    child: Material(
      key: const Key('goneBar'),
      elevation: 3,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.only(left: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Не открывали $_gone ${manyWord(_gone, 'день', 'дня', 'дней')}',
              ),
            ),
            TextButton(
              key: const Key('goneShow'),
              onPressed: () {
                setState(() => _gone = 0);
                unawaited(showBefore(context, _parts, _part, _here.index));
              },
              child: const Text('НАПОМНИТЬ'),
            ),
            IconButton(
              tooltip: 'Закрыть',
              icon: const Icon(Icons.close, size: 20),
              onPressed: () => setState(() => _gone = 0),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _autoBar() => Positioned(
    right: 12,
    bottom: 40,
    child: Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Медленнее',
            icon: const Icon(Icons.remove),
            onPressed: _look.speed > 0
                ? () => _setLook(_look.copyWith(speed: _look.speed - 1))
                : null,
          ),
          IconButton(
            key: const Key('autoStop'),
            tooltip: 'Стоп',
            icon: const Icon(Icons.pause),
            onPressed: () => setState(() => _auto = false),
          ),
          IconButton(
            tooltip: 'Быстрее',
            icon: const Icon(Icons.add),
            onPressed: _look.speed < 10
                ? () => _setLook(_look.copyWith(speed: _look.speed + 1))
                : null,
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: _vault,
    builder: (context, _) {
      if (_vault.get(node.id) == null || _vault.isHidden(node)) {
        return const GonePage();
      }
      final page = _look.page;
      final over = page.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark;
      return SecureZone(
        active: _vault.path(node.parentId).any((f) => f.isLocked),
        child: AnnotatedRegion(
          value: over.copyWith(statusBarColor: Colors.transparent),
          child: Scaffold(
            key: _scaffold,
            backgroundColor: page.back,
            drawerEnableOpenDragGesture: false,
            drawer: _parts.isEmpty
                ? null
                : StoryContents(
                    node: node,
                    current: _parts[_part].id,
                    onPart: (id) {
                      _scaffold.currentState?.closeDrawer();
                      setState(() => _bars = false);
                      _go(Place(id, -1));
                    },
                    onMark: (m) {
                      _scaffold.currentState?.closeDrawer();
                      setState(() => _bars = false);
                      _go(
                        Place(
                          m.part,
                          m
                                  .find(
                                    storyItems(
                                      _parts.firstWhere((s) => s.id == m.part),
                                      0,
                                    ),
                                  )
                                  ?.$1 ??
                              m.index,
                        ),
                      );
                    },
                    onEditMark: _editMark,
                    onRecolor: _recolor,
                  ),
            body: _parts.isEmpty
                ? Center(
                    child: Text(
                      'Частей пока нет',
                      style: TextStyle(color: page.dim),
                    ),
                  )
                : Stack(
                    children: [
                      SafeArea(
                        child: Column(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                key: const Key('readerText'),
                                behavior: HitTestBehavior.translucent,
                                onTapUp: _tap,
                                child: KeyedSubtree(
                                  key: ValueKey(_rev),
                                  child: _text(),
                                ),
                              ),
                            ),
                            _status(),
                            if (_saysThis)
                              SayBar(
                                node: node,
                                onReturn: _away && _said != null
                                    ? () => _toSaid(_said!)
                                    : null,
                              ),
                          ],
                        ),
                      ),
                      if (_bars) ...[
                        Positioned(top: 0, left: 0, right: 0, child: _topBar()),
                        Positioned(
                          bottom: 0,
                          left: 0,
                          right: 0,
                          child: _bottomBar(),
                        ),
                      ],
                      if (_auto && !_bars) _autoBar(),
                      if (_gone >= 3 && !_bars) _goneBar(),
                    ],
                  ),
          ),
        ),
      );
    },
  );
}

/// How far in the part; dragged, it goes there when let go.
class _Seek extends StatefulWidget {
  final double value;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  final ValueChanged<double> onSeek;
  const _Seek({
    required this.value,
    required this.onPrev,
    required this.onNext,
    required this.onSeek,
  });

  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? _drag;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        key: const Key('prevPartButton'),
        tooltip: 'Предыдущая часть',
        icon: const Icon(Icons.skip_previous),
        onPressed: widget.onPrev,
      ),
      Expanded(
        child: Slider(
          key: const Key('readerSeek'),
          value: _drag ?? widget.value,
          onChanged: (v) => setState(() => _drag = v),
          onChangeEnd: (v) {
            setState(() => _drag = null);
            widget.onSeek(v);
          },
        ),
      ),
      IconButton(
        key: const Key('nextPartButton'),
        tooltip: 'Следующая часть',
        icon: const Icon(Icons.skip_next),
        onPressed: widget.onNext,
      ),
    ],
  );
}
