import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/relations.dart';
import '../../data/suggest.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../screens/graph_screen.dart';
import '../theme.dart';
import 'attachments_view.dart' show NotePickerDialog;
import 'note_multi_picker.dart';
import 'item_tile.dart' show CoverIcon;

Color relColor(RelGroup g) => switch (g) {
  RelGroup.family => const Color(0xFFEF9A9A),
  RelGroup.org => const Color(0xFF90CAF9),
  RelGroup.social => const Color(0xFFA5D6A7),
  RelGroup.hostile => const Color(0xFFFFAB91),
  RelGroup.other => const Color(0xFFCE93D8),
};

/// "Связи": family, organisations, teachers, enemies… grouped by kind.
class RelationsView extends StatelessWidget {
  final Node node;
  final bool viewMode;

  /// Kinds already shown elsewhere (e.g. members in the organisation hub).
  final Set<String> hideKinds;
  const RelationsView({
    super.key,
    required this.node,
    required this.viewMode,
    this.hideKinds = const {},
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final rels = vault
        .relationsOf(node)
        .where((r) => !hideKinds.contains(r.kind.id))
        .toList();
    if (rels.isEmpty && viewMode) return const SizedBox.shrink();
    final groups = <String, List<RelView>>{};
    // Order of the kinds list = order on screen.
    rels.sort((a, b) {
      final c = relTypes
          .indexWhere((t) => t.id == a.kind.id)
          .compareTo(relTypes.indexWhere((t) => t.id == b.kind.id));
      return c != 0 ? c : a.other.displayTitle.compareTo(b.other.displayTitle);
    });
    for (final r in rels) {
      groups.putIfAbsent(r.header, () => []).add(r);
    }
    return Container(
      key: const Key('relations'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 4),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Связи',
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
              if (rels.isNotEmpty)
                TextButton.icon(
                  key: const Key('openGraph'),
                  icon: const Icon(Icons.hub, size: 18),
                  label: const Text('Граф'),
                  onPressed: () => openGraph(context, node),
                ),
            ],
          ),
          for (final e in groups.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 2),
              child: Text(
                e.key,
                style: TextStyle(
                  color: relColor(e.value.first.kind.group),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final r in e.value) _RelChip(view: r, node: node),
              ],
            ),
          ],
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addRelation'),
                icon: const Icon(Icons.add_link),
                label: const Text('Связь (семья, клан, учитель, враг…)'),
                onPressed: () => addRelationFlow(context, node),
              ),
            ),
        ],
      ),
    );
  }
}

