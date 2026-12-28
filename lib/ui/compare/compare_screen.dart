/// «Сравнить»: two photos, videos, comics or files — what is known of each
/// and what exactly differs.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/boxes.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/odd_pictures.dart' show isOddPicture;
import '../../data/page_fix.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../data/picture_diff.dart';
import '../../data/vault.dart';
import '../../services/mp4_info.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../manga/page_info.dart';
import '../manga/pages_screen.dart' show donorPages;
import '../media_add.dart' show kindOfFile;
import '../theme.dart';
import '../widgets/attachments_view.dart'
    show NotePickerDialog, decryptToTemp, formatSize;
import '../widgets/media_grid.dart' show MediaItem;
import 'compare_pictures.dart';
import 'compare_words.dart';

const _names = ('Первый', 'Второй');

enum CompareKind { picture, video, pages, other }

/// One of the two: a file of a note, a chapter, a file of the phone.
class CompareSide {
  final Node? note;
  final Attachment? att;
  final File? file;
  final String name;
  final int size;
  final CompareKind kind;

  /// Its pages are read right from the note.
  final bool chapter;
  const CompareSide._({
    this.note,
    this.att,
    this.file,
    required this.name,
    required this.size,
    required this.kind,
    this.chapter = false,
  });

  static CompareKind _kindOf(AttachmentKind k, String name) => switch (k) {
    AttachmentKind.image =>
      isOddPicture(name) ? CompareKind.other : CompareKind.picture,
    AttachmentKind.video => CompareKind.video,
    _ =>
      looksLikeBox(name) || p.extension(name).toLowerCase() == '.pdf'
          ? CompareKind.pages
          : CompareKind.other,
  };

  factory CompareSide.of(Node n, Attachment a) => CompareSide._(
    note: n,
    att: a,
    name: a.name,
    size: a.size,
    kind: _kindOf(a.kind, a.name),
  );

  static CompareSide? ofChapter(Node n, Chapter c) {
    final a = chapterFile(n, c);
    return a == null
        ? null
        : CompareSide._(
            note: n,
            att: a,
            name: c.label,
            size: a.size,
            kind: CompareKind.pages,
            chapter: true,
          );
  }

  static Future<CompareSide> ofFile(File f) async => CompareSide._(
    file: f,
    name: p.basename(f.path),
    size: await f.length(),
    kind: _kindOf(kindOfFile(f.path), f.path),
  );

  String get where => note?.displayTitle ?? 'файл с телефона';

  Future<ByteSource> bytes(Vault v) async =>
      file != null ? FileSource(file!) : sealed(v, att!.id);

  Future<File> open(BuildContext context) async =>
      file ?? await decryptToTemp(context, att!);
}

/// Everything of [n] that can be compared: chapters first of all.
List<CompareSide> sidesOf(Node n) {
  final chapters = chaptersOf(n);
  final taken = {for (final c in chapters) c.att};
  return [
    for (final c in chapters) ?CompareSide.ofChapter(n, c),
    for (final a in n.attachments)
      if (a.hasBlob && !taken.contains(a.id)) CompareSide.of(n, a),
  ];
}

Future<void> openCompare(
  BuildContext context,
  CompareSide a,
  CompareSide b,
) async {
  if (a.att != null && a.att?.id == b.att?.id) {
    Toasts.instance.show('Это один и тот же файл');
    return;
  }
  final vault = context.vault;
  final actions = [
    if (a.kind == b.kind &&
        (a.kind == CompareKind.picture || a.kind == CompareKind.video) &&
        a.att != null &&
        b.att != null)
      _KeepOne(a, b),
  ];
  PageSource picture(CompareSide s) => s.file != null
      ? PageSource.file(s.file!, s.name)
      : PageSource(s.name, () => vault.readAttachment(s.att!.id));
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => a.kind != b.kind || a.kind == CompareKind.other
          ? _CompareFilesScreen(a, b)
          : switch (a.kind) {
              CompareKind.picture => ComparePicturesScreen(
                pairs: [(picture(a), picture(b))],
                actions: actions,
              ),
              CompareKind.video => _CompareVideosScreen(a, b, actions),
              _ => CompareComicsScreen(a, b),
            },
    ),
  );
}

