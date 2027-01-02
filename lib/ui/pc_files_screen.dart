import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../data/folder_pack.dart' show packExtension;
import '../data/models.dart';
import '../data/phone_folder.dart' show commonFolder;
import '../data/story.dart' show manyWord;
import '../services/background_work.dart';
import '../services/pc_link.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'folder_pack_ui.dart';
import 'manga/file_browser.dart';
import 'manga/phone_folder_screen.dart';
import 'media_add.dart' show kindOfFile;
import 'pc_link_screen.dart';
import 'share_in.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart';

/// What came from the computer, with the folders it lay in there.
class PcSource extends BrowseSource {
  @override
  String get root => '/pc';

  List<Incoming> get _all => [
    for (final f in PcLink.instance.incoming)
      if (f.whole) f,
  ];
  static String pathOf(Incoming f) => '/pc/${f.path}';

  @override
  String titleOf(String path) =>
      path == root ? PcLink.instance.placeName : p.posix.basename(path);

  BrowseEntry _entry(Incoming f, String path) =>
      BrowseEntry(path, file: f.file, size: f.size, time: f.at);

  /// Two of one name in one folder (sent, changed, sent again) are both
  /// here: the later one's path gets its key.
  Map<String, Incoming> get byPath {
    final out = <String, Incoming>{};
    for (final f in _all) {
      final path = pathOf(f);
      out[out.containsKey(path)
              ? '${p.posix.withoutExtension(path)} (${f.key.substring(0, 4)})'
                    '${p.posix.extension(path)}'
              : path] =
          f;
    }
    return out;
  }

  @override
  Future<BrowseEntry?> fileAt(String path) async => switch (byPath[path]) {
    final f? => _entry(f, path),
    _ => null,
  };

  @override
  Future<List<BrowseEntry>> list(String at) async {
    final folders = <String, Set<String>>{};
    final files = <BrowseEntry>[];
    for (final MapEntry(key: path, value: f) in byPath.entries) {
      if (!p.posix.isWithin(at, path)) continue;
      final parts = p.posix.relative(path, from: at).split('/');
      if (parts.length == 1) {
        files.add(_entry(f, path));
      } else {
        (folders[parts.first] ??= {}).add(parts[1]);
      }
    }
    return [
      for (final MapEntry(:key, :value) in folders.entries)
        BrowseEntry('$at/$key', count: value.length),
      ...files,
    ];
  }
}

/// «С компьютера»: only what was sent from it, to be looked at, ticked and
/// put into the notebook. Each file goes from here as soon as it is there.
class PcFilesScreen extends StatefulWidget {
  const PcFilesScreen({super.key});

  @override
  State<PcFilesScreen> createState() => _PcFilesScreenState();
}

