/// A colour of highlighting: its name and how it looks, for all books.
library;

import 'package:material_ui/material_ui.dart';

import '../../data/story.dart';
import '../app_scope.dart';
import '../theme.dart';

/// Changes the colour [at], or adds one (null).
Future<void> editMarkKind(BuildContext context, int? at) =>
    showDialog<void>(context: context, builder: (_) => _KindDialog(at));

class _KindDialog extends StatefulWidget {
  final int? at;
  const _KindDialog(this.at);

  @override
  State<_KindDialog> createState() => _KindDialogState();
}

class _KindDialogState extends State<_KindDialog> {
  late final List<MarkKind> _all = markKindsOf(
    context.app.settings.views[markKindsKey],
  );
  late final _was = widget.at == null ? null : _all[widget.at!];
  late final _name = TextEditingController(text: _was?.name);

  static const _offered = [
    0xFFFF8A65, 0xFFE57373, 0xFFBA68C8, 0xFF9575CD, //
    0xFF4DD0E1, 0xFF4DB6AC, 0xFFDCE775, 0xFFA1887F,
  ];
  bool _taken(int c) => _all.any((k) => k.color == c);
  late int _color =
      _was?.color ?? _offered.where((c) => !_taken(c)).firstOrNull ?? _of(200);

  static int _of(double hue) =>
      HSVColor.fromAHSV(1, hue, 0.6, 0.95).toColor().toARGB32();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _keep(List<MarkKind> list) {
    context.app.keepView(markKindsKey, markKindsJson(list));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final at = widget.at;
    final twice = at == null && _taken(_color);
    return AlertDialog(
      key: const Key('kindDialog'),
      title: Text(at == null ? 'Свой цвет' : 'Цвет выделения'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.circle, color: Color(_color), size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const Key('kindName'),
                    controller: _name,
                    maxLength: 24,
                    decoration: const InputDecoration(
                      labelText: 'Что им отмечаете',
                      hintText: 'смешное, важное…',
                      counterText: '',
                    ),
                  ),
                ),
              ],
            ),
            // The marks made with it are of this very colour.
            if (at == null) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 4,
                children: [
                  for (final c in _offered)
                    if (!_taken(c))
                      IconButton(
                        key: Key('kindColor_$c'),
                        isSelected: c == _color,
                        icon: Icon(Icons.circle, color: Color(c), size: 30),
                        onPressed: () => setState(() => _color = c),
                      ),
                ],
              ),
              Row(
                children: [
                  const Text('Оттенок'),
                  Expanded(
                    child: Slider(
                      key: const Key('kindHue'),
                      value: HSVColor.fromColor(Color(_color)).hue
                          .clamp(0, 359),
                      max: 359,
                      activeColor: Color(_color),
                      onChanged: (h) => setState(() => _color = _of(h)),
                    ),
                  ),
                ],
              ),
              if (twice)
                Text(
                  'Такой цвет уже есть',
                  style: TextStyle(color: NColors.danger),
                ),
            ],
          ],
        ),
      ),
      actions: [
        if (at != null && _all.length > 1)
          TextButton(
            key: const Key('kindDrop'),
            onPressed: () => _keep([..._all]..removeAt(at)),
            child: const Text('УБРАТЬ'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('kindKeep'),
          onPressed: twice
              ? null
              : () {
                  final k = (color: _color, name: _name.text.trim());
                  _keep([
                    for (final (i, x) in _all.indexed) i == at ? k : x,
                    if (at == null) k,
                  ]);
                },
          child: const Text('СОХРАНИТЬ'),
        ),
      ],
    );
  }
}
