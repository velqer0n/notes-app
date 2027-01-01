/// A score given to a comic mostly means that it was read.
library;

import 'dart:async';

import '../data/manga.dart';
import '../data/models.dart';
import '../data/title_parts.dart' show isRead;
import '../data/vault.dart';
import 'widgets/toasts.dart';

/// After a score was put on [n]. A comic of one chapter is read then; of a
/// longer one it is asked, for it may be rated half way.
void afterRating(Vault v, Node n) {
  if (n.rating == 0 || !isRead(n) || !hereIsAll(n)) return;
  final status = n.str('status');
  if (const {'Завершено', 'Брошено', 'Отложено'}.contains(status)) return;
  final list = chaptersOf(n);
  Future<void> finish() async {
    if (v.isDisposed || v.get(n.id) == null) return;
    final was = jsonClone(n.data);
    markChapters(n, {for (final c in chaptersOf(n)) c.id}, true);
    n.data['status'] = 'Завершено';
    await v.save(n);
    Toasts.instance.show(
      'Отмечено: прочитано',
      action: ToastAction('ОТМЕНИТЬ', () async {
        n.data = jsonClone(was);
        await v.save(n);
      }),
    );
  }

  if (list.length == 1 || allHereRead(n)) {
    unawaited(finish());
  } else {
    Toasts.instance.show(
      'Оценка стоит. Комикс прочитан целиком?',
      action: ToastAction('ПРОЧИТАН', finish),
    );
  }
}
