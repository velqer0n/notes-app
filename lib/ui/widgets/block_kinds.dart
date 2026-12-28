import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../media_add.dart';
import '../theme.dart';
import '../screens/bodies/note_body.dart' show LinkifiedText;
import 'attachments_view.dart';
import 'marked_field.dart';
import 'video_view.dart';

/// Asks which block to add; null = none.
Future<BlockKind?> pickBlock(BuildContext context) =>
    showModalBottomSheet<BlockKind>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (k, icon, title, sub) in const [
                (BlockKind.text, Icons.notes, 'Текст', null),
                (BlockKind.checks, Icons.checklist, 'Список с галочками', null),
                (BlockKind.table, Icons.table_chart_outlined, 'Таблица', null),
                (
                  BlockKind.quote,
                  Icons.format_quote,
                  'Цитата',
                  'можно подписать, чья',
                ),
                (
                  BlockKind.media,
                  Icons.perm_media_outlined,
                  'Фото, видео, звук, файл',
                  'прямо среди текста',
                ),
                (BlockKind.line, Icons.horizontal_rule, 'Линия', null),
                (
                  BlockKind.toggle,
                  Icons.unfold_more,
                  'Скрытая часть',
                  'открывается по нажатию',
                ),
              ])
                ListTile(
                  key: Key('pickBlock_${k.name}'),
                  leading: Icon(icon),
                  title: Text(title),
                  subtitle: sub == null ? null : Text(sub),
                  onTap: () => Navigator.pop(c, k),
                ),
            ],
          ),
        ),
      ),
    );

/// Files to stand among the text: ones the note has already or new ones.
Future<List<Attachment>> pickBlockFiles(BuildContext context, Node node) async {
  final placed = {
    for (final s in node.sections) ...[...s.images, ...s.mediaIds],
  };
  final here = [
    for (final a in node.attachments)
      if (a.hasBlob && !placed.contains(a.id)) a,
  ];
  final what = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (id, icon, title) in const [
              ('phone', Icons.photo_library, 'Фото или видео из галереи'),
              ('camera', Icons.photo_camera, 'Снять'),
              ('voice', Icons.mic, 'Записать голос'),
              ('file', Icons.attach_file, 'Звук или другой файл'),
            ])
              ListTile(
                key: Key('blockFrom_$id'),
                leading: Icon(icon),
                title: Text(title),
                onTap: () => Navigator.pop(c, id),
              ),
            if (here.isNotEmpty) ...[
              const Divider(height: 1),
              ListTile(
                dense: true,
                title: Text(
                  'Уже в этой записи',
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
              for (final a in here)
                ListTile(
                  key: Key('blockHere_${a.id}'),
                  leading: SizedBox(
                    width: 40,
                    height: 40,
                    child: a.kind == AttachmentKind.image
                        ? EncryptedImage(attachmentId: a.id)
                        : Icon(switch (a.kind) {
                            AttachmentKind.video => Icons.movie,
                            AttachmentKind.audio => Icons.music_note,
                            _ => Icons.insert_drive_file,
                          }),
                  ),
                  title: Text(
                    a.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop(c, a),
                ),
            ],
          ],
        ),
      ),
    ),
  );
  if (what is Attachment) return [what];
  if (what == null || !context.mounted) return const [];
  final before = {for (final a in node.attachments) a.id};
  switch (what) {
    case 'phone':
      final b = await addFromPhone(context, node);
      await b?.tried;
    case 'camera':
      final b = await addFromCamera(context, node);
      await b?.tried;
    case 'file':
      final b = await addFromFiles(context, node);
      await b?.tried;
    case 'voice':
      await recordVoice(context, node);
  }
  return [
    for (final a in node.attachments)
      if (a.hasBlob && !before.contains(a.id)) a,
  ];
}

const _bare = InputDecoration(
  isDense: true,
  filled: false,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  contentPadding: EdgeInsets.symmetric(vertical: 8),
);

