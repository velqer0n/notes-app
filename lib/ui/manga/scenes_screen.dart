import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_fix.dart' show oldPagesBack, oldPagesOf;
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../data/story.dart' show manyWord;
import '../../data/strip_scenes.dart';
import '../../services/strip_maker.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'manga_look.dart' show stripOf;

/// The chapters of [n] read as one strip and kept on the phone.
List<Chapter> stripChapters(Node n, [Iterable<Chapter>? of]) => [
  for (final c in of ?? chaptersOf(n))
    if (!c.away && c.pages > 1 && (stripOf(n) ?? c.strip)) c,
];

/// Shows how the pages of a strip are cut and cuts them between pictures.
Future<void> openScenes(BuildContext context, Node n, List<Chapter> l) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ScenesScreen(n.id, [for (final c in l) c.id]),
      ),
    );

class ScenesScreen extends StatefulWidget {
  final String nodeId;
  final List<String> chapters;
  const ScenesScreen(this.nodeId, this.chapters, {super.key});

  @override
  State<ScenesScreen> createState() => _ScenesScreenState();
}

class _ScenesScreenState extends State<ScenesScreen> {
  late final _vault = context.vault;
  late final _services = context.services;
  late final _job = SceneMaker.of(_vault);

  /// The one shown as an example.
  late String _shown = widget.chapters.first;
  SceneMode _mode = SceneMode.seams;
  bool _tight = false, _auto = false, _ready = false;

  int _turn = 0;
  double _share = 0;
  String? _error;
  List<StripRows>? _rows;
  final _small = <ui.Image>[];
  ScenePlan? _plan;

