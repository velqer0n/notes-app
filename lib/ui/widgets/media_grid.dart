import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'attachments_view.dart';
import 'note_media.dart' show AttachmentRow, iconOf;
import 'video_view.dart';

/// A photo, video or sound and the note it is in.
typedef MediaItem = (Node, Attachment);

/// Which tiles are picked; shared by a grid and the bar above it.
class MediaSelection extends ChangeNotifier {
  final Set<String> _ids = {};
  bool get active => _ids.isNotEmpty;
  int get length => _ids.length;
  bool has(Attachment a) => _ids.contains(a.id);

  void toggle(Attachment a) {
    if (!_ids.remove(a.id)) _ids.add(a.id);
    notifyListeners();
  }

  void set(Iterable<Attachment> list, bool on) {
    for (final a in list) {
      on ? _ids.add(a.id) : _ids.remove(a.id);
    }
    notifyListeners();
  }

  void clear() {
    if (_ids.isEmpty) return;
    _ids.clear();
    notifyListeners();
  }

  List<MediaItem> of(List<MediaItem> items) => [
    for (final it in items)
      if (_ids.contains(it.$2.id)) it,
  ];

  /// [of] in the order they were picked.
  List<MediaItem> inOrder(List<MediaItem> items) {
    final by = {for (final it in items) it.$2.id: it};
    return [for (final id in _ids) ?by[id]];
  }
}

/// Opens [it] among [items]: photos in the photo viewer, videos in the
/// player, each with the others of its kind to swipe through.
void openMediaItem(BuildContext context, List<MediaItem> items, MediaItem it) {
  final same = [
    for (final x in items)
      if (x.$2.kind == it.$2.kind) x,
  ];
  final i = same.indexOf(it);
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => it.$2.kind == AttachmentKind.video
          ? VideoViewer(
              node: it.$1,
              videos: [for (final x in same) x.$2],
              owners: [for (final x in same) x.$1],
              initial: i,
            )
          : ImageViewer(
              node: it.$1,
              images: [for (final x in same) x.$2],
              owners: [for (final x in same) x.$1],
              initial: i,
            ),
    ),
  );
}

/// «Серия 15 · 07:20» -> «07:20».
String? frameTime(Attachment a) =>
    RegExp(r'^Серия \d+ · (\d+:\d\d)').firstMatch(a.name)?[1];

/// Photos and videos as a grid like a phone's gallery: pinch to show 2–5
/// a row (remembered), long press to pick and slide the finger on to pick
/// more, headings between groups, a handle at the side to scroll fast.
class MediaGrid extends StatefulWidget {
  final List<MediaItem> items;

  /// Heading of an item's group («Серия 8», «Ичиго»); runs of one heading
  /// are put under it. Null: no headings.
  final String? Function(MediaItem it)? groupOf;
  final MediaSelection selection;

  /// Shown above the tiles (chips, a note), scrolling with them.
  final List<Widget> header;

  /// A tap when nothing is picked; opens the viewer by default.
  final void Function(MediaItem it)? onOpen;
  final Widget? empty;

  /// Lines with names instead of tiles.
  final bool list;

  const MediaGrid({
    super.key,
    required this.items,
    required this.selection,
    this.groupOf,
    this.header = const [],
    this.onOpen,
    this.empty,
    this.list = false,
  });

  @override
  State<MediaGrid> createState() => _MediaGridState();
}