class _RelChip extends StatelessWidget {
  final RelView view;
  final Node node;
  const _RelChip({required this.view, required this.node});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Material(
      color: NColors.panelLight,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        key: Key('rel_${view.other.displayTitle}'),
        borderRadius: BorderRadius.circular(20),
        onTap: () => openNode(context, view.other),
        onLongPress: () => _menu(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 3, 12, 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 30,
                height: 30,
                child: FittedBox(
                  child: CoverIcon(node: view.other, vault: vault),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    text: view.other.displayTitle,
                    children: [
                      if (view.note.isNotEmpty)
                        TextSpan(
                          text: '  ${view.note}',
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context) async {
    final vault = context.vault;
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('${view.other.displayTitle} — ${view.label}'),
              subtitle: view.note.isEmpty ? null : Text(view.note),
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text('Открыть'),
              onTap: () => Navigator.pop(c, 'open'),
            ),
            ListTile(
              key: const Key('relNote'),
              leading: const Icon(Icons.edit_note),
              title: const Text('Уточнение (старший, бывший…)'),
              onTap: () => Navigator.pop(c, 'note'),
            ),
            ListTile(
              key: const Key('relRemove'),
              leading: const Icon(Icons.link_off, color: NColors.danger),
              title: const Text(
                'Убрать связь',
                style: TextStyle(color: NColors.danger),
              ),
              onTap: () => Navigator.pop(c, 'remove'),
            ),
          ],
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    switch (r) {
      case 'open':
        await openNode(context, view.other);
      case 'note':
        final t = await promptText(
          context,
          'Уточнение',
          initial: view.note,
          hint: 'например: старший брат, бывший член',
        );
        if (t != null) {
          await vault.setRelationNote(view.ownerId, view.relationId, t);
        }
      case 'remove':
        await vault.removeRelation(view.ownerId, view.relationId);
    }
  }
}

/// What to create when the other note does not exist yet.
(NodeType, String?) _createKind(Node owner, String type) {
  if (const {'member', 'leads'}.contains(type)) return (NodeType.note, 'group');
  if (type == 'technique') return (NodeType.note, 'technique');
  if (type == 'livesIn') return (NodeType.note, 'location');
  if (type == 'usedBy' || type == 'resident') {
    return (NodeType.note, 'character');
  }
  if (owner.type == NodeType.person) return (NodeType.person, null);
  if (owner.data['template'] == 'character' ||
      owner.data['template'] == 'group') {
    return (NodeType.note, 'character');
  }
  return (NodeType.note, null);
}

/// Asks what kind of relation, with whom, and an optional note.
/// Adds a relation on [node]. With [other] given (a note dropped onto
/// another), only the kind is asked.
Future<void> addRelationFlow(
  BuildContext context,
  Node node, {
  String? type,
  Node? other,
}) async {
  final vault = context.vault;
  type ??= await _pickType(
    context,
    other == null
        ? 'Кто это для этой заметки?'
        : 'Кем «${other.displayTitle}» приходится «${node.displayTitle}»?',
  );
  if (type == null || !context.mounted) return;
  var label = '', inverse = '';
  if (type == 'custom') {
    final l = await promptText(
      context,
      'Кем приходится?',
      hint: 'например: напарник, создатель, призыв',
    );
    if (l == null || l.trim().isEmpty || !context.mounted) return;
    label = l.trim();
    final inv = await promptText(
      context,
      'А наоборот? (необязательно)',
      hint: 'если связь не взаимная, например: «призыватель»',
      ok: 'ДАЛЕЕ',
    );
    inverse = inv?.trim() ?? '';
    if (!context.mounted) return;
  }
  final (createType, createTemplate) = _createKind(node, type);
  other ??= await showDialog<Node>(
    context: context,
    builder: (_) => NotePickerDialog(
      vault: vault,
      exclude: node.id,
      hint: 'Кто / что? Начните вводить имя',
      filter: (n) => fitsRelation(node, type!, n),
      rank: (n) => suggestScore(vault, node, n),
      allowCreate: true,
      createType: createType,
      createTemplate: createTemplate,
      createIn: node.parentId,
    ),
  );
  if (other == null || !context.mounted) return;
  try {
    final r = await vault.addRelation(
      node,
      type,
      other,
      label: label,
      inverseLabel: inverse,
    );
    if (!context.mounted) return;
    if (r == null) {
      showSnack(context, 'Такая связь уже есть');
      return;
    }
    final kind = relType(type);
    showSnack(
      context,
      '${other.displayTitle} — ${type == 'custom' ? label : kind.single}',
    );
  } on VaultException catch (e) {
    if (context.mounted) showSnack(context, e.message);
  }
}

Future<String?> _pickType(BuildContext context, String question) {
  Widget group(BuildContext c, String title, List<String> ids) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Text(title, style: TextStyle(color: NColors.textDim)),
      ),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final id in ids)
            ActionChip(
              key: Key('relType_$id'),
              side: BorderSide(color: relColor(relType(id).group)),
              label: Text(_typeLabel(id)),
              onPressed: () => Navigator.pop(c, id),
            ),
        ],
      ),
    ],
  );
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(question, style: const TextStyle(fontSize: 16)),
            group(c, 'Семья', [
              'parent',
              'child',
              'sibling',
              'spouse',
              'relative',
            ]),
            group(c, 'Организации и кланы', [
              'member',
              'hasMember',
              'leader',
              'leads',
            ]),
            group(c, 'Отношения', [
              'mentor',
              'student',
              'friend',
              'partner',
              'ally',
            ]),
            group(c, 'Противники', ['rival', 'enemy']),
            group(c, 'Мир', ['technique', 'usedBy', 'livesIn', 'resident']),
            group(c, 'Другое', ['custom']),
          ],
        ),
      ),
    ),
  );
}

/// Labels phrased as "the other one is my …".
String _typeLabel(String id) => switch (id) {
  'parent' => 'Родитель',
  'child' => 'Ребёнок',
  'sibling' => 'Брат / сестра',
  'spouse' => 'Супруг(а)',
  'relative' => 'Родственник',
  'member' => 'Состоит в… (клан, организация)',
  'hasMember' => 'Участник (для организации)',
  'leader' => 'Лидер (для организации)',
  'leads' => 'Возглавляет…',
  'mentor' => 'Учитель',
  'student' => 'Ученик',
  'friend' => 'Друг',
  'partner' => 'Возлюбленные',
  'ally' => 'Союзник',
  'rival' => 'Соперник',
  'enemy' => 'Враг',
  'technique' => 'Владеет техникой…',
  'usedBy' => 'Владелец (для техники)',
  'livesIn' => 'Живёт в… (локация)',
  'resident' => 'Житель (для локации)',
  _ => 'Своя связь…',
};

