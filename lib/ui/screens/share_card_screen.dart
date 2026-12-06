import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/tier_list.dart';

/// A top or tier list drawn as a picture to send to friends.
class ShareCardScreen extends StatefulWidget {
  final String nodeId;
  const ShareCardScreen({super.key, required this.nodeId});

  @override
  State<ShareCardScreen> createState() => _ShareCardScreenState();
}

class _ShareCardScreenState extends State<ShareCardScreen> {
  final _boundary = GlobalKey();
  bool _busy = false;

  Future<void> _share() async {
    final services = context.services;
    setState(() => _busy = true);
    try {
      // Let covers finish loading before taking the picture.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final box =
          _boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await box.toImage(pixelRatio: 2.5);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final dir = await services.tempDir();
      final f = File('${dir.path}/notty-top.png');
      await f.writeAsBytes(png!.buffer.asUint8List());
      await services.shareFile(f);
    } catch (e) {
      if (mounted) showSnack(context, 'Не удалось: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final n = vault.get(widget.nodeId);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Картинка'),
        actions: [
          IconButton(
            key: const Key('shareImage'),
            tooltip: 'Поделиться',
            icon: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.share),
            onPressed: _busy || n == null ? null : _share,
          ),
        ],
      ),
      body: n == null
          ? const SizedBox.shrink()
          : SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: RepaintBoundary(
                key: _boundary,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: NColors.background,
                    border: Border.all(color: NColors.panelLight),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        n.displayTitle,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (n.str('category').isNotEmpty)
                        Text(
                          n.str('category'),
                          style: const TextStyle(color: NColors.textDim),
                        ),
                      const SizedBox(height: 12),
                      if (n.template?.id == 'tier')
                        TierListView(
                          node: n,
                          viewMode: true,
                          forImage: true,
                          onChanged: () {},
                        )
                      else
                        ..._places(context, n),
                      const SizedBox(height: 12),
                      const Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          'Notty',
                          style: TextStyle(
                            fontSize: 11,
                            color: NColors.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  static const _medals = [
    Color(0xFFFFD54F),
    Color(0xFFCFD8DC),
    Color(0xFFD7A26C),
  ];

  List<Widget> _places(BuildContext context, Node n) {
    final vault = context.vault;
    return [
      for (final (i, e) in rankEntries(n, 'ranking').indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: i < 3 ? _medals[i] : NColors.panelLight,
                child: Text(
                  '${i + 1}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: i < 3 ? Colors.black : NColors.text,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              if (vault.get(e.targetId) case final t?)
                SizedBox(
                  width: 40,
                  height: 40,
                  child: FittedBox(
                    child: CoverIcon(node: t, vault: vault),
                  ),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      vault.get(e.targetId)?.displayTitle ?? e.text,
                      style: const TextStyle(fontSize: 16),
                    ),
                    if (e.comment.isNotEmpty)
                      Text(
                        e.comment,
                        style: const TextStyle(
                          fontSize: 12,
                          color: NColors.textDim,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ];
  }
}
