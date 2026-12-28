/// What a comparison came to, in plain words.
library;

import 'dart:math' as math;

import '../../data/page_fix.dart';
import '../../data/picture_diff.dart';
import '../widgets/attachments_view.dart' show formatSize;

/// How much lighter: «на 9,2 МБ (35 %)».
String lighterBy(int more, int less) =>
    'на ${formatSize(more - less)} (${((more - less) * 100 / more).round()} %)';

String _px(PageFacts f) => '${f.width} × ${f.height}';

/// The difference of two pictures in plain words. The last line says what
/// to do, when that is clear.
List<String> pictureVerdict(
  PageFacts a,
  PageFacts b,
  PictureDiff? d,
  (String, String) names,
) {
  final (na, nb) = names;
  if (a.broken || b.broken) {
    return [if (a.broken) '$na: ${a.fault}', if (b.broken) '$nb: ${b.fault}'];
  }
  if (d == null) return ['Сравнить не вышло'];
  if (d.same) return ['Это один и тот же файл, байт в байт'];
  if (d.other) return ['Картинки разные'];
  final pa = a.width * a.height, pb = b.width * b.height;
  final heavier = a.bytes >= b.bytes ? na : nb;
  final lighter = a.bytes >= b.bytes ? nb : na;
  final (more, less) = a.bytes >= b.bytes
      ? (a.bytes, b.bytes)
      : (b.bytes, a.bytes);
  final weighs = less < more * 0.93;
  final clear = d.clearer == 1
      ? na
      : d.clearer == 2
      ? nb
      : null;
  return [
    d.shape
        ? 'Картинка похожа, но кадр обрезан по-разному'
        : d.partly
        ? 'Рисунок местами разный: '
              '${math.max(1, (d.share * 100).round())} % картинки'
        : 'Рисунок один и тот же',
    if (d.byLines)
      a.coloured
          ? '$na цветной, $nb чёрно-белый: сравнил по линиям'
          : '$nb цветной, $na чёрно-белый: сравнил по линиям',
    if (pa > pb * 1.1) '$na крупнее: ${_px(a)} против ${_px(b)}',
    if (pb > pa * 1.1) '$nb крупнее: ${_px(b)} против ${_px(a)}',
    if (!d.byLines)
      clear == null
          ? 'По чёткости разницы почти нет'
          : '$clear чётче: мелких деталей больше',
    if (weighs) '$lighter легче ${lighterBy(more, less)}',
    if (d.alike && !d.shape && !d.byLines && weighs)
      clear == null || clear == lighter
          ? '$lighter занимает меньше места, а на вид не хуже'
          : '$heavier лучше на вид, но занимает больше',
  ];
}

/// Pages of two comics laid one against the other.
class PagePair {
  final int? a, b;

  /// Null until it was looked at, or when one does not open.
  PictureDiff? diff;
  bool looked = false;
  PagePair(this.a, this.b);
}

String _span(List<int> l) {
  final out = <String>[];
  for (var i = 0; i < l.length; i++) {
    var j = i;
    while (j + 1 < l.length && l[j + 1] == l[j] + 1) {
      j++;
    }
    out.add(i == j ? '${l[i] + 1}' : '${l[i] + 1}–${l[j] + 1}');
    i = j;
  }
  return out.length > 6 ? '${out.take(6).join(', ')}…' : out.join(', ');
}

double _middle(List<double> l) => l.isEmpty ? 1 : (l..sort())[l.length ~/ 2];

