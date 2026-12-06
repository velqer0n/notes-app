import 'dart:async';
import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart';
import '../widgets/item_icon.dart';
import '../widgets/item_tile.dart';
import '../widgets/sections_view.dart';
import 'bodies/account_body.dart';
import 'bodies/checklist_body.dart';
import 'bodies/note_body.dart';
import 'bodies/person_body.dart';
import 'bodies/template_body.dart';

/// Shared editor shell: top bar, title, autosave, attachments, bottom bar.
/// The middle part depends on the note type.
class EditorScreen extends StatefulWidget {
  final String nodeId;
  final bool isNew;
  const EditorScreen({super.key, required this.nodeId, this.isNew = false});

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  late final Vault _vault = context.vault;
  late final Node node = _vault.get(widget.nodeId)!;
  late final _title = TextEditingController(text: node.title);
  final _undo = UndoHistoryController();
  late bool _viewMode = !widget.isNew && _vault.settings.openInViewMode;
  late bool _showRating = node.rating > 0;
  late final String _initialData = jsonEncode(node.data);
  Timer? _debounce;
  bool _dirty = false;
  late final _app = context.app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _app.beforeLock.add(_flushNow);
      if (mounted && migrateLegacy(node)) changed();
    });
  }

  /// Writes pending edits immediately (used right before the app locks).
  void _flushNow() {
    _debounce?.cancel();
    if (_dirty) {
      _dirty = false;
      _vault.save(node);
    }
  }

  @override
  void dispose() {
    _app.beforeLock.remove(_flushNow);
    _debounce?.cancel();
    // Notifying listeners while the tree is being torn down is not allowed.
    Future.microtask(_finish);
    _title.dispose();
    _undo.dispose();
    super.dispose();
  }

  void changed() {
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _saveNow);
    setState(() {});
  }

  Future<void> _saveNow() async {
    if (!_dirty) return;
    _dirty = false;
    await _vault.save(node);
  }

  void _finish() {
    if (_vault.isDisposed || _vault.get(node.id) == null) {
      return; // locked / deleted
    }
    if (widget.isNew && _isEmpty()) {
      _vault.purge(node.id);
      return;
    }
    if (_dirty) {
      _dirty = false;
      _vault.save(node);
    }
  }

  bool _isEmpty() {
    if (node.title.trim().isNotEmpty ||
        node.attachments.isNotEmpty ||
        node.tags.isNotEmpty) {
      return false;
    }
    // A just-created note that still holds only what it was created with
    // (template, preset type) is considered empty.
    return jsonEncode(node.data) == _initialData;
  }

  String get _titleHint =>
      node.template?.titleHint ??
      switch (node.type) {
        NodeType.account => 'Сервис (например, Mail.ru)',
        NodeType.person => 'Имя',
        NodeType.checklist => 'Название списка',
        _ => 'Заголовок',
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vault,
      builder: (context, _) {
        if (_vault.get(node.id) == null || _vault.isHidden(node)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.maybePop(context);
          });
          return const Scaffold();
        }
        final parent = _vault.get(node.parentId);
        return Scaffold(
          appBar: AppBar(
            centerTitle: false,
            titleSpacing: 0,
            title: _FolderChip(
              label: parent?.displayTitle ?? 'Главная',
              onTap: () => moveItems(context, [node.id]),
            ),
            actions: [
              IconButton(
                key: const Key('viewToggle'),
                tooltip: _viewMode ? 'Редактировать' : 'Режим просмотра',
                icon: Icon(_viewMode ? Icons.edit : Icons.visibility),
                onPressed: () {
                  FocusScope.of(context).unfocus();
                  setState(() => _viewMode = !_viewMode);
                },
              ),
              if (node.type == NodeType.note && !_viewMode)
                ValueListenableBuilder<UndoHistoryValue>(
                  valueListenable: _undo,
                  builder: (c, v, _) => IconButton(
                    tooltip: 'Отменить',
                    icon: const Icon(Icons.undo),
                    onPressed: v.canUndo ? _undo.undo : null,
                  ),
                ),
              IconButton(
                tooltip: node.starred ? 'Убрать из избранного' : 'В избранное',
                icon: Icon(
                  node.starred ? Icons.star : Icons.star_border,
                  color: node.starred ? NColors.yellow : null,
                ),
                onPressed: () => _vault.toggleStar(node.id),
              ),
              _menu(),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
            children: [
              _Panel(
                child: TextField(
                  key: const Key('titleField'),
                  controller: _title,
                  readOnly: _viewMode,
                  autofocus: widget.isNew && node.type != NodeType.note,
                  style: const TextStyle(fontSize: 18),
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(hintText: _titleHint),
                  onChanged: (v) {
                    node.title = v;
                    changed();
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
                child: Text(
                  'Изменено ${DateFormat('d MMM yyyy, HH:mm', 'ru').format(node.updatedAt)}',
                  style: const TextStyle(fontSize: 11, color: NColors.textDim),
                ),
              ),
              if (_showRating && node.template == null)
                _RatingRow(node: node, readOnly: _viewMode, onChanged: changed),
              if (node.tags.isNotEmpty)
                _TagsRow(node: node, readOnly: _viewMode, onChanged: changed),
              _body(),
              if (node.template?.id == 'title') _TitleHub(title: node),
              SectionsView(node: node, viewMode: _viewMode, onChanged: changed),
              AttachmentsView(node: node, readOnly: _viewMode),
              _Backlinks(node: node),
            ],
          ),
          bottomNavigationBar: _viewMode ? null : AttachmentBar(node: node),
        );
      },
    );
  }

  Widget _body() {
    switch (node.type) {
      case NodeType.note:
        final t = node.template;
        final content = NoteBody(
          node: node,
          viewMode: _viewMode,
          undo: _undo,
          autofocus: widget.isNew && t == null,
          hint: t?.contentHint ?? 'Содержимое',
          onChanged: changed,
        );
        if (t == null) return content;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TemplateBody(
              node: node,
              template: t,
              viewMode: _viewMode,
              onChanged: changed,
            ),
            content,
          ],
        );
      case NodeType.checklist:
        return ChecklistBody(
          node: node,
          viewMode: _viewMode,
          onChanged: changed,
        );
      case NodeType.account:
        return AccountBody(node: node, viewMode: _viewMode, onChanged: changed);
      case NodeType.person:
        return PersonBody(node: node, viewMode: _viewMode, onChanged: changed);
      case NodeType.folder:
        return const SizedBox.shrink();
    }
  }

  Widget _menu() {
    return PopupMenuButton<String>(
      key: const Key('editorMenu'),
      onSelected: (v) async {
        switch (v) {
          case 'pin':
            await _vault.togglePin(node.id);
          case 'tags':
            final t = await promptText(
              context,
              'Добавить тег',
              hint: 'например: аниме',
            );
            final tag = t?.trim().replaceAll('#', '');
            if (tag != null && tag.isNotEmpty && !node.tags.contains(tag)) {
              node.tags.add(tag);
              changed();
            }
          case 'rating':
            setState(() => _showRating = !_showRating);
            if (!_showRating && node.rating != 0) {
              node.data.remove('rating');
              changed();
            }
          case 'copyText':
            await context.services.copy(exportText(node));
            if (mounted) showSnack(context, 'Текст скопирован');
          case 'share':
            await context.services.shareText(exportText(node));
          case 'move':
            await moveItems(context, [node.id]);
          case 'duplicate':
            await _saveNow();
            final copy = await _vault.duplicate(node.id);
            if (mounted) {
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                  builder: (_) => EditorScreen(nodeId: copy.id),
                ),
              );
            }
          case 'delete':
            await _saveNow();
            if (!mounted) return;
            final nav = Navigator.of(context);
            await deleteItems(context, [node.id]);
            nav.maybePop();
        }
      },
      itemBuilder: (c) => [
        PopupMenuItem(
          value: 'pin',
          child: Text(node.pinned ? 'Открепить' : 'Закрепить сверху'),
        ),
        const PopupMenuItem(value: 'tags', child: Text('Добавить тег')),
        if (node.type == NodeType.note && node.template == null)
          PopupMenuItem(
            value: 'rating',
            child: Text(_showRating ? 'Убрать оценку' : 'Поставить оценку'),
          ),
        const PopupMenuItem(
          value: 'copyText',
          child: Text('Скопировать как текст'),
        ),
        const PopupMenuItem(value: 'share', child: Text('Поделиться текстом')),
        const PopupMenuItem(value: 'move', child: Text('Переместить')),
        const PopupMenuItem(value: 'duplicate', child: Text('Создать копию')),
        const PopupMenuItem(
          value: 'delete',
          child: Text('Удалить', style: TextStyle(color: NColors.danger)),
        ),
      ],
    );
  }
}

