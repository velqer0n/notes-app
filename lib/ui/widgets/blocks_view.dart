import 'package:material_ui/material_ui.dart';

import '../../data/marks.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../screens/bodies/note_body.dart' show LinkifiedText, WikiSuggestions;
import 'attachments_view.dart';
import 'block_kinds.dart';
import 'marked_field.dart';

/// The content of one section as blocks: paragraphs, photos at any width
/// (drag the corner, or pick ⅓ · ½ · ⅔ · full), folded parts, lists with
/// ticks, tables, quotes, lines, videos and sounds.
class SectionBlocks extends StatefulWidget {
  final Node node;
  final Section section;
  final bool viewMode;

  /// The blocks changed ([structural]: added, moved, resized — rebuild).
  final void Function(List<Block> blocks, bool structural) onChanged;
  final VoidCallback onAddPhoto;
  final void Function(String attachmentId) onRemovePhoto;
  const SectionBlocks({
    super.key,
    required this.node,
    required this.section,
    required this.viewMode,
    required this.onChanged,
    required this.onAddPhoto,
    required this.onRemovePhoto,
  });

  @override
  State<SectionBlocks> createState() => SectionBlocksState();
}

class SectionBlocksState extends State<SectionBlocks> {
  final _ctl = <String, TextEditingController>{};
  final _title = <String, TextEditingController>{};
  final _open = <String>{};
  final _live = <String, double>{};

  Section get s => widget.section;

  TextEditingController _c(Block b) => _ctl.putIfAbsent(
    b.id,
    () => MarksController(text: b.text, on: () => widget.node.marked),
  );
  TextEditingController _t(Block b) =>
      _title.putIfAbsent(b.id, () => TextEditingController(text: b.ref));

  @override
  void dispose() {
    for (final c in [..._ctl.values, ..._title.values]) {
      c.dispose();
    }
    super.dispose();
  }

  void _edit(void Function(List<Block>) fn, {bool structural = true}) {
    final list = s.blocks;
    fn(list);
    widget.onChanged(list, structural);
    if (structural) setState(() {});
  }

  void _setText(Block b, String v) => _edit((l) {
    l.firstWhere((x) => x.id == b.id).text = v;
  }, structural: false);

  void _setTitle(Block b, String v) => _edit((l) {
    l.firstWhere((x) => x.id == b.id).ref = v;
  }, structural: false);

  /// The block just made: the keyboard goes there.
  String? _new;

  Block _make(BlockKind k) => Block(
    kind: k,
    ref: k == BlockKind.toggle ? 'Скрытое' : '',
    text: k == BlockKind.table ? '\t\n\t\n\t' : '',
  );

  void _add(BlockKind k) {
    final b = _make(k);
    _open.add(b.id);
    _new = b.id;
    put([b]);
  }

  /// Asks for a block and puts it where the cursor was.
  Future<void> addAny() async {
    // Taken before the sheet: it takes the keyboard away.
    final at = WritingAt.last;
    final k = await pickBlock(context);
    if (k == null || !mounted) return;
    WritingAt.last = at;
    if (k != BlockKind.media) return _add(k);
    final node = widget.node, section = s;
    final vault = context.vault;
    final files = await pickBlockFiles(context, node);
    if (files.isEmpty) return;
    final news = [
      for (final a in files)
        a.kind == AttachmentKind.image
            ? Block(kind: BlockKind.image, ref: a.id)
            : Block(kind: BlockKind.media, ref: a.id),
    ];
    if (mounted) {
      WritingAt.last = at;
      return put(news);
    }
    // The note was left while a big file was coming in.
    final all = node.sections;
    final to = all.where((x) => x.id == section.id).firstOrNull;
    if (to != null) {
      to.blocks = [...to.blocks, ...news];
      node.sections = all;
    } else {
      node.flow = section..blocks = [...section.blocks, ...news];
    }
    await vault.save(node);
  }

