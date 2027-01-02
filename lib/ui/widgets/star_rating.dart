import 'package:material_ui/material_ui.dart';

import '../theme.dart';

const _topColor = Color(0xFFFF8A3D);

/// Words for a 10-point score, as on Shikimori / MAL.
String ratingWord(int r) => switch (r) {
  11 => 'Выше шедевра',
  10 => 'Шедевр',
  9 => 'Великолепно',
  8 => 'Очень хорошо',
  7 => 'Хорошо',
  6 => 'Неплохо',
  5 => 'Средне',
  4 => 'Так себе',
  3 => 'Плохо',
  2 => 'Ужасно',
  1 => 'Хуже некуда',
  _ => '',
};

/// Ten stars: tap one, or slide a finger along them. Tapping the current
/// value clears it. Each star has the key `<keyPrefix><n>`. With [top] one
/// more stands after them, for 11: only a tap gives it, a slide ends at 10.
class StarBar extends StatelessWidget {
  final int value;
  final ValueChanged<int>? onChanged;
  final double size;
  final String keyPrefix;
  final bool top;
  const StarBar({
    super.key,
    required this.value,
    required this.onChanged,
    this.size = 26,
    this.keyPrefix = 'rate_',
    this.top = false,
  });

  @override
  Widget build(BuildContext context) {
    final on = onChanged;
    final more = top && (on != null || value > 10);
    // No LayoutBuilder: dialogs measure their content first.
    int at(double x) {
      final w = context.size?.width ?? 1;
      return (x / w * (more ? 11 : 10)).ceil().clamp(1, 10);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: on == null
          ? null
          : (d) => on(at(d.localPosition.dx)),
      onHorizontalDragUpdate: on == null
          ? null
          : (d) {
              final v = at(d.localPosition.dx);
              if (v != value) on(v);
            },
      child: Row(
        children: [
          for (var i = 1; i <= 10; i++)
            Expanded(
              child: GestureDetector(
                key: Key('$keyPrefix$i'),
                behavior: HitTestBehavior.opaque,
                onTap: on == null ? null : () => on(value == i ? 0 : i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Icon(
                    i <= value ? Icons.star_rounded : Icons.star_border_rounded,
                    color: i <= value
                        ? (value > 10 ? _topColor : NColors.yellow)
                        : NColors.textDim.withValues(alpha: 0.6),
                    size: size,
                  ),
                ),
              ),
            ),
          if (more)
            Expanded(
              child: GestureDetector(
                key: Key('${keyPrefix}11'),
                behavior: HitTestBehavior.opaque,
                onTap: on == null ? null : () => on(value == 11 ? 0 : 11),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Icon(
                    Icons.auto_awesome,
                    semanticLabel: 'Оценка 11',
                    color: value > 10 ? _topColor : NColors.textDim,
                    size: size * 0.8,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// "9 Великолепно" — the score in big digits with its word.
class RatingLabel extends StatelessWidget {
  final int value;
  final double size;
  final String empty;
  const RatingLabel({
    super.key,
    required this.value,
    this.size = 28,
    this.empty = 'Без оценки',
  });

  @override
  Widget build(BuildContext context) {
    if (value == 0) {
      return Text(empty, style: TextStyle(color: NColors.textDim));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '$value',
          style: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w700,
            color: value > 10 ? _topColor : NColors.yellow,
          ),
        ),
        const SizedBox(width: 6),
        Text(ratingWord(value), style: TextStyle(fontSize: size * 0.55)),
      ],
    );
  }
}

/// Bottom sheet to score something (a season, a title): big number, word,
/// stars. Returns the new value, or null when closed.
Future<int?> pickRating(
  BuildContext context, {
  required String title,
  required int value,
  String? subtitle,
  bool top = false,
}) => showModalBottomSheet<int>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) =>
      _RatingSheet(title: title, subtitle: subtitle, value: value, top: top),
);

class _RatingSheet extends StatefulWidget {
  final String title;
  final String? subtitle;
  final int value;
  final bool top;
  const _RatingSheet({
    required this.title,
    this.subtitle,
    required this.value,
    required this.top,
  });

  @override
  State<_RatingSheet> createState() => _RatingSheetState();
}

class _RatingSheetState extends State<_RatingSheet> {
  late int _v = widget.value;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: const TextStyle(fontSize: 17)),
            if (widget.subtitle != null)
              Text(
                widget.subtitle!,
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            const SizedBox(height: 12),
            Center(child: RatingLabel(value: _v, size: 40)),
            const SizedBox(height: 6),
            StarBar(
              value: _v,
              size: 30,
              keyPrefix: 'sheetRate_',
              top: widget.top,
              onChanged: (v) => setState(() => _v = v),
            ),
            Text(
              'Веди пальцем по звёздам · касание той же — убрать'
              '${widget.top ? '\nПоследняя — 11: лучше любой десятки, в средних считается как 10' : ''}',
              textAlign: TextAlign.center,
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('sheetRateOk'),
              onPressed: () => Navigator.pop(context, _v),
              child: const Text('Готово'),
            ),
          ],
        ),
      ),
    ),
  );
}
