import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/slow_log.dart';
import '../dialogs/dialogs.dart';

String _seconds(int ms) =>
    '${(ms / 1000).toStringAsFixed(ms < 1000 ? 2 : 1).replaceAll('.', ',')} с';

String slowWords(SlowRow r) {
  final late = r.frames == 0 ? 0 : (r.late * 100 / r.frames).round();
  return [
    if (r.stops > 0)
      'замирал: ${r.stops}, дольше всего ${_seconds(r.worst)}'
          '${r.what.isEmpty ? '' : ' (${r.what})'}'
    else
      'не замирал',
    'рывков: $late%',
  ].join(' · ');
}

/// Where the app stumbled in the last days ([SlowLog]).
class SlowScreen extends StatefulWidget {
  const SlowScreen({super.key});

  @override
  State<SlowScreen> createState() => _SlowScreenState();
}

class _SlowScreenState extends State<SlowScreen> {
  @override
  Widget build(BuildContext context) {
    final rows = SlowLog.instance.rows();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Задержки'),
        actions: [
          if (rows.isNotEmpty) ...[
            IconButton(
              key: const Key('slowCopy'),
              tooltip: 'Скопировать',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(
                    text: [
                      for (final (name, r) in rows) '$name: ${slowWords(r)}',
                    ].join('\n'),
                  ),
                );
                if (context.mounted) showSnack(context, 'Скопировано');
              },
            ),
            IconButton(
              key: const Key('slowClear'),
              tooltip: 'Начать заново',
              icon: const Icon(Icons.restart_alt),
              onPressed: () async {
                await SlowLog.instance.clear();
                if (mounted) setState(() {});
              },
            ),
          ],
        ],
      ),
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text(
              'За последние ${SlowLog.days} дней. Здесь только названия '
              'экранов и числа, без ваших записей. Никуда не отправляется.',
            ),
          ),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Пока пусто. Попользуйтесь приложением и загляните снова.',
                textAlign: TextAlign.center,
              ),
            ),
          for (final (name, r) in rows)
            ListTile(
              key: Key('slow_$name'),
              leading: Icon(r.stops > 0 ? Icons.hourglass_bottom : Icons.check),
              title: Text(name),
              subtitle: Text(slowWords(r)),
            ),
        ],
      ),
    );
  }
}