  /// Puts [news] at the cursor: the words after it go on under them. With
  /// no cursor here they go to the end.
  void put(List<Block> news) => _edit((l) {
    final last = WritingAt.last;
    final here = last?.node.id == widget.node.id ? last : null;
    var i = l.length;
    if (here != null && here.block == null && s.isFlow) {
      // In the note's own text, right above.
      i = 0;
      final c = here.text!;
      if (_cut(c.text, c.selection) case (final before, final after)?) {
        c.text = before;
        here.onChanged?.call();
        if (after.isNotEmpty) l.insert(0, Block(text: after));
      }
    } else if (here?.block != null) {
      final at = l.indexWhere((x) => x.id == here!.block);
      if (at >= 0) {
        i = at + 1;
        final b = l[at];
        if (b.kind == BlockKind.text) {
          final c = _c(b);
          if (_cut(c.text, c.selection) case (final before, final after)?) {
            c.text = before;
            b.text = before;
            if (after.isNotEmpty) l.insert(i, Block(text: after));
          }
          // An empty one gives its place.
          if (b.text.trim().isEmpty) l.removeAt(i = at);
        }
      }
    }
    l.insertAll(i, news);
    // Somewhere to write on after a table or a picture.
    if (s.isFlow && l.last.kind != BlockKind.text) l.add(Block());
  });

  /// The text before the cursor and after it; null = the cursor is at the
  /// end or nowhere.
  static (String, String)? _cut(String text, TextSelection at) {
    if (!at.isValid || text.substring(at.end).trim().isEmpty) return null;
    return (
      text.substring(0, at.end).trimRight(),
      text.substring(at.end).trimLeft(),
    );
  }

  /// What stood between two pieces of text is gone: they are one again.
  void _join(List<Block> l) {
    if (!s.isFlow) return;
    for (var i = l.length - 1; i > 0; i--) {
      final a = l[i - 1], b = l[i];
      if (a.kind != BlockKind.text || b.kind != BlockKind.text) continue;
      a.text = [a.text, b.text].where((t) => t.trim().isNotEmpty).join('\n');
      _c(a).text = a.text;
      l.removeAt(i);
    }
    if (l.firstOrNull case final b? when b.kind == BlockKind.text) {
      final n = widget.node;
      n.text = [n.text, b.text].where((t) => t.trim().isNotEmpty).join('\n');
      l.removeAt(0);
    }
  }

  Attachment? _file(Block b) =>
      widget.node.attachments.where((a) => a.id == b.ref).firstOrNull;

