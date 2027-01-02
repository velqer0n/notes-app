import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../frames/frames.dart' show FrameCount;
import '../theme.dart';
import 'attachments_view.dart';
import 'pinch.dart';
import 'note_media.dart' show AttachmentRow, iconOf;
import 'toasts.dart';
import 'video_view.dart';
import '../ages/age_chip.dart';

/// A photo, video or sound and the note it is in.
typedef MediaItem = (Node, Attachment);

/// Which tiles are picked; shared by a grid and the bar above it.
class MediaSelection extends ChangeNotifier {
  final Set<String> _ids = {};

  /// Picking was begun by a button, with nothing picked yet.
  var _begun = false;
  bool get active => _begun || _ids.isNotEmpty;
  void begin() {
    _begun = true;
    notifyListeners();
  }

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
    if (!active) return;
    _begun = false;
    _ids.clear();
    notifyListeners();
  }

  /// What stands in [items] between the two picked last and is not picked
  /// yet, from the earlier pick to the later one.
  List<Attachment> between(List<MediaItem> items) {
    if (_ids.length < 2) return const [];
    final b = _ids.last, a = _ids.elementAt(_ids.length - 2);
    final i = items.indexWhere((it) => it.$2.id == a);
    final j = items.indexWhere((it) => it.$2.id == b);
    if (i < 0 || j < 0) return const [];
    final part = [
      for (final it in items.sublist(i < j ? i : j, (i < j ? j : i) + 1))
        if (!has(it.$2)) it.$2,
    ];
    return i < j ? part : part.reversed.toList();
  }

  /// Picks [list], got from [between]; the later pick stays the last, so
  /// that the order is that of the row.
  void fill(List<Attachment> list) {
    final last = _ids.last;
    _ids
      ..remove(last)
      ..addAll([for (final a in list) a.id])
      ..add(last);
    notifyListeners();
  }

  /// [ids], picked by one slide, in the order they stand in: a finger may
  /// go up too.
  void tidy(Iterable<String> ids) {
    final l = [
      for (final id in ids)
        if (_ids.contains(id)) id,
    ];
    _ids
      ..removeAll(l)
      ..addAll(l);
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

/// Photos and videos as a grid like a phone's gallery: pinch to show 2–6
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

  /// What stands behind a tile (the variants of a drawing), itself with it:
  /// picked together. By the file's id.
  final Map<String, List<Attachment>> stacks;

  /// A sign in the corner of each tile that shows it large, while a tap
  /// picks.
  final void Function(MediaItem it)? onLook;

  /// «Выбрать всё между» is offered.
  final bool gaps;

  const MediaGrid({
    super.key,
    required this.items,
    required this.selection,
    this.groupOf,
    this.header = const [],
    this.onOpen,
    this.empty,
    this.list = false,
    this.stacks = const {},
    this.onLook,
    this.gaps = true,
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
    if (old.selection != widget.selection) {
      old.selection.removeListener(_hold);
      widget.selection.addListener(_hold);
      _hold();
    }
    if (old.items.length != widget.items.length) _fill();
  }

  /// Previews of the videos further down, before they are scrolled to.
  void _fill() => VideoStills.fill(context.vault, context.services, [
    for (final (_, a) in widget.items)
      if (a.kind == AttachmentKind.video) a,
  ], () => mounted);

  /// How many stand in a row now, and whether two fingers change it.
  int columns = 3;
  bool _pinching = false;

  /// Picking by sliding: where the slide started and what it set.
  int? _dragFrom;
  bool _dragOn = true;
  Set<String> _before = {};

  @override
  void initState() {
    super.initState();
    widget.selection.addListener(_hold);
    _hold();
  }

  /// While some are picked a sideways finger picks more, nothing else.
  void _hold() => SwipeHold.instance.set(this, widget.selection.active);

  @override
  void dispose() {
    _edge?.cancel();
    widget.selection.removeListener(_hold);
    SwipeHold.instance.set(this, false);
    _scroll.dispose();
    super.dispose();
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

  List<Attachment> _all(Attachment a) => widget.stacks[a.id] ?? [a];

  void _startPick(int i) {
    final sel = widget.selection;
    _dragFrom = i;
    _dragOn = !sel.has(widget.items[i].$2);
    _before = {
      for (final it in widget.items)
        if (sel.has(it.$2)) it.$2.id,
    };
    sel.set(_all(widget.items[i].$2), _dragOn);
  }

  /// At the top or the bottom the grid goes on by itself while the finger
  /// is held there.
  Timer? _edge;
  Offset _finger = Offset.zero;

  void _follow(Offset global) {
    _finger = global;
    _slidePick(global);
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || _dragFrom == null) return;
    final y = box.globalToLocal(global).dy, h = box.size.height;
    final by = y < 56
        ? y - 56
        : y > h - 56
        ? y - (h - 56)
        : 0.0;
    if (by == 0) {
      _edge?.cancel();
      _edge = null;
      return;
    }
    _edge ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || !_scroll.hasClients || _dragFrom == null) return;
      final p = _scroll.position;
      final y = box.attached ? box.globalToLocal(_finger).dy : 0.0;
      final by = y < 56 ? y - 56 : y - (box.size.height - 56);
      final to = (p.pixels + by.clamp(-56, 56) / 4).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      );
      if (to == p.pixels) return;
      p.jumpTo(to);
      _slidePick(_finger);
    });
  }

  void _endPick() {
    _dragFrom = null;
    _edge?.cancel();
    _edge = null;
  }

  void _slidePick(Offset global) {
    if (_pinching) return;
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
      if (sel.has(it.$2) != want) sel.set(_all(it.$2), want);
    }
    if (_dragOn) {
      sel.tidy([
        for (final it in widget.items.sublist(lo, hi + 1))
          if (!_before.contains(it.$2.id))
            for (final a in _all(it.$2)) a.id,
      ]);
    }
  }

  void _fillGap(List<Attachment> gap) {
    final sel = widget.selection;
    sel.fill(gap);
    Toasts.instance.show(
      'Выбрано ещё ${{for (final a in gap) a.id}.length}',
      action: ToastAction('ВЕРНУТЬ', () {
        if (mounted) sel.set(gap, false);
      }),
    );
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
            sel.set(_all(a), !picked);
          } else {
            (widget.onOpen ?? (x) => openMediaItem(context, widget.items, x))(
              it,
            );
          }
        },
        // Some are picked already: sideways goes on picking, up and down
        // still scrolls.
        onHorizontalDragStart: sel.active ? (_) => _startPick(i) : null,
        onHorizontalDragUpdate: sel.active
            ? (d) => _follow(d.globalPosition)
            : null,
        onHorizontalDragEnd: sel.active ? (_) => _endPick() : null,
        onHorizontalDragCancel: sel.active ? _endPick : null,
        child: _Held(
          onStart: () => _startPick(i),
          onMove: _follow,
          onEnd: _endPick,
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
                        if (_all(a).length > 1)
                          Positioned(
                            right: 4,
                            top: 4,
                            child: FrameCount(_all(a).length),
                          ),
                        if (a.caption.isNotEmpty)
                          const Positioned(
                            right: 4,
                            bottom: 4,
                            child: CaptionMark(),
                          ),
                        Positioned(
                          right: a.caption.isEmpty ? 4 : 26,
                          bottom: 4,
                          child: AgeBadge(widget.items[i].$1, a),
                        ),
                        if (fav && widget.onLook == null)
                          const Positioned(
                            left: 4,
                            bottom: 4,
                            child: Icon(
                              Icons.favorite,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                        if (at != null &&
                            !small &&
                            !fav &&
                            widget.onLook == null)
                          Positioned(left: 4, bottom: 4, child: _badge(at)),
                        if (widget.onLook case final look?)
                          Positioned(
                            left: 0,
                            bottom: 0,
                            child: GestureDetector(
                              key: Key('gridLook_${a.id}'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => look(it),
                              child: const Padding(
                                padding: EdgeInsets.fromLTRB(4, 14, 14, 4),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Padding(
                                    padding: EdgeInsets.all(5),
                                    child: Icon(
                                      Icons.open_in_full,
                                      color: Colors.white,
                                      size: 14,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (sel.active)
                          Positioned(
                            left: 4,
                            top: 4,
                            child: Icon(
                              picked
                                  ? Icons.check_circle
                                  : Icons.circle_outlined,
                              color: picked ? context.accent : Colors.white,
                              size: 22,
                            ),
                          ),
                      ],
                    ),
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
    final app = context.app;
    return PinchColumns(
      columns: app.vault.settings.galleryColumns,
      onSet: (c) =>
          app.updateSettings(app.vault.settings.copyWith(galleryColumns: c)),
      builder: (context, c, pinching) => ListenableBuilder(
        listenable: widget.selection,
        builder: (context, _) {
          columns = c;
          _pinching = pinching;
          final gap = widget.gaps && widget.stacks.isEmpty
              ? widget.selection.between(items)
              : const <Attachment>[];
          return Stack(
            children: [
              Positioned.fill(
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
                    physics: pinching
                        ? const NeverScrollableScrollPhysics()
                        : null,
                    slivers: [
                      for (final w in widget.header)
                        SliverToBoxAdapter(child: w),
                      if (items.isEmpty && widget.empty != null)
                        SliverToBoxAdapter(child: widget.empty),
                      for (final (title, from, to) in groups) ...[
                        if (title != null)
                          SliverToBoxAdapter(
                            child: _Heading(
                              title: title,
                              count: to - from,
                              selection: widget.selection,
                              items: [
                                for (final it in items.sublist(from, to))
                                  ..._all(it.$2),
                              ],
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
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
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
              if (gap.isNotEmpty)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 16,
                  child: Center(
                    child: FilledButton.icon(
                      key: const Key('pickBetween'),
                      icon: const Icon(Icons.unfold_more),
                      label: Text(
                        'Выбрать всё между · '
                        '${{for (final a in gap) a.id}.length}',
                      ),
                      onPressed: () => _fillGap(gap),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Held for a moment, shorter than Android's own half a second: a hand that
/// picks quickly is already sliding by then.
class _Held extends StatelessWidget {
  final VoidCallback onStart, onEnd;
  final ValueChanged<Offset> onMove;
  final Widget child;
  const _Held({
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(
              duration: const Duration(milliseconds: 280),
            ),
            (r) => r
              ..onLongPressStart = ((_) => onStart())
              ..onLongPressMoveUpdate = ((d) => onMove(d.globalPosition))
              ..onLongPressEnd = ((_) => onEnd())
              ..onLongPressCancel = onEnd,
          ),
    },
    child: child,
  );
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
