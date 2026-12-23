import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/story.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../screens/bodies/note_body.dart' show WikiSuggestions;
import '../theme.dart';
import '../widgets/attachments_view.dart'
    show EncryptedImage, chooseImageSource, pickImagesFor;
import 'reader_look.dart';
import 'reader_screen.dart';
import 'story_sheets.dart';

Future<void> openWriter(BuildContext context, Node node, Place at) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => WriterScreen(nodeId: node.id, at: at),
      ),
    );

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

/// One part of a story on the whole screen, for writing.
class WriterScreen extends StatefulWidget {
  final String nodeId;
  final Place at;

  /// Opened from the reader: «Читать» goes back to it.
  final bool fromReader;
  const WriterScreen({
    super.key,
    required this.nodeId,
    required this.at,
    this.fromReader = false,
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
  bool _ready = false;
  bool _left = false;

  late List<Section> _parts;
  late String _id;
  late PartController _text;
  late TextEditingController _title;
  late UndoHistoryController _undo;
  Timer? _wait;
  bool _dirty = false;
  DateTime? _versionAt;

  int get _index => _parts.indexWhere((s) => s.id == _id);
  Section get _part => _parts[_index];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    WidgetsBinding.instance.addObserver(this);
    _app.beforeLock.add(_flush);
    _parts = storyParts(node);
    if (_parts.isEmpty) {
      _parts = [Section()];
      node.sections = _parts;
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
  }

  void _swap(String id, [Place? at]) {
    _flush();
    final old = [_text, _title, _undo];
    setState(() {
      _parts = storyParts(node);
      _open(id, at);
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
    unawaited(_vault.save(node));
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
    if (state != AppLifecycleState.resumed) _flush();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _app.beforeLock.remove(_flush);
    _wait?.cancel();
    final old = [_text, _title, _undo];
    // Listeners may not be told while the tree is being torn down.
    Future.microtask(() {
      _flush();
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

  Future<void> _add() async {
    _flush();
    final fresh = Section()..vol = _part.vol;
    _parts.insert(_index + 1, fresh);
    node.sections = _parts;
    await _keep();
    if (mounted) _swap(fresh.id);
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

  Future<void> _remove() async {
    _flush();
    final i = _index;
    final gone = _id;
    final days = _vault.settings.trashDays;
    removePart(node, gone, DateTime.now(), keepDays: days);
    await _keep();
    if (!mounted) return;
    void undo() {
      restorePart(node, gone);
      unawaited(_vault.save(node));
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
    _swap(left[i.clamp(0, left.length - 1)].id);
  }

  Future<void> _notes() async {
    final c = TextEditingController(text: _part.draft);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c2) => Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          12,
          12,
          12 + MediaQuery.viewInsetsOf(c2).bottom,
        ),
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
    final at = _here;
    _flush();
    if (widget.fromReader) {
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _vault,
    builder: (context, _) {
      if (_vault.get(node.id) == null || _vault.isHidden(node)) {
        if (!_left) {
          _left = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) Navigator.of(context).maybePop();
          });
        }
        return const Scaffold();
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
            title: InkWell(
              key: const Key('writerToc'),
              onTap: () {
                _flush();
                _focus.unfocus();
                _scaffold.currentState?.openDrawer();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        '${i + 1} из ${_parts.length}',
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            ),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.maybePop(context),
            ),
            actions: [
              ValueListenableBuilder(
                valueListenable: _undo,
                builder: (_, v, _) => Row(
                  children: [
                    IconButton(
                      key: const Key('writerUndo'),
                      tooltip: 'Отменить',
                      icon: const Icon(Icons.undo),
                      onPressed: v.canUndo ? _undo.undo : null,
                    ),
                    IconButton(
                      tooltip: 'Вернуть',
                      icon: const Icon(Icons.redo),
                      onPressed: v.canRedo ? _undo.redo : null,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('writerRead'),
                tooltip: 'Читать отсюда',
                icon: const Icon(Icons.menu_book),
                onPressed: _read,
              ),
              PopupMenuButton<VoidCallback>(
                key: const Key('writerMenu'),
                onSelected: (f) => f(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: _add, child: const Text('Новая часть')),
                  PopupMenuItem(
                    key: const Key('writerSplit'),
                    value: _split,
                    child: const Text('Разделить здесь'),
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
                    contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                  onChanged: (_) => _changed(),
                ),
                const Divider(height: 1),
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
                      hintText: 'Пишите…',
                      contentPadding: EdgeInsets.fromLTRB(16, 10, 16, 24),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    onChanged: (_) => _changed(),
                  ),
                ),
                WikiSuggestions(
                  controller: _text,
                  near: node,
                  onInserted: _changed,
                ),
                Material(
                  color: NColors.bar,
                  child: Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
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
