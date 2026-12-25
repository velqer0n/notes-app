/// «Папка с телефона»: choose a folder, see what is in it, tick, and it goes
/// into the app in the background.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/natural_sort.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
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
import 'chapters_screen.dart' show chaptersWord;

String _files(int n) => '$n ${manyWord(n, 'файл', 'файла', 'файлов')}';

/// Asks for a folder of the phone and takes it into [parentId] (null =
/// home). With [path] that folder is looked at again for what is new.
Future<void> addPhoneFolder(
  BuildContext context,
  String? parentId, {
  String? path,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => PhoneFolderScreen(parentId: parentId, path: path),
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
      builder: (c) => SafeArea(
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
  const PhoneFolderScreen({
    super.key,
    required this.parentId,
    this.path,
    this.files,
  });

  @override
  State<PhoneFolderScreen> createState() => _PhoneFolderScreenState();
}

class _PhoneFolderScreenState extends State<PhoneFolderScreen>
    with WidgetsBindingObserver {
  late final Vault _vault = context.vault;
  late final PlatformServices _services = context.services;
  bool _ready = false;

  /// Null until asked.
  bool? _allowed;
  late Directory _at = Directory(widget.path ?? _services.phoneRoot.path);
  List<(Directory, int)>? _subs;
  int _here = 0;

  bool _scanning = false;
  bool _stop = false;
  int _count = 0;
  FoundFolder? _found;

  /// Chosen one by one: copies of ours, there is nothing to delete after.
  Directory? _picked;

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
    if (widget.files case final l?) {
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
    widget.path == null ? await _list(_at) : await _scan(_at);
  }

  Future<void> _list(Directory d) async {
    setState(() {
      _at = d;
      _subs = null;
    });
    final subs = <(Directory, int)>[];
    var here = 0;
    try {
      await for (final e in d.list(followLinks: false)) {
        final name = p.basename(e.path);
        if (name.startsWith('.')) continue;
        if (e is Directory) {
          if (name == 'Android' && d.path == _services.phoneRoot.path) continue;
          var n = 0;
          try {
            n = await e.list(followLinks: false).length;
          } on FileSystemException {
            continue;
          }
          subs.add((e, n));
        } else {
          here++;
        }
      }
    } on FileSystemException {
      // Closed to us: shown empty.
    }
    if (!mounted || _at.path != d.path) return;
    subs.sort((a, b) {
      final e = (a.$2 == 0 ? 1 : 0) - (b.$2 == 0 ? 1 : 0);
      return e != 0
          ? e
          : naturalCompare(folderTitle(a.$1.path), folderTitle(b.$1.path));
    });
    setState(() {
      _subs = subs;
      _here = here;
    });
  }

  /// The app folder this one was put into before.
  Node? _linked(String path) {
    final parent = _vault.get(widget.parentId);
    if (phoneFoldersOf(parent).containsKey(path)) return parent;
    return _vault.all
        .where(
          (n) =>
              n.isFolder &&
              !n.isTrashed &&
              n.parentId == widget.parentId &&
              phoneFoldersOf(n).containsKey(path),
        )
        .firstOrNull;
  }

  Future<void> _scan(Directory d) async {
    setState(() {
      _at = d;
      _scanning = true;
      _stop = false;
      _count = 0;
    });
    final r = await scanFolder(
      d,
      seen: phoneFoldersOf(_linked(d.path))[d.path] ?? const {},
      report: (n) {
        if (mounted && !_stop) setState(() => _count = n);
        return !_stop;
      },
    );
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _found = r;
      // One title or two are shown opened.
      if (r != null && r.groups.length <= 2) _open.addAll(r.groups);
    });
  }

  Future<void> _pickFiles() async {
    final files = await _services.pickFiles();
    if (files.isEmpty || !mounted) return;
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

  Future<void> _go() async {
    final found = _found!;
    final bytes = found.chosenBytes;
    final free = await _services.freeSpace();
    if (!mounted) return;
    if (free != null && free < bytes + (300 << 20)) {
      showSnack(
        context,
        'Не хватает места: нужно ${packSize(bytes + (300 << 20))}, свободно '
        '${packSize(free)}. Снимите часть галочек',
      );
      return;
    }
    final vault = _vault, services = _services;
    final path = found.path;
    final own = _picked == null;
    var into = own ? _linked(path) : _vault.get(widget.parentId);
    if (into == null && own) {
      into = _own || widget.parentId == null
          ? await vault.createNode(
              NodeType.folder,
              widget.parentId,
              title: folderTitle(path),
            )
          : vault.get(widget.parentId);
    }
    if (!mounted) return;
    final target = into;
    final picked = _picked;
    _handed = true;
    var stop = false;
    final work = BackgroundWork.instance;
    final task = work.start(
      services,
      own ? 'С телефона: ${folderTitle(path)}' : 'Файлы с телефона',
      onStop: () => stop = true,
    );
    Navigator.pop(context);
    try {
      final r = await takeIn(
        vault,
        found,
        target?.id,
        await services.tempDir(),
        progress: (l, s) => work.update(task, line: l, progress: s),
        stopped: () => stop || vault.isDisposed,
      );
      if (own && target != null && !vault.isDisposed) {
        rememberPhoneFolder(target, path, r.sources);
        await vault.save(target, touch: false);
      }
      if (own && r.sources.isNotEmpty) {
        task.actionLabel = 'УДАЛИТЬ С ТЕЛЕФОНА';
        task.action = (c) => unawaited(_askDelete(c, r.sources));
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
          if (r.repeats > 0) 'уже было ${r.repeats}',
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

  bool get _canUp =>
      _found == null && !_scanning && _at.path != _services.phoneRoot.path;

  void _up() => unawaited(_list(_at.parent));

  @override
  Widget build(BuildContext context) {
    final f = _found;
    final back =
        widget.path == null && widget.files == null && _allowed == true;
    return PopScope(
      canPop: !(back && (_canUp || _scanning || f != null)),
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        if (_scanning) {
          setState(() => _stop = true);
        } else if (f != null) {
          setState(() => _found = null);
          unawaited(_list(_at));
        } else if (_canUp) {
          _up();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            f != null || _scanning || _canUp
                ? folderTitle(_at.path)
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

  Widget _browse() {
    final subs = _subs;
    return Column(
      children: [
        Expanded(
          child: subs == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  children: [
                    if (_canUp)
                      ListTile(
                        leading: const Icon(Icons.arrow_upward),
                        title: const Text('Выше'),
                        onTap: _up,
                      ),
                    for (final (d, n) in subs)
                      ListTile(
                        key: Key('dir_${p.basename(d.path)}'),
                        leading: Icon(
                          Icons.folder,
                          color: n == 0 ? NColors.textDim : context.accent,
                        ),
                        title: Text(folderTitle(d.path)),
                        subtitle: Text(
                          n == 0
                              ? 'пусто'
                              : '$n ${manyWord(n, 'объект', 'объекта', 'объектов')}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => unawaited(_list(d)),
                      ),
                    if (_here > 0)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Здесь же: ${_files(_here)}',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                  ],
                ),
        ),
        if (_canUp)
          Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('phoneTake'),
                onPressed: () => unawaited(_scan(_at)),
                child: Text('Взять папку «${folderTitle(_at.path)}»'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _results(FoundFolder f) {
    final count = [for (final g in f.groups) ...g.chosen].length;
    final parent = _vault.get(widget.parentId);
    final linked = _picked == null ? _linked(f.path) : null;
    final name = folderTitle(f.path);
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
              if (linked != null)
                _note(
                  Icons.sync,
                  'Новое добавится в «${linked.displayTitle}»'
                  '${f.known > 0 ? ', уже взятое (${_files(f.known)}) пропущено' : ''}',
                )
              else if (parent != null && _picked == null)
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
                        title: Text('Прямо в «${parent.displayTitle}»'),
                      ),
                    ],
                  ),
                )
              else if (_picked == null)
                _note(Icons.create_new_folder, 'Появится папка «$name»'),
              if (f.foreign > 0)
                _note(
                  Icons.warning_amber,
                  '${_files(f.foreign)} rar/7z: главы из них не прочитать, '
                  'нужен zip или cbz. Они ниже, без галочки',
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
                    : 'Добавить · ${packSize(f.chosenBytes)}',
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
        '$all фото · в заметку «${g.title}»',
      ),
      FoundKind.files => (
        Icons.description_outlined,
        'Видео, музыка, документы',
        '${_files(all)} · в заметку «${g.title}»',
      ),
      FoundKind.other => (
        Icons.help_outline,
        'Прочее',
        '${_files(all)} · в заметку «${g.title}»',
      ),
    };
    final title = g.kind == FoundKind.chapters
        ? titleFor(_vault, g.title)
        : null;
    final open = _open.contains(g);
    final key = '${g.folder}/${g.kind.name}/${g.title}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
              '$what · ${packSize(g.bytes)}',
              if (g.kind == FoundKind.chapters)
                g.strip ? 'манхва, лентой' : 'манга, страницами',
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
              if (g.kind == FoundKind.chapters)
                PopupMenuItem(
                  value: 'strip',
                  child: Text(
                    g.strip ? 'Это манга (листать)' : 'Это манхва (лентой)',
                  ),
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

  static String _span(FoundGroup g) {
    final a = g.items.first.chapter!.number, b = g.items.last.chapter!.number;
    final n = chaptersWord(g.items.length);
    return a.isEmpty || b.isEmpty || a == b ? n : '$n · $a–$b';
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
    } else if (v == 'strip') {
      g.strip = !g.strip;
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

Future<void> _askDelete(BuildContext context, List<FoundFile> files) async {
  final bytes = files.fold(0, (a, f) => a + f.size);
  final ok = await confirm(
    context,
    'Удалить с телефона ${_files(files.length)}?',
    message:
        'Освободится ${packSize(bytes)}. Каждый файл скопирован в Notty и '
        'сверен с копией. То, что не добавлялось, останется на месте. '
        'Вернуть удалённое в папку телефона будет нельзя.',
    ok: 'УДАЛИТЬ',
    danger: true,
  );
  if (!ok) return;
  final (gone, left) = await deleteOriginals(files);
  Toasts.instance.show(
    'Удалено с телефона: $gone'
    '${left > 0 ? ', не вышло или изменились: $left' : ''}',
  );
}
