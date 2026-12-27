import 'package:material_ui/material_ui.dart';

import 'keep_typed.dart';
import '../../data/episodes.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../theme.dart';

/// Forms, transformations and power levels of a character, in order:
/// "База → Режим мудреца (7) → Режим Курамы (9)".
class FormsView extends StatelessWidget {
  final Node node;
  final bool viewMode;
  const FormsView({super.key, required this.node, required this.viewMode});

  @override
  Widget build(BuildContext context) {
    final forms = node.forms;
    if (viewMode && forms.isEmpty) return const SizedBox.shrink();
    final accent = context.accent;
    return Container(
      key: const Key('formsView'),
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
            'Формы и уровень силы',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
          for (final (i, f) in forms.indexed)
            InkWell(
              key: Key('form_$i'),
              onTap: viewMode ? null : () => _edit(context, i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: accent, width: 1.5),
                      ),
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(color: accent, fontSize: 12),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(f.name),
                          if (f.when.isNotEmpty || f.note.isNotEmpty)
                            Text(
                              [
                                f.when,
                                f.note,
                              ].where((x) => x.isNotEmpty).join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: NColors.textDim,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (f.level > 0) ...[
                      SizedBox(
                        width: 70,
                        height: 6,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: f.level / 10,
                            color: accent,
                            backgroundColor: NColors.background,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 28,
                        child: Text(
                          '${f.level}',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addForm'),
                icon: const Icon(Icons.bolt),
                label: const Text('Форма / трансформация'),
                onPressed: () => _edit(context, -1),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, int index) async {
    final vault = context.vault;
    final list = node.forms;
    final r = await showDialog<PowerForm>(
      context: context,
      builder: (_) => _FormDialog(
        initial: index >= 0 ? list[index] : PowerForm(),
        canDelete: index >= 0,
        canMoveUp: index > 0,
      ),
    );
    if (r == null) return;
    if (r.name == '\u0000up' && index > 0) {
      final f = list.removeAt(index);
      list.insert(index - 1, f);
    } else if (r.name.isEmpty) {
      if (index >= 0) list.removeAt(index);
    } else if (index >= 0) {
      list[index] = r;
    } else {
      list.add(r);
    }
    node.forms = list;
    await vault.save(node);
  }
}

class _FormDialog extends StatefulWidget {
  final PowerForm initial;
  final bool canDelete;
  final bool canMoveUp;
  const _FormDialog({
    required this.initial,
    required this.canDelete,
    required this.canMoveUp,
  });

  @override
  State<_FormDialog> createState() => _FormDialogState();
}

class _FormDialogState extends State<_FormDialog> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _when = TextEditingController(text: widget.initial.when);
  late final _note = TextEditingController(text: widget.initial.note);
  late int _level = widget.initial.level;

  @override
  void dispose() {
    _name.dispose();
    _when.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(
    context,
    PowerForm(
      name: _name.text.trim(),
      when: _when.text.trim(),
      note: _note.text.trim(),
      level: _level,
    ),
  );

  @override
  Widget build(BuildContext context) => KeepTyped(
    entered: () => '${_name.text}|${_when.text}|${_note.text}|$_level',
    onSave: _save,
    texts: () => [_name.text, _when.text, _note.text],
    child: AlertDialog(
      title: const Text('Форма'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('formName'),
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Название',
                hintText: 'База, вторая форма, банкай…',
              ),
            ),
            TextField(
              key: const Key('formWhen'),
              controller: _when,
              decoration: const InputDecoration(
                labelText: 'Когда появилась',
                hintText: 'серия 120, после тренировки',
              ),
            ),
            TextField(
              key: const Key('formNote'),
              controller: _note,
              decoration: const InputDecoration(labelText: 'Что даёт'),
            ),
            const SizedBox(height: 12),
            Text(
              _level == 0 ? 'Сила: не указана' : 'Сила: $_level из 10',
              style: TextStyle(color: NColors.textDim),
            ),
            Slider(
              key: const Key('formLevel'),
              value: _level.toDouble(),
              max: 10,
              divisions: 10,
              label: '$_level',
              onChanged: (v) => setState(() => _level = v.round()),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.canMoveUp)
          IconButton(
            key: const Key('formUp'),
            tooltip: 'Выше',
            icon: const Icon(Icons.arrow_upward),
            onPressed: () =>
                Navigator.pop(context, PowerForm(name: '\u0000up')),
          ),
        if (widget.canDelete)
          TextButton(
            key: const Key('formDelete'),
            onPressed: () => Navigator.pop(context, PowerForm()),
            child: const Text(
              'УДАЛИТЬ',
              style: TextStyle(color: NColors.danger),
            ),
          ),
        TextButton(
          key: const Key('formSave'),
          onPressed: _save,
          child: const Text('СОХРАНИТЬ'),
        ),
      ],
    ),
  );
}
