import 'package:material_ui/material_ui.dart';

import '../../data/templates.dart';
import '../../data/tidy.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../manga/chapters_screen.dart' show openChapters;
import '../navigation.dart';
import '../theme.dart';
import '../title_fill.dart' show fillTitleOnline;
import '../widgets/quiet_builder.dart';
import '../widgets/similar_media.dart';
import '../widgets/title_header.dart' show statusLabel;

/// «Разобрать»: what lies about, one by one. Nothing is done by itself.
class TidyScreen extends StatefulWidget {
  const TidyScreen({super.key});

  @override
  State<TidyScreen> createState() => _TidyScreenState();
}

class _TidyScreenState extends State<TidyScreen> {
  TidyKind? _kind;

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return Scaffold(
      appBar: AppBar(title: const Text('Разобрать')),
      body: QuietBuilder(
        listenable: v,
        builder: (context, _) {
          final all = tidyUp(v);
          final kinds = [
            for (final k in TidyKind.values)
              if (all[k]!.isNotEmpty) k,
          ];
          final kind = kinds.contains(_kind) ? _kind : kinds.firstOrNull;
          final list = kind == null ? const <TidyItem>[] : all[kind]!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                key: const Key('tidySame'),
                leading: Icon(Icons.filter_none, color: context.accent),
                title: const Text('Одинаковые и похожие файлы'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const SimilarScreen(),
                  ),
                ),
              ),
              if (kinds.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(
                    spacing: 6,
                    children: [
                      for (final k in kinds)
                        ChoiceChip(
                          key: Key('tidy_${k.name}'),
                          label: Text('${k.label} ${all[k]!.length}'),
                          selected: k == kind,
                          onSelected: (_) => setState(() => _kind = k),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: kind == null
                    ? Center(
                        child: Text(
                          'Всё разобрано',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                        itemCount: list.length,
                        itemBuilder: (_, i) => _card(v, kind, list[i]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _card(Vault v, TidyKind k, TidyItem it) {
    final n = it.note;
    final what = n.template?.name ?? '';
    return Card(
      key: Key('tidyCard_${n.id}'),
      color: NColors.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text(n.displayTitle),
            subtitle: Text(
              [
                if (k == TidyKind.gaps)
                  'нет глав: ${it.about}'
                else if (what.isNotEmpty)
                  what,
                pathLabel(v, n),
              ].join(' · '),
            ),
            onTap: () => openNode(context, n, card: true),
          ),
          if (k == TidyKind.status)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: 6,
                children: [
                  for (final s
                      in n.template!.fields
                          .firstWhere((f) => f.key == 'status')
                          .options)
                    ActionChip(
                      key: Key('tidyStatus_${n.id}_$s'),
                      visualDensity: VisualDensity.compact,
                      label: Text(statusLabel(s, n.str('kind'))),
                      onPressed: () async {
                        n.data['status'] = s;
                        await v.save(n);
                      },
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  key: Key('tidyFine_${n.id}'),
                  onPressed: () => tidyFine(v, k, it),
                  child: Text(
                    'ТАК И НАДО',
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
                ...switch (k) {
                  TidyKind.loose => [
                    TextButton(
                      key: Key('tidyMove_${n.id}'),
                      onPressed: () => moveItems(context, [n.id]),
                      child: const Text('В ПАПКУ…'),
                    ),
                  ],
                  TidyKind.empty => [
                    TextButton(
                      key: Key('tidyDelete_${n.id}'),
                      onPressed: () => deleteItems(context, [n.id]),
                      child: const Text('УДАЛИТЬ'),
                    ),
                  ],
                  TidyKind.poster => [
                    TextButton(
                      key: Key('tidyPoster_${n.id}'),
                      onPressed: () async {
                        await fillTitleOnline(context, n);
                        if (mounted && n.gallery.isEmpty) {
                          showSnack(context, 'Постера пока нет');
                        }
                      },
                      child: const Text('НАЙТИ'),
                    ),
                  ],
                  TidyKind.gaps => [
                    TextButton(
                      key: Key('tidyChapters_${n.id}'),
                      onPressed: () => openChapters(context, n),
                      child: const Text('ГЛАВЫ'),
                    ),
                  ],
                  TidyKind.status => const <Widget>[],
                },
              ],
            ),
          ),
        ],
      ),
    );
  }
}