  Node? get _node => _vault.isDisposed ? null : _vault.get(widget.nodeId);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    final n = _node;
    if (n != null && autoScenesOf(n) != null) {
      final a = autoScenesOf(n)!;
      _auto = true;
      _mode = a.way.mode;
      _tight = a.way.tight;
    }
    unawaited(_look());
  }

  @override
  void dispose() {
    _turn++;
    _forget();
    super.dispose();
  }

  void _forget() {
    for (final i in _small) {
      i.dispose();
    }
    _small.clear();
  }

  Future<void> _look() async {
    final turn = ++_turn;
    setState(() {
      _forget();
      _rows = null;
      _plan = null;
      _error = null;
      _share = 0;
    });
    final rows = <StripRows>[];
    final small = <ui.Image>[];
    var kept = false;
    try {
      final n = _node;
      final c = n == null
          ? null
          : chaptersOf(n).where((c) => c.id == _shown).firstOrNull;
      if (c == null || c.away) throw const FormatException('главы уже нет');
      final zip = await PageZip.open(sealed(_vault, c.att));
      final list = zip.pages();
      for (final (i, e) in list.indexed) {
        final x = await lookAtStrip(_services, await zip.read(e));
        if (!mounted || turn != _turn) return;
        if (x == null) {
          throw FormatException('страница ${i + 1} не открывается');
        }
        rows.add(x.rows);
        small.add(await _picture(x.small, smallWide, x.smallHeight));
        if (!mounted || turn != _turn) return;
        setState(() => _share = (i + 1) / list.length);
      }
      if (rows.isEmpty) throw const FormatException('в главе нет страниц');
      kept = true;
      setState(() {
        _rows = rows;
        _small.addAll(small);
        _again();
      });
    } catch (e) {
      if (!mounted || turn != _turn) return;
      setState(
        () => _error =
            'Глава не разобралась: ${e is FormatException ? e.message : e}',
      );
    } finally {
      if (!kept) {
        for (final i in small) {
          i.dispose();
        }
      }
    }
  }

  static Future<ui.Image> _picture(Uint8List rgba, int w, int h) {
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, c.complete);
    return c.future;
  }

  SceneWay get _way => SceneWay(_mode, tight: _tight);

  void _again() {
    if (_rows case final l?) _plan = _way.plan(l);
  }

  Future<void> _go() async {
    final n = _node;
    if (n == null) return;
    final ids = widget.chapters;
    await setAutoScenes(
      _vault,
      n,
      _auto ? AutoScenes(_way, {for (final c in chaptersOf(n)) c.id}) : null,
    );
    if (!mounted) return;
    unawaited(_job.run(_services, n, ids, _way, looked: {_shown: ?_rows}));
    Toasts.instance.show('Собираю в фоне. Скажу, когда готово');
    Navigator.pop(context);
  }

  Future<void> _back(List<String> ids) async {
    final n = _node;
    if (n == null) return;
    if (!await confirm(
      context,
      'Вернуть прежние страницы?',
      message:
          'Страницы станут такими, какими были до первого изменения'
          '${ids.length > 1 ? '. Глав: ${ids.length}' : ''}',
      ok: 'ВЕРНУТЬ',
    )) {
      return;
    }
    var done = 0;
    for (final id in ids) {
      final now = _node;
      if (now == null) break;
      if (await oldPagesBack(_vault, now, id)) done++;
    }
    _job.changed();
    Toasts.instance.show(
      done == ids.length ? 'Прежние страницы на месте' : 'Вернулось: $done',
    );
    if (mounted) await _look();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_job, _vault]),
    builder: (context, _) {
      final n = _node;
      if (n == null) return const Scaffold();
      final here = [
        for (final c in chaptersOf(n))
          if (widget.chapters.contains(c.id)) c,
      ];
      final plan = _plan, rows = _rows;
      final busy = _job.taskOf(n) != null;
      final old = [
        for (final id in widget.chapters)
          if (oldPagesOf(n).containsKey(id)) id,
      ];
      final idle =
          plan != null &&
          here.length == 1 &&
          plan.pages.length == rows!.length &&
          [for (var i = 0; i < rows.length; i++) plan.same(i, rows)]
              .every((x) => x != null);
      return Scaffold(
        appBar: AppBar(title: const Text('Кадры целиком')),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (here.length > 1)
              ListTile(
                title: Text(
                  'Выбрано: ${here.length} '
                  '${manyWord(here.length, 'глава', 'главы', 'глав')}',
                ),
                subtitle: DropdownButton<String>(
                  key: const Key('scenesChapter'),
                  isExpanded: true,
                  value: _shown,
                  items: [
                    for (final c in here)
                      DropdownMenuItem(
                        value: c.id,
                        child: Text(
                          'Пример: ${c.label}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    _shown = v!;
                    unawaited(_look());
                  },
                ),
              ),
            if (_error case final e?)
              Padding(padding: const EdgeInsets.all(16), child: Text(e))
            else if (plan == null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    const Text('Ищу, где кончаются кадры…'),
                    LinearProgressIndicator(value: _share == 0 ? null : _share),
                  ],
                ),
              )
            else ...[
              Padding(
                key: const Key('scenesFound'),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  plan.bad.isEmpty
                      ? 'Разрезанных кадров нет'
                      : 'Разрезано кадров: ${plan.bad.length} из '
                            '${rows!.length - 1} '
                            '${manyWord(rows.length - 1, 'стыка', 'стыков', 'стыков')}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (plan.bad.isNotEmpty) ...[
                const _Said('Слева как сейчас, справа как станет'),
                SizedBox(
                  height: 210,
                  child: ListView.separated(
                    key: const Key('scenesSeams'),
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: plan.bad.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 16),
                    itemBuilder: (_, i) => _seam(plan.bad[i]),
                  ),
                ),
              ],
            ],
            const SizedBox(height: 8),
            RadioGroup<SceneMode>(
              groupValue: _mode,
              onChanged: (m) => setState(() {
                _mode = m!;
                _again();
              }),
              child: Column(
                children: [
                  RadioListTile(
                    key: const Key('scenesSeamsMode'),
                    value: SceneMode.seams,
                    title: const Text('Исправить разрезы'),
                    subtitle: const Text(
                      'Страницы почти те же, но кончаются между кадрами. '
                      'Для чтения лентой',
                    ),
                  ),
                  RadioListTile(
                    key: const Key('scenesEachMode'),
                    value: SceneMode.scenes,
                    title: const Text('Каждый кадр отдельно'),
                    subtitle: const Text(
                      'Один кадр с его репликами на страницу. Удобно '
                      'рассматривать, сохранять и листать',
                    ),
                  ),
                ],
              ),
            ),
            if (plan != null) ...[
              const _Said('Страницы после сборки'),
              SizedBox(
                height: 230,
                child: ListView.separated(
                  key: const Key('scenesPages'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: plan.pages.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => _page(plan, i),
                ),
              ),
            ],
            SwitchListTile(
              key: const Key('scenesTight'),
              title: const Text('Сократить большие пустоты'),
              subtitle: Text(
                _tight && plan != null && plan.total > 0
                    ? 'Глава станет короче на '
                          '${plan.dropped * 100 ~/ plan.total}%'
                    : 'Меньше листать между кадрами. Рисунок не трогается',
              ),
              value: _tight,
              onChanged: (v) => setState(() {
                _tight = v;
                _again();
              }),
            ),
            SwitchListTile(
              key: const Key('scenesAuto'),
              title: const Text('Новые главы собирать сразу'),
              subtitle: const Text('Те, что добавите в этот комикс потом'),
              value: _auto,
              onChanged: (v) async {
                setState(() => _auto = v);
                // Turned off, it is off without cutting anything.
                if (!v && autoScenesOf(n) != null) {
                  await setAutoScenes(_vault, n, null);
                }
              },
            ),
            if (plan != null && plan.torn > 0)
              _Said(
                'Есть кадры длиннее, чем может быть страница: ${plan.torn}. '
                'Они разделятся там, где меньше нарисовано',
              ),
            const _Said(
              'Прежние страницы сохранятся, их можно вернуть. Пока они '
              'хранятся, глава занимает примерно вдвое больше. Место чтения '
              'и перевод перейдут на новые страницы',
            ),
            if (old.isNotEmpty && !busy)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: TextButton.icon(
                    key: const Key('scenesBack'),
                    icon: const Icon(Icons.undo),
                    label: Text(
                      old.length > 1
                          ? 'Вернуть прежние страницы: '
                                '${old.length} '
                                '${manyWord(old.length, 'глава', 'главы', 'глав')}'
                          : 'Вернуть прежние страницы',
                    ),
                    onPressed: () => _back(old),
                  ),
                ),
              ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              key: const Key('scenesGo'),
              onPressed: busy || plan == null || idle ? null : _go,
              child: Text(
                busy
                    ? 'СОБИРАЕТСЯ…'
                    : idle
                    ? 'ВСЁ УЖЕ ЦЕЛОЕ'
                    : here.length > 1
                    ? 'СОБРАТЬ ВЫБРАННЫЕ ГЛАВЫ'
                    : 'СОБРАТЬ',
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _seam(int i) {
    final a = _small[i], b = _small[i + 1];
    return Row(
      key: Key('scenesSeam_$i'),
      spacing: 6,
      children: [
        for (final apart in [true, false])
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: CustomPaint(
              size: const Size(126, 210),
              painter: _SeamPainter(a, b, apart ? context.accent : null),
            ),
          ),
      ],
    );
  }

  Widget _page(ScenePlan plan, int i) {
    final p = plan.pages[i];
    // A long one is shown whole, only narrower.
    final wide = math.max(24.0, math.min(110.0, 200 * plan.width / p.height));
    return Column(
      children: [
        SizedBox(
          height: 206,
          child: Center(
            child: CustomPaint(
              size: Size(wide, math.min(206, wide * p.height / plan.width)),
              painter: _ScenePainter(p, _rows!, _small),
            ),
          ),
        ),
        Text('${i + 1}', style: TextStyle(fontSize: 12, color: Colors.grey)),
      ],
    );
  }
}

