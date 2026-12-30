import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../data/criteria.dart' show archetypes, archetypesOf;
import '../../data/models.dart';
import '../../data/day_log.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show NotePickerDialog;
import '../widgets/title_picker.dart';
import 'dialogs.dart';

/// Fields every one of [nodes] has (role, marks, title…), for mass edit.
List<TemplateField> commonFields(List<Node> nodes) {
  if (nodes.isEmpty || nodes.any((n) => n.template == null)) return const [];
  final first = nodes.first.template!.fields.where(
    (f) => f.filterable && f.kind != FieldKind.rating,
  );
  return [
    for (final f in first)
      if (nodes.every((n) => n.template!.fields.any((g) => g.key == f.key))) f,
    if (nodes.every((n) => n.template!.id == 'character')) archetypeField,
  ];
}

/// "Изменить" for several selected cards: one field for all of them at once,
/// with "Отменить" in the snack bar.
Future<void> massEdit(BuildContext context, List<Node> nodes) async {
  final vault = context.vault;
  final notes = nodes.where((n) => !n.isFolder).toList();
  if (notes.isEmpty) {
    showSnack(context, 'Выберите заметки, а не папки');
    return;
  }
  final fields = commonFields(notes);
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
              title: Text('Изменить сразу ${notes.length}'),
              subtitle: fields.isEmpty
                  ? const Text('Общих полей нет — только теги и цвет')
                  : const Text('Показаны поля, которые есть у всех выбранных'),
            ),
            for (final f in fields)
              ListTile(
                key: Key('mass_${f.key}'),
                leading: Icon(switch (f.kind) {
                  FieldKind.tags => Icons.sell,
                  FieldKind.link => Icons.link,
                  _ => Icons.list,
                }),
                title: Text(f.label),
                onTap: () => Navigator.pop(c, f.key),
              ),
            ListTile(
              key: const Key('mass_tags'),
              leading: const Icon(Icons.tag),
              title: const Text('Теги'),
              onTap: () => Navigator.pop(c, '#tags'),
            ),
            ListTile(
              key: const Key('mass_color'),
              leading: const Icon(Icons.palette),
              title: const Text('Цвет'),
              onTap: () => Navigator.pop(c, '#color'),
            ),
          ],
        ),
      ),
    ),
  );
  if (r == null || !context.mounted) return;

  // Snapshot for "Отменить".
  final before = {
    for (final n in notes)
      n.id: (
        data: jsonDecode(jsonEncode(n.data)) as Map<String, dynamic>,
        tags: [...n.tags],
      ),
  };
  final saved = vault.remember([for (final n in notes) n.id]);
  void Function(Node)? change;
  if (r == '#color') {
    final color = await _pickColor(context);
    if (color == null) return;
    change = (n) =>
        color == 0 ? n.data.remove('color') : n.data['color'] = color;
  } else if (r == '#tags') {
    final values = {for (final n in vault.inSight) ...n.tags}.toList()..sort();
    final edit = await _pickTags(context, 'Теги', values);
    if (edit == null) return;
    change = (n) {
      final set = {...n.tags};
      edit.add ? set.addAll(edit.values) : set.removeAll(edit.values);
      n.tags = set.toList();
    };
  } else {
    final f = fields.firstWhere((x) => x.key == r);
    switch (f.kind) {
      case FieldKind.tags:
        final used = <String>{
          ...f.allOptions,
          if (f.key == 'archetype') ...archetypes.keys,
          for (final n in vault.inSight) ...n.fieldValues(f),
        }.toList()..sort();
        final edit = await _pickTags(context, f.label, used);
        if (edit == null) return;
        change = (n) {
          final cur = f.key == 'archetype'
              ? archetypesOf(n)
              : n.fieldValues(f).toList();
          final set = {...cur};
          edit.add ? set.addAll(edit.values) : set.removeAll(edit.values);
          set.isEmpty ? n.data.remove(f.key) : n.data[f.key] = set.toList();
        };
      case FieldKind.link:
        if (!context.mounted) return;
        final picked = await showDialog<Node>(
          context: context,
          builder: (_) => f.linkTemplate == 'title'
              ? TitlePickerDialog(vault: vault, near: notes.first)
              : NotePickerDialog(
                  vault: vault,
                  exclude: '',
                  hint: 'Начните вводить название',
                  filter: (n) => n.data['template'] == f.linkTemplate,
                ),
        );
        if (picked == null) return;
        change = (n) => n.data[f.key] = picked.id;
      default:
        final used = <String>{
          ...f.options,
          for (final n in vault.inSight)
            if (n.str(f.key).isNotEmpty) n.str(f.key),
        }.toList();
        if (!context.mounted) return;
        final v = await _pickChoice(context, f.label, used);
        if (v == null) return;
        change = (n) => v.isEmpty ? n.data.remove(f.key) : n.data[f.key] = v;
    }
  }
  for (final n in notes) {
    change(n);
    await vault.save(n);
  }
  final entry = logChange(
    vault,
    'Правка «${switch (r) {
      '#color' => 'Цвет',
      '#tags' => 'Теги',
      _ => fields.firstWhere((x) => x.key == r).label,
    }}» сразу у нескольких',
    saved,
  );
  if (!context.mounted) return;
  Toasts.instance.show(
    'Изменено: ${notes.length}',
    action: ToastAction('ОТМЕНИТЬ', () async {
      for (final n in notes) {
        final b = before[n.id]!;
        n.data = b.data;
        n.tags = b.tags;
        await vault.save(n);
      }
      forgetChange(vault, entry);
    }),
  );
}

