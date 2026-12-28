import 'package:material_ui/material_ui.dart';

import '../../data/folder_rules.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../screens/bodies/template_body.dart' show tagDialog;
import '../theme.dart';
import '../widgets/title_picker.dart';

/// Said in one line: «Рецепт · #ужин · из «Наруто»».
String rulesWords(Vault v, FolderRules r) => [
  if (r.plus == '')
    '«+» открывает меню'
  else if (createOptionByKey(r.plus ?? '') case final o?)
    '«+»: ${o.label}',
  for (final t in r.tags) '#$t',
  if (v.get(r.title) case final t?) 'из «${t.displayTitle}»',
  if (r.group.isNotEmpty) 'группа «${r.group}»',
].join(' · ');

/// What new records of [folder] are and get by themselves; null = left as
/// it was.
Future<FolderRules?> askFolderRules(
  BuildContext context,
  Node folder,
  FolderRules now,
) => showModalBottomSheet<FolderRules>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _RulesSheet(folder: folder, rules: now),
);

class _RulesSheet extends StatefulWidget {
  final Node folder;
  final FolderRules rules;
  const _RulesSheet({required this.folder, required this.rules});
  @override
  State<_RulesSheet> createState() => _RulesSheetState();
}

class _RulesSheetState extends State<_RulesSheet> {
  late FolderRules _r = widget.rules;

  Future<void> _plus(FolderRules above) async {
    final up = createOptionByKey(above.plus ?? '');
    final picked = await showModalBottomSheet<(String?,)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) {
        Widget line(
          String key,
          String? v,
          IconData icon,
          Color? color,
          String t,
        ) => ListTile(
          key: Key('plus_$key'),
          dense: true,
          leading: Icon(icon, color: color),
          title: Text(t),
          trailing: _r.plus == v ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(c, (v,)),
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                line(
                  'menu',
                  up == null ? null : '',
                  Icons.apps,
                  NColors.textDim,
                  'Меню выбора, как обычно',
                ),
                if (up != null)
                  line(
                    'above',
                    null,
                    up.icon,
                    up.color,
                    'Как в папке выше: ${up.label}',
                  ),
                for (final o in allCreateOptions())
                  if (o.type != NodeType.folder && o.template != 'smart')
                    line(o.key, o.key, o.icon, o.color, o.label),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null) {
      setState(() => _r = _r.copyWith(plus: () => picked.$1));
    }
  }

  Future<void> _tags() async {
    final v = context.vault;
    final t = await tagDialog(
      context,
      title: 'Теги новых записей',
      options: {for (final n in v.all) ...n.tags},
      current: _r.tags,
    );
    if (t != null) setState(() => _r = _r.copyWith(tags: t));
  }

  Future<void> _title() async {
    final n = await showDialog<Node>(
      context: context,
      builder: (_) => TitlePickerDialog(
        vault: context.vault,
        near: Node(id: '', type: NodeType.note, parentId: widget.folder.id),
      ),
    );
    if (n != null) setState(() => _r = _r.copyWith(title: () => n.id));
  }

  Future<void> _group() async {
    final v = context.vault;
    final t = await tagDialog(
      context,
      title: 'Группа / франшиза',
      options: {
        for (final n in v.all)
          if (!n.isTrashed && n.str('franchise').isNotEmpty) n.str('franchise'),
      },
      current: [if (_r.group.isNotEmpty) _r.group],
    );
    if (t == null) return;
    // One group: the one just added.
    final now = t.where((x) => x != _r.group).firstOrNull ?? t.firstOrNull;
    setState(() => _r = _r.copyWith(group: now ?? ''));
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final above = rulesIn(v, widget.folder.parentId);
    final option = createOptionByKey(_r.plus ?? above.plus ?? '');
    Widget line(
      String key,
      IconData icon,
      String title,
      String mine,
      String up,
      VoidCallback onTap,
      VoidCallback? onClear,
    ) => ListTile(
      key: Key('rule_$key'),
      leading: Icon(icon, color: NColors.textDim),
      title: Text(title),
      subtitle: Text(
        mine.isNotEmpty
            ? mine
            : up.isNotEmpty
            ? '$up — от папки выше'
            : 'не задано',
        style: TextStyle(color: mine.isEmpty ? NColors.textDim : null),
      ),
      trailing: mine.isEmpty || onClear == null
          ? null
          : IconButton(
              key: Key('ruleClear_$key'),
              tooltip: 'Убрать',
              icon: const Icon(Icons.close, size: 20),
              onPressed: onClear,
            ),
      onTap: onTap,
    );
    String name(String? id) => v.get(id)?.displayTitle ?? '';
    String tags(List<String> t) => t.map((x) => '#$x').join(' ');
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'Новые записи в «${widget.folder.displayTitle}»',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Действует и в папках внутри. То, что уже записано, '
                'не меняется.',
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            ),
            ListTile(
              key: const Key('rule_plus'),
              leading: Icon(
                option?.icon ?? Icons.add,
                color: option?.color ?? NColors.textDim,
              ),
              title: const Text('Кнопка «+» создаёт'),
              subtitle: Text(
                option == null
                    ? 'спрашивает, что создать'
                    : '${option.label}'
                          '${_r.plus == null ? ' — от папки выше' : ''}. '
                          'Подержать «+» — всё меню',
              ),
              onTap: () => _plus(above),
            ),
            line(
              'tags',
              Icons.label_outline,
              'Теги',
              tags(_r.tags),
              tags(above.tags),
              _tags,
              () => setState(() => _r = _r.copyWith(tags: const [])),
            ),
            line(
              'title',
              Icons.movie_outlined,
              'Тайтл — персонажам, событиям, техникам…',
              name(_r.title),
              name(above.title),
              _title,
              () => setState(() => _r = _r.copyWith(title: () => null)),
            ),
            line(
              'group',
              Icons.public,
              'Вселенная (группа) — аниме, манге, книгам',
              _r.group,
              above.group,
              _group,
              () => setState(() => _r = _r.copyWith(group: '')),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                key: const Key('rulesDone'),
                onPressed: () => Navigator.pop(context, _r),
                child: const Text('Готово'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