  @override
  Widget build(BuildContext context) {
    final view = widget.viewMode;
    final blocks = s.blocks;
    final shown = view ? blocks.where((b) => !b.isBlank).toList() : blocks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, b) in shown.indexed)
          switch (b.kind) {
            BlockKind.text => _text(b, i, shown.length),
            BlockKind.image => _image(context, b, i, shown.length),
            BlockKind.toggle => _toggle(b, i, shown.length),
            BlockKind.checks => ChecksBlock(
              key: ValueKey(b.id),
              node: widget.node,
              block: b,
              viewMode: view,
              autofocus: b.id == _new,
              onChanged: (v) => _setText(b, v),
              menu: _menuButton(b, i, shown.length),
            ),
            BlockKind.table => TableBlock(
              key: ValueKey(b.id),
              node: widget.node,
              block: b,
              viewMode: view,
              autofocus: b.id == _new,
              onChanged: (v) => _setText(b, v),
              menu: _menuButton(b, i, shown.length),
            ),
            BlockKind.quote => _quote(b, i, shown.length),
            BlockKind.line => _line(b, i, shown.length),
            BlockKind.media => switch (_file(b)) {
              final a? => MediaBlock(
                key: ValueKey(b.id),
                node: widget.node,
                file: a,
                caption: b.text,
                menu: view ? null : _menuButton(b, i, shown.length),
                onMenu: view ? null : () => _menu(b, i, shown.length),
              ),
              null => const SizedBox.shrink(),
            },
          },
        if (!view && s.isFlow)
          Align(
            alignment: Alignment.centerLeft,
            child: _addButton(
              'flowAdd',
              Icons.add,
              blocks.isEmpty ? 'Блок: список, таблица, фото, цитата…' : 'Блок',
              addAny,
            ),
          )
        else if (!view)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
            child: Wrap(
              spacing: 2,
              children: [
                _addButton(
                  'blockAdd_text',
                  Icons.notes,
                  'Текст',
                  () => _add(BlockKind.text),
                ),
                _addButton(
                  'blockAdd_photo',
                  Icons.add_photo_alternate,
                  'Фото',
                  widget.onAddPhoto,
                ),
                _addButton(
                  'blockAdd_toggle',
                  Icons.unfold_more,
                  'Скрытая часть',
                  () => _add(BlockKind.toggle),
                ),
                _addButton('blockAdd_more', Icons.add, 'Ещё', addAny),
              ],
            ),
          ),
      ],
    );
  }

  Widget _addButton(String key, IconData icon, String label, VoidCallback f) =>
      TextButton.icon(
        key: Key(key),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          foregroundColor: NColors.textDim,
        ),
        icon: Icon(icon, size: 18),
        label: Text(label, style: const TextStyle(fontSize: 13)),
        onPressed: f,
      );

  Widget _text(Block b, int i, int n) {
    if (widget.viewMode) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: LinkifiedText(
          text: b.text,
          near: widget.node,
          style: const TextStyle(fontSize: 16, height: 1.35),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          children: [
            MarkedField(
              fieldKey: Key('sectext_${b.id}'),
              controller: _c(b),
              node: widget.node,
              block: b.id,
              autofocus: b.id == _new,
              minLines: s.isFlow ? 1 : 2,
              decoration: InputDecoration(
                hintText: s.isFlow
                    ? 'Текст…'
                    : i == 0
                    ? 'Текст раздела  ·  [[ — ссылка на заметку'
                    : 'Текст…',
                fillColor: Colors.transparent,
                contentPadding: const EdgeInsets.fromLTRB(12, 12, 36, 12),
              ),
              onChanged: (v) => _setText(b, v),
            ),
            if (n > 1 || s.isFlow)
              Positioned(right: 0, top: 0, child: _menuButton(b, i, n)),
          ],
        ),
        WikiSuggestions(
          controller: _c(b),
          near: widget.node,
          onInserted: () => _setText(b, _c(b).text),
        ),
      ],
    );
  }

  Widget _quote(Block b, int i, int n) {
    final view = widget.viewMode;
    const say = TextStyle(
      fontSize: 16,
      height: 1.35,
      fontStyle: FontStyle.italic,
    );
    return Container(
      key: Key('quote_${b.id}'),
      margin: const EdgeInsets.fromLTRB(12, 6, 10, 8),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: NColors.panelLight.withValues(alpha: 0.5),
        border: Border(left: BorderSide(color: context.accent, width: 4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (view)
            LinkifiedText(text: b.text, near: widget.node, style: say)
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: MarkedField(
                    fieldKey: Key('quoteText_${b.id}'),
                    controller: _c(b),
                    node: widget.node,
                    block: b.id,
                    autofocus: b.id == _new,
                    minLines: 1,
                    style: say,
                    decoration: const InputDecoration(
                      hintText: 'Цитата',
                      fillColor: Colors.transparent,
                      contentPadding: EdgeInsets.symmetric(vertical: 8),
                    ),
                    onChanged: (v) => _setText(b, v),
                  ),
                ),
                _menuButton(b, i, n),
              ],
            ),
          if (view && b.ref.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 2),
              child: Text(
                '— ${b.ref.trim()}',
                style: TextStyle(color: NColors.textDim),
              ),
            )
          else if (!view)
            TextField(
              key: Key('quoteBy_${b.id}'),
              controller: _t(b),
              style: TextStyle(color: NColors.textDim, fontSize: 14),
              decoration: const InputDecoration(
                hintText: 'Чья (необязательно)',
                fillColor: Colors.transparent,
                isDense: true,
                contentPadding: EdgeInsets.only(bottom: 8),
              ),
              onChanged: (v) => _setTitle(b, v),
            ),
        ],
      ),
    );
  }

  Widget _line(Block b, int i, int n) {
    final line = Divider(
      key: Key('line_${b.id}'),
      color: NColors.textDim.withValues(alpha: 0.6),
      thickness: 1.2,
      height: 24,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      child: widget.viewMode
          ? Padding(padding: const EdgeInsets.only(right: 8), child: line)
          : Row(
              children: [
                Expanded(child: line),
                _menuButton(b, i, n),
              ],
            ),
    );
  }

  Widget _menuButton(Block b, int i, int n) => IconButton(
    key: Key('blockMenu_${b.id}'),
    visualDensity: VisualDensity.compact,
    iconSize: 18,
    color: NColors.textDim,
    icon: const Icon(Icons.more_horiz),
    onPressed: () => _menu(b, i, n),
  );

  Future<void> _menu(Block b, int i, int n) async {
    final img = b.kind == BlockKind.image;
    final file = b.kind == BlockKind.media ? _file(b) : null;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (img) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final (w, l) in const [
                        (0.33, '⅓'),
                        (0.5, '½'),
                        (0.67, '⅔'),
                        (1.0, 'Во всю ширину'),
                      ])
                        ChoiceChip(
                          key: Key('blockW_$w'),
                          label: Text(l),
                          selected: (b.width - w).abs() < 0.02,
                          onSelected: (_) => Navigator.pop(c, 'w:$w'),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final (a, icon) in const [
                        ('left', Icons.format_align_left),
                        ('center', Icons.format_align_center),
                        ('right', Icons.format_align_right),
                      ])
                        ChoiceChip(
                          key: Key('blockA_$a'),
                          label: Icon(icon, size: 18),
                          selected: b.align == a,
                          onSelected: (_) => Navigator.pop(c, 'a:$a'),
                        ),
                    ],
                  ),
                ),
              ],
              if (b.kind == BlockKind.checks) ...[
                ListTile(
                  key: const Key('blockDoneDown'),
                  leading: const Icon(Icons.vertical_align_bottom),
                  title: const Text('Отмеченные — вниз'),
                  onTap: () => Navigator.pop(c, 'doneDown'),
                ),
                ListTile(
                  key: const Key('blockUncheck'),
                  leading: const Icon(Icons.remove_done),
                  title: const Text('Снять все отметки'),
                  onTap: () => Navigator.pop(c, 'uncheck'),
                ),
              ],
              if (b.kind == BlockKind.table)
                SwitchListTile(
                  key: const Key('blockTop'),
                  secondary: const Icon(Icons.table_rows_outlined),
                  title: const Text('Первая строка — заголовки'),
                  value: b.ref != Block.plainTop,
                  onChanged: (_) => Navigator.pop(c, 'top'),
                ),
              if (file != null)
                ListTile(
                  key: const Key('blockFile'),
                  leading: const Icon(Icons.tune),
                  title: const Text('Действия с файлом'),
                  subtitle: const Text('скачать, изменить, переименовать…'),
                  onTap: () => Navigator.pop(c, 'file'),
                ),
              if (img || file != null)
                ListTile(
                  key: const Key('blockCaption'),
                  leading: const Icon(Icons.short_text),
                  title: const Text('Подпись'),
                  subtitle: b.text.isEmpty ? null : Text(b.text),
                  onTap: () => Navigator.pop(c, 'caption'),
                ),
              if (i > 0)
                ListTile(
                  key: const Key('blockUp'),
                  leading: const Icon(Icons.arrow_upward),
                  title: const Text('Выше'),
                  onTap: () => Navigator.pop(c, 'up'),
                ),
              if (i < n - 1)
                ListTile(
                  key: const Key('blockDown'),
                  leading: const Icon(Icons.arrow_downward),
                  title: const Text('Ниже'),
                  onTap: () => Navigator.pop(c, 'down'),
                ),
              ListTile(
                key: const Key('blockDelete'),
                leading: const Icon(Icons.delete, color: NColors.danger),
                title: Text(
                  img
                      ? 'Удалить фото'
                      : file != null
                      ? 'Убрать отсюда'
                      : 'Удалить блок',
                  style: const TextStyle(color: NColors.danger),
                ),
                subtitle: file == null
                    ? null
                    : const Text('файл останется во вложениях'),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    if (r == 'file') {
      await AttachmentsView.menuOf(context, widget.node, file!);
      if (mounted) setState(() {});
      return;
    }
    // Other blocks may have come meanwhile: by its id, not by its place.
    if (r == 'doneDown' || r == 'uncheck') {
      final all = checkLines(b.text);
      return _edit(
        (l) => l.firstWhere((x) => x.id == b.id).text = checkText(
          r == 'uncheck'
              ? [for (final (_, t) in all) (false, t)]
              : [...all.where((x) => !x.$1), ...all.where((x) => x.$1)],
        ),
      );
    }
    if (r == 'top') {
      return _edit((l) {
        final x = l.firstWhere((x) => x.id == b.id);
        x.ref = x.ref == Block.plainTop ? '' : Block.plainTop;
      });
    }
    if (r.startsWith('w:')) {
      _edit((l) => l[i].width = double.parse(r.substring(2)));
    } else if (r.startsWith('a:')) {
      _edit((l) => l[i].align = r.substring(2));
    } else if (r == 'caption') {
      final t = await promptText(context, 'Подпись', initial: b.text);
      if (t != null) _edit((l) => l[i].text = t.trim());
    } else if (r == 'up' || r == 'down') {
      _edit((l) {
        final x = l.removeAt(i);
        l.insert(r == 'up' ? i - 1 : i + 1, x);
      });
    } else if (r == 'delete') {
      if (img) {
        widget.onRemovePhoto(b.ref);
      } else {
        if (file == null &&
            !b.isBlank &&
            b.kind != BlockKind.line &&
            !await confirm(
              context,
              'Удалить блок?',
              ok: 'УДАЛИТЬ',
              danger: true,
            )) {
          return;
        }
        _edit((l) {
          l.removeWhere((x) => x.id == b.id);
          _join(l);
        });
      }
    }
  }

  Widget _image(BuildContext context, Block b, int i, int n) {
    final view = widget.viewMode;
    final w = _live[b.ref] ?? b.width;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: LayoutBuilder(
        builder: (context, box) {
          final full = box.maxWidth;
          final width = (full * w).clamp(80.0, full);
          return Align(
            alignment: switch (b.align) {
              'left' => Alignment.centerLeft,
              'right' => Alignment.centerRight,
              _ => Alignment.center,
            },
            child: SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Stack(
                    children: [
                      GestureDetector(
                        key: Key('blockImg_${b.ref}'),
                        onTap: () => _openViewer(b.ref),
                        onLongPress: view ? null : () => _menu(b, i, n),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(
                            width: width,
                            child: EncryptedImage(
                              attachmentId: b.ref,
                              fit: BoxFit.fitWidth,
                              cacheWidth: (width * 3).round(),
                            ),
                          ),
                        ),
                      ),
                      if (!view) ...[
                        Positioned(
                          right: 2,
                          top: 2,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.black45,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: _menuButton(b, i, n),
                          ),
                        ),
                        // Drag the corner to resize.
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: GestureDetector(
                            key: Key('blockResize_${b.ref}'),
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragUpdate: (d) => setState(() {
                              final cur = _live[b.ref] ?? b.width;
                              final delta =
                                  d.delta.dx /
                                  full *
                                  (b.align == 'center' ? 2 : 1) *
                                  (b.align == 'right' ? -1 : 1);
                              _live[b.ref] = (cur + delta).clamp(0.25, 1.0);
                            }),
                            onHorizontalDragEnd: (_) {
                              final v = _live.remove(b.ref);
                              if (v != null) {
                                _edit(
                                  (l) => l[i].width = (v * 100).round() / 100,
                                );
                              }
                            },
                            child: Container(
                              width: 34,
                              height: 34,
                              alignment: Alignment.bottomRight,
                              padding: const EdgeInsets.all(4),
                              child: Container(
                                width: 18,
                                height: 18,
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Icon(
                                  Icons.open_in_full,
                                  size: 13,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (b.text.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        b.text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: NColors.textDim,
                          fontSize: 13,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openViewer(String id) {
    final imgs =
        widget.node.attachments.where((a) => s.images.contains(a.id)).toList()
          ..sort(
            (a, b) => s.images.indexOf(a.id).compareTo(s.images.indexOf(b.id)),
          );
    final idx = imgs.indexWhere((a) => a.id == id);
    if (idx < 0) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ImageViewer(node: widget.node, images: imgs, initial: idx),
      ),
    );
  }

  Widget _toggle(Block b, int i, int n) {
    final view = widget.viewMode;
    final open = _open.contains(b.id);
    final accent = context.accent;
    return Container(
      key: Key('toggle_${b.id}'),
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: Key('toggleHead_${b.id}'),
            onTap: () =>
                setState(() => open ? _open.remove(b.id) : _open.add(b.id)),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    open ? Icons.expand_more : Icons.chevron_right,
                    color: accent,
                    size: 20,
                  ),
                ),
                Expanded(
                  child: view || !open
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            b.ref.isEmpty ? 'Скрытое' : b.ref,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        )
                      : TextField(
                          key: Key('toggleTitle_${b.id}'),
                          controller: _t(b),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                          decoration: const InputDecoration(
                            hintText: 'Заголовок (Спойлер, Подробно…)',
                            fillColor: Colors.transparent,
                            isDense: true,
                          ),
                          onChanged: (v) => _setTitle(b, v),
                        ),
                ),
                if (!view) _menuButton(b, i, n),
              ],
            ),
          ),
          if (open)
            view
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    child: LinkifiedText(
                      text: b.text,
                      near: widget.node,
                      style: const TextStyle(fontSize: 15, height: 1.35),
                    ),
                  )
                : MarkedField(
                    fieldKey: Key('toggleText_${b.id}'),
                    controller: _c(b),
                    node: widget.node,
                    block: b.id,
                    decoration: const InputDecoration(
                      hintText: 'Что внутри…',
                      fillColor: Colors.transparent,
                    ),
                    onChanged: (v) => _setText(b, v),
                  ),
        ],
      ),
    );
  }
}
