import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/search_query.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';

class SearchScreen extends StatefulWidget {
  /// Opened from inside this folder: the search can stay within it.
  final String? folderId;
  const SearchScreen({super.key, this.folderId});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _q = TextEditingController();

  /// Search everywhere instead of only in [SearchScreen.folderId].
  bool _everywhere = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          key: const Key('searchField'),
          controller: _q,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Поиск', filled: false),
          onChanged: (_) => setState(() {}),
        ),
        actions: [
          if (_q.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () => setState(_q.clear),
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: vault,
        builder: (context, _) {
          final folder = vault.get(widget.folderId);
          final inFolder = folder != null && !_everywhere;
          final results = [
            for (final n in vault.search(_q.text))
              if (!inFolder ||
                  (n.id != folder.id &&
                      vault.isDescendantOrSelf(n.id, folder.id)))
                n,
          ];
          final scope = folder == null
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        key: const Key('searchHere'),
                        label: Text(
                          'В «${folder.displayTitle}»',
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected: !_everywhere,
                        onSelected: (_) => setState(() => _everywhere = false),
                      ),
                      ChoiceChip(
                        key: const Key('searchEverywhere'),
                        label: const Text('Во всех папках'),
                        selected: _everywhere,
                        onSelected: (_) => setState(() => _everywhere = true),
                      ),
                    ],
                  ),
                );
          // What the query was understood as: "Персонажи", "★ 9+"…
          final q = parseSearch(_q.text);
          final understood = q.labels.isEmpty
              ? null
              : Padding(
                  key: const Key('searchFilters'),
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final l in q.labels)
                        Chip(
                          avatar: const Icon(Icons.filter_alt, size: 16),
                          label: Text(l),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                );
          Widget withScope(Widget body) => scope == null && understood == null
              ? body
              : Column(
                  children: [
                    ?scope,
                    ?understood,
                    Expanded(child: body),
                  ],
                );
          if (_q.text.trim().isEmpty) {
            return withScope(
              Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Ищет в названиях, тексте, списках, логинах, записях о людях и тегах.\n'
                    'Понимает и что ищете: «персонаж кагуя», «фильм 2019», '
                    '«аниме оценка 9+», «брошено».\n'
                    'Пароли и содержимое закрытых папок в поиск не попадают.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
              ),
            );
          }
          if (results.isEmpty) {
            return withScope(
              Center(
                child: Text(
                  inFolder
                      ? 'В этой папке ничего не найдено'
                      : 'Ничего не найдено',
                ),
              ),
            );
          }
          return withScope(
            ListView.builder(
              itemCount: results.length,
              itemBuilder: (c, i) {
                final n = results[i];
                return ListTile(
                  leading: SizedBox(
                    width: 40,
                    child: ItemIcon(node: n, size: 34),
                  ),
                  title: Text(
                    n.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      pathLabel(vault, n),
                      if (!n.isFolder) _snippet(n, _q.text),
                    ].where((s) => s.isNotEmpty).join('\n'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => openNode(context, n),
                  onLongPress: () => showItemActions(context, n),
                );
              },
            ),
          );
        },
      ),
    );
  }

  String _snippet(Node n, String q) {
    final word = q.trim().split(RegExp(r'\s+')).first.toLowerCase();
    final text = n.searchText
        .replaceAll('\n', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final i = text.toLowerCase().indexOf(word);
    if (i < 0) return '';
    final start = (i - 30).clamp(0, text.length);
    final end = (i + 60).clamp(0, text.length);
    return '${start > 0 ? '…' : ''}${text.substring(start, end)}${end < text.length ? '…' : ''}';
  }
}
