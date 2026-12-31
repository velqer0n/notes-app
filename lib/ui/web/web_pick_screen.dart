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
import '../../data/author_of.dart';
import '../../data/models.dart';
import '../../data/variants.dart' show samePicture;
import '../../data/web_photos.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/similar_media.dart' show looksSame, pictureHash;
import 'web_download.dart';

enum _Why { taken, here, twice, beside }

class WebPickScreen extends StatefulWidget {
  final WebGathering found;
  final String address;
  final WebAsker asker;
  final Node? node;
  final String? parentId;
  const WebPickScreen({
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
  Directory? _temp;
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
      } else if (beside.contains(w.key)) {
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
    unawaited(_check());
  }

  @override
  void dispose() {
    _gone = true;
    final d = _temp;
    if (d != null) {
      unawaited(d.delete(recursive: true).then((_) {}, onError: (_) {}));
    }
    super.dispose();
  }

  void _set(WebPhoto w, _Why why) {
    _why[w.key] = why;
    if (!_touched.contains(w.key)) _picked.remove(w.key);
  }

  Future<Uint8List?> _bytes(String url) async {
    try {
      final a = await widget.asker.get(url, tries: 2, stopped: () => _gone);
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
        _set(w, _Why.twice);
        return;
      }
    }
  }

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
    var n = widget.node;
    if (n == null) {
      final said = await showModalBottomSheet<(String, String)>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) =>
            _Where(widget.found.title, authorHere(v, widget.parentId)),
      );
      if (said == null || !mounted) return;
      n = await v.createNode(
        NodeType.note,
        widget.parentId,
        title: said.$1.isEmpty ? 'Фото с сайта' : said.$1,
      );
      if (said.$2.isNotEmpty) {
        n.data['author'] = said.$2;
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
          : Image.memory(s.data!, fit: BoxFit.contain),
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
                          label: Text('${_words[y]}: $n'),
                          selected: _only == y,
                          onSelected: (on) =>
                              setState(() => _only = on ? y : null),
                        ),
                      ),
                ],
              ),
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
            child: GridView.builder(
              key: const Key('webGrid'),
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 130,
                mainAxisSpacing: 3,
                crossAxisSpacing: 3,
              ),
              itemCount: shown.length,
              itemBuilder: (_, i) => _tile(shown[i], place[shown[i].key]!),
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
                  ? 'Скачать ${_picked.length} в новую заметку'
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
      onLongPress: () => _show(w),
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
                child: Center(child: chip(_words[why]!)),
              ),
          ],
        ),
      ),
    );
  }
}

/// The new note the photos go to.
class _Where extends StatefulWidget {
  final String title, author;
  const _Where(this.title, this.author);

  @override
  State<_Where> createState() => _WhereState();
}

class _WhereState extends State<_Where> {
  late final _title = TextEditingController(text: widget.title);
  late final _author = TextEditingController(text: widget.author);

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Новая заметка',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('webTitle'),
              controller: _title,
              decoration: const InputDecoration(labelText: 'Название'),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('webAuthor'),
              controller: _author,
              decoration: const InputDecoration(
                labelText: 'Автор (можно не писать)',
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(
              key: const Key('webSave'),
              onPressed: () => Navigator.pop(context, (
                _title.text.trim(),
                _author.text.trim(),
              )),
              child: const Text('Скачать'),
            ),
          ],
        ),
      ),
    ),
  );
}