/// The difference of two comics. [bytes]: the whole files.
List<String> comicVerdict(
  List<PagePair> pairs,
  List<PageFacts> a,
  List<PageFacts> b,
  (int, int) bytes,
  (String, String) names,
) {
  final (na, nb) = names;
  final both = [
    for (final p in pairs)
      if (p.a != null && p.b != null) p,
  ];
  final seen = [
    for (final p in both)
      if (p.diff != null) p,
  ];
  // Pages that open and show another thing are not pages of the same comic.
  final kin = [
    for (final p in seen)
      if (!p.diff!.other) p,
  ];
  if (both.isEmpty || (seen.isNotEmpty && kin.length * 3 < seen.length)) {
    return ['Это разные комиксы: одинаковых страниц почти нет'];
  }
  final onlyA = [
    for (final p in pairs)
      if (p.b == null) p.a!,
  ];
  final onlyB = [
    for (final p in pairs)
      if (p.a == null) p.b!,
  ];
  final changed = [
    for (final p in seen)
      if (!p.diff!.same && !p.diff!.alike) p.a!,
  ];
  int broken(List<PageFacts> l) => l.where((f) => f.broken).length;
  // How many times more points the first has, on a usual page.
  final points = _middle([
    for (final p in kin)
      a[p.a!].width * a[p.a!].height / (b[p.b!].width * b[p.b!].height),
  ]);
  final sharper = _middle([
    for (final p in kin)
      if (!p.diff!.byLines) p.diff!.sharper,
  ]);
  // Painted pages against black and white ones.
  final painted = [
    for (final p in kin)
      if (p.diff!.byLines) a[p.a!].coloured ? 1 : -1,
  ].fold(0, (s, x) => s + x);
  final byLines = painted.abs() * 2 > kin.length;
  final exact = kin.isNotEmpty && kin.every((p) => p.diff!.same);
  String usual(List<PageFacts> l) {
    final w = [
      for (final f in l)
        if (f.measured) f.width,
    ]..sort();
    final h = [
      for (final f in l)
        if (f.measured) f.height,
    ]..sort();
    return w.isEmpty ? '' : '${w[w.length ~/ 2]} × ${h[h.length ~/ 2]}';
  }

  final (ba, bb) = bytes;
  final (more, less) = ba >= bb ? (ba, bb) : (bb, ba);
  final heavier = ba >= bb ? na : nb, lighter = ba >= bb ? nb : na;
  final weighs = less < more * 0.93;
  final clear = exact
      ? null
      : sharper > 1.08
      ? na
      : sharper < 1 / 1.08
      ? nb
      : null;
  final whole = onlyA.isEmpty && onlyB.isEmpty;
  final fine = broken(a) == 0 && broken(b) == 0;
  return [
    exact && whole
        ? 'Страницы одни и те же, байт в байт'
        : whole && changed.isEmpty
        ? 'Страницы одни и те же: ${both.length}'
        : 'Комикс один, но не всё совпало',
    if (onlyA.isNotEmpty)
      '$na: страницы, которых нет в другом — ${_span(onlyA)}',
    if (onlyB.isNotEmpty)
      '$nb: страницы, которых нет в другом — ${_span(onlyB)}',
    if (changed.isNotEmpty)
      'Рисунок местами разный (перевод, надписи, обрезка): '
          'стр. ${_span(changed..sort())}',
    if (broken(a) > 0) '$na: испорчено страниц ${broken(a)}',
    if (broken(b) > 0) '$nb: испорчено страниц ${broken(b)}',
    if (byLines)
      painted > 0
          ? '$na цветной, $nb чёрно-белый: сравнил по линиям рисунка'
          : '$nb цветной, $na чёрно-белый: сравнил по линиям рисунка',
    if (points > 1.1) '$na крупнее: обычно ${usual(a)} против ${usual(b)}',
    if (points < 1 / 1.1) '$nb крупнее: обычно ${usual(b)} против ${usual(a)}',
    if (!exact && !byLines)
      clear == null
          ? 'По чёткости разницы почти нет'
          : '$clear чётче: мелких деталей больше',
    if (weighs) '$lighter легче ${lighterBy(more, less)}',
    if (whole && fine && changed.isEmpty && weighs && !byLines)
      clear == null || clear == lighter
          ? '$lighter занимает меньше места, а на вид не хуже'
          : '$heavier лучше на вид, но занимает больше',
  ];
}
