import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/book_reader.dart';
import '../../data/models.dart';
import '../../data/story.dart';
import '../../data/templates.dart' show storyRead, storyReading, storyToRead;
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show openNode;
import '../screens/bodies/note_body.dart' show WikiSuggestions;
import '../theme.dart';
import '../widgets/attachments_view.dart'
    show EncryptedImage, chooseImageSource, pickImagesFor;
import 'reader_look.dart';
import 'reader_screen.dart';
import 'story_add.dart';
import 'story_import.dart' show askCut, askParts;
import 'story_sheets.dart';
import '../widgets/quiet_builder.dart';
import '../widgets/gone_page.dart';

Future<void> openWriter(
  BuildContext context,
  Node node,
  Place at, {
  bool addPart = false,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => WriterScreen(nodeId: node.id, at: at, addPart: addPart),
  ),
);

/// So many letters at once are pasted, not typed.
const _pasted = 120;

/// The part's text with its pictures drawn in place.
class PartController extends TextEditingController {
  final PartText part;
  PartController(this.part) : super(text: part.text);

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (!text.split('').any(PartText.isPic)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final kids = <InlineSpan>[];
    var at = 0;
    for (var i = 0; i < text.length; i++) {
      if (!PartText.isPic(text[i])) continue;
      if (i > at) kids.add(TextSpan(text: text.substring(at, i)));
      final b = part.pics[text[i]];
      kids.add(
        WidgetSpan(
          child: b == null
              ? const SizedBox(width: 1, height: 1)
              : Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      height: 150,
                      width: 220,
                      child: EncryptedImage(attachmentId: b.ref),
                    ),
                  ),
                ),
        ),
      );
      at = i + 1;
    }
    if (at < text.length) kids.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: kids);
  }
}

/// A story as it is put together: its name, its parts in a row, the text of
/// one of them. New ones begin here too.
class WriterScreen extends StatefulWidget {
  final String nodeId;
  final Place at;

  /// Opened from the reader: «Готово» goes back to it.
  final bool fromReader;

  /// Just created: goes away again when nothing was put in.
  final bool isNew;

  /// Begins with one more part.
  final bool addPart;

  /// What a new story was created with (files kept apart get it too).
  final Map<String, Object>? preset;

  /// Opened again after the lock: what was copied since then is offered.
  final DateTime? since;
  const WriterScreen({
    super.key,
    required this.nodeId,
    required this.at,
    this.fromReader = false,
    this.isNew = false,
    this.addPart = false,
    this.preset,
    this.since,
  });

  @override
  State<WriterScreen> createState() => _WriterScreenState();
}

