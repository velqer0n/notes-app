/// «Сжать фото и видео» of a whole folder: what each folder, note and file
/// inside takes now, what it would take, and only what is worth it ticked.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/ink_sheet.dart';
import '../data/models.dart';
import '../data/page_fix.dart' show PageSource;
import '../data/page_zip.dart';
import '../data/shrink_plan.dart';
import '../data/vault.dart';
import '../services/mp4_info.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'compare/compare_pictures.dart';
import 'media_add.dart' show sideFor, smallSize;
import 'theme.dart';
import 'video_shrink.dart';
import 'widgets/attachments_view.dart' show EncryptedImage, formatSize;
import 'widgets/toasts.dart';
import 'widgets/video_view.dart' show VideoStill;

Future<void> openFolderShrink(BuildContext context, List<String> ids) async {
  if (VideoShrinker.instance.running) {
    Toasts.instance.show('Уже сжимаю: дождитесь или нажмите «Стоп»');
    return;
  }
  final (tree, locked) = shrinkTree(context.vault, ids);
  if (tree.isEmpty) {
    Toasts.instance.show(
      locked > 0
          ? 'Папка закрыта паролем: сначала откройте её'
          : 'Внутри нет фото и видео',
    );
    return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => FolderShrinkScreen(tree, locked)),
  );
}

class FolderShrinkScreen extends StatefulWidget {
  final List<ShrinkBranch> tree;
  final int locked;
  const FolderShrinkScreen(this.tree, this.locked, {super.key});

  @override
  State<FolderShrinkScreen> createState() => _FolderShrinkScreenState();
}

class _FolderShrinkScreenState extends State<FolderShrinkScreen> {
  late final Vault _vault = context.vault;
  late final PlatformServices _services = context.services;

  /// One folder chosen: what lies in it is shown at once.
  late final _top =
      widget.tree.length == 1 && widget.tree.single.inside.isNotEmpty
      ? [
          ...widget.tree.single.inside,
          if (widget.tree.single.own.isNotEmpty)
            ShrinkBranch(widget.tree.single.node, [], widget.tree.single.own),
        ]
      : widget.tree;
  late final _files = [for (final b in _top) ...b.files];
  late final _bytes = _files.fold(0, (s, f) => s + f.att.size);

  final _videos = <String, VideoInfo?>{};
  final _photos = <String, PhotoLook>{};

  /// Photos really made, by the side: the size, 0 = nothing gained.
  final _tried = <int, Map<String, int>>{};

  /// How the guesses were off on those.
  final _by = <int, double>{};

  final _own = <String, bool>{};
  final _open = <String>{};
  int _side = 1080, _photo = 2048;
  bool _trash = false, _begun = false, _dead = false, _least = false;
  bool _trying = false;
  int? _free;

