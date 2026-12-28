import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/photo_index.dart';
import '../../data/photo_look.dart';
import '../../services/drawn_net.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/gallery_home.dart' show AlbumScreen;
import '../widgets/media_grid.dart';
import 'who_pick.dart';

/// «Найти по фото»: a picture from the phone or the camera, and what of it
/// there is in the notes.
Future<void> searchByPhoto(BuildContext context) async {
  final from = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            title: Text('Найти по фото'),
            subtitle: Text(
              'Тот же кадр в заметках, даже обрезанный, и кто из ваших '
              'рисованных персонажей на нём',
            ),
          ),
          ListTile(
            key: const Key('searchGallery'),
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Из галереи телефона'),
            onTap: () => Navigator.pop(c, false),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Снять'),
            onTap: () => Navigator.pop(c, true),
          ),
        ],
      ),
    ),
  );
  if (from == null || !context.mounted) return;
  final f = await context.services.pickImage(camera: from, compress: false);
  if (f == null) return;
  final b = await f.readAsBytes();
  if (!context.mounted) return;
  await openPhotoSearch(context, b);
}

/// [not]: the photo itself, when it is one of the notes.
Future<void> openPhotoSearch(
  BuildContext context,
  Uint8List bytes, {
  String? not,
}) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => PhotoSearchScreen(bytes, not: not)),
);

class PhotoSearchScreen extends StatefulWidget {
  final Uint8List bytes;
  final String? not;
  const PhotoSearchScreen(this.bytes, {super.key, this.not});

  @override
  State<PhotoSearchScreen> createState() => _PhotoSearchScreenState();
}

class _PhotoSearchScreenState extends State<PhotoSearchScreen> {
  PhotoIndex? _index;
  final _sel = MediaSelection();
  bool _looking = true, _bad = false;
  int _run = 0;

