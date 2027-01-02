import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/background_work.dart';
import '../services/extra_part.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show formatSize;

/// Whether [part] is on the phone; offers to get it when it is not and
/// waits for it, so that what was begun goes on. The window can be closed:
/// then it is got in the background, this gives false, and [later] is called
/// once it is here.
Future<bool> partReady(
  BuildContext context,
  ExtraPart part, {
  VoidCallback? later,
}) async {
  final s = context.services;
  await part.look(s);
  if (part.ready) return true;
  if (!context.mounted) return false;
  // Another object may be getting the same files: this one is only looked at.
  final Future<bool> got;
  if (part.loading) {
    got = part.done;
  } else {
    if (!await confirm(
          context,
          'Скачать «${part.name}»?',
          message:
              'Один раз, ${formatSize(part.size)}. Дальше работает без '
              'интернета. Удалить можно в Настройках, «Дополнительные части»',
          ok: 'СКАЧАТЬ',
          no: 'НЕТ',
        ) ||
        !context.mounted) {
      return false;
    }
    if (part.files.isNotEmpty && !await s.reaches(part.files.first.url)) {
      if (context.mounted) {
        showSnack(
          context,
          'Нет интернета. Он нужен один раз, чтобы скачать «${part.name}»',
        );
      }
      return false;
    }
    if (!context.mounted) return false;
    got = part.install(s);
  }
  if (part.size > 300 << 20) {
    // Too long to look at a line.
    _tellLater(part, got, later);
    showSnack(
      context,
      'Скачивается в фоне, внизу видно сколько осталось. Скажу, когда готово',
    );
    return false;
  }
  final nav = Navigator.of(context, rootNavigator: true);
  var stopped = false;
  final route = DialogRoute<void>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('partLoading'),
      title: Text(part.name),
      content: PartLine(part),
      actions: [
        TextButton(
          key: const Key('partStop'),
          onPressed: () {
            stopped = true;
            if (part.task case final t?) BackgroundWork.instance.stop(t);
            Navigator.pop(c);
          },
          child: const Text('ОСТАНОВИТЬ'),
        ),
        TextButton(
          key: const Key('partHide'),
          onPressed: () => Navigator.pop(c),
          child: const Text('В ФОНЕ'),
        ),
      ],
    ),
  );
  final closed = nav.push(route);
  final ok = await Future.any<bool?>([
    got,
    // Closed because it has come is not closed by the user.
    closed.then((_) => null),
  ]);
  if (ok == null) {
    if (stopped) {
      got.ignore();
      if (context.mounted) {
        showSnack(context, 'Остановлено. Потом продолжится с этого места');
      }
    } else {
      _tellLater(part, got, later);
      Toasts.instance.show('Скачиваю в фоне. Скажу, когда готово');
    }
    return false;
  }
  if (route.isActive) nav.removeRoute(route);
  if (!ok && context.mounted) {
    showSnack(context, 'Не скачалось. Можно попробовать ещё раз');
  }
  return ok && part.ready;
}

void _tellLater(ExtraPart part, Future<bool> got, VoidCallback? later) {
  unawaited(
    got.then((ok) {
      if (!ok) {
        if (part.task?.stopping != true) {
          Toasts.instance.show('«${part.name}» не скачалось');
        }
      } else if (later != null) {
        later();
      } else {
        Toasts.instance.show('Скачано: ${part.name}. Можно продолжать');
      }
    }),
  );
}

/// How far a part has come: a line and «12 из 37 МБ».
class PartLine extends StatelessWidget {
  final ExtraPart part;
  const PartLine(this.part, {super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([part, BackgroundWork.instance]),
    builder: (context, _) {
      final t = part.task;
      final line = t == null || !t.running || t.line.isEmpty
          ? 'Начинаю…'
          : t.line;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            key: const Key('partShare'),
            value: t?.progress,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 10),
          Text(line),
          const SizedBox(height: 4),
          Text(
            'Можно закрыть и читать дальше',
            style: TextStyle(color: NColors.textDim, fontSize: 13),
          ),
        ],
      );
    },
  );
}
