import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/orgs.dart';
import '../../data/relations.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart' show showSnack;
import '../navigation.dart';
import '../theme.dart';
import '../widgets/org_tree.dart';
import '../widgets/quiet_builder.dart';

Future<void> openOrgSort(BuildContext context, Node title) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => OrgSortScreen(titleId: title.id)),
);

/// «Разложить по организациям»: the characters of a title, put into its
/// organisations (and their subdivisions) a few at a time.
class OrgSortScreen extends StatefulWidget {
  final String titleId;
  const OrgSortScreen({super.key, required this.titleId});

  @override
  State<OrgSortScreen> createState() => _OrgSortScreenState();
}

class _OrgSortScreenState extends State<OrgSortScreen> {
  final Set<String> _sel = {};
  bool _onlyFree = true;
  String _q = '';

  // Suggestions from descriptions, worked out once per change of notes.
  OrgIndex? _sugFor;
  final Map<String, List<Node>> _sug = {};

  List<Node> _suggest(Node c, List<Node> groups, OrgIndex index) {
    if (!identical(_sugFor, index)) {
      _sugFor = index;
      _sug.clear();
    }
    return _sug.putIfAbsent(c.id, () => suggestGroups(c, groups, index));
  }

  Future<void> _assign(List<Node> chars, Node g, {bool picked = true}) async {
    final vault = context.vault;
    final index = vault.orgIndex();
    final todo = [
      for (final c in chars)
        if (c.id != g.id && !index.groupsOf(c).any((m) => m.group.id == g.id))
          c,
    ];
    if (picked) setState(_sel.clear);
    if (todo.isEmpty) {
      showSnack(context, 'Уже в «${g.displayTitle}»');
      return;
    }
    final saved = vault.remember([for (final c in todo) c.id]);
    for (final c in todo) {
      await vault.addRelation(c, 'member', g);
    }
    if (mounted) {
      undoToast(context, '«${g.displayTitle}»: +${todo.length}', saved);
    }
  }

  Future<void> _newOrg(Node title, List<(Node, int)> flat) async {
    final r = await showDialog<(String, String?)>(
      context: context,
      builder: (_) => _NewOrgDialog(flat: flat, picked: _sel.length),
    );
    if (r == null || !mounted) return;
    final (text, parent) = r;
    final vault = context.vault;
    final g = await vault.createNode(
      NodeType.note,
      title.parentId,
      title: text,
      template: 'group',
    );
    g.data['sourceId'] = title.id;
    await vault.save(g);
    final p = parent == null ? null : vault.get(parent);
    if (p != null) await vault.addRelation(g, 'partOf', p);
    if (!mounted) return;
    final chosen = [for (final id in _sel) ?vault.get(id)];
    if (chosen.isNotEmpty) {
      await _assign(chosen, g);
    } else {
      showSnack(context, 'Создано «$text»');
    }
  }