Future<void> compareMedia(BuildContext context, MediaItem a, MediaItem b) =>
    openCompare(
      context,
      CompareSide.of(a.$1, a.$2),
      CompareSide.of(b.$1, b.$2),
    );

Future<CompareSide?> _pick(
  BuildContext context,
  List<CompareSide> l,
  String title,
) async {
  if (l.length < 2) return l.firstOrNull;
  return showDialog<CompareSide>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      contentPadding: const EdgeInsets.only(top: 12),
      content: SizedBox(
        width: 420,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: l.length,
          itemBuilder: (_, i) => ListTile(
            key: Key('compareSide_$i'),
            title: Text(l[i].name, maxLines: 2),
            subtitle: Text(formatSize(l[i].size)),
            onTap: () => Navigator.pop(c, l[i]),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('ОТМЕНА'),
        ),
      ],
    ),
  );
}

/// The files of two chosen notes: a comic kept twice, the same video.
Future<void> compareNotes(BuildContext context, List<Node> two) async {
  if (two.length != 2) return;
  final got = <CompareSide>[];
  for (final n in two) {
    var l = n.isFolder ? <CompareSide>[] : sidesOf(n);
    // To a chapter only a chapter or a file with pages is of use.
    if (got.isNotEmpty) {
      final alike = [
        for (final s in l)
          if (s.kind == got.first.kind) s,
      ];
      if (alike.isNotEmpty) l = alike;
    } else if (l.any((s) => s.chapter)) {
      l = [
        for (final s in l)
          if (s.chapter) s,
      ];
    }
    if (l.isEmpty) {
      Toasts.instance.show(
        n.isFolder
            ? 'Выберите две заметки, а не папки'
            : 'В «${n.displayTitle}» нет файлов',
      );
      return;
    }
    if (!context.mounted) return;
    final s = await _pick(context, l, 'Что из «${n.displayTitle}»?');
    if (s == null) return;
    got.add(s);
  }
  if (context.mounted) await openCompare(context, got[0], got[1]);
}

/// [a] with another file that is asked for.
Future<void> compareWith(BuildContext context, CompareSide a) async {
  final vault = context.vault;
  final services = context.services;
  final here = [
    if (a.note != null)
      for (final s in sidesOf(a.note!))
        if (s.att?.id != a.att?.id) s,
  ];
  final what = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('С чем сравнить «${a.name}»?')),
            for (final (k, icon, t) in [
              if (here.isNotEmpty)
                ('here', Icons.attach_file, 'С файлом этой же заметки'),
              ('note', Icons.description_outlined, 'С файлом другой заметки'),
              ('phone', Icons.folder_open, 'С файлом на телефоне'),
            ])
              ListTile(
                key: Key('compareFrom_$k'),
                leading: Icon(icon),
                title: Text(t),
                onTap: () => Navigator.pop(c, k),
              ),
          ],
        ),
      ),
    ),
  );
  if (what == null || !context.mounted) return;
  List<CompareSide> alike(List<CompareSide> l) {
    final same = [
      for (final s in l)
        if (s.kind == a.kind) s,
    ];
    return same.isEmpty ? l : same;
  }

  CompareSide? b;
  File? taken;
  if (what == 'here') {
    b = await _pick(context, alike(here), 'Какой файл?');
  } else if (what == 'note') {
    final n = await showDialog<Node>(
      context: context,
      builder: (_) => NotePickerDialog(
        vault: vault,
        exclude: a.note?.id ?? '',
        filter: (n) =>
            !n.isFolder &&
            !vault.isBehindLock(n) &&
            sidesOf(n).any((s) => s.kind == a.kind),
        hint: 'В какой заметке второй файл',
      ),
    );
    if (n == null || !context.mounted) return;
    b = await _pick(context, alike(sidesOf(n)), 'Какой файл?');
  } else {
    taken = (await services.pickFiles()).firstOrNull;
    if (taken != null) b = await CompareSide.ofFile(taken);
  }
  try {
    if (b != null && context.mounted) await openCompare(context, a, b);
  } finally {
    if (taken != null) await services.discardPicked(taken);
  }
}

