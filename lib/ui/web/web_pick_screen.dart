/// Which of the photos found on a page to take: in their order, those that
/// are here already told apart.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/avif.dart';
import '../widgets/picture_file.dart';
import '../../data/models.dart';
import '../../data/variants.dart' show samePicture;
import '../../data/web_chapters.dart';
import '../../data/web_photos.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/similar_media.dart' show looksSame, pictureHash;
import '../widgets/slide_pick.dart';
import 'web_chapters_load.dart';
import 'web_download.dart';
import 'web_where.dart';

/// A chapter is taken and [more] after it are wanted.
class WebOnward {
  final WebChaptersRun run;
  final WebChapterName name;
  final int more;
  const WebOnward(this.run, this.name, this.more);
}

enum _Only {
  big('Без мелких'),
  tall('Вертикальные'),
  wide('Горизонтальные'),
  gif('Только GIF');

  final String words;
  const _Only(this.words);

  /// Null = it cannot be told before it has come.
  bool? fits(WebPhoto w) => switch (this) {
    // A tile of an album is small itself.
    big =>
      w.width == 0 || w.page != null || biggerOf(w.url).length > 1
          ? null
          : w.width >= 600 || w.height >= 600,
    tall => w.width == 0 ? null : w.height > w.width * 1.05,
    wide => w.width == 0 ? null : w.width > w.height * 1.05,
    gif => RegExp(r'\.gif([?#]|$)', caseSensitive: false).hasMatch(w.url),
  };
}

enum _Why { taken, here, twice, beside }

class WebPickScreen extends StatefulWidget {
  final WebGathering found;
  final String address;
  final WebAsker asker;
  final Node? node;
  final String? parentId;

  /// How many chapters after this one are wanted at first.
  final int more;

  /// What the chapter is called where that is known better, and how many are
  /// after it.
  final WebChapterName? name;
  final int rest;

  /// Ticked the last time, and told of each change.
  final Map<String, bool> marks;
  final void Function(Map<String, bool> marks)? onMarks;
  const WebPickScreen({
    this.marks = const {},
    this.onMarks,
    this.name,
    this.rest = 0,
    this.more = 0,
    super.key,
    required this.found,
    required this.address,
    required this.asker,
    this.node,
    this.parentId,
  });

  @override
  State<WebPickScreen> createState() => _WebPickScreenState();
}

class _WebPickScreenState extends State<WebPickScreen> {
  late var _photos = [...widget.found.photos];
  late final _picked = {for (final w in _photos) w.key};

  /// Why a photo is not ticked at first; [_twin]: the one here it is like.
  final _why = <String, _Why>{};
  final _twin = <String, String>{};
  final _touched = <String>{};
  final _files = <String, Future<File?>>{};
  final _prints = <(int, WebPhoto)>[];
  final _scroll = ScrollController();
  Directory? _temp;

