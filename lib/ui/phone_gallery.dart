/// The phone's photos and videos to choose from, with every album there is
/// (Android's own chooser shows but a few of them).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/story.dart' show manyWord;
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart' show showSnack;
import 'theme.dart';
import 'widgets/attachments_view.dart' show formatSize;
import 'widgets/look_pages.dart';
import 'widgets/phone_video.dart';
import 'widgets/pinch.dart';
import 'widgets/toasts.dart';
import 'widgets/picture_file.dart';
import 'widgets/media_facts.dart';

/// As many as Samsung's gallery gives at once.
const _galleryMost = 500;

/// Lets the user choose and gives copies of what was chosen, in that order.
/// [albums]: at once in this window, on its albums.
Future<List<File>> pickFromPhoneGallery(
  NavigatorState nav, {
  required bool images,
  required bool videos,
  required bool many,
  bool direct = false,
  bool albums = false,
  void Function()? onCopy,
}) async {
  final services = nav.context.services;
  // The phone's own gallery first: there the albums lie as the user put them.
  if (!albums && !nav.context.app.settings.ownPicker) {
    Future<List<File>?> ask() => services.pickInGalleryApp(
      images: images,
      videos: videos,
      many: many,
      direct: direct,
    );
    // Asked at once it may not answer yet and does a moment later.
    var files = await ask();
    if (files == null) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      files = await ask();
    }
    if (files != null) {
      if (files.length >= _galleryMost) {
        Toasts.instance.show(
          'Галерея телефона отдаёт до $_galleryMost за раз. Больше: '
          '«Добавить» или «Ещё» → «Альбом целиком»',
        );
      }
      return files;
    }
    if (!nav.mounted) return const [];
  }
  final got = await nav.push<(List<PhoneMedia>, List<File>)>(
    MaterialPageRoute(
      builder: (_) => PhoneGalleryScreen(
        images: images,
        videos: videos,
        many: many,
        direct: direct,
        albums: albums,
      ),
    ),
  );
  if (got == null) return const [];
  final (chosen, files) = got;
  if (chosen.isEmpty) return files;
  var told = false;
  final out = <File>[];
  for (final m in chosen) {
    if (direct && await readable(m)) {
      out.add(File(m.path));
      continue;
    }
    if (!told) onCopy?.call();
    told = true;
    if (await services.galleryCopy(m) case final f?) out.add(f);
  }
  final lost = chosen.length - out.length;
  if (lost > 0) Toasts.instance.show('Не удалось взять файлов: $lost');
  return out;
}

/// Can be read where it lies: a big video is not copied just to be read.
Future<bool> readable(PhoneMedia m) async {
  if (m.path.isEmpty) return false;
  try {
    final f = await File(m.path).open();
    try {
      await f.read(1);
      return await f.length() > 0;
    } finally {
      await f.close();
    }
  } on FileSystemException {
    return false;
  }
}

/// An album made of the items themselves.
class PhoneAlbum {
  final String id;
  final String name;
  final List<PhoneMedia> items;
  const PhoneAlbum(this.id, this.name, this.items);
}

/// The names Android gives the folders of its own.
String albumName(String name) =>
    const {
      'Camera': 'Камера',
      'Screenshots': 'Скриншоты',
      'Screen recordings': 'Записи экрана',
      'Download': 'Загрузки',
      'Downloads': 'Загрузки',
      'Pictures': 'Изображения',
      'Movies': 'Фильмы',
      '': 'Память телефона',
      '0': 'Память телефона',
    }[name] ??
    name;

/// The folders of [items] (newest first), those with the newest things first;
/// before them the favourites and the videos.
List<PhoneAlbum> albumsOf(List<PhoneMedia> items) {
  final by = <String, PhoneAlbum>{};
  for (final m in items) {
    (by[m.albumId] ??= PhoneAlbum(
      m.albumId,
      albumName(m.album),
      [],
    )).items.add(m);
  }
  final favorites = [
    for (final m in items)
      if (m.favorite) m,
  ];
  final videos = [
    for (final m in items)
      if (m.video) m,
  ];
  return [
    if (favorites.isNotEmpty) PhoneAlbum('*favorites', 'Избранное', favorites),
    if (videos.isNotEmpty && videos.length < items.length)
      PhoneAlbum('*videos', 'Видео', videos),
    ...by.values,
  ];
}

