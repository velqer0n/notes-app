/// All pages of a chapter as small pictures: to jump to one by its look.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'manga_page.dart';

/// The page chosen, or null.
Future<int?> pickPage(
  BuildContext context,
  OpenChapter chapter, {
  required int now,
  bool rtl = false,
}) => showModalBottomSheet<int>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => FractionallySizedBox(
    heightFactor: 0.85,
    child: _Thumbs(chapter, now: now, rtl: rtl),
  ),
);

class _Thumbs extends StatefulWidget {
  final OpenChapter chapter;
  final int now;
  final bool rtl;
  const _Thumbs(this.chapter, {required this.now, required this.rtl});

  @override
  State<_Thumbs> createState() => _ThumbsState();
}

class _ThumbsState extends State<_Thumbs> {
  static const _gap = 6.0, _share = 0.66;
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Text(
          '${widget.chapter.chapter.label} · страница ${widget.now + 1} из '
          '${widget.chapter.pages.length}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) {
            final columns = (box.maxWidth / 110).floor().clamp(3, 8);
            final tall =
                (box.maxWidth - _gap * (columns + 1)) / columns / _share + _gap;
            // Opened at the present page, the row before it seen as well.
            _scroll ??= ScrollController(
              initialScrollOffset: (tall * (widget.now ~/ columns - 1)).clamp(
                0,
                double.infinity,
              ),
            );
            return Directionality(
              textDirection: widget.rtl ? TextDirection.rtl : TextDirection.ltr,
              child: GridView.builder(
                key: const Key('mangaThumbs'),
                controller: _scroll,
                padding: const EdgeInsets.all(_gap),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  childAspectRatio: _share,
                  mainAxisSpacing: _gap,
                  crossAxisSpacing: _gap,
                ),
                itemCount: widget.chapter.pages.length,
                itemBuilder: (c, i) => _Thumb(
                  widget.chapter,
                  i,
                  here: i == widget.now,
                  key: Key('mangaThumb_$i'),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}

class _Thumb extends StatefulWidget {
  final OpenChapter chapter;
  final int page;
  final bool here;
  const _Thumb(this.chapter, this.page, {required this.here, super.key});

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  ui.Image? _image;
  bool _bad = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      // Scrolled past before its turn came: not worth the work.
      final i = await widget.chapter.thumb(widget.page, () => mounted);
      if (mounted) setState(() => _image = i);
    } catch (_) {
      if (mounted) setState(() => _bad = true);
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => Navigator.pop(context, widget.page),
    child: Container(
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: widget.here
            ? Border.all(color: context.accent, width: 3)
            : null,
      ),
      decoration: BoxDecoration(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_image != null)
            RawImage(
              image: _image,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
            )
          else if (_bad)
            Icon(Icons.broken_image_outlined, color: NColors.textDim),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black.withValues(alpha: 0.6),
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${widget.page + 1}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
