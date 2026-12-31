import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';
import '../compare/compare_screen.dart' show compareMedia;
import '../../data/variants.dart' show FrameLook, longSide, samePicture;
import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/selection_info.dart' show selectionContents;
import '../theme.dart';
import '../dialogs/dialogs.dart';
import 'attachments_view.dart' show EncryptedImage, formatSize;
import 'gallery_home.dart' show eachOnce;
import 'media_grid.dart';
import 'note_media.dart' show iconOf, openAnyMedia;
import 'quiet_builder.dart';
import 'video_view.dart' show VideoStill;

/// A 64-bit fingerprint of a picture: shrunk to 9×8 grey, each bit says
/// whether a point is brighter than the one to its right. The same frame
/// saved twice, resized or compressed again, gives (nearly) the same bits.
Future<int?> pictureHash(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      await drawable(bytes),
      targetWidth: 9,
      targetHeight: 8,
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData();
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    int grey(int x, int y) {
      final i = (y * 9 + x) * 4;
      return data.getUint8(i) * 3 +
          data.getUint8(i + 1) * 6 +
          data.getUint8(i + 2);
    }

    var h = 0;
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        h = (h << 1) | (grey(x, y) > grey(x + 1, y) ? 1 : 0);
      }
    }
    return h;
  } catch (_) {
    return null;
  }
}

/// A closer look at a picture, 96 fields along the longer side: what the
/// print of 64 bits is too coarse for — other eyes, a thing in the hand.
class CloseLook {
  final int across, down;
  final Uint8List colours;
  const CloseLook(this.across, this.down, this.colours, {this.closer});

  static const _fields = 96, _points = 4;

  /// Twice as fine, when the picture is big enough for it.
  final CloseLook? closer;

  static Future<CloseLook?> of(Uint8List bytes) async {
    final finer = (await FrameLook.of(bytes))?.finer ?? 1;
    final fine = await longSide(bytes) >= 2 * _fields * finer * 3.3;
    return _of(
      bytes,
      _fields * finer,
      closer: fine ? await _of(bytes, 2 * _fields * finer) : null,
    );
  }

  static Future<CloseLook?> _of(
    Uint8List bytes,
    num fields, {
    CloseLook? closer,
  }) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(
        await drawable(bytes),
      );
      final about = await ui.ImageDescriptor.encoded(buffer);
      final k = fields / math.max(about.width, about.height);
      final across = math.max(1, (about.width * k).round());
      final down = math.max(1, (about.height * k).round());
      final w = across * _points, h = down * _points;
      final codec = await about.instantiateCodec(
        targetWidth: w,
        targetHeight: h,
      );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData();
      frame.image.dispose();
      codec.dispose();
      about.dispose();
      buffer.dispose();
      if (data == null) return null;
      final sums = Int32List(across * down * 3);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final f = (y ~/ _points * across + x ~/ _points) * 3;
          for (var c = 0; c < 3; c++) {
            sums[f + c] += data.getUint8((y * w + x) * 4 + c);
          }
        }
      }
      return CloseLook(
        across,
        down,
        Uint8List.fromList([for (final x in sums) x ~/ (_points * _points)]),
        closer: closer,
      );
    } catch (_) {
      return null;
    }
  }

  /// Saved smaller or packed harder, a picture strays by some 30 in its
  /// worst field (40 looked at closer); a changed detail by 75 and more.
  static const _far = 45, _farCloser = 60;

  bool sameAs(CloseLook o) {
    final a = closer, b = o.closer;
    return _same(o, _far) && (a == null || b == null || a._same(b, _farCloser));
  }

  bool _same(CloseLook o, int far) {
    // Rounding of the size may cost one field.
    if ((across - o.across).abs() > 1 || (down - o.down).abs() > 1) {
      return false;
    }
    final w = math.min(across, o.across), h = math.min(down, o.down);
    final tint = List.filled(3, 0.0);
    int d(int x, int y, int c) =>
        colours[(y * across + x) * 3 + c] -
        o.colours[(y * o.across + x) * 3 + c];
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        for (var c = 0; c < 3; c++) {
          tint[c] += d(x, y, c) / (w * h);
        }
      }
    }
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        for (var c = 0; c < 3; c++) {
          final v = d(x, y, c);
          if (math.min(v.abs(), (v - tint[c]).abs()) > far) return false;
        }
      }
    }
    return true;
  }
}

