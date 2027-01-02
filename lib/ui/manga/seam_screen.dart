import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../data/strip_scenes.dart';
import '../../services/strip_maker.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/picture_file.dart';

/// «Тут косяк»: the places a new cutting is cut at, put right by hand.
/// [page] and [into] (share of its height): where the finger was; none: goes
/// over the doubtful places.
Future<void> openSeams(
  BuildContext context,
  Node n,
  String tryId, {
  int? page,
  double into = 0,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) =>
        SeamScreen(nodeId: n.id, tryId: tryId, page: page, into: into),
  ),
);

class SeamScreen extends StatefulWidget {
  final String nodeId, tryId;
  final int? page;
  final double into;
  const SeamScreen({
    super.key,
    required this.nodeId,
    required this.tryId,
    this.page,
    this.into = 0,
  });

  @override
  State<SeamScreen> createState() => _SeamScreenState();
}

class _SeamScreenState extends State<SeamScreen> {
  late final _vault = context.vault;
  late final _services = context.services;
  late final _job = SceneMaker.of(_vault);

  StripSheet? _sheet;
  PageZip? _zip;
  List<ZipEntry> _pages = const [];
  late SceneTry _try;
  String _oldId = '';

  /// Where it is cut, and which of these were looked at here.
  final _cuts = <int>[];
  final _seen = <int>{};
  List<int> _was = const [];

  /// The doubtful ones are gone over; otherwise all.
  List<int> _doubt = const [];
  int _at = 0;

  double _share = 0;
  String? _error;

  /// The rows shown: [_top] and how many.
  int _top = 0, _rows = 0;
  Uint8List? _shown;

  /// The rows [_shown] was made of: the view may have moved on since.
  int _shownTop = 0, _shownRows = 0;
  int _turn = 0;
  Size _box = Size.zero;

  /// Better places tried here one after another.
  List<int> _offers = const [];
  int _offer = 0;

