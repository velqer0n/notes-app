import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/story.dart' show manyWord;
import '../../services/net_gate.dart';
import '../theme.dart';

/// «Куда обращалось приложение»: sites by day ([NetGate]).
class NetScreen extends StatefulWidget {
  const NetScreen({super.key});

  @override
  State<NetScreen> createState() => _NetScreenState();
}

class _NetScreenState extends State<NetScreen> {
  List<NetRow>? _rows;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await NetGate.instance.rows();
    if (mounted) setState(() => _rows = l);
  }

  static String _day(String day) {
    final d = DateTime.parse(day), n = DateTime.now();
    final ago = DateTime.utc(
      n.year,
      n.month,
      n.day,
    ).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
    return switch (ago) {
      0 => 'Сегодня',
      1 => 'Вчера',
      _ => DateFormat('d MMMM', 'ru').format(d),
    };
  }

  static String _words(NetRow r) => [
    if (r.n > 0) '${r.n} ${_times(r.n)}',
    if (r.no > 0) 'не пущено: ${r.no}',
    'последний в '
        '${DateFormat('HH:mm').format(DateTime.fromMillisecondsSinceEpoch(r.at))}',
  ].join(' · ');
  static String _times(int n) => manyWord(n, 'раз', 'раза', 'раз');

  @override
  Widget build(BuildContext context) {
    final l = _rows;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Связь с сайтами'),
        actions: [
          IconButton(
            key: const Key('netReload'),
            tooltip: 'Обновить',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
          if (l != null && l.isNotEmpty)
            IconButton(
              key: const Key('netClear'),
              tooltip: 'Очистить список',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                await NetGate.instance.clear();
                await _load();
              },
            ),
        ],
      ),
      body: l == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Text(
                    'Сайты за последние ${NetGate.days} дней. Список хранится '
                    'зашифрованным, как заметки, и никуда не отправляется.\n\n'
                    'Сайт, открытый во встроенном окне, показан сам; рекламу '
                    'и счётчики на его странице приложение не видит.',
                  ),
                ),
                if (l.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Пока никуда.',
                      key: Key('netEmpty'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                for (final (i, r) in l.indexed) ...[
                  if (i == 0 || l[i - 1].day != r.day)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
                      child: Text(
                        _day(r.day),
                        style: TextStyle(color: context.accent),
                      ),
                    ),
                  ListTile(
                    key: Key('net_${r.day}_${r.host}'),
                    leading: Icon(r.n > 0 ? Icons.public : Icons.public_off),
                    title: Text(r.host),
                    subtitle: Text('${netWhy(r.host)}\n${_words(r)}'),
                    isThreeLine: true,
                  ),
                ],
              ],
            ),
    );
  }
}