  Future<void> _editMembership(Membership m, OrgIndex index) async {
    final vault = context.vault;
    final r = await showModalBottomSheet<(String, String, bool)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _MembershipSheet(m: m, path: index.pathOf(m.group)),
    );
    if (r == null) return;
    final (action, text, former) = r;
    if (action == 'remove') {
      await vault.removeRelation(m.ownerId, m.relationId);
    } else if (action == 'save') {
      await vault.updateRelation(m.ownerId, m.relationId, (x) {
        x.role = text;
        x.former = former;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final title = vault.get(widget.titleId);
        if (title == null) {
          return Scaffold(appBar: AppBar());
        }
        final chars = vault.workCharacters(title);
        final index = vault.orgIndex();
        final groups = index.groupsOfWork(vault.groupsOf(title.id), chars);
        final flat = index.flatten(groups);
        final free = [
          for (final c in chars)
            if (!index.inAny(c)) c,
        ];
        final q = _q.trim().toLowerCase();
        final shown = [
          for (final c in _onlyFree ? free : chars)
            if (q.isEmpty || c.displayTitle.toLowerCase().contains(q)) c,
        ];
        _sel.removeWhere((id) => !chars.any((c) => c.id == id));
        final sug = {
          for (final c in shown)
            if (_suggest(c, groups, index) case final l when l.isNotEmpty)
              c.id: l,
        };
        final sugCount = sug.values.fold<int>(0, (a, l) => a + l.length);

        return Scaffold(
          appBar: AppBar(
            title: const Text('Разложить по организациям'),
            actions: [
              if (shown.isNotEmpty)
                IconButton(
                  key: const Key('sortSelectAll'),
                  tooltip: shown.every((c) => _sel.contains(c.id))
                      ? 'Снять выбор'
                      : 'Выбрать всех',
                  icon: const Icon(Icons.select_all),
                  onPressed: () => setState(() {
                    if (shown.every((c) => _sel.contains(c.id))) {
                      _sel.clear();
                    } else {
                      _sel.addAll(shown.map((c) => c.id));
                    }
                  }),
                ),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: NColors.panel,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _sel.isEmpty
                          ? 'Отметьте персонажей, затем нажмите организацию'
                          : 'Выбрано: ${_sel.length} — нажмите организацию',
                      key: const Key('sortHint'),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _sel.isEmpty ? NColors.textDim : NColors.yellow,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(context).size.height * 0.28,
                      ),
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final (g, d) in flat)
                              ActionChip(
                                key: Key('sortOrg_${g.id}'),
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(
                                  d == 0
                                      ? Icons.folder_shared
                                      : Icons.subdirectory_arrow_right,
                                  size: 16,
                                  color: NColors.yellow,
                                ),
                                tooltip: index.pathOf(g),
                                label: Text(
                                  '${g.displayTitle} · '
                                  '${index.allMemberIds(g).length}',
                                ),
                                onPressed: () {
                                  final chosen = [
                                    for (final c in chars)
                                      if (_sel.contains(c.id)) c,
                                  ];
                                  if (chosen.isEmpty) {
                                    showSnack(
                                      context,
                                      'Сначала отметьте персонажей',
                                    );
                                    return;
                                  }
                                  _assign(chosen, g);
                                },
                              ),
                            ActionChip(
                              key: const Key('sortNewOrg'),
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(Icons.add, size: 16),
                              label: const Text('Организация'),
                              onPressed: () => _newOrg(title, flat),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                child: Wrap(
                  spacing: 6,
                  children: [
                    ChoiceChip(
                      key: const Key('sortFree'),
                      label: Text('Без организации (${free.length})'),
                      selected: _onlyFree,
                      onSelected: (_) => setState(() => _onlyFree = true),
                    ),
                    ChoiceChip(
                      key: const Key('sortAll'),
                      label: Text('Все (${chars.length})'),
                      selected: !_onlyFree,
                      onSelected: (_) => setState(() => _onlyFree = false),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                child: TextField(
                  key: const Key('sortSearch'),
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Поиск по имени',
                  ),
                  onChanged: (v) => setState(() => _q = v),
                ),
              ),
              if (sugCount > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 4, 0),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.lightbulb_outline,
                        size: 18,
                        color: NColors.yellow,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Из описаний: $sugCount',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: NColors.textDim,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const Key('sortAcceptAll'),
                        onPressed: () async {
                          final all = [
                            for (final c in shown)
                              if (sug[c.id] case final l?)
                                for (final g in l) (c, g),
                          ];
                          final saved = vault.remember({
                            for (final (c, _) in all) c.id,
                          });
                          for (final (c, g) in all) {
                            await vault.addRelation(c, 'member', g);
                          }
                          if (context.mounted) {
                            undoToast(
                              context,
                              'Разложено по подсказкам: ${all.length}',
                              saved,
                            );
                          }
                        },
                        child: const Text('Принять все'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: shown.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            chars.isEmpty
                                ? 'У тайтла пока нет персонажей'
                                : _onlyFree && q.isEmpty
                                ? 'Все персонажи разложены 🎉'
                                : 'Никого не найдено',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: NColors.textDim),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final c = shown[i];
                          final sel = _sel.contains(c.id);
                          final mine = index.groupsOf(c);
                          return InkWell(
                            key: Key('sortChar_${c.id}'),
                            onTap: () => setState(() {
                              if (!_sel.remove(c.id)) _sel.add(c.id);
                            }),
                            onLongPress: () => openNode(context, c),
                            child: Container(
                              color: sel
                                  ? NColors.yellow.withValues(alpha: 0.12)
                                  : null,
                              padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Checkbox(
                                    value: sel,
                                    onChanged: (_) => setState(() {
                                      if (!_sel.remove(c.id)) _sel.add(c.id);
                                    }),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: OrgAvatar(node: c, vault: vault),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 6,
                                          ),
                                          child: Text(
                                            c.displayTitle,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (mine.isNotEmpty ||
                                            sug[c.id] != null)
                                          Wrap(
                                            spacing: 4,
                                            runSpacing: 2,
                                            children: [
                                              for (final m in mine)
                                                InputChip(
                                                  key: Key(
                                                    'sortMem_${c.id}_${m.group.id}',
                                                  ),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  label: Text(
                                                    m.label.isEmpty
                                                        ? m.group.displayTitle
                                                        : '${m.group.displayTitle} · ${m.label}',
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                  onPressed: () =>
                                                      _editMembership(m, index),
                                                ),
                                              for (final g
                                                  in sug[c.id] ??
                                                      const <Node>[])
                                                ActionChip(
                                                  key: Key(
                                                    'sortSug_${c.id}_${g.id}',
                                                  ),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  avatar: const Icon(
                                                    Icons.add,
                                                    size: 14,
                                                  ),
                                                  tooltip: 'Найдено в описании',
                                                  label: Text(
                                                    '${g.displayTitle}?',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: NColors.textDim,
                                                    ),
                                                  ),
                                                  onPressed: () => _assign(
                                                    [c],
                                                    g,
                                                    picked: false,
                                                  ),
                                                ),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

const _roleChips = [
  'капитан',
  'лейтенант',
  '3-й офицер',
  '5-й офицер',
  'председатель',
  'вице-председатель',
  'секретарь',
  'казначей',
  'лидер клана',
  ...orgRoles,
];

class _NewOrgDialog extends StatefulWidget {
  final List<(Node, int)> flat;
  final int picked;
  const _NewOrgDialog({required this.flat, required this.picked});

  @override
  State<_NewOrgDialog> createState() => _NewOrgDialogState();
}

class _NewOrgDialogState extends State<_NewOrgDialog> {
  final _name = TextEditingController();
  String? _parent;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _ok() {
    final t = _name.text.trim();
    if (t.isEmpty) return;
    Navigator.pop(context, (t, _parent));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Новая организация'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('newOrgName'),
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Название',
              hintText: 'Например: 11 отряд',
            ),
            onSubmitted: (_) => _ok(),
          ),
          if (widget.flat.isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              key: const Key('newOrgParent'),
              initialValue: _parent,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Входит в'),
              items: [
                const DropdownMenuItem(value: null, child: Text('—')),
                for (final (g, d) in widget.flat)
                  DropdownMenuItem(
                    value: g.id,
                    child: Text(
                      '${'   ' * d}${g.displayTitle}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _parent = v),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        key: const Key('newOrgOk'),
        onPressed: _ok,
        child: Text(
          widget.picked == 0
              ? 'Создать'
              : 'Создать и добавить (${widget.picked})',
        ),
      ),
    ],
  );
}

/// Role in an organisation, in the past or now, or out of it.
class _MembershipSheet extends StatefulWidget {
  final Membership m;
  final String path;
  const _MembershipSheet({required this.m, required this.path});

  @override
  State<_MembershipSheet> createState() => _MembershipSheetState();
}

class _MembershipSheetState extends State<_MembershipSheet> {
  late final _role = TextEditingController(text: widget.m.role);
  late bool _former = widget.m.former;

  @override
  void dispose() {
    _role.dispose();
    super.dispose();
  }

  void _done(String action) =>
      Navigator.pop(context, (action, _role.text.trim(), _former));

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.m.member.displayTitle} — ${widget.path}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('memRole'),
            controller: _role,
            decoration: const InputDecoration(
              labelText: 'Роль',
              hintText: 'капитан, лейтенант, 3-й офицер…',
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final x in _roleChips)
                ActionChip(
                  label: Text(x),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _role.text = x),
                ),
            ],
          ),
          SwitchListTile(
            key: const Key('memFormer'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Бывший участник'),
            value: _former,
            onChanged: (v) => setState(() => _former = v),
          ),
          Row(
            children: [
              TextButton.icon(
                key: const Key('memRemove'),
                icon: const Icon(Icons.person_remove),
                label: const Text('Убрать'),
                onPressed: () => _done('remove'),
              ),
              const Spacer(),
              FilledButton(
                key: const Key('memSave'),
                onPressed: () => _done('save'),
                child: const Text('Сохранить'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
