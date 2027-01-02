import 'translate_story.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../part_lock.dart';
import '../../data/models.dart';
import '../../data/story.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../save_chapters.dart' show openSaveParts;
import '../pdf_export.dart' show sharePdf;
import '../theme.dart';
import '../widgets/attachments_view.dart' show shareAttachments;
import 'book_pictures.dart';
import 'cast_screen.dart';
import 'reader_screen.dart';
import 'say_bar.dart';
import 'story_add.dart';
import 'story_import.dart';
import 'story_sheets.dart' show shortDate;
import 'writer_screen.dart';
import '../web/web_photos_screen.dart' show openWebPhotos;
import '../web/web_text.dart' show storySite;

/// The parts of a story in its note: go on reading, the list, order,
/// volumes.
class StoryView extends StatefulWidget {
  final Node node;
  final bool viewMode;

  /// An edit made here (can be undone in the note).
  final VoidCallback onChanged;

  /// The parts were changed on another screen: steps kept for undo are
  /// about an older text.
  final VoidCallback onReturned;
  const StoryView({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
    required this.onReturned,
  });

  @override
  State<StoryView> createState() => _StoryViewState();
}

/// A line of the list: a volume (with the parts folded into it) or a part.
class _Line {
  final Volume? vol;
  final Section? part;
  final List<Section> inside;
  _Line({this.vol, this.part, this.inside = const []});
}

class _StoryViewState extends State<StoryView> {
  Node get node => widget.node;

  /// The list as it is looked at: the last part first (kept for all
  /// stories), only what is not read (while the app runs).
  static final _unreadOnly = <String>{};
  bool get _fresh => _unreadOnly.contains(node.id);
  bool get _back => context.app.settings.views['parts.back'] == true;

  List<_Line> _lines() {
    final parts = storyParts(node);
    return [
      for (final s in parts)
        if (s.vol.isEmpty) _Line(part: s),
      for (final v in volumesOf(node)) ...[
        _Line(
          vol: v,
          inside: v.folded
              ? [
                  for (final s in parts)
                    if (s.vol == v.id) s,
                ]
              : const [],
        ),
        if (!v.folded)
          for (final s in parts)
            if (s.vol == v.id) _Line(part: s),
      ],
    ];
  }

  void _reorder(int from, int to) {
    final lines = _lines();
    final moved = lines.removeAt(from);
    lines.insert(to, moved);
    if (moved.vol != null) {
      // A volume moves whole, wherever among the parts it was dropped.
      setVolumes(node, [for (final l in lines) ?l.vol]);
      node.sections = storyParts(node);
      widget.onChanged();
      return;
    }
    final vols = <Volume>[];
    final parts = <Section>[];
    var vol = '';
    for (final l in lines) {
      if (l.vol != null) {
        vol = l.vol!.id;
        vols.add(l.vol!);
        parts.addAll(l.inside);
      } else {
        parts.add(l.part!..vol = vol);
      }
    }
    setVolumes(node, vols);
    node.sections = parts;
    widget.onChanged();
  }

  Future<void> _go(Future<void> Function() open) async {
    await open();
    if (mounted) widget.onReturned();
  }

  Future<void> _read([Place? at]) async {
    // The reader is right below: back to it, no second one above.
    if (ModalRoute.of(context)?.settings.name == storyCardRoute) {
      Navigator.pop(context, at);
      return;
    }
    await _go(() => openReader(context, node, at: at, fromCard: true));
  }

  Future<void> _write(String part) =>
      _go(() => openWriter(context, node, Place(part, -1)));

  Future<void> _add() =>
      _go(() => openWriter(context, node, const Place('', -1), addPart: true));

  Future<void> _cutBook() async {
    final part = storyParts(node).single;
    final f = await askCut(context, PartText.of(part).text);
    if (f == null || f.length < 2 || !mounted) return;
    final v = context.vault, n = node, old = node.clone();
    splitFound(n, part.id, f, DateTime.now());
    widget.onChanged();
    Toasts.instance.show(
      'Разбито: ${partsLabel(f.length)}',
      action: ToastAction('ВЕРНУТЬ', () {
        if (v.isDisposed || v.get(n.id) == null) return;
        n.data = old.data;
        unawaited(v.save(n));
      }),
    );
  }

