/// A moment typed by digits, as on a calculator.
library;

import 'package:material_ui/material_ui.dart';

import '../ui/theme.dart';

/// «1:02,35», «62.35» or «5» in hundredths of a second; null when it is
/// not a time.
int? parseFine(String s) {
  final m = RegExp(r'^(?:(\d{1,3}):)?(\d{1,5})?(?:[.,](\d{0,2}))?$')
      .firstMatch(s.trim());
  if (m == null || s.trim().isEmpty) return null;
  if (m[1] == null && m[2] == null && (m[3] ?? '').isEmpty) return null;
  final sec = int.parse(m[2] ?? '0');
  if (m[1] != null && sec > 59) return null;
  return (int.parse(m[1] ?? '0') * 60 + sec) * 100 +
      int.parse((m[3] ?? '').padRight(2, '0'));
}

/// Asks for a time; [now] stands there until the first digit. [wrong] says
/// why a time will not do, or null.
Future<int?> askTime(
  BuildContext context, {
  required String title,
  required String now,
  required String? Function(int hundredths) wrong,
}) => showModalBottomSheet<int>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _Pad(title: title, now: now, wrong: wrong),
);

class _Pad extends StatefulWidget {
  final String title, now;
  final String? Function(int) wrong;
  const _Pad({required this.title, required this.now, required this.wrong});

  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> {
  late String _s = widget.now;
  bool _fresh = true;

  void _type(String c) => setState(() {
    if (_fresh) _s = '';
    _fresh = false;
    if (c == ':' && (_s.isEmpty || _s.contains(RegExp('[:.]')))) return;
    if (c == '.' && _s.contains('.')) return;
    if (_s.length < 9) _s += c;
  });

  void _back() => setState(() {
    _fresh = false;
    if (_s.isNotEmpty) _s = _s.substring(0, _s.length - 1);
  });

  @override
  Widget build(BuildContext context) {
    final t = parseFine(_s);
    final wrong = t == null
        ? (_s.isEmpty ? '' : 'Так время не пишут: нужно 1:05.90 или 65.9')
        : widget.wrong(t);
    void done() => Navigator.pop(context, t);
    Widget key(String c) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: SizedBox(
          height: 54,
          child: FilledButton.tonal(
            key: Key('pad_$c'),
            onPressed: () => c == '⌫' ? _back() : _type(c),
            child: c == '⌫'
                ? const Icon(Icons.backspace_outlined)
                : Text(c, style: const TextStyle(fontSize: 22)),
          ),
        ),
      ),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title),
            const SizedBox(height: 6),
            Text(
              _s.isEmpty ? '0' : _s,
              key: const Key('padShown'),
              style: TextStyle(
                fontSize: 34,
                color: _fresh ? Theme.of(context).hintColor : context.accent,
              ),
            ),
            SizedBox(
              height: 22,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  wrong ?? '',
                  key: const Key('padWrong'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
            for (final row in const ['123', '456', '789'])
              Row(children: [for (final c in row.split('')) key(c)]),
            Row(children: [key(':'), key('0'), key('.')]),
            Row(
              children: [
                key('⌫'),
                Expanded(
                  flex: 2,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: SizedBox(
                      height: 54,
                      child: FilledButton(
                        key: const Key('padDone'),
                        onPressed: t == null || wrong != null ? null : done,
                        child: const Text('ГОТОВО'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