Future<String?> _pickChoice(
  BuildContext context,
  String label,
  List<String> values,
) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final v in values)
                ActionChip(
                  key: Key('massValue_$v'),
                  label: Text(v),
                  onPressed: () => Navigator.pop(c, v),
                ),
              ActionChip(
                key: const Key('massOwn'),
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Своё'),
                onPressed: () async {
                  final t = await promptText(c, label);
                  if (t != null && t.trim().isNotEmpty && c.mounted) {
                    Navigator.pop(c, t.trim());
                  }
                },
              ),
              ActionChip(
                key: const Key('massClear'),
                avatar: const Icon(Icons.clear, size: 16),
                label: const Text('Очистить'),
                onPressed: () => Navigator.pop(c, ''),
              ),
            ],
          ),
        ],
      ),
    ),
  ),
);

/// Values to add to (or remove from) every note.
Future<({bool add, Set<String> values})?> _pickTags(
  BuildContext context,
  String label,
  List<String> values,
) {
  var add = true;
  final chosen = <String>{};
  final all = [...values];
  return showModalBottomSheet<({bool add, Set<String> values})>(
    context: context,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    label: Text('Добавить', key: Key('massAdd')),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text('Убрать', key: Key('massRemove')),
                  ),
                ],
                selected: {add},
                onSelectionChanged: (s) => set(() => add = s.first),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final v in all)
                    FilterChip(
                      key: Key('massValue_$v'),
                      label: Text(v),
                      selected: chosen.contains(v),
                      onSelected: (on) =>
                          set(() => on ? chosen.add(v) : chosen.remove(v)),
                    ),
                  ActionChip(
                    key: const Key('massOwn'),
                    avatar: const Icon(Icons.add, size: 16),
                    label: const Text('Новое'),
                    onPressed: () async {
                      final t = (await promptText(c, label))?.trim();
                      if (t == null || t.isEmpty) return;
                      set(() {
                        if (!all.contains(t)) all.add(t);
                        chosen.add(t);
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  key: const Key('massApply'),
                  onPressed: chosen.isEmpty
                      ? null
                      : () => Navigator.pop(c, (add: add, values: chosen)),
                  child: Text(add ? 'Добавить всем' : 'Убрать у всех'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 0 = no colour.
Future<int?> _pickColor(BuildContext context) => showModalBottomSheet<int>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            InkWell(
              key: const Key('massColor_none'),
              onTap: () => Navigator.pop(c, 0),
              child: CircleAvatar(
                radius: 18,
                backgroundColor: NColors.panelLight,
                child: const Icon(Icons.block, size: 18),
              ),
            ),
            for (final col in NColors.folderColors)
              InkWell(
                onTap: () => Navigator.pop(c, col.toARGB32()),
                child: CircleAvatar(radius: 18, backgroundColor: col),
              ),
          ],
        ),
      ),
    ),
  ),
);