/// «Оставить один»: the other goes to the trash of files, everywhere the
/// kept one stands instead.
class _KeepOne extends StatelessWidget {
  final CompareSide a, b;
  const _KeepOne(this.a, this.b);

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
    key: const Key('compareKeep'),
    tooltip: 'Оставить один',
    onSelected: (i) async {
      final (keep, lost) = i == 1 ? (a, b) : (b, a);
      final vault = context.vault;
      if (!await confirm(
        context,
        'Оставить ${i == 1 ? 'первый' : 'второй'}?',
        message:
            '«${keep.name}» (${formatSize(keep.size)}) встанет на место '
            'другого во всех заметках. «${lost.name}» '
            '(${formatSize(lost.size)}) ляжет в корзину файлов.',
        ok: 'ОСТАВИТЬ',
      )) {
        return;
      }
      await vault.putBestInstead(lost.att!, (
        keep.note!,
        keep.att!,
      ), exact: false);
      Toasts.instance.show('Оставлен «${keep.name}»');
      if (context.mounted) Navigator.pop(context);
    },
    itemBuilder: (_) => [
      for (final (i, s, t) in [(1, a, 'первый'), (2, b, 'второй')])
        PopupMenuItem(
          key: Key('compareKeep_$i'),
          value: i,
          child: Text('Оставить $t (${formatSize(s.size)})'),
        ),
    ],
  );
}

/// Both side by side: a line of the table is what is known of each.
class _Table extends StatelessWidget {
  final List<(String, String, String)> rows;
  const _Table(this.rows);

  @override
  Widget build(BuildContext context) {
    Widget cell(String t, {bool head = false, bool off = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
      child: Text(
        t.isEmpty ? '—' : t,
        style: TextStyle(
          color: off ? NColors.textDim : null,
          fontWeight: head ? FontWeight.w600 : null,
          fontSize: 13.5,
        ),
      ),
    );
    return Table(
      key: const Key('compareTable'),
      columnWidths: const {
        0: FlexColumnWidth(0.8),
        1: FlexColumnWidth(),
        2: FlexColumnWidth(),
      },
      children: [
        TableRow(
          children: [
            const SizedBox(),
            cell(_names.$1, head: true),
            cell(_names.$2, head: true),
          ],
        ),
        for (final (l, a, b) in rows)
          TableRow(children: [cell(l, off: true), cell(a), cell(b)]),
      ],
    );
  }
}

Widget _verdict(List<String> l) => Column(
  key: const Key('compareWords'),
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (final (i, t) in l.indexed)
      Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text(
          t,
          style: i == 0
              ? const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)
              : null,
        ),
      ),
  ],
);

List<(String, String, String)> _common(CompareSide a, CompareSide b) => [
  ('Файл', a.name, b.name),
  ('Где', a.where, b.where),
  ('Весит', formatSize(a.size), formatSize(b.size)),
];

// ------------------------------------------------------------------- videos

String _long(int us) {
  final s = (us / 1e6).round();
  String two(int x) => '$x'.padLeft(2, '0');
  return s >= 3600
      ? '${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}'
      : '${s ~/ 60}:${two(s % 60)}';
}

class _CompareVideosScreen extends StatefulWidget {
  final CompareSide a, b;
  final List<Widget> actions;
  const _CompareVideosScreen(this.a, this.b, this.actions);

  @override
  State<_CompareVideosScreen> createState() => _CompareVideosScreenState();
}

