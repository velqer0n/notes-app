import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../screens/bodies/note_body.dart' show LinkifiedText, WikiSuggestions;
import 'attachments_view.dart';

/// The content of one section as blocks: paragraphs, photos at any width
/// (drag the corner, or pick ⅓ · ½ · ⅔ · full), folded parts.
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
  State<SectionBlocks> createState() => _SectionBlocksState();
}

class _SectionBlocksState extends State<SectionBlocks> {
  final _ctl = <String, TextEditingController>{};
  final _title = <String, TextEditingController>{};
  final _open = <String>{};
  final _live = <String, double>{};

  Section get s => widget.section;

  TextEditingController _c(Block b) =>
      _ctl.putIfAbsent(b.id, () => TextEditingController(text: b.text));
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

  void _add(BlockKind k) => _edit((l) {
    final b = Block(kind: k, ref: k == BlockKind.toggle ? 'Скрытое' : '');
    l.add(b);
    _open.add(b.id);
  });

  @override
  Widget build(BuildContext context) {
    final view = widget.viewMode;
    final blocks = s.blocks;
    final shown = view
        ? blocks
              .where(
                (b) =>
                    b.kind == BlockKind.image ||
                    b.text.trim().isNotEmpty ||
                    (b.kind == BlockKind.toggle && b.ref.isNotEmpty),
              )
              .toList()
        : blocks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, b) in shown.indexed)
          switch (b.kind) {
            BlockKind.text => _text(b, i, shown.length),
            BlockKind.image => _image(context, b, i, shown.length),
            BlockKind.toggle => _toggle(b, i, shown.length),
          },
        if (!view)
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
            TextField(
              key: Key('sectext_${b.id}'),
              controller: _c(b),
              maxLines: null,
              minLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: i == 0
                    ? 'Текст раздела  ·  [[ — ссылка на заметку'
                    : 'Текст…',
                fillColor: Colors.transparent,
                contentPadding: const EdgeInsets.fromLTRB(12, 12, 36, 12),
              ),
              onChanged: (v) => _setText(b, v),
            ),
            if (n > 1)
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
                ListTile(
                  key: const Key('blockCaption'),
                  leading: const Icon(Icons.short_text),
                  title: const Text('Подпись'),
                  subtitle: b.text.isEmpty ? null : Text(b.text),
                  onTap: () => Navigator.pop(c, 'caption'),
                ),
              ],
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
                  img ? 'Удалить фото' : 'Удалить блок',
                  style: const TextStyle(color: NColors.danger),
                ),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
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
        if (b.text.trim().isNotEmpty &&
            !await confirm(
              context,
              'Удалить блок?',
              ok: 'УДАЛИТЬ',
              danger: true,
            )) {
          return;
        }
        _edit((l) => l.removeAt(i));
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
                : TextField(
                    key: Key('toggleText_${b.id}'),
                    controller: _c(b),
                    maxLines: null,
                    minLines: 2,
                    textCapitalization: TextCapitalization.sentences,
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
