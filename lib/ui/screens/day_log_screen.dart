import 'package:material_ui/material_ui.dart';

import '../../data/day_log.dart';
import '../../data/models.dart';
import '../../data/story.dart' show manyWord;
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/quiet_builder.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// «Сегодня», «Вчера», «24.12».
String dayWord(DateTime d, DateTime now) {
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(d.year, d.month, d.day)).inHours;
  return days < 12
      ? 'Сегодня'
      : days < 36
      ? 'Вчера'
      : '${_two(d.day)}.${_two(d.month)}';
}

String clockWord(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

/// «Что я сделал»: moves, renames and mass changes, each with a way back.
class DayLogScreen extends StatelessWidget {
  const DayLogScreen({super.key});

  Future<void> _back(BuildContext context, Vault v, DayEntry e) async {
    final left = await undoChange(v, e);
    if (!context.mounted) return;
    showSnack(
      context,
      left == 0
          ? 'Возвращено'
          : left == e.notes.length && !e.undone
          ? 'С тех пор это менялось ещё раз — оставлено как сейчас'
          : 'Возвращено. Где с тех пор меняли ещё раз ($left), осталось '
                'как сейчас',
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return Scaffold(
      appBar: AppBar(title: const Text('Что я сделал')),
      body: QuietBuilder(
        listenable: v,
        builder: (context, _) {
          final list = shownLog(v);
          if (list.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'Пока пусто. Здесь появятся переносы, переименования и '
                  'правки сразу нескольких заметок за последние 7 дней — '
                  'любое можно вернуть.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            );
          }
          final now = v.clock();
          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) {
              final e = list[i];
              final day = dayWord(e.at, now);
              final notes = [for (final id in e.notes.keys) ?v.get(id)];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (i == 0 || dayWord(list[i - 1].at, now) != day)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                      child: Text(day, style: TextStyle(color: context.accent)),
                    ),
                  ListTile(
                    key: Key('log_$i'),
                    title: Text(
                      e.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        clockWord(e.at),
                        if (notes.length > 1)
                          '${notes.length} ${manyWord(notes.length, 'заметка', 'заметки', 'заметок')}',
                        if (e.undone) 'возвращено',
                      ].join(' · '),
                    ),
                    trailing: e.undone
                        ? null
                        : TextButton(
                            key: Key('logBack_$i'),
                            onPressed: () => _back(context, v, e),
                            child: const Text('ВЕРНУТЬ'),
                          ),
                    onTap: () => _which(context, notes),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _which(BuildContext context, List<Node> notes) async {
    if (notes.length == 1) return openNode(context, notes.single);
    final n = await showModalBottomSheet<Node>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Что изменилось')),
            for (final n in notes)
              ListTile(
                dense: true,
                title: Text(n.displayTitle),
                subtitle: Text(pathLabel(c.vault, n)),
                onTap: () => Navigator.pop(c, n),
              ),
          ],
        ),
      ),
    );
    if (n != null && context.mounted) await openNode(context, n);
  }
}
