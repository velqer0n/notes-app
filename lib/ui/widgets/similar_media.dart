import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'gallery_home.dart';
import 'media_grid.dart';
import 'quiet_builder.dart';

/// A 64-bit fingerprint of a picture: shrunk to 9×8 grey, each bit says
/// whether a point is brighter than the one to its right. The same frame
/// saved twice, resized or compressed again, gives (nearly) the same bits.
Future<int?> pictureHash(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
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

  final h = [for (final it in pics) hashes[it.$2.id]!];
  for (var i = 0; i < pics.length; i++) {
    for (var j = i + 1; j < pics.length; j++) {
      if (looksSame(h[i], h[j], maxDiff: maxDiff)) parent[root(j)] = root(i);
    }
  }
  final groups = <int, List<MediaItem>>{};
  for (var i = 0; i < pics.length; i++) {
    (groups[root(i)] ??= []).add(pics[i]);
  }
  final bySize = <String, List<MediaItem>>{};
  for (final it in items) {
    if (it.$2.kind == AttachmentKind.image || it.$2.size <= 0) continue;
    (bySize['${it.$2.kind.name}:${it.$2.size}'] ??= []).add(it);
  }
  return [
    for (final g in [...groups.values, ...bySize.values])
      if (g.length > 1) g,
  ]..sort((a, b) => b.length.compareTo(a.length));
}

/// «Похожие»: the same frame twice, a video saved again. Keep the best of
/// each group, pick the rest and put them in the trash.
class SimilarScreen extends StatefulWidget {
  const SimilarScreen({super.key});

  @override
  State<SimilarScreen> createState() => _SimilarScreenState();
}

class _SimilarScreenState extends State<SimilarScreen> {
  final _sel = MediaSelection();
  int _done = 0, _todo = 0;
  bool _working = false;
  late Vault _vault;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vault = context.vault;
    if (!_working && _todo == 0) unawaited(_fingerprints());
  }

  @override
  void dispose() {
    _working = false;
    _sel.dispose();
    super.dispose();
  }

  /// Makes the missing fingerprints, saving now and then.
  Future<void> _fingerprints() async {
    final v = _vault;
    final missing = [
      for (final it in allMedia(v))
        if (it.$2.kind == AttachmentKind.image &&
            !v.media.hashes.containsKey(it.$2.id))
          it.$2.id,
    ];
    if (missing.isEmpty) return;
    setState(() {
      _working = true;
      _todo = missing.length;
    });
    for (final id in missing) {
      if (!_working || !mounted) break;
      final h = await pictureHash(await v.readAttachment(id));
      // 0 marks a picture that could not be read: not asked again.
      v.media.hashes[id] = h ?? 0;
      _done++;
      if (_done % 50 == 0) {
        await v.saveMedia();
      } else if (mounted) {
        setState(() {});
      }
    }
    await v.saveMedia();
    if (mounted) setState(() => _working = false);
  }

  @override
  Widget build(BuildContext context) {
    return QuietBuilder(
      listenable: Listenable.merge([context.vault, _sel]),
      builder: (context, _) {
        final v = context.vault;
        final hashes = {
          for (final e in v.media.hashes.entries)
            if (e.value != 0) e.key: e.value,
        };
        final groups = _working
            ? const <List<MediaItem>>[]
            : similarGroups(eachOnce(allMedia(v)), hashes);
        final items = [for (final g in groups) ...g];
        final group = {
          for (final (i, g) in groups.indexed)
            for (final it in g) it.$2.id: 'Группа ${i + 1}',
        };
        return PopScope(
          canPop: !_sel.active,
          onPopInvokedWithResult: (did, _) {
            if (!did) _sel.clear();
          },
          child: Scaffold(
            appBar: _sel.active
                ? mediaSelectionBar(context, _sel, items)
                : AppBar(title: const Text('Похожие')),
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
                : MediaGrid(
                    key: const Key('similarGrid'),
                    items: items,
                    selection: _sel,
                    groupOf: (it) => group[it.$2.id],
                    header: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                        child: Text(
                          'Одинаковые кадры (даже пересжатые) и видео одного '
                          'размера. Оставьте лучший в группе, остальные '
                          'выберите и «⋮ › В корзину».',
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                    empty: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        'Похожих нет',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
