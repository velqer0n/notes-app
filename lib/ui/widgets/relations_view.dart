import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import 'keep_typed.dart';
import '../../data/models.dart';
import '../../data/relations.dart';
import '../../data/suggest.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../screens/graph_screen.dart';
import '../screens/tree_screen.dart' show openTree;
import '../../data/family.dart' show TreeKind;
import '../theme.dart';
import 'attachments_view.dart' show NotePickerDialog;
import 'note_multi_picker.dart';
import 'item_tile.dart' show CoverIcon;
import 'org_tree.dart' show OrgFolderCard;
import '../../data/orgs.dart' show rankOfRole;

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

  /// Big cards with photos (a character's "Связи" tab), love first.
  final bool cards;

  /// Only these kinds, under [title], with one add button of [addType]
  /// (a technique's owners, a character's techniques).
  final Set<String>? onlyKinds;
  final String title;
  final String? addType;
  final String addLabel;
  final Key? addKey;
  const RelationsView({
    super.key,
    required this.node,
    required this.viewMode,
    this.hideKinds = const {},
    this.cards = false,
    this.onlyKinds,
    this.title = 'Связи',
    this.addType,
    this.addLabel = '',
    this.addKey,
  });

  static const _love = {'partner', 'spouse'};
  static const _chipsOnly = {'partOf', 'subOrg'};

  /// Order of groups on a character: love, friends, family, rivals, the
  /// rest, organisations last.
  static int _rank(RelView r) {
    if (_love.contains(r.kind.id)) return 0;
    if (_chipsOnly.contains(r.kind.id)) return 6;
    return switch (r.kind.group) {
      RelGroup.social => 1,
      RelGroup.family => 2,
      RelGroup.hostile => 3,
      RelGroup.other => 4,
      RelGroup.org => 5,
    };
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final rels = withoutRepeats(vault.relationsOf(node))
        .where(
          (r) =>
              !hideKinds.contains(r.kind.id) &&
              (onlyKinds == null || onlyKinds!.contains(r.kind.id)),
        )
        .toList();
    if (rels.isEmpty && viewMode) return const SizedBox.shrink();
    final only = onlyKinds != null;
    final groups = <String, List<RelView>>{};
    // Order of the kinds list = order on screen.
    rels.sort((a, b) {
      if (cards) {
        final g = _rank(a).compareTo(_rank(b));
        if (g != 0) return g;
      }
      final c = relTypes
          .indexWhere((t) => t.id == a.kind.id)
          .compareTo(relTypes.indexWhere((t) => t.id == b.kind.id));
      return c != 0
          ? c
          : naturalCompare(a.other.displayTitle, b.other.displayTitle);
    });
    for (final r in rels) {
      groups.putIfAbsent(r.header, () => []).add(r);
    }
    return Container(
      key: only ? null : const Key('relations'),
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
                  only ? '$title (${rels.length})' : title,
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
              if (rels.any((r) => familyTypes.contains(r.kind.id)))
                TextButton.icon(
                  key: const Key('openTree'),
                  icon: const Icon(Icons.account_tree, size: 18),
                  label: const Text('Древо'),
                  onPressed: () => openTree(context, node),
                ),
              if (rels.any(
                (r) => r.kind.id == 'mentor' || r.kind.id == 'student',
              ))
                IconButton(
                  key: const Key('openMentorTree'),
                  tooltip: 'Учителя и ученики',
                  icon: const Icon(Icons.school, size: 20),
                  onPressed: () =>
                      openTree(context, node, kind: TreeKind.mentor),
                ),
              if (rels.isNotEmpty && !only)
                TextButton.icon(
                  key: const Key('openGraph'),
                  icon: const Icon(Icons.hub, size: 18),
                  label: const Text('Граф'),
                  onPressed: () => openGraph(context, node),
                ),
            ],
          ),
          for (final e in groups.entries) ...[
            if (!only || groups.length > 1)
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
            if (cards && !_chipsOnly.contains(e.value.first.kind.id))
              LayoutBuilder(
                builder: (context, box) {
                  final full = _love.contains(e.value.first.kind.id);
                  final w = full ? box.maxWidth : (box.maxWidth - 6) / 2;
                  return Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final r in e.value)
                        SizedBox(
                          width: w,
                          child: _RelChip(view: r, node: node, card: true),
                        ),
                    ],
                  );
                },
              )
            else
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
              child: addType != null
                  ? TextButton.icon(
                      key: addKey,
                      icon: const Icon(Icons.add),
                      label: Text(addLabel),
                      onPressed: () =>
                          addRelationFlow(context, node, type: addType),
                    )
                  : TextButton.icon(
                      key: const Key('addRelation'),
                      icon: const Icon(Icons.add_link),
                      label: Text(
                        node.type == NodeType.person ||
                                node.data['template'] == 'character'
                            ? 'Связь (семья, клан, учитель, враг…)'
                            : 'Связь с другой заметкой',
                      ),
                      onPressed: () => addRelationFlow(context, node),
                    ),
            ),
        ],
      ),
    );
  }
}

