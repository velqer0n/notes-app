import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../part_lock.dart';
import '../../data/models.dart';
import '../../data/story.dart';
import '../app_scope.dart';
import '../save_chapters.dart' show openSaveParts;
import 'mark_kinds.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show ImageViewer;

/// The parts with their volumes, the current one lit: slides in from the
/// side when reading and writing. With [marks] also bookmarks and
/// highlights on a second tab.
class StoryContents extends StatefulWidget {
  final Node node;
  final String current;
  final ValueChanged<String> onPart;
  final ValueChanged<StoryMark>? onMark;

  /// Changes a mark's note or takes it out (null note = take out).
  final void Function(StoryMark mark, {required bool remove})? onEditMark;
  final void Function(StoryMark mark, int color)? onRecolor;
  final VoidCallback? onAdd;
  const StoryContents({
    this.onRecolor,
    super.key,
    required this.node,
    required this.current,
    required this.onPart,
    this.onMark,
    this.onEditMark,
    this.onAdd,
  });

  @override
  State<StoryContents> createState() => _StoryContentsState();
}

class _StoryContentsState extends State<StoryContents> {
  final _here = GlobalKey();
  final _scroll = ScrollController();

  /// Only marks of this colour, 0 = bookmarks.
  int? _only;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  late final Set<String> _folded = {
    for (final v in volumesOf(widget.node))
      if (v.folded) v.id,
  };

