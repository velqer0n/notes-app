/// «Папка с телефона»: choose a folder, see what is in it, tick, and it goes
/// into the app in the background.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../data/author_of.dart';
import '../../data/comic_name.dart' show sameInOtherWords;
import '../../data/manga.dart';
import '../../data/manga_split.dart' show comicsApart;
import '../../data/models.dart';
import '../../data/pdf_pages.dart';
import '../../data/boxes.dart';
import '../../data/move_in.dart';
import '../../data/phone_folder.dart';
import '../../data/story.dart' show manyWord;
import '../../data/vault.dart';
import '../../services/background_work.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../folder_pack_ui.dart' show packSize;
import '../navigation.dart' show openNode;
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'chapters_screen.dart' show chaptersWord;
import 'comic_about.dart';
import 'file_browser.dart';

String _files(int n) => '$n ${manyWord(n, 'файл', 'файла', 'файлов')}';

/// [inside]: what the folders hold; the size is of all that will be taken.
String chosenWords(int files, int folders, int bytes, FoldersHold? inside) {
  final what = [
    if (folders > 0) '$folders ${manyWord(folders, 'папка', 'папки', 'папок')}',
    if (files > 0) _files(files),
  ].join(' и ');
  if (inside == null) return '$what, ${formatSize(bytes)}';
  if (!inside.done) return '$what, считаю размер…';
  return '$what: всего ${_files(files + inside.files)}, '
      '${formatSize(bytes + inside.bytes)}';
}

/// Files of the phone ticked in its folders, as many as wanted; the phone's
/// own chooser where the folders are not allowed.
Future<List<File>> pickFromPhone(BuildContext context) async =>
    await Navigator.push<List<File>>(
      context,
      MaterialPageRoute(
        builder: (_) => const PhoneFolderScreen(parentId: null, pick: true),
      ),
    ) ??
    const [];

/// Asks for a folder of the phone and takes it into [parentId] (null =
/// home). With [path] that folder is looked at again for what is new.
Future<void> addPhoneFolder(
  BuildContext context,
  String? parentId, {
  String? path,
  String? titleId,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) =>
        PhoneFolderScreen(parentId: parentId, path: path, titleId: titleId),
  ),
);