  /// The pages of the chapter on the page; null = it is no chapter.
  late final Set<String>? _chapter = () {
    final g = widget.found, l = chapterOn(g);
    final above = [
      for (final w in g.photos)
        if (!g.under(w)) w,
    ];
    if (g.marked || besideAlbum(g.photos).isNotEmpty) return null;
    return looksLikeChapter(above, own: l) ? {for (final w in l) w.key} : null;
  }();
  var _checked = 0;
  var _checking = true;
  var _gone = false;
  var _started = false;
  _Why? _only;
  var _openPages = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final had = WebTwins.takenFrom(widget.node);
    final beside = besideAlbum(_photos);
    for (final w in _photos) {
      if (had[w.key] case final id?) {
        _set(w, _Why.taken);
        _twin[w.key] = id;
      } else if (beside.contains(w.key) ||
          _chapter != null && !_chapter.contains(w.key)) {
        _set(w, _Why.beside);
      }
    }
    // Small ones that lead to pages of their own: the big one is there.
    final small = _photos.where(
      (w) =>
          w.page != null &&
          w.width > 0 &&
          w.width < 700 &&
          w.height < 700 &&
          biggerOf(w.url).length == 1,
    );
    _openPages = small.length > _photos.length * 0.6;
    for (final w in _photos) {
      if (widget.marks[w.key] case final on?) {
        _touched.add(w.key);
        on ? _picked.add(w.key) : _picked.remove(w.key);
      }
    }
    unawaited(_check());
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    // Only what is not as it would be by itself.
    widget.onMarks?.call({
      for (final w in _photos)
        if (_picked.contains(w.key) == _why.containsKey(w.key) ||
            _touched.contains(w.key))
          w.key: _picked.contains(w.key),
    });
  }

  @override
  void dispose() {
    _gone = true;
    _scroll.dispose();
    final d = _temp;
    if (d != null) {
      unawaited(d.delete(recursive: true).then((_) {}, onError: (_) {}));
    }
    super.dispose();
  }

  /// One photo standing on the page several times is taken each time.
  /// Kept while the app runs.
  static var _twins = false;

  void _set(WebPhoto w, _Why why) {
    _why[w.key] = why;
    // A chapter needs all its pages, also those alike or had elsewhere.
    if (why != _Why.beside && (_chapter?.contains(w.key) ?? false)) return;
    if (why == _Why.twice && _twins) return;
    if (!_touched.contains(w.key)) _picked.remove(w.key);
  }

  Future<Uint8List?> _bytes(String url) async {
    try {
      final a = await widget.asker.picture(url, tries: 2, stopped: () => _gone);
      return a.ok && pictureEnding(a.bytes) != null ? a.bytes : null;
    } catch (_) {
      return null;
    }
  }

  /// The small picture of a tile, asked for once.
  Future<File?> _file(WebPhoto w) => _files[w.key] ??= () async {
    final small = smallerOf(w.thumb);
    final b =
        await _bytes(small) ??
        (small == w.thumb ? null : await _bytes(w.thumb));
    if (b == null || _gone) return null;
    final temp = await widget.asker.services.tempDir();
    final d = _temp ??= temp.createTempSync('web');
    if (_gone) return null;
    final f = File(p.join(d.path, '${_photos.indexOf(w)}_${newId()}'));
    await f.writeAsBytes(b);
    return f;
  }();

  /// Looks at every photo: is it here already.
  Future<void> _check() async {
    final twins = WebTwins(context.vault);
    await twins.ready(widget.node, stopped: () => _gone);
    final line = [
      for (final w in _photos)
        if (!_why.containsKey(w.key)) w,
    ];
    _checked = _photos.length - line.length;
    var next = 0;
    Future<void> worker() async {
      while (next < line.length && !_gone) {
        final w = line[next++];
        try {
          await _look(w, twins);
        } catch (_) {
          // Not seen: it stays among the new ones.
        }
        if (!_gone && mounted) setState(() => _checked++);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (!_gone && mounted) setState(() => _checking = false);
  }

  Future<void> _look(WebPhoto w, WebTwins twins) async {
    final f = await _file(w);
    if (f == null || _gone) return;
    final small = await f.readAsBytes();
    final h = await pictureHash(small);
    if (h == null || h == 0 || _gone) return;
    final before = [..._prints];
    _prints.add((h, w));
    final id = await twins.find(small, h, () => _bytes(w.url));
    if (_gone) return;
    if (id != null) {
      _twin[w.key] = id;
      _set(w, _Why.here);
      return;
    }
    // The same photo put on the page twice.
    for (final (print, o) in before) {
      if (!looksSame(print, h, maxDiff: 3)) continue;
      final a = await _bytes(o.url), b = await _bytes(w.url);
      if (a != null && b != null && await samePicture(a, b)) {
        // Of two the bigger one is taken.
        final better = _big(w, b) > _big(o, a) && _why[o.key] == null;
        _set(better ? o : w, _Why.twice);
        return;
      }
    }
  }

  static int _big(WebPhoto w, Uint8List b) =>
      w.width > 0 && w.height > 0 ? w.width * w.height : b.length;

  void _takeTwins(bool on) => setState(() {
    _twins = on;
    for (final e in _why.entries) {
      if (e.value != _Why.twice) continue;
      on ? _picked.add(e.key) : _picked.remove(e.key);
    }
  });

  final _sift = <_Only>{};

  /// Of what would be taken anyway, only those that fit all that is chosen.
  void _sieve(_Only o, bool on) => setState(() {
    on ? _sift.add(o) : _sift.remove(o);
    // Both at once would leave nothing.
    if (on && o == _Only.tall) _sift.remove(_Only.wide);
    if (on && o == _Only.wide) _sift.remove(_Only.tall);
    for (final w in _photos) {
      final why = _why[w.key];
      if (why != null && !(why == _Why.twice && _twins)) continue;
      _sift.every((x) => x.fits(w) ?? true)
          ? _picked.add(w.key)
          : _picked.remove(w.key);
    }
  });

  /// Those that would leave some and take some away.
  late final _sifts = [
    if (_chapter == null)
      for (final o in _Only.values)
        if (_photos.any((w) => o.fits(w) == true) &&
            _photos.any((w) => o.fits(w) == false))
          o,
  ];

  void _tap(WebPhoto w) => setState(() {
    _touched.add(w.key);
    if (!_picked.remove(w.key)) _picked.add(w.key);
  });

  List<WebPhoto> get _shown => _only == null
      ? _photos
      : [
          for (final w in _photos)
            if (_why[w.key] == _only) w,
        ];

  int _count(_Why y) => _why.values.where((x) => x == y).length;

  String _word(_Why y) =>
      y == _Why.beside && _chapter != null ? 'Не из главы' : _words[y]!;

  /// What was understood of the chapter, to trust it or to look.
  String? get _about {
    final n = _chapter?.length, said = widget.found.said;
    if (n == null) return null;
    final rest = _photos.length - n;
    return [
      said == 0
          ? 'Страниц в главе: $n'
          : said == n
          ? 'Глава целиком: $n из $said'
          : 'Найдено $n, а сайт пишет $said. Проверьте начало и конец',
      if (rest > 0) 'лишнее не отмечено: $rest',
    ].join(' · ');
  }

  static const _words = {
    _Why.taken: 'Уже качали',
    _Why.here: 'Уже есть у вас',
    _Why.twice: 'Повтор',
    _Why.beside: 'Не из альбома',
  };

  Future<void> _download() async {
    final v = context.vault;
    final take = [
      for (final w in _photos)
        if (_picked.contains(w.key)) w,
    ];
    final title = widget.found.title;
    final own = widget.node;
    final chapter = _chapter != null || looksLikeChapter(take);
    final place = own != null && !isComicNote(own) && !chapter
        // An album of a note that is no comic: nothing to ask about.
        ? WebPlace(photos: true, into: own)
        : await askWebPlace(
            context,
            node: own,
            parentId: widget.parentId,
            title: title,
            comic: own == null
                ? chapter
                : isComicNote(own) && !take.every((w) => w.page != null),
            name:
                widget.name ??
                openChapter(title, widget.found.ahead, url: widget.address),
            rest: widget.rest,
            url: widget.address,
            ahead: widget.found.ahead.any && !widget.found.marked,
            teach: !widget.found.marked,
            more: widget.more,
          );
    if (place == null || !mounted) return;
    if (place.teach) return Navigator.pop(context, 'teach');
    if (!place.photos) {
      final n = await place.comic(v, widget.parentId ?? widget.node?.parentId);
      final run = WebChaptersRun(
        v: v,
        asker: widget.asker,
        n: n,
        address: widget.address,
        all: 1,
        fresh: place.into == null,
      );
      run.add(
        WebChapter(
          url: widget.address,
          label: title,
          name: place.name,
          photos: take,
          asker: widget.asker,
          openPages: _openPages,
          // Fewer picked by hand are all that is wanted.
          said:
              take.length == _chapter?.length &&
                  widget.found.listed.length < widget.found.said
              ? widget.found.said
              : 0,
        ),
      );
      if (place.more > 0 && mounted) {
        Navigator.pop(context, WebOnward(run, place.name, place.more));
        return;
      }
      run.close();
      if (mounted) Navigator.pop(context, true);
      return;
    }
    var n = place.into;
    if (n == null) {
      n = await v.createNode(
        NodeType.note,
        widget.parentId,
        title: place.title.isEmpty ? 'Фото с сайта' : place.title,
      );
      if (place.author.isNotEmpty) {
        n.data['author'] = place.author;
        await v.save(n);
      }
    }
    if (!mounted) return;
    downloadWebPhotos(
      v,
      widget.asker,
      n,
      widget.address,
      take,
      openPages: _openPages,
      // Ticked by hand: it is wanted.
      twins: _twins || take.any((w) => _why[w.key] == _Why.twice),
    );
    Navigator.pop(context, true);
  }

  Future<void> _show(WebPhoto w) async {
    final twin = _twin[w.key];
    final here = twin != null && context.vault.notesWith(twin).isNotEmpty;
    Widget side(String words, Widget child) => Expanded(
      child: Column(
        children: [
          Text(words, style: TextStyle(color: NColors.textDim)),
          const SizedBox(height: 6),
          Expanded(child: child),
        ],
      ),
    );
    final web = FutureBuilder(
      future: _bytes(w.url)
          .then((b) async => b == null ? null : await drawable(b)),
      builder: (_, s) => s.connectionState != ConnectionState.done
          ? const Center(child: CircularProgressIndicator())
          : s.data == null
          ? const Icon(Icons.broken_image_outlined)
          : pictureOf(s.data!, fit: BoxFit.contain),
    );
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(here ? 'Похоже, это одно фото' : 'Фото с сайта'),
        content: SizedBox(
          width: 500,
          height: 280,
          child: here
              ? Row(
                  children: [
                    side(
                      'У вас',
                      EncryptedImage(attachmentId: twin, fit: BoxFit.contain),
                    ),
                    const SizedBox(width: 8),
                    side('На сайте', web),
                  ],
                )
              : web,
        ),
        actions: [
          TextButton(
            key: const Key('webSkip'),
            onPressed: () {
              if (_picked.contains(w.key)) _tap(w);
              Navigator.pop(c);
            },
            child: const Text('НЕ КАЧАТЬ'),
          ),
          TextButton(
            key: const Key('webTake'),
            onPressed: () {
              if (!_picked.contains(w.key)) _tap(w);
              Navigator.pop(c);
            },
            child: const Text('СКАЧАТЬ'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final all = shown.every((w) => _picked.contains(w.key));
    final place = {for (final (i, w) in _photos.indexed) w.key: i + 1};
    return Scaffold(
      appBar: AppBar(
        title: Column(
          children: [
            Text('Выбрано ${_picked.length} из ${_photos.length}'),
            if (widget.found.title.isNotEmpty)
              Text(
                widget.found.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('webReverse'),
            tooltip: 'Обратный порядок',
            icon: const Icon(Icons.swap_vert),
            onPressed: () =>
                setState(() => _photos = _photos.reversed.toList()),
          ),
          IconButton(
            key: const Key('webAll'),
            tooltip: all ? 'Снять все' : 'Выбрать все',
            icon: Icon(all ? Icons.deselect : Icons.select_all),
            onPressed: () => setState(() {
              for (final w in shown) {
                _touched.add(w.key);
                all ? _picked.remove(w.key) : _picked.add(w.key);
              }
            }),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_checking) ...[
            LinearProgressIndicator(
              minHeight: 2,
              value: _checked / _photos.length,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(
                'Сверяю с вашими фото: $_checked из ${_photos.length}. '
                'Можно не ждать',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ),
          ],
          if (_about case final words?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(
                words,
                key: const Key('webChapterSaid'),
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ),
          if (_why.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  for (final y in _Why.values)
                    if (_count(y) case final n when n > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          key: Key('webOnly_${y.name}'),
                          label: Text('${_word(y)}: $n'),
                          selected: _only == y,
                          onSelected: (on) =>
                              setState(() => _only = on ? y : null),
                        ),
                      ),
                ],
              ),
            ),
          if (_sifts.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  for (final o in _sifts)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        key: Key('webSift_${o.name}'),
                        label: Text(o.words),
                        selected: _sift.contains(o),
                        onSelected: (on) => _sieve(o, on),
                      ),
                    ),
                ],
              ),
            ),
          if (_chapter == null && _count(_Why.twice) > 0)
            SwitchListTile(
              key: const Key('webTwins'),
              dense: true,
              title: const Text('Брать и повторы'),
              subtitle: Text(
                'Одно и то же фото встретилось ещё: ${_count(_Why.twice)}',
              ),
              value: _twins,
              onChanged: _takeTwins,
            ),
          if (_photos.any((w) => w.page != null))
            SwitchListTile(
              key: const Key('webOpenPages'),
              dense: true,
              title: const Text('Искать полный размер на странице фото'),
              subtitle: const Text('Дольше. Нужно, если скачиваются маленькие'),
              value: _openPages,
              onChanged: (x) => setState(() => _openPages = x),
            ),
          Expanded(
            child: SlidePick(
              scroll: _scroll,
              isOn: (i) => _picked.contains(shown[i].key),
              onSet: (now) => setState(() {
                for (final e in now.entries) {
                  final k = shown[e.key].key;
                  _touched.add(k);
                  e.value ? _picked.add(k) : _picked.remove(k);
                }
              }),
              onHold: (i) => unawaited(_show(shown[i])),
              child: GridView.builder(
                key: const Key('webGrid'),
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 130,
                  mainAxisSpacing: 3,
                  crossAxisSpacing: 3,
                ),
                itemCount: shown.length,
                itemBuilder: (_, i) =>
                    SlideTile(i, child: _tile(shown[i], place[shown[i].key]!)),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: FilledButton(
            key: const Key('webDownload'),
            onPressed: _picked.isEmpty ? null : _download,
            child: Text(
              widget.node == null
                  ? 'Скачать ${_picked.length}…'
                  : 'Скачать ${_picked.length} в «${widget.node!.displayTitle}»',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(WebPhoto w, int number) {
    final on = _picked.contains(w.key);
    final why = _why[w.key];
    Widget chip(String t) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        t,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    );
    return GestureDetector(
      key: Key('webTile_$number'),
      onTap: () => _tap(w),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(on ? 10 : 4),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: NColors.panel,
              child: FutureBuilder(
                future: _file(w),
                builder: (_, s) => s.data == null
                    ? s.connectionState == ConnectionState.done
                          ? const Icon(Icons.image_outlined)
                          : const SizedBox.shrink()
                    : Image(
                        image: PictureFile.of(s.data!, wide: 360),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined),
                      ),
              ),
            ),
            if (!on) const ColoredBox(color: Color(0x88000000)),
            Positioned(
              left: 5,
              top: 5,
              child: Icon(
                on ? Icons.check_circle : Icons.circle_outlined,
                size: 20,
                color: on ? context.accent : Colors.white70,
              ),
            ),
            Positioned(right: 5, top: 5, child: chip('$number')),
            if (why != null)
              Positioned(
                left: 4,
                right: 4,
                bottom: 4,
                child: Center(child: chip(_word(why))),
              ),
          ],
        ),
      ),
    );
  }
}
