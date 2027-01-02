/// The photos of a note one under another, as wide as the screen: read down
/// like a page and not swiped through.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/shown_size.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'media_grid.dart' show MediaItem, openMediaItem;

class PhotoTape extends StatefulWidget {
  final String title;
  final List<MediaItem> items;
  const PhotoTape({super.key, required this.title, required this.items});

  @override
  State<PhotoTape> createState() => _PhotoTapeState();
}

class _PhotoTapeState extends State<PhotoTape> {
  /// Width by height, once it is known: what is above does not jump.
  final _shape = <String, double>{};
  final _asked = <String>{};
  final _scroll = ScrollController();
  var _at = 1;

  Future<void> _ask(Attachment a) async {
    if (!_asked.add(a.id)) return;
    var r = 0.7;
    try {
      final s = await shownSize(await context.vault.readAttachment(a.id));
      if (s != null && s.$2 > 0) r = s.$1 / s.$2;
    } catch (_) {
      // Shown as far as it can be.
    }
    if (mounted) setState(() => _shape[a.id] = r);
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_seen);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        Center(
          child: Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Text(
              '$_at из ${widget.items.length}',
              key: const Key('tapeAt'),
            ),
          ),
        ),
      ],
    ),
    body: Scrollbar(
      controller: _scroll,
      interactive: true,
      child: ListView.builder(
        key: const Key('photoTape'),
        controller: _scroll,
        itemCount: widget.items.length,
        itemBuilder: (c, i) {
          final it = widget.items[i], a = it.$2;
          unawaited(_ask(a));
          return GestureDetector(
            key: ValueKey('tape_${a.id}'),
            onTap: () => openMediaItem(context, widget.items, it),
            child: AspectRatio(
              aspectRatio: _shape[a.id] ?? 0.7,
              child: _shape[a.id] == null
                  ? const SizedBox.expand()
                  : EncryptedImage(
                      attachmentId: a.id,
                      // Were the shape read wrong, nothing is cut off.
                      fit: BoxFit.contain,
                      cacheWidth:
                          (MediaQuery.sizeOf(c).width *
                                  MediaQuery.devicePixelRatioOf(c))
                              .round(),
                    ),
            ),
          );
        },
      ),
    ),
  );

  /// Which one the top of the screen shows.
  void _seen() {
    if (!mounted || !_scroll.hasClients) return;
    final w = MediaQuery.sizeOf(context).width;
    var y = 0.0, i = 0;
    final at = _scroll.offset + 200;
    while (i < widget.items.length - 1) {
      y += w / (_shape[widget.items[i].$2.id] ?? 0.7);
      if (y > at) break;
      i++;
    }
    if (i + 1 != _at) setState(() => _at = i + 1);
  }
}
