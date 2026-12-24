import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/vault.dart';
import '../app_scope.dart';
import '../changes_view.dart';
import '../dialogs/dialogs.dart';
import '../export_text.dart';
import '../theme.dart';

/// Earlier versions of a note; any of them can be put back.
class HistoryScreen extends StatefulWidget {
  final String nodeId;
  const HistoryScreen({super.key, required this.nodeId});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late Future<List<NoteVersion>> _f = context.vault.versions(widget.nodeId);

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final node = vault.get(widget.nodeId);
    return Scaffold(
      appBar: AppBar(title: const Text('История версий')),
      body: node == null
          ? const SizedBox.shrink()
          : FutureBuilder<List<NoteVersion>>(
              future: _f,
              builder: (context, s) {
                if (!s.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final list = s.data!;
                if (list.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'Пока нет прошлых версий. Они появляются, когда вы '
                        'меняете заметку (не чаще раза в 10 минут, до 30 штук).',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (c, i) {
                    final v = list[i];
                    final preview = exportText(
                      v.asNode(node),
                      vault: vault,
                      secrets: false,
                    );
                    return ListTile(
                      key: Key('version_$i'),
                      leading: const Icon(Icons.history),
                      title: Text(
                        DateFormat('d MMMM yyyy, HH:mm', 'ru').format(v.at),
                      ),
                      subtitle: Text(
                        preview,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => _open(v),
                    );
                  },
                );
              },
            ),
    );
  }

  Future<void> _open(NoteVersion v) async {
    final vault = context.vault;
    final node = vault.get(widget.nodeId);
    if (node == null) return;
    final restore = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (c) => DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              title: Text(DateFormat('d MMM yyyy, HH:mm', 'ru').format(v.at)),
              bottom: const TabBar(
                tabs: [
                  Tab(text: 'Как было'),
                  Tab(key: Key('versionChanges'), text: 'Что стало другим'),
                ],
              ),
            ),
            body: TabBarView(
              children: [
                ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    SelectableText(
                      exportText(v.asNode(node), vault: vault),
                      style: const TextStyle(fontSize: 16, height: 1.4),
                    ),
                  ],
                ),
                ChangesView(was: v.asNode(node), now: node.clone()),
              ],
            ),
            bottomNavigationBar: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: FilledButton.icon(
                  key: const Key('restoreVersion'),
                  icon: const Icon(Icons.restore),
                  label: const Text('Вернуть эту версию'),
                  onPressed: () => Navigator.pop(c, true),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (restore != true || !mounted) return;
    await vault.restoreVersion(node, v);
    if (!mounted) return;
    showSnack(
      context,
      'Версия возвращена. Прежний текст тоже сохранён в истории',
    );
    Navigator.pop(context, true);
  }

  @override
  void didUpdateWidget(HistoryScreen old) {
    super.didUpdateWidget(old);
    _f = context.vault.versions(widget.nodeId);
  }
}