/// [g] parted into real copies: variants of one drawing share a print but
/// are not copies. A picture that could not be looked at stays alone.
List<List<MediaItem>> onlyCopies(
  List<MediaItem> g,
  Map<String, CloseLook?> looks,
) {
  final out = <List<MediaItem>>[];
  for (final it in g) {
    final l = looks[it.$2.id];
    final home = l == null
        ? null
        : out.where((o) {
            return o.every((x) => looks[x.$2.id]?.sameAs(l) ?? false);
          }).firstOrNull;
    home == null ? out.add([it]) : home.add(it);
  }
  return [
    for (final o in out)
      if (o.length > 1) o,
  ];
}

int _bits(int x) {
  var n = 0;
  while (x != 0) {
    x &= x - 1;
    n++;
  }
  return n;
}

/// Two fingerprints a few bits apart: the same picture, resized or saved
/// again.
bool looksSame(int a, int b, {int maxDiff = 5}) => _bits(a ^ b) <= maxDiff;

/// Groups of pictures that look the same (fingerprints a few bits apart)
/// and of videos and sounds of the same size, biggest group first.
List<List<MediaItem>> similarGroups(
  List<MediaItem> items,
  Map<String, int> hashes, {
  int maxDiff = 5,
}) {
  final pics = [
    for (final it in items)
      if (it.$2.kind == AttachmentKind.image && hashes[it.$2.id] != null) it,
  ];
  // Joined groups: each picture points at the first of its group.
  final parent = List<int>.generate(pics.length, (i) => i);
  int root(int i) {
    while (parent[i] != i) {
      i = parent[i] = parent[parent[i]];
    }
    return i;
  }

  // Ten thousand pictures make fifty million pairs. Those of one print go
  // together at once; of the others only pairs that can be alike are looked
  // at: prints [maxDiff] bits apart have one of maxDiff + 1 pieces in common.
  final first = <int, int>{};
  for (final (i, it) in pics.indexed) {
    final h = hashes[it.$2.id]!;
    final f = first[h];
    f == null ? first[h] = i : parent[root(i)] = root(f);
  }
  final prints = first.entries.toList();
  final parts = maxDiff + 1;
  for (var k = 0; k < parts; k++) {
    final from = 64 * k ~/ parts, wide = 64 * (k + 1) ~/ parts - from;
    final mask = wide >= 64 ? -1 : (1 << wide) - 1;
    final near = <int, List<MapEntry<int, int>>>{};
    for (final e in prints) {
      final l = near[(e.key >>> from) & mask] ??= [];
      for (final o in l) {
        if (looksSame(o.key, e.key, maxDiff: maxDiff)) {
          parent[root(e.value)] = root(o.value);
        }
      }
      l.add(e);
    }
  }
  final groups = <int, List<MediaItem>>{};
  for (var i = 0; i < pics.length; i++) {
    (groups[root(i)] ??= []).add(pics[i]);
  }
  final bySize = <String, List<MediaItem>>{};
  for (final it in items) {
    // A picture with no print (one colour, unreadable) goes by its size too.
    if (it.$2.size <= 0 ||
        it.$2.kind == AttachmentKind.image && hashes[it.$2.id] != null) {
      continue;
    }
    (bySize['${it.$2.kind.name}:${it.$2.size}'] ??= []).add(it);
  }
  return [
    for (final g in [...groups.values, ...bySize.values])
      if (g.length > 1) g,
  ]..sort((a, b) => b.length.compareTo(a.length));
}

/// Every file of the notebook that can be looked at now, each once; [only]:
/// of these notes and of what lies in these folders.
List<MediaItem> allFiles(Vault v, {List<String>? only}) {
  final off = {...v.hiddenMedia, ...v.media.hidden};
  return eachOnce([
    for (final n in only == null ? v.all : selectionContents(v, only))
      if (!n.isFolder && !v.isHidden(n) && !v.isClosed(n))
        for (final a in n.attachments)
          if (a.hasBlob && !off.contains(a.id)) (n, a),
  ]);
}

/// «Найти одинаковые» of the notes and folders [ids].
Future<void> openSimilar(BuildContext context, List<String> ids) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => SimilarScreen(only: ids)),
    );

String _groupKey(List<MediaItem> g) =>
    ([for (final it in g) it.$2.id]..sort()).join(' ');

/// «Одинаковые файлы»: the same frame twice, a video or a comic saved again.
/// One of each group is kept, and stands wherever the others stood.
class SimilarScreen extends StatefulWidget {
  /// Notes and folders to look in; null = everywhere.
  final List<String>? only;