/// «Проверить новое» for an app folder filled from the phone.
Future<void> checkPhoneFolder(BuildContext context, Node folder) async {
  final all = phoneFoldersOf(folder).keys.toList();
  if (all.isEmpty) return;
  var path = all.first;
  if (all.length > 1) {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Какую папку телефона проверить?')),
              for (final s in all)
                ListTile(
                  leading: const Icon(Icons.folder),
                  title: Text(folderTitle(s)),
                  subtitle: Text(s),
                  onTap: () => Navigator.pop(c, s),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    path = r;
  }
  await addPhoneFolder(context, folder.id, path: path);
}

class PhoneFolderScreen extends StatefulWidget {
  final String? parentId;
  final String? path;

  /// Files that came some other way («Поделиться»), with their names.
  final List<(File, String)>? files;

  /// Files that lie where they are till taken, with their paths inside
  /// [givenName]; [onTaken] hears of each that is safe in the notebook.
  final List<(File, String)>? given;
  final String? givenName;
  final Future<void> Function(File f)? onTaken;

  /// Chapters for this very title, whatever the files are called.
  final String? titleId;

  /// Only chooses files: they are what the screen closes with.
  final bool pick;
  const PhoneFolderScreen({
    super.key,
    required this.parentId,
    this.path,
    this.files,
    this.given,
    this.givenName,
    this.onTaken,
    this.titleId,
    this.pick = false,
  });

  @override
  State<PhoneFolderScreen> createState() => _PhoneFolderScreenState();
}

class _PhoneFolderScreenState extends State<PhoneFolderScreen>
    with WidgetsBindingObserver {
  late final Vault _vault = context.vault;
  late final PlatformServices _services = context.services;
  bool _ready = false;

  /// The folder it all goes to, null = home.
  late String? _to = widget.parentId;

  /// Null until asked.
  bool? _allowed;
  late Directory _at = Directory(widget.path ?? _services.phoneRoot.path);
  late final _source = PhoneSource(_services.phoneRoot.path);
  late final _look = BrowseState(_services.phoneRoot.path);
  final _browser = GlobalKey<FileBrowserState>();

  /// Only some things of the folder are taken: it is not looked at again.
  bool _part = false;

  bool _scanning = false;
  bool _stop = false;
  int _count = 0;
  FoundFolder? _found;

  /// Chosen one by one: copies of ours, there is nothing to delete after.
  Directory? _picked;

  late final Node? _asked = _vault.get(widget.titleId);

  /// How the chapters stand when they are of several comics, and whether the
  /// user said to take them so.
  List<FoundGroup>? _several;
  bool _apart = false;
  Node? get _title => _apart ? null : _asked;

  Future<void> _lookApart(FoundFolder f) async {
    final l = await comicsApart(f, into: _asked);
    if (mounted && _found == f && l != null) setState(() => _several = l);
  }

  void _takeApart() => setState(() {
    _found!.groups
      ..clear()
      ..addAll(_several!);
    _several = null;
    _apart = _asked != null;
    _open.clear();
  });

  /// Into a folder of its own, or right into the present one.
  bool _own = true;
  final _open = <FoundGroup>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    _own = widget.path == null;
    WidgetsBinding.instance.addObserver(this);
    if (widget.given case final l?) {
      _allowed = true;
      _part = true;
      _own = false;
      unawaited(_scan(Directory('/${widget.givenName ?? 'Файлы'}'), given: l));
    } else if (widget.files case final l?) {
      _allowed = true;
      _scanning = true;
      unawaited(_take(l));
    } else {
      unawaited(_check());
    }
  }

  @override
  void dispose() {
    _stop = true;
    WidgetsBinding.instance.removeObserver(this);
    if (!_handed) unawaited(_dropPicked());
    super.dispose();
  }

  /// What is safe here goes from the phone at once.
  bool _move = false;

  bool _handed = false;
  Future<void> _dropPicked() async {
    final d = _picked;
    if (d != null && await d.exists()) await d.delete(recursive: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the phone's settings.
    if (state == AppLifecycleState.resumed && _allowed == false) {
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    final ok = await _services.canReadPhone();
    if (!mounted) return;
    setState(() => _allowed = ok);
    if (!ok) return;
    if (widget.path != null) await _scan(_at);
  }

  /// The app folder this one was put into before.
  Node? _linked(String path) {
    final parent = _vault.get(_to);
    if (phoneFoldersOf(parent).containsKey(path)) return parent;
    return _vault.all
        .where(
          (n) =>
              n.isFolder &&
              !n.isTrashed &&
              n.parentId == _to &&
              phoneFoldersOf(n).containsKey(path),
        )
        .firstOrNull;
  }

  Future<void> _scan(
    Directory d, {
    Set<String>? only,
    List<(File, String)>? given,
  }) async {
    setState(() {
      _part = only != null || given != null || _title != null;
      if (_picked == null) {
        _own = !_part && widget.path == null;
      }
      _at = d;
      _scanning = true;
      _stop = false;
      _count = 0;
    });
    var pdf = true;
    try {
      await preparePdf(await _services.tempDir());
    } catch (_) {
      pdf = false;
    }
    final r = await scanFolder(
      d,
      seen: _part
          ? const {}
          : phoneFoldersOf(_linked(d.path))[d.path] ?? const {},
      only: only,
      given: given,
      look: pdf ? lookAtPdf : null,
      boxes: unboxer(_services, await _services.tempDir()),
      authors: knownAbout(_vault)['author']!,
      report: (n) {
        if (mounted && !_stop) setState(() => _count = n);
        return !_stop;
      },
    );
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _found = r;
      if (_title != null && r != null) {
        // Asked for chapters: pictures are pages, PDFs are comics.
        for (final g in [...r.groups]) {
          if (g.kind == FoundKind.pictures) g.asChapter();
          if (!g.hasPdf) continue;
          r.groups.insertAll(r.groups.indexOf(g), g.takePdfs());
          if (g.items.isEmpty) r.groups.remove(g);
        }
      }
      // One title or two are shown opened.
      if (r != null && r.groups.length <= 2) _open.addAll(r.groups);
    });
    if (r != null) unawaited(_lookApart(r));
  }

  /// The one beside [g] that is the same comic in another language.
  FoundGroup? _inOtherWords(FoundGroup g) {
    if (g.kind != FoundKind.chapters || g.items.length != 1) return null;
    for (final o in _found!.groups) {
      if (o == g) return null;
      if (o.kind == FoundKind.chapters &&
          o.items.length == 1 &&
          !_apartWords.contains(o) &&
          !_found!.differ.contains((o, g)) &&
          sameInOtherWords(
            g.about,
            g.items.single.pages,
            o.about,
            o.items.single.pages,
          )) {
        return o;
      }
    }
    return null;
  }

  /// Said to be two different ones.
  final _apartWords = <FoundGroup>{};

  Future<void> _pickFiles() async {
    final files = await _services.pickFiles();
    if (files.isEmpty || !mounted) return;
    if (widget.pick) return Navigator.pop(context, files);
    await _take([for (final f in files) (f, p.basename(f.path))]);
  }

  Future<void> _take(List<(File, String)> files) async {
    final d = Directory(
      '${(await _services.tempDir()).path}/picked_${newId()}/Файлы',
    );
    await d.create(recursive: true);
    for (final (f, name) in files) {
      final to = '${d.path}/${name.replaceAll('/', '_')}';
      try {
        await f.rename(to);
      } on FileSystemException {
        await f.copy(to);
        await _services.discardPicked(f);
      }
    }
    if (!mounted) return;
    _picked = d;
    _own = false;
    await _scan(d);
  }

  // -------------------------------------------------------------------- go

  /// Comics of one author go into a folder of that author.
  bool _byAuthor = true;
  (String, Map<FoundGroup, AuthorShelf>)? _shelved;

  /// A folder is made for all of it: the authors' ones are inside.
  bool get _makesFolder =>
      _picked == null && !_apart && _own && _linked(_at.path) == null;

  Map<FoundGroup, AuthorShelf> _shelves(FoundFolder f) {
    if (_title != null) return const {};
    final sign = [
      _to, _own, _apart, _picked?.path, //
      for (final g in f.groups)
        '${g.title}/${g.about['author']}/${g.chosen.length}/${g.to?.id}',
    ].join('|');
    if (_shelved case (final s, final m) when s == sign) return m;
    final linked = _picked == null && !_part ? _linked(f.path) : null;
    final m = authorShelves(
      _vault,
      f,
      linked?.id ?? (_apart ? _asked!.parentId : _to),
      fresh: _makesFolder ? folderTitle(f.path) : null,
    );
    _shelved = (sign, m);
    return m;
  }

  Widget _authors(Map<FoundGroup, AuthorShelf> shelves) {
    final by = <AuthorShelf, int>{};
    for (final s in shelves.values) {
      by[s] = (by[s] ?? 0) + 1;
    }
    // Where it is may have been forgotten.
    String at(AuthorShelf s) => switch (s.folder) {
      null => 'новая папка',
      final f => _vault.path(f.id).map((n) => n.displayTitle).join(' › '),
    };
    return SwitchListTile(
      key: const Key('phoneByAuthor'),
      dense: true,
      secondary: const Icon(Icons.folder_shared_outlined),
      title: const Text('По папкам авторов'),
      subtitle: Text(
        [
          for (final e in by.entries)
            '${e.key.author} (${e.value}) → ${at(e.key)}',
        ].join('\n'),
        maxLines: 6,
        overflow: TextOverflow.ellipsis,
      ),
      value: _byAuthor,
      onChanged: (v) => setState(() => _byAuthor = v),
    );
  }

  Future<void> _go() async {
    final found = _found!;
    // Given files go one by one as they are taken: room for the biggest.
    // Moved: likewise, each gives its room to the next.
    final bytes = widget.onTaken == null && !(_move && sharesRoom(found.path))
        ? found.chosenBytes
        : [
            for (final g in found.groups)
              for (final i in g.chosen) i.bytes,
          ].fold(0, math.max);
    final free = await _services.freeSpace();
    if (!mounted) return;
    if (free != null && free < bytes + (300 << 20)) {
      showSnack(
        context,
        _move && sharesRoom(found.path)
            ? 'Самый большой файл (${packSize(bytes)}) не поместится: свободно '
                  '${packSize(free)}. Снимите с него галочку и добавьте его '
                  'прямо в заметку через «Файл» → «Переместить»: там он '
                  'перенесётся по частям'
            : 'Не хватает места: нужно ${packSize(bytes + (300 << 20))}, свободно '
                  '${packSize(free)}. Снимите часть галочек'
                  '${_picked == null && widget.given == null ? ' или включите «Переместить»' : ''}',
      );
      return;
    }
    final vault = _vault, services = _services;
    final path = found.path;
    final own = _picked == null;
    final whole = own && !_part;
    final byAuthor = _byAuthor;
    var into = whole
        ? _linked(path)
        : _vault.get(_apart ? _asked!.parentId : _to);
    var made = false;
    if (own && !_apart && (into == null || _part) && (whole || _own)) {
      made = _own || _to == null;
      into = made
          ? await vault.createNode(
              NodeType.folder,
              _to,
              title: folderTitle(path),
            )
          : vault.get(_to);
    }
    if (!mounted) return;
    final target = into;
    final title = _title;
    final picked = _picked;
    _handed = true;
    var stop = false;
    final work = BackgroundWork.instance;
    final task = work.start(
      services,
      widget.given != null
          ? 'Беру: ${folderTitle(path)}'
          : own
          ? 'С телефона: ${folderTitle(path)}'
          : 'Файлы с телефона',
      onStop: () => stop = true,
    );
    final move = _move;
    final light = !move && _vault.settings.compressImages;
    final onTaken = widget.onTaken;
    final mine = own && widget.given == null;
    final moved = <FoundFile>[];
    var stuck = 0;
    Navigator.pop(context);
    try {
      final temp = await services.tempDir();
      final r = await takeIn(
        vault,
        found,
        target?.id,
        temp,
        draw: (pdf, zip, go) => pdfToPages(
          () => PdfDocument.openFile(pdf.path),
          zip,
          temp,
          (f) => services.compressImage(f, maxSide: 12000, quality: 85),
          go,
        ),
        small: light ? services.compressImage : null,
        onTaken: onTaken == null ? null : (f) => onTaken(f.file),
        onExact: !move
            ? null
            : (f) async {
                final (gone, _) = await deleteOriginals([f]);
                gone > 0 ? moved.add(f) : stuck++;
              },
        title: title,
        byAuthor: byAuthor,
        boxes: unboxer(services, temp),
        progress: (l, s) => work.update(task, line: l, progress: s),
        stopped: () => stop || vault.isDisposed,
      );
      if (whole && target != null && !vault.isDisposed) {
        rememberPhoneFolder(target, path, [...r.sources, ...r.changed]);
        await vault.save(target, touch: false);
      }
      if (made && !whole && !vault.isDisposed) {
        // Made for them, and all went to their authors.
        final f = vault.get(target!.id);
        if (f != null && !vault.all.any((n) => n.parentId == f.id)) {
          await vault.purge(f.id);
        }
      }
      if (moved.isNotEmpty) {
        r.sources.removeWhere(moved.contains);
        await dropEmptied(
          [for (final f in moved) f.file.path],
          path,
          services.phoneRoot.path,
        );
      }
      if (mine && (r.sources.isNotEmpty || r.changed.isNotEmpty)) {
        task.actionLabel = 'УДАЛИТЬ С ТЕЛЕФОНА';
        task.action = (c) => unawaited(
          _askDelete(c, r.sources, r.changed, path, services.phoneRoot.path),
        );
      } else if (r.firstNode case final id?) {
        task.actionLabel = 'ОТКРЫТЬ';
        task.action = (c) {
          final n = vault.isDisposed ? null : vault.get(id);
          if (n != null) unawaited(openNode(c, n));
        };
      }
      work.finish(
        task,
        result: [
          if (r.stopped) 'Остановлено',
          if (r.chapters > 0 || r.files > 0)
            'добавлено: ${[if (r.chapters > 0) chaptersWord(r.chapters), if (r.files > 0) _files(r.files)].join(', ')}',
          if (moved.isNotEmpty) 'с телефона убрано ${moved.length}',
          if (stuck > 0) 'с телефона не удалилось $stuck',
          if (r.repeats > 0)
            [
              'уже было ${r.repeats}',
              // Where: else it looks lost.
              if (r.repeatsIn.isNotEmpty && !vault.isDisposed)
                'в ${[for (final id in r.repeatsIn.take(3)) '«${vault.nameOf(id)}»'].join(', ')}'
                    '${r.repeatsIn.length > 3 ? '…' : ''}',
            ].join(' '),
          if (r.failed.isNotEmpty)
            'не прочиталось ${r.failed.length}: '
                '${r.failed.take(3).map(p.basename).join(', ')}'
                '${r.failed.length > 3 ? '…' : ''}',
        ].join(', '),
        failed: r.failed.isNotEmpty,
      );
    } catch (e) {
      work.finish(task, result: 'Не удалось: $e', failed: true);
    } finally {
      if (picked != null) await picked.parent.delete(recursive: true);
    }
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final f = _found;
    final back =
        widget.path == null &&
        widget.files == null &&
        widget.given == null &&
        _picked == null &&
        _allowed == true;
    return PopScope(
      canPop: !back,
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        if (_scanning) {
          setState(() => _stop = true);
        } else if (f != null) {
          setState(() => _found = null);
        } else if (!(_browser.currentState?.back() ?? false)) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            f != null || _scanning
                ? folderTitle(_at.path)
                : widget.pick
                ? 'Файлы телефона'
                : _title != null
                ? 'Добавить главы'
                : 'Папка с телефона',
          ),
        ),
        body: SafeArea(
          child: _allowed == null
              ? const SizedBox.shrink()
              : _scanning
              ? _busy()
              : f != null
              ? _results(f)
              : !_allowed!
              ? _ask()
              : _browse(),
        ),
      ),
    );
  }

  Widget _busy() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text('Смотрю, что в папке… ${_count > 0 ? _files(_count) : ''}'),
        TextButton(
          onPressed: () => setState(() => _stop = true),
          child: const Text('СТОП'),
        ),
      ],
    ),
  );

  Widget _ask() => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Icon(Icons.folder_open, size: 56, color: context.accent),
      const SizedBox(height: 16),
      const Text(
        'Чтобы забирать папки целиком, Android просит один раз разрешить '
        '«Доступ ко всем файлам». Notty читает только ту папку, которую вы '
        'выберете, и ничего никуда не отправляет. Выключить можно там же в '
        'любой момент.',
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('phoneAllow'),
        onPressed: _services.askReadPhone,
        child: const Text('Разрешить'),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('phonePick'),
        onPressed: _pickFiles,
        child: const Text('Не надо, выберу файлы сам'),
      ),
      const SizedBox(height: 8),
      Text(
        'Файлов можно отметить сразу много. Но тогда не будет «Проверить '
        'новое» и удаления с телефона.',
        style: TextStyle(color: NColors.textDim, fontSize: 13),
      ),
    ],
  );

  Widget _browse() => FileBrowser(
    key: _browser,
    source: _source,
    state: _look,
    bottom: (context, files, folders, bytes, inside) {
      final any = files + folders > 0;
      final title = folderTitle(_look.at);
      if (!any && _look.at == _source.root) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (any)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      chosenWords(files, folders, bytes, inside),
                      key: const Key('phoneChosen'),
                    ),
                  ),
                  TextButton(
                    key: const Key('phoneClear'),
                    onPressed: () => setState(_look.chosen.clear),
                    child: const Text('СНЯТЬ'),
                  ),
                ],
              ),
            FilledButton(
              key: const Key('phoneTake'),
              onPressed: widget.pick
                  ? (any ? _giveBack : null)
                  : () => unawaited(
                      any ? _scanChosen() : _scan(Directory(_look.at)),
                    ),
              child: Text(
                widget.pick
                    ? (any ? 'Прикрепить' : 'Отметьте файлы')
                    : any
                    ? 'Дальше'
                    : 'Взять папку «$title» целиком',
              ),
            ),
          ],
        ),
      );
    },
  );

  /// The ticked files go back to who asked for them.
  Future<void> _giveBack() async {
    final l = await _source.under(_look.chosen.keys);
    if (mounted) Navigator.pop(context, [for (final e in l) e.file!]);
  }

  Future<void> _scanChosen() async {
    final l = _look.chosen.values.toList();
    if (l.length == 1 && l.single.isFolder) {
      return _scan(Directory(l.single.path));
    }
    final paths = {for (final e in l) e.path};
    await _scan(Directory(commonFolder(paths)), only: paths);
  }

  Widget _results(FoundFolder f) {
    final count = [for (final g in f.groups) ...g.chosen].length;
    final parent = _vault.get(_to);
    final linked = _picked == null && !_part ? _linked(f.path) : null;
    final photos = f.groups.any(
      (g) => g.kind == FoundKind.pictures && g.chosen.isNotEmpty,
    );
    final name = folderTitle(f.path);
    final shelves = _shelves(f);
    if (f.groups.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            key: const Key('phoneNothing'),
            f.known > 0
                ? 'Нового нет: всё из этой папки уже в приложении '
                      '(${_files(f.known)})'
                : 'В этой папке нет файлов',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              if (_several case final l?)
                ListTile(
                  key: const Key('phoneSeveral'),
                  leading: Icon(Icons.call_split, color: context.accent),
                  title: Text(
                    'Похоже, тут разные комиксы: '
                    '${l.where((g) => g.kind == FoundKind.chapters).length}',
                  ),
                  subtitle: Text(
                    [
                      for (final g in l)
                        if (g.kind == FoundKind.chapters)
                          '${g.title} (${g.items.length})',
                    ].join(', '),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: TextButton(
                    key: const Key('phoneApart'),
                    onPressed: _takeApart,
                    child: const Text('РАЗДЕЛИТЬ'),
                  ),
                ),
              if (_apart)
                _note(
                  Icons.call_split,
                  'Каждый комикс — в свою заметку рядом с '
                  '«${_asked!.displayTitle}»',
                )
              else if (_title case final t?)
                _note(Icons.auto_stories, 'Всё добавится в «${t.displayTitle}»')
              else if (linked != null)
                _note(
                  Icons.sync,
                  'Новое добавится в «${linked.displayTitle}»'
                  '${f.known > 0 ? ', уже взятое (${_files(f.known)}) пропущено' : ''}',
                )
              else if ((parent != null || _part) && _picked == null)
                RadioGroup<bool>(
                  groupValue: _own,
                  onChanged: (v) => setState(() => _own = v!),
                  child: Column(
                    children: [
                      RadioListTile(
                        key: const Key('phoneOwn'),
                        value: true,
                        dense: true,
                        title: Text('В новую папку «$name»'),
                      ),
                      RadioListTile(
                        key: const Key('phoneHere'),
                        value: false,
                        dense: true,
                        title: Text(
                          parent == null
                              ? 'Прямо на Главную'
                              : 'Прямо в «${parent.displayTitle}»',
                        ),
                      ),
                    ],
                  ),
                )
              else if (_picked == null)
                _note(Icons.create_new_folder, 'Появится папка «$name»'),
              if (f.foreign > 0)
                _note(
                  Icons.warning_amber,
                  '${_files(f.foreign)} rar/7z без глав: страниц внутри нет, '
                  'или архив под паролем. Они ниже, без галочки',
                ),
              for (final (i, g) in f.groups.indexed) ...[
                if (g.folder.isNotEmpty &&
                    (i == 0 || f.groups[i - 1].folder != g.folder))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
                    child: Text(
                      g.folder.replaceAll('/', ' › '),
                      style: TextStyle(color: NColors.textDim, fontSize: 13),
                    ),
                  ),
                _group(g),
              ],
            ],
          ),
        ),
        if (shelves.isNotEmpty) _authors(shelves),
        if (_picked == null && widget.given == null)
          SwitchListTile(
            key: const Key('phoneMove'),
            dense: true,
            secondary: const Icon(Icons.drive_file_move),
            title: const Text('Переместить, а не скопировать'),
            subtitle: Text(
              _move
                  ? 'Сохранённое сразу удаляется с телефона, место нужно '
                        'только под самый большой файл'
                  : 'Сейчас файлы останутся и на телефоне',
            ),
            value: _move,
            onChanged: (v) => setState(() => _move = v),
          ),
        if (photos && !_move)
          SwitchListTile(
            key: const Key('phoneCompress'),
            dense: true,
            secondary: const Icon(Icons.compress),
            title: const Text('Сжимать фото'),
            subtitle: Text(
              _vault.settings.compressImages
                  ? 'Меньше места, качество почти то же'
                  : 'Фото хранятся как есть',
            ),
            value: _vault.settings.compressImages,
            onChanged: (v) {
              context.app.updateSettings(
                _vault.settings.copyWith(compressImages: v),
              );
              setState(() {});
            },
          ),
        if (_title == null && !_apart && linked == null && widget.path == null)
          ListTile(
            key: const Key('phoneTo'),
            dense: true,
            leading: Icon(Icons.folder, color: context.accent),
            title: const Text('Куда'),
            subtitle: Text(_vault.get(_to)?.displayTitle ?? 'Главная'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final r = await pickFolder(
                context,
                _vault,
                title: 'В какую папку?',
              );
              if (r != null && r.$1 && mounted) setState(() => _to = r.$2);
            },
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const Key('phoneGo'),
              onPressed: count == 0 ? null : _go,
              child: Text(
                count == 0
                    ? 'Ничего не отмечено'
                    : '${_move ? 'Переместить' : 'Добавить'} · ${packSize(f.chosenBytes)}',
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _note(IconData icon, String text) => ListTile(
    dense: true,
    leading: Icon(icon, color: NColors.textDim),
    title: Text(text),
  );

  Widget _group(FoundGroup g) {
    final on = g.chosen.length;
    final all = g.items.length;
    final (icon, name, what) = switch (g.kind) {
      FoundKind.chapters => (Icons.auto_stories, g.title, _span(g)),
      FoundKind.pictures => (
        Icons.photo_library_outlined,
        'Фото',
        '$all фото, в заметку «${_title?.displayTitle ?? g.title}»',
      ),
      FoundKind.files => (
        Icons.description_outlined,
        'Видео, музыка, документы',
        '${_files(all)}, в заметку «${_title?.displayTitle ?? g.title}»',
      ),
      FoundKind.other => (
        Icons.help_outline,
        'Прочее',
        '${_files(all)}, в заметку «${_title?.displayTitle ?? g.title}»',
      ),
    };
    final title = g.kind == FoundKind.chapters && _title == null
        ? g.to ?? titleFor(_vault, g.title, by: g.about)
        : null;
    final open = _open.contains(g);
    // Two of one name by different people lie here side by side.
    final same = _found!.groups
        .takeWhile((o) => o != g)
        .where(
          (o) => o.folder == g.folder && o.kind == g.kind && o.title == g.title,
        )
        .length;
    final key =
        '${g.folder}/${g.kind.name}/${g.title}${same == 0 ? '' : '/$same'}';
    final about = _aboutWords(g);
    final twin = _title == null ? _inOtherWords(g) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (twin != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
            child: Column(
              key: const Key('foundTwin'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Похоже, «${twin.title}» и «${g.title}» — один комикс на '
                  'разных языках',
                  style: TextStyle(color: context.accent, fontSize: 13),
                ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const Key('twinApart'),
                      onPressed: () => setState(() => _apartWords.add(twin)),
                      child: const Text('ОТДЕЛЬНО'),
                    ),
                    TextButton(
                      key: const Key('twinJoin'),
                      onPressed: () => setState(() {
                        twin.joinLanguage(g);
                        _found!.groups.remove(g);
                        _open.add(twin);
                      }),
                      child: const Text('ВМЕСТЕ'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (g.parts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Один комикс на разных языках: '
                    '${[for (final i in g.items) i.chapter!.name].join(', ')}',
                    style: TextStyle(color: context.accent, fontSize: 13),
                  ),
                ),
                TextButton(
                  key: const Key('twinSplit'),
                  onPressed: () => setState(() {
                    final all = _found!.groups;
                    all.replaceRange(
                      all.indexOf(g),
                      all.indexOf(g) + 1,
                      g.parts,
                    );
                    _apartWords.addAll(g.parts);
                  }),
                  child: const Text('РАЗДЕЛИТЬ'),
                ),
              ],
            ),
          ),
        ListTile(
          key: Key('found_$key'),
          leading: Checkbox(
            key: Key('foundOn_$key'),
            tristate: true,
            value: on == 0
                ? false
                : on == all
                ? true
                : null,
            onChanged: (_) => setState(() {
              final to = on < all;
              g.on = to;
              for (final i in g.items) {
                i.on = to;
              }
            }),
          ),
          title: Row(
            children: [
              Icon(icon, size: 18, color: NColors.textDim),
              const SizedBox(width: 6),
              Expanded(
                child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          subtitle: Text(
            [
              if (about.isNotEmpty && title == null) about,
              for (final i in g.items)
                if (i.missing > 0)
                  'Скачан не полностью: страниц ${i.pages}, а должно быть '
                      '${i.info!.pages}',
              '$what · ${packSize(g.bytes)}',
              if (g.kind == FoundKind.chapters)
                [
                  if (g.fromPdf) 'из PDF',
                  g.strip ? 'манхва, лентой' : 'манга или комикс, страницами',
                ].join(', '),
              if (g.covers.isNotEmpty)
                'и ${g.covers.length} '
                    '${manyWord(g.covers.length, 'картинка', 'картинки', 'картинок')} к ней',
              if (title != null) '→ в ваш тайтл «${title.displayTitle}»',
            ].join('\n'),
            style: TextStyle(color: NColors.textDim, fontSize: 13),
          ),
          trailing: PopupMenuButton<String>(
            key: Key('foundMore_$key'),
            onSelected: (v) => unawaited(_change(g, v)),
            itemBuilder: (_) => [
              if (g.kind != FoundKind.other)
                const PopupMenuItem(value: 'name', child: Text('Название…')),
              if (g.kind == FoundKind.chapters && _title == null)
                const PopupMenuItem(
                  key: Key('foundAbout'),
                  value: 'about',
                  child: Text('Автор, художник, перевод…'),
                ),
              if (g.kind == FoundKind.chapters)
                PopupMenuItem(
                  value: 'strip',
                  child: Text(
                    g.strip ? 'Это манга (листать)' : 'Это манхва (лентой)',
                  ),
                ),
              if (g.fromPdf)
                const PopupMenuItem(
                  value: 'papers',
                  child: Text('Это не комикс, а документы'),
                ),
              if (g.hasPdf)
                const PopupMenuItem(
                  value: 'comic',
                  child: Text('PDF здесь — комиксы'),
                ),
              if (g.chosen.isNotEmpty && g.chosen.length < all)
                const PopupMenuItem(
                  value: 'split',
                  child: Text('Отмеченное — отдельно…'),
                ),
              if (_near(g).isNotEmpty)
                const PopupMenuItem(
                  value: 'join',
                  child: Text('Объединить с…'),
                ),
              if (g.fromFolders)
                const PopupMenuItem(
                  value: 'pics',
                  child: Text('Это не главы, а просто фото'),
                ),
              if (g.kind == FoundKind.pictures)
                const PopupMenuItem(
                  value: 'chap',
                  child: Text('Это страницы одной главы'),
                ),
              PopupMenuItem(
                value: 'open',
                child: Text(open ? 'Свернуть' : 'Показать по одному'),
              ),
            ],
          ),
          onTap: () => setState(() => open ? _open.remove(g) : _open.add(g)),
        ),
        if (open)
          for (final i in g.items.take(400))
            CheckboxListTile(
              key: ValueKey(i),
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: const EdgeInsets.only(left: 32, right: 16),
              value: g.on && i.on,
              title: Text(
                i.chapter == null
                    ? i.files.single.name
                    : Chapter(
                        id: '',
                        volume: i.chapter!.volume,
                        number: i.chapter!.number,
                        name: i.chapter!.name,
                      ).label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: i.pages > 0
                  ? Text('${i.pages} стр. · ${packSize(i.bytes)}')
                  : null,
              onChanged: (v) => setState(() {
                if (!g.on) {
                  g.on = true;
                  for (final o in g.items) {
                    o.on = false;
                  }
                }
                i.on = v ?? false;
              }),
            ),
      ],
    );
  }

  static String _aboutWords(FoundGroup g) => [
    for (final MapEntry(:key, value: label) in comicFields.entries)
      if (g.about[key] case final v?)
        if (v is List ? v.join(', ') : '$v' case final t when t.isNotEmpty)
          '$label: $t',
  ].join('\n');

  static String _span(FoundGroup g) {
    final a = g.items.first.chapter!.number, b = g.items.last.chapter!.number;
    final n = chaptersWord(g.items.length);
    return a.isEmpty || b.isEmpty || a == b ? n : '$n · $a–$b';
  }

  /// Those that may be the same thing as [g].
  List<FoundGroup> _near(FoundGroup g) => [
    for (final o in _found?.groups ?? const <FoundGroup>[])
      if (o != g && o.kind == g.kind && o.folder == g.folder) o,
  ];

  Future<void> _split(FoundGroup g) async {
    final t = await promptText(
      context,
      g.kind == FoundKind.chapters ? 'Название тайтла' : 'Название заметки',
      hint: 'Для отмеченных: ${g.chosen.length}',
      required: true,
    );
    if (t == null || t.trim().isEmpty) return;
    final all = _found!.groups;
    final n = g.split(t.trim());
    all.insert(all.indexOf(g) + 1, n);
    // What is left was not ticked: it stays so, in sight.
    _open.add(g);
  }

  Future<void> _join(FoundGroup g) async {
    final o = await showModalBottomSheet<FoundGroup>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(title: Text('«${g.title}» — это то же, что…')),
              for (final o in _near(g))
                ListTile(
                  title: Text(o.title),
                  subtitle: Text('${o.items.length} шт.'),
                  onTap: () => Navigator.pop(c, o),
                ),
            ],
          ),
        ),
      ),
    );
    if (o == null) return;
    // Ticks as they are, whichever way they were taken off.
    for (final x in [o, g]) {
      if (!x.on) {
        for (final i in x.items) {
          i.on = false;
        }
      }
    }
    o.on = true;
    o.join(g);
    _found!.groups.remove(g);
  }

  Future<void> _comics(FoundGroup g) async {
    final bad = <FoundItem>[];
    final out = <FoundGroup>[];
    for (final c in g.takePdfs()) {
      for (final i in c.items.toList()) {
        final l = await lookAtPdf(i.files.single.file, sure: true);
        if (l.pages == 0) {
          c.items.remove(i);
          bad.add(FoundItem(i.files));
          continue;
        }
        c.items[c.items.indexOf(i)] = FoundItem(
          i.files,
          chapter: i.chapter,
          pages: l.pages,
        );
        c.strip = l.strip;
      }
      if (c.items.isNotEmpty) out.add(c);
    }
    g.items.addAll(bad);
    if (!mounted) return;
    final all = _found!.groups;
    all.insertAll(all.indexOf(g), out);
    if (g.items.isEmpty) all.remove(g);
    if (bad.isNotEmpty) {
      showSnack(context, 'Не открылись (может, с паролем): ${bad.length}');
    }
  }

  Future<void> _change(FoundGroup g, String v) async {
    if (v == 'name') {
      final t = await promptText(
        context,
        g.kind == FoundKind.chapters ? 'Название тайтла' : 'Название заметки',
        initial: g.title,
        required: true,
      );
      if (t != null && t.trim().isNotEmpty) g.title = t.trim();
    } else if (v == 'about') {
      final r = await editComicAbout(
        context,
        g.title,
        g.about,
        known: knownAbout(_vault),
        folder: authorOfFolder(_vault, _to),
      );
      if (r != null) {
        g
          ..title = r.$1
          ..about = r.$2;
      }
    } else if (v == 'strip') {
      g.strip = !g.strip;
    } else if (v == 'split') {
      await _split(g);
    } else if (v == 'join') {
      await _join(g);
    } else if (v == 'comic') {
      await _comics(g);
    } else if (v == 'papers') {
      g.asFiles();
    } else if (v == 'pics') {
      g.asPictures();
    } else if (v == 'chap') {
      g.asChapter();
    } else {
      _open.contains(g) ? _open.remove(g) : _open.add(g);
    }
    if (mounted) setState(() {});
  }
}

