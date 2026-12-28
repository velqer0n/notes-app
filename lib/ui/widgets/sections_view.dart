import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'attachments_view.dart';
import 'blocks_view.dart';
import 'media_gallery.dart' show trashMedia;
import '../loved.dart';

/// Titled blocks ("Характер", "История"…) each with text and photos.
class SectionsView extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;

  /// The «Раздел (…)» button under the sections (a plain note adds them
  /// from its menu instead).
  final bool showAdd;
  const SectionsView({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
    this.showAdd = true,
  });

  @override
  State<SectionsView> createState() => SectionsViewState();
}

class SectionsViewState extends State<SectionsView> {
  late List<Section> _sections = widget.node.namedSections;
  final Set<String> _collapsed = {};

  /// Empty sections opened for writing (the others wait as chips).
  final Set<String> _opened = {};

  bool _empty(Section s) => s.isEmpty;

  void _commit() {
    widget.node.namedSections = _sections;
    widget.onChanged();
    setState(() {});
  }

  Future<void> add() => _add();

  Future<void> _add() async {
    final used = _sections.map((s) => s.title).toSet();
    final title = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in sectionSuggestions.where(
                  (t) => !used.contains(t),
                ))
                  ActionChip(
                    key: Key('sec_$t'),
                    label: Text(t),
                    onPressed: () => Navigator.pop(c, t),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.edit, size: 16),
                  label: const Text('Своё название'),
                  onPressed: () async {
                    final t = await promptText(c, 'Название раздела');
                    if (c.mounted) Navigator.pop(c, t?.trim());
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (title == null || title.isEmpty) return;
    final sec = Section(title: title);
    _sections.add(sec);
    _opened.add(sec.id);
    _commit();
  }

  Future<void> _addPhoto(Section s) async {
    final vault = context.vault;
    final services = context.services;
    final pick = await chooseImageSource(context);
    if (pick == null) return;
    final files = await pickImagesFor(services, pick);
    if (files.isEmpty) return;
    final ids = <String>[];
    for (final f in files) {
      final a = await vault.addFileAttachment(
        widget.node,
        f,
        kind: AttachmentKind.image,
      );
      await services.discardPicked(f);
      ids.add(a.id);
    }
    _sections = widget.node.namedSections; // addFileAttachment saved the node
    final sec = _sections.firstWhere((x) => x.id == s.id);
    sec.blocks = [
      ...sec.blocks,
      for (final id in ids) Block(kind: BlockKind.image, ref: id, width: 0.5),
    ];
    _commit();
  }

  Future<void> _removePhoto(String id) async {
    final a = widget.node.attachments.where((a) => a.id == id).firstOrNull;
    if (a == null) return;
    final vault = context.vault;
    if (!await confirmLoved(
      context,
      'Удалить?',
      loved: lovedFiles(vault, [(widget.node, a)]),
      always: false,
    )) {
      return;
    }
    await trashMedia(vault, [(widget.node, a)]);
    _sections = widget.node.namedSections;
    if (mounted) setState(() {});
  }