/// A list with ticks: they work when the note is only looked at too.
class ChecksBlock extends StatefulWidget {
  final Node node;
  final Block block;
  final bool viewMode, autofocus;
  final ValueChanged<String> onChanged;
  final Widget? menu;
  const ChecksBlock({
    super.key,
    required this.node,
    required this.block,
    required this.viewMode,
    required this.onChanged,
    this.autofocus = false,
    this.menu,
  });
  @override
  State<ChecksBlock> createState() => _ChecksBlockState();
}

class _Check {
  bool on;
  final TextEditingController text;
  final focus = FocusNode();
  _Check(this.on, String t) : text = TextEditingController(text: t);
  void dispose() {
    WritingAt.gone(focus);
    text.dispose();
    focus.dispose();
  }
}

class _ChecksBlockState extends State<ChecksBlock> {
  var _rows = <_Check>[];
  String _saved = '';

  void _read() {
    final old = _rows;
    // The fields may still be on the screen for this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final r in old) {
        r.dispose();
      }
    });
    _saved = widget.block.text;
    final lines = checkLines(_saved);
    _rows = [
      for (final (on, t) in lines) _make(on, t),
      if (lines.isEmpty) _make(false, ''),
    ];
  }

  _Check _make(bool on, String t) {
    final r = _Check(on, t);
    r.focus.addListener(() {
      if (!r.focus.hasFocus) return WritingAt.leave(r.focus);
      WritingAt.take(
        WritingAt(widget.node, block: widget.block.id, focus: r.focus),
      );
    });
    return r;
  }

  @override
  void initState() {
    super.initState();
    _read();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rows.first.focus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(ChecksBlock old) {
    super.didUpdateWidget(old);
    // Changed from outside: «снять отметки», find and replace.
    if (widget.block.text != _saved) _read();
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _commit() {
    _saved = checkText([for (final r in _rows) (r.on, r.text.text)]);
    widget.onChanged(_saved);
  }

  void _typed(int i, String v) {
    if (!v.contains('\n')) return _commit();
    // Enter, or several lines pasted: each is a line of its own.
    final parts = v.split('\n');
    _rows[i].text.text = parts.first;
    final more = [for (final p in parts.skip(1)) _make(false, p.trim())];
    setState(() => _rows.insertAll(i + 1, more));
    _commit();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) more.last.focus.requestFocus();
    });
  }

  void _drop(int i) {
    final r = _rows[i];
    setState(() => _rows.removeAt(i));
    if (_rows.isEmpty) _rows.add(_make(false, ''));
    WidgetsBinding.instance.addPostFrameCallback((_) => r.dispose());
    _commit();
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.viewMode;
    final done = _rows.where((r) => r.on).length;
    TextStyle look(bool on) => TextStyle(
      fontSize: 16,
      height: 1.3,
      color: on ? NColors.textDim : null,
      decoration: on ? TextDecoration.lineThrough : null,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!view)
            Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Готово $done из ${_rows.length}',
                    style: TextStyle(color: NColors.textDim, fontSize: 12),
                  ),
                ),
                ?widget.menu,
              ],
            ),
          for (final (i, r) in _rows.indexed)
            if (!view || r.text.text.trim().isNotEmpty)
              Row(
                key: ObjectKey(r),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    key: Key('check_${widget.block.id}_$i'),
                    value: r.on,
                    visualDensity: VisualDensity.compact,
                    onChanged: (v) {
                      setState(() => r.on = v ?? false);
                      _commit();
                    },
                  ),
                  Expanded(
                    child: view
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            child: LinkifiedText(
                              text: r.text.text,
                              near: widget.node,
                              marks: false,
                              style: look(r.on),
                            ),
                          )
                        : TextField(
                            key: Key('checkText_${widget.block.id}_$i'),
                            controller: r.text,
                            focusNode: r.focus,
                            maxLines: null,
                            keyboardType: TextInputType.multiline,
                            textCapitalization: TextCapitalization.sentences,
                            style: look(r.on),
                            decoration: _bare.copyWith(hintText: 'Пункт'),
                            onChanged: (v) => _typed(i, v),
                          ),
                  ),
                  if (!view && _rows.length > 1)
                    IconButton(
                      key: Key('checkDrop_${widget.block.id}_$i'),
                      tooltip: 'Убрать пункт',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.close, size: 18, color: NColors.textDim),
                      onPressed: () => _drop(i),
                    ),
                ],
              ),
          if (!view)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: Key('checkAdd_${widget.block.id}'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: NColors.textDim,
                ),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Пункт'),
                onPressed: () =>
                    _typed(_rows.length - 1, '${_rows.last.text.text}\n'),
              ),
            ),
        ],
      ),
    );
  }
}

