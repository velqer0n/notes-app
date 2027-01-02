/// A look at files like in a file manager: folders to go into, ticks that
/// stay while going about, search, order, kinds, pictures big and small.
/// The phone's own folders and what came from the computer use it.
library;

import 'dart:async';
import 'dart:io';

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../widgets/picture_file.dart';
import '../files/apk_sheet.dart';
import '../../core/natural_sort.dart';
import '../../data/models.dart';
import '../../data/phone_folder.dart';
import '../../data/story.dart' show manyWord;
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart' show showSnack;
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import '../widgets/look_pages.dart';
import '../widgets/media_facts.dart';

class BrowseEntry {
  /// Of the disk, or made up: only '/' between folders matters.
  final String path;

  /// Null for a folder.
  final File? file;
  final int size;
  final DateTime? time;

  /// How many things a folder holds.
  final int count;
  const BrowseEntry(
    this.path, {
    this.file,
    this.size = 0,
    this.time,
    this.count = 0,
  });

  String get name => p.posix.basename(path);
  bool get isFolder => file == null;
}

abstract class BrowseSource {
  String get root;
  String titleOf(String path);

  /// What lies in [at]; what is closed to us is empty.
  Future<List<BrowseEntry>> list(String at);

  /// Every file under [paths], a file being itself. Stops at [most].
  Future<List<BrowseEntry>> under(
    Iterable<String> paths, {
    int most = 1 << 30,
    bool Function()? stopped,
  }) async {
    final out = <BrowseEntry>[];
    Future<void> walk(String at, int depth) async {
      for (final e in await list(at)) {
        if (out.length >= most || (stopped?.call() ?? false)) return;
        if (!e.isFolder) {
          out.add(e);
        } else if (depth < 12) {
          await walk(e.path, depth + 1);
        }
      }
    }

    for (final s in paths) {
      final f = await fileAt(s);
      f != null ? out.add(f) : await walk(s, 0);
    }
    return out;
  }

  Future<BrowseEntry?> fileAt(String path);
}

class PhoneSource extends BrowseSource {
  @override
  final String root;
  PhoneSource(this.root);

  @override
  String titleOf(String path) => path == root ? 'Телефон' : folderTitle(path);

  @override
  Future<BrowseEntry?> fileAt(String path) async {
    final s = await FileStat.stat(path);
    return s.type == FileSystemEntityType.file
        ? BrowseEntry(path, file: File(path), size: s.size, time: s.modified)
        : null;
  }

  @override
  Future<List<BrowseEntry>> list(String at) async {
    final out = <BrowseEntry>[];
    try {
      await for (final e in Directory(at).list(followLinks: false)) {
        final name = p.basename(e.path);
        if (name.startsWith('.')) continue;
        if (e is Directory) {
          if (name == 'Android' && at == root) continue;
          try {
            final n = await e
                .list(followLinks: false)
                .where((x) => !p.basename(x.path).startsWith('.'))
                .length;
            final s = await e.stat();
            out.add(BrowseEntry(e.path, count: n, time: s.modified));
          } on FileSystemException {
            continue;
          }
        } else if (e is File) {
          final s = await e.stat();
          out.add(BrowseEntry(e.path, file: e, size: s.size, time: s.modified));
        }
      }
    } on FileSystemException {
      // Closed to us: what was seen so far.
    }
    return out;
  }
}

enum BrowseSort { name, time, size }

enum BrowseKind {
  all('Все'),
  photo('Фото'),
  video('Видео'),
  sound('Звук'),
  paper('Документы'),
  archive('Архивы');

  final String title;
  const BrowseKind(this.title);

  bool fits(String name) {
    if (this == all) return true;
    final ext = p.extension(name).toLowerCase();
    if (const {'.zip', '.cbz', '.rar', '.7z', '.cbr', '.cb7'}.contains(ext)) {
      return this == archive;
    }
    return this ==
        switch (kindOfName(name)) {
          AttachmentKind.image => photo,
          AttachmentKind.video => video,
          AttachmentKind.audio => sound,
          _ => paper,
        };
  }
}