  final _near = <int, Uint8List>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_open()));
  }

  Future<void> _open() async {
    try {
      final n = _vault.get(widget.nodeId);
      final all = n == null ? const <Chapter>[] : chaptersOf(n);
      final c = all.where((c) => c.id == widget.tryId).firstOrNull;
      final old = all.where((o) => o.id == c?.of).firstOrNull;
      final t = n == null ? null : tryOf(n, widget.tryId);
      if (old == null || old.away || t == null) {
        throw const FormatException('новой обрезки уже нет');
      }
      final rows = await stripRowsOf(
        _vault,
        _services,
        old,
        progress: (i, of) {
          if (mounted) setState(() => _share = (i + 1) / of);
        },
        stopped: () => !mounted,
      );
      if (rows == null || !mounted) return;
      _zip = await PageZip.open(sealed(_vault, old.att));
      if (!mounted) return;
      final sheet = StripSheet(rows);
      setState(() {
        _pages = _zip!.pages();
        _try = t;
        _oldId = old.id;
        _cuts.addAll(t.cuts);
        _was = [...t.cuts];
        _doubt = [
          for (final i in t.doubt)
            if (i < t.cuts.length) t.cuts[i],
        ];
        _sheet = sheet;
        final page = widget.page;
        if (page == null) {
          if (_doubt.isNotEmpty) _at = math.max(0, _cuts.indexOf(_doubt.first));
        } else {
          final (p, row) = t.oldPlace(
            page,
            widget.into * t.pages[page.clamp(0, t.pages.length - 1)].height,
          );
          _begin(sheet.rowOf(p, row));
        }
      });
      _look();
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = 'Не открылось: ${e is FormatException ? e.message : e}',
      );
    }
  }

  /// The cut by row [y]; far from all of them one more is offered.
  void _begin(int y) {
    final s = _sheet!;
    if (_cuts.isNotEmpty) {
      var best = 0;
      for (var i = 1; i < _cuts.length; i++) {
        if ((_cuts[i] - y).abs() < (_cuts[best] - y).abs()) best = i;
      }
      _at = best;
      if ((_cuts[best] - y).abs() < s.width * 1.2) return;
      // No line is put through a picture unasked.
      if (!s.quiet(y) &&
          !s.placesNear(y).any((x) => (x - y).abs() < s.width * 0.8)) {
        return;
      }
    }
    _add(y);
  }

  void _add(int y) {
    final s = _sheet!;
    final near = [
      for (final x in s.placesNear(y))
        if ((x - y).abs() < s.width * 0.8) x,
    ];
    final to = s.quiet(y) ? y : near.firstOrNull ?? y;
    final at = to.clamp(1, s.length - 1);
    if (!_cuts.contains(at)) {
      _cuts
        ..add(at)
        ..sort();
    }
    _at = _cuts.indexOf(at);
  }

  /// Fetches the rows around the cut as they are in the file.
  void _look() {
    final s = _sheet;
    if (s == null || _box.isEmpty || _cuts.isEmpty) return;
    _seen.add(_cuts[_at]);
    _rows = math.min(s.length, (_box.height / _box.width * s.width).round());
    _top = (_cuts[_at] - _rows ~/ 2).clamp(0, s.length - _rows);
    unawaited(_fetch(s, ++_turn));
  }

  Future<void> _fetch(StripSheet s, int turn) async {
    final (top, rows) = (_top, _rows);
    File? f;
    try {
      f = File('${(await _services.tempDir()).path}/seam_${newId()}.jpg');
      await writeScene(_services, s.partsOf(top, top + rows), s.width, (
        p,
      ) async {
        _near.removeWhere((k, _) => (k - p).abs() > 2);
        return _near[p] ??= await _zip!.read(_pages[p]);
      }, f);
      final b = await f.readAsBytes();
      if (mounted && turn == _turn) {
        setState(() {
          _shown = b;
          _shownTop = top;
          _shownRows = rows;
        });
      }
    } catch (e) {
      if (mounted && turn == _turn) {
        setState(() => _error = 'Это место не открылось: $e');
      }
    } finally {
      if (f != null && await f.exists()) await f.delete();
    }
  }

  void _go(int to) => setState(() {
    _at = to;
    _shown = null;
    _offers = const [];
    _look();
  });

  /// The line is put at row [y]; between its neighbours it stays.
  void _put(int y, {bool look = false}) {
    final s = _sheet!;
    final low = _at == 0 ? 0 : _cuts[_at - 1];
    final high = _at == _cuts.length - 1 ? s.length : _cuts[_at + 1];
    final gap = math.min(20, (high - low) ~/ 4);
    setState(() {
      _cuts[_at] = y.clamp(low + gap, math.max(low + gap, high - gap));
      if (look) _look();
    });
  }

  void _dropped() {
    final s = _sheet!;
    _put(s.snap(_cuts[_at]));
    _seen.add(_cuts[_at]);
    final y = _cuts[_at] - _top;
    // By the edge more is to be seen behind it.
    if (y < _rows * 0.15 && _top > 0 ||
        y > _rows * 0.85 && _top + _rows < s.length) {
      setState(_look);
    }
  }

  void _better() {
    final s = _sheet!;
    if (_offers.isEmpty) {
      final low = _at == 0 ? 0 : _cuts[_at - 1];
      final high = _at == _cuts.length - 1 ? s.length : _cuts[_at + 1];
      _offers = [
        for (final y in s.placesNear(_cuts[_at]))
          if (y > low + 20 && y < high - 20) y,
      ];
      _offer = 0;
    }
    if (_offers.isEmpty) {
      return showSnack(
        context,
        'Рядом нет пустого места. Подвиньте линию пальцем или нажмите '
        '«Не резать»',
      );
    }
    final to = _offers[_offer++ % _offers.length];
    _put(to, look: true);
  }

  void _join() {
    final s = _sheet!;
    final low = _at == 0 ? 0 : _cuts[_at - 1];
    final high = _at == _cuts.length - 1 ? s.length : _cuts[_at + 1];
    if (high - low > s.tallest) {
      return showSnack(
        context,
        'Одной страницей выйдет слишком длинно. Подвиньте линию',
      );
    }
    setState(() {
      _cuts.removeAt(_at);
      _offers = const [];
      _shown = null;
      _at = math.max(0, math.min(_at, _cuts.length - 1));
      _look();
    });
    showSnack(context, 'Здесь страницы соединятся');
  }

  bool get _changed {
    if (_cuts.length != _was.length) return true;
    for (var i = 0; i < _cuts.length; i++) {
      if (_cuts[i] != _was[i]) return true;
    }
    return false;
  }

  Future<void> _done() async {
    final n = _vault.get(widget.nodeId);
    if (n == null) return Navigator.pop(context);
    if (!_changed) {
      await markFine(_vault, n, widget.tryId, _seen);
      _job.changed();
    } else {
      if (_job.taskOf(n) != null) {
        return showSnack(context, 'Глава ещё собирается, подождите');
      }
      unawaited(
        _job.run(
          _services,
          n,
          [_oldId],
          _try.way,
          at: [..._cuts],
          fine: {..._try.fine, ..._seen},
        ),
      );
      Toasts.instance.show('Исправляю, остальные страницы не трогаю');
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = _sheet;
    final left = [
      for (final d in _doubt)
        if (_cuts.contains(d) && !_seen.contains(d)) d,
    ];
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        if (await confirm(
              context,
              'Не сохранять исправления?',
              ok: 'НЕ СОХРАНЯТЬ',
            ) &&
            context.mounted) {
          setState(
            () => _cuts
              ..clear()
              ..addAll(_was),
          );
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            s == null || _cuts.isEmpty
                ? 'Где резать'
                : '${_at + 1} из ${_cuts.length}',
          ),
          actions: [
            if (s != null) ...[
              IconButton(
                key: const Key('seamBack'),
                tooltip: 'Предыдущий разрез',
                icon: const Icon(Icons.keyboard_arrow_up),
                onPressed: _at == 0 ? null : () => _go(_at - 1),
              ),
              IconButton(
                key: const Key('seamOn'),
                tooltip: 'Следующий разрез',
                icon: const Icon(Icons.keyboard_arrow_down),
                onPressed: _at >= _cuts.length - 1 ? null : () => _go(_at + 1),
              ),
              TextButton(
                key: const Key('seamDone'),
                onPressed: () => unawaited(_done()),
                child: const Text('ГОТОВО'),
              ),
            ],
          ],
        ),
        body: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              )
            : s == null
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: LinearProgressIndicator(
                  value: _share == 0 ? null : _share,
                ),
              )
            : _cuts.isEmpty
            ? Center(
                child: FilledButton(
                  key: const Key('seamFirst'),
                  onPressed: () => setState(() {
                    _add(s.length ~/ 2);
                    _look();
                  }),
                  child: const Text('РАЗРЕЗАТЬ'),
                ),
              )
            : Column(
                children: [
                  Expanded(child: LayoutBuilder(builder: _picture)),
                  _said(s),
                ],
              ),
        bottomNavigationBar: s == null || _cuts.isEmpty || _error != null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    children: [
                      FilledButton.tonal(
                        key: const Key('seamBetter'),
                        onPressed: _better,
                        child: const Text('Найти лучше'),
                      ),
                      OutlinedButton(
                        key: const Key('seamJoin'),
                        onPressed: _join,
                        child: const Text('Не резать'),
                      ),
                      OutlinedButton(
                        key: const Key('seamAdd'),
                        onPressed: () => setState(() {
                          _offers = const [];
                          _add(
                            math.min(
                              s.length - 1,
                              _cuts[_at] + (s.width * 0.8).round(),
                            ),
                          );
                          _look();
                        }),
                        child: const Text('Ещё разрез'),
                      ),
                      if (left.isNotEmpty)
                        FilledButton(
                          key: const Key('seamNextDoubt'),
                          onPressed: () => _go(_cuts.indexOf(left.first)),
                          child: Text('Сомнительные: ${left.length}'),
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _said(StripSheet s) {
    final good = s.quiet(_cuts[_at]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      // Always two lines: the picture must not jump under the finger.
      child: SizedBox(
        height: 42,
        child: Center(
          child: Text(
            good
                ? 'Пустое место, рисунок цел. Линию можно двигать пальцем'
                : 'Линия идёт по рисунку. Подвиньте её пальцем',
            key: const Key('seamSaid'),
            textAlign: TextAlign.center,
            style: TextStyle(color: good ? NColors.textDim : NColors.danger),
          ),
        ),
      ),
    );
  }

  Widget _picture(BuildContext context, BoxConstraints box) {
    if (_box != box.biggest) {
      _box = box.biggest;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(_look);
      });
    }
    if (_rows == 0) return const SizedBox.expand();
    final each = box.maxWidth / _sheet!.width;
    final y = (_cuts[_at] - _top) * each;
    final good = _sheet!.quiet(_cuts[_at]);
    final color = good ? context.accent : NColors.danger;
    // The other cuts in sight, thin.
    final other = [
      for (final (i, c) in _cuts.indexed)
        if (i != _at && c > _top && c < _top + _rows) (c - _top) * each,
    ];
    return GestureDetector(
      key: const Key('seamPicture'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => _offers = const [],
      onVerticalDragUpdate: (d) =>
          _put(_cuts[_at] + (d.primaryDelta! / each).round()),
      onVerticalDragEnd: (_) {
        unawaited(HapticFeedback.selectionClick());
        _dropped();
      },
      child: ClipRect(
        child: Stack(
          children: [
            const Positioned.fill(child: ColoredBox(color: Colors.black)),
            if (_shown case final b?)
              Positioned(
                left: 0,
                right: 0,
                top: (_shownTop - _top) * each,
                height: _shownRows * each,
                child: pictureOf(b, fit: BoxFit.fill, gaplessPlayback: true),
              )
            else
              const Center(child: CircularProgressIndicator()),
            for (final o in other)
              Positioned(
                left: 0,
                right: 0,
                top: o,
                child: Container(
                  height: 1,
                  color: context.accent.withValues(alpha: 0.5),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              top: y - 1.5,
              child: Container(
                key: const Key('seamLine'),
                height: 3,
                color: color,
              ),
            ),
            Positioned(
              right: 8,
              top: y - 20,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: const Icon(Icons.unfold_more, color: Colors.black),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