class _CompareVideosScreenState extends State<_CompareVideosScreen> {
  late final PlatformServices _services = context.services;
  final _files = <File>[];
  final _infos = <VideoInfo>[];
  final _made = <File>[];
  (PageSource, PageSource)? _pair;
  double _at = 0.3;
  bool _begun = false, _busy = false, _dead = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) return;
    _begun = true;
    unawaited(_open());
  }

  @override
  void dispose() {
    _dead = true;
    for (final f in _made) {
      f.delete().ignore();
    }
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final free = await _services.freeSpace();
      final need = widget.a.size + widget.b.size + (100 << 20);
      if (free != null && free < need) {
        throw 'Чтобы открыть оба видео, нужно ${formatSize(need)}, '
            'свободно ${formatSize(free)}';
      }
      for (final s in [widget.a, widget.b]) {
        if (!mounted) return;
        final f = await s.open(context);
        final i =
            await readMp4(FileSource(f)) ?? await _services.videoInfo(f.path);
        if (i == null) throw 'Не открывается: ${s.name}';
        _files.add(f);
        _infos.add(i);
      }
      await _frames();
    } catch (e) {
      if (!_dead) {
        setState(() => _error = e is String ? e : 'Сравнить не вышло');
      }
    }
  }

  int get _both => _infos[0].us < _infos[1].us ? _infos[0].us : _infos[1].us;

  /// The frame of the same moment of both.
  Future<void> _frames() async {
    if (_busy) return;
    _busy = true;
    try {
      double at;
      do {
        at = _at;
        final dir = await _services.tempDir();
        final got = <File>[];
        for (final f in _files) {
          final out = File('${dir.path}/frame_${newId()}.jpg');
          _made.add(out);
          final ok = await _services.videoFrame(
            f.path,
            Duration(microseconds: (_both * at).round()),
            out,
          );
          if (_dead) {
            out.delete().ignore();
            return;
          }
          if (!ok) throw 'Кадр не достаётся: ${p.basename(f.path)}';
          got.add(out);
        }
        setState(
          () => _pair = (PageSource.file(got[0]), PageSource.file(got[1])),
        );
        // Moved on while these were being taken.
      } while (at != _at);
    } finally {
      _busy = false;
    }
  }

  void _go(double to) {
    setState(() => _at = to.clamp(0, 0.99));
    unawaited(
      _frames().catchError((Object e) {
        if (!_dead) Toasts.instance.show('Этот кадр не достаётся');
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pair = _pair;
    return Scaffold(
      appBar: AppBar(title: const Text('Сравнение'), actions: widget.actions),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
            )
          : pair == null
          ? const Center(child: CircularProgressIndicator())
          : PictureCompare(pair: pair, about: _about),
    );
  }

  Widget _about(BuildContext context, PictureDiff? seen) {
    // The same frame does not yet make them the same file.
    final d = seen != null && seen.same
        ? PictureDiff(across: 0, down: 0, fields: Uint8List(0), sharper: 1)
        : seen;
    final (a, b) = (_infos[0], _infos[1]);
    String rate(CompareSide s, VideoInfo i) => i.us == 0
        ? ''
        : '${(s.size * 8 / i.us).toStringAsFixed(1).replaceAll('.', ',')} '
              'Мбит/с';
    final apart = (a.us - b.us).abs() > 1000000;
    // Sizes of the videos, not of the frames taken out of them.
    PageFacts of(CompareSide s, VideoInfo i) => PageFacts(
      bytes: s.size,
      width: i.width,
      height: i.height,
      format: 'видео',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              key: const Key('compareBackward'),
              tooltip: 'Раньше на секунду',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => _go(_at - 1e6 / _both),
            ),
            Expanded(
              child: Slider(
                key: const Key('compareMoment'),
                value: _at,
                onChanged: (x) => setState(() => _at = x),
                onChangeEnd: _go,
              ),
            ),
            IconButton(
              tooltip: 'Позже на секунду',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => _go(_at + 1e6 / _both),
            ),
            Text(_long((_both * _at).round())),
          ],
        ),
        _verdict([
          if (apart)
            'Длина разная: ${_long(a.us)} и ${_long(b.us)}, '
                'кадры могут не совпасть',
          for (final t in pictureVerdict(
            of(widget.a, a),
            of(widget.b, b),
            d,
            _names,
          ))
            t
                .replaceFirst('Рисунок', 'Кадр')
                .replaceFirst('Картинки разные', 'Кадры на этом месте разные'),
        ]),
        _Table([
          ..._common(widget.a, widget.b),
          ('Кадр', '${a.width} × ${a.height}', '${b.width} × ${b.height}'),
          ('Длина', _long(a.us), _long(b.us)),
          ('Кадров/с', '${a.fps.round()}', '${b.fps.round()}'),
          ('Поток', rate(widget.a, a), rate(widget.b, b)),
          ('Звук', a.sound ? 'есть' : 'нет', b.sound ? 'есть' : 'нет'),
        ]),
      ],
    );
  }
}

// ------------------------------------------------------------------- comics

class CompareComicsScreen extends StatefulWidget {
  final CompareSide a, b;
  const CompareComicsScreen(this.a, this.b, {super.key});

  @override
  State<CompareComicsScreen> createState() => _CompareComicsScreenState();
}

