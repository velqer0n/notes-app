import 'package:material_ui/material_ui.dart';

import '../../data/media_library.dart';
import '../../data/models.dart';
import '../../data/page_who.dart';
import '../../data/photo_index.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/gallery_home.dart' show AlbumScreen;
import '../widgets/media_grid.dart' show MediaItem;

/// Those who can be marked: marked before, then notes of characters and
/// people, by name.
List<String> everyone(Vault v) {
  final marked = v.everyoneMarked;
  final have = marked.toSet();
  final notes =
      [
        for (final n in v.all)
          if ((n.data['template'] == 'character' ||
                  n.type == NodeType.person) &&
              !have.contains(n.id) &&
              !v.isHidden(n) &&
              !v.isClosed(n))
            n,
      ]..sort(
        (a, b) => a.displayTitle.toLowerCase().compareTo(
          b.displayTitle.toLowerCase(),
        ),
      );
  return [...marked, for (final n in notes) n.id];
}

/// The photo by which [who] is shown: the cover of the note, else a marked
/// one.
String? faceOf(Vault v, String who, [List<MediaItem>? of]) =>
    v.get(who)?.gallery.firstOrNull ??
    (of ?? v.filesShown(v.media.marked([who])))
        .where((it) => it.$2.kind == AttachmentKind.image)
        .firstOrNull
        ?.$2
        .id;

/// A small round picture of [who].
class WhoFace extends StatelessWidget {
  final String? file;
  final double size;
  const WhoFace(this.file, {super.key, this.size = 40});

  @override
  Widget build(BuildContext context) => ClipOval(
    child: Container(
      width: size,
      height: size,
      color: NColors.panel,
      child: file == null
          ? Icon(Icons.person, color: NColors.textDim, size: size * 0.6)
          : EncryptedImage(
              attachmentId: file!,
              cacheWidth: 160,
              alignment: Alignment.topCenter,
            ),
    ),
  );
}

/// «Кто на фото»: marks on [items], any number of names at once. True when
/// something was changed.
Future<bool> markWhoFor(BuildContext context, List<MediaItem> items) async {
  if (items.isEmpty) return false;
  final v = context.vault;
  final ids = {for (final it in items) it.$2.id};
  final guesses = <String, double>{};
  if (PhotoIndex.of(v).seen.isNotEmpty || await _hasIndex(v)) {
    final (all, _) = await PhotoIndex.of(v).guesses();
    for (final (f, who, c) in all) {
      if (ids.contains(f.file) && c > (guesses[who] ?? 0)) guesses[who] = c;
    }
  }
  if (!context.mounted) return false;
  final r = await showModalBottomSheet<Map<String, bool>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _WhoSheet(vault: v, files: ids, guesses: guesses),
  );
  if (r == null || r.isEmpty) return false;
  for (final e in r.entries) {
    await v.markWho(ids, e.key, on: e.value);
  }
  final on = [
    for (final e in r.entries)
      if (e.value) ?v.whoName(e.key),
  ];
  Toasts.instance.show(
    on.isEmpty ? 'Отметки сняты' : 'Отмечено: ${on.join(', ')}',
  );
  return true;
}

Future<bool> _hasIndex(Vault v) async {
  await PhotoIndex.of(v).load();
  return PhotoIndex.of(v).seen.isNotEmpty;
}

/// One name for a group of photos: an existing one or a new.
Future<String?> pickOneWho(BuildContext context) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _WhoSheet(vault: context.vault, single: true),
    );

/// The same for what is no file of its own (pages of a comic): [marks] is
/// who is on each now, [first] stand at the top. What was changed, or null.
Future<Map<String, bool>?> askWho(
  BuildContext context, {
  required Map<String, Set<String>> marks,
  required String title,
  List<String> first = const [],
}) => showModalBottomSheet<Map<String, bool>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _WhoSheet(
    vault: context.vault,
    files: {...marks.keys},
    marks: marks,
    title: title,
    first: first,
  ),
);

class _WhoSheet extends StatefulWidget {
  final Map<String, Set<String>>? marks;
  final String? title;
  final List<String> first;
  final Vault vault;
  final Set<String> files;
  final Map<String, double> guesses;
  final bool single;
  const _WhoSheet({
    required this.vault,
    this.files = const {},
    this.guesses = const {},
    this.single = false,
    this.marks,
    this.title,
    this.first = const [],
  });

