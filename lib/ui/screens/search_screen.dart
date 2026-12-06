import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _q = TextEditingController();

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
          decoration: const InputDecoration(
            hintText: 'Поиск по всем заметкам',
            filled: false,
          ),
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
          final results = vault.search(_q.text);
          if (_q.text.trim().isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Ищет в названиях, тексте, списках, логинах, записях о людях и тегах.\n'
                  'Пароли и содержимое закрытых папок в поиск не попадают.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            );
          }
          if (results.isEmpty) {
            return const Center(child: Text('Ничего не найдено'));
          }
          return ListView.builder(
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
