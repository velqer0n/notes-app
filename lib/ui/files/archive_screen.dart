import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/natural_sort.dart';
import '../../data/boxes.dart';
import '../../data/models.dart';
import '../../data/phone_folder.dart' show kindOfName;
import '../../data/story.dart' show manyWord;
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../manga/file_to_comic.dart';
import '../media_add.dart' show addFilesTo;
import '../share_in.dart' show receiveShared;
import '../theme.dart';
import '../widgets/attachments_view.dart'
    show decryptToTemp, formatSize, forPhone;
import 'guest_screen.dart';

Future<void> openArchive(BuildContext context, Attachment a, {Node? node}) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ArchiveScreen(
          file: a,
          node: node,
          onMake: node == null || !mayBeComic(a) || context.vault.isGuest(node)
              ? null
              : () {
                  if (context.mounted) unawaited(fileToComic(context, node, a));
                },
        ),
      ),
    );

/// The pages of [a] in the reader, as they lie; no note is made.
Future<void> readArchiveComic(BuildContext context, Attachment a) async {
  final f = await decryptToTemp(context, a);
  // The guest removes the file it is given.
  final copy = await f.copy('${f.path}.look');
  if (!context.mounted) return;
  await openGuest(
    context,
    SharedData(
      files: [SharedFile(copy.path, a.name, 'application/zip')],
      view: true,
    ),
  );
}

/// What lies in an archive: folder by folder, to look at a file or to take
/// some of them out.
class ArchiveScreen extends StatefulWidget {
  final Attachment file;

  /// The note the archive lies in.
  final Node? node;

