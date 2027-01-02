/// Drawings one after another like the pages of a comic: sideways — the next
/// drawing, up and down — its variants.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../media_add.dart' show editCaption;
import '../theme.dart';
import '../widgets/attachments_view.dart';
import '../widgets/media_grid.dart' show openMediaItem;
import '../app_scope.dart';
import '../widgets/toasts.dart';
import 'changes_screen.dart';
import 'frames.dart';
import '../widgets/media_facts.dart';

Future<void> openFrames(
  BuildContext context,
  List<FrameTile> tiles,
  FrameTile at,
) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => FrameViewer(tiles: tiles, initial: tiles.indexOf(at)),
  ),
);

class FrameViewer extends StatefulWidget {
  final List<FrameTile> tiles;
  final int initial;
  const FrameViewer({super.key, required this.tiles, required this.initial});

  @override
  State<FrameViewer> createState() => _FrameViewerState();
}

class _FrameViewerState extends State<FrameViewer> {
  late int _at = widget.initial;
  late final _page = PageController(initialPage: _at);
  final _ups = <int, PageController>{};
  final _thumbs = ScrollController();

  /// The variant each drawing was left at.
  final _variant = <int, int>{};
  bool _zoomed = false;
  bool _ui = true;
  bool _gone = false;

  FrameTile get _tile => widget.tiles[_at];
  int get _now => _variant[_at] ?? 0;

  PageController _up(int i) =>
      _ups[i] ??= PageController(initialPage: _variant[i] ?? 0);

  @override
  void dispose() {
    _gone = true;
    _page.dispose();
    _thumbs.dispose();
    for (final c in _ups.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _center() {
    if (_gone || !_thumbs.hasClients) return;
    final w = MediaQuery.sizeOf(context).width;
    unawaited(
      _thumbs.animateTo(
        (_now * 62.0 - (w - 56) / 2).clamp(
          0.0,
          _thumbs.position.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      ),
    );
  }

  Widget _photo(int i, int k) {
    final a = widget.tiles[i].items[k].$2;
    return ZoomablePhoto(
      key: ValueKey(a.id),
      attachmentId: a.id,
      onZoom: (z) {
        if (i != _at || z == _zoomed) return;
        setState(() => _zoomed = z);
        if (!z) return;
        keepPage(_page, _at);
        keepPage(_up(i), _now);
      },
      onTap: () => setState(() => _ui = !_ui),
      onClose: () => Navigator.maybePop(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = _tile, items = t.items;
    final a = items[_now].$2;
    final still = _zoomed ? const NeverScrollableScrollPhysics() : null;
    final scene = t.scene == null ? null : context.vault.media.scenes[t.scene];
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: PinchArea(
              child: PageView.builder(
                key: const Key('framePages'),
                controller: _page,
                physics: still,
                itemCount: widget.tiles.length,
                onPageChanged: (i) => setState(() {
                  _at = i;
                  _zoomed = false;
                }),
                itemBuilder: (_, i) => widget.tiles[i].items.length == 1
                    ? _photo(i, 0)
                    : PageView.builder(
                        key: Key('frameVariants_$i'),
                        controller: _up(i),
                        scrollDirection: Axis.vertical,
                        physics: still,
                        itemCount: widget.tiles[i].items.length,
                        onPageChanged: (k) {
                          setState(() {
                            _variant[i] = k;
                            _zoomed = false;
                          });
                          _center();
                        },
                        itemBuilder: (_, k) => _photo(i, k),
                      ),
              ),
            ),
          ),
          if (_ui)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AppBar(
                backgroundColor: Colors.black54,
                titleSpacing: 0,
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      child: Text(
                        'Кадр ${_at + 1} из ${widget.tiles.length}',
                        key: const Key('frameTitle'),
                        style: const TextStyle(fontSize: 17),
                      ),
                    ),
                    Text(
                      [
                        ?scene,
                        if (items.length > 1)
                          'вариация ${_now + 1} из ${items.length}',
                      ].join(' · '),
                      key: const Key('frameVariant'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: NColors.textDim),
                    ),
                  ],
                ),
                actions: [
                  FavoriteButton(attachment: a),
                  PopupMenuButton<String>(
                    key: const Key('frameMore'),
                    onSelected: (v) async {
                      final vault = context.vault;
                      if (v == 'first' || v == 'part') {
                        v == 'first'
                            ? vault.media.firstOfFrame(a.id)
                            : vault.media.partFrame([a.id]);
                        await vault.saveMedia();
                        Toasts.instance.show(
                          v == 'first'
                              ? 'Теперь эта вариация первая'
                              : 'Теперь это отдельный кадр',
                        );
                        if (context.mounted) Navigator.pop(context);
                      } else if (v == 'caption') {
                        await editCaption(context, a);
                        if (mounted) setState(() {});
                      } else if (v == 'info') {
                        await showMediaFacts(context, [items[_now]]);
                      } else {
                        openMediaItem(context, items, items[_now]);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        key: const Key('frameCaption'),
                        value: 'caption',
                        child: Text(
                          a.caption.isEmpty
                              ? 'Подписать, что здесь'
                              : 'Изменить подпись',
                        ),
                      ),
                      const PopupMenuItem(
                        key: Key('frameInfo'),
                        value: 'info',
                        child: Text('Сведения'),
                      ),
                      if (items.length > 1) ...[
                        if (_now > 0)
                          const PopupMenuItem(
                            key: Key('frameFirst'),
                            value: 'first',
                            child: Text('Сделать первой'),
                          ),
                        const PopupMenuItem(
                          key: Key('framePart'),
                          value: 'part',
                          child: Text('Это другой кадр: отделить'),
                        ),
                      ],
                      const PopupMenuItem(
                        key: Key('frameUsual'),
                        value: 'usual',
                        child: Text('Открыть в обычном просмотре'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (_ui && (items.length > 1 || a.caption.isNotEmpty))
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ColoredBox(
                color: Colors.black54,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (a.caption.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: Text(
                            a.caption,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      if (items.length > 1) ...[
                        TextButton.icon(
                          key: const Key('frameChanges'),
                          icon: const Icon(Icons.difference_outlined),
                          label: const Text('Что изменилось'),
                          onPressed: () =>
                              unawaited(openChanges(context, items, _now)),
                        ),
                        SizedBox(
                          height: 72,
                          child: ListView.separated(
                            key: const Key('frameThumbs'),
                            controller: _thumbs,
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                            itemCount: items.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 6),
                            itemBuilder: (_, k) => GestureDetector(
                              key: Key('frameThumb_$k'),
                              onTap: () => _up(_at).jumpToPage(k),
                              child: Container(
                                width: 56,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    width: 2,
                                    color: k == _now
                                        ? context.accent
                                        : Colors.transparent,
                                  ),
                                ),
                                child: EncryptedImage(
                                  attachmentId: items[k].$2.id,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