  /// Null: a photograph, or the networks are not here.
  bool? _drawn;
  List<String> _same = const [];
  List<(String, double)> _who = const [];
  List<String> _like = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_index != null) return;
    _index = PhotoIndex.of(context.vault)..addListener(_changed);
    unawaited(_look());
  }

  @override
  void dispose() {
    _index?.removeListener(_changed);
    _sel.dispose();
    super.dispose();
  }

  bool _was = false;

  /// Looked through to the end: searched anew.
  void _changed() {
    final now = _index!.working;
    if (_was && !now) unawaited(_look());
    _was = now;
    if (mounted) setState(() {});
  }

  static Future<List<(String, double)>> _rough(Grey q, Map<String, Grey> m) =>
      Isolate.run(() => roughFrames(q, m));
  static Future<List<(String, double)>> _fine(
    Grey q,
    Map<String, Grey> m,
    List<(String, double)> r,
  ) => Isolate.run(() => findFrame(q, m, rough: r));
  static Future<Grey> _grey(Pixels p) =>
      Isolate.run(() => Grey.of(p, box: insideOf(p)));

  static Future<(List<(String, double)>, List<String>)> _faces(
    List<Face> mine,
    List<Face> all,
    Map<String, List<Int8List>> known,
  ) => Isolate.run(() {
    final who = [for (final (_, w, c) in guessWho(mine, known)) (w, c)];
    final looks = [for (final f in mine) lookOf(f.look)];
    final best = <String, double>{};
    for (final f in all) {
      final l = lookOf(f.look);
      final c = looks.fold(-1.0, (m, x) => math.max(m, alike(l, x)));
      if (c >= maybeSame && c > (best[f.file] ?? 0)) best[f.file] = c;
    }
    final ids = best.keys.toList()
      ..sort((a, b) => best[b]!.compareTo(best[a]!));
    return (who, ids);
  });

  Future<void> _look() async {
    final run = ++_run;
    final index = _index!, s = context.services;
    if (mounted) setState(() => _looking = true);
    await index.load();
    final store = DrawnStore.instance;
    await store.look(s);
    final p = await pixelsOf(widget.bytes);
    if (p == null) {
      if (mounted) {
        setState(() {
          _bad = true;
          _looking = false;
        });
      }
      return;
    }
    final q = await _grey(p);
    final greys = index.greys()..remove(widget.not);
    // Shared between three threads.
    final parts = [for (var i = 0; i < 3; i++) <String, Grey>{}];
    var i = 0;
    for (final e in greys.entries) {
      parts[i++ % 3][e.key] = e.value;
    }
    final rough = [
      for (final l in await Future.wait([
        for (final m in parts)
          if (m.isNotEmpty) _rough(q, m),
      ]))
        ...l,
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final few = {for (final (id, _) in rough.take(60)) id: greys[id]!};
    final same = few.isEmpty
        ? const <(String, double)>[]
        : await _fine(q, few, rough.take(60).toList());
    if (!mounted || run != _run) return;
    setState(() => _same = [for (final (id, _) in same) id]);
    if (store.ready) {
      final net = store.open();
      try {
        final f = await drawnFaces(net, p);
        _drawn = f != null;
        if (f != null && f.isNotEmpty) {
          final mine = [for (final (b, l) in f) Face('', b, l)];
          final (who, like) = await _faces(mine, [
            for (final x in index.faces())
              if (x.file != widget.not) x,
          ], index.known());
          _who = who;
          _like = like;
        }
      } catch (_) {
        // The network does not start here: the frame itself is found anyway.
      } finally {
        await net.close();
      }
    }
    if (mounted && run == _run) setState(() => _looking = false);
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault, index = _index!;
    final store = DrawnStore.instance;
    final left = index.left(faces: store.ready);
    List<MediaItem> items(List<String> ids) {
      final by = {for (final it in v.filesShown(ids.toSet())) it.$2.id: it};
      return [for (final id in ids) ?by[id]];
    }

    final same = items(_same);
    final like = items([
      for (final id in _like)
        if (!_same.contains(id)) id,
    ]).take(300).toList();
    final who = [
      for (final (id, c) in _who)
        if (v.whoName(id) != null) (id, c),
    ];
    final shown = [...same, ...like];
    final sameIds = _same.toSet();
    return ListenableBuilder(
      listenable: _sel,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Поиск по фото')),
        body: MediaGrid(
          items: shown,
          selection: _sel,
          groupOf: (it) => sameIds.contains(it.$2.id)
              ? 'Тот же кадр'
              : 'Похожий персонаж',
          header: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      widget.bytes,
                      width: 110,
                      height: 140,
                      cacheWidth: 330,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const SizedBox(width: 110, height: 140),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _bad
                          ? 'Эта картинка не открывается'
                          : _looking
                          ? 'Ищу…'
                          : [
                              same.isEmpty
                                  ? 'Такого кадра в заметках нет'
                                  : 'Кадр есть в заметках: ${same.length}',
                              if (!store.ready)
                                'Чтобы узнавать рисованных персонажей, '
                                    'скачайте распознавание: «Галерея › '
                                    'Альбомы › Кто на фото»'
                              else if (_drawn == false)
                                'Это фотография: ищу только сам кадр, людей '
                                    'по лицу не сличаю'
                              else if (who.isEmpty)
                                'Никого из известных не узнаю',
                            ].join('.\n\n'),
                      key: const Key('searchSays'),
                    ),
                  ),
                ],
              ),
            ),
            if (_looking) const LinearProgressIndicator(),
            for (final (id, c) in who)
              ListTile(
                key: Key('searchWho_${v.whoName(id)}'),
                leading: WhoFace(faceOf(v, id), size: 46),
                title: Text(v.whoName(id)!),
                subtitle: Text(
                  c >= 0.75
                      ? 'очень похоже'
                      : c >= 0.67
                      ? 'похоже'
                      : 'возможно',
                ),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AlbumScreen(title: v.whoName(id)!, who: id),
                  ),
                ),
              ),
            if (left > 0 && !index.working)
              ListTile(
                key: const Key('searchFill'),
                leading: const Icon(Icons.hourglass_empty),
                title: Text('Ещё не просмотрено фото: $left'),
                subtitle: const Text('Их пока не найти'),
                trailing: Text(
                  'ПОСМОТРЕТЬ',
                  style: TextStyle(color: context.accent),
                ),
                onTap: () => unawaited(index.run(context.services)),
              ),
            if (index.working)
              ListTile(
                leading: const Icon(Icons.hourglass_top),
                title: Text('Смотрю фото: ${index.task!.line}'),
                subtitle: const Text('Когда закончу, поищу ещё раз'),
              ),
          ],
          empty: const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// Finds what is like the photo [a] of a note.
Future<void> searchLike(BuildContext context, Attachment a) async {
  final b = await context.vault.readAttachment(a.id);
  if (context.mounted) await openPhotoSearch(context, b, not: a.id);
}