class _CompareComicsScreenState extends State<CompareComicsScreen> {
  late final Vault _vault = context.vault;
  late final PlatformServices _services = context.services;
  final _made = <File>[];
  final _pages = <List<PageSource>>[];
  final _facts = <List<PageFacts>>[[], []];
  List<PagePair>? _pairs;
  int _looked = 0;
  bool _begun = false, _dead = false, _only = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) return;
    _begun = true;
    unawaited(_open());
  }

  @override
  void dispose() {
    _dead = true;
    SealedSource.forget();
    for (final f in _made) {
      f.delete().ignore();
    }
    super.dispose();
  }

  Future<List<PageSource>> _pagesOf(CompareSide s) async {
    if (s.chapter) {
      final z = await PageZip.open(sealed(_vault, s.att!.id));
      return [for (final e in z.pages()) PageSource.of(z, e)];
    }
    if (!mounted) return const [];
    final f = await s.open(context);
    // A PDF gives pages drawn anew: they tell of the look, not the weight.
    final got = await donorPages(_services, [f], _made, () => !_dead);
    return [for (final (_, l) in got) ...l];
  }

  Future<void> _open() async {
    try {
      for (final s in [widget.a, widget.b]) {
        final l = await _pagesOf(s);
        if (_dead) return;
        if (l.isEmpty) throw 'Страниц с картинками нет: ${s.name}';
        _pages.add(l);
      }
      setState(() {});
      for (final (k, l) in _pages.indexed) {
        for (final s in l) {
          final f = await lookAtPage(s);
          if (_dead) return;
          _facts[k].add(f);
          _looked++;
          setState(() {});
        }
      }
      final like = _painted(_facts[0]) == _painted(_facts[1])
          ? null
          : await _byLines();
      if (_dead) return;
      final (to, _) = matchPages(
        [for (final f in _facts[0]) f.hash],
        [for (final f in _facts[1]) f.hash],
        like: like,
      );
      final pairs = <PagePair>[];
      var next = 0;
      for (final (i, j) in to.indexed) {
        if (j != null) {
          for (; next < j; next++) {
            pairs.add(PagePair(null, next));
          }
          next = j + 1;
        }
        pairs.add(PagePair(i, j));
      }
      for (; next < _pages[1].length; next++) {
        pairs.add(PagePair(null, next));
      }
      setState(() => _pairs = pairs);
      for (final x in pairs) {
        if (x.a != null && x.b != null) {
          try {
            x.diff = await comparePictures(
              await _pages[0][x.a!].read(),
              _facts[0][x.a!],
              await _pages[1][x.b!].read(),
              _facts[1][x.b!],
            );
          } catch (_) {
            // One of them does not open: said by its facts.
          }
        }
        if (_dead) return;
        setState(() => x.looked = true);
      }
      SealedSource.forget();
    } catch (e) {
      if (!_dead) {
        setState(
          () => _error = e is String
              ? e
              : 'Сравнить не вышло: один из файлов не читается',
        );
      }
    }
  }

  bool _painted(List<PageFacts> l) =>
      l.where((f) => f.coloured).length * 2 > l.length;

  /// Painted, the pages look otherwise: the lines find the pairs.
  Future<double Function(int, int)> _byLines() async {
    final l = <List<Float32List?>>[[], []];
    for (final (k, pages) in _pages.indexed) {
      for (final s in pages) {
        Float32List? x;
        try {
          x = await pageLines(await s.read());
        } catch (_) {
          // Found by its neighbours.
        }
        if (_dead) return (int _, int _) => 1.0;
        l[k].add(x);
      }
    }
    return (int i, int j) {
      final (a, b) = (l[0][i], l[1][j]);
      if (a == null || b == null) return 1.0;
      final t = linesAlike(a, b);
      return t > 0.4 ? (t - 0.3) * 28 : -4.0;
    };
  }

  bool _differs(PagePair x) =>
      x.a == null ||
      x.b == null ||
      _facts[0][x.a!].broken ||
      _facts[1][x.b!].broken ||
      (x.diff != null && !x.diff!.same && !x.diff!.alike);

  String _middle(List<PageFacts> l, int Function(PageFacts) of) {
    final x = [
      for (final f in l)
        if (f.measured) of(f),
    ]..sort();
    return x.isEmpty ? '' : '${x[x.length ~/ 2]}';
  }

  String _formats(List<PageFacts> l) {
    final by = <String, int>{};
    for (final f in l) {
      if (f.format.isNotEmpty) by[f.format] = (by[f.format] ?? 0) + 1;
    }
    return (by.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .map((e) => by.length == 1 ? e.key : '${e.key} ${e.value}')
        .join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final pairs = _pairs;
    final done = pairs != null && pairs.every((x) => x.looked);
    final shown = [
      if (pairs != null)
        for (final x in pairs)
          if (!_only || _differs(x)) x,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Сравнение')),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
            )
          : ListView.builder(
              key: const Key('compareComics'),
              padding: const EdgeInsets.only(bottom: 32),
              itemCount: shown.length + 1,
              itemBuilder: (_, i) =>
                  i == 0 ? _head(pairs, done) : _row(shown, i - 1),
            ),
    );
  }

  Widget _head(List<PagePair>? pairs, bool done) {
    final (fa, fb) = (_facts[0], _facts[1]);
    final all = _pages.length < 2 ? 0 : _pages[0].length + _pages[1].length;
    String pages(int k) => _pages.length <= k ? '' : '${_pages[k].length}';
    String size(List<PageFacts> l) => l.isEmpty
        ? ''
        : '${_middle(l, (f) => f.width)} × ${_middle(l, (f) => f.height)}';
    String each(List<PageFacts> l) => l.isEmpty
        ? ''
        : formatSize(l.fold<int>(0, (s, f) => s + f.bytes) ~/ l.length);
    // What lies in the file beside its pages.
    String beside(CompareSide s, List<PageFacts> l) {
      final d = s.size - l.fold<int>(0, (s, f) => s + f.bytes);
      return d < 200 << 10 ? 'нет' : formatSize(d);
    }

    final ready = pairs != null;
    final packed =
        widget.a.name.toLowerCase().endsWith('.pdf') ||
        widget.b.name.toLowerCase().endsWith('.pdf');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!done) ...[
            Text(
              all == 0
                  ? 'Открываю…'
                  : !ready
                  ? 'Смотрю страницы: $_looked из $all'
                  : 'Сравниваю: ${pairs.where((x) => x.looked).length} '
                        'из ${pairs.length}',
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: all == 0
                  ? null
                  : !ready
                  ? _looked / all
                  : pairs.where((x) => x.looked).length / pairs.length,
            ),
          ] else
            _verdict(
              comicVerdict(pairs!, fa, fb, (
                widget.a.size,
                widget.b.size,
              ), _names),
            ),
          const SizedBox(height: 8),
          _Table([
            ..._common(widget.a, widget.b),
            ('Страниц', pages(0), pages(1)),
            if (ready) ...[
              ('Обычно', size(fa), size(fb)),
              (
                'Цвет',
                _painted(fa) ? 'цветной' : 'чёрно-белый',
                _painted(fb) ? 'цветной' : 'чёрно-белый',
              ),
              ('Формат', _formats(fa), _formats(fb)),
              ('Страница', each(fa), each(fb)),
              if (!packed)
                ('Кроме страниц', beside(widget.a, fa), beside(widget.b, fb)),
            ],
          ]),
          if (done)
            Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                key: const Key('compareOnly'),
                label: Text('Только отличия: ${pairs!.where(_differs).length}'),
                selected: _only,
                onSelected: (x) => setState(() => _only = x),
              ),
            ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  String _short(PagePair x) {
    if (x.b == null) return 'есть только в первом';
    if (x.a == null) return 'есть только во втором';
    final (fa, fb) = (_facts[0][x.a!], _facts[1][x.b!]);
    if (!x.looked) return 'сравниваю…';
    final d = x.diff;
    if (d == null || fa.broken || fb.broken) {
      return pictureVerdict(fa, fb, d, _names).join('. ');
    }
    if (d.same) return 'одно и то же, байт в байт';
    return [
      d.other
          ? 'картинки разные'
          : d.shape
          ? 'кадр обрезан по-разному'
          : d.partly
          ? 'рисунок местами разный: '
                '${(d.share * 100).round().clamp(1, 100)} %'
          : d.byLines
          ? 'рисунок тот же, один цветной'
          : 'рисунок тот же',
      if (fa.width != fb.width || fa.height != fb.height)
        '${sizeWords(fa)} и ${sizeWords(fb)}',
      if (d.clearer > 0) 'чётче ${d.clearer == 1 ? 'первый' : 'второй'}',
      '${formatSize(fa.bytes)} и ${formatSize(fb.bytes)}',
    ].join(' · ');
  }

  Widget _row(List<PagePair> shown, int i) {
    final x = shown[i];
    Widget thumb(int k, int? at) => SizedBox(
      width: 52,
      height: 74,
      child: at == null
          ? DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: NColors.textDim),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(Icons.remove, color: NColors.textDim),
            )
          : ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SourceThumb(_pages[k][at]),
            ),
    );
    return InkWell(
      key: Key('comparePair_$i'),
      onTap: () => _see(shown, x),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            thumb(0, x.a),
            const SizedBox(width: 6),
            thumb(1, x.b),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_title(x)),
                  Text(
                    _short(x),
                    style: TextStyle(
                      fontSize: 13,
                      color: _differs(x) ? context.accent : NColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _title(PagePair x) => x.a == null
      ? 'Стр. ${x.b! + 1} второго'
      : x.b == null || x.a == x.b
      ? 'Стр. ${x.a! + 1}'
      : 'Стр. ${x.a! + 1} и ${x.b! + 1}';

  void _see(List<PagePair> shown, PagePair x) {
    if (x.a == null || x.b == null) {
      final s = x.a != null ? _pages[0][x.a!] : _pages[1][x.b!];
      Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text(_title(x))),
            backgroundColor: Colors.black,
            body: SourceView(s),
          ),
        ),
      );
      return;
    }
    final both = [
      for (final y in shown)
        if (y.a != null && y.b != null) y,
    ];
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ComparePicturesScreen(
          pairs: [for (final y in both) (_pages[0][y.a!], _pages[1][y.b!])],
          titles: [for (final y in both) _title(y)],
          at: both.indexOf(x),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------- other files

class _CompareFilesScreen extends StatefulWidget {
  final CompareSide a, b;
  const _CompareFilesScreen(this.a, this.b);

  @override
  State<_CompareFilesScreen> createState() => _CompareFilesScreenState();
}

class _CompareFilesScreenState extends State<_CompareFilesScreen> {
  Future<bool>? _same;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _same ??= _look(context.vault);
  }

  Future<bool> _look(Vault v) async {
    if (widget.a.size != widget.b.size) return false;
    final (x, y) = (await widget.a.bytes(v), await widget.b.bytes(v));
    const piece = 1 << 20;
    for (var at = 0; at < widget.a.size; at += piece) {
      if (!mounted) return false;
      final (p, q) = (await x.read(at, piece), await y.read(at, piece));
      if (p.length != q.length) return false;
      for (var i = 0; i < p.length; i++) {
        if (p[i] != q[i]) return false;
      }
    }
    return true;
  }

  String _type(CompareSide s) =>
      p.extension(s.name).replaceFirst('.', '').toUpperCase();

  @override
  Widget build(BuildContext context) {
    final (a, b) = (widget.a, widget.b);
    return Scaffold(
      appBar: AppBar(title: const Text('Сравнение')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FutureBuilder(
            future: _same,
            builder: (_, s) => _verdict([
              if (s.hasError)
                'Прочитать не вышло'
              else if (!s.hasData)
                'Сравниваю…'
              else if (s.data!)
                'Содержимое одно и то же, байт в байт'
              else ...[
                'Содержимое разное',
                if (a.size != b.size)
                  '${a.size < b.size ? 'Первый' : 'Второй'} легче '
                      '${a.size < b.size ? lighterBy(b.size, a.size) : lighterBy(a.size, b.size)}',
              ],
            ]),
          ),
          const SizedBox(height: 12),
          _Table([..._common(a, b), ('Тип', _type(a), _type(b))]),
          const SizedBox(height: 12),
          Text(
            a.kind != b.kind
                ? 'Файлы разного вида, поэтому сравнил только размер и '
                      'содержимое'
                : 'Подробно, с картинкой, сравниваются фото, видео, комиксы '
                      'и PDF',
            style: TextStyle(color: NColors.textDim),
          ),
        ],
      ),
    );
  }
}