  Future<void> _menu(Section s) async {
    final i = _sections.indexOf(s);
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
                onTap: () => Navigator.pop(c, 'rename'),
              ),
              if (i > 0)
                ListTile(
                  leading: const Icon(Icons.arrow_upward),
                  title: const Text('Выше'),
                  onTap: () => Navigator.pop(c, 'up'),
                ),
              if (i < _sections.length - 1)
                ListTile(
                  leading: const Icon(Icons.arrow_downward),
                  title: const Text('Ниже'),
                  onTap: () => Navigator.pop(c, 'down'),
                ),
              ListTile(
                leading: const Icon(Icons.delete, color: NColors.danger),
                title: const Text(
                  'Удалить раздел',
                  style: TextStyle(color: NColors.danger),
                ),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    switch (r) {
      case 'rename':
        final t = await promptText(
          context,
          'Название раздела',
          initial: s.title,
        );
        if (t != null && t.trim().isNotEmpty) {
          s.title = t.trim();
          _commit();
        }
      case 'up':
        _sections.insert(i - 1, _sections.removeAt(i));
        _commit();
      case 'down':
        _sections.insert(i + 1, _sections.removeAt(i));
        _commit();
      case 'delete':
        if (!s.isEmpty) {
          if (!await confirm(
            context,
            'Удалить раздел «${s.title}»?',
            message: 'Текст и фото раздела тоже удалятся.',
            ok: 'УДАЛИТЬ',
            danger: true,
          )) {
            return;
          }
        }
        if (!mounted) return;
        final vault = context.vault;
        _sections.removeAt(i);
        _commit();
        for (final img in s.images) {
          await vault.removeAttachment(widget.node, img);
        }
        _sections = widget.node.namedSections;
        setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.viewMode;
    final visible = _sections
        .where((s) => !_empty(s) || (!view && _opened.contains(s.id)))
        .toList();
    // Empty ones are only offered: one row of chips, not half a screen each.
    final waiting = view
        ? const <Section>[]
        : _sections.where((s) => _empty(s) && !_opened.contains(s.id)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final s in visible) _section(s),
        if (waiting.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Написать:',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
                for (final s in waiting)
                  ActionChip(
                    key: Key('openSection_${s.title}'),
                    avatar: const Icon(Icons.edit_note, size: 18),
                    label: Text(s.title),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _opened.add(s.id)),
                  ),
              ],
            ),
          ),
        if (!view && widget.showAdd)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('addSection'),
              icon: const Icon(Icons.playlist_add),
              label: Text(switch (widget.node.data['template']) {
                'recipe' => 'Раздел (соус, подача, хранение…)',
                'character' => 'Раздел (характер, история, способности…)',
                _ => 'Свой раздел',
              }),
              onPressed: _add,
            ),
          ),
      ],
    );
  }

  Widget _section(Section s) {
    final collapsed = _collapsed.contains(s.id);
    final view = widget.viewMode;
    return Container(
      key: ValueKey(s.id),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
        border: const Border(
          left: BorderSide(color: Color(0xFF64B5F6), width: 3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(
              () => collapsed ? _collapsed.remove(s.id) : _collapsed.add(s.id),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 0, 4),
              child: Row(
                children: [
                  Icon(
                    collapsed ? Icons.chevron_right : Icons.expand_more,
                    color: NColors.textDim,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      s.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!view)
                    IconButton(
                      tooltip: 'Фото в раздел',
                      icon: const Icon(
                        Icons.add_photo_alternate,
                        color: Color(0xFF81C784),
                      ),
                      onPressed: () => _addPhoto(s),
                    ),
                  if (!view)
                    IconButton(
                      icon: const Icon(Icons.more_vert),
                      onPressed: () => _menu(s),
                    ),
                  if (view) const SizedBox(height: 40),
                ],
              ),
            ),
          ),
          if (!collapsed)
            SectionBlocks(
              key: ValueKey('blocks_${s.id}'),
              node: widget.node,
              section: s,
              viewMode: view,
              onAddPhoto: () => _addPhoto(s),
              onRemovePhoto: (id) => _removePhoto(id),
              onChanged: (blocks, structural) {
                s.blocks = blocks;
                widget.node.namedSections = _sections;
                widget.onChanged();
                if (structural) setState(() {});
              },
            ),
        ],
      ),
    );
  }
}

/// Blocks right under the text of a plain note: they go on with it, with no
/// heading of their own. Kept in [Node.flow].
class FlowBlocks extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  final GlobalKey<SectionBlocksState> blocksKey;
  const FlowBlocks({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
    required this.blocksKey,
  });

  @override
  State<FlowBlocks> createState() => _FlowBlocksState();
}

class _FlowBlocksState extends State<FlowBlocks> {
  late Section _s = _read();
  Section _read() =>
      widget.node.flow ?? (Section(more: {'flow': true})..blocks = []);

  Future<void> _removePhoto(String id) async {
    final a = widget.node.attachments.where((a) => a.id == id).firstOrNull;
    if (a == null) return;
    final vault = context.vault;
    if (!await confirmLoved(
      context,
      'Удалить?',
      loved: lovedFiles(vault, [(widget.node, a)]),
      always: false,
    )) {
      return;
    }
    await trashMedia(vault, [(widget.node, a)]);
    if (mounted) setState(() => _s = _read());
  }

  @override
  Widget build(BuildContext context) {
    // A file of it may have been deleted elsewhere.
    _s = widget.node.flow ?? (_s.blocks.isEmpty ? _s : _read());
    return Container(
      color: NColors.panel,
      child: SectionBlocks(
        key: widget.blocksKey,
        node: widget.node,
        section: _s,
        viewMode: widget.viewMode,
        onAddPhoto: () {},
        onRemovePhoto: _removePhoto,
        onChanged: (blocks, structural) {
          _s.blocks = blocks;
          widget.node.flow = _s;
          widget.onChanged();
          if (structural) setState(() {});
        },
      ),
    );
  }
}
