/// A phrase of a story as a picture, on its cover.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;

class QuoteCardScreen extends StatefulWidget {
  final Node node;
  final String quote;
  final String fontFamily;
  const QuoteCardScreen({
    super.key,
    required this.node,
    required this.quote,
    required this.fontFamily,
  });

  @override
  State<QuoteCardScreen> createState() => _QuoteCardScreenState();
}

class _QuoteCardScreenState extends State<QuoteCardScreen> {
  final _box = GlobalKey();
  late bool _cover = widget.node.gallery.isNotEmpty;
  bool _busy = false;

  Future<void> _share() async {
    final services = context.services;
    setState(() => _busy = true);
    try {
      final b =
          _box.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await b.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final dir = await services.tempDir();
      final f = File('${dir.path}/цитата.png');
      await f.writeAsBytes(png!.buffer.asUint8List());
      await services.shareFile(f);
    } catch (e) {
      if (mounted) {
        showSnack(context, 'Не получилось: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.node;
    final q = widget.quote;
    final by = [
      n.displayTitle,
      if (n.str('author').isNotEmpty) n.str('author'),
    ].join(' · ');
    return Scaffold(
      appBar: AppBar(
        title: const Text('Цитата картинкой'),
        actions: [
          IconButton(
            key: const Key('quoteShare'),
            tooltip: 'Поделиться',
            icon: const Icon(Icons.share),
            onPressed: _busy ? null : _share,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            RepaintBoundary(
              key: _box,
              child: ClipRect(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ColoredBox(
                        color: const Color(0xFF20262A),
                        child: !_cover
                            ? null
                            : ImageFiltered(
                                imageFilter: ui.ImageFilter.blur(
                                  sigmaX: 6,
                                  sigmaY: 6,
                                  tileMode: ui.TileMode.clamp,
                                ),
                                child: EncryptedImage(
                                  attachmentId: n.gallery.first,
                                  cacheWidth: 720,
                                ),
                              ),
                      ),
                    ),
                    if (_cover)
                      const Positioned.fill(
                        child: ColoredBox(color: Color(0x99000000)),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(28, 48, 28, 40),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            q,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              color: Colors.white,
                              fontFamily: widget.fontFamily,
                              fontSize: q.length > 400
                                  ? 16
                                  : q.length > 160
                                  ? 19
                                  : 24,
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 28),
                          Text(
                            by,
                            textAlign: TextAlign.right,
                            textScaler: TextScaler.noScaling,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (n.gallery.isNotEmpty)
              SwitchListTile(
                key: const Key('quoteCover'),
                title: const Text('Обложка на фоне'),
                value: _cover,
                onChanged: (v) => setState(() => _cover = v),
              ),
          ],
        ),
      ),
    );
  }
}