class PhoneGalleryScreen extends StatefulWidget {
  final bool images, videos, many, direct;

  /// Opened for the albums, not because the gallery app is silent.
  final bool albums;
  const PhoneGalleryScreen({
    super.key,
    required this.images,
    required this.videos,
    required this.many,
    this.direct = false,
    this.albums = false,
  });

  @override
  State<PhoneGalleryScreen> createState() => _PhoneGalleryScreenState();
}

class _PhoneGalleryScreenState extends State<PhoneGalleryScreen>
    with WidgetsBindingObserver {
  /// Kept while the app runs.
  static bool _albums = false;

  /// Said when the gallery of the phone was asked for and did not open.
  String _why = '';

  PlatformServices? _services;
  String? _access;
  bool _asked = false;
  List<PhoneMedia>? _items;
  List<PhoneAlbum> _all = const [];
  PhoneAlbum? _open;

  /// In the order they were ticked.
  final _chosen = <String, PhoneMedia>{};
  final _scroll = ScrollController();
  static const _gap = 3.0;

  /// Ticking by sliding: from where, what it sets, what was ticked before.
  int? _from;
  bool _on = true;
  Map<String, PhoneMedia> _before = {};

  /// Which of the chosen in turn, by key.
  Map<String, int> _place = const {};

  @override
  void initState() {
    super.initState();
    if (widget.albums) _albums = true;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_services != null) return;
    _services = context.services;
    unawaited(_load(ask: true));
    if (!widget.albums && !context.app.settings.ownPicker) unawaited(_ask());
  }

  Future<void> _ask() async {
    final why = await _services!.galleryWhy();
    if (mounted) setState(() => _why = why);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _edge?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // Back from the phone's settings, or a photo has just been taken.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load({bool ask = false}) async {
    final s = _services!;
    var access = await s.galleryAccess();
    if (access == 'none' && ask && !_asked) {
      _asked = true;
      access = await s.askGallery();
    }
    final items = access == 'none'
        ? null
        : await s.galleryItems(images: widget.images, videos: widget.videos) ??
              const <PhoneMedia>[];
    if (!mounted) return;
    setState(() {
      _access = access;
      _items = items;
      _all = albumsOf(items ?? const []);
      final open = _open;
      if (open != null) _open = _all.where((a) => a.id == open.id).firstOrNull;
      final there = {for (final m in items ?? const <PhoneMedia>[]) m.key};
      _chosen.removeWhere((k, _) => !there.contains(k));
    });
  }

  /// Asked once more; when the phone no longer asks, its settings.
  Future<void> _allow() async {
    final s = _services!;
    final had = _access;
    final now = await s.askGallery();
    if (now != 'all' && now == had) await s.openGallerySettings();
    await _load();
  }

  Future<void> _app() async {
    final nav = Navigator.of(context);
    final app = context.app;
    final files = await _services!.pickInGalleryApp(
      images: widget.images,
      videos: widget.videos,
      many: widget.many,
      direct: widget.direct,
    );
    if (!mounted) return;
    if (files == null) {
      showSnack(context, 'Галерея телефона не открылась');
      await _ask();
    } else {
      // It is wanted, and it works: next time at once.
      if (app.isUnlocked && app.settings.ownPicker) {
        unawaited(
          app.updateSettings(app.vault.settings.copyWith(ownPicker: false)),
        );
      }
      if (files.isNotEmpty) nav.pop((const <PhoneMedia>[], files));
    }
  }

  void _tap(PhoneMedia m) {
    if (!widget.many) {
      Navigator.pop(context, ([m], const <File>[]));
      return;
    }
    setState(() {
      if (_chosen.remove(m.key) == null) _chosen[m.key] = m;
    });
  }

  /// Everything of [items], or nothing of it when all is chosen already.
  void _tickAll(List<PhoneMedia> items) => setState(() {
    if (items.every((m) => _chosen.containsKey(m.key))) {
      for (final m in items) {
        _chosen.remove(m.key);
      }
    } else {
      for (final m in items) {
        _chosen.putIfAbsent(m.key, () => m);
      }
    }
  });

  /// What stands in [shown] between the two ticked last and is not ticked,
  /// from the earlier one to the later.
  List<PhoneMedia> _between(List<PhoneMedia> shown) {
    if (_chosen.length < 2) return const [];
    final b = _chosen.keys.last;
    final a = _chosen.keys.elementAt(_chosen.length - 2);
    final i = shown.indexWhere((m) => m.key == a);
    final j = shown.indexWhere((m) => m.key == b);
    if (i < 0 || j < 0) return const [];
    final part = [
      for (var k = (i < j ? i : j) + 1; k < (i < j ? j : i); k++)
        if (!_chosen.containsKey(shown[k].key)) shown[k],
    ];
    return i < j ? part : part.reversed.toList();
  }

  void _fill(List<PhoneMedia> gap) => setState(() {
    final last = _chosen.keys.last;
    final m = _chosen.remove(last)!;
    for (final x in gap) {
      _chosen[x.key] = x;
    }
    _chosen[last] = m;
  });

  void _look(List<PhoneMedia> shown, int at) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => LookPages(
        count: shown.length,
        from: at,
        on: widget.many ? (i) => _chosen.containsKey(shown[i].key) : null,
        tick: (i) async => _tap(shown[i]),
        info: (i) {
          final m = shown[i];
          unawaited(
            showPhoneFacts(
              context,
              name: m.name,
              size: m.size,
              date: m.date,
              album: m.album,
              path: m.path,
              length: m.length,
            ),
          );
        },
        picture: (i) => PhoneThumb(shown[i], side: 1600, fit: BoxFit.contain),
        player: (i) => shown[i].video
            ? PhoneVideo(shown[i], key: ValueKey(shown[i].key))
            : null,
      ),
    ),
  );

  int? _indexAt(Offset p, double width, int columns, int count) {
    final step = (width + _gap) / columns;
    final row = (p.dy + _scroll.offset) ~/ step;
    final col = (p.dx ~/ step).clamp(0, columns - 1);
    final i = row * columns + col;
    return i < 0 || i >= count ? null : i;
  }

  void _pick(List<PhoneMedia> shown, int? i, Offset at) {
    if (i == null) return;
    _down = at;
    _from = i;
    _before = {..._chosen};
    _on = !_chosen.containsKey(shown[i].key);
    _slide(shown, i);
  }

  /// Near the top or the bottom the grid goes on by itself while the finger
  /// is held there, the faster the nearer to the edge.
  Timer? _edge;
  Offset _finger = Offset.zero, _down = Offset.zero;
  double _height = 0;

  /// How far into the edge the finger is. The row it began in does not count:
  /// it has to have gone that way.
  double get _pull {
    const near = 72.0, gone = 24.0;
    final y = _finger.dy;
    if (y < near && y < _down.dy - gone) return y - near;
    if (y > _height - near && y > _down.dy + gone) return y - (_height - near);
    return 0;
  }

  void _follow(Offset p, double height, VoidCallback slide) {
    if (_from == null) return;
    _finger = p;
    _height = height;
    _go = slide;
    slide();
    if (_pull == 0) return _stopEdge();
    _edge ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || !_scroll.hasClients || _from == null) return;
      final at = _scroll.position;
      final to = (at.pixels + _pull.clamp(-72, 72) / 4).clamp(
        at.minScrollExtent,
        at.maxScrollExtent,
      );
      if (to == at.pixels) return;
      at.jumpTo(to);
      _go();
    });
  }

  VoidCallback _go = () {};

  void _stopEdge() {
    _edge?.cancel();
    _edge = null;
  }

  void _endPick() {
    _from = null;
    _stopEdge();
  }

  void _slide(List<PhoneMedia> shown, int? to) {
    final from = _from;
    if (from == null || to == null) return;
    setState(() {
      _chosen
        ..clear()
        ..addAll(_before);
      final step = to < from ? -1 : 1;
      for (var i = from; i != to + step; i += step) {
        final m = shown[i];
        if (_on) {
          _chosen.putIfAbsent(m.key, () => m);
        } else {
          _chosen.remove(m.key);
        }
      }
    });
  }

  Widget _grid(List<PhoneMedia> shown) => PinchColumns(
    columns: switch (context.app.settings.views['phoneColumns']) {
      final num n => n.toInt().clamp(2, 6),
      _ => (MediaQuery.sizeOf(context).width / 110).floor().clamp(3, 6),
    },
    onSet: (n) => context.app.keepView('phoneColumns', n),
    builder: (context, columns, pinching) => _tiles(shown, columns, pinching),
  );

  Widget _tiles(
    List<PhoneMedia> shown,
    int columns,
    bool pinching,
  ) => LayoutBuilder(
    builder: (context, box) {
      final grid = GridView.builder(
        key: PageStorageKey('phoneGrid_${_open?.id}'),
        controller: _scroll,
        physics: pinching ? const NeverScrollableScrollPhysics() : null,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: _gap,
          crossAxisSpacing: _gap,
        ),
        itemCount: shown.length,
        itemBuilder: (_, i) => _tile(shown, i),
      );
      if (!widget.many) return Scrollbar(controller: _scroll, child: grid);
      final size = Size(box.maxWidth, box.maxHeight);
      int? at(Offset p) => _indexAt(p, size.width, columns, shown.length);
      void start(Offset p) => _pick(shown, at(p), p);
      void move(Offset p) {
        if (pinching) return;
        _follow(p, size.height, () => _slide(shown, at(_finger)));
      }

      return RawGestureDetector(
        gestures: {
          // Held for a moment: ticks from there, any way it goes.
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: const Duration(milliseconds: 280),
                ),
                (r) => r
                  ..onLongPressStart = ((d) => start(d.localPosition))
                  ..onLongPressMoveUpdate = ((d) => move(d.localPosition))
                  ..onLongPressEnd = ((_) => _endPick())
                  ..onLongPressCancel = _endPick,
              ),
          // Begun sideways it ticks at once and may then go down; begun
          // up or down it scrolls.
          HorizontalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                HorizontalDragGestureRecognizer
              >(
                HorizontalDragGestureRecognizer.new,
                (r) => r
                  ..dragStartBehavior = DragStartBehavior.down
                  ..onStart = ((d) {
                    if (!pinching) start(d.localPosition);
                  })
                  ..onUpdate = ((d) => move(d.localPosition))
                  ..onEnd = ((_) => _endPick())
                  ..onCancel = _endPick,
              ),
        },
        child: Scrollbar(controller: _scroll, child: grid),
      );
    },
  );

  Widget _tile(List<PhoneMedia> shown, int i) {
    final m = shown[i];
    final n = _place[m.key] ?? 0;
    return GestureDetector(
      key: Key('phoneItem_$i'),
      onTap: () => _tap(m),
      child: Stack(
        fit: StackFit.expand,
        children: [
          PhoneThumb(m, key: ValueKey(m.key)),
          if (n > 0) ColoredBox(color: Colors.black.withValues(alpha: 0.35)),
          if (m.video)
            Positioned(
              left: 4,
              bottom: 4,
              child: _Label(icon: Icons.play_arrow, text: lengthOf(m.length)),
            ),
          // The corner with the length plays it.
          if (m.video)
            Positioned(
              left: 0,
              bottom: 0,
              child: GestureDetector(
                key: Key('phonePlay_$i'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _look(shown, i),
                child: const SizedBox(width: 48, height: 34),
              ),
            ),
          if (widget.many)
            Positioned(
              right: 5,
              top: 5,
              child: Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: n > 0
                      ? context.accent
                      : Colors.black.withValues(alpha: 0.3),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                child: n == 0
                    ? null
                    : Padding(
                        padding: const EdgeInsets.all(2),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '$n',
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          Positioned(
            right: 0,
            bottom: 0,
            child: GestureDetector(
              key: Key('phoneLook_$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _look(shown, i),
              child: const Padding(
                padding: EdgeInsets.fromLTRB(10, 10, 5, 5),
                child: _Label(icon: Icons.open_in_full),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _albumGrid() => GridView.builder(
    key: const PageStorageKey('phoneAlbums'),
    padding: const EdgeInsets.all(12),
    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 190,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      // The cover is a square, the two lines under it are as tall as they are.
      mainAxisExtent: 160 + MediaQuery.textScalerOf(context).scale(44),
    ),
    itemCount: _all.length,
    itemBuilder: (_, i) {
      final a = _all[i];
      final n = a.items.where((m) => _chosen.containsKey(m.key)).length;
      return GestureDetector(
        key: Key('phoneAlbum_$i'),
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _open = a),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PhoneThumb(a.items.first, key: ValueKey(a.items.first.key)),
                    if (widget.many)
                      Positioned(
                        right: 0,
                        top: 0,
                        child: Semantics(
                          button: true,
                          label: 'Выбрать альбом целиком',
                          child: GestureDetector(
                            key: Key('phoneAlbumTick_$i'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _tickAll(a.items),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(14, 8, 8, 14),
                              child: _Tick(
                                all: n == a.items.length,
                                some: n > 0,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              [
                NumberFormat.decimalPattern('ru').format(a.items.length),
                if (n > 0) 'выбрано $n',
              ].join(' · '),
              maxLines: 1,
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
          ],
        ),
      );
    },
  );

  Widget _message(String text, {String? button}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          if (button != null) ...[
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('phoneAllow'),
              onPressed: _allow,
              child: Text(button),
            ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final open = _open;
    final shown = open?.items ?? items ?? const <PhoneMedia>[];
    final inAlbums = _albums && open == null;
    _place = {for (final (i, k) in _chosen.keys.indexed) k: i + 1};
    final every =
        shown.isNotEmpty && shown.every((m) => _chosen.containsKey(m.key));
    final gap = widget.many && !inAlbums
        ? _between(shown)
        : const <PhoneMedia>[];
    final size = _chosen.values.fold(0, (a, m) => a + m.size);
    final Widget body;
    if (_access == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_access == 'none') {
      body = _message(
        'Чтобы показать все альбомы телефона, нужен доступ к фото и видео. '
        'В окне телефона выберите «Разрешить все».',
        button: 'Разрешить',
      );
    } else if (shown.isEmpty) {
      body = _message(widget.videos ? 'Фото и видео нет' : 'Фото нет');
    } else {
      body = inAlbums ? _albumGrid() : _grid(shown);
    }
    return PopScope(
      canPop: open == null,
      onPopInvokedWithResult: (done, _) {
        if (!done) setState(() => _open = null);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            // How many are chosen is said on the button.
            open?.name ?? 'Галерея',
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (_chosen.isNotEmpty)
              IconButton(
                key: const Key('phoneClear'),
                tooltip: 'Снять выбор',
                icon: const Icon(Icons.deselect),
                onPressed: () => setState(_chosen.clear),
              ),
            if (widget.many && shown.isNotEmpty)
              TextButton(
                key: const Key('phoneAll'),
                onPressed: () => _tickAll(shown),
                child: Text(every ? 'СНЯТЬ ВСЕ' : 'ВЫБРАТЬ ВСЕ'),
              ),
          ],
        ),
        body: Column(
          children: [
            if (_access == 'some')
              ListTile(
                key: const Key('phoneSome'),
                tileColor: NColors.panel,
                leading: Icon(Icons.info_outline, color: context.accent),
                title: const Text('Телефон показывает только часть фото'),
                subtitle: const Text('Нажмите и выберите «Разрешить все»'),
                onTap: _allow,
              ),
            if (open == null)
              ListTile(
                key: const Key('phoneApp'),
                dense: true,
                leading: Icon(
                  Icons.photo_library_outlined,
                  color: context.accent,
                ),
                title: const Text('Открыть галерею телефона'),
                subtitle: _why.isEmpty
                    ? null
                    : Text('Сама она не открылась: $_why'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _app,
              ),
            if (open == null && (items?.isNotEmpty ?? false))
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      label: Text('Все', key: Key('phoneTabAll')),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('Альбомы', key: Key('phoneTabAlbums')),
                    ),
                  ],
                  selected: {_albums},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _albums = s.first),
                ),
              ),
            Expanded(child: body),
            if (gap.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton.tonalIcon(
                  key: const Key('phoneBetween'),
                  icon: const Icon(Icons.unfold_more),
                  label: Text('Выбрать всё между · ${gap.length}'),
                  onPressed: () => _fill(gap),
                ),
              ),
          ],
        ),
        bottomNavigationBar: _chosen.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: FilledButton(
                    key: const Key('phoneTake'),
                    onPressed: () => Navigator.pop(context, (
                      _chosen.values.toList(),
                      const <File>[],
                    )),
                    child: Text(
                      'Добавить ${_chosen.length} '
                      '${manyWord(_chosen.length, 'файл', 'файла', 'файлов')}'
                      '${size == 0 ? '' : ' · ${formatSize(size)}'}',
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// The circle of an album: whole, a part of it, nothing.
class _Tick extends StatelessWidget {
  final bool all, some;
  const _Tick({required this.all, required this.some});

  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 28,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: some ? context.accent : Colors.black.withValues(alpha: 0.35),
      border: Border.all(color: Colors.white, width: 1.5),
    ),
    child: some
        ? Icon(all ? Icons.check : Icons.remove, size: 18, color: Colors.black)
        : null,
  );
}

class _Label extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Label({required this.icon, this.text = ''});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Padding(
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          if (text.isNotEmpty)
            Text(
              text,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
        ],
      ),
    ),
  );
}

/// A small picture of [media], made by the phone; the last few hundred are
/// kept while the app runs.
class PhoneThumb extends StatefulWidget {
  final PhoneMedia media;
  final int side;
  final BoxFit fit;
  const PhoneThumb(
    this.media, {
    super.key,
    this.side = 320,
    this.fit = BoxFit.cover,
  });

  @override
  State<PhoneThumb> createState() => _PhoneThumbState();
}

class _PhoneThumbState extends State<PhoneThumb> {
  static final _kept = <String, Uint8List>{};
  Uint8List? _bytes;
  bool _asked = false;
  bool _none = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    final small = widget.side <= 320;
    final key = widget.media.key;
    final had = small ? _kept.remove(key) : null;
    if (had != null) {
      // The last used goes last.
      _kept[key] = _bytes = had;
      return;
    }
    final b = await context.services.galleryThumb(
      widget.media,
      side: widget.side,
    );
    if (b != null && small) {
      _kept[key] = b;
      if (_kept.length > 500) _kept.remove(_kept.keys.first);
    }
    if (!mounted) return;
    setState(() {
      _bytes = b;
      _none = b == null;
    });
  }

  @override
  Widget build(BuildContext context) => _bytes == null
      ? ColoredBox(
          color: NColors.panel,
          child: _none
              ? Icon(
                  widget.media.video ? Icons.movie : Icons.image,
                  color: NColors.textDim,
                )
              : null,
        )
      : pictureOf(
          _bytes!,
          fit: widget.fit,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => ColoredBox(color: NColors.panel),
        );
}
