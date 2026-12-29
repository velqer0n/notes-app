import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/ages.dart';
import '../../data/models.dart';
import '../../services/age_check.dart';
import '../../services/age_net.dart';
import '../app_scope.dart';
import '../parts.dart';
import '../theme.dart';
import '../widgets/toasts.dart';

IconData ageIcon(Age a) => switch (a) {
  Age.ordinary => Icons.sentiment_satisfied_outlined,
  Age.teen => Icons.wb_sunny_outlined,
  Age.adult => Icons.explicit_outlined,
};

/// Told before notes are deleted or sent with something not seen now.
const agesInside = 'То, что внутри сейчас не показано,';

const ageWhat = {
  Age.ordinary: 'можно показать любому',
  Age.teen: 'купальники, бельё, намёки',
  Age.adult: 'откровенное',
};

sealed class _Said {}

class _Set extends _Said {
  final Age age;
  _Set(this.age);
}

class _Clear extends _Said {}

class _Again extends _Said {}

Future<_Said?> _ask(
  BuildContext context,
  String title, {
  required Age? now,
  required String said,
  required String clear,
  bool again = false,
}) => showModalBottomSheet<_Said>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(title: Text(title), subtitle: Text(said)),
          const Divider(height: 1),
          for (final a in Age.values)
            ListTile(
              key: Key('age_${a.name}'),
              leading: Icon(ageIcon(a)),
              title: Text(a.label),
              subtitle: Text(ageWhat[a]!),
              trailing: now == a ? Icon(Icons.check, color: c.accent) : null,
              onTap: () => Navigator.pop(c, _Set(a)),
            ),
          const Divider(height: 1),
          ListTile(
            key: const Key('age_clear'),
            leading: const Icon(Icons.restart_alt),
            title: Text(clear),
            onTap: () => Navigator.pop(c, _Clear()),
          ),
          if (again)
            ListTile(
              key: const Key('age_again'),
              leading: const Icon(Icons.image_search),
              title: const Text('Проверить заново'),
              subtitle: const Text('Прежняя метка заменится, своя тоже'),
              onTap: () => Navigator.pop(c, _Again()),
            ),
        ],
      ),
    ),
  ),
);

/// «Возраст» of files: the user's own mark, or a new look by the app.
/// Returns whether something was chosen.
Future<bool> markAgeFor(BuildContext context, List<Attachment> files) async {
  final v = context.vault, s = context.services;
  if (files.isEmpty) return false;
  final marks = [for (final a in files) v.media.ages[a.id]];
  final own =
      marks.first?.by == AgeBy.own &&
          marks.every((m) => m?.by == AgeBy.own && m!.age == marks.first!.age)
      ? marks.first!.age
      : null;
  final said = files.length > 1
      ? 'Выбрано: ${files.length}'
      : switch (marks.single) {
          null => 'Ещё не проверено',
          AgeMark(by: AgeBy.own, :final age) => 'Ваша метка: ${age.label}',
          AgeMark(by: AgeBy.sure, :final age) => 'Приложение: ${age.label}',
          AgeMark(:final age) => 'Приложение не уверено, похоже: ${age.label}',
        };
  final r = await _ask(
    context,
    'Возраст',
    now: own,
    said: said,
    clear: 'Снять метку, пусть решит приложение',
    again: files.any(
      (a) => a.kind == AttachmentKind.image || a.kind == AttachmentKind.video,
    ),
  );
  if (r == null || !context.mounted) return false;
  final ids = [for (final a in files) a.id];
  switch (r) {
    case _Set(:final age):
      await v.setAge(ids, age);
      Toasts.instance.show(
        ids.length == 1
            ? 'Метка: ${age.label}'
            : 'Метка ${age.label}: ${ids.length}',
      );
    case _Clear():
      await v.setAge(ids, null);
    case _Again():
      if (!await partReady(context, AgePart.instance)) return true;
      unawaited(
        AgeCheck.of(v).run(s, only: ids.toSet(), again: true, now: true),
      );
  }
  return true;
}

/// The same for whole notes and folders: goes for everything in them that
/// has no mark of its own.
Future<bool> markAgeOfNotes(BuildContext context, List<Node> nodes) async {
  final v = context.vault;
  if (nodes.isEmpty) return false;
  final m = v.media.ageNotes[nodes.first.id];
  final same = nodes.every((n) => v.media.ageNotes[n.id] == m);
  final folder = nodes.any((n) => n.isFolder);
  final r = await _ask(
    context,
    nodes.length == 1 ? nodes.single.displayTitle : 'Возраст',
    now: same ? m : null,
    said: folder
        ? 'Метка действует на всё внутри, кроме того, что отмечено отдельно'
        : 'Метка действует на всю заметку с её фото и главами',
    clear: 'Без метки: по тому, что внутри',
  );
  if (r == null) return false;
  final ids = [for (final n in nodes) n.id];
  await v.setAgeOfNotes(ids, r is _Set ? r.age : null);
  Toasts.instance.show(r is _Set ? 'Метка: ${r.age.label}' : 'Метка снята');
  return true;
}
