import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/profile.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// A character's "Анкета": height, weight, birthday, figure… Only filled
/// lines are shown; "+ Параметр" adds one from ready-made ones or own.
class ProfileView extends StatelessWidget {
  final Node node;
  final bool viewMode;
  const ProfileView({super.key, required this.node, required this.viewMode});

  @override
  Widget build(BuildContext context) {
    final items = node.profile;
    if (viewMode && items.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('profileView'),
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
            'Анкета',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
          for (final (i, e) in items.indexed)
            InkWell(
              key: Key('profile_${e.key}'),
              onTap: viewMode ? null : () => _edit(context, i, e.key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 130,
                      child: Text(
                        e.key,
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        e.value,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('profileAdd'),
                icon: const Icon(Icons.badge_outlined),
                label: const Text('Параметр (рост, вес, день рождения…)'),
                onPressed: () => _add(context),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _add(BuildContext context) async {
    final used = {for (final e in node.profile) e.key};
    final key = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Что добавить в анкету?')),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final p in profilePresets)
                      if (!used.contains(p.key))
                        ActionChip(
                          key: Key('profilePreset_${p.key}'),
                          label: Text(p.key),
                          onPressed: () => Navigator.pop(c, p.key),
                        ),
                    ActionChip(
                      key: const Key('profileOwn'),
                      avatar: const Icon(Icons.add, size: 16),
                      label: const Text('Своё…'),
                      onPressed: () => Navigator.pop(c, ''),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (key == null || !context.mounted) return;
    var k = key;
    if (k.isEmpty) {
      final own = await promptText(
        context,
        'Что это?',
        hint: 'например: любимая еда, оружие',
        ok: 'ДАЛЕЕ',
      );
      k = own?.trim() ?? '';
      if (k.isEmpty || !context.mounted) return;
      final i = node.profile.indexWhere((e) => e.key == k);
      if (i >= 0) return _edit(context, i, k);
    }
    await _edit(context, -1, k);
  }

  Future<void> _edit(BuildContext context, int index, String key) async {
    final vault = context.vault;
    final list = node.profile;
    final r = await showDialog<String>(
      context: context,
      builder: (_) => _ItemDialog(
        label: key,
        initial: index >= 0 ? list[index].value : '',
        preset: profilePreset(key),
        canDelete: index >= 0,
        canMoveUp: index > 0,
      ),
    );
    if (r == null) return;
    if (r == '\u0000up') {
      list.insert(index - 1, list.removeAt(index));
    } else if (r.isEmpty) {
      if (index >= 0) list.removeAt(index);
    } else if (index >= 0) {
      list[index].value = r;
    } else {
      list.add(ProfileItem(key, r));
    }
    node.profile = list;
    // Reminders follow by themselves (the app watches the vault).
    await vault.save(node);
  }
}

class _ItemDialog extends StatefulWidget {
  final String label;
  final String initial;
  final ProfilePreset? preset;
  final bool canDelete;
  final bool canMoveUp;
  const _ItemDialog({
    required this.label,
    required this.initial,
    required this.preset,
    required this.canDelete,
    required this.canMoveUp,
  });

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  late final _value = TextEditingController(text: _plain(widget.initial));

  /// "160 см" is edited as "160" (the unit is shown next to it).
  String _plain(String v) {
    final u = widget.preset?.unit ?? '';
    return u.isNotEmpty && v.endsWith(' $u')
        ? v.substring(0, v.length - u.length - 1)
        : v;
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  String get _result {
    final p = widget.preset;
    return withUnit(_value.text, p?.unit ?? '');
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.preset;
    final birthday = widget.label == birthdayKey;
    final bad =
        birthday &&
        _value.text.trim().isNotEmpty &&
        parseDayMonth(_value.text) == null;
    return AlertDialog(
      title: Text(widget.label),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('profileValue'),
              controller: _value,
              autofocus: true,
              keyboardType: (p?.unit ?? '').isNotEmpty
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : TextInputType.text,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: (p?.hint ?? '').isEmpty ? null : p!.hint,
                suffixText: (p?.unit ?? '').isEmpty ? null : p!.unit,
                helperText: birthday
                    ? (bad
                          ? 'Не понял дату — так она не попадёт в календарь'
                          : 'Попадёт в календарь, напомнит в 9:00')
                    : null,
              ),
            ),
            if ((p?.options ?? const []).isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final o in p!.options)
                    ChoiceChip(
                      key: Key('profileOption_$o'),
                      label: Text(o),
                      selected: _value.text == o,
                      onSelected: (_) => setState(() => _value.text = o),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.canMoveUp)
          IconButton(
            key: const Key('profileUp'),
            tooltip: 'Выше',
            icon: const Icon(Icons.arrow_upward),
            onPressed: () => Navigator.pop(context, '\u0000up'),
          ),
        if (widget.canDelete)
          TextButton(
            key: const Key('profileDelete'),
            onPressed: () => Navigator.pop(context, ''),
            child: const Text(
              'УДАЛИТЬ',
              style: TextStyle(color: NColors.danger),
            ),
          ),
        TextButton(
          key: const Key('profileSave'),
          onPressed: () => Navigator.pop(context, _result),
          child: const Text('СОХРАНИТЬ'),
        ),
      ],
    );
  }
}