/// Plain-text version of a note for copying/sharing. Passwords included only
/// for accounts, because the user explicitly asked to share that account.
String exportText(Node n) {
  final b = StringBuffer();
  if (n.title.trim().isNotEmpty) b.writeln(n.title.trim());
  switch (n.type) {
    case NodeType.note:
      final t = n.template;
      if (t != null) {
        for (final f in t.fields) {
          final v = n.data[f.key];
          if (v == null || v == '' || v == 0 || (v is List && v.isEmpty)) {
            continue;
          }
          if (f.kind == FieldKind.checklist) {
            b.writeln('${f.label}:');
            for (final e in (v as List).cast<Map>()) {
              b.writeln('• ${e['text']}');
            }
          } else if (f.kind == FieldKind.steps) {
            b.writeln('${f.label}:');
            final steps = (v as List).cast<String>();
            for (var i = 0; i < steps.length; i++) {
              b.writeln('${i + 1}. ${steps[i]}');
            }
          } else if (f.kind == FieldKind.rating) {
            b.writeln('${f.label}: $v/10');
          } else {
            b.writeln('${f.label}: ${v is List ? v.join(', ') : v}');
          }
        }
      }
      b.writeln(n.text);
    case NodeType.checklist:
      for (final i in n.items) {
        b.writeln('${i.done ? '☑' : '☐'} ${i.text}');
      }
    case NodeType.account:
      for (final (k, label) in accountFields) {
        final v = n.str(k);
        if (v.isNotEmpty) b.writeln('$label: $v');
      }
      for (final f in n.extraFields) {
        b.writeln('${f.label}: ${f.value}');
      }
      if (n.str('notes').isNotEmpty) b.writeln(n.str('notes'));
    case NodeType.person:
      for (final (k, label) in const [
        ('relation', 'Кто'),
        ('birthday', 'День рождения'),
        ('phone', 'Телефон'),
      ]) {
        final v = n.str(k);
        if (v.isNotEmpty) b.writeln('$label: $v');
      }
      if (n.str('about').isNotEmpty) b.writeln(n.str('about'));
      for (final e in n.entries) {
        b.writeln('${DateFormat('dd.MM.yyyy').format(e.date)} — ${e.text}');
      }
    case NodeType.folder:
      break;
  }
  if (n.tags.isNotEmpty) b.writeln(n.tags.map((t) => '#$t').join(' '));
  return b.toString().trimRight();
}