class _MediaGridState extends State<MediaGrid> {
  final _scroll = ScrollController();
  final _key = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fill();
  }

  @override
  void didUpdateWidget(MediaGrid old) {
    super.didUpdateWidget(old);
    if (old.items.length != widget.items.length) _fill();
  }

  /// Previews of the videos further down, before they are scrolled to.
  void _fill() => VideoStills.fill(context.vault, context.services, [
    for (final (_, a) in widget.items)
      if (a.kind == AttachmentKind.video) a,
  ], () => mounted);

  /// Fingers on the grid: two of them pinch the number of columns.
  final Map<int, Offset> _fingers = {};
  double? _startSpan;
  int? _startColumns;
  int? _columns;

  /// Picking by sliding: where the slide started and what it set.
  int? _dragFrom;
  bool _dragOn = true;
  Set<String> _before = {};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int get columns => _columns ?? context.vault.settings.galleryColumns;

  double _span() {
    final p = _fingers.values.toList();
    return (p[0] - p[1]).distance;
  }

  void _down(PointerDownEvent e) {
    _fingers[e.pointer] = e.position;
    if (_fingers.length == 2) {
      _startSpan = _span();
      _startColumns = columns;
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    _fingers[e.pointer] = e.position;
    if (_fingers.length != 2 || _startSpan == null || _startSpan! < 1) return;
    // Spread fingers: bigger tiles (fewer a row), pinch: more a row.
    final k = _span() / _startSpan!;
    final steps = (k >= 1 ? (k - 1) / 0.35 : -(1 / k - 1) / 0.35).truncate();
    final c = (_startColumns! - steps).clamp(2, 5);
    if (c != columns) setState(() => _columns = c);
  }

  void _up(PointerEvent e) {
    _fingers.remove(e.pointer);
    if (_fingers.length < 2 && _startSpan != null) {
      _startSpan = null;
      final c = _columns;
      final app = context.app;
      if (c != null && c != app.vault.settings.galleryColumns) {
        app.updateSettings(app.vault.settings.copyWith(galleryColumns: c));
      }
    }
  }

  /// The tile under a point of the screen, from the index each carries.
  int? _indexAt(Offset global) {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final r = BoxHitTestResult();
    box.hitTest(r, position: box.globalToLocal(global));
    for (final e in r.path) {
      final t = e.target;
      if (t is RenderMetaData && t.metaData is int) return t.metaData as int;
    }
    return null;
  }

  void _startPick(int i) {
    final sel = widget.selection;
    _dragFrom = i;
    _dragOn = !sel.has(widget.items[i].$2);
    _before = {
      for (final it in widget.items)
        if (sel.has(it.$2)) it.$2.id,
    };
    sel.set([widget.items[i].$2], _dragOn);
  }

  void _slidePick(Offset global) {
    final from = _dragFrom;
    final to = _indexAt(global);
    if (from == null || to == null) return;
    final lo = from < to ? from : to;
    final hi = from < to ? to : from;
    final sel = widget.selection;
    // Everything between the first tile and the finger takes the first
    // tile's new state; the rest goes back to how it was.
    for (final (i, it) in widget.items.indexed) {
      final inside = i >= lo && i <= hi;
      final want = inside ? _dragOn : _before.contains(it.$2.id);
      if (sel.has(it.$2) != want) sel.set([it.$2], want);
    }
  }

  Widget _tile(int i) {
    final it = widget.items[i];
    final a = it.$2;
    final sel = widget.selection;
    final picked = sel.has(a);
    final fav = context.vault.media.favorites.contains(a.id);
    final small = columns >= 4;
    final at = frameTime(a);
    return MetaData(
      metaData: i,
      behavior: HitTestBehavior.opaque,
      child: GestureDetector(
        key: Key('gridTile_${a.id}'),
        onTap: () {
          if (sel.active) {
            sel.toggle(a);
          } else {
            (widget.onOpen ?? (x) => openMediaItem(context, widget.items, x))(
              it,
            );
          }
        },
        onLongPressStart: (_) => _startPick(i),
        onLongPressMoveUpdate: (d) => _slidePick(d.globalPosition),
        onLongPressEnd: (_) => _dragFrom = null,
        child: widget.list
            ? _line(a, picked)
            : AnimatedPadding(
                duration: const Duration(milliseconds: 120),
                padding: EdgeInsets.all(picked ? 6 : 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(picked ? 10 : 4),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(
                        color: NColors.panel,
                        child: switch (a.kind) {
                          AttachmentKind.video => VideoStill(attachment: a),
                          AttachmentKind.image => EncryptedImage(
                            attachmentId: a.id,
                          ),
                          // A sound or a file among them: what it is and its name.
                          _ => Padding(
                            padding: const EdgeInsets.all(6),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(iconOf(a), color: context.accent),
                                const SizedBox(height: 4),
                                Flexible(
                                  child: Text(
                                    a.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        },
                      ),
                      if (a.kind == AttachmentKind.video)
                        const Positioned(
                          right: 4,
                          top: 4,
                          child: Icon(
                            Icons.play_circle_fill,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      if (a.caption.isNotEmpty)
                        const Positioned(
                          right: 4,
                          bottom: 4,
                          child: CaptionMark(),
                        ),
                      if (fav)
                        const Positioned(
                          left: 4,
                          bottom: 4,
                          child: Icon(
                            Icons.favorite,
                            color: Colors.white,
                            size: 16,
                          ),
                        ),
                      if (at != null && !small && !fav)
                        Positioned(left: 4, bottom: 4, child: _badge(at)),
                      if (sel.active)
                        Positioned(
                          left: 4,
                          top: 4,
                          child: Icon(
                            picked ? Icons.check_circle : Icons.circle_outlined,
                            color: picked ? context.accent : Colors.white,
                            size: 22,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _line(Attachment a, bool picked) => Container(
    color: picked ? context.accent.withValues(alpha: 0.18) : null,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Row(
      children: [
        Expanded(child: AttachmentRow(attachment: a)),
        if (widget.selection.active)
          Icon(
            picked ? Icons.check_circle : Icons.circle_outlined,
            color: picked ? context.accent : NColors.textDim,
          ),
      ],
    ),
  );

  Widget _badge(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 11),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    // Runs of one heading.
    final groups = <(String?, int, int)>[];
    for (var i = 0; i < items.length; i++) {
      final g = widget.groupOf?.call(items[i]);
      if (groups.isEmpty || groups.last.$1 != g) {
        groups.add((g, i, i + 1));
      } else {
        final l = groups.removeLast();
        groups.add((l.$1, l.$2, i + 1));
      }
    }
    final c = columns;
    return ListenableBuilder(
      listenable: widget.selection,
      builder: (context, _) => Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: RawScrollbar(
          controller: _scroll,
          interactive: true,
          thickness: 6,
          minThumbLength: 48,
          radius: const Radius.circular(3),
          thumbColor: NColors.textDim.withValues(alpha: 0.6),
          child: CustomScrollView(
            key: _key,
            controller: _scroll,
            // Two fingers pinch the columns, not scroll.
            physics: _fingers.length >= 2
                ? const NeverScrollableScrollPhysics()
                : null,
            slivers: [
              for (final w in widget.header) SliverToBoxAdapter(child: w),
              if (items.isEmpty && widget.empty != null)
                SliverToBoxAdapter(child: widget.empty),
              for (final (title, from, to) in groups) ...[
                if (title != null)
                  SliverToBoxAdapter(
                    child: _Heading(
                      title: title,
                      count: to - from,
                      selection: widget.selection,
                      items: [for (final it in items.sublist(from, to)) it.$2],
                    ),
                  ),
                if (widget.list)
                  SliverList.builder(
                    itemCount: to - from,
                    itemBuilder: (_, k) => _tile(from + k),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: c,
                        mainAxisSpacing: 3,
                        crossAxisSpacing: 3,
                        // Frames are wide: few a row show them whole-ish,
                        // many a row become squares like a phone gallery.
                        childAspectRatio: c <= 2 ? 16 / 9 : 1,
                      ),
                      itemCount: to - from,
                      itemBuilder: (_, k) => _tile(from + k),
                    ),
                  ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
        ),
      ),
    );
  }
}

/// On a tile: there are words under this photo or video.
class CaptionMark extends StatelessWidget {
  const CaptionMark({super.key});
  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.all(Radius.circular(4)),
    ),
    child: Padding(
      padding: EdgeInsets.all(2),
      child: Icon(Icons.notes, color: Colors.white, size: 12),
    ),
  );
}

/// A group's heading; while picking, a tap on its circle picks the group.
class _Heading extends StatelessWidget {
  final String title;
  final int count;
  final MediaSelection selection;
  final List<Attachment> items;
  const _Heading({
    required this.title,
    required this.count,
    required this.selection,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    final all = items.every(selection.has);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: title,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: '  $count',
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
          if (selection.active)
            IconButton(
              key: Key('pickGroup_$title'),
              visualDensity: VisualDensity.compact,
              tooltip: all ? 'Снять группу' : 'Выбрать группу',
              icon: Icon(
                all ? Icons.check_circle : Icons.circle_outlined,
                color: all ? context.accent : NColors.textDim,
              ),
              onPressed: () => selection.set(items, !all),
            ),
        ],
      ),
    );
  }
}