/// What lies in the ticked folders, however deep; not `done` while it is
/// being counted.
typedef FoldersHold = ({int files, int bytes, bool done});

/// Kept by the screen around it, so that ticks outlive a look at what was
/// found.
class BrowseState extends ChangeNotifier {
  String at;
  final chosen = <String, BrowseEntry>{};
  BrowseState(this.at);

  void changed() => notifyListeners();
}

class FileBrowser extends StatefulWidget {
  final BrowseSource source;
  final BrowseState state;

  /// Under the list: what is done with the ticked.
  final Widget Function(
    BuildContext context,
    int files,
    int folders,
    int bytes,
    FoldersHold? inside,
  )
  bottom;

  const FileBrowser({
    super.key,
    required this.source,
    required this.state,
    required this.bottom,
  });

  @override
  State<FileBrowser> createState() => FileBrowserState();
}

class FileBrowserState extends State<FileBrowser> {
  // The order and the look stay as chosen last.
  BrowseSort _sort = BrowseSort.name;
  bool _down = false;
  bool _tiles = false;
  bool _ready = false;
  static const _most = 1000;

  BrowseKind _kind = BrowseKind.all;
  List<BrowseEntry>? _all;
  bool _searching = false, _looking = false;
  final _query = TextEditingController();
  Timer? _later;
  int _turn = 0;
  final _crumbs = ScrollController();