  /// What each file would take and whether it is ticked by itself.
  Map<String, int> _made = {};
  Set<String> _good = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) return;
    _begun = true;
    unawaited(_look());
  }

  @override
  void dispose() {
    _dead = true;
    SealedSource.forget();
    super.dispose();
  }

  int get _seen => _videos.length + _photos.length;
  bool get _known => _seen == _files.length;

  Future<void> _look() async {
    final free = await _services.freeSpace();
    if (_dead) return;
    setState(() => _free = free);
    var told = DateTime.now();
    for (final f in _files) {
      if (_dead || _vault.isDisposed) return;
      final src = SealedSource(
        _vault.cipher,
        _vault.store.attachmentFile(f.att.id),
      );
      if (f.video) {
        _videos[f.att.id] = await readMp4(src);
      } else {
        _photos[f.att.id] = await _photoLook(src, f.att);
      }
      final now = DateTime.now();
      if (!_dead && now.difference(told).inMilliseconds > 250) {
        told = now;
        setState(() {});
      }
    }
    SealedSource.forget();
    if (_dead) return;
    setState(_count);
    await _try();
  }

  Future<PhotoLook> _photoLook(SealedSource src, Attachment a) async {
    try {
      final head = await src.read(0, 256 << 10);
      final special =
          moreThanPicture(head) ||
          // What was written by hand is told by the whole file.
          (head.length > 1 &&
              head[0] == 0x89 &&
              InkSheet.from(
                    head.length < a.size && a.size < 30 << 20
                        ? await src.read(0, a.size)
                        : head,
                  ) !=
                  null);
      return PhotoLook.of(head, a.name, special: special);
    } catch (_) {
      return PhotoLook.none;
    }
  }

  /// A few photos are really made: the guess for the rest goes by them.
  Future<void> _try() async {
    final side = _photo;
    if (side == 0 || _tried.containsKey(side) || _trying) return;
    final able = [
      for (final f in _files)
        if (!f.video && photoGuess(_photos[f.att.id]!, f.att.size, side) > 0) f,
    ]..sort((a, b) => a.att.size.compareTo(b.att.size));
    if (able.isEmpty) return;
    setState(() => _trying = true);
    final got = _tried[side] = {};
    final off = <double>[];
    const most = 7;
    for (var i = 0; i < math.min(most, able.length); i++) {
      if (_dead || _vault.isDisposed || VideoShrinker.instance.running) break;
      final f = able[able.length <= most ? i : (i * 2 + 1) * able.length ~/ 14];
      if (got.containsKey(f.att.id)) continue;
      final guess = photoGuess(_photos[f.att.id]!, f.att.size, side);
      try {
        final small = await smallerPhoto(_vault, _services, f.att, side);
        final size = small == null ? 0 : await small.length();
        if (small != null) await _services.discardPicked(small);
        got[f.att.id] = size;
        off.add((size == 0 ? f.att.size : size) / guess);
      } catch (_) {
        // Told by the others.
      }
    }
    _trying = false;
    if (off.isNotEmpty) {
      off.sort();
      _by[side] = off[off.length ~/ 2].clamp(0.3, 3);
    }
    if (_dead) return;
    setState(_count);
    // Another size was chosen meanwhile.
    if (_photo != side) await _try();
  }

  void _count() {
    _made = {};
    _good = {};
    for (final f in _files) {
      final a = f.att;
      if (f.video) {
        final i = _videos[a.id];
        final s = sideFor(i, a.size, _side);
        if (s > 0) _made[a.id] = smallSize(i!, s);
      } else {
        final m =
            _tried[_photo]?[a.id] ??
            photoGuess(_photos[a.id]!, a.size, _photo, by: _by[_photo] ?? 1);
        if (m > 0 && m < a.size) _made[a.id] = m;
      }
      if (_made[a.id] case final m? when worthIt(a.size, a.size - m)) {
        _good.add(a.id);
      }
    }
    // A note where all of it together is next to nothing is left alone.
    void walk(ShrinkBranch b) {
      b.inside.forEach(walk);
      final all = b.own.fold(0, (s, f) => s + f.att.size);
      final less = b.own.fold(
        0,
        (s, f) => _good.contains(f.att.id) ? s + _less(f) : s,
      );
      if (less < all * 0.1 && less < 5 << 20) {
        _good.removeAll([for (final f in b.own) f.att.id]);
      }
    }

    _top.forEach(walk);
  }

  int _less(ShrinkFile f) => f.att.size - (_made[f.att.id] ?? f.att.size);

  /// Whether it can be tried at all: a video that says nothing of itself and
  /// a photo that was not measured can, the gain is seen only then.
  bool _blind(ShrinkFile f) => f.video
      ? _side > 0 && _videos[f.att.id] == null
      : _photo > 0 &&
            !_photos[f.att.id]!.measured &&
            !_photos[f.att.id]!.special;
  bool _can(ShrinkFile f) => _made.containsKey(f.att.id) || _blind(f);
  bool _on(ShrinkFile f) =>
      _can(f) && (_own[f.att.id] ?? _good.contains(f.att.id));

  void _set(Iterable<ShrinkFile> l, bool on) => setState(() {
    for (final f in l) {
      if (_can(f)) _own[f.att.id] = on;
    }
  });

  void _sizes({int? video, int? photo}) {
    setState(() {
      _side = video ?? _side;
      _photo = photo ?? _photo;
      _own.clear();
      if (_known) _count();
    });
    if (_known) unawaited(_try());
  }

  @override
  Widget build(BuildContext context) {
    final on = _known
        ? [
            for (final f in _files)
              if (_on(f)) f,
          ]
        : <ShrinkFile>[];
    final less = on.fold(0, (s, f) => s + _less(f));
    final rows = _known ? _rows() : const <Widget>[];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.tree.length == 1
              ? 'Сжать: ${widget.tree.single.node.displayTitle}'
              : 'Сжать выбранное: ${widget.tree.length}',
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              key: const Key('fshrinkList'),
              itemCount: rows.length + 1,
              itemBuilder: (_, i) => i == 0 ? _head(on, less) : rows[i - 1],
            ),
          ),
          _foot(on, less),
        ],
      ),
    );
  }

  Widget _choice(
    String key,
    String title,
    int now,
    List<(int, String)> l,
    ValueChanged<int> set,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 0, 0),
    child: Row(
      children: [
        SizedBox(width: 56, child: Text(title)),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (v, t) in l)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: Key('${key}_$v'),
                      label: Text(t),
                      selected: v == now,
                      onSelected: (_) => set(v),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _head(List<ShrinkFile> on, int less) {
    final videos = _files.where((f) => f.video).length;
    final photos = _files.length - videos;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_known) ...[
                Text('Смотрю, что внутри: $_seen из ${_files.length}'),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: _seen / _files.length),
              ] else ...[
                Text(
                  less == 0
                      ? 'Сейчас ${formatSize(_bytes)}'
                      : '${formatSize(_bytes)} → ≈ '
                            '${formatSize(_bytes - less)}',
                  key: const Key('fshrinkTotal'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _trying
                      ? 'Уточняю на нескольких фото…'
                      : less == 0
                      ? 'Выигрыш небольшой, сжимать не советую'
                      : 'Освободится ≈ ${formatSize(less)}. Точно станет '
                            'видно, когда сожмётся',
                  style: TextStyle(
                    color: less == 0 ? NColors.textDim : context.accent,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                [
                  if (photos > 0) 'фото: $photos',
                  if (videos > 0) 'видео: $videos',
                  if (widget.locked > 0)
                    'папок с паролем: ${widget.locked}, внутрь не смотрел',
                ].join(' · '),
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            ],
          ),
        ),
        if (photos > 0)
          _choice('fshrinkPhoto', 'Фото', _photo, const [
            (2048, 'до 2048 точек'),
            (3000, 'до 3000, почти как было'),
            (0, 'не трогать'),
          ], (v) => _sizes(photo: v)),
        if (videos > 0)
          _choice('fshrinkVideo', 'Видео', _side, const [
            (1080, 'до 1080p'),
            (720, 'до 720p'),
            (0, 'не трогать'),
          ], (v) => _sizes(video: v)),
        SwitchListTile(
          key: const Key('fshrinkTrash'),
          value: _trash,
          onChanged: (x) => setState(() => _trash = x),
          title: const Text('Прежние — в корзину файлов'),
          subtitle: Text(
            _trash
                ? 'место освободится, когда корзина очистится'
                : 'сейчас они удаляются сразу после проверки новых: '
                      'прежнее качество не вернуть',
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }

  int _gain(ShrinkBranch b) =>
      b.files.fold(0, (s, f) => _good.contains(f.att.id) ? s + _less(f) : s);

  List<Widget> _rows() {
    final gain = {for (final b in _top) b: _gain(b)};
    final l = [..._top]
      ..sort((a, b) {
        final d = gain[b]!.compareTo(gain[a]!);
        return d != 0 ? d : b.bytes.compareTo(a.bytes);
      });
    final good = [
      for (final b in l)
        if (gain[b]! > 0) b,
    ];
    final rest = [
      for (final b in l)
        if (gain[b] == 0) b,
    ];
    final out = <Widget>[];
    void put(ShrinkBranch b, int deep) {
      out.add(_branch(b, deep));
      if (!_open.contains(_key(b))) return;
      final inside = [...b.inside]
        ..sort((x, y) {
          final d = _gain(y).compareTo(_gain(x));
          return d != 0 ? d : y.bytes.compareTo(x.bytes);
        });
      for (final x in inside) {
        put(x, deep + 1);
      }
      final own = [...b.own]
        ..sort((x, y) {
          final d = _less(y).compareTo(_less(x));
          return d != 0 ? d : y.att.size.compareTo(x.att.size);
        });
      for (final f in own) {
        out.add(_file(f, deep + 1));
      }
    }

    for (final b in good) {
      put(b, 0);
    }
    if (rest.isNotEmpty) {
      out.add(
        ListTile(
          key: const Key('fshrinkRest'),
          leading: Icon(_least ? Icons.expand_less : Icons.expand_more),
          title: Text(
            'Почти не уменьшатся: ${rest.length}',
            style: TextStyle(color: NColors.textDim),
          ),
          subtitle: Text(
            'не советую · ${formatSize(rest.fold(0, (s, b) => s + b.bytes))}',
          ),
          onTap: () => setState(() => _least = !_least),
        ),
      );
      if (_least) {
        for (final b in rest) {
          put(b, 0);
        }
      }
    }
    return out;
  }

  /// The files lying in the chosen folder itself have a row of their own.
  String _key(ShrinkBranch b) =>
      widget.tree.length == 1 && b.node.id == widget.tree.single.node.id
      ? 'own_${b.node.id}'
      : b.node.id;

  String _was(int bytes, int less) => less <= 0
      ? '${formatSize(bytes)} · почти не уменьшится'
      : '${formatSize(bytes)} → ≈ ${formatSize(bytes - less)} · '
            '−${formatSize(less)}';

  Widget _branch(ShrinkBranch b, int deep) {
    final able = b.files.where(_can).toList();
    final on = able.where(_on).toList();
    // What is ticked; with nothing ticked — what it could give.
    final less = (on.isEmpty ? able : on).fold(0, (s, f) => s + _less(f));
    final open = _open.contains(_key(b));
    return ListTile(
      key: Key('fshrink_${_key(b)}'),
      contentPadding: EdgeInsets.only(left: 4.0 + deep * 16, right: 12),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Checkbox(
            tristate: true,
            value: on.isEmpty
                ? false
                : on.length == able.length
                ? true
                : null,
            onChanged: able.isEmpty ? null : (_) => _set(able, on.isEmpty),
          ),
          Icon(
            b.node.isFolder
                ? Icons.folder_outlined
                : Icons.description_outlined,
            color: NColors.textDim,
          ),
        ],
      ),
      title: Text(
        _key(b) == b.node.id
            ? b.node.displayTitle
            : b.node.isFolder
            ? 'Прямо в папке'
            : b.node.displayTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${_was(b.bytes, less)}'
        '${on.isNotEmpty && on.length < b.files.length ? '\n'
                  'отмечено ${on.length} из ${b.files.length}' : ''}',
      ),
      trailing: Icon(open ? Icons.expand_less : Icons.expand_more),
      onTap: () =>
          setState(() => open ? _open.remove(_key(b)) : _open.add(_key(b))),
    );
  }

  String _about(ShrinkFile f) {
    final a = f.att;
    if (_blind(f)) {
      return '${formatSize(a.size)} · выигрыш станет виден только при сжатии';
    }
    final (w, h) = f.video
        ? (_videos[a.id]?.width ?? 0, _videos[a.id]?.height ?? 0)
        : (_photos[a.id]!.width, _photos[a.id]!.height);
    if (!f.video && _photos[a.id]!.special) {
      return '${formatSize(a.size)} · особое фото, не трогаю';
    }
    return '${_was(a.size, _less(f))}${w > 0 ? '\n$w × $h' : ''}';
  }

  Widget _file(ShrinkFile f, int deep) {
    final a = f.att;
    final can = _can(f);
    return ListTile(
      key: Key('fshrinkFile_${a.id}'),
      enabled: can,
      contentPadding: EdgeInsets.only(left: 4.0 + deep * 16, right: 4),
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Checkbox(
            value: _on(f),
            onChanged: can ? (x) => _set([f], x ?? false) : null,
          ),
          SizedBox(
            width: 48,
            height: 48,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: f.video
                  ? VideoStill(attachment: a)
                  : EncryptedImage(
                      attachmentId: a.id,
                      fit: BoxFit.cover,
                      cacheWidth: 150,
                    ),
            ),
          ),
        ],
      ),
      title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(_about(f)),
      trailing: !_made.containsKey(a.id)
          ? null
          : IconButton(
              key: Key('fshrinkTry_${a.id}'),
              tooltip: 'Было и стало',
              icon: const Icon(Icons.compare),
              onPressed: () => unawaited(_see(f)),
            ),
      onTap: can ? () => _set([f], !_on(f)) : null,
    );
  }

  Future<void> _see(ShrinkFile f) async {
    final a = f.att;
    if (f.video) {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => ShrinkTryScreen(a, _side)),
      );
      return;
    }
    File? small;
    try {
      small = await smallerPhoto(_vault, _services, a, _photo);
      if (!mounted) return;
      if (small == null) {
        Toasts.instance.show('Это фото легче не станет');
        return;
      }
      final made = small;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => ComparePicturesScreen(
            title: 'Было и стало',
            names: const ('Прежнее', 'Новое'),
            pairs: [
              (
                PageSource(a.name, () => _vault.readAttachment(a.id)),
                PageSource.file(made),
              ),
            ],
          ),
        ),
      );
    } catch (_) {
      Toasts.instance.show('Сравнить не вышло');
    } finally {
      if (small != null) await _services.discardPicked(small);
    }
  }

  Widget _foot(List<ShrinkFile> on, int less) {
    final big = on.fold(0, (m, f) => math.max(m, f.att.size));
    final tight = _free != null && big > 0 && _free! < big + (100 << 20);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tight
                  ? 'Самому большому файлу не хватит места для работы, он '
                        'останется прежним: свободно ${formatSize(_free!)}'
                  : 'Комиксы, звук и другие файлы не трогаются. Работа идёт '
                        'в фоне${on.any((f) => f.video) ? ', длинные видео '
                                  'лучше на зарядке' : ''}',
              style: TextStyle(
                fontSize: 13,
                color: tight ? NColors.danger : NColors.textDim,
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('fshrinkGo'),
              onPressed: on.isEmpty || _trying ? null : () => _go(on),
              child: Text(
                !_known
                    ? 'Смотрю…'
                    : on.isEmpty
                    ? 'Ничего не отмечено'
                    : 'Сжать ${on.length} · −${formatSize(less)}',
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _go(List<ShrinkFile> on) {
    if (VideoShrinker.instance.running) return;
    // Small ones first: each leaves more room for the next.
    final list = [for (final f in on) f.att]
      ..sort((a, b) => a.size.compareTo(b.size));
    unawaited(
      VideoShrinker.instance.start(
        _vault,
        _services,
        list,
        side: _side,
        photoSide: _photo,
        trash: _trash,
      ),
    );
    Navigator.pop(context);
    Toasts.instance.show('Сжимаю в фоне: можно пользоваться приложением');
  }
}
