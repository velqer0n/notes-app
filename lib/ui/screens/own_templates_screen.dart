import 'package:material_ui/material_ui.dart';

import '../widgets/keep_typed.dart';
import '../../data/custom_templates.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';
import '../widgets/quiet_builder.dart';

/// Settings → "Свои шаблоны": the list of the user's own note kinds.
class OwnTemplatesScreen extends StatelessWidget {
  const OwnTemplatesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final list = vault.ownTemplates;
        return Scaffold(
          appBar: AppBar(title: const Text('Свои шаблоны')),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('ownTplAdd'),
            onPressed: () => editOwnTemplate(context, null),
            icon: const Icon(Icons.add),
            label: const Text('Новый шаблон'),
          ),
          body: list.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'Свой вид карточек со своими полями: «Покемон», '
                      '«Растение», «Вино»… Новый шаблон появится в меню «+».',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                )
              : ReorderableListView(
                  padding: const EdgeInsets.only(bottom: 88),
                  onReorderItem: (a, b) {
                    final l = [...list];
                    l.insert(b, l.removeAt(a));
                    vault.saveOwnTemplates(l);
                  },
                  children: [
                    for (final t in list)
                      ListTile(
                        key: Key('ownTpl_${t.name}'),
                        leading: Icon(
                          emblemById(t.emblem)?.icon ?? Icons.description,
                          color: Color(t.color ?? 0xFFF5F5F5),
                        ),
                        title: Text(t.name),
                        subtitle: Text(
                          '${_fieldsLabel(t.fields.length)} · '
                          'карточек: ${templateUsage(vault.all, t.id)}',
                        ),
                        onTap: () => editOwnTemplate(context, t),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

String _fieldsLabel(int n) {
  final m10 = n % 10, m100 = n % 100;
  if (m10 == 1 && m100 != 11) return '$n поле';
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return '$n поля';
  return '$n полей';
}

Future<void> editOwnTemplate(BuildContext context, NoteTemplate? t) =>
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => OwnTemplateEditor(template: t)),
    );

class _FieldDraft {
  final String key;
  final TextEditingController label;
  FieldKind kind;
  final TextEditingController options;
  _FieldDraft(this.key, String label, this.kind, List<String> options)
    : label = TextEditingController(text: label),
      options = TextEditingController(text: options.join(', '));

  TemplateField? build() {
    final l = label.text.trim();
    if (l.isEmpty) return null;
    return TemplateField(
      key,
      l,
      kind,
      options: kind == FieldKind.choice || kind == FieldKind.tags
          ? [
              for (final o in options.text.split(','))
                if (o.trim().isNotEmpty) o.trim(),
            ]
          : const [],
      linkTemplate: '',
    );
  }
}

class OwnTemplateEditor extends StatefulWidget {
  final NoteTemplate? template;
  const OwnTemplateEditor({super.key, this.template});

  @override
  State<OwnTemplateEditor> createState() => _OwnTemplateEditorState();
}

class _OwnTemplateEditorState extends State<OwnTemplateEditor> {
  late final _name = TextEditingController(text: widget.template?.name);
  late String _emblem = widget.template?.emblem ?? 'star';
  late int _color =
      widget.template?.color ?? NColors.folderColors[0].toARGB32();
  late final List<_FieldDraft> _fields = [
    for (final f in widget.template?.fields ?? const <TemplateField>[])
      _FieldDraft(f.key, f.label, f.kind, f.options),
  ];
  late final _sections = TextEditingController(
    text: widget.template?.defaultSections.join(', '),
  );

  String _nextKey() {
    final used = {for (final f in _fields) f.key};
    var i = 1;
    while (used.contains('f$i')) {
      i++;
    }
    return 'f$i';
  }

  void _addField([String label = '', FieldKind kind = FieldKind.text]) =>
      setState(() => _fields.add(_FieldDraft(_nextKey(), label, kind, [])));

  /// Copies the fields of a built-in template ("Персонаж" → Имя, Возраст…).
  Future<void> _copyFrom() async {
    final usable = [
      for (final t in templates)
        if (t.fields.any((f) => customFieldKinds.containsKey(f.kind))) t,
    ];
    final picked = await showModalBottomSheet<NoteTemplate>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Взять поля из шаблона')),
            for (final t in usable)
              ListTile(
                key: Key('copyFrom_${t.id}'),
                title: Text(t.name),
                subtitle: Text(
                  t.fields
                      .where((f) => customFieldKinds.containsKey(f.kind))
                      .map((f) => f.label)
                      .join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(c, t),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    setState(() {
      for (final f in picked.fields) {
        if (!customFieldKinds.containsKey(f.kind) || f.secret) continue;
        _fields.add(_FieldDraft(_nextKey(), f.label, f.kind, f.options));
      }
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showSnack(context, 'Назовите шаблон');
      return;
    }
    final vault = context.vault;
    final t = NoteTemplate(
      id: widget.template?.id ?? newTemplateId(),
      name: name,
      titleHint: name,
      contentHint: 'Заметки',
      emblem: _emblem,
      color: _color,
      defaultSections: [
        for (final s in _sections.text.split(','))
          if (s.trim().isNotEmpty) s.trim(),
      ],
      fields: _fields.map((f) => f.build()).whereType<TemplateField>().toList(),
    );
    final list = [...vault.ownTemplates];
    final i = list.indexWhere((x) => x.id == t.id);
    if (i >= 0) {
      list[i] = t;
    } else {
      list.add(t);
    }
    await vault.saveOwnTemplates(list);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final vault = context.vault;
    final t = widget.template!;
    final used = templateUsage(vault.all, t.id);
    final ok = await confirm(
      context,
      'Удалить шаблон «${t.name}»?',
      message: used == 0
          ? null
          : 'Карточки ($used) останутся обычными заметками, '
                'их поля перестанут показываться.',
      ok: 'УДАЛИТЬ',
      danger: true,
    );
    if (!ok || !mounted) return;
    await vault.saveOwnTemplates([
      for (final x in vault.ownTemplates)
        if (x.id != t.id) x,
    ]);
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _name.dispose();
    _sections.dispose();
    for (final f in _fields) {
      f.label.dispose();
      f.options.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Color(_color);
    return KeepTyped(
      entered: () => [
        _name.text,
        _emblem,
        _color,
        _sections.text,
        for (final f in _fields)
          '${f.key}${f.kind}${f.label.text}|${f.options.text}',
      ].join('|'),
      onSave: _save,
      texts: () => [
        _name.text,
        _sections.text,
        for (final f in _fields) f.label.text,
      ],
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.template == null ? 'Новый шаблон' : 'Шаблон'),
          actions: [
            if (widget.template != null)
              IconButton(
                key: const Key('ownTplDelete'),
                tooltip: 'Удалить',
                icon: const Icon(Icons.delete_outline),
                onPressed: _delete,
              ),
            TextButton(
              key: const Key('ownTplSave'),
              onPressed: _save,
              child: const Text('ГОТОВО'),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          children: [
            Row(
              children: [
                Icon(
                  emblemById(_emblem)?.icon ?? Icons.description,
                  color: color,
                  size: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const Key('ownTplName'),
                    controller: _name,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Название',
                      hintText: 'Покемон, растение, вино…',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final e in emblems)
                    IconButton(
                      key: Key('ownTplIcon_${e.id}'),
                      tooltip: e.label,
                      isSelected: e.id == _emblem,
                      icon: Icon(
                        e.icon,
                        color: e.id == _emblem ? color : NColors.textDim,
                      ),
                      onPressed: () => setState(() => _emblem = e.id),
                    ),
                ],
              ),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in NColors.folderColors)
                  GestureDetector(
                    key: Key('ownTplColor_${c.toARGB32()}'),
                    onTap: () => setState(() => _color = c.toARGB32()),
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: c,
                      child: c.toARGB32() == _color
                          ? const Icon(
                              Icons.check,
                              size: 16,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Expanded(
                  child: Text('Поля', style: TextStyle(fontSize: 16)),
                ),
                TextButton.icon(
                  key: const Key('ownTplCopy'),
                  onPressed: _copyFrom,
                  icon: const Icon(Icons.content_copy, size: 18),
                  label: const Text('Взять из…'),
                ),
              ],
            ),
            for (var i = 0; i < _fields.length; i++) _fieldCard(i),
            OutlinedButton.icon(
              key: const Key('ownTplAddField'),
              onPressed: _addField,
              icon: const Icon(Icons.add),
              label: const Text('Добавить поле'),
            ),
            const SizedBox(height: 20),
            TextField(
              key: const Key('ownTplSections'),
              controller: _sections,
              decoration: const InputDecoration(
                labelText: 'Разделы в новой карточке (через запятую)',
                hintText: 'Внешность, История',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fieldCard(int i) {
    final f = _fields[i];
    final withOptions = f.kind == FieldKind.choice || f.kind == FieldKind.tags;
    return Card(
      key: Key('ownField_$i'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: Key('ownFieldLabel_$i'),
                    controller: f.label,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      hintText: 'Название поля',
                      border: InputBorder.none,
                    ),
                  ),
                ),
                IconButton(
                  key: Key('ownFieldUp_$i'),
                  tooltip: 'Выше',
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  onPressed: i == 0
                      ? null
                      : () => setState(() {
                          _fields.insert(i - 1, _fields.removeAt(i));
                        }),
                ),
                IconButton(
                  key: Key('ownFieldDelete_$i'),
                  tooltip: 'Убрать',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => setState(() => _fields.removeAt(i)),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: PopupMenuButton<FieldKind>(
                key: Key('ownFieldKind_$i'),
                initialValue: f.kind,
                onSelected: (k) => setState(() => f.kind = k),
                itemBuilder: (_) => [
                  for (final e in customFieldKinds.entries)
                    PopupMenuItem(
                      key: Key('ownFieldKind_${i}_${e.key.name}'),
                      value: e.key,
                      child: Text(e.value),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_kindIcon(f.kind), size: 18, color: NColors.textDim),
                      const SizedBox(width: 8),
                      Text(
                        customFieldKinds[f.kind] ?? '',
                        style: TextStyle(color: NColors.textDim),
                      ),
                      Icon(Icons.arrow_drop_down, color: NColors.textDim),
                    ],
                  ),
                ),
              ),
            ),
            if (withOptions)
              TextField(
                key: Key('ownFieldOptions_$i'),
                controller: f.options,
                decoration: InputDecoration(
                  hintText: f.kind == FieldKind.choice
                      ? 'Варианты через запятую'
                      : 'Подсказки через запятую (можно пусто)',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

IconData _kindIcon(FieldKind k) => switch (k) {
  FieldKind.longText => Icons.notes,
  FieldKind.number => Icons.pin,
  FieldKind.rating => Icons.star_outline,
  FieldKind.choice => Icons.radio_button_checked,
  FieldKind.tags => Icons.sell_outlined,
  FieldKind.checklist => Icons.checklist,
  FieldKind.date => Icons.event,
  FieldKind.link => Icons.link,
  _ => Icons.short_text,
};
