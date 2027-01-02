/// Taking the rest of what was coming when the app was closed.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/web_left.dart';
import '../../data/web_ready.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/toasts.dart';
import 'web_chapters_load.dart';
import 'web_download.dart';
import 'web_photos_screen.dart';

String restWords(Node n, WebLeft l) => [
  if (l.chapters.length + l.links.length case final k when k > 0) 'глав: $k',
  if (l.missing(n) case final k when k > 0) 'фото: $k',
].join(', ');

/// Asked once after the way in, if something was broken off.
Future<void> offerRest(BuildContext context) async {
  final v = context.vault;
  final l = waitingForRest(v);
  if (l.isEmpty) return;
  final yes = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Загрузка прервалась'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final n in l.take(6))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '«${n.displayTitle}» — осталось ${restWords(n, WebLeft.of(n)!)}',
              ),
            ),
          if (l.length > 6) Text('и ещё ${l.length - 6}'),
          const SizedBox(height: 4),
          Text(
            'То, что уже скачано, на месте',
            style: TextStyle(color: NColors.textDim),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('restNo'),
          onPressed: () => Navigator.pop(c, false),
          child: const Text('НЕ НАДО'),
        ),
        TextButton(
          key: const Key('restYes'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('ДОКАЧАТЬ'),
        ),
      ],
    ),
  );
  // Closed by a touch beside it: asked again next time.
  if (yes == null || !context.mounted) return;
  for (final n in l) {
    final left = WebLeft.of(n);
    if (!yes || left == null) {
      await keepLeft(v, n, null);
      continue;
    }
    if (!context.mounted) return;
    await takeRest(context, n, left);
  }
}

/// The browser as it was when the phone dropped the app: the page, and the
/// list with its ticks. Where nothing opens by itself, it is offered.
Future<void> resumeReady(BuildContext context, WebReady r) async {
  final v = context.vault;
  // What was coming already is asked about instead.
  if (r.kind == ReadyKind.page && waitingForRest(v).isNotEmpty) return;
  Future<void> open(BuildContext c) => openWebPhotos(
    c,
    node: r.node == null ? null : v.get(r.node!),
    parentId: r.parent,
    look: r.address,
    ready: r,
  );
  if (v.settings.reopenLast) return open(context);
  Toasts.instance.show(
    'На сайте осталось выбранное',
    action: ToastAction('ОТКРЫТЬ', () {
      if (context.mounted && !v.isDisposed) unawaited(open(context));
    }),
  );
}

Future<void> takeRest(BuildContext context, Node n, WebLeft l) async {
  final v = context.vault;
  final asker = WebAsker(context.services, l.agent, l.address);
  if (l.photos.isNotEmpty) {
    downloadWebPhotos(
      v,
      asker,
      n,
      l.address,
      l.photos,
      openPages: l.openPages,
      twins: l.twins,
      from: l.from,
    );
  }
  if (l.chapters.isNotEmpty) {
    final run = WebChaptersRun(
      v: v,
      asker: asker,
      n: n,
      address: l.address,
      all: l.chapters.length,
    )..todo = l.links;
    for (final c in l.chapters) {
      run.add(
        WebChapter(
          url: c.url,
          label: c.label,
          name: c.name,
          photos: c.photos,
          asker: asker.at(c.url),
          openPages: c.openPages,
        ),
      );
    }
    run.close();
  }
  // Those nobody has looked into need the browser.
  if (l.links.isNotEmpty) {
    await openWebPhotos(context, node: n, look: l.address, rest: l.links);
  }
}
