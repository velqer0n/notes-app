import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/smart.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../../data/search_query.dart' show normSearch;
import '../app_scope.dart';
import '../widgets/selection_bar.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/node_grid.dart';
import '../widgets/quiet_builder.dart';
import '../widgets/gone_page.dart';

/// Templates a rule can pick (story and everyday ones; not the smart one).
const _ruleTemplates = [
  'title',
  'character',
  'group',
  'technique',
  'location',
  'event',
  'creature',
  'item',
  'story',
  'recipe',
  'top',
  'tier',
  'place',
  'doc',
  'ecp',
  'card',
  'med',
];

/// A smart folder: what its rule finds, live; the rule is changed from
/// the app bar.
class SmartFolderScreen extends StatefulWidget {
  final String nodeId;
  const SmartFolderScreen({super.key, required this.nodeId});

  @override
  State<SmartFolderScreen> createState() => _SmartFolderScreenState();
}

class _SmartFolderScreenState extends State<SmartFolderScreen> {
  final _selected = <String>{};
  final _query = TextEditingController();
  bool _searching = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _toggle(Node n) => setState(() {
    if (!_selected.remove(n.id)) _selected.add(n.id);
  });

  void _search(bool on) => setState(() {
    _searching = on;
    _query.clear();
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final node = vault.get(widget.nodeId);
        if (node == null) return const GonePage(leave: false);
        final all = smartResults(vault, node);
        final words = normSearch(_query.text)
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .toList();
        final found = [
          for (final n in all)
            if (words.isEmpty ||
                words.every(normSearch(vault.searchTextOf(n)).contains))
              n,
        ];
        final had = {for (final n in all) n.id};
        _selected.removeWhere((id) => !had.contains(id));
        final picking = _selected.isNotEmpty;
        return PopScope(
          canPop: !picking && !_searching,
          onPopInvokedWithResult: (did, _) {
            if (did) return;
            picking ? setState(_selected.clear) : _search(false);
          },
          child: Scaffold(
            appBar: picking
                ? SelectionBar(
                    items: found,
                    selected: _selected,
                    filtered: words.isNotEmpty,
                    onChanged: () {
                      if (mounted) setState(() {});
                    },
                  )
                : AppBar(
                    title: _searching
                        ? TextField(
                            key: const Key('smartQuery'),
                            controller: _query,
                            autofocus: true,
                            decoration: const InputDecoration(
                              hintText: 'Найти здесь',
                              border: InputBorder.none,
                            ),
                            onChanged: (_) => setState(() {}),
                          )
                        : Text(node.displayTitle),
                    actions: [
                      IconButton(
                        key: const Key('smartSearch'),
                        tooltip: _searching ? 'Закрыть поиск' : 'Найти здесь',
                        icon: Icon(_searching ? Icons.close : Icons.search),
                        onPressed: () => _search(!_searching),
                      ),
                      if (!_searching) ...[
                        IconButton(
                          key: const Key('smartRename'),
                          tooltip: 'Название',
                          icon: const Icon(Icons.drive_file_rename_outline),
                          onPressed: () async {
                            final t = await promptText(
                              context,
                              'Название',
                              initial: node.title,
                            );
                            if (t == null) return;
                            node.title = t.trim();
                            await vault.save(node);
                          },
                        ),
                        IconButton(
                          key: const Key('smartEdit'),
                          tooltip: 'Условия',
                          icon: const Icon(Icons.tune),
                          onPressed: () => editSmartRule(context, node),
                        ),
                      ],
                    ],
                  ),
            body: Column(
              children: [
                InkWell(
                  onTap: () => editSmartRule(context, node),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    color: NColors.panel,
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_awesome,
                          size: 18,
                          color: context.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            node.rule.describe(),
                            key: const Key('smartRule'),
                            style: TextStyle(color: NColors.textDim),
                          ),
                        ),
                        Text(
                          '${found.length}',
                          key: const Key('smartCount'),
                          style: TextStyle(color: context.accent),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: NodeGrid(
                    nodes: found,
                    selected: _selected,
                    onTap: (n) => picking ? _toggle(n) : openNode(context, n),
                    onLongPress: (n) => picking
                        ? _toggle(n)
                        : showItemActions(
                            context,
                            n,
                            onSelect: () => _toggle(n),
                          ),
                    empty: words.isNotEmpty
                        ? 'Ничего не нашлось'
                        : 'Под условия пока ничего не подходит',
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The rule editor; saves into [node]. Returns false when cancelled.
Future<bool> editSmartRule(BuildContext context, Node node) async {
  final vault = context.vault;
  final r = await showModalBottomSheet<SmartRule>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _RuleSheet(vault: vault, rule: node.rule),
  );
  if (r == null) return false;
  node.rule = r;
  await vault.save(node);
  return true;
}

class _RuleSheet extends StatefulWidget {
  final Vault vault;
  final SmartRule rule;
  const _RuleSheet({required this.vault, required this.rule});

  @override
  State<_RuleSheet> createState() => _RuleSheetState();
}

class _RuleSheetState extends State<_RuleSheet> {
  late final SmartRule r = SmartRule.fromJson(widget.rule.toJson());
  late final _text = TextEditingController(text: r.text);
  late final _tag = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    _tag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = templateById(r.template);
    final filterable = [
      for (final f in t?.fields ?? const <TemplateField>[])
        if ((f.kind == FieldKind.choice || f.kind == FieldKind.tags) &&
            knownValues(widget.vault, r.template!, f).isNotEmpty)
          f,
    ];
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    final preview = SmartRule.fromJson(r.toJson())..text = _text.text.trim();
    final count = widget.vault
        .allNotes()
        .where((n) => preview.matches(n, widget.vault.settings))
        .length;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            children: [
              Text('Что показывать', style: const TextStyle(fontSize: 18)),
              const SizedBox(height: 10),
              Text('Что ищем', style: dim),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    key: const Key('ruleTpl_any'),
                    label: const Text('Все'),
                    selected: r.template == null,
                    onSelected: (_) => setState(() {
                      r.template = null;
                      r.fields.clear();
                    }),
                  ),
                  for (final id in _ruleTemplates)
                    ChoiceChip(
                      key: Key('ruleTpl_$id'),
                      label: Text(templateById(id)!.name),
                      selected: r.template == id,
                      onSelected: (_) => setState(() {
                        r.template = id;
                        r.fields.clear();
                      }),
                    ),
                ],
              ),
              for (final f in filterable) ...[
                const SizedBox(height: 10),
                Text(f.label, style: dim),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final v in knownValues(widget.vault, r.template!, f))
                      FilterChip(
                        key: Key('ruleField_${f.key}_$v'),
                        label: Text(v),
                        selected: r.fields[f.key] == v,
                        onSelected: (on) => setState(() {
                          if (on) {
                            r.fields[f.key] = v;
                          } else {
                            r.fields.remove(f.key);
                          }
                        }),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Text(
                r.minRating == 0
                    ? 'Оценка: любая'
                    : 'Оценка: от ${r.minRating}',
                style: dim,
              ),
              Slider(
                key: const Key('ruleMin'),
                value: r.minRating.toDouble(),
                max: 10,
                divisions: 10,
                label: '${r.minRating}',
                onChanged: (v) => setState(() => r.minRating = v.round()),
              ),
              Text('Метки (#тег или «Вайфу»)', style: dim),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final m in r.tags)
                    InputChip(
                      label: Text(m),
                      onDeleted: () => setState(() => r.tags.remove(m)),
                    ),
                  SizedBox(
                    width: 160,
                    child: TextField(
                      key: const Key('ruleTag'),
                      controller: _tag,
                      decoration: const InputDecoration(hintText: '+ метка'),
                      onSubmitted: (v) => setState(() {
                        final x = v.trim().replaceFirst('#', '');
                        if (x.isNotEmpty && !r.tags.contains(x)) r.tags.add(x);
                        _tag.clear();
                      }),
                    ),
                  ),
                ],
              ),
              TextField(
                key: const Key('ruleText'),
                controller: _text,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Содержит текст'),
              ),
              SwitchListTile(
                key: const Key('ruleHere'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Только в этой папке'),
                value: r.here,
                onChanged: (v) => setState(() => r.here = v),
              ),
              Text('Порядок', style: dim),
              Wrap(
                spacing: 6,
                children: [
                  for (final (id, label) in const [
                    ('rating', 'по оценке'),
                    ('title', 'по названию'),
                    ('updated', 'недавние'),
                  ])
                    ChoiceChip(
                      key: Key('ruleSort_$id'),
                      label: Text(label),
                      selected: r.sort == id,
                      onSelected: (_) => setState(() => r.sort = id),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('ruleSave'),
                onPressed: () {
                  r.text = _text.text.trim();
                  final x = _tag.text.trim().replaceFirst('#', '');
                  if (x.isNotEmpty && !r.tags.contains(x)) r.tags.add(x);
                  Navigator.pop(context, r);
                },
                child: Text('Показать ($count)'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