/// Members of an organisation / clan, with "add member".
class GroupHub extends StatelessWidget {
  final Node group;
  final bool viewMode;
  const GroupHub({super.key, required this.group, required this.viewMode});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final members = vault.membersOf(group);
    final leaders = vault
        .relationsOf(group)
        .where((r) => r.kind.id == 'leader')
        .map((r) => r.other.id)
        .toSet();
    final notes = {
      for (final r in vault.relationsOf(group))
        if (r.kind.id == 'hasMember' && r.note.isNotEmpty) r.other.id: r.note,
    };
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
            'Участники (${members.length})',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
          if (members.isNotEmpty)
            SizedBox(
              height: 118,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final m in members)
                    SizedBox(
                      width: 84,
                      child: InkWell(
                        key: Key('member_${m.id}'),
                        onTap: () => openNode(context, m),
                        onLongPress: viewMode
                            ? null
                            : () => _memberMenu(
                                context,
                                m,
                                leaders.contains(m.id),
                              ),
                        child: Column(
                          children: [
                            Expanded(
                              child: FittedBox(
                                child: CoverIcon(node: m, vault: vault),
                              ),
                            ),
                            Text(
                              m.displayTitle,
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text(
                              leaders.contains(m.id)
                                  ? 'лидер'
                                  : (notes[m.id] ?? ''),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                color: leaders.contains(m.id)
                                    ? NColors.yellow
                                    : NColors.textDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (!viewMode)
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  key: const Key('addMember'),
                  icon: const Icon(Icons.group_add),
                  label: const Text('Участники'),
                  onPressed: () => addMembers(context, group),
                ),
                TextButton.icon(
                  key: const Key('addLeader'),
                  icon: const Icon(Icons.military_tech),
                  label: const Text('Лидер'),
                  onPressed: () =>
                      addRelationFlow(context, group, type: 'leader'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

extension on GroupHub {
  Future<void> _memberMenu(BuildContext context, Node m, bool leader) async {
    final vault = context.vault;
    final rel = vault
        .relationsOf(group)
        .where((r) => r.other.id == m.id && r.kind.id == 'hasMember')
        .firstOrNull;
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(m.displayTitle)),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text('Открыть'),
              onTap: () => Navigator.pop(c, 'open'),
            ),
            if (rel != null)
              ListTile(
                key: const Key('memberNote'),
                leading: const Icon(Icons.badge),
                title: const Text('Роль / уточнение'),
                subtitle: rel.note.isEmpty ? null : Text(rel.note),
                onTap: () => Navigator.pop(c, 'note'),
              ),
            if (!leader)
              ListTile(
                key: const Key('memberLeader'),
                leading: const Icon(Icons.military_tech),
                title: const Text('Сделать лидером'),
                onTap: () => Navigator.pop(c, 'leader'),
              ),
            ListTile(
              key: const Key('memberRemove'),
              leading: const Icon(Icons.person_remove, color: NColors.danger),
              title: Text(
                'Убрать из «${group.displayTitle}»',
                style: const TextStyle(color: NColors.danger),
              ),
              onTap: () => Navigator.pop(c, 'remove'),
            ),
          ],
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    switch (r) {
      case 'open':
        await openNode(context, m);
      case 'note':
        final t = await promptText(
          context,
          'Роль в «${group.displayTitle}»',
          initial: rel!.note,
          hint: 'например: заместитель, врач, бывший участник',
        );
        if (t != null) {
          await vault.setRelationNote(rel.ownerId, rel.relationId, t);
        }
      case 'leader':
        await vault.addRelation(group, 'leader', m);
      case 'remove':
        // Both "участник" and "лидер" go: they are no longer in it.
        for (final x in vault.relationsOf(group)) {
          if (x.other.id == m.id &&
              const {'hasMember', 'leader'}.contains(x.kind.id)) {
            await vault.removeRelation(x.ownerId, x.relationId);
          }
        }
        if (context.mounted) {
          showSnack(
            context,
            '${m.displayTitle} — больше не в «${group.displayTitle}»',
          );
        }
    }
  }
}

/// Adds several members to [group] at once (characters / people).
Future<void> addMembers(BuildContext context, Node group) async {
  final vault = context.vault;
  final already = vault.membersOf(group).map((m) => m.id).toSet();
  final picked = await pickNotes(
    context,
    vault,
    exclude: group.id,
    already: already,
    kind: PickKind.characters,
    near: group,
  );
  if (picked == null || picked.isEmpty || !context.mounted) return;
  await addToGroup(context, group, picked);
}

/// Makes every one of [nodes] a member of [group].
Future<void> addToGroup(
  BuildContext context,
  Node group,
  List<Node> nodes,
) async {
  final vault = context.vault;
  var added = 0;
  for (final n in nodes) {
    if (n.id == group.id) continue;
    try {
      if (await vault.addRelation(group, 'hasMember', n) != null) added++;
    } on VaultException catch (_) {}
  }
  if (context.mounted) {
    showSnack(
      context,
      added == 0
          ? 'Все уже в «${group.displayTitle}»'
          : 'В «${group.displayTitle}» добавлено: $added',
    );
  }
}

/// Opens the relation graph centred on [node].
Future<void> openGraph(BuildContext context, Node? node) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => GraphScreen(centerId: node?.id)),
);

/// Is [n] (one of the template kinds) a "story" note the graph is about?
bool isStoryNote(Node n) => const {
  'title',
  'character',
  'group',
  'technique',
  'location',
}.contains(n.template?.id);