  BrowseState get _s => widget.state;
  BrowseSource get _from => widget.source;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    final v = context.app.settings.views;
    _sort = BrowseSort.values.asNameMap()[v['filesSort']] ?? _sort;
    _down = v['filesDown'] == true;
    _tiles = v['filesTiles'] == true;
  }

  void _keep() => context.app
    ..keepView('filesSort', _sort.name)
    ..keepView('filesDown', _down)
    ..keepView('filesTiles', _tiles);

  @override
  void dispose() {
    _turn++;
    _later?.cancel();
    _query.dispose();
    _crumbs.dispose();
    super.dispose();
  }

  /// One step back inside; false: there is nowhere to go.
  bool back() {
    if (_searching) {
      _closeSearch();
      return true;
    }
    if (_s.at == _from.root) return false;
    _go(p.posix.dirname(_s.at));
    return true;
  }

  void _closeSearch() {
    _query.clear();
    setState(() => _searching = false);
    unawaited(load());
  }

  void _go(String at) {
    _s.at = at;
    _query.clear();
    setState(() {
      _searching = false;
      _all = null;
      _kind = BrowseKind.all;
    });
    _s.changed();
    unawaited(load());
  }

  Future<void> load() async {
    final turn = ++_turn;
    final q = _query.text.trim().toLowerCase();
    List<BrowseEntry> got;
    if (_searching && q.isNotEmpty) {
      setState(() => _looking = true);
      got = await _find(q, () => turn != _turn);
    } else {
      got = await _from.list(_s.at);
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      _all = got;
      _looking = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_crumbs.hasClients) _crumbs.jumpTo(_crumbs.position.maxScrollExtent);
    });
  }

  /// Files and folders under this one whose names hold every word of [q].
  Future<List<BrowseEntry>> _find(String q, bool Function() stopped) async {
    final words = q.replaceAll('ё', 'е').split(RegExp(r'\s+'));
    final out = <BrowseEntry>[];
    Future<void> walk(String at, int depth) async {
      for (final e in await _from.list(at)) {
        if (stopped() || out.length >= _most) return;
        final name = (e.isFolder ? _from.titleOf(e.path) : e.name)
            .toLowerCase()
            .replaceAll('ё', 'е');
        if (words.every(name.contains)) out.add(e);
        if (e.isFolder && depth < 12) await walk(e.path, depth + 1);
      }
    }

    await walk(_s.at, 0);
    return out;
  }

  List<BrowseEntry> get _shown {
    final l = [
      for (final e in _all ?? const <BrowseEntry>[])
        if (e.isFolder ? _kind == BrowseKind.all : _kind.fits(e.name)) e,
    ];
    int by(BrowseEntry a, BrowseEntry b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      if (a.isFolder) {
        final e = (a.count == 0 ? 1 : 0) - (b.count == 0 ? 1 : 0);
        if (e != 0) return e;
        final n = naturalCompare(_from.titleOf(a.path), _from.titleOf(b.path));
        // A folder's size is how much it holds, as said under it.
        final r = switch (_sort) {
          BrowseSort.name => n,
          BrowseSort.time => (a.time ?? DateTime(0)).compareTo(
            b.time ?? DateTime(0),
          ),
          BrowseSort.size => a.count.compareTo(b.count),
        };
        if (r == 0) return n;
        return _down ? -r : r;
      }
      final r = switch (_sort) {
        BrowseSort.name => naturalCompare(a.name, b.name),
        BrowseSort.time => (a.time ?? DateTime(0)).compareTo(
          b.time ?? DateTime(0),
        ),
        BrowseSort.size => a.size.compareTo(b.size),
      };
      if (r == 0) return naturalCompare(a.path, b.path);
      return _down ? -r : r;
    }

    return l..sort(by);
  }

  // ----------------------------------------------------------------- ticks

  /// Folders that were counted: how many files and bytes.
  final _holds = <String, (int, int)>{};
  bool _counting = false;

  FoldersHold? get _inFolders {
    final l = _s.chosen.values.where((e) => e.isFolder);
    if (l.isEmpty) return null;
    final known = [for (final e in l) ?_holds[e.path]];
    return (
      files: known.fold(0, (a, x) => a + x.$1),
      bytes: known.fold(0, (a, x) => a + x.$2),
      done: known.length == l.length,
    );
  }

  Future<void> _count() async {
    if (_counting) return;
    _counting = true;
    try {
      while (mounted) {
        final at = _s.chosen.values
            .where((e) => e.isFolder && !_holds.containsKey(e.path))
            .firstOrNull
            ?.path;
        if (at == null) break;
        bool off() => !mounted || !_s.chosen.containsKey(at);
        final l = await _from.under([at], stopped: off);
        if (off()) continue;
        setState(
          () => _holds[at] = (l.length, l.fold(0, (a, e) => a + e.size)),
        );
      }
    } finally {
      _counting = false;
    }
  }

  /// Ticked with a folder it lies in.
  bool _inside(String path) =>
      _s.chosen.values.any((c) => c.isFolder && p.posix.isWithin(c.path, path));

  Future<void> _tick(BrowseEntry e) async {
    final c = _s.chosen;
    if (c.remove(e.path) == null) {
      if (_inside(e.path)) {
        // Out of a folder ticked whole: its other things stay ticked.
        await _breakUp(e.path);
      } else {
        c.removeWhere((path, _) => p.posix.isWithin(e.path, path));
        c[e.path] = e;
      }
    }
    _s.changed();
    if (mounted) setState(() {});
  }

  Future<void> _breakUp(String path) async {
    final c = _s.chosen;
    var top = c.values
        .firstWhere((x) => x.isFolder && p.posix.isWithin(x.path, path))
        .path;
    c.remove(top);
    while (true) {
      String? next;
      for (final e in await _from.list(top)) {
        if (e.path == path) continue;
        if (e.isFolder && p.posix.isWithin(e.path, path)) {
          next = e.path;
        } else {
          c[e.path] = e;
        }
      }
      if (next == null) return;
      top = next;
    }
  }

  bool _on(BrowseEntry e) => _s.chosen.containsKey(e.path) || _inside(e.path);

  Future<void> _tickAll(List<BrowseEntry> l) async {
    final off = l.every(_on);
    for (final e in l) {
      if (_on(e) == off) await _tick(e);
    }
  }

  // ------------------------------------------------------------------ look

  Future<void> _view(BrowseEntry e, List<BrowseEntry> l) async {
    if (kindOfName(e.name) == AttachmentKind.image) {
      final all = [
        for (final x in l)
          if (!x.isFolder && kindOfName(x.name) == AttachmentKind.image) x,
      ];
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => LookPages(
            count: all.length,
            from: all.indexOf(e),
            on: (i) => _on(all[i]),
            tick: (i) => _tick(all[i]),
            info: (i) => unawaited(
              showPhoneFacts(
                context,
                name: all[i].name,
                size: all[i].size,
                date: all[i].time,
                file: all[i].file,
              ),
            ),
            picture: (i) => Image(
              image: PictureFile.of(all[i].file!, wide: 2160),
              errorBuilder: (_, _, _) => const Text(
                'Не открывается',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        ),
      );
      return;
    }
    if (looksLikeApk(e.name)) return openApk(context, e.file!);
    final why = await context.services.openFile(e.file!);
    if (why != null && mounted) {
      showSnack(context, 'Открыть нечем: в телефоне нет подходящей программы');
    }
  }

  Widget _crumbRow() {
    final root = _from.root;
    final parts = <String>[root];
    if (_s.at != root) {
      for (final s in p.posix.relative(_s.at, from: root).split('/')) {
        parts.add(p.posix.join(parts.last, s));
      }
    }
    return SizedBox(
      height: 40,
      child: ListView.separated(
        controller: _crumbs,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemCount: parts.length,
        separatorBuilder: (_, _) =>
            Icon(Icons.chevron_right, size: 18, color: NColors.textDim),
        itemBuilder: (_, i) => TextButton(
          key: Key('crumb_$i'),
          onPressed: i == parts.length - 1 ? null : () => _go(parts[i]),
          child: Text(_from.titleOf(parts[i])),
        ),
      ),
    );
  }

  Widget _tools(List<BrowseEntry> shown) => _searching
      ? Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('browseQuery'),
                  controller: _query,
                  autofocus: true,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Искать в «${_from.titleOf(_s.at)}» и глубже',
                  ),
                  onChanged: (_) {
                    _later?.cancel();
                    _later = Timer(const Duration(milliseconds: 350), load);
                  },
                ),
              ),
              IconButton(
                key: const Key('browseQueryClose'),
                tooltip: 'Закрыть поиск',
                icon: const Icon(Icons.close),
                onPressed: _closeSearch,
              ),
            ],
          ),
        )
      : Row(
          children: [
            Expanded(child: _crumbRow()),
            IconButton(
              key: const Key('browseSearch'),
              tooltip: 'Поиск',
              icon: const Icon(Icons.search),
              onPressed: () => setState(() => _searching = true),
            ),
            IconButton(
              key: const Key('browseTiles'),
              tooltip: _tiles ? 'Списком' : 'Плиткой',
              icon: Icon(_tiles ? Icons.view_list : Icons.grid_view),
              onPressed: () {
                setState(() => _tiles = !_tiles);
                _keep();
              },
            ),
            PopupMenuButton<BrowseSort>(
              key: const Key('browseSort'),
              tooltip: 'Порядок',
              icon: const Icon(Icons.sort),
              onSelected: (v) {
                setState(() {
                  // Again: the other way round. New and big ones come first.
                  _down = v == _sort ? !_down : v != BrowseSort.name;
                  _sort = v;
                });
                _keep();
              },
              itemBuilder: (_) => [
                for (final (v, t) in const [
                  (BrowseSort.name, 'По названию'),
                  (BrowseSort.time, 'По дате'),
                  (BrowseSort.size, 'По размеру'),
                ])
                  PopupMenuItem(
                    value: v,
                    child: Row(
                      children: [
                        Expanded(child: Text(t)),
                        if (v == _sort)
                          Icon(
                            _down ? Icons.arrow_downward : Icons.arrow_upward,
                            size: 18,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        );

  Widget _kinds(List<BrowseEntry> shown) {
    final files = (_all ?? const <BrowseEntry>[]).where((e) => !e.isFolder);
    final there = [
      for (final k in BrowseKind.values)
        if (k == BrowseKind.all || files.any((e) => k.fits(e.name))) k,
    ];
    final all = shown.isNotEmpty && shown.every(_on);
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                if (there.length > 2)
                  for (final k in there)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: Key('browseKind_${k.name}'),
                        label: Text(k.title),
                        selected: _kind == k,
                        onSelected: (_) => setState(() => _kind = k),
                      ),
                    ),
              ],
            ),
          ),
        ),
        TextButton(
          key: const Key('browseAll'),
          onPressed: shown.isEmpty ? null : () => unawaited(_tickAll(shown)),
          child: Text(all ? 'Снять все' : 'Отметить все'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final c = _s.chosen.values;
    final inside = _inFolders;
    if (inside == null) _holds.clear();
    if (inside != null && !inside.done && !_counting) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_count()));
    }
    final files = c.where((e) => !e.isFolder);
    return Column(
      children: [
        _tools(shown),
        _kinds(shown),
        if (_looking) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _all == null
              ? const Center(child: CircularProgressIndicator())
              : shown.isEmpty
              ? Center(
                  child: Text(
                    _searching && _query.text.trim().isNotEmpty
                        ? (_looking ? 'Ищу…' : 'Ничего не нашлось')
                        : 'Здесь пусто',
                    style: TextStyle(color: NColors.textDim),
                  ),
                )
              : _tiles
              ? GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 130,
                    mainAxisExtent: 158,
                    crossAxisSpacing: 6,
                    mainAxisSpacing: 6,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (_, i) => _tile(shown[i], shown),
                )
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (_, i) => _row(shown[i], shown),
                ),
        ),
        if (_searching && (_all?.length ?? 0) >= _most)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              'Показаны первые $_most, уточните поиск',
              style: TextStyle(color: NColors.textDim),
            ),
          ),
        widget.bottom(
          context,
          files.length,
          c.length - files.length,
          files.fold(0, (a, e) => a + e.size),
          inside,
        ),
      ],
    );
  }

  String _about(BrowseEntry e) {
    if (e.isFolder) {
      return e.count == 0
          ? 'пусто'
          : '${e.count} ${manyWord(e.count, 'объект', 'объекта', 'объектов')}';
    }
    final t = e.time;
    return [
      formatSize(e.size),
      if (t != null)
        DateFormat(
          t.year == DateTime.now().year ? 'd MMM, HH:mm' : 'd MMM yyyy',
          'ru',
        ).format(t),
      if (_searching && _query.text.trim().isNotEmpty)
        _from.titleOf(p.posix.dirname(e.path)),
    ].join(' · ');
  }

  Widget _row(BrowseEntry e, List<BrowseEntry> l) {
    final on = _on(e);
    return ListTile(
      key: Key('${e.isFolder ? 'dir' : 'file'}_${e.name}'),
      selected: on,
      contentPadding: const EdgeInsets.only(left: 12, right: 4),
      leading: SizedBox(
        width: 48,
        height: 48,
        child: e.isFolder
            ? Icon(
                Icons.folder,
                size: 36,
                color: e.count == 0 ? NColors.textDim : context.accent,
              )
            : InkWell(
                key: Key('look_${e.name}'),
                onTap: () => unawaited(_view(e, l)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: FileThumb(e.file!, name: e.name),
                ),
              ),
      ),
      title: Text(
        e.isFolder ? _from.titleOf(e.path) : e.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(_about(e)),
      trailing: Checkbox(
        key: Key('tick_${e.name}'),
        value: on,
        onChanged: (_) => unawaited(_tick(e)),
      ),
      onTap: () => e.isFolder ? _go(e.path) : unawaited(_tick(e)),
      onLongPress: () => unawaited(e.isFolder ? _tick(e) : _view(e, l)),
    );
  }

  Widget _tile(BrowseEntry e, List<BrowseEntry> l) {
    final on = _on(e);
    return InkWell(
      key: Key('${e.isFolder ? 'dir' : 'file'}_${e.name}'),
      onTap: () => e.isFolder ? _go(e.path) : unawaited(_tick(e)),
      onLongPress: () => unawaited(e.isFolder ? _tick(e) : _view(e, l)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: e.isFolder
                      ? Icon(
                          Icons.folder,
                          size: 64,
                          color: e.count == 0
                              ? NColors.textDim
                              : context.accent,
                        )
                      : FileThumb(e.file!, name: e.name, side: 360),
                ),
                if (on)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: context.accent, width: 3),
                    ),
                  ),
                Align(
                  alignment: Alignment.topRight,
                  child: Checkbox(
                    key: Key('tick_${e.name}'),
                    value: on,
                    onChanged: (_) => unawaited(_tick(e)),
                  ),
                ),
              ],
            ),
          ),
          Text(
            e.isFolder ? _from.titleOf(e.path) : e.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
          Text(
            e.isFolder ? _about(e) : formatSize(e.size),
            maxLines: 1,
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// A picture small, a video by its frame, others by a sign of their kind.
class FileThumb extends StatefulWidget {
  final File file;
  final String name;
  final int side;
  const FileThumb(this.file, {super.key, required this.name, this.side = 160});

  @override
  State<FileThumb> createState() => _FileThumbState();
}

class _FileThumbState extends State<FileThumb> {
  /// One video after another: a folder of films must not choke the phone.
  static Future<void> _line = Future.value();
  static final _frames = <String, Future<File?>>{};
  Future<File?>? _frame;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_frame != null || kindOfName(widget.name) != AttachmentKind.video) {
      return;
    }
    final path = widget.file.path;
    final services = context.services;
    _frame = _frames[path] ??= () {
      final done = Completer<File?>();
      _line = _line.then((_) async {
        // Scrolled past already: made when seen again.
        if (!mounted) {
          unawaited(_frames.remove(path));
          return done.complete(null);
        }
        done.complete(await _take(services, path));
      });
      return done.future;
    }();
  }

  static Future<File?> _take(PlatformServices s, String path) async {
    try {
      final f = File(
        '${(await s.tempDir()).path}/look_${path.hashCode.toUnsigned(32)}.jpg',
      );
      if (await f.exists()) return f;
      return await s.videoFrame(path, const Duration(seconds: 1), f, side: 360)
          ? f
          : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final kind = kindOfName(widget.name);
    final ext = p.extension(widget.name).toLowerCase();
    final sign = ColoredBox(
      color: NColors.textDim.withValues(alpha: 0.15),
      child: Icon(switch (kind) {
        AttachmentKind.image => Icons.image_outlined,
        AttachmentKind.video => Icons.movie_outlined,
        AttachmentKind.audio => Icons.music_note,
        _ => switch (ext) {
          '.zip' || '.cbz' || '.rar' || '.7z' => Icons.folder_zip_outlined,
          '.pdf' => Icons.picture_as_pdf_outlined,
          _ => Icons.description_outlined,
        },
      }, color: NColors.textDim),
    );
    Widget picture(File f) => Image(
      image: PictureFile.of(f, wide: widget.side),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => sign,
    );
    if (kind == AttachmentKind.image) return picture(widget.file);
    if (_frame == null) return sign;
    return FutureBuilder(
      future: _frame,
      builder: (_, s) => switch (s.data) {
        final f? => Stack(
          fit: StackFit.expand,
          children: [
            picture(f),
            const Icon(Icons.play_circle_outline, color: Colors.white),
          ],
        ),
        _ => sign,
      },
    );
  }
}