/// A small table: words wrap in the cells, a wide one goes sideways.
class TableBlock extends StatefulWidget {
  final Node node;
  final Block block;
  final bool viewMode, autofocus;
  final ValueChanged<String> onChanged;
  final Widget? menu;
  const TableBlock({
    super.key,
    required this.node,
    required this.block,
    required this.viewMode,
    required this.onChanged,
    this.autofocus = false,
    this.menu,
  });
  @override
  State<TableBlock> createState() => _TableBlockState();
}

class _TableBlockState extends State<TableBlock> {
  var _cells = <List<_Check>>[];
  String _saved = '';

  /// The cell written in last: rows and columns come and go by it.
  int _row = 0, _col = 0;

  void _read() {
    final old = _cells;
    WidgetsBinding.instance.addPostFrameCallback((_) => _free(old));
    _saved = widget.block.text;
    _cells = [
      for (final r in tableRows(_saved)) [for (final c in r) _make(c)],
    ];
  }

  static void _free(Iterable<List<_Check>> rows) {
    for (final r in rows) {
      for (final c in r) {
        c.dispose();
      }
    }
  }

  _Check _make(String t) {
    final c = _Check(false, t);
    c.focus.addListener(() {
      if (!c.focus.hasFocus) return WritingAt.leave(c.focus);
      final r = _cells.indexWhere((r) => r.contains(c));
      if (r >= 0) {
        _row = r;
        _col = _cells[r].indexOf(c);
      }
      WritingAt.take(
        WritingAt(widget.node, block: widget.block.id, focus: c.focus),
      );
    });
    return c;
  }

  @override
  void initState() {
    super.initState();
    _read();
    if (widget.autofocus) _focusOn(0, 0);
  }

  @override
  void didUpdateWidget(TableBlock old) {
    super.didUpdateWidget(old);
    if (widget.block.text != _saved) _read();
  }

  @override
  void dispose() {
    _free(_cells);
    super.dispose();
  }

