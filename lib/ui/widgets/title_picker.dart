import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../theme.dart';
import 'item_icon.dart';

/// Group a title belongs to ("Наруто", "Mushoku Tensei"); '' = none.
String titleGroup(Node n) => n.str('franchise').trim();

/// Choosing the title of a character: search, group chips, titles grouped
/// by franchise, and those next to the note ([near]) on top.
class TitlePickerDialog extends StatefulWidget {
  final Vault vault;
  final Node near;
  const TitlePickerDialog({super.key, required this.vault, required this.near});

  @override
  State<TitlePickerDialog> createState() => _TitlePickerState();
}

class _TitlePickerState extends State<TitlePickerDialog> {
  String _q = '';

  /// Selected group chip; null = all.
  String? _group;

  @override
  Widget build(BuildContext context) {
    final v = widget.vault;
    final titles =
        v.all
            .where(
              (n) =>
                  n.template?.id == 'title' &&
                  n.id != widget.near.id &&
                  !v.isHidden(n) &&
                  !v.path(n.parentId).any(v.needsUnlock),
            )
            .toList()
          ..sort(
            (a, b) => a.displayTitle.toLowerCase().compareTo(
              b.displayTitle.toLowerCase(),
            ),
          );
    final counts = <String, int>{};
    for (final t in titles) {
      final g = titleGroup(t);
      if (g.isNotEmpty) counts[g] = (counts[g] ?? 0) + 1;
    }
    final groups = counts.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final q = _q.trim().toLowerCase();
    bool matches(Node n) =>
        (q.isEmpty ||
            n.displayTitle.toLowerCase().contains(q) ||
            titleGroup(n).toLowerCase().contains(q)) &&
        (_group == null || titleGroup(n) == _group);
    final shown = titles.where(matches).toList();

    // Titles in the same folder as the note, or the folder above it
    // (not the whole home screen).
    final parent = widget.near.parentId;
    final above = v.get(parent)?.parentId;
    final here = {parent, ?above};
    final near = q.isEmpty && _group == null && parent != null
        ? shown.where((n) => here.contains(n.parentId)).toList()
        : <Node>[];

    final sections = <(String, List<Node>)>[];
    final nearList = near;
    if (near.isNotEmpty) sections.add(('Рядом', near));
    for (final g in groups) {
      final l = shown.where((n) => titleGroup(n) == g).toList();
      if (l.isNotEmpty) sections.add((g, l));
    }
    final rest = shown.where((n) => titleGroup(n).isEmpty).toList();
    if (rest.isNotEmpty) {
      sections.add((groups.isEmpty ? 'Тайтлы' : 'Без группы', rest));
    }

    Widget tile(Node n, {bool near = false}) {
      final info = [
        if (n.str('kind').isNotEmpty) n.str('kind'),
        if ('${n.data['year'] ?? ''}'.isNotEmpty) '${n.data['year']}',
      ].join(' · ');
      return ListTile(
        // A title can be both "Рядом" and in its group: distinct keys.
        key: Key(near ? 'titleNear_${n.id}' : 'titlePick_${n.id}'),
        dense: true,
        leading: SizedBox(width: 32, child: ItemIcon(node: n, size: 28)),
        title: Text(
          n.displayTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: info.isEmpty ? null : Text(info),
        onTap: () => Navigator.pop(context, n),
      );
    }

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      title: TextField(
        key: const Key('pickerSearch'),
        autofocus: titles.length > 12,
        decoration: const InputDecoration(
          hintText: 'Тайтл или группа…',
          prefixIcon: Icon(Icons.search),
        ),
        onChanged: (s) => setState(() => _q = s),
      ),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: SizedBox(
        width: 360,
        height: 440,
        child: Column(
          children: [
            if (groups.isNotEmpty)
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (final g in [null, ...groups])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          key: Key('titleGroup_${g ?? 'all'}'),
                          label: Text(g == null ? 'Все' : '$g  ${counts[g]}'),
                          selected: _group == g,
                          onSelected: (_) => setState(() => _group = g),
                        ),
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
                          titles.isEmpty
                              ? 'Тайтлов пока нет. Создайте тайтл через «+» '
                                    '(Тайтл), затем выберите его здесь.'
                              : 'Не найдено',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final (name, list) in sections) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                            child: Text(
                              '$name (${list.length})',
                              style: TextStyle(
                                color: context.accent,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          for (final n in list)
                            tile(n, near: identical(list, nearList)),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