class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({required this.child});
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(4),
    ),
    child: child,
  );
}

class _FolderChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _FolderChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.folder, color: NColors.yellow),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: NColors.textDim),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RatingRow extends StatelessWidget {
  final Node node;
  final bool readOnly;
  final VoidCallback onChanged;
  const _RatingRow({
    required this.node,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: RatingStars(
        value: node.rating,
        readOnly: readOnly,
        onChanged: (v) {
          if (v == 0) {
            node.data.remove('rating');
          } else {
            node.data['rating'] = v;
          }
          onChanged();
        },
      ),
    );
  }
}

class _TagsRow extends StatelessWidget {
  final Node node;
  final bool readOnly;
  final VoidCallback onChanged;
  const _TagsRow({
    required this.node,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final t in node.tags)
            InputChip(
              label: Text('#$t'),
              onDeleted: readOnly
                  ? null
                  : () {
                      node.tags.remove(t);
                      onChanged();
                    },
            ),
        ],
      ),
    );
  }
}

/// On a title (novel, anime…): its characters and quick actions.
class _TitleHub extends StatelessWidget {
  final Node title;
  const _TitleHub({required this.title});

  Future<void> _newCharacter(BuildContext context) async {
    final vault = context.vault;
    final n = await vault.createNode(
      NodeType.note,
      title.parentId,
      template: 'character',
    );
    n.data['sourceId'] = title.id;
    await vault.save(n);
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EditorScreen(nodeId: n.id, isNew: true),
      ),
    );
  }

  Future<void> _newTop(BuildContext context) async {
    final vault = context.vault;
    final chars = vault.charactersOf(title.id);
    final top = await vault.createNode(
      NodeType.note,
      title.parentId,
      title: 'Топ по силе — ${title.displayTitle}',
      template: 'top',
    );
    top.data.addAll({
      'category': 'Персонажи',
      'sourceId': title.id,
      'ranking': [
        for (final c in chars)
          RankEntry(text: c.displayTitle, targetId: c.id).toJson(),
      ],
    });
    await vault.save(top);
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EditorScreen(nodeId: top.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final chars = vault.charactersOf(title.id);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Персонажи (${chars.length})',
            style: const TextStyle(color: NColors.textDim, fontSize: 12),
          ),
          if (chars.isNotEmpty)
            SizedBox(
              height: 104,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final c in chars)
                    SizedBox(
                      width: 84,
                      child: ItemTile(
                        node: c,
                        vault: vault,
                        onTap: () => openNode(context, c),
                      ),
                    ),
                ],
              ),
            ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: const Key('hubAddCharacter'),
                icon: const Icon(Icons.person_add),
                label: const Text('Персонаж'),
                onPressed: () => _newCharacter(context),
              ),
              TextButton.icon(
                key: const Key('hubTop'),
                icon: const Icon(Icons.emoji_events),
                label: const Text('Топ персонажей'),
                onPressed: () => _newTop(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Связано": everything that links to this note.
class _Backlinks extends StatelessWidget {
  final Node node;
  const _Backlinks({required this.node});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final isTitle = node.template?.id == 'title';
    final links = vault
        .backlinks(node.id)
        // characters are already shown in the title hub
        .where(
          (n) =>
              !(isTitle &&
                  n.data['template'] == 'character' &&
                  n.data['sourceId'] == node.id),
        )
        .toList();
    if (links.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Text(
                'Связано',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ),
            for (final n in links)
              ListTile(
                dense: true,
                leading: SizedBox(
                  width: 32,
                  child: ItemIcon(node: n, size: 28),
                ),
                title: Text(n.displayTitle),
                subtitle: Text(pathLabel(vault, n)),
                onTap: () => openNode(context, n),
              ),
          ],
        ),
      ),
    );
  }
}
