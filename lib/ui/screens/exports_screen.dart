import 'dart:async';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/exported_packs.dart';
import '../../services/platform_services.dart' show PickedFile;
import '../app_scope.dart';
import '../dialogs/dialogs.dart' show confirm;
import '../dialogs/note_info.dart' show humanSize;
import '../parts/made_file.dart';
import '../parts/split_screen.dart';
import '../theme.dart';
import '../widgets/toasts.dart';

/// «Выгруженные файлы»: folder files exported in the last day, to send or
/// save again. [folderId] narrows the list to one folder.
class ExportsScreen extends StatefulWidget {
  final String? folderId;
  const ExportsScreen({super.key, this.folderId});

  @override
  State<ExportsScreen> createState() => _ExportsScreenState();
}

class _ExportsScreenState extends State<ExportsScreen> {
  Future<(List<ExportedPack>, List<File>)>? _f;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _f ??= _load();
  }

  Future<(List<ExportedPack>, List<File>)> _load() async {
    // The decoy notebook must not reveal the real one's exported packs.
    if (context.app.isDecoy) return (const <ExportedPack>[], const <File>[]);
    final dir = await context.services.appDir();
    final all = await listExports(dir);
    final made = widget.folderId == null ? await listMade(dir) : const <File>[];
    return (
      [
        for (final p in all)
          if (widget.folderId == null || p.folderId == widget.folderId) p,
      ],
      made,
    );
  }

  void _reload() => setState(() {
    _f = _load();
  });

  String _left(ExportedPack p) {
    final d = p.expires.difference(DateTime.now());
    if (d.inHours >= 1) return 'удалится через ${d.inHours} ч';
    return 'удалится через ${d.inMinutes.clamp(1, 59)} мин';
  }

  Future<void> _save(ExportedPack p) async {
    final services = context.services;
    try {
      final s = await services.saveToDevice(p.file, p.name, image: false);
      Toasts.instance.show(
        'Сохранено «${s.name}»\nГде: ${s.place}',
        action: s.uri.isEmpty
            ? null
            : ToastAction('ОТКРЫТЬ', () => services.openSaved(s)),
      );
    } catch (e) {
      Toasts.instance.show('Не удалось сохранить: $e');
    }
  }

  Future<void> _delete(ExportedPack p) async {
    if (!await confirm(
      context,
      'Удалить файл «${p.name}»?',
      message: 'То, что выгружали, в Notty останется.',
      ok: 'УДАЛИТЬ',
      danger: true,
    )) {
      return;
    }
    await p.file.parent.delete(recursive: true);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final fmt = DateFormat('d MMM, HH:mm', 'ru');
    return Scaffold(
      appBar: AppBar(title: const Text('Выгруженные файлы')),
      body: FutureBuilder<(List<ExportedPack>, List<File>)>(
        future: _f,
        builder: (c, s) {
          if (!s.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final (list, made) = s.data!;
          if (list.isEmpty && made.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Пусто. Удержите папку или заметку → «Выгрузить в файл»: файл '
                  'хранится здесь сутки: его можно отправить или сохранить '
                  'ещё раз.',
                  key: const Key('exportsEmpty'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            );
          }
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Последний файл каждой папки и заметки хранится сутки после выгрузки.',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
              for (final p in list)
                ListTile(
                  key: Key('export_${p.folderId}'),
                  leading: const Icon(Icons.folder_zip),
                  title: Text(
                    vault.get(p.folderId) == null
                        ? p.name
                        : vault.nameOf(p.folderId),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${fmt.format(p.made)} · '
                    '${humanSize(p.file.lengthSync())} · ${_left(p)}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: Key('exportSplit_${p.folderId}'),
                        tooltip: 'Разделить на части',
                        icon: const Icon(Icons.call_split),
                        onPressed: () =>
                            splitFile(context, PickedFile(p.file, () async {})),
                      ),
                      IconButton(
                        key: Key('exportShare_${p.folderId}'),
                        tooltip: 'Отправить',
                        icon: const Icon(Icons.share),
                        onPressed: () => context.services.shareFile(
                          p.file,
                          text:
                              'Папка Notty: '
                              '${vault.get(p.folderId) == null ? p.name : vault.nameOf(p.folderId)}',
                        ),
                      ),
                      IconButton(
                        key: Key('exportSave_${p.folderId}'),
                        tooltip: 'Сохранить на телефон',
                        icon: const Icon(Icons.download),
                        onPressed: () => _save(p),
                      ),
                      IconButton(
                        key: Key('exportDelete_${p.folderId}'),
                        tooltip: 'Удалить',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _delete(p),
                      ),
                    ],
                  ),
                ),
              if (made.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    'Части больших файлов и собранное из них, тоже сутки.',
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                ),
                for (final (i, f) in made.indexed)
                  ListTile(
                    key: Key('made_$i'),
                    leading: const Icon(Icons.call_split),
                    title: Text(
                      f.uri.pathSegments.last,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(humanSize(f.lengthSync())),
                    trailing: IconButton(
                      key: Key('madeDelete_$i'),
                      tooltip: 'Удалить',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await f.exists()) await f.delete();
                        if (mounted) _reload();
                      },
                    ),
                    onTap: () => showMade(context, f),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

Future<void> openExports(BuildContext context, {String? folderId}) =>
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ExportsScreen(folderId: folderId),
      ),
    );