class _RelChip extends StatefulWidget {
  final RelView view;
  final Node node;
  final bool card;
  const _RelChip({required this.view, required this.node, this.card = false});

  @override
  State<_RelChip> createState() => _RelChipState();
}

class _RelChipState extends State<_RelChip> {
  /// A spoiler is shown once tapped.
  bool _shown = false;

  RelView get view => widget.view;

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final hidden = view.spoiler.isNotEmpty && !_shown;
    final extra = [
      if (view.former) 'бывш.',
      if (view.role.isNotEmpty) view.role,
      if (view.period.isNotEmpty) view.period,
      if (view.loyalty.isNotEmpty) loyaltyLabels[view.loyalty] ?? '',
      if (view.note.isNotEmpty) view.note,
    ].join(' · ');
    if (widget.card) return _card(context, hidden, extra);
    return Opacity(
      opacity: view.former ? 0.7 : 1,
      child: Material(
        color: NColors.panelLight,
        shape: StadiumBorder(
          side: view.source.isNotEmpty
              ? const BorderSide(color: Color(0xFFFFB74D))
              : BorderSide.none,
        ),
        child: InkWell(
          key: Key('rel_${view.other.displayTitle}'),
          customBorder: const StadiumBorder(),
          onTap: hidden
              ? () => setState(() => _shown = true)
              : () => openNode(context, view.other),
          onLongPress: () => _menu(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 3, 12, 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 30,
                  height: 30,
                  child: hidden
                      ? const Icon(Icons.visibility_off, size: 20)
                      : FittedBox(
                          child: CoverIcon(node: view.other, vault: vault),
                        ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: hidden
                      ? Text(
                          'Спойлер${view.spoiler == '!' ? '' : ' (${view.spoiler})'}',
                          key: Key('spoiler_${view.relationId}'),
                          style: TextStyle(
                            color: NColors.textDim,
                            fontStyle: FontStyle.italic,
                          ),
                        )
                      : Text.rich(
                          TextSpan(
                            text: view.other.displayTitle,
                            children: [
                              if (extra.isNotEmpty)
                                TextSpan(
                                  text: '  $extra',
                                  style: TextStyle(
                                    color: NColors.textDim,
                                    fontSize: 12,
                                  ),
                                ),
                              if (view.source.isNotEmpty)
                                TextSpan(
                                  text: '  ${view.source}',
                                  style: const TextStyle(
                                    color: Color(0xFFFFB74D),
                                    fontSize: 11,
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
      ),
    );
  }

  Widget _card(BuildContext context, bool hidden, String extra) {
    final vault = context.vault;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    return Opacity(
      opacity: view.former ? 0.7 : 1,
      child: Material(
        color: NColors.panelLight,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: Key('rel_${view.other.displayTitle}'),
          borderRadius: BorderRadius.circular(10),
          onTap: hidden
              ? () => setState(() => _shown = true)
              : () => openNode(context, view.other),
          onLongPress: () => _menu(context),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                ClipOval(
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: hidden
                        ? const Icon(Icons.visibility_off)
                        : FittedBox(
                            fit: BoxFit.cover,
                            child: CoverIcon(node: view.other, vault: vault),
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: hidden
                      ? Text(
                          'Спойлер${view.spoiler == '!' ? '' : ' (${view.spoiler})'}',
                          key: Key('spoiler_${view.relationId}'),
                          style: TextStyle(
                            color: NColors.textDim,
                            fontStyle: FontStyle.italic,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              view.other.displayTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                            if (extra.isNotEmpty)
                              Text(
                                extra,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: dim,
                              ),
                            if (view.source.isNotEmpty)
                              Text(
                                view.source,
                                style: const TextStyle(
                                  color: Color(0xFFFFB74D),
                                  fontSize: 11,
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context) async {
    final vault = context.vault;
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
                key: const Key('relMore'),
                leading: const Icon(Icons.tune),
                title: const Text(
                  'Бывший, когда, верность, источник, спойлер…',
                ),
                onTap: () => Navigator.pop(c, 'more'),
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
      case 'more':
        await editRelationDetails(context, view);
      case 'remove':
        await vault.removeRelation(view.ownerId, view.relationId);
    }
  }
}

/// Former / role / source / spoiler of one relation.
Future<void> editRelationDetails(BuildContext context, RelView view) async {
  final vault = context.vault;
  final r = await showDialog<Relation>(
    context: context,
    builder: (_) => _RelDetailsDialog(view: view),
  );
  if (r == null) return;
  await vault.updateRelation(view.ownerId, view.relationId, (x) {
    x.former = r.former;
    x.role = r.role;
    x.source = r.source;
    x.spoiler = r.spoiler;
    x.period = r.period;
    x.loyalty = r.loyalty;
  });
}

class _RelDetailsDialog extends StatefulWidget {
  final RelView view;
  const _RelDetailsDialog({required this.view});

  @override
  State<_RelDetailsDialog> createState() => _RelDetailsDialogState();
}

class _RelDetailsDialogState extends State<_RelDetailsDialog> {
  RelView get view => widget.view;
  late bool former = view.former;
  late String role = view.role;
  late String source = view.source;
  late bool isSpoiler = view.spoiler.isNotEmpty;
  late final spoiler = TextEditingController(
    text: view.spoiler == '!' ? '' : view.spoiler,
  );
  late final period = TextEditingController(text: view.period);
  late String loyalty = view.loyalty;

  @override
  void dispose() {
    spoiler.dispose();
    period.dispose();
    super.dispose();
  }

  void _save() {
    final until = spoiler.text.trim();
    Navigator.pop(
      context,
      Relation(
        type: view.kind.id,
        targetId: view.other.id,
        former: former,
        role: role,
        source: source,
        spoiler: isSpoiler ? (until.isEmpty ? '!' : until) : '',
        period: period.text.trim(),
        loyalty: orgRelTypes.contains(view.kind.id) ? loyalty : '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final roles = switch (view.kind.id) {
      'mentor' || 'student' => mentorRoles,
      'member' || 'hasMember' || 'leader' || 'leads' => orgRoles,
      'parent' || 'child' => const ['приёмный', 'родной', 'опекун'],
      _ => const <String>[],
    };
    return KeepTyped(
      entered: () =>
          '$former|$role|$source|$isSpoiler|${spoiler.text}|${period.text}|$loyalty',
      onSave: _save,
      texts: () => [spoiler.text, period.text],
      child: AlertDialog(
        title: Text('${view.other.displayTitle} — ${view.label}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                key: const Key('relFormer'),
                contentPadding: EdgeInsets.zero,
                title: Text(switch (view.kind.id) {
                  'spouse' => 'Бывшие супруги (развод, смерть…)',
                  'partner' => 'Расстались',
                  'mentor' || 'student' => 'Было в прошлом',
                  _ => 'В прошлом (бывший)',
                }),
                subtitle: const Text('На древе — пунктиром'),
                value: former,
                onChanged: (v) => setState(() => former = v),
              ),
              if (roles.isNotEmpty) ...[
                Text('Какой', style: TextStyle(color: NColors.textDim)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final x in roles)
                      ChoiceChip(
                        key: Key('relRole_$x'),
                        label: Text(x),
                        selected: role == x,
                        onSelected: (_) =>
                            setState(() => role = role == x ? '' : x),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                key: const Key('relPeriod'),
                controller: period,
                decoration: const InputDecoration(
                  labelText: 'Когда',
                  hintText: 'серии 1–20, до войны…',
                ),
              ),
              const SizedBox(height: 10),
              if (orgRelTypes.contains(view.kind.id)) ...[
                Text('Верность', style: TextStyle(color: NColors.textDim)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final (k, l) in [
                      ('', 'верен'),
                      for (final e in loyaltyLabels.entries) (e.key, e.value),
                    ])
                      ChoiceChip(
                        key: Key('relLoyalty_$k'),
                        label: Text(l),
                        selected: loyalty == k,
                        onSelected: (_) => setState(() => loyalty = k),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              Text('Откуда', style: TextStyle(color: NColors.textDim)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    key: const Key('relSource_'),
                    label: const Text('канон'),
                    selected: source.isEmpty,
                    onSelected: (_) => setState(() => source = ''),
                  ),
                  for (final x in relSources)
                    ChoiceChip(
                      key: Key('relSource_$x'),
                      label: Text(x),
                      selected: source == x,
                      onSelected: (_) => setState(() => source = x),
                    ),
                ],
              ),
              SwitchListTile(
                key: const Key('relSpoiler'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Спойлер'),
                subtitle: const Text('Скрыто, пока не нажмёте'),
                value: isSpoiler,
                onChanged: (v) => setState(() => isSpoiler = v),
              ),
              if (isSpoiler)
                TextField(
                  key: const Key('relSpoilerUntil'),
                  controller: spoiler,
                  decoration: const InputDecoration(
                    hintText: 'до какой арки / серии (необязательно)',
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('ОТМЕНА'),
          ),
          TextButton(
            key: const Key('relSave'),
            onPressed: _save,
            child: const Text('СОХРАНИТЬ'),
          ),
        ],
      ),
    );
  }
}

/// What to create when the other note does not exist yet.
(NodeType, String?) _createKind(Node owner, String type) {
  if (const {'member', 'leads', 'partOf', 'subOrg'}.contains(type)) {
    return (NodeType.note, 'group');
  }
  if (type == 'technique') return (NodeType.note, 'technique');
  if (type == 'owns') return (NodeType.note, 'item');
  if (type == 'livesIn') return (NodeType.note, 'location');
  if (type == 'usedBy' || type == 'resident' || type == 'ownedBy') {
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
    if (type == 'counters' || type == 'counteredBy') {
      // A counter-pick says little without the reason.
      final why = await promptText(
        context,
        'Почему контрит?',
        hint: 'например: банкай отменяет её силу',
        ok: 'ГОТОВО',
      );
      if (why != null && why.trim().isNotEmpty) {
        await vault.updateRelation(node.id, r.id, (x) => x.note = why.trim());
      }
      if (!context.mounted) return;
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
    useSafeArea: true,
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
              'partOf',
              'subOrg',
            ]),
            group(c, 'Отношения', [
              'mentor',
              'student',
              'friend',
              'partner',
              'teammate',
              'ally',
            ]),
            group(c, 'Противники', [
              'rival',
              'enemy',
              'counteredBy',
              'counters',
            ]),
            group(c, 'Мир', [
              'technique',
              'usedBy',
              'owns',
              'ownedBy',
              'summon',
              'summoner',
              'livesIn',
              'resident',
            ]),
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
  'partOf' => 'Входит в… (АНБУ → Коноха)',
  'subOrg' => 'Подразделение (для организации)',
  'teammate' => 'Напарник / команда',
  'summon' => 'Призыв / питомец',
  'summoner' => 'Хозяин (для призыва)',
  'mentor' => 'Учитель',
  'student' => 'Ученик',
  'friend' => 'Друг',
  'partner' => 'Возлюбленные',
  'ally' => 'Союзник',
  'rival' => 'Соперник',
  'enemy' => 'Враг',
  'counteredBy' => 'Контрпик (контрит его)',
  'counters' => 'Он контрпик для…',
  'technique' => 'Владеет техникой…',
  'usedBy' => 'Владелец (для техники)',
  'owns' => 'Владеет предметом / оружием…',
  'ownedBy' => 'Владелец (для предмета)',
  'livesIn' => 'Живёт в… (локация)',
  'resident' => 'Житель (для локации)',
  _ => 'Своя связь…',
};

/// Members of an organisation / clan: leaders, members by role, former
/// ones; what it is part of and its subdivisions.
class GroupHub extends StatelessWidget {
  final Node group;
  final bool viewMode;
  const GroupHub({super.key, required this.group, required this.viewMode});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final rels = vault.relationsOf(group);
    final memberRel = <String, RelView>{};
    final leaderRel = <String, RelView>{};
    for (final r in rels) {
      if (r.kind.id == 'hasMember') memberRel[r.other.id] = r;
      if (r.kind.id == 'leader') leaderRel[r.other.id] = r;
    }
    final members = vault.membersOf(group);
    final leaders = [
      for (final m in members)
        if (leaderRel[m.id] != null && !leaderRel[m.id]!.former) m,
    ];
    final active = [
      for (final m in members)
        if (!leaders.contains(m) &&
            !(memberRel[m.id]?.former ?? false) &&
            !((leaderRel[m.id]?.former ?? false) && memberRel[m.id] == null))
          m,
    ];
    // By rank: капитан, лейтенант, 3-й офицер… then other roles, no role.
    active.sort((a, b) {
      final d = rankOfRole(memberRel[a.id]?.role ?? '')
          .compareTo(rankOfRole(memberRel[b.id]?.role ?? ''));
      if (d != 0) return d;
      return naturalCompare(a.displayTitle, b.displayTitle);
    });
    final former = [
      for (final m in members)
        if (!leaders.contains(m) && !active.contains(m)) m,
    ];
    final partOf = [
      for (final r in rels)
        if (r.kind.id == 'partOf') r,
    ];
    final subOrgs = [
      for (final r in rels)
        if (r.kind.id == 'subOrg') r,
    ];
    final hasFamily = members.any(
      (m) => vault.relationsOf(m).any((r) => familyTypes.contains(r.kind.id)),
    );

    String caption(Node m) {
      final l = leaderRel[m.id], r = memberRel[m.id];
      final parts = [
        if (l != null) l.former ? 'бывш. лидер' : 'лидер',
        if (r != null && r.role.isNotEmpty) r.role,
        if (l != null && l.note.isNotEmpty) l.note,
        if (r != null && r.note.isNotEmpty) r.note,
      ];
      if (parts.isEmpty && r != null && r.former) return 'бывший';
      return parts.join(' · ');
    }

    Widget strip(String title, List<Node> list, {bool dim = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: Text(
            '$title (${list.length})',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
        ),
        SizedBox(
          height: 118,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final m in list)
                Opacity(
                  opacity: dim ? 0.55 : 1,
                  child: SizedBox(
                    width: 84,
                    child: InkWell(
                      key: Key('member_${m.id}'),
                      onTap: () => openNode(context, m),
                      onLongPress: viewMode
                          ? null
                          : () => _memberMenu(
                              context,
                              m,
                              memberRel[m.id],
                              leaderRel[m.id],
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
                            caption(m),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: leaderRel[m.id] != null && !dim
                                  ? NColors.yellow
                                  : NColors.textDim,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    Widget card(Node m, {bool lead = false}) => Material(
      color: lead ? NColors.yellow.withValues(alpha: 0.12) : NColors.panelLight,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: Key('member_${m.id}'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => openNode(context, m),
        onLongPress: viewMode
            ? null
            : () => _memberMenu(context, m, memberRel[m.id], leaderRel[m.id]),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              ClipOval(
                child: SizedBox(
                  width: lead ? 52 : 42,
                  height: lead ? 52 : 42,
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: CoverIcon(node: m, vault: vault),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (lead)
                          const Padding(
                            padding: EdgeInsets.only(right: 4),
                            child: Icon(
                              Icons.workspace_premium,
                              size: 16,
                              color: NColors.yellow,
                            ),
                          ),
                        Flexible(
                          child: Text(
                            m.displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: lead ? 15 : 13.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (caption(m).isNotEmpty)
                      Text(
                        caption(m),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: lead ? NColors.yellow : NColors.textDim,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    Widget grid(String title, List<Node> list, {bool lead = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title.isEmpty)
          const SizedBox(height: 8)
        else
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Text(
              '$title (${list.length})',
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
          ),
        LayoutBuilder(
          builder: (context, box) => Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in list)
                SizedBox(
                  width: lead ? box.maxWidth : (box.maxWidth - 6) / 2,
                  child: card(m, lead: lead),
                ),
            ],
          ),
        ),
      ],
    );

    Widget orgChips(String title, List<RelView> list) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(title, style: TextStyle(color: NColors.textDim, fontSize: 12)),
          for (final r in list) _RelChip(view: r, node: group),
        ],
      ),
    );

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
          Row(
            children: [
              Expanded(
                child: Text(
                  'Участники (${members.length})',
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
              if (hasFamily)
                TextButton.icon(
                  key: const Key('groupTree'),
                  icon: const Icon(Icons.account_tree, size: 18),
                  label: const Text('Древо'),
                  onPressed: () {
                    // From the member with the biggest family.
                    Node best = members.first;
                    var most = -1;
                    for (final m in members) {
                      final c = vault
                          .relationsOf(m)
                          .where((r) => familyTypes.contains(r.kind.id))
                          .length;
                      if (c > most) {
                        most = c;
                        best = m;
                      }
                    }
                    openTree(context, best);
                  },
                ),
            ],
          ),
          if (partOf.isNotEmpty) orgChips('Входит в:', partOf),
          if (subOrgs.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Text(
                'Подразделения (${subOrgs.length})',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ),
            for (final r in subOrgs)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: OrgFolderCard(
                  group: r.other,
                  index: vault.orgIndex(),
                  vault: vault,
                  onTap: () => openNode(context, r.other),
                  onLongPress: viewMode
                      ? null
                      : () async {
                          final ok = await confirm(
                            context,
                            'Убрать «${r.other.displayTitle}» из подразделений?',
                          );
                          if (ok) {
                            await vault.removeRelation(r.ownerId, r.relationId);
                          }
                        },
                ),
              ),
          ],
          if (leaders.isNotEmpty) grid('Лидеры', leaders, lead: true),
          if (active.isNotEmpty)
            grid(
              leaders.isEmpty && former.isEmpty && subOrgs.isEmpty
                  ? ''
                  : leaders.isEmpty
                  ? 'Состав'
                  : 'Участники',
              active,
            ),
          if (former.isNotEmpty) strip('Бывшие', former, dim: true),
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
                TextButton.icon(
                  key: const Key('addSubOrg'),
                  icon: const Icon(Icons.account_tree_outlined),
                  label: const Text('Подразделение'),
                  onPressed: () =>
                      addRelationFlow(context, group, type: 'subOrg'),
                ),
                if (partOf.isEmpty)
                  TextButton.icon(
                    key: const Key('addPartOf'),
                    icon: const Icon(Icons.north_west),
                    label: const Text('Входит в…'),
                    onPressed: () =>
                        addRelationFlow(context, group, type: 'partOf'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

extension on GroupHub {
  Future<void> _memberMenu(
    BuildContext context,
    Node m,
    RelView? member,
    RelView? leader,
  ) async {
    final vault = context.vault;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(title: Text(m.displayTitle)),
              ListTile(
                leading: const Icon(Icons.open_in_new),
                title: const Text('Открыть'),
                onTap: () => Navigator.pop(c, 'open'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Роль:', style: TextStyle(color: NColors.textDim)),
                    for (final role in orgRoles)
                      ChoiceChip(
                        key: Key('memberRole_$role'),
                        label: Text(role),
                        selected: member?.role == role,
                        onSelected: (_) => Navigator.pop(
                          c,
                          member?.role == role ? 'role:' : 'role:$role',
                        ),
                      ),
                    ActionChip(
                      key: const Key('memberRoleOwn'),
                      avatar: const Icon(Icons.edit, size: 16),
                      label: const Text('Своя…'),
                      onPressed: () => Navigator.pop(c, 'roleOwn'),
                    ),
                  ],
                ),
              ),
              ListTile(
                key: const Key('memberNote'),
                leading: const Icon(Icons.edit_note),
                title: const Text('Уточнение'),
                subtitle: Text(
                  [member?.note ?? '', leader?.note ?? '']
                      .where((x) => x.isNotEmpty)
                      .join(' · ')
                      .ifEmpty('например: «до 4-й войны», «Пятая Хокаге»'),
                ),
                onTap: () => Navigator.pop(c, 'note'),
              ),
              if (leader == null || leader.former)
                ListTile(
                  key: const Key('memberLeader'),
                  leading: const Icon(Icons.military_tech),
                  title: const Text('Сделать лидером'),
                  onTap: () => Navigator.pop(c, 'leader'),
                ),
              if (leader != null && !leader.former)
                ListTile(
                  key: const Key('memberExLeader'),
                  leading: const Icon(Icons.history),
                  title: const Text('Бывший лидер'),
                  subtitle: const Text('Остаётся в списке лидеров «Бывшие»'),
                  onTap: () => Navigator.pop(c, 'exLeader'),
                ),
              if (member != null)
                ListTile(
                  key: const Key('memberFormer'),
                  leading: Icon(member.former ? Icons.undo : Icons.history),
                  title: Text(
                    member.former ? 'Снова участник' : 'Бывший участник',
                  ),
                  onTap: () => Navigator.pop(c, 'former'),
                ),
              ListTile(
                key: const Key('memberRemove'),
                leading: const Icon(Icons.person_remove, color: NColors.danger),
                title: Text(
                  'Убрать из «${group.displayTitle}»',
                  style: const TextStyle(color: NColors.danger),
                ),
                subtitle: const Text('Совсем, без следа «бывший»'),
                onTap: () => Navigator.pop(c, 'remove'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    Future<RelView?> ensureMember() async {
      if (member != null) return member;
      await vault.addRelation(group, 'hasMember', m);
      return vault
          .relationsOf(group)
          .where((x) => x.other.id == m.id && x.kind.id == 'hasMember')
          .firstOrNull;
    }

    switch (r) {
      case 'open':
        await openNode(context, m);
      case 'roleOwn':
        final t = await promptText(
          context,
          'Роль в «${group.displayTitle}»',
          initial: member?.role ?? '',
          hint: 'например: казначей, ирьенин, правая рука',
        );
        if (t == null) return;
        final mr = await ensureMember();
        if (mr != null) {
          await vault.updateRelation(
            mr.ownerId,
            mr.relationId,
            (x) => x.role = t.trim(),
          );
        }
      case 'note':
        final rel = member ?? leader;
        if (rel == null) return;
        final t = await promptText(
          context,
          'Уточнение',
          initial: rel.note,
          hint: 'например: до 4-й войны, Пятая Хокаге',
        );
        if (t != null) {
          await vault.setRelationNote(rel.ownerId, rel.relationId, t);
        }
      case 'leader':
        if (leader != null) {
          await vault.updateRelation(
            leader.ownerId,
            leader.relationId,
            (x) => x.former = false,
          );
        } else {
          await vault.addRelation(group, 'leader', m);
        }
      case 'exLeader':
        await vault.updateRelation(
          leader!.ownerId,
          leader.relationId,
          (x) => x.former = true,
        );
      case 'former':
        await vault.updateRelation(
          member!.ownerId,
          member.relationId,
          (x) => x.former = !member.former,
        );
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
      default:
        if (r.startsWith('role:')) {
          final mr = await ensureMember();
          if (mr != null) {
            await vault.updateRelation(
              mr.ownerId,
              mr.relationId,
              (x) => x.role = r.substring(5),
            );
          }
        }
    }
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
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
  List<Node> nodes, {
  Map<String, Map<String, dynamic>>? undo,
}) async {
  final vault = context.vault;
  var added = 0;
  for (final n in nodes) {
    if (n.id == group.id) continue;
    try {
      if (await vault.addRelation(group, 'hasMember', n) != null) added++;
    } on VaultException catch (_) {}
  }
  if (!context.mounted) return;
  if (added > 0 && undo != null) {
    undoToast(context, 'В «${group.displayTitle}» добавлено: $added', undo);
    return;
  }
  showSnack(
    context,
    added == 0
        ? 'Все уже в «${group.displayTitle}»'
        : 'В «${group.displayTitle}» добавлено: $added',
  );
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
  'event',
  'creature',
  'item',
}.contains(n.template?.id);
