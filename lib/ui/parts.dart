import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/extra_part.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'widgets/attachments_view.dart' show formatSize;

/// Whether [part] is on the phone; offers to get it when it is not and
/// waits for it, so that what was begun goes on.
Future<bool> partReady(BuildContext context, ExtraPart part) async {
  final s = context.services;
  await part.look(s);
  if (part.ready) return true;
  if (!context.mounted) return false;
  if (part.loading) {
    showSnack(context, 'Ещё скачивается, внизу видно сколько осталось');
    return false;
  }
  if (!await confirm(
        context,
        'Скачать «${part.name}»?',
        message:
            'Один раз, ${formatSize(part.size)}. Дальше работает без '
            'интернета. Удалить можно в Настройках, «Дополнительные части»',
        ok: 'СКАЧАТЬ',
      ) ||
      !context.mounted) {
    return false;
  }
  if (part.size > 300 << 20) {
    // Too long to look at a wheel.
    unawaited(part.install(s));
    showSnack(
      context,
      'Скачивается в фоне, внизу видно сколько осталось. Скажу, когда готово',
    );
    return false;
  }
  final got = part.install(s);
  final nav = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        key: const Key('partLoading'),
        content: ListenableBuilder(
          listenable: part,
          builder: (_, _) => Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Expanded(child: Text('Скачиваю: ${part.name}')),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => part.task?.onStop?.call(),
            child: const Text('ОСТАНОВИТЬ'),
          ),
        ],
      ),
    ),
  );
  unawaited(nav.push(route));
  final ok = await got;
  if (route.isActive) nav.removeRoute(route);
  if (!ok && context.mounted) {
    showSnack(context, 'Не скачалось. Можно попробовать ещё раз');
  }
  return ok && part.ready;
}
