import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../screens/bodies/note_body.dart' show LinkifiedText, WikiSuggestions;
import 'attachments_view.dart';

/// Titled blocks ("Характер", "История"…) each with text and photos.
class SectionsView extends StatefulWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const SectionsView({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  State<SectionsView> createState() => _SectionsViewState();
}

class _SectionsViewState extends State<SectionsView> {
  late List<Section> _sections = widget.node.sections;
  final Set<String> _collapsed = {};
  final Map<String, TextEditingController> _text = {};

  TextEditingController _ctl(Section s) =>
      _text.putIfAbsent(s.id, () => TextEditingController(text: s.text));

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _commit() {
    widget.node.sections = _sections;
    widget.onChanged();
    setState(() {});
  }

  Future<void> _add() async {
    final used = _sections.map((s) => s.title).toSet();
    final title = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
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
    );
    if (title == null || title.isEmpty) return;
    _sections.add(Section(title: title));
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
    _sections = widget.node.sections; // addFileAttachment saved the node
    _sections.firstWhere((x) => x.id == s.id).images.addAll(ids);
    _commit();
  }

  Future<void> _menu(Section s) async {
    final i = _sections.indexOf(s);
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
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
        if (s.text.isNotEmpty || s.images.isNotEmpty) {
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
        _sections = widget.node.sections;
        setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.viewMode;
    final visible = view
        ? _sections
              .where((s) => s.text.trim().isNotEmpty || s.images.isNotEmpty)
              .toList()
        : _sections;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final s in visible) _section(s),
        if (!view)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('addSection'),
              icon: const Icon(Icons.playlist_add),
              label: const Text('Раздел (характер, история, способности…)'),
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
          if (!collapsed) ...[
            if (s.images.isNotEmpty)
              SizedBox(
                height: 110,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  children: [
                    for (final id in s.images)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: GestureDetector(
                          onTap: () {
                            final imgs = widget.node.attachments
                                .where((a) => s.images.contains(a.id))
                                .toList();
                            final idx = imgs.indexWhere((a) => a.id == id);
                            if (idx < 0) return;
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ImageViewer(
                                  node: widget.node,
                                  images: imgs,
                                  initial: idx,
                                ),
                              ),
                            );
                          },
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: SizedBox(
                              width: 110,
                              child: EncryptedImage(attachmentId: id),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (view)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: LinkifiedText(
                  text: s.text,
                  near: widget.node,
                  style: const TextStyle(fontSize: 16, height: 1.35),
                ),
              )
            else ...[
              TextField(
                key: Key('sectext_${s.id}'),
                controller: _ctl(s),
                maxLines: null,
                minLines: 2,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Текст раздела  ·  [[ — ссылка на заметку',
                  fillColor: Colors.transparent,
                ),
                onChanged: (v) {
                  s.text = v;
                  widget.node.sections = _sections;
                  widget.onChanged();
                },
              ),
              WikiSuggestions(
                controller: _ctl(s),
                near: widget.node,
                onInserted: () {
                  s.text = _ctl(s).text;
                  widget.node.sections = _sections;
                  widget.onChanged();
                },
              ),
            ],
          ],
        ],
      ),
    );
  }
}