  Future<void> _addVolume() async {
    final vols = volumesOf(node);
    final name = await promptText(
      context,
      'Новый том или арка',
      initial: 'Том ${vols.length + 1}',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final v = Volume(name: name.trim());
    // The first volume takes the parts there are: they were its beginning.
    if (vols.isEmpty) {
      final parts = storyParts(node);
      for (final s in parts) {
        s.vol = v.id;
      }
      node.sections = parts;
    }
    setVolumes(node, [...vols, v]);
    widget.onChanged();
  }

  void _keepParts(void Function(List<Section> parts) change) {
    final parts = storyParts(node);
    change(parts);
    node.sections = parts;
    widget.onChanged();
  }

  Future<void> _volMenu(Volume v) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit),
                title: const Text('Переименовать'),
                onTap: () => Navigator.pop(c, 'name'),
              ),
              ListTile(
                leading: const Icon(Icons.folder_off),
                title: const Text('Убрать том'),
                subtitle: const Text('Его части останутся'),
                onTap: () => Navigator.pop(c, 'drop'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    final vols = volumesOf(node);
    final i = vols.indexWhere((x) => x.id == v.id);
    if (r == 'name') {
      final t = await promptText(context, 'Название тома', initial: v.name);
      if (t == null || t.trim().isEmpty) return;
      vols[i].name = t.trim();
    } else {
      // They go to the volume before it, else stand without one.
      final to = i > 0 ? vols[i - 1].id : '';
      final parts = storyParts(node);
      for (final s in parts) {
        if (s.vol == v.id) s.vol = to;
      }
      node.sections = parts;
      vols.removeAt(i);
    }
    setVolumes(node, vols);
    widget.onChanged();
  }

  Future<void> _menu(Section s, int i, int count) async {
    final read = readParts(node).contains(s.id);
    ListTile tile(String v, IconData icon, String label, {Color? color}) =>
        ListTile(
          key: Key('part_$v'),
          leading: Icon(icon, color: color),
          title: Text(label, style: TextStyle(color: color)),
          onTap: () => Navigator.pop(context, v),
        );
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.viewMode) ...[
                tile('write', Icons.edit, 'Править'),
                tile('name', Icons.title, 'Переименовать'),
              ],
              tile(
                'read',
                read ? Icons.remove_done : Icons.done_all,
                read ? 'Отметить непрочитанной' : 'Отметить прочитанной',
              ),
              if (i > 0)
                tile(
                  'before',
                  Icons.playlist_add_check,
                  'Прочитано всё до этой',
                ),
              tile('copy', Icons.copy, 'Скопировать часть'),
              tile('save', Icons.download, 'Скачать эту или несколько частей'),
              tile('txt', Icons.description, 'Отправить часть как .txt'),
              tile('pdf', Icons.picture_as_pdf, 'Сохранить часть в PDF'),
              if (!widget.viewMode) ...[
                if (i + 1 < count)
                  tile('join', Icons.merge, 'Склеить со следующей'),
                tile('delete', Icons.delete, 'Удалить', color: NColors.danger),
              ],
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    final vault = context.vault;
    switch (r) {
      case 'write':
        await _write(s.id);
      case 'name':
        final t = await promptText(context, 'Название части', initial: s.title);
        if (t == null) return;
        _keepParts((p) => p[i].title = t.trim());
      case 'read':
        setRead(node, s.id, !read);
        await vault.save(node, touch: false);
        if (mounted) widget.onReturned();
      case 'before':
        for (final x in storyParts(node).take(i)) {
          setRead(node, x.id, true);
        }
        await vault.save(node, touch: false);
        if (mounted) widget.onReturned();
      case 'copy':
        await context.services.copy(storyText(node, only: s.id));
        if (mounted) showSnack(context, 'Часть скопирована');
      case 'save':
        await openSaveParts(context, node, on: {s.id});
      case 'txt':
        await shareStoryText(context, node, part: s.id);
      case 'pdf':
        final one = node.clone()
          ..title = '${node.displayTitle} — ${partName(i, s)}';
        final only = storyForExport(node, only: s.id).sections;
        one.sections = only;
        one.text = '';
        one.data.remove('vols');
        await sharePdf(context, one);
      case 'join':
        joinNext(node, s.id, DateTime.now());
        widget.onChanged();
        showSnack(context, 'Склеено. Вернуть — «Отменить» вверху');
      case 'delete':
        removePart(
          node,
          s.id,
          DateTime.now(),
          keepDays: vault.settings.trashDays,
        );
        widget.onChanged();
        Toasts.instance.show(
          'Часть удалена',
          action: ToastAction('ВЕРНУТЬ', () {
            restorePart(node, s.id);
            unawaited(vault.save(node));
          }),
        );
    }
  }

  /// All the parts as one: a text to paste or a file.
  Future<void> _whole() async {
    final extra = widget.viewMode ? 0 : extraBlanks(node);
    final raw = originalsOf(node);
    ListTile tile(String v, IconData icon, String label, String about) =>
        ListTile(
          key: Key('whole_$v'),
          leading: Icon(icon),
          title: Text(label),
          subtitle: Text(about),
          onTap: () => Navigator.pop(context, v),
        );
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              tile(
                'copy',
                Icons.copy,
                'Скопировать',
                'Все части одним текстом',
              ),
              if (raw.isNotEmpty)
                tile(
                  'raw',
                  Icons.attach_file,
                  raw.length == 1 ? 'Исходный файл' : 'Исходные файлы',
                  raw.map((a) => a.name).join(', '),
                ),
              tile('txt', Icons.description, 'Файл .txt', 'Только текст'),
              if (extra > 0)
                tile(
                  'tidy',
                  Icons.cleaning_services,
                  'Убрать лишние пустые строки',
                  'Нашлось: $extra. Одна между абзацами останется',
                ),
              tile(
                'pdf',
                Icons.picture_as_pdf,
                'Файл PDF',
                'Вместе с картинками',
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    switch (r) {
      case 'copy':
        await context.services.copy(storyText(node));
        if (mounted) showSnack(context, 'Рассказ скопирован целиком');
      case 'raw':
        await shareAttachments(context, raw);
      case 'txt':
        await shareStoryText(context, node);
      case 'pdf':
        await sharePdf(context, node);
      case 'tidy':
        dropBlanksOf(context, node, () {
          if (mounted) widget.onChanged();
        });
    }
  }

  Future<void> _removed() async {
    final gone = removedParts(node);
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('Удалённые части'),
              subtitle: Text('Нажмите, чтобы вернуть в конец рассказа'),
            ),
            for (final (s, at) in gone)
              ListTile(
                key: Key('gone_${s.id}'),
                leading: const Icon(Icons.restore),
                title: Text(s.title.isEmpty ? 'Без названия' : s.title),
                subtitle: Text(
                  '${wordsLabel(s.words)} · удалена ${shortDate(at)}',
                ),
                onTap: () => Navigator.pop(c, s.id),
              ),
          ],
        ),
      ),
    );
    if (id == null) return;
    restorePart(node, id);
    widget.onChanged();
  }

  /// How the only part begins.
  Widget _snippet(Section s) => InkWell(
    key: const Key('storySnippet'),
    onTap: s.isBlank ? () => _write(s.id) : _read,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s.title.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                s.title.trim(),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          Text(
            s.isBlank
                ? 'Пусто — нажмите, чтобы писать'
                : plainText(beginningOf(s.text)),
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(height: 1.4, color: NColors.textDim),
          ),
        ],
      ),
    ),
  );

  /// The lines as the list shows them.
  List<_Line> _shown(List<_Line> lines, Set<String> read) {
    if (!_fresh && !_back) return lines;
    var l = [
      for (final x in lines)
        if (!_fresh ||
            (x.part != null
                ? !read.contains(x.part!.id)
                : x.vol!.folded
                ? x.inside.any((s) => !read.contains(s.id))
                : lines.any(
                    (y) =>
                        y.part?.vol == x.vol!.id && !read.contains(y.part!.id),
                  )))
          x,
    ];
    if (_back) {
      // Volumes turn round whole, their name still over them.
      final groups = <List<_Line>>[];
      for (final x in l) {
        if (x.vol != null || groups.isEmpty) groups.add([]);
        groups.last.add(x);
      }
      l = [
        for (final g in groups.reversed) ...[
          if (g.first.vol != null) g.first,
          ...g.reversed.where((x) => x.vol == null),
        ],
      ];
    }
    return l;
  }

  Widget _lookButton() => PopupMenuButton<String>(
    key: const Key('partsLook'),
    tooltip: 'Какие части показать',
    icon: Icon(
      Icons.filter_list,
      color: _fresh || _back ? context.accent : NColors.textDim,
    ),
    onSelected: (v) {
      if (v == 'back') {
        context.app.keepView('parts.back', !_back);
      } else {
        _fresh ? _unreadOnly.remove(node.id) : _unreadOnly.add(node.id);
      }
      setState(() {});
    },
    itemBuilder: (_) => [
      CheckedPopupMenuItem(
        key: const Key('partsUnread'),
        value: 'unread',
        checked: _fresh,
        child: const Text('Только непрочитанные'),
      ),
      CheckedPopupMenuItem(
        key: const Key('partsBack'),
        value: 'back',
        checked: _back,
        child: const Text('Сначала последние'),
      ),
    ],
  );

  Widget _row(int at, _Line l, List<Section> parts, Set<String> read) {
    final edit = !widget.viewMode;
    // In another order there is no place to drag to.
    final grip = edit && !_fresh && !_back
        ? ReorderableDragStartListener(
            index: at,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
              child: Icon(Icons.drag_handle, size: 20, color: NColors.textDim),
            ),
          )
        : const SizedBox(width: 10);
    final v = l.vol;
    if (v != null) {
      final inside = parts.where((s) => s.vol == v.id);
      return InkWell(
        key: ValueKey('vol_${v.id}'),
        onTap: () {
          final vols = volumesOf(node);
          final x = vols.firstWhere((x) => x.id == v.id);
          x.folded = !x.folded;
          setVolumes(node, vols);
          setState(() {});
          unawaited(context.vault.save(node, touch: false));
          widget.onReturned();
        },
        child: Row(
          children: [
            grip,
            Icon(v.folded ? Icons.chevron_right : Icons.expand_more, size: 20),
            const SizedBox(width: 4),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '${v.name} · ${partsLabel(inside.length)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            if (edit)
              IconButton(
                key: Key('volMenu_${v.id}'),
                icon: const Icon(Icons.more_vert, size: 20),
                onPressed: () => _volMenu(v),
              ),
          ],
        ),
      );
    }
    final s = l.part!;
    final i = parts.indexWhere((x) => x.id == s.id);
    final isHere = placeOf(node)?.part == s.id;
    return InkWell(
      key: ValueKey('part_${s.id}'),
      onTap: () => s.isBlank && edit
          ? _write(s.id)
          : _read(isHere ? null : Place(s.id, -1)),
      onLongPress: () => _menu(s, i, parts.length),
      child: Row(
        children: [
          grip,
          SizedBox(
            width: 28,
            child: read.contains(s.id)
                ? const Icon(Icons.check, size: 18, color: NColors.ok)
                : Text('${i + 1}', textAlign: TextAlign.center),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    partName(i, s),
                    style: TextStyle(
                      fontSize: 15,
                      color: isHere ? context.accent : null,
                    ),
                  ),
                  Text(
                    [
                      s.isBlank ? 'пусто' : wordsLabel(s.words),
                      if (s.goal > 0) 'цель ${s.goal}',
                      if (s.edited != null) shortDate(s.edited!),
                      if (s.draft.isNotEmpty) 'есть заметки',
                    ].join(' · '),
                    style: TextStyle(fontSize: 12, color: NColors.textDim),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            key: Key('partMenu_$i'),
            icon: const Icon(Icons.more_vert, size: 20),
            onPressed: () => _menu(s, i, parts.length),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final parts = storyParts(node);
    final read = readParts(node);
    final lines = _shown(_lines(), read);
    final words = parts.fold(0, (a, s) => a + s.words);
    final at = placeOf(node);
    final i = at == null ? -1 : parts.indexWhere((s) => s.id == at.part);
    final gone = removedParts(node);
    final edit = !widget.viewMode;
    return Listener(
      // The cursor left in the title would bring the keyboard up again
      // after every menu closed here.
      onPointerDown: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      child: _panel(parts, lines, read, words, i, gone, edit),
    );
  }

  Widget _panel(
    List<Section> parts,
    List<_Line> lines,
    Set<String> read,
    int words,
    int i,
    List<(Section, DateTime)> gone,
    bool edit,
  ) {
    // One part and no volumes: the story is its text, not a list of one.
    final single = parts.length < 2 && volumesOf(node).isEmpty;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (words > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: FilledButton.icon(
                key: const Key('storyRead'),
                icon: const Icon(Icons.menu_book),
                label: Text(
                  i < 0
                      ? 'Читать'
                      : single
                      ? 'Продолжить'
                      : 'Продолжить: ${partName(i, parts[i])}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: _read,
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    parts.isEmpty
                        ? 'Текста пока нет'
                        : [
                            if (!single)
                              read.isEmpty
                                  ? partsLabel(parts.length)
                                  : 'прочитано ${parts.where((s) => read.contains(s.id)).length} из ${partsLabel(parts.length)}',
                            wordsLabel(words),
                            if (words > 0) 'читать ${readingTime(words)}',
                          ].join(' · '),
                    key: const Key('storyTotal'),
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
                if (parts.length > 5) _lookButton(),
              ],
            ),
          ),
          if (words > 0 && !single && read.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
              child: LinearProgressIndicator(
                key: const Key('partsProgress'),
                value:
                    parts.where((s) => read.contains(s.id)).length /
                    parts.length,
                minHeight: 3,
                backgroundColor: NColors.panelLight,
              ),
            ),
          if (!single && lines.isEmpty && parts.isNotEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Всё прочитано', textAlign: TextAlign.center),
            ),
          if (single && parts.isNotEmpty)
            _snippet(parts.single)
          else
            ReorderableListView.builder(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: lines.length,
              onReorderItem: _reorder,
              itemBuilder: (_, n) => _row(n, lines[n], parts, read),
            ),
          if (edit || words > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Wrap(
                spacing: 4,
                children: [
                  if (edit && single && parts.isNotEmpty)
                    TextButton.icon(
                      key: const Key('storyEdit'),
                      icon: const Icon(Icons.edit),
                      label: const Text('Править'),
                      onPressed: () => _write(parts.single.id),
                    ),
                  if (edit)
                    TextButton.icon(
                      key: const Key('addPart'),
                      icon: const Icon(Icons.add),
                      label: Text(
                        parts.isEmpty ? 'Добавить текст' : 'Добавить часть',
                      ),
                      onPressed: _add,
                    ),
                  // A whole book in one piece is hard to find a place in.
                  if (edit && single && words > 6000)
                    TextButton.icon(
                      key: const Key('storyCut'),
                      icon: const Icon(Icons.content_cut),
                      label: const Text('Разбить на главы'),
                      onPressed: _cutBook,
                    ),
                  if (words > 0)
                    TextButton.icon(
                      key: const Key('storyListen'),
                      icon: const Icon(Icons.headphones),
                      label: const Locked({
                        Needs.voice,
                      }, child: Text('Слушать')),
                      onPressed: () async {
                        if (await listen(context, node) && mounted) _read();
                      },
                    ),
                  if (words > 0)
                    TextButton.icon(
                      key: const Key('storyCast'),
                      icon: const Icon(Icons.record_voice_over_outlined),
                      label: const Text('Персонажи и голоса'),
                      onPressed: () => Navigator.push<void>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => CastScreen(nodeId: node.id),
                        ),
                      ),
                    ),
                  if (words > 0)
                    TextButton.icon(
                      key: const Key('storyTranslate'),
                      icon: const Icon(Icons.translate),
                      label: const Locked({
                        Needs.translate,
                      }, child: Text('Перевести')),
                      onPressed: () => showTranslateStory(context, node),
                    ),
                  if (words > 0)
                    TextButton.icon(
                      key: const Key('storySave'),
                      icon: const Icon(Icons.download),
                      label: const Text('Скачать'),
                      onPressed: () => openSaveParts(
                        context,
                        node,
                        on: single ? {parts.first.id} : const {},
                      ),
                    ),
                  if (words > 0)
                    TextButton.icon(
                      key: const Key('storyWhole'),
                      icon: const Icon(Icons.ios_share),
                      label: const Text('Весь рассказ'),
                      onPressed: _whole,
                    ),
                  if (edit)
                    if (storySite(node) case final site when site.isNotEmpty)
                      TextButton.icon(
                        key: const Key('storySite'),
                        icon: const Icon(Icons.cloud_download_outlined),
                        label: const Text('Новые части с сайта'),
                        onPressed: () async {
                          await openWebPhotos(
                            context,
                            node: node,
                            look: site,
                            text: true,
                          );
                          if (mounted) widget.onChanged();
                        },
                      ),
                  if (edit && picturesOfStory(node).isNotEmpty)
                    TextButton.icon(
                      key: const Key('storyPictures'),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Картинки'),
                      onPressed: () async {
                        if (await bookPictures(context, node) && mounted) {
                          widget.onReturned();
                        }
                      },
                    ),
                  if (edit && !single)
                    TextButton.icon(
                      key: const Key('addVolume'),
                      icon: const Icon(Icons.library_books_outlined),
                      label: const Text('Том'),
                      onPressed: _addVolume,
                    ),
                  if (edit && gone.isNotEmpty)
                    TextButton.icon(
                      key: const Key('removedParts'),
                      icon: const Icon(Icons.delete_outline),
                      label: Text('Удалённые (${gone.length})'),
                      onPressed: _removed,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