class _WriterScreenState extends State<WriterScreen>
    with WidgetsBindingObserver {
  late final Vault _vault = context.vault;
  late final _app = context.app;
  late final Node node = _vault.get(widget.nodeId)!;
  final _scaffold = GlobalKey<ScaffoldState>();
  final _focus = FocusNode();
  final _strip = ScrollController();
  late final _name = TextEditingController(text: node.title);
  bool _ready = false;
  bool _gone = false;

  /// Parts begun here: left empty they are not kept.
  final _fresh = <String>{};

  /// The text as last seen, to tell what was pasted.
  String _seen = '';
  bool _undoing = false;

  /// Chapters in the text of this part (it can be cut at them).
  List<FoundPart> _found = const [];

  /// Offers waved away: a part's id, copied words, a story's id.
  final _no = <String>{};

  /// Copied in another app while this one was left.
  String _clip = '';
  bool _away = false;
  DateTime? _awayAt;

  /// The story there already is.
  Node? _same;

  late List<Section> _parts;
  late String _id;
  late PartController _text;
  late TextEditingController _title;
  late UndoHistoryController _undo;
  Timer? _wait;
  bool _dirty = false;
  DateTime? _versionAt;

  /// The writers open now, by note: «ВЕРНУТЬ» may come after this one was
  /// left and opened again.
  static final _now = <String, _WriterScreenState>{};
  _WriterScreenState? get _shown {
    final w = _now[node.id];
    return w == null || !w.mounted || w._gone ? null : w;
  }

  int get _index => _parts.indexWhere((s) => s.id == _id);
  Section get _part => _parts[_index];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    _now[node.id] = this;
    WidgetsBinding.instance.addObserver(this);
    _app.beforeLock.add(_beforeLock);
    _parts = storyParts(node);
    if (_parts.isEmpty) {
      _parts = [Section()];
      _fresh.add(_parts.single.id);
      node.sections = _parts;
    } else if (widget.addPart) {
      _parts = [..._parts, Section()..vol = _parts.last.vol];
      _fresh.add(_parts.last.id);
      node.sections = _parts;
      _open(_parts.last.id);
      return;
    }
    if (widget.since case final since?) {
      _awayAt = since;
      _lookClip();
    }
    _open(
      _parts.any((s) => s.id == widget.at.part)
          ? widget.at.part
          : _parts.first.id,
      widget.at,
    );
  }

  /// Takes part [id] on the screen, the cursor at [at] (else at its end).
  void _open(String id, [Place? at]) {
    _id = id;
    final t = PartText.of(_part);
    _text = PartController(t);
    _title = TextEditingController(text: _part.title);
    _undo = UndoHistoryController();
    var offset = t.text.length;
    if (at != null && at.index >= 0 && at.part == id) {
      final items = storyItems(_part, 0);
      if (items.isNotEmpty) {
        offset = t.offsetOf(at.find(items));
      }
    }
    _text.selection = TextSelection.collapsed(offset: offset);
    _words = _part.words;
    _seen = t.text;
    _found = findParts(t.text);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_strip.hasClients) return;
      final p = _strip.position;
      _strip.jumpTo(
        (_index * _chip - p.viewportDimension / 2 + _chip / 2).clamp(
          0,
          p.maxScrollExtent,
        ),
      );
    });
  }

  void _swap(String id, [Place? at]) {
    // On its way out: a part begun and left empty is gone by now.
    if (_gone) return;
    _flush();
    final old = [_text, _title, _undo];
    setState(() {
      _parts = storyParts(node);
      if (_parts.isEmpty) {
        _parts = [Section()];
        _fresh.add(_parts.single.id);
        node.sections = _parts;
      }
      // Brought back or taken away meanwhile by a message of before.
      final known = _parts.any((s) => s.id == id);
      _open(known ? id : _parts.first.id, known ? at : null);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in old) {
        c.dispose();
      }
      if (mounted) _focus.requestFocus();
    });
  }

  int _words = 0;

  void _changed() {
    _dirty = true;
    _seen = _text.text;
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 900), () {
      _flush();
      if (mounted) setState(() {});
    });
  }

  /// Writes what was typed. A version is kept as writing begins and then
  /// every quarter of an hour.
  void _flush() {
    _wait?.cancel();
    if (!_dirty || _vault.isDisposed || _vault.get(node.id) == null) return;
    _dirty = false;
    final now = DateTime.now();
    if (_vault.settings.history &&
        (_versionAt == null ||
            now.difference(_versionAt!) > const Duration(minutes: 15))) {
      _versionAt = now;
      unawaited(_vault.snapshot(node.clone()));
    }
    _text.part.text = _text.text;
    final s = _part;
    s.title = _title.text.trim();
    s.write(_text.part.toBlocks(), now);
    _words = s.words;
    node.sections = _parts;
    node.title = _name.text.trim();
    if (widget.isNew) _lookSame();
    unawaited(_vault.save(node));
  }

  void _lookSame() {
    final t = storyParts(node).where((s) => !s.isBlank).firstOrNull?.text ?? '';
    _same = sameStory(
      _vault,
      Book(
        title: node.title,
        author: node.str('author'),
        text: t.length > 2000 ? t.substring(0, 2000) : t,
        source: sourceOf(node)?.url ?? '',
      ),
      but: node,
    );
  }

  void _beforeLock() {
    _flush();
    if (_gone) return;
    _app.writing = (
      node: node.id,
      part: _id,
      isNew: widget.isNew,
      since: _awayAt ?? DateTime.now(),
    );
  }

  /// The user goes: what was begun and left empty goes too.
  void _leave() {
    if (_gone) return;
    _flush();
    if (_vault.isDisposed || _app.closing || _vault.get(node.id) == null) {
      return;
    }
    _gone = true;
    _app.writing = null;
    final parts = storyParts(node);
    bool empty(Section s) =>
        s.isBlank && s.title.trim().isEmpty && s.draft.isEmpty;
    if (widget.isNew &&
        node.title.isEmpty &&
        node.attachments.isEmpty &&
        parts.every(empty)) {
      unawaited(_vault.purge(node.id));
      return;
    }
    final kept = [
      for (final s in parts)
        if (!_fresh.contains(s.id) || !empty(s)) s,
    ];
    var changed = kept.length != parts.length;
    if (changed) node.sections = kept;
    if (widget.isNew) {
      final first = kept.where((s) => !s.isBlank).firstOrNull;
      // Chapters have names of their own; the story's is better asked.
      if (node.title.isEmpty && first != null && first.title.trim().isEmpty) {
        node.title = nameFor(Book(text: first.text));
        changed = true;
      }
      // Not a word brought from elsewhere: it is the user's own.
      if (first != null && node.str('status').isEmpty) {
        node.data['kind'] = ownKind;
        changed = true;
      }
    }
    if (changed) unawaited(_vault.save(node));
  }

  /// Something came from elsewhere: it is here to be read.
  void _brought() {
    final s = node.str('status');
    if (widget.isNew ? s.isEmpty : false) node.data['status'] = storyToRead;
    if (!widget.isNew && s == storyRead) node.data['status'] = storyReading;
  }

  // ---- what is pasted ----

  void _typed(String v) {
    if (!_undoing && v.length - _seen.length >= _pasted) _tidyPasted(_seen, v);
    _changed();
  }

  /// Nothing but this part, and it was empty.
  bool _first(String was) =>
      widget.isNew &&
      was.trim().isEmpty &&
      _parts.every((s) => s.id == _id || s.isBlank);

  /// Puts right what was just pasted, wherever it was put: one blank line in
  /// a row, torn lines whole; a name on its first line becomes the name.
  void _tidyPasted(String was, String now) {
    var a = 0;
    while (a < was.length && was.codeUnitAt(a) == now.codeUnitAt(a)) {
      a++;
    }
    var b = 0;
    while (b < was.length - a &&
        was.codeUnitAt(was.length - 1 - b) ==
            now.codeUnitAt(now.length - 1 - b)) {
      b++;
    }
    final raw = now.substring(a, now.length - b);
    final alone = was.trim().isEmpty;
    final first = _first(was);
    final book = bookOfText(
      raw,
      title: first ? _name.text : '',
      pics: _text.part.pics.keys.toSet(),
    );
    if (book == null) return;
    var text = book.text;
    if (book.title.isNotEmpty && !(first && _name.text.trim().isNotEmpty)) {
      if (first) {
        _name.text = book.title;
      } else if (book.named && (!alone || findParts(text).length > 1)) {
        // A volume over its chapters.
        text = '# ${book.title}\n\n$text';
      } else if (alone && _title.text.trim().isEmpty) {
        _title.text = book.title;
      } else {
        text = '${book.title}\n\n$text';
      }
    }
    if (book.source.isNotEmpty) {
      if (alone && sourceOf(node) == null) {
        unawaited(_vault.addLink(node, book.source, name: 'Источник'));
      } else {
        text = '$text\n\n${book.source}';
      }
    }
    if (alone) {
      final f = findParts(text);
      if (f.length == 1 &&
          f.single.title.isNotEmpty &&
          f.single.volume.isEmpty &&
          _title.text.trim().isEmpty) {
        _title.text = f.single.title;
        text = f.single.text;
      }
    }
    // The gap it was pasted with stays, as one blank line at most.
    String gap(String s) {
      final n = '\n'.allMatches(s).length;
      return n == 0 ? (s.isEmpty ? '' : ' ') : '\n' * n.clamp(1, 2);
    }

    final head = alone
        ? ''
        : gap(raw.substring(0, raw.length - raw.trimLeft().length));
    final tail = alone ? '' : gap(raw.substring(raw.trimRight().length));
    final before = alone ? '' : now.substring(0, a);
    final after = alone ? '' : now.substring(now.length - b);
    final put = '$before$head$text$tail';
    _text.value = TextEditingValue(
      text: '$put$after',
      selection: TextSelection.collapsed(offset: put.length),
    );
    _brought();
    if (book.cleaned > 0) {
      showSnack(context, 'Лишних строк убрано: ${book.cleaned}');
    }
    setState(() => _found = findParts(_text.text));
  }

  /// [what] at the cursor, as a paste.
  void _put(String what) {
    final t = _text.text;
    final s = _text.selection.isValid
        ? _text.selection
        : TextSelection.collapsed(offset: t.length);
    final before = t.substring(0, s.start);
    final line = before.trim().isNotEmpty && !before.endsWith('\n');
    // A word goes into the line, a text begins its own.
    final put = line && what.length >= _pasted ? '\n\n$what' : what;
    _text.value = TextEditingValue(
      text: '$before$put${t.substring(s.end)}',
      selection: TextSelection.collapsed(offset: before.length + put.length),
    );
    _typed(_text.text);
    setState(() {});
    _focus.requestFocus();
  }

  Future<void> _paste() async {
    final clip = await context.services.pasteText();
    if (!mounted) return;
    if (clip.trim().isEmpty) {
      showSnack(context, 'Ничего не скопировано');
      return;
    }
    if (clip.trim() == _clip) _clip = '';
    _put(clip);
  }

  /// After the app was left: words copied since then are offered. Only their
  /// time is asked for first; nothing older is looked at.
  Future<void> _lookClip() async {
    // The clipboard is given only to the window in front.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted || _vault.isDisposed) return;
    final services = context.services;
    final since = _awayAt;
    final at = await services.copiedAt();
    if (at == null || since == null || at.isBefore(since) || !mounted) return;
    final clip = (await services.pasteText()).trim();
    if (!mounted || _vault.isDisposed) return;
    if (clip.length < 60 && !isLink(clip) || _no.contains(clip)) return;
    setState(() => _clip = clip);
  }

  Future<void> _takeClip() async {
    final clip = _clip;
    setState(() => _clip = '');
    if (isLink(clip)) return _takeLink(clip);
    final b = bookOfText(clip, title: _first(_text.text) ? _name.text : '');
    if (b != null) await _take([b]);
  }

  Future<void> _takeLink([String? url]) async {
    final b = url == null
        ? await bookFromAsked(context)
        : await bookFromLink(context, url);
    if (b != null && mounted) await _take([b]);
  }

  Future<void> _takeFiles() async {
    final books = await booksFromPicker(context);
    if (books == null || !mounted) return;
    if (books.length > 1 && _first(_text.text)) {
      final one = await askTogether(context, books.length);
      if (one == null || !mounted) return;
      if (!one) {
        await keepAllBooks(context, books, node.parentId, widget.preset);
        if (mounted) Navigator.pop(context);
        return;
      }
    }
    await _take(books);
  }

  /// Puts [books] in as parts: in place of this one while it is empty, else
  /// after the last.
  Future<void> _take(List<Book> books) async {
    _flush();
    final book = joinBooks(books);
    var found = book.found;
    if (found.isEmpty) return;
    final services = context.services;
    final old = node.clone();
    final oldId = _id;
    final here = _part;
    final empty =
        here.draft.isEmpty && (here.isBlank || isLink(here.text.trim()));
    final first = empty && _first('');
    if (first) {
      if (node.title.isEmpty) node.title = book.title;
      if (node.str('author').isEmpty && book.author.isNotEmpty) {
        node.data['author'] = book.author;
      }
      if (book.genres.isNotEmpty) node.data['genres'] = book.genres;
      if (node.text.isEmpty) node.text = book.about;
    }
    if (found.length == 1 && found.single.title.isEmpty) {
      final name = empty && here.title.trim().isNotEmpty
          ? here.title
          : plainName(book.title) == plainName(node.title)
          ? ''
          : book.title;
      found = [FoundPart(name, found.single.text, volume: found.single.volume)];
    }
    if (!first) found = partsAfter(node, book, found);
    _brought();
    final had = {for (final s in _parts) s.id};
    await fillStory(_vault, services, node, book, found, cover: first);
    final all = storyParts(node);
    final fresh = [
      for (final s in all)
        if (!had.contains(s.id)) s,
    ];
    if (empty) {
      if (found.every((f) => f.volume.isEmpty)) {
        for (final s in fresh) {
          s.vol = here.vol;
        }
      }
      node.sections = [
        for (final s in all)
          if (s.id == here.id) ...fresh else if (had.contains(s.id)) s,
      ];
      await _vault.save(node);
    }
    if (!mounted) return;
    _dirty = false;
    _name.text = node.title;
    _swap(fresh.first.id, Place(fresh.first.id, 0));
    if (widget.isNew) setState(_lookSame);
    _offerBack('Добавлено: ${partsLabel(fresh.length)}', old, oldId);
  }

  /// Says what was done, with the way back to [old].
  void _offerBack(String what, Node old, String part) => Toasts.instance.show(
    what,
    action: ToastAction('ВЕРНУТЬ', () {
      if (_vault.isDisposed || _vault.get(node.id) == null) return;
      _shown?._dirty = false;
      final had = {for (final a in old.attachments) a.id};
      final more = [
        for (final a in node.attachments)
          if (!had.contains(a.id)) a.id,
      ];
      node
        ..title = old.title
        ..data = old.data;
      unawaited(() async {
        for (final id in more) {
          await _vault.removeAttachment(node, id);
        }
        await _vault.save(node);
      }());
      final w = _shown;
      if (w == null) return;
      w._name.text = node.title;
      w._swap(part);
    }),
  );

  Future<void> _cutFound(List<FoundPart> found) async {
    _flush();
    final old = node.clone();
    splitFound(node, _id, found, DateTime.now());
    await _keep();
    if (!mounted) return;
    _swap(_id, Place(_id, 0));
    _offerBack('Разбито: ${partsLabel(found.length)}', old, _id);
  }

  Future<void> _seeFound() async {
    final f = await askParts(context, _text.text);
    if (f != null && mounted) await _cutFound(f);
  }

  Future<void> _cutBook() async {
    final f = await askCut(context, _text.text);
    if (f != null && f.length > 1 && mounted) await _cutFound(f);
  }

  /// Saves a change made to the parts themselves.
  Future<void> _keep() async {
    _dirty = false;
    await _vault.save(node);
  }

  Place get _here {
    _text.part.text = _text.text;
    final items = storyItems(_part, 0);
    final i = _text.part.indexAt(
      _text.selection.isValid ? _text.selection.baseOffset : 0,
    );
    return items.isEmpty
        ? Place(_id, -1)
        : Place.at(_id, items[i.clamp(0, items.length - 1)]);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _flush();
      if (!_away) _awayAt = DateTime.now();
      _away = true;
    } else if (_away) {
      _away = false;
      unawaited(_lookClip());
    }
  }

  @override
  void dispose() {
    if (_now[node.id] == this) _now.remove(node.id);
    WidgetsBinding.instance.removeObserver(this);
    _app.beforeLock.remove(_beforeLock);
    _strip.dispose();
    _wait?.cancel();
    final old = [_text, _title, _undo, _name];
    // Listeners may not be told while the tree is being torn down.
    Future.microtask(() {
      _leave();
      for (final c in old) {
        c.dispose();
      }
    });
    _focus.dispose();
    super.dispose();
  }

  // ---- the row of buttons ----

  void _wrap(String mark) {
    final s = _text.selection;
    if (!s.isValid) return;
    final t = _text.text;
    final inside = s.textInside(t);
    final n = mark.length;
    // On the same words again it is taken off.
    if (s.start >= n &&
        s.end + n <= t.length &&
        t.substring(s.start - n, s.start) == mark &&
        t.substring(s.end, s.end + n) == mark &&
        inside.isNotEmpty) {
      _text.value = TextEditingValue(
        text: t.replaceRange(s.start - n, s.end + n, inside),
        selection: TextSelection(
          baseOffset: s.start - n,
          extentOffset: s.end - n,
        ),
      );
    } else {
      _text.value = TextEditingValue(
        text: t.replaceRange(s.start, s.end, '$mark$inside$mark'),
        selection: TextSelection(
          baseOffset: s.start + n,
          extentOffset: s.end + n,
        ),
      );
    }
    _changed();
    _focus.requestFocus();
  }

  void _insert(String what, {bool line = false, int back = 0}) {
    final t = _text.text;
    final s = _text.selection.isValid
        ? _text.selection
        : TextSelection.collapsed(offset: t.length);
    final before = t.substring(0, s.start);
    final after = t.substring(s.end);
    final put = !line
        ? what
        : '${before.isEmpty || before.endsWith('\n') ? '' : '\n'}$what'
              '${after.startsWith('\n') ? '' : '\n'}';
    _text.value = TextEditingValue(
      text: '$before$put$after',
      selection: TextSelection.collapsed(
        offset: before.length + put.length - back,
      ),
    );
    _changed();
    _focus.requestFocus();
  }

  void _quotes() {
    final s = _text.selection;
    if (s.isValid && !s.isCollapsed) {
      final inside = s.textInside(_text.text);
      _insert('«$inside»');
    } else {
      _insert('«»', back: 1);
    }
  }

  Future<void> _photo() async {
    final services = context.services;
    final id = _id;
    final pick = await chooseImageSource(context);
    if (pick == null) return;
    final files = await pickImagesFor(services, pick);
    for (final f in files) {
      final a = await _vault.addFileAttachment(
        node,
        f,
        kind: AttachmentKind.image,
      );
      await services.discardPicked(f);
      if (!mounted || id != _id) return;
      _insert(
        _text.part.add(Block(kind: BlockKind.image, ref: a.id)),
        line: true,
      );
    }
    _flush();
  }

  // ---- parts ----

  /// One more part, at the end or right [after] this one.
  Future<void> _add({bool after = false}) async {
    _flush();
    final near = after ? _part : _parts.last;
    final fresh = Section()..vol = near.vol;
    _fresh.add(fresh.id);
    _parts.insert(_parts.indexOf(near) + 1, fresh);
    node.sections = _parts;
    await _keep();
    if (mounted) _swap(fresh.id);
  }

  Future<void> _partMenu(String id) async {
    _flush();
    final i = _parts.indexWhere((s) => s.id == id);
    ListTile tile(String v, IconData icon, String label, {Color? color}) =>
        ListTile(
          key: Key('strip_$v'),
          leading: Icon(icon, color: color),
          title: Text(label, style: TextStyle(color: color)),
          onTap: () => Navigator.pop(context, v),
        );
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(partName(i, _parts[i]))),
              tile('name', Icons.title, 'Переименовать'),
              tile('order', Icons.swap_vert, 'Переставить части'),
              tile('delete', Icons.delete, 'Удалить', color: NColors.danger),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    switch (r) {
      case 'name':
        final t = await promptText(
          context,
          'Название части',
          initial: _parts[i].title,
        );
        if (t == null || !mounted) return;
        _parts[i].title = t.trim();
        if (id == _id) _title.text = t.trim();
        node.sections = _parts;
        await _keep();
        if (mounted) setState(() {});
      case 'order':
        await _order();
      case 'delete':
        await _remove(id);
    }
  }

  Future<void> _order() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(c).height * 0.7,
          child: StatefulBuilder(
            builder: (_, set) => Column(
              children: [
                const ListTile(title: Text('Порядок частей')),
                Expanded(
                  child: ReorderableListView.builder(
                    key: const Key('stripOrder'),
                    buildDefaultDragHandles: false,
                    itemCount: _parts.length,
                    onReorderItem: (from, to) {
                      final s = _parts.removeAt(from);
                      _parts.insert(to, s);
                      // It is in the volume of those it was put among.
                      if (_parts.length > 1) {
                        s.vol = _parts[to > 0 ? to - 1 : 1].vol;
                      }
                      node.sections = _parts;
                      unawaited(_keep());
                      set(() {});
                    },
                    itemBuilder: (_, i) => ListTile(
                      key: ValueKey(_parts[i].id),
                      leading: Text('${i + 1}'),
                      title: Text(partName(i, _parts[i])),
                      subtitle: Text(wordsLabel(_parts[i].words)),
                      trailing: ReorderableDragStartListener(
                        index: i,
                        child: const Padding(
                          padding: EdgeInsets.all(12),
                          child: Icon(Icons.drag_handle),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _split() async {
    final s = _text.selection;
    final at = s.isValid ? s.baseOffset : -1;
    final t = _text.text;
    if (at <= 0 ||
        t.substring(0, at.clamp(0, t.length)).trim().isEmpty ||
        t.substring(at.clamp(0, t.length)).trim().isEmpty) {
      showSnack(context, 'Поставьте курсор туда, где начнётся новая часть');
      return;
    }
    _flush();
    final part = _text.part..text = t;
    final items = part.toBlocks(t.substring(0, at));
    final before = storyItems(Section()..blocks = items, 0).length;
    final fresh = splitPart(
      node,
      _id,
      index: before,
      before: items,
      after: part.toBlocks(t.substring(at).trimLeft()),
      now: DateTime.now(),
    );
    await _keep();
    if (!mounted) return;
    _swap(fresh.id, Place(fresh.id, 0));
    showSnack(context, 'Разделено: это новая часть');
  }

  Future<void> _join() async {
    _flush();
    final i = _index;
    if (i + 1 >= _parts.length) return;
    final name = partName(i + 1, _parts[i + 1]);
    if (!await confirm(
      context,
      'Присоединить «$name»?',
      message:
          'Её текст встанет в конец этой части. Разделить обратно '
          'можно там же, в меню.',
      ok: 'СКЛЕИТЬ',
    )) {
      return;
    }
    if (_vault.settings.history) {
      await _vault.snapshot(node.clone(), minGap: Duration.zero);
    }
    joinNext(node, _id, DateTime.now());
    await _keep();
    if (mounted) _swap(_id);
  }

  Future<void> _remove([String? id]) async {
    _flush();
    final gone = id ?? _id;
    final i = _parts.indexWhere((s) => s.id == gone);
    if (_fresh.contains(gone) && _parts[i].isBlank && _parts.length > 1) {
      // Nothing was in it: nothing to bring back.
      _parts.removeAt(i);
      node.sections = _parts;
      await _keep();
      if (mounted) _swap(_parts[i.clamp(0, _parts.length - 1)].id);
      return;
    }
    final days = _vault.settings.trashDays;
    removePart(node, gone, DateTime.now(), keepDays: days);
    await _keep();
    if (!mounted) return;
    void undo() {
      if (_vault.isDisposed || _vault.get(node.id) == null) return;
      final w = _shown;
      w?._flush();
      restorePart(node, gone);
      unawaited(_vault.save(node));
      w?._swap(gone);
    }

    Toasts.instance.show(
      'Часть удалена. Она лежит в «Удалённых частях» рассказа',
      action: ToastAction('ВЕРНУТЬ', undo),
    );
    final left = storyParts(node);
    if (left.isEmpty) {
      Navigator.pop(context);
      return;
    }
    _swap(gone == _id ? left[i.clamp(0, left.length - 1)].id : _id);
  }

  Future<void> _notes() async {
    final c = TextEditingController(text: _part.draft);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c2) => Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          12,
          12,
          12 + MediaQuery.viewInsetsOf(c2).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Заметки к части', style: TextStyle(fontSize: 16)),
              Text(
                'Видны только при письме',
                style: TextStyle(fontSize: 12, color: NColors.textDim),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('partDraft'),
                controller: c,
                autofocus: true,
                minLines: 4,
                maxLines: 10,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Что будет дальше, о чём не забыть…',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (c.text.trim() != _part.draft) {
      _part.draft = c.text.trim();
      _dirty = true;
      _flush();
      if (mounted) setState(() {});
    }
    // The sheet is still closing.
    Future.delayed(const Duration(seconds: 1), c.dispose);
  }

  Future<void> _goal() async {
    final t = await promptText(
      context,
      'Сколько слов хочется в этой части',
      initial: _part.goal == 0 ? '' : '${_part.goal}',
      hint: 'Пусто — без цели',
      keyboard: TextInputType.number,
    );
    if (t == null || !mounted) return;
    _part.goal = int.tryParse(t.trim()) ?? 0;
    _dirty = true;
    _flush();
    setState(() {});
  }

  Future<void> _versions() async {
    _flush();
    final now = _part.text;
    final s = await Navigator.push<Section>(
      context,
      MaterialPageRoute(
        builder: (_) => PartVersions(nodeId: node.id, partId: _id, now: now),
      ),
    );
    if (s == null || !mounted) return;
    if (_vault.settings.history) {
      await _vault.snapshot(node.clone(), minGap: Duration.zero);
    }
    final have = {for (final a in node.attachments) a.id};
    _part
      ..title = s.title
      ..write([
        for (final b in s.blocks)
          if (b.kind != BlockKind.image || have.contains(b.ref)) b,
      ], DateTime.now());
    node.sections = _parts;
    await _keep();
    if (!mounted) return;
    _swap(_id);
    showSnack(context, 'Возвращено. Прежний текст — тоже в версиях');
  }

  Future<void> _read() async {
    _flush();
    final at = widget.isNew || _part.isBlank ? null : _here;
    if (!hasText(node)) {
      Navigator.pop(context);
      return;
    }
    _leave();
    if (widget.fromReader) {
      if (at == null) return Navigator.pop(context);
      setPlace(node, at);
      await _vault.save(node, touch: false);
      if (mounted) Navigator.pop(context);
      return;
    }
    await Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(nodeId: node.id, at: at),
      ),
    );
  }

  Future<void> _search() async {
    _flush();
    final r = await showStoryFind(context, node);
    if (r == null || !mounted) return;
    final hit = r.$1;
    _swap(_parts[hit.part].id, Place(_parts[hit.part].id, hit.index));
  }

  Widget _tool(String key, String tip, Widget child, VoidCallback onTap) =>
      IconButton(
        key: Key(key),
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        icon: child,
        onPressed: onTap,
      );

  Widget _source(String key, String label, IconData icon, VoidCallback onTap) =>
      TextButton.icon(
        key: Key(key),
        icon: Icon(icon, size: 20),
        label: Text(label),
        onPressed: onTap,
      );

  Widget _undoButton() => ValueListenableBuilder(
    valueListenable: _undo,
    builder: (_, v, _) => IconButton(
      key: const Key('writerUndo'),
      tooltip: 'Отменить',
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.undo),
      onPressed: v.canUndo ? () => _back(_undo.undo) : null,
    ),
  );

  static const _chip = 44.0;

  /// The parts in a row; one alone needs only the way to add another.
  Widget _row() {
    if (_parts.length < 2) {
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const Key('stripAdd'),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Часть'),
          onPressed: _add,
        ),
      );
    }
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          IconButton(
            key: const Key('writerToc'),
            tooltip: 'Все части',
            icon: const Icon(Icons.toc),
            onPressed: () {
              _flush();
              _focus.unfocus();
              _scaffold.currentState?.openDrawer();
            },
          ),
          Expanded(
            child: ListView.builder(
              controller: _strip,
              scrollDirection: Axis.horizontal,
              itemExtent: _chip,
              itemCount: _parts.length,
              itemBuilder: (_, i) {
                final s = _parts[i];
                final on = s.id == _id;
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 5,
                  ),
                  child: Material(
                    color: on ? context.accent : NColors.panel,
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: Key('strip_$i'),
                      onTap: on ? () => _partMenu(s.id) : () => _swap(s.id),
                      onLongPress: () => _partMenu(s.id),
                      child: Center(
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontWeight: on ? FontWeight.bold : null,
                            color: on
                                ? Colors.black
                                : s.isBlank
                                ? NColors.textDim
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            key: const Key('stripAdd'),
            tooltip: 'Новая часть',
            icon: const Icon(Icons.add),
            onPressed: _add,
          ),
        ],
      ),
    );
  }

  /// One thing at a time that can be done with what is here.
  Widget? _offer() {
    Widget line(
      String key,
      String text,
      List<(String, String, VoidCallback)> ways, {
      required VoidCallback onNo,
      VoidCallback? onTap,
    }) => Material(
      key: Key(key),
      color: NColors.panel,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    Text(text),
                    for (final (k, label, f) in ways)
                      TextButton(key: Key(k), onPressed: f, child: Text(label)),
                  ],
                ),
              ),
              IconButton(
                key: const Key('offerNo'),
                tooltip: 'Не надо',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(onNo),
              ),
            ],
          ),
        ),
      ),
    );

    final text = _text.text.trim();
    if (_clip.isNotEmpty) {
      final link = isLink(_clip);
      return line(
        'offerClip',
        link
            ? 'Скопирована ссылка'
            : 'Скопирован новый текст · ${wordsLabel(countWords(_clip))}',
        [
          (
            'clipPart',
            link
                ? 'Взять текст со страницы'
                : text.isEmpty
                ? 'Вставить'
                : 'Новой частью',
            _takeClip,
          ),
          if (!link && text.isNotEmpty)
            (
              'clipHere',
              'В эту часть',
              () {
                final c = _clip;
                _clip = '';
                _put(c);
              },
            ),
        ],
        onNo: () {
          _no.add(_clip);
          _clip = '';
        },
      );
    }
    if (text.length < 2000 && isLink(text)) {
      if (_no.contains(text)) return null;
      return line('offerLink', 'Это ссылка', [
        ('linkTake', 'Взять текст со страницы', () => _takeLink(text)),
      ], onNo: () => _no.add(text));
    }
    if (_found.length > 1 && !_no.contains(_id)) {
      return line('offerFound', 'Нашлось: ${partsLabel(_found.length)}', [
        ('foundCut', 'Разбить', () => _cutFound(findParts(_text.text))),
        ('foundSee', 'Посмотреть', _seeFound),
      ], onNo: () => _no.add(_id));
    }
    final same = _same;
    if (widget.isNew && same != null && !_no.contains(same.id)) {
      return line('sameStory', 'Похоже, он уже есть: «${same.displayTitle}»', [
        ('sameOpen', 'Открыть', () => unawaited(openNode(context, same))),
      ], onNo: () => _no.add(same.id));
    }
    return null;
  }

  void _back(VoidCallback step) {
    _undoing = true;
    step();
    _undoing = false;
    setState(() => _found = findParts(_text.text));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (did, _) {
      if (did) _leave();
    },
    child: _page(context),
  );

  Widget _page(BuildContext context) => QuietBuilder(
    listenable: _vault,
    builder: (context, _) {
      if (_vault.get(node.id) == null || _vault.isHidden(node)) {
        return const GonePage();
      }
      final look = ReaderLook.fromJson(_vault.settings.reader);
      final i = _index;
      final goal = _part.goal;
      const glyph = TextStyle(fontSize: 17);
      return SecureZone(
        active: _vault.path(node.parentId).any((f) => f.isLocked),
        child: Scaffold(
          key: _scaffold,
          drawerEnableOpenDragGesture: false,
          drawer: StoryContents(
            node: node,
            current: _id,
            onPart: (id) {
              _scaffold.currentState?.closeDrawer();
              if (id != _id) _swap(id);
            },
            onAdd: () {
              _scaffold.currentState?.closeDrawer();
              _add();
            },
          ),
          appBar: AppBar(
            titleSpacing: 0,
            title: TextField(
              key: const Key('storyName'),
              controller: _name,
              style: const TextStyle(fontSize: 18),
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                hintText: 'Название рассказа',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
              onChanged: (_) => _changed(),
              onSubmitted: (_) => _focus.requestFocus(),
            ),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.maybePop(context),
            ),
            actions: [
              TextButton(
                key: const Key('writerRead'),
                onPressed: _read,
                child: const Text('ГОТОВО'),
              ),
              PopupMenuButton<VoidCallback>(
                key: const Key('writerMenu'),
                onSelected: (f) => f(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: () => _add(after: true),
                    child: const Text('Новая часть после этой'),
                  ),
                  PopupMenuItem(
                    key: const Key('writerSplit'),
                    value: _split,
                    child: const Text('Разделить здесь'),
                  ),
                  PopupMenuItem(
                    key: const Key('writerCut'),
                    value: _cutBook,
                    child: const Text('Разбить на главы'),
                  ),
                  if (i + 1 < _parts.length)
                    PopupMenuItem(
                      key: const Key('writerJoin'),
                      value: _join,
                      child: const Text('Склеить со следующей'),
                    ),
                  PopupMenuItem(
                    value: _search,
                    child: const Text('Найти в рассказе'),
                  ),
                  PopupMenuItem(
                    key: const Key('writerVersions'),
                    value: _versions,
                    child: const Text('Прошлые версии части'),
                  ),
                  PopupMenuItem(
                    value: _goal,
                    child: const Text('Цель по словам'),
                  ),
                  PopupMenuItem(
                    key: const Key('writerDelete'),
                    value: _remove,
                    child: const Text(
                      'Удалить часть',
                      style: TextStyle(color: NColors.danger),
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              key: ValueKey('write$_id${_text.hashCode}'),
              children: [
                _row(),
                if (_parts.length > 1 || _title.text.isNotEmpty)
                  TextField(
                    key: const Key('partTitle'),
                    controller: _title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      hintText: 'Часть ${i + 1} — название',
                      contentPadding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    onChanged: (_) => _changed(),
                  ),
                const Divider(height: 1),
                ?_offer(),
                Expanded(
                  child: TextField(
                    key: const Key('partText'),
                    controller: _text,
                    focusNode: _focus,
                    undoController: _undo,
                    autofocus: true,
                    expands: true,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    textAlignVertical: TextAlignVertical.top,
                    textCapitalization: TextCapitalization.sentences,
                    // Lines with pictures are taller than the rest.
                    strutStyle: StrutStyle.disabled,
                    style: TextStyle(
                      fontSize: look.size,
                      height: look.line,
                      fontFamily: readerFonts[look.font].$2,
                    ),
                    decoration: const InputDecoration(
                      hintText:
                          'Пишите или вставьте текст.\n\n'
                          'То, что копировали раньше, — в буфере клавиатуры.',
                      hintMaxLines: 6,
                      contentPadding: EdgeInsets.fromLTRB(16, 10, 16, 24),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    onChanged: _typed,
                  ),
                ),
                WikiSuggestions(
                  controller: _text,
                  near: node,
                  onInserted: _changed,
                ),
                Material(
                  color: NColors.bar,
                  child: ValueListenableBuilder(
                    valueListenable: _text,
                    // An empty page: what it can be filled from, in words.
                    builder: (_, v, tools) => v.text.isEmpty
                        ? Row(
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _source(
                                        'putPaste',
                                        'Вставить',
                                        Icons.content_paste,
                                        _paste,
                                      ),
                                      _source(
                                        'putFile',
                                        'Файл',
                                        Icons.upload_file,
                                        _takeFiles,
                                      ),
                                      _source(
                                        'putLink',
                                        'Ссылка',
                                        Icons.link,
                                        _takeLink,
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                              _undoButton(),
                            ],
                          )
                        : tools!,
                    child: Row(
                      children: [
                        _tool(
                          'putPaste',
                          'Вставить скопированное',
                          const Icon(Icons.content_paste),
                          _paste,
                        ),
                        _tool(
                          'putFile',
                          'Из файла',
                          const Icon(Icons.upload_file),
                          _takeFiles,
                        ),
                        _tool(
                          'putLink',
                          'По ссылке',
                          const Icon(Icons.link),
                          _takeLink,
                        ),
                        _undoButton(),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                ValueListenableBuilder(
                                  valueListenable: _undo,
                                  builder: (_, v, _) => IconButton(
                                    key: const Key('writerRedo'),
                                    tooltip: 'Вернуть',
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.redo),
                                    onPressed: v.canRedo
                                        ? () => _back(_undo.redo)
                                        : null,
                                  ),
                                ),
                                _tool(
                                  'toolItalic',
                                  'Курсив',
                                  const Icon(Icons.format_italic),
                                  () => _wrap('*'),
                                ),
                                _tool(
                                  'toolBold',
                                  'Жирный',
                                  const Icon(Icons.format_bold),
                                  () => _wrap('**'),
                                ),
                                _tool(
                                  'toolDash',
                                  'Тире',
                                  const Text('—', style: glyph),
                                  () => _insert('— '),
                                ),
                                _tool(
                                  'toolQuotes',
                                  'Кавычки',
                                  const Text('« »', style: glyph),
                                  _quotes,
                                ),
                                _tool(
                                  'toolScene',
                                  'Новая сцена',
                                  const Text('***', style: glyph),
                                  () => _insert('***', line: true),
                                ),
                                _tool(
                                  'toolPhoto',
                                  'Картинка',
                                  const Icon(Icons.image_outlined),
                                  _photo,
                                ),
                                _tool(
                                  'toolLink',
                                  'Ссылка на заметку (герой, место)',
                                  const Icon(Icons.alternate_email),
                                  () => _insert('[['),
                                ),
                                _tool(
                                  'toolNotes',
                                  'Заметки к части',
                                  Icon(
                                    _part.draft.isEmpty
                                        ? Icons.sticky_note_2_outlined
                                        : Icons.sticky_note_2,
                                    color: _part.draft.isEmpty
                                        ? null
                                        : context.accent,
                                  ),
                                  _notes,
                                ),
                              ],
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: _goal,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              goal > 0 ? '$_words / $goal' : wordsLabel(_words),
                              key: const Key('writerWords'),
                              style: TextStyle(
                                fontSize: 12,
                                color: goal > 0 && _words >= goal
                                    ? NColors.ok
                                    : NColors.textDim,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Earlier texts of one part, from the note's versions; the chosen one is
/// popped.
class PartVersions extends StatefulWidget {
  final String nodeId;
  final String partId;
  final String now;
  const PartVersions({
    super.key,
    required this.nodeId,
    required this.partId,
    required this.now,
  });

  @override
  State<PartVersions> createState() => _PartVersionsState();
}

class _PartVersionsState extends State<PartVersions> {
  late final Future<List<(DateTime, Section)>> _f = _load(context.vault);

  Future<List<(DateTime, Section)>> _load(Vault vault) async {
    final node = vault.get(widget.nodeId);
    if (node == null) return const [];
    final out = <(DateTime, Section)>[];
    var last = widget.now;
    for (final v in await vault.versions(widget.nodeId)) {
      final s = v
          .asNode(node)
          .sections
          .where((s) => s.id == widget.partId)
          .firstOrNull;
      // The other parts change too: only what differs here.
      if (s == null || s.isBlank || s.text == last) continue;
      last = s.text;
      out.add((v.at, s));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Прошлые версии части')),
    body: FutureBuilder(
      future: _f,
      builder: (context, s) {
        if (!s.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final list = s.data!;
        if (list.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                'Пока нет прошлых версий. Они появляются сами, пока вы '
                'пишете.',
                textAlign: TextAlign.center,
                style: TextStyle(color: NColors.textDim),
              ),
            ),
          );
        }
        return ListView(
          children: [
            for (final (i, (at, part)) in list.indexed)
              ExpansionTile(
                key: Key('partVersion_$i'),
                title: Text(shortDate(at)),
                subtitle: Text(wordsLabel(part.words)),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [
                  SelectableText(plainText(part.text)),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: Key('partRestore_$i'),
                    onPressed: () => Navigator.pop(context, part),
                    child: const Text('Вернуть этот текст'),
                  ),
                ],
              ),
          ],
        );
      },
    ),
  );
}