  /// Makes a comic of it, when its note may hold one.
  final VoidCallback? onMake;
  const ArchiveScreen({super.key, required this.file, this.node, this.onMake});

  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends State<ArchiveScreen> {
  late final PlatformServices _services = context.services;
  bool _started = false, _busy = false;
  File? _plain;
  Box? _box;
  String? _error;

  /// The folder open now, «» = the archive itself.
  String _at = '';
  String _find = '';
  bool _searching = false;
  final _chosen = <int>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_open());
  }

  @override
  void dispose() {
    final f = _plain;
    if (f != null) unawaited(f.delete().then((_) {}, onError: (_) {}));
    super.dispose();
  }

  Future<void> _open([String password = '']) async {
    try {
      final f = _plain ??= await decryptToTemp(context, widget.file);
      final b = await Box.open(_services, f, password: password);
      if (mounted) setState(() => _box = b);
    } on BoxException catch (e) {
      if (!mounted) return;
      if (e.locked) {
        final p = await _password();
        if (p != null) return _open(p);
      }
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Архив не читается');
    }
  }

  Future<String?> _password() => promptText(
    context,
    'Архив под паролем',
    hint: 'Пароль этого архива',
    ok: 'ОТКРЫТЬ',
    required: true,
  );

  /// [which] taken out, with their own names; null = did not work (said).
  Future<List<SharedFile>?> _take(List<BoxEntry> which) async {
    final box = _box!;
    setState(() => _busy = true);
    try {
      final top = await _services.tempDir();
      while (true) {
        final dir = await top.createTemp('out_');
        try {
          final got = await box.take(which, dir);
          return [
            for (final MapEntry(:key, :value) in got.entries)
              SharedFile(
                value.path,
                p.posix.basename(key.name),
                switch (kindOfName(key.name)) {
                  AttachmentKind.image => 'image/*',
                  AttachmentKind.video => 'video/*',
                  AttachmentKind.audio => 'audio/*',
                  _ => 'application/octet-stream',
                },
              ),
          ];
        } on BoxException catch (e) {
          await dir.delete(recursive: true);
          if (!mounted) return null;
          if (!e.locked) {
            showSnack(context, e.message);
            return null;
          }
          if (box.password.isNotEmpty) {
            showSnack(context, 'Пароль не подошёл');
          }
          final said = await _password();
          if (said == null) return null;
          box.password = said;
        }
      }
    } catch (_) {
      if (mounted) showSnack(context, 'Не получилось достать');
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _look(BoxEntry e) async {
    final got = await _take([e]);
    if (got == null || !mounted) return;
    await openGuest(context, SharedData(files: got, view: true));
  }

  bool get _keeps => widget.onMake != null;

  Future<void> _comic() async {
    final f = _plain;
    if (f == null) return;
    // The guest removes the file it is given.
    final copy = await f.copy('${f.path}.look');
    if (!mounted) return;
    await openGuest(
      context,
      SharedData(
        files: [SharedFile(copy.path, widget.file.name, 'application/zip')],
        view: true,
      ),
    );
  }

  Future<void> _out() async {
    final which = [
      for (final e in _box!.files)
        if (_chosen.contains(e.at)) e,
    ];
    final node = widget.node;
    final vault = context.vault;
    final here = node != null && !vault.isGuest(node);
    final where = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('Достать: ${_files(which.length)}')),
            if (here)
              ListTile(
                key: const Key('boxHere'),
                leading: const Icon(Icons.note_add_outlined),
                title: Text('В «${node.displayTitle}»'),
                subtitle: const Text('рядом с архивом'),
                onTap: () => Navigator.pop(c, 'here'),
              ),
            ListTile(
              key: const Key('boxOther'),
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('В другое место…'),
              subtitle: const Text('новая заметка, комикс, рассказ'),
              onTap: () => Navigator.pop(c, 'other'),
            ),
            ListTile(
              key: const Key('boxPhone'),
              leading: const Icon(Icons.download_outlined),
              title: const Text('Скачать на телефон'),
              onTap: () => Navigator.pop(c, 'phone'),
            ),
          ],
        ),
      ),
    );
    if (where == null || !mounted) return;
    final got = await _take(which);
    if (got == null || !mounted) return;
    setState(_chosen.clear);
    final d = SharedData(files: got);
    if (where == 'other') return receiveShared(context, d);
    if (where == 'phone') {
      var done = 0;
      for (final f in got) {
        try {
          final (ready, name) = await forPhone(_services, File(f.path), f.name);
          await _services.saveToDevice(ready, name, image: f.isImage);
          done++;
        } catch (_) {}
      }
      await d.discard();
      if (mounted) {
        showSnack(
          context,
          done == got.length
              ? 'Скачано: ${_files(done)}'
              : 'Скачано $done из ${got.length}',
        );
      }
      return;
    }
    final batch = await addFilesTo(
      context,
      node!,
      [for (final f in got) File(f.path)],
      names: [for (final f in got) f.name],
      as: [for (final f in got) kindOfName(f.name)],
    );
    if (batch == null) {
      await d.discard();
    } else {
      unawaited(batch.gone.then((_) => d.discard()));
    }
  }

  static String _files(int n) => '$n ${manyWord(n, 'файл', 'файла', 'файлов')}';

  @override
  Widget build(BuildContext context) {
    final b = _box;
    return PopScope(
      canPop: _at.isEmpty && _chosen.isEmpty,
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        setState(() {
          if (_chosen.isNotEmpty) return _chosen.clear();
          final up = p.posix.dirname(_at);
          _at = up == '.' ? '' : up;
        });
      },
      child: Scaffold(
        appBar: AppBar(
          title: _searching
              ? TextField(
                  key: const Key('boxWords'),
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Найти в архиве'),
                  onChanged: (s) => setState(() => _find = s.trim()),
                )
              : Text(
                  _at.isEmpty ? widget.file.name : p.posix.basename(_at),
                  overflow: TextOverflow.ellipsis,
                ),
          actions: [
            if (b != null) ...[
              IconButton(
                key: const Key('boxSearch'),
                tooltip: 'Поиск',
                icon: Icon(_searching ? Icons.close : Icons.search),
                onPressed: () => setState(() {
                  _searching = !_searching;
                  _find = '';
                }),
              ),
              IconButton(
                key: const Key('boxAll'),
                tooltip: 'Выбрать все',
                icon: const Icon(Icons.select_all),
                onPressed: () => setState(() {
                  final all = {for (final e in _under(b)) e.at};
                  _chosen.containsAll(all)
                      ? _chosen.removeAll(all)
                      : _chosen.addAll(all);
                }),
              ),
            ],
          ],
          bottom: _busy
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(3),
                  child: LinearProgressIndicator(minHeight: 3),
                )
              : null,
        ),
        body: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              )
            : b == null
            ? const Center(child: CircularProgressIndicator())
            : _list(b),
        bottomNavigationBar: _chosen.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: FilledButton.icon(
                    key: const Key('boxTake'),
                    icon: const Icon(Icons.unarchive_outlined),
                    label: Text('Достать ${_files(_chosen.length)}'),
                    onPressed: _busy ? null : () => unawaited(_out()),
                  ),
                ),
              ),
      ),
    );
  }

  /// What is seen now with all that lies deeper.
  List<BoxEntry> _under(Box b) => [
    for (final e in b.files)
      if ((_at.isEmpty || e.name.startsWith('$_at/')) &&
          (_find.isEmpty || e.name.toLowerCase().contains(_find.toLowerCase())))
        e,
  ];

  Widget _list(Box b) {
    final under = _under(b);
    final dirs = <String, int>{};
    final files = <BoxEntry>[];
    for (final e in under) {
      final rest = _at.isEmpty ? e.name : e.name.substring(_at.length + 1);
      final cut = rest.indexOf('/');
      if (_find.isEmpty && cut > 0) {
        final d = rest.substring(0, cut);
        dirs[d] = (dirs[d] ?? 0) + 1;
      } else {
        files.add(e);
      }
    }
    files.sort((x, y) => naturalCompare(x.name, y.name));
    final folders = dirs.keys.toList()..sort(naturalCompare);
    final comic = _at.isEmpty && _find.isEmpty && b.isComic;
    final head = [
      if (comic)
        ListTile(
          key: const Key('boxComic'),
          leading: Icon(Icons.auto_stories, color: context.accent),
          title: const Text('Читать как комикс'),
          subtitle: Text('страниц: ${b.files.length}'),
          onTap: () => unawaited(_comic()),
        ),
      if (comic && _keeps)
        ListTile(
          key: const Key('boxMakeComic'),
          leading: Icon(Icons.library_add_outlined, color: context.accent),
          title: const Text('Сделать комиксом'),
          subtitle: const Text('с главами, местом чтения и отметками'),
          onTap: () {
            // Back in the note: it turns into the comic itself.
            final under = widget.onMake!;
            Navigator.pop(context);
            under();
          },
        ),
      if (b.locked)
        const ListTile(
          leading: Icon(Icons.lock_outline),
          title: Text('Архив под паролем'),
          subtitle: Text('спросится, когда откроете файл'),
        ),
      if (under.isEmpty)
        ListTile(
          title: Text(_find.isEmpty ? 'Архив пустой' : 'Ничего не нашлось'),
        ),
    ];
    return ListView.builder(
      itemCount: head.length + folders.length + files.length,
      itemBuilder: (_, i) {
        if (i < head.length) return head[i];
        i -= head.length;
        if (i < folders.length) {
          final d = folders[i];
          return ListTile(
            key: Key('boxDir_$d'),
            leading: Icon(Icons.folder, color: context.accent),
            title: Text(d),
            subtitle: Text(_files(dirs[d]!)),
            onTap: () => setState(() => _at = _at.isEmpty ? d : '$_at/$d'),
          );
        }
        final e = files[i - folders.length];
        final on = _chosen.contains(e.at);
        void tick() =>
            setState(() => on ? _chosen.remove(e.at) : _chosen.add(e.at));
        return ListTile(
          key: Key('boxFile_${e.at}'),
          selected: on,
          leading: Icon(switch (kindOfName(e.name)) {
            AttachmentKind.image => Icons.image_outlined,
            AttachmentKind.video => Icons.movie_outlined,
            AttachmentKind.audio => Icons.audiotrack,
            _ => Icons.insert_drive_file_outlined,
          }),
          title: Text(
            _find.isEmpty ? p.posix.basename(e.name) : e.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(formatSize(e.size)),
          trailing: Checkbox(
            key: Key('boxTick_${e.at}'),
            value: on,
            onChanged: (_) => tick(),
          ),
          onTap: _busy
              ? null
              : _chosen.isNotEmpty
              ? tick
              : () => unawaited(_look(e)),
          onLongPress: tick,
        );
      },
    );
  }
}