class _Said extends StatelessWidget {
  final String text;
  const _Said(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: Text(text, style: TextStyle(color: Colors.grey)),
  );
}

/// The end of a page over the beginning of the next; [line]: parted, as they
/// are now.
class _SeamPainter extends CustomPainter {
  final ui.Image a, b;
  final Color? line;
  const _SeamPainter(this.a, this.b, this.line);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    canvas.clipRect(Offset.zero & size);
    final gap = line == null ? 0.0 : 5.0;
    final half = size.height / 2;
    final paint = Paint()
      ..isAntiAlias = false
      ..filterQuality = FilterQuality.medium;
    final ha = a.height * size.width / a.width;
    final hb = b.height * size.width / b.width;
    canvas
      ..drawImageRect(
        a,
        Offset.zero & Size(a.width * 1, a.height * 1),
        // A hair over the seam, else it shows.
        Rect.fromLTWH(0, half - gap - ha, size.width, ha + 0.5),
        paint,
      )
      ..drawImageRect(
        b,
        Offset.zero & Size(b.width * 1, b.height * 1),
        Rect.fromLTWH(0, half + gap, size.width, hb),
        paint,
      );
    if (line case final c?) {
      canvas.drawRect(
        Rect.fromLTRB(0, half - gap, size.width, half + gap),
        Paint()..color = c,
      );
    }
  }

  @override
  bool shouldRepaint(_SeamPainter old) => old.a != a || old.b != b;
}

class _ScenePainter extends CustomPainter {
  final ScenePage page;
  final List<StripRows> rows;
  final List<ui.Image> small;
  const _ScenePainter(this.page, this.rows, this.small);

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.height / page.height;
    final paint = Paint()
      ..isAntiAlias = false
      ..filterQuality = FilterQuality.medium;
    var y = 0.0;
    for (final p in page.parts) {
      final im = small[p.page];
      final s = im.height / rows[p.page].height;
      canvas.drawImageRect(
        im,
        Rect.fromLTWH(0, p.top * s, im.width * 1, p.rows * s),
        Rect.fromLTWH(0, y, size.width, p.height * k + 0.5),
        paint,
      );
      y += p.height * k;
    }
  }

  @override
  bool shouldRepaint(_ScenePainter old) =>
      old.page != page || old.small != small;
}