  @override
  void initState() {
    super.initState();
    final parts = storyParts(widget.node);
    // The volume being read is always open.
    _folded.remove(parts.where((s) => s.id == widget.current).firstOrNull?.vol);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _here.currentContext;
      if (c != null) Scrollable.ensureVisible(c, alignment: 0.4);
    });
  }

  Widget _parts() {
    final n = widget.node;
    final parts = storyParts(n);
    final vols = volumesOf(n);
    final read = readParts(n);
    var vol = '';
    final rows = <Widget>[];
    for (final (i, s) in parts.indexed) {
      if (s.vol != vol) {
        vol = s.vol;
        final id = vol;
        final name = vols.where((v) => v.id == id).firstOrNull?.name ?? '';
        final shut = _folded.contains(id);
        rows.add(
          ListTile(
            key: Key('tocVol_$id'),
            dense: true,
            title: Text(
              name,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            trailing: Icon(shut ? Icons.expand_more : Icons.expand_less),
            onTap: () =>
                setState(() => shut ? _folded.remove(id) : _folded.add(id)),
          ),
        );
      }
      if (_folded.contains(s.vol)) continue;
      final here = s.id == widget.current;
      rows.add(
        ListTile(
          key: here ? _here : Key('toc_$i'),
          dense: true,
          selected: here,
          selectedTileColor: context.accent.withValues(alpha: 0.14),
          leading: SizedBox(
            width: 26,
            child: Center(
              child: read.contains(s.id) && !here
                  ? const Icon(Icons.check, size: 18, color: NColors.ok)
                  : Text('${i + 1}'),
            ),
          ),
          title: Text(partName(i, s)),
          subtitle: Text(
            s.isBlank
                ? 'пусто'
                : '${wordsLabel(s.words)} · ${readingTime(s.words)}',
          ),
          onTap: () => widget.onPart(s.id),
        ),
      );
    }
    if (widget.onAdd != null) {
      rows.add(
        ListTile(
          key: const Key('tocAdd'),
          dense: true,
          leading: const Icon(Icons.add),
          title: const Text('Новая часть'),
          onTap: widget.onAdd,
        ),
      );
    }
    // All built: the current part can be brought into view.
    final list = SingleChildScrollView(
      controller: _scroll,
      child: Column(children: rows),
    );
    if (rows.length < 20) return list;
    Widget to(String key, IconData icon, String label, VoidCallback go) =>
        Expanded(
          child: TextButton(
            key: Key(key),
            onPressed: go,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20),
                Text(label, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        );
    return Column(
      children: [
        Expanded(child: list),
        Row(
          children: [
            to(
              'tocTop',
              Icons.vertical_align_top,
              'В начало',
              () => _scroll.jumpTo(0),
            ),
            to('tocHere', Icons.my_location, 'К текущей', () {
              final c = _here.currentContext;
              if (c != null) {
                unawaited(Scrollable.ensureVisible(c, alignment: 0.4));
              }
            }),
            to(
              'tocEnd',
              Icons.vertical_align_bottom,
              'В конец',
              () => _scroll.jumpTo(_scroll.position.maxScrollExtent),
            ),
          ],
        ),
      ],
    );
  }

  Widget _marks() {
    final n = widget.node;
    final parts = storyParts(n);
    final list = marksOf(n);
    final kinds = markKindsOf(context.app.settings.views[markKindsKey]);
    String nameOf(int color) =>
        kinds.where((k) => k.color == color).firstOrNull?.name ?? '';
    // What is there: bookmarks (0) and every colour used.
    final counts = <int, int>{};
    for (final m in list) {
      counts[m.color ?? 0] = (counts[m.color ?? 0] ?? 0) + 1;
    }
    if (!counts.containsKey(_only)) _only = null;
    int order(StoryMark m) => parts.indexWhere((s) => s.id == m.part);
    list.sort((a, b) {
      final c = order(a).compareTo(order(b));
      return c != 0 ? c : a.index.compareTo(b.index);
    });
    if (list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Пока пусто. Закладка ставится кнопкой вверху, а чтобы выделить '
            'фразу — подержите палец на абзаце.',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim),
          ),
        ),
      );
    }
    return ListView(
      children: [
        if (counts.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Wrap(
              spacing: 6,
              children: [
                for (final e in counts.entries)
                  FilterChip(
                    key: Key('marksOnly_${e.key}'),
                    showCheckmark: false,
                    avatar: e.key == 0
                        ? const Icon(Icons.bookmark, color: Color(0xFFE57373))
                        : Icon(Icons.circle, color: Color(e.key)),
                    label: Text(
                      e.key == 0
                          ? 'Закладки ${e.value}'
                          : '${nameOf(e.key)} ${e.value}'.trim(),
                    ),
                    selected: _only == e.key,
                    onSelected: (on) =>
                        setState(() => _only = on ? e.key : null),
                  ),
              ],
            ),
          ),
        for (final m in list)
          if (_only == null || _only == (m.color ?? 0))
            () {
              final i = order(m);
              final gone = i < 0 || m.find(storyItems(parts[i], i)) == null;
              return ListTile(
                key: Key('mark_${m.id}'),
                dense: true,
                leading: m.isBookmark
                    ? const Icon(Icons.bookmark, color: Color(0xFFE57373))
                    : CircleAvatar(radius: 9, backgroundColor: Color(m.color!)),
                title: Text(
                  m.quote.isEmpty ? 'Картинка' : m.quote,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    if (!m.isBookmark && nameOf(m.color!).isNotEmpty)
                      nameOf(m.color!),
                    if (m.note.isNotEmpty) m.note,
                    if (i < 0)
                      'части уже нет'
                    else if (gone)
                      '${partName(i, parts[i])} · текст изменён'
                    else
                      partName(i, parts[i]),
                  ].join('\n'),
                ),
                trailing: PopupMenuButton<Object>(
                  key: Key('markMenu_${m.id}'),
                  onSelected: (v) {
                    if (v is int) {
                      widget.onRecolor?.call(m, v);
                    } else {
                      widget.onEditMark?.call(m, remove: v == true);
                    }
                    if (v != false) setState(() {});
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: false, child: Text('Заметка')),
                    if (!m.isBookmark)
                      for (final k in kinds)
                        if (k.color != m.color)
                          PopupMenuItem(
                            key: Key('markTo_${k.color}'),
                            value: k.color,
                            child: Row(
                              children: [
                                Icon(Icons.circle, color: Color(k.color)),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    k.name.isEmpty ? 'Этим цветом' : k.name,
                                  ),
                                ),
                              ],
                            ),
                          ),
                    const PopupMenuItem(value: true, child: Text('Убрать')),
                  ],
                ),
                onTap: i < 0 ? null : () => widget.onMark?.call(m),
              );
            }(),
      ],
    );
  }

  Widget _save() => ListTile(
    key: const Key('tocSave'),
    dense: true,
    leading: const Icon(Icons.download),
    title: const Text('Скачать главы'),
    onTap: () => openSaveParts(
      context,
      widget.node,
      on: {if (widget.current.isNotEmpty) widget.current},
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.onMark == null) {
      return Drawer(
        child: SafeArea(
          child: Column(
            children: [
              const ListTile(title: Text('Оглавление')),
              Expanded(child: _parts()),
              _save(),
            ],
          ),
        ),
      );
    }
    return Drawer(
      child: DefaultTabController(
        length: 2,
        child: SafeArea(
          child: Column(
            children: [
              const TabBar(
                tabs: [
                  Tab(text: 'Оглавление'),
                  Tab(text: 'Закладки'),
                ],
              ),
              Expanded(child: TabBarView(children: [_parts(), _marks()])),
              _save(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Finds words in the story; the tapped place comes back.
Future<(StoryHit, String)?> showStoryFind(
  BuildContext context,
  Node node, {
  String initial = '',
}) => showModalBottomSheet<(StoryHit, String)>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _Find(node: node, initial: initial),
);

class _Find extends StatefulWidget {
  final Node node;
  final String initial;
  const _Find({required this.node, required this.initial});

  @override
  State<_Find> createState() => _FindState();
}

class _FindState extends State<_Find> {
  late final _q = TextEditingController(text: widget.initial);
  late final _parts = storyParts(widget.node);
  late List<StoryHit> _hits = findInStory(_parts, _q.text);
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: SizedBox(
        height: (mq.size.height - mq.viewInsets.bottom) * 0.8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                key: const Key('storyFind'),
                controller: _q,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Найти в рассказе',
                  prefixIcon: const Icon(Icons.search),
                  suffixText: _q.text.trim().isEmpty
                      ? null
                      : _hits.length >= 200
                      ? '200+'
                      : '${_hits.length}',
                ),
                onChanged: (_) {
                  _wait?.cancel();
                  _wait = Timer(const Duration(milliseconds: 250), () {
                    setState(() => _hits = findInStory(_parts, _q.text));
                  });
                },
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: _hits.length,
                itemBuilder: (context, i) {
                  final h = _hits[i];
                  final from = h.start > 40 ? h.start - 40 : 0;
                  return ListTile(
                    key: Key('hit_$i'),
                    dense: true,
                    title: Text.rich(
                      TextSpan(
                        children: [
                          if (from > 0) const TextSpan(text: '…'),
                          TextSpan(text: h.text.substring(from, h.start)),
                          TextSpan(
                            text: h.text.substring(h.start, h.start + h.length),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: context.accent,
                            ),
                          ),
                          TextSpan(text: h.text.substring(h.start + h.length)),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(partName(h.part, _parts[h.part])),
                    onTap: () => Navigator.pop(context, (h, _q.text.trim())),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What was asked for a held paragraph.
sealed class HoldAction {}

class HoldMark extends HoldAction {
  final String quote;
  final int color;
  final String note;
  HoldMark(this.quote, this.color, this.note);
}

class HoldCopy extends HoldAction {
  final String text;
  HoldCopy(this.text);
}

class HoldBookmark extends HoldAction {}

/// «Кто это»: a name under the finger.
class HoldName extends HoldAction {
  final String word;
  HoldName(this.word);
}

/// The phrase as a picture.
class HoldPicture extends HoldAction {
  final String quote;
  HoldPicture(this.quote);
}

class HoldEdit extends HoldAction {}

/// «Это говорит…».
class HoldWho extends HoldAction {}

/// «Как сказать…»: the voice, the manner, the pause of this one phrase.
class HoldHow extends HoldAction {}

/// Read aloud from here.
class HoldListen extends HoldAction {}

/// «Читать как…»: a word the voice says wrong.
class HoldWord extends HoldAction {
  final String word;
  HoldWord(this.word);
}

/// The word of [text] at [at].
String wordAt(String text, int at) {
  for (final m in RegExp(
    r"[\p{L}\p{N}]+(?:[-'’][\p{L}\p{N}]+)*",
    unicode: true,
  ).allMatches(text)) {
    if (at <= m.end) return m[0]!;
  }
  return '';
}

/// The sentence of [text] around [at].
(int, int) sentenceAt(String text, int at) {
  final ends = RegExp(r'[.!?…]+["»)”]*(?=\s|$)').allMatches(text);
  var from = 0;
  for (final m in ends) {
    if (at < m.end) return (from, m.end);
    from = m.end;
    while (from < text.length && text[from] == ' ') {
      from++;
    }
  }
  return from >= text.length ? (0, text.length) : (from, text.length);
}

/// A held paragraph: the sentence is already chosen, the ends can be
/// dragged; then a colour, a note, a bookmark, copy, or straight to
/// editing.
Future<HoldAction?> showHoldSheet(
  BuildContext context,
  StoryItem item,
  int offset, {
  required bool Function(String word) isName,
}) => showModalBottomSheet<HoldAction>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _Hold(item: item, offset: offset, isName: isName),
);

class _Hold extends StatefulWidget {
  final StoryItem item;
  final int offset;
  final bool Function(String word) isName;
  const _Hold({required this.item, required this.offset, required this.isName});

  @override
  State<_Hold> createState() => _HoldState();
}

class _HoldState extends State<_Hold> {
  late final _text = TextEditingController(text: widget.item.text);
  final _focus = FocusNode();
  final _note = TextEditingController();
  late final _word = wordAt(widget.item.text, widget.offset);
  late final _isName = widget.isName(_word);

  @override
  void initState() {
    super.initState();
    final (a, b) = sentenceAt(widget.item.text, widget.offset);
    _text.selection = TextSelection(baseOffset: a, extentOffset: b);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    _note.dispose();
    super.dispose();
  }

  List<MarkKind> get _kinds =>
      markKindsOf(context.app.settings.views[markKindsKey]);

  Future<void> _editKind(int? at) async {
    await editMarkKind(context, at);
    if (mounted) setState(() {});
  }

  Widget _dot({
    required Key key,
    required Widget icon,
    required String name,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) => InkWell(
    key: key,
    borderRadius: BorderRadius.circular(10),
    onTap: onTap,
    onLongPress: onLongPress,
    child: SizedBox(
      width: 74,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [
            icon,
            if (name.isNotEmpty)
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
          ],
        ),
      ),
    ),
  );

  String get _chosen {
    final s = _text.selection;
    final t = s.isValid && !s.isCollapsed
        ? s.textInside(_text.text)
        : _text.text;
    return t.trim();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 12 + mq.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: mq.size.height * 0.3),
                child: TextField(
                  key: const Key('holdText'),
                  controller: _text,
                  focusNode: _focus,
                  readOnly: true,
                  showCursor: false,
                  maxLines: null,
                  style: const TextStyle(fontSize: 16, height: 1.4),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('holdNote'),
                controller: _note,
                decoration: const InputDecoration(hintText: 'Заметка к фразе'),
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final (i, k) in _kinds.indexed)
                    _dot(
                      key: Key('holdColor_$i'),
                      icon: Icon(Icons.circle, color: Color(k.color), size: 34),
                      name: k.name,
                      onTap: () => Navigator.pop(
                        context,
                        HoldMark(_chosen, k.color, _note.text.trim()),
                      ),
                      onLongPress: () => _editKind(i),
                    ),
                  _dot(
                    key: const Key('holdColorAdd'),
                    icon: Icon(
                      Icons.add_circle_outline,
                      color: NColors.textDim,
                      size: 34,
                    ),
                    name: 'свой',
                    onTap: () => _editKind(null),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  'Удержите цвет, чтобы назвать его или убрать',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
              Wrap(
                alignment: WrapAlignment.spaceEvenly,
                children: [
                  TextButton.icon(
                    key: const Key('holdCopy'),
                    icon: const Icon(Icons.copy),
                    label: const Text('Скопировать'),
                    onPressed: () => Navigator.pop(context, HoldCopy(_chosen)),
                  ),
                  if (_isName)
                    TextButton.icon(
                      key: const Key('holdName'),
                      icon: const Icon(Icons.person_search_outlined),
                      label: Text('Кто это: $_word'),
                      onPressed: () => Navigator.pop(context, HoldName(_word)),
                    ),
                  TextButton.icon(
                    key: const Key('holdPicture'),
                    icon: const Icon(Icons.image_outlined),
                    label: const Text('Картинкой'),
                    onPressed: () =>
                        Navigator.pop(context, HoldPicture(_chosen)),
                  ),
                  TextButton.icon(
                    key: const Key('holdBookmark'),
                    icon: const Icon(Icons.bookmark_border),
                    label: const Text('Закладка'),
                    onPressed: () => Navigator.pop(context, HoldBookmark()),
                  ),
                  TextButton.icon(
                    key: const Key('holdListen'),
                    icon: const Icon(Icons.headphones),
                    label: const Locked({
                      Needs.voice,
                    }, child: Text('Слушать отсюда')),
                    onPressed: () => Navigator.pop(context, HoldListen()),
                  ),
                  TextButton.icon(
                    key: const Key('holdWho'),
                    icon: const Icon(Icons.record_voice_over_outlined),
                    label: const Text('Это говорит…'),
                    onPressed: () => Navigator.pop(context, HoldWho()),
                  ),
                  TextButton.icon(
                    key: const Key('holdHow'),
                    icon: const Icon(Icons.theater_comedy_outlined),
                    label: const Text('Как сказать…'),
                    onPressed: () => Navigator.pop(context, HoldHow()),
                  ),
                  TextButton.icon(
                    key: const Key('holdWord'),
                    icon: const Icon(Icons.spellcheck),
                    label: const Text('Читать слово как…'),
                    onPressed: () => Navigator.pop(
                      context,
                      HoldWord(wordAt(widget.item.text, widget.offset)),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('holdEdit'),
                    icon: const Icon(Icons.edit),
                    label: const Text('Править здесь'),
                    onPressed: () => Navigator.pop(context, HoldEdit()),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String shortDate(DateTime d) => DateFormat('d MMM, HH:mm', 'ru').format(d);

/// Full screen: the pictures of the story, from [id] on.
Future<void> openNotePictures(BuildContext context, Node node, String id) {
  final byId = {for (final a in node.attachments) a.id: a};
  final images = [
    for (final s in storyParts(node))
      for (final i in s.images) ?byId[i],
  ];
  final at = images.indexWhere((a) => a.id == id);
  if (at < 0) return Future.value();
  return Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => ImageViewer(node: node, images: images, initial: at),
    ),
  );
}