/// [exact] have a copy checked byte by byte; [changed] are kept in another
/// shape: asked of apart.
Future<void> _askDelete(
  BuildContext context,
  List<FoundFile> exact,
  List<FoundFile> changed,
  String top,
  String root,
) async {
  var also = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        final all = [...exact, if (also) ...changed];
        final bytes = all.fold(0, (a, f) => a + f.size);
        return AlertDialog(
          title: Text('Удалить с телефона ${_files(all.length)}?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Освободится ${packSize(bytes)}. '
                  '${exact.isEmpty ? '' : 'Точные копии сверены с оригиналом. '}'
                  'То, что не добавлялось, останется на месте. Вернуть '
                  'удалённое в папку телефона будет нельзя.',
                ),
                if (changed.isNotEmpty)
                  CheckboxListTile(
                    key: const Key('phoneDeleteChanged'),
                    contentPadding: EdgeInsets.zero,
                    value: also,
                    onChanged: (v) => set(() => also = v ?? false),
                    title: Text('И ещё ${_files(changed.length)}'),
                    subtitle: const Text(
                      'В Notty они не точной копией: фото сжаты, из '
                      'PDF-комиксов взяты страницы',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('ОТМЕНА'),
            ),
            TextButton(
              onPressed: all.isEmpty ? null : () => Navigator.pop(c, true),
              child: const Text(
                'УДАЛИТЬ',
                style: TextStyle(color: NColors.danger),
              ),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true) return;
  final all = [...exact, if (also) ...changed];
  final (gone, left) = await deleteOriginals(all);
  await dropEmptied([for (final f in all) f.file.path], top, root);
  Toasts.instance.show(
    'Удалено с телефона: $gone'
    '${left > 0 ? ', не вышло или изменились: $left' : ''}',
  );
}