  @override
  State<_WhoSheet> createState() => _WhoSheetState();
}

class _WhoSheetState extends State<_WhoSheet> {
  Vault get v => widget.vault;
  final _q = TextEditingController();
  final _set = <String, bool>{};
  final _new = <String>[];
  late final _marks = widget.marks ?? v.media.who;
  late final List<String> _all = () {
    final g = widget.guesses.keys.toList()
      ..sort((a, b) => widget.guesses[b]!.compareTo(widget.guesses[a]!));
    final on = {for (final f in widget.files) ...?_marks[f]};
    final first = {
      ...on.where((x) => v.whoName(x) != null),
      ...g,
      ...widget.first,
    };
    return [...first, ...everyone(v).where((x) => !first.contains(x))];
  }();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  /// On all the photos, on none, or on some (null).
  bool? _state(String who) {
    if (_set[who] case final s?) return s;
    final n = widget.files
        .where((f) => _marks[f]?.contains(who) ?? false)
        .length;
    return n == 0
        ? false
        : n == widget.files.length
        ? true
        : null;
  }

  void _add(String name) {
    final id = v.nameForMarks(name);
    if (widget.single) return Navigator.pop(context, id);
    setState(() {
      if (!_all.contains(id)) _new.insert(0, id);
      _set[id] = true;
      _q.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim().toLowerCase();
    final names = [
      for (final id in [..._new, ..._all])
        if (v.whoName(id) case final n? when n.toLowerCase().contains(q))
          (id, n),
    ];
    final exact = names.any((x) => x.$2.toLowerCase() == q);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title != null
                            ? widget.title!
                            : widget.single
                            ? 'Кто это?'
                            : widget.files.length == 1
                            ? 'Кто на фото'
                            : 'Кто на фото · ${widget.files.length}',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!widget.single)
                      TextButton(
                        key: const Key('whoDone'),
                        onPressed: () => Navigator.pop(context, _set),
                        child: const Text('ГОТОВО'),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  key: const Key('whoQuery'),
                  controller: _q,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    hintText: 'Найти или вписать новое имя',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (q.isNotEmpty && !exact)
                      ListTile(
                        key: const Key('whoNew'),
                        leading: const Icon(Icons.add),
                        title: Text('Новое имя: ${_q.text.trim()}'),
                        subtitle: const Text(
                          'Заметка не нужна, связать с ней можно потом',
                        ),
                        onTap: () => _add(_q.text),
                      ),
                    for (final (id, name) in names)
                      if (widget.single)
                        ListTile(
                          key: Key('who_$name'),
                          leading: WhoFace(faceOf(v, id)),
                          title: Text(name),
                          onTap: () => Navigator.pop(context, id),
                        )
                      else
                        CheckboxListTile(
                          key: Key('who_$name'),
                          secondary: WhoFace(faceOf(v, id)),
                          title: Text(name),
                          subtitle: widget.guesses.containsKey(id)
                              ? Text(
                                  'Приложение думает, что это здесь',
                                  style: TextStyle(color: context.accent),
                                )
                              : null,
                          tristate: true,
                          value: _state(id),
                          onChanged: (_) =>
                              setState(() => _set[id] = _state(id) != true),
                        ),
                    if (names.isEmpty && q.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Впишите имя: персонажа или человека',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «Аля или Маша», «Аля, Маша и Юки вместе».
String gatherLabel(Vault v, List<String> who, bool all) {
  final n = [for (final id in who) v.whoName(id) ?? '?'];
  if (n.length < 2) return n.join();
  final last = n.removeLast();
  return all ? '${n.join(', ')} и $last вместе' : '${n.join(', ')} или $last';
}

/// «Собрать альбом»: of whom, and any of them or all at once. With [album]
/// changes whom it gathers.
Future<void> gatherAlbum(
  BuildContext context, {
  List<String> who = const [],
  MediaAlbum? album,
}) async {
  final v = context.vault;
  if (v.everyoneMarked.isEmpty) {
    await confirm(
      context,
      'Пока никто не отмечен',
      message:
          'Выберите фото в галерее и нажмите «⋮ › Кто на фото». Рисованных '
          'персонажей приложение может найти само: «Кто на фото › Скачать '
          'распознавание».',
      ok: 'ПОНЯТНО',
    );
    return;
  }
  final r = await showModalBottomSheet<(List<String>, bool, String)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _GatherSheet(vault: v, who: who, album: album),
  );
  if (r == null) return;
  final (ids, all, name) = r;
  var al = album;
  if (al == null) {
    al = await v.createAlbum(name);
  } else {
    al.name = name;
  }
  al
    ..who = ids
    ..whoAll = all;
  await v.saveMedia();
  if (album != null || !context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => AlbumScreen(title: name, album: al),
    ),
  );
}

class _GatherSheet extends StatefulWidget {
  final Vault vault;
  final List<String> who;
  final MediaAlbum? album;
  const _GatherSheet({required this.vault, required this.who, this.album});

  @override
  State<_GatherSheet> createState() => _GatherSheetState();
}

class _GatherSheetState extends State<_GatherSheet> {
  Vault get v => widget.vault;
  late final _who = [...widget.album?.who ?? widget.who];
  late bool _all = widget.album?.whoAll ?? false;
  late final _name = TextEditingController(text: widget.album?.name ?? '');
  late bool _own = widget.album != null;

  @override
  void initState() {
    super.initState();
    _title();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _title() {
    if (!_own) _name.text = _who.isEmpty ? '' : gatherLabel(v, _who, _all);
  }

  @override
  Widget build(BuildContext context) {
    final n = v.filesShown(v.media.marked(_who, all: _all)).length;
    final shown = v.whoShown();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 2),
                child: Text(
                  'Альбом по персонажам и людям',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Новые отмеченные фото попадут в него сами',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final id in {
                      ..._who.where((x) => v.whoName(x) != null),
                      ...shown.keys,
                    })
                      CheckboxListTile(
                        key: Key('gather_${v.whoName(id)}'),
                        secondary: WhoFace(faceOf(v, id)),
                        title: Text(v.whoName(id)!),
                        subtitle: Text('${shown[id]?.length ?? 0} фото'),
                        value: _who.contains(id),
                        onChanged: (on) => setState(() {
                          on! ? _who.add(id) : _who.remove(id);
                          _title();
                        }),
                      ),
                  ],
                ),
              ),
              if (_who.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: SegmentedButton<bool>(
                    key: const Key('gatherAll'),
                    segments: const [
                      ButtonSegment(value: false, label: Text('Любой из них')),
                      ButtonSegment(value: true, label: Text('Все на одном')),
                    ],
                    selected: {_all},
                    onSelectionChanged: (s) => setState(() {
                      _all = s.single;
                      _title();
                    }),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: TextField(
                  key: const Key('gatherName'),
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Название'),
                  onChanged: (_) => setState(() => _own = true),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  key: const Key('gatherDone'),
                  onPressed: _who.isEmpty || _name.text.trim().isEmpty
                      ? null
                      : () => Navigator.pop(context, (
                          _who,
                          _all,
                          _name.text.trim(),
                        )),
                  child: Text(
                    '${widget.album == null ? 'СОБРАТЬ' : 'СОХРАНИТЬ'} · $n',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «Кто на странице»: of a comic, one or several pages (a number and what
/// it is known by). True when something was changed.
Future<bool> markPagesFor(
  BuildContext context,
  Node comic,
  String chapter,
  List<(int, String)> pages,
) async {
  if (pages.isEmpty) return false;
  final v = context.vault;
  final marked = {for (final x in pagesWho(comic)) ...x.who};
  final r = await askWho(
    context,
    marks: whoOnPages(comic, pages),
    title: pages.length == 1
        ? 'Кто на странице'
        : 'Кто на страницах · ${pages.length}',
    // Those of this comic before all others.
    first: [
      ...marked.where((x) => v.whoName(x) != null),
      for (final n in v.all)
        if (n.data['template'] == 'character' &&
            n.str('sourceId') == comic.id &&
            !marked.contains(n.id) &&
            !v.isHidden(n) &&
            !v.isClosed(n))
          n.id,
    ],
  );
  if (r == null || r.isEmpty) return false;
  await markPages(v, comic, chapter, pages, r);
  final on = [
    for (final e in r.entries)
      if (e.value) ?v.whoName(e.key),
  ];
  Toasts.instance.show(
    on.isEmpty
        ? 'Отметки сняты'
        : 'Отмечено: ${on.join(', ')}. Страницы — в карточке, вкладка «Фото»',
  );
  return true;
}