  /// Of those only these files: an album, called [title].
  final Set<String>? files;
  final String title;
  const SimilarScreen({super.key, this.only, this.files, this.title = ''});

  @override
  State<SimilarScreen> createState() => _SimilarScreenState();
}

class _SimilarScreenState extends State<SimilarScreen> {
  int _done = 0, _todo = 0;
  bool _working = false;
  bool _asked = false;

  /// Copies of the chosen files are looked for in the other notes too.
  bool _wide = false;
  late Vault _vault;

  /// What is kept of a group, when not the biggest.
  final _best = <String, String>{};

  /// Closer looks at pictures whose prints agree.
  final _looks = <String, CloseLook?>{};

  /// Groups being put in order.
  final _busy = <String>{};
  int _freed = 0, _trashed = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vault = context.vault;
    if (_asked) return;
    _asked = true;
    unawaited(_fingerprints());
  }

  @override
  void dispose() {
    _working = false;
    super.dispose();
  }

  /// Makes the missing fingerprints, saving now and then.
  Future<void> _fingerprints() async {
    final v = _vault;
    final missing = [
      for (final it in _files())
        if (it.$2.kind == AttachmentKind.image &&
            !v.media.hashes.containsKey(it.$2.id))
          it.$2.id,
    ];
    setState(() {
      _working = true;
      _done = 0;
      _todo = missing.length;
    });
    for (final id in missing) {
      if (!_working || !mounted) break;
      int? h;
      try {
        h = await pictureHash(await v.readAttachment(id));
      } catch (_) {}
      // 0 marks a picture that could not be read: not asked again.
      v.media.hashes[id] = h ?? 0;
      _done++;
      if (_done % 50 == 0) {
        await v.saveMedia();
      } else if (mounted) {
        setState(() {});
      }
    }
    if (missing.isNotEmpty) await v.saveMedia();
    // Pictures whose prints agree are looked at closer.
    final close = [
      for (final g in _alike())
        for (final it in g)
          if (_byPrint(it) && !_looks.containsKey(it.$2.id)) it.$2.id,
    ];
    if (mounted) {
      setState(() {
        _done = 0;
        _todo = close.length;
      });
    }
    for (final id in close) {
      if (!_working || !mounted) break;
      CloseLook? l;
      try {
        l = await CloseLook.of(await v.readAttachment(id));
      } catch (_) {}
      _looks[id] = l;
      if (mounted) setState(() => _done++);
    }
    // What still seems a copy is laid one over the other: a dress of a
    // slightly other shade must not go for a copy.
    final last = [
      for (final a in _alike())
        if (_byPrint(a.first))
          for (final g in onlyCopies(a, _looks))
            if (g.any((it) => !_copyOf.containsKey(it.$2.id))) g,
    ];
    if (mounted) {
      setState(() {
        _done = 0;
        _todo = last.length;
      });
    }
    for (final g in last) {
      if (!_working || !mounted) break;
      await _prove(g);
      if (mounted) setState(() => _done++);
    }
    if (mounted) setState(() => _working = false);
  }

  /// The picture each is a copy of, itself for the first one.
  final _copyOf = <String, String>{};

  Future<void> _prove(List<MediaItem> g) async {
    final firsts = <String, Uint8List>{};
    for (final it in g) {
      final id = it.$2.id;
      if (!_working || !mounted) return;
      final had = _copyOf[id];
      if (had != null && firsts.containsKey(had)) continue;
      Uint8List bytes;
      try {
        bytes = await _vault.readAttachment(id);
      } catch (_) {
        continue;
      }
      var home = had;
      if (home == null) {
        for (final e in firsts.entries) {
          if (await samePicture(e.value, bytes)) {
            home = e.key;
            break;
          }
        }
      }
      _copyOf[id] = home ?? id;
      firsts.putIfAbsent(home ?? id, () => bytes);
    }
  }

  List<List<MediaItem>> _proved(List<MediaItem> g) {
    final by = <String, List<MediaItem>>{};
    for (final it in g) {
      final of = _copyOf[it.$2.id];
      if (of != null) (by[of] ??= []).add(it);
    }
    return [
      for (final l in by.values)
        if (l.length > 1) l,
    ];
  }

  List<MediaItem> _files() => _wide ? allFiles(_vault) : _here();

  List<MediaItem> _here() => [
    for (final it in allFiles(_vault, only: widget.only))
      if (widget.files?.contains(it.$2.id) ?? true) it,
  ];

  bool _byPrint(MediaItem it) =>
      it.$2.kind == AttachmentKind.image &&
      (_vault.media.hashes[it.$2.id] ?? 0) != 0;

  List<List<MediaItem>> _alike() => similarGroups(_files(), {
    for (final e in _vault.media.hashes.entries)
      if (e.value != 0) e.key: e.value,
  });

  List<List<MediaItem>> _groups() {
    final v = _vault;
    final fine = v.log.fine['same'] ?? const {};
    final here = _wide ? {for (final it in _here()) it.$2.id} : null;
    return [
      for (final a in _alike())
        for (final g
            in _byPrint(a.first) ? onlyCopies(a, _looks).expand(_proved) : [a])
          if (!fine.containsKey(_groupKey(g)) &&
              (here == null || g.any((it) => here.contains(it.$2.id))))
            g,
    ];
  }

  void _look(bool wide) {
    if (wide == _wide || _working || _busy.isNotEmpty) return;
    setState(() => _wide = wide);
    unawaited(_fingerprints());
  }

  /// Where it is being looked, for the head of the list.
  String get _where {
    final ids = widget.only!;
    if (widget.title.isNotEmpty) return '«${widget.title}»';
    return ids.length == 1
        ? '«${_vault.get(ids.single)?.displayTitle ?? ''}»'
        : 'Выбранное: ${ids.length}';
  }

  MediaItem _bestOf(List<MediaItem> g) {
    final id = _best[_groupKey(g)];
    return g.where((it) => it.$2.id == id).firstOrNull ??
        g.reduce((a, b) => b.$2.size > a.$2.size ? b : a);
  }

  int _spare(List<MediaItem> g) {
    final best = _bestOf(g).$2.id;
    return g.fold(0, (a, it) => it.$2.id == best ? a : a + it.$2.size);
  }

  /// Returns how many turned out to be other files.
  Future<int> _keep(List<MediaItem> g) async {
    final v = _vault;
    final services = context.services;
    final best = _bestOf(g);
    final key = _groupKey(g);
    setState(() => _busy.add(key));
    final other = <MediaItem>[];
    File? plain;
    try {
      final dir = await services.tempDir();
      plain = await v.exportAttachment(
        best.$2.id,
        File('${dir.path}/same_${newId()}'),
      );
      for (final it in g) {
        final lost = it.$2;
        if (lost.id == best.$2.id) continue;
        final same = await v.sameContent(plain, lost.id);
        // Files of one size are not yet the same file.
        if (!same &&
            (lost.kind != AttachmentKind.image ||
                (v.media.hashes[lost.id] ?? 0) == 0)) {
          other.add(it);
          continue;
        }
        await v.putBestInstead(lost, best, exact: same);
        same ? _freed += lost.size : _trashed += lost.size;
      }
      if (other.isNotEmpty) await _apart([best, ...other]);
    } finally {
      if (plain != null && await plain.exists()) await plain.delete();
      if (mounted) setState(() => _busy.remove(key));
    }
    return other.length;
  }

  Future<void> _apart(List<MediaItem> g) async {
    (_vault.log.fine['same'] ??= {})[_groupKey(g)] = '';
    await _vault.saveLog();
    if (mounted) setState(() {});
  }

  Future<void> _one(List<MediaItem> g) async {
    final other = await _keep(g);
    if (other > 0 && mounted) {
      showSnack(context, 'Размер один, а внутри разное: не тронуто $other');
    }
  }

  Future<void> _all(List<List<MediaItem>> groups) async {
    if (!await confirm(
      context,
      'Оставить по одному в каждой группе?',
      message:
          'Групп: ${groups.length}. Останется отмеченный файл, он же встанет '
          'на место остальных во всех заметках. Точные копии удалятся сразу, '
          'похожие фото лягут в корзину файлов.',
      ok: 'Оставить',
    )) {
      return;
    }
    for (final g in groups) {
      if (!mounted) return;
      await _keep(g);
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietBuilder(
      listenable: context.vault,
      builder: (context, _) {
        final groups = _working ? const <List<MediaItem>>[] : _groups();
        final spare = groups.fold(0, (a, g) => a + _spare(g));
        return Scaffold(
          appBar: AppBar(title: const Text('Одинаковые файлы')),
          body: _working
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LinearProgressIndicator(
                          value: _todo == 0 ? null : _done / _todo,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Сравниваю картинки: $_done из $_todo.\n'
                          'Это один раз, дальше — сразу.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  key: const Key('similarList'),
                  padding: const EdgeInsets.only(bottom: 32),
                  itemCount: groups.length + 1,
                  itemBuilder: (_, i) =>
                      i == 0 ? _head(groups, spare) : _group(groups[i - 1]),
                ),
        );
      },
    );
  }

  Widget _head(List<List<MediaItem>> groups, int spare) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.only != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_where, maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final (wide, name) in const [
                    (false, 'Только здесь'),
                    (true, 'И в других заметках'),
                  ])
                    ChoiceChip(
                      key: Key('sameWide_$wide'),
                      label: Text(name),
                      selected: _wide == wide,
                      onSelected: (_) => _look(wide),
                    ),
                ],
              ),
            ],
          ),
        ),
      ListTile(
        title: Text(
          groups.isEmpty
              ? 'Одинаковых нет'
              : 'Можно освободить ${formatSize(spare)}',
        ),
        subtitle: Text(
          [
            if (_freed > 0) 'Освобождено ${formatSize(_freed)}',
            if (_trashed > 0)
              'в корзине файлов ${formatSize(_trashed)} — освободится, когда '
                  'её очистите',
            if (groups.isNotEmpty)
              'Нажмите на файл, который оставить. Он встанет на место '
                  'остальных, из заметок ничего не пропадёт',
          ].join('. '),
        ),
      ),
      if (groups.length > 1)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const Key('sameAll'),
            onPressed: _busy.isEmpty ? () => unawaited(_all(groups)) : null,
            child: const Text('ОСТАВИТЬ ОТМЕЧЕННЫЕ ВЕЗДЕ'),
          ),
        ),
    ],
  );

  Widget _group(List<MediaItem> g) {
    final key = _groupKey(g);
    final best = _bestOf(g);
    final busy = _busy.contains(key);
    return Card(
      key: Key('same_${best.$2.id}'),
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      color: NColors.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 226,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(8),
              children: [
                for (final it in g) _file(g, it, it.$2.id == best.$2.id),
              ],
            ),
          ),
          if (busy) const LinearProgressIndicator(),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: Key('sameNo_${best.$2.id}'),
                onPressed: busy ? null : () => unawaited(_apart(g)),
                child: Text(
                  'ЭТО РАЗНОЕ',
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
              TextButton(
                key: Key('sameKeep_${best.$2.id}'),
                onPressed: busy ? null : () => unawaited(_one(g)),
                child: Text('ОСТАВИТЬ ЕГО · −${formatSize(_spare(g))}'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _file(List<MediaItem> g, MediaItem it, bool best) {
    final (n, a) = it;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        key: Key('samePick_${a.id}'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _best[_groupKey(g)] = a.id),
        child: SizedBox(
          width: 140,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  Container(
                    width: 140,
                    height: 140,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: NColors.background,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    foregroundDecoration: best
                        ? BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: context.accent, width: 3),
                          )
                        : null,
                    child: a.kind == AttachmentKind.image
                        ? EncryptedImage(
                            attachmentId: a.id,
                            fit: BoxFit.contain,
                            cacheWidth: 400,
                          )
                        : a.kind == AttachmentKind.video
                        ? VideoStill(attachment: a)
                        : Icon(iconOf(a), size: 44, color: NColors.textDim),
                  ),
                  if (best)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Icon(Icons.check_circle, color: context.accent),
                    ),
                  if (!best)
                    Positioned(
                      left: 0,
                      bottom: 0,
                      child: IconButton(
                        key: Key('sameCompare_${a.id}'),
                        tooltip: 'Сравнить с отмеченным',
                        icon: const Icon(
                          Icons.compare,
                          size: 20,
                          shadows: [Shadow(blurRadius: 6)],
                        ),
                        onPressed: () => compareMedia(context, _bestOf(g), it),
                      ),
                    ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: IconButton(
                      tooltip: 'Открыть',
                      icon: const Icon(
                        Icons.open_in_full,
                        size: 18,
                        shadows: [Shadow(blurRadius: 6)],
                      ),
                      onPressed: () => openAnyMedia(context, g, it),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                formatSize(a.size),
                style: TextStyle(color: best ? context.accent : null),
              ),
              Text(
                a.kind == AttachmentKind.image
                    ? n.displayTitle
                    : '${a.name} · ${n.displayTitle}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
