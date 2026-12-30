import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../../data/trash_rules.dart';
import '../export_text.dart';
import '../theme.dart';
import '../trash_filter_ui.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/gallery_home.dart' show MediaTrashScreen;
import '../widgets/item_icon.dart';
import '../widgets/node_grid.dart';
import '../widgets/note_media.dart' show iconOf;
import '../widgets/quiet_builder.dart';
import '../loved.dart';
import '../ages/age_gate.dart';
import '../ages/prove.dart';

class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key});

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  TrashFilter _filter = TrashFilter();
  static const _kinds = {'note', 'folder'};
  final _selected = <String>{};

  void _toggle(Node n) => setState(() {
    if (!_selected.remove(n.id)) _selected.add(n.id);
  });

  List<Node> _picked(List<Node> items) => [
    for (final n in items)
      if (_selected.contains(n.id)) n,
  ];

  AppBar _pickBar(BuildContext context, List<Node> items) => AppBar(
    leading: IconButton(
      key: const Key('trashPickOff'),
      icon: const Icon(Icons.close),
      onPressed: () => setState(_selected.clear),
    ),
    title: Text('${_selected.length} из ${items.length}'),
    actions: [
      IconButton(
        key: const Key('trashPickAll'),
        tooltip: 'Выбрать всё',
        icon: const Icon(Icons.select_all),
        onPressed: () => setState(
          () => _selected.length == items.length
              ? _selected.clear()
              : _selected.addAll(items.map((n) => n.id)),
        ),
      ),
      IconButton(
        key: const Key('trashPickRestore'),
        tooltip: 'Восстановить',
        icon: const Icon(Icons.restore, color: NColors.ok),
        onPressed: () async {
          final l = _picked(items);
          for (final n in l) {
            await context.vault.restore(n.id);
          }
          if (!context.mounted) return;
          setState(_selected.clear);
          showSnack(context, 'Восстановлено: ${l.length}');
        },
      ),
      IconButton(
        key: const Key('trashPickDelete'),
        tooltip: 'Удалить навсегда',
        icon: const Icon(Icons.delete_forever, color: NColors.danger),
        onPressed: () async {
          final vault = context.vault;
          final l = _picked(items);
          if (!await proveIf(context, AskAt.purge, 'Удалить навсегда') ||
              !context.mounted) {
            return;
          }
          if (!await confirmLoved(
            context,
            'Удалить навсегда: ${l.length}?',
            loved: lovedIn(vault, l, trashed: true),
            message: 'Вместе с фото и файлами, вернуть будет нельзя.',
          )) {
            return;
          }
          for (final n in l) {
            await vault.purge(n.id);
          }
          if (mounted) setState(_selected.clear);
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final now = vault.clock();
        final found = [
          for (final t in trashOf(vault))
            if (t.node != null && _filter.fits(t, now)) t,
        ];
        final bin = [
          for (final n in vault.trashed())
            if (!vault.isAgeOut(n)) n,
        ];
        final any = bin.isNotEmpty;
        final items = [for (final t in found) t.node!];
        final files = trashShown(vault).length;
        final asList = vault.settings.trashList;
        final here = {for (final n in items) n.id};
        _selected.removeWhere((id) => !here.contains(id));
        final picking = _selected.isNotEmpty;
        return PopScope(
          canPop: !picking,
          onPopInvokedWithResult: (did, _) {
            if (!did) setState(_selected.clear);
          },
          child: Scaffold(
            appBar: picking
                ? _pickBar(context, items)
                : AppBar(
                    title: const Text('Корзина'),
                    actions: [
                      if (any)
                        IconButton(
                          key: const Key('trashFilter'),
                          tooltip: 'Фильтр',
                          icon: Icon(
                            Icons.filter_alt,
                            color: _filter.isEmpty ? null : NColors.yellow,
                          ),
                          onPressed: () async {
                            final r = await editTrashFilter(
                              context,
                              _filter,
                              kinds: _kinds,
                            );
                            if (r != null && mounted) {
                              setState(() => _filter = r.$1);
                            }
                          },
                        ),
                      if (items.isNotEmpty)
                        IconButton(
                          key: const Key('trashView'),
                          tooltip: asList ? 'Сеткой' : 'Списком',
                          icon: Icon(
                            asList ? Icons.grid_view : Icons.view_list,
                          ),
                          onPressed: () => vault.saveSettings(
                            vault.settings.copyWith(trashList: !asList),
                          ),
                        ),
                      if (any && _filter.isEmpty)
                        TextButton(
                          onPressed: () async {
                            if (!await proveIf(
                                  context,
                                  AskAt.purge,
                                  'Очистить корзину',
                                ) ||
                                !context.mounted) {
                              return;
                            }
                            if (await confirmLoved(
                              context,
                              'Очистить корзину?',
                              loved: lovedIn(vault, bin, trashed: true),
                              message: 'Всё будет удалено навсегда, вместе с фото и файлами.',
                            )) {
                              for (final n in bin) {
                                await vault.purge(n.id);
                              }
                            }
                          },
                          child: const Text('ОЧИСТИТЬ'),
                        ),
                    ],
                  ),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (files > 0)
                  ListTile(
                    key: const Key('trashFiles'),
                    dense: true,
                    leading: const Icon(Icons.photo_library_outlined),
                    title: Text('Удалённые фото, видео и звуки · $files'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const MediaTrashScreen(),
                      ),
                    ),
                  ),
                if (!_filter.isEmpty)
                  TrashFilterLine(
                    filter: _filter,
                    found: found,
                    kinds: _kinds,
                    onChanged: (f) => setState(() => _filter = f),
                    onPurge: () => purgeFound(context, found),
                  ),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Text(
                            any
                                ? 'Под фильтр ничего не подошло'
                                : 'Корзина пуста.\nУдалённое хранится '
                                      '${vault.settings.trashDays} дней.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: NColors.textDim),
                          ),
                        )
                      : !asList
                      ? NodeGrid(
                          nodes: items,
                          selected: _selected,
                          onTap: (n) =>
                              picking ? _toggle(n) : _actions(context, n),
                          onLongPress: _toggle,
                        )
                      : ListView.builder(
                          itemCount: items.length,
                          itemBuilder: (c, i) {
                            final n = items[i];
                            final inside = n.isFolder
                                ? vault.childCount(n.id)
                                : 0;
                            return ListTile(
                              selected: _selected.contains(n.id),
                              onTap: () =>
                                  picking ? _toggle(n) : _actions(context, n),
                              onLongPress: () => _toggle(n),
                              leading: picking
                                  ? Icon(
                                      _selected.contains(n.id)
                                          ? Icons.check_circle
                                          : Icons.circle_outlined,
                                      color: NColors.yellow,
                                    )
                                  : SizedBox(
                                      width: 40,
                                      child: ItemIcon(node: n, size: 34),
                                    ),
                              title: Text(n.displayTitle),
                              subtitle: Text(
                                [
                                  'Удалено ${DateFormat('d MMM yyyy, HH:mm', 'ru').format(n.deletedAt!)}',
                                  if (inside > 0) 'внутри: $inside',
                                ].join(' · '),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Восстановить',
                                    icon: const Icon(
                                      Icons.restore,
                                      color: NColors.ok,
                                    ),
                                    onPressed: () async {
                                      await vault.restore(n.id);
                                      if (context.mounted) {
                                        showSnack(context, 'Восстановлено');
                                      }
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Удалить навсегда',
                                    icon: const Icon(
                                      Icons.delete_forever,
                                      color: NColors.danger,
                                    ),
                                    onPressed: () async {
                                      if (await _prove(context) &&
                                          context.mounted &&
                                          await confirmLoved(
                                            context,
                                            'Удалить навсегда?',
                                            loved: lovedIn(vault, [
                                              n,
                                            ], trashed: true),
                                            message: n.displayTitle,
                                          )) {
                                        await vault.purge(n.id);
                                      }
                                    },
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _when(BuildContext context, Node n) {
    final inside = n.isFolder ? context.vault.childCount(n.id) : 0;
    return [
      'Удалено ${DateFormat('d MMM yyyy, HH:mm', 'ru').format(n.deletedAt!)}',
      if (inside > 0) 'внутри: $inside',
    ].join(' · ');
  }

  static Future<bool> _prove(BuildContext context) =>
      proveIf(context, AskAt.purge, 'Удалить навсегда');

  /// A tap in the grid: restore or delete for good.
  Future<void> _actions(BuildContext context, Node n) async {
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
                leading: SizedBox(
                  width: 40,
                  child: ItemIcon(node: n, size: 34),
                ),
                title: Text(n.displayTitle),
                subtitle: Text(_when(context, n)),
              ),
              if (n.isFolder)
                ListTile(
                  key: const Key('trashPeek'),
                  leading: const Icon(Icons.folder_open),
                  title: const Text('Заглянуть внутрь'),
                  subtitle: const Text('посмотреть, прежде чем удалять'),
                  onTap: () => Navigator.pop(c, 'peek'),
                ),
              ListTile(
                key: const Key('trashRestore'),
                leading: const Icon(Icons.restore, color: NColors.ok),
                title: const Text('Восстановить'),
                onTap: () => Navigator.pop(c, 'restore'),
              ),
              ListTile(
                key: const Key('trashDelete'),
                leading: const Icon(
                  Icons.delete_forever,
                  color: NColors.danger,
                ),
                title: const Text(
                  'Удалить навсегда',
                  style: TextStyle(color: NColors.danger),
                ),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r == 'peek') return peekFolder(context, n);
    if (r == 'restore') {
      await vault.restore(n.id);
      if (context.mounted) showSnack(context, 'Восстановлено');
    } else if (await _prove(context) &&
        context.mounted &&
        await confirmLoved(
          context,
          'Удалить навсегда?',
          loved: lovedIn(vault, [n], trashed: true),
          message: n.displayTitle,
        )) {
      await vault.purge(n.id);
    }
  }
}

/// Its password is asked for in the trash as well.
Future<void> peekFolder(BuildContext context, Node folder) async {
  if (!await ensureFolderOpen(context, context.vault, folder)) return;
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => TrashPeekScreen(folder: folder)),
  );
}

/// A read-only look inside a folder that sits in the trash, so one can see
/// what is in it before deciding to delete it for good. Its own children are
/// not trashed (only the folder is), so [children] reaches them; sub-folders
/// open the same way, one level deeper.
class TrashPeekScreen extends StatelessWidget {
  final Node folder;
  const TrashPeekScreen({super.key, required this.folder});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final kids = vault.children(folder.id).toList()
      ..sort((a, b) {
        final f = (a.isFolder ? 0 : 1).compareTo(b.isFolder ? 0 : 1);
        return f != 0 ? f : naturalCompare(a.displayTitle, b.displayTitle);
      });
    return Scaffold(
      appBar: AppBar(title: Text(folder.displayTitle)),
      body: kids.isEmpty
          ? Center(
              child: Text('Пусто', style: TextStyle(color: NColors.textDim)),
            )
          : ListView.builder(
              itemCount: kids.length,
              itemBuilder: (c, i) {
                final n = kids[i];
                final inside = n.isFolder ? vault.children(n.id).length : 0;
                return ListTile(
                  leading: SizedBox(
                    width: 40,
                    child: ItemIcon(node: n, size: 32),
                  ),
                  title: Text(
                    n.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: n.isFolder
                      ? Text('Папка · внутри $inside')
                      : (n.attachments.isNotEmpty
                            ? Text(
                                'Вложений: ${agesIn(vault, n.attachments).length}',
                              )
                            : null),
                  trailing: n.isFolder
                      ? Icon(Icons.chevron_right, color: NColors.textDim)
                      : null,
                  onTap: () => n.isFolder
                      ? peekFolder(context, n)
                      : Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => _TrashPeekNote(note: n),
                          ),
                        ),
                );
              },
            ),
    );
  }
}

/// A note of a folder in the trash: its words and pictures, nothing to edit.
class _TrashPeekNote extends StatelessWidget {
  final Node note;
  const _TrashPeekNote({required this.note});

  @override
  Widget build(BuildContext context) {
    // Passwords are not shown on the way to the bin.
    final text = exportText(note, vault: context.vault, secrets: false).trim();
    final seen = agesIn(context.vault, note.attachments);
    final images = [
      for (final a in seen)
        if (a.kind == AttachmentKind.image) a,
    ];
    final others = [
      for (final a in seen)
        if (a.kind != AttachmentKind.image) a,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(note.displayTitle)),
      body: ListView(
        key: const Key('trashPeekNote'),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
        children: [
          if (text.isNotEmpty)
            Text(text, style: const TextStyle(fontSize: 16, height: 1.4)),
          if (images.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: GridView.count(
                padding: EdgeInsets.zero,
                crossAxisCount: 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                children: [
                  for (final a in images) EncryptedImage(attachmentId: a.id),
                ],
              ),
            ),
          for (final a in others)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(iconOf(a)),
              title: Text(a.name),
            ),
        ],
      ),
    );
  }
}