  void _focusOn(int r, int c) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || r >= _cells.length || c >= _cells[r].length) return;
        _cells[r][c].focus.requestFocus();
      });

  void _commit() {
    String one(String s) => s.replaceAll(RegExp(r'[\t\n]+'), ' ');
    _saved = tableText([
      for (final r in _cells) [for (final c in r) one(c.text.text)],
    ]);
    widget.onChanged(_saved);
  }

  int get _wide => _cells.first.length;

  void _addRow() {
    final at = _row.clamp(0, _cells.length - 1) + 1;
    setState(
      () => _cells.insert(at, [for (var i = 0; i < _wide; i++) _make('')]),
    );
    _commit();
    _focusOn(at, 0);
  }

  void _addCol() {
    final at = _col.clamp(0, _wide - 1) + 1;
    setState(() {
      for (final r in _cells) {
        r.insert(at, _make(''));
      }
    });
    _commit();
    _focusOn(_row, at);
  }

  void _dropRow() {
    final gone = _cells[_row.clamp(0, _cells.length - 1)];
    setState(() => _cells.remove(gone));
    WidgetsBinding.instance.addPostFrameCallback((_) => _free([gone]));
    _row = _row.clamp(0, _cells.length - 1);
    _commit();
  }

  void _dropCol() {
    final at = _col.clamp(0, _wide - 1);
    final gone = [for (final r in _cells) r[at]];
    setState(() {
      for (final r in _cells) {
        r.removeAt(at);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _free([gone]));
    _col = _col.clamp(0, _wide - 1);
    _commit();
  }

  Widget _cell(int r, int c, bool head) {
    final x = _cells[r][c];
    final style = TextStyle(
      fontSize: 15,
      height: 1.25,
      fontWeight: head ? FontWeight.w600 : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: widget.viewMode
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: LinkifiedText(
                text: x.text.text,
                near: widget.node,
                marks: false,
                style: style,
              ),
            )
          : TextField(
              key: Key('cell_${widget.block.id}_${r}_$c'),
              controller: x.text,
              focusNode: x.focus,
              maxLines: null,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.next,
              textCapitalization: TextCapitalization.sentences,
              style: style,
              decoration: _bare.copyWith(
                hintText: head ? 'Столбец' : null,
                hintStyle: TextStyle(
                  color: NColors.textDim.withValues(alpha: 0.5),
                ),
              ),
              onChanged: (_) => _commit(),
              // Cell after cell; past the last one comes a new row.
              onEditingComplete: () {
                if (c + 1 < _wide) return _focusOn(r, c + 1);
                if (r + 1 < _cells.length) return _focusOn(r + 1, 0);
                _row = r;
                _addRow();
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final head = widget.block.ref != Block.plainTop;
    final line = BorderSide(color: NColors.textDim.withValues(alpha: 0.35));
    Widget btn(String key, IconData icon, String tip, VoidCallback? f) =>
        TextButton.icon(
          key: Key('${key}_${widget.block.id}'),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            foregroundColor: NColors.textDim,
          ),
          icon: Icon(icon, size: 18),
          label: Text(tip),
          onPressed: f,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              const least = 96.0;
              final each = box.maxWidth / _wide;
              final table = Table(
                border: TableBorder(
                  top: line,
                  bottom: line,
                  left: line,
                  right: line,
                  horizontalInside: line,
                  verticalInside: line,
                ),
                defaultColumnWidth: FixedColumnWidth(each < least ? 120 : each),
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  for (var r = 0; r < _cells.length; r++)
                    TableRow(
                      decoration: head && r == 0
                          ? BoxDecoration(color: NColors.panelLight)
                          : null,
                      children: [
                        for (var c = 0; c < _wide; c++)
                          _cell(r, c, head && r == 0),
                      ],
                    ),
                ],
              );
              return each < least
                  ? SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: table,
                    )
                  : table;
            },
          ),
          if (!widget.viewMode)
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    children: [
                      btn('rowAdd', Icons.add, 'Строка', _addRow),
                      btn('colAdd', Icons.add, 'Столбец', _addCol),
                      if (_cells.length > 1)
                        btn('rowDrop', Icons.remove, 'Строка', _dropRow),
                      if (_wide > 1)
                        btn('colDrop', Icons.remove, 'Столбец', _dropCol),
                    ],
                  ),
                ),
                ?widget.menu,
              ],
            ),
        ],
      ),
    );
  }
}

/// A photo has a block of its own; here is a video, a sound or a file.
class MediaBlock extends StatelessWidget {
  final Node node;
  final Attachment file;
  final String caption;
  final Widget? menu;
  final VoidCallback? onMenu;
  const MediaBlock({
    super.key,
    required this.node,
    required this.file,
    this.caption = '',
    this.menu,
    this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final a = file;
    final ids = {for (final s in node.sections) ...s.mediaIds};
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          switch (a.kind) {
            AttachmentKind.video => AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    key: Key('blockVideo_${a.id}'),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            VideoViewer(node: node, videos: [a], initial: 0),
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: VideoThumb(attachment: a),
                    ),
                  ),
                  if (menu != null)
                    Positioned(
                      right: 2,
                      top: 2,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black45,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: menu,
                      ),
                    ),
                ],
              ),
            ),
            AttachmentKind.audio => AudioTile(
              key: ValueKey(a.id),
              attachment: a,
              from: node.title,
              noteId: node.id,
              siblings: [
                for (final x in node.attachments)
                  if (x.kind == AttachmentKind.audio && ids.contains(x.id)) x,
              ],
              onMenu: onMenu,
            ),
            _ => OtherTile(node: node, attachment: a, onMenu: onMenu),
          },
          if (caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                caption,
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
    );
  }
}