class _PcFilesScreenState extends State<PcFilesScreen> {
  final _source = PcSource();
  final _state = BrowseState('/pc');
  final _browser = GlobalKey<FileBrowserState>();
  bool _asked = false;
  int _seen = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    PcLink.instance.addListener(_changed);
    unawaited(PcLink.instance.look(context.services));
  }

  @override
  void dispose() {
    PcLink.instance.removeListener(_changed);
    super.dispose();
  }

  /// Something came or went; the bytes on their way are not it.
  void _changed() {
    if (!mounted) return;
    final now = Object.hashAll([
      for (final f in PcLink.instance.incoming)
        if (f.whole) f.key,
    ]);
    if (now == _seen) return;
    _seen = now;
    final all = _source.byPath.keys.toList();
    _state.chosen.removeWhere(
      (path, _) => !all.any((s) => s == path || p.posix.isWithin(path, s)),
    );
    while (_state.at != _source.root &&
        !all.any((s) => p.posix.isWithin(_state.at, s))) {
      _state.at = p.posix.dirname(_state.at);
    }
    setState(() {});
    unawaited(_browser.currentState?.load());
  }

  /// The ticked; nothing ticked: all of the folder that is open.
  Future<List<(String, Incoming)>> _chosen() async {
    final by = _source.byPath;
    final l = await _source.under(
      _state.chosen.isEmpty ? [_state.at] : _state.chosen.keys,
    );
    return [
      for (final e in l)
        if (by[e.path] case final f?) (e.path, f),
    ];
  }

  Future<void> _sort() async {
    final l = await _chosen();
    if (l.isEmpty || !mounted) return;
    if (l.every((e) => e.$2.name.toLowerCase().endsWith('.$packExtension'))) {
      await importFolderFlow(
        context,
        null,
        picked: [
          for (final (_, f) in l) PickedFile(f.file, () async {}, name: f.name),
        ],
        whenIn: () async {
          for (final (_, f) in l) {
            await PcLink.instance.remove(f);
          }
        },
      );
      return;
    }
    final at = l.length == 1
        ? p.posix.dirname(l.single.$1)
        : commonFolder([for (final e in l) e.$1]);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => PhoneFolderScreen(
          parentId: null,
          given: [
            for (final (path, f) in l)
              if (!f.name.toLowerCase().endsWith('.$packExtension'))
                (f.file, p.posix.relative(path, from: at)),
          ],
          givenName: _source.titleOf(at),
          onTaken: ReceivedFromPc.of([for (final e in l) e.$2]).taken,
        ),
      ),
    );
  }

  Future<void> _toNote() async {
    final l = await _chosen();
    if (l.isEmpty || !mounted) return;
    await receiveShared(context, ReceivedFromPc.of([for (final e in l) e.$2]));
  }

  Future<void> _save() async {
    final l = await _chosen();
    if (l.isEmpty || !mounted) return;
    final services = context.services;
    final work = BackgroundWork.instance;
    var stop = false;
    final task = work.start(
      services,
      'Сохраняю на телефон',
      onStop: () => stop = true,
    );
    var done = 0, bad = 0;
    String? place;
    for (final (_, f) in l) {
      if (stop) break;
      work.update(task, line: f.name, progress: (done + bad) / l.length);
      try {
        final (ready, name) = await forPhone(services, f.file, f.name);
        final r = await services.saveToDevice(
          ready,
          name,
          image: kindOfFile(f.name) == AttachmentKind.image,
        );
        place = r.place;
        await PcLink.instance.remove(f);
        done++;
      } catch (_) {
        bad++;
      }
    }
    work.finish(
      task,
      result:
          'Сохранено: $done${place == null ? '' : ' · $place'}'
          '${bad > 0 ? ', не вышло: $bad' : ''}',
      failed: bad > 0,
    );
  }

  Future<void> _delete() async {
    final l = await _chosen();
    if (l.isEmpty || !mounted) return;
    if (!await confirm(
      context,
      'Удалить с телефона ${l.length} '
      '${manyWord(l.length, 'файл', 'файла', 'файлов')}?',
      message: 'Там, откуда они пришли, они останутся.',
      ok: 'УДАЛИТЬ',
      danger: true,
    )) {
      return;
    }
    for (final (_, f) in l) {
      await PcLink.instance.remove(f);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (did, _) {
      if (did) return;
      if (_browser.currentState?.back() ?? false) return;
      Navigator.pop(context);
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(PcLink.instance.placeName),
        actions: [
          IconButton(
            key: const Key('pcFilesLink'),
            tooltip: 'Связь с компьютером',
            icon: const Icon(Icons.computer),
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const PcLinkScreen()),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: FileBrowser(
          key: _browser,
          source: _source,
          state: _state,
          bottom: _bottom,
        ),
      ),
    ),
  );

  Widget _bottom(
    BuildContext context,
    int files,
    int folders,
    int bytes,
    FoldersHold? inside,
  ) {
    final any = files + folders > 0;
    final empty = _source.byPath.isEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
      child: Column(
        children: [
          Text(
            any
                ? chosenWords(files, folders, bytes, inside)
                : empty
                ? 'Сюда ложится всё, что прислали с компьютера и скачали с сайтов'
                : 'Лежит здесь 2 недели, потом удалится. Взятое в Notty '
                      'сразу уходит отсюда, второй копии не остаётся',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim, fontSize: 13),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: const Key('pcSort'),
                  onPressed: empty ? null : _sort,
                  child: Text(any ? 'В Notty' : 'Разобрать всё здесь'),
                ),
              ),
              PopupMenuButton<String>(
                key: const Key('pcFilesMore'),
                enabled: any,
                onSelected: (v) => unawaited(switch (v) {
                  'note' => _toNote(),
                  'save' => _save(),
                  _ => _delete(),
                }),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'note', child: Text('В одну заметку…')),
                  PopupMenuItem(
                    value: 'save',
                    child: Text('Сохранить на телефон'),
                  ),
                  PopupMenuItem(value: 'delete', child: Text('Удалить')),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
