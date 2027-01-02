/// «Взять текст»: a story of a site, part by part, as its author laid it out.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/book_reader.dart';
import '../../data/models.dart';
import '../../data/story.dart';
import '../../data/vault.dart';
import '../../services/web_page.dart';
import '../app_scope.dart';
import '../story/story_add.dart';
import '../theme.dart';
import 'web_download.dart';

/// The address each part was taken from.
const _from = 'from';

/// Parts taken from sites can be looked for again.
String storySite(Node n) {
  final u = sourceOf(n)?.url ?? '';
  return u.startsWith('http') && n.sections.any((s) => s.more[_from] != null)
      ? u
      : '';
}

/// The story of the work at [url] that is here already; what is behind a
/// password is never told of.
Node? storyOfSite(Vault v, String url) {
  for (final n in v.everyNote) {
    if (!isStory(n) || v.isHidden(n) || v.isBehindLock(n)) continue;
    final u = sourceOf(n)?.url ?? '';
    if (u.isNotEmpty && samePage(u, url)) return n;
  }
  return null;
}

/// Which of [parts] the story [n] has: by address, else by a name that says
/// something.
Set<int> partsHere(Node? n, List<PagePart> parts) {
  if (n == null) return {};
  final urls = [
    for (final s in n.sections)
      if (s.more[_from] case final String u) u,
  ];
  final names = {
    for (final s in n.sections)
      if (s.more[_from] == null && s.title.trim().isNotEmpty)
        plainName(s.title),
  };
  return {
    for (final (i, p) in parts.indexed)
      if (urls.any((u) => samePage(u, p.url)) ||
          names.contains(plainName(taleName(p.title, i))))
        i,
  };
}

/// Marks the new sections of [n] with where they are from and puts each
/// where the site has it.
void settleParts(
  Node n,
  Set<String> before,
  List<(String, String)> taken,
  List<PagePart> order,
) {
  final all = storyParts(n);
  final fresh = [
    for (final s in all)
      if (!before.contains(s.id)) s,
  ];
  var k = 0;
  for (final (name, url) in taken) {
    final i = fresh.indexWhere((s) => s.title == name, k);
    // A story of one page has no name over it.
    final at = i < 0 && taken.length == 1 && fresh.isNotEmpty ? 0 : i;
    if (at < 0) continue;
    fresh[at].more[_from] = url;
    k = at + 1;
  }
  int placeOf(Section s) {
    final u = s.more[_from];
    return u is! String ? -1 : order.indexWhere((p) => samePage(p.url, u));
  }

  if (before.isEmpty) return;
  final out = [
    for (final s in all)
      if (before.contains(s.id)) s,
  ];
  for (final s in fresh) {
    final at = placeOf(s);
    final next = at < 0 ? -1 : out.indexWhere((x) => placeOf(x) > at);
    if (next < 0) {
      out.add(s);
    } else {
      s.vol = out[next].vol;
      out.insert(next, s);
    }
  }
  n.sections = out;
}

/// Pages of a site read one after another, without hurry.
class TaleReader {
  final WebPage page;
  final bool Function() stopped;
  TaleReader(this.page, this.stopped);

  /// The page that is open.
  Future<PageTale?> here() async {
    final url = page.address.value;
    try {
      final x = pageTextSaid(
        await page.run(pageTextScript()).timeout(const Duration(seconds: 20)),
        url,
      );
      final t = x?.tale;
      if (t != null && x!.shut && t.text.isNotEmpty) t.shut = true;
      return t;
    } catch (_) {
      return null;
    }
  }

  /// The page at [url], asked for by the browser without being shown.
  Future<PageTale?> at(String url) async {
    for (final wait in const [0, 2, 6]) {
      for (var i = 0; i < wait * 10 && !stopped(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (stopped() || page.gone) return null;
      final b = BytesBuilder(copy: false);
      var big = false;
      final ok = await page.take(url, (x, all) {
        big = all > 20 << 20;
        if (!big) b.add(x);
      }, stopped: () => big || stopped());
      if (!ok || b.isEmpty) continue;
      final bytes = b.takeBytes();
      return bytes.length < 120000
          ? readTaleBytes(bytes, url)
          : await Isolate.run(() => readTaleBytes(bytes, url));
    }
    return null;
  }
}

/// What the user wants of a work.
class TextWish {
  final List<int> parts;
  final bool pictures, notes;

  /// Only one page is known: go on by «Следующая» to the end.
  final bool onward;
  const TextWish(this.parts, this.pictures, this.notes, this.onward);
}

/// The parts of a work with ticks: those here already are left out.
class WebTextScreen extends StatefulWidget {
  final PageTale work;
  final List<PagePart> parts;
  final Set<int> here;
  final Node? into;
  const WebTextScreen({
    super.key,
    required this.work,
    required this.parts,
    required this.here,
    this.into,
  });

  @override
  State<WebTextScreen> createState() => _WebTextScreenState();
}

class _WebTextScreenState extends State<WebTextScreen> {
  late final _on = {
    for (var i = 0; i < widget.parts.length; i++)
      if (!widget.here.contains(i)) i,
  };
  bool _onward = false;
  int? _last;

  bool _view(String k, bool or) =>
      context.vault.settings.views[k] as bool? ?? or;

  void _tap(int i) => setState(() {
    _last = i;
    if (!_on.remove(i)) _on.add(i);
  });

  /// Held: from the one touched last, or the first ticked, up to here.
  void _upTo(int i) => setState(() {
    final from = _last ?? i, on = !_on.contains(i) || from == i;
    for (var k = from < i ? from : i; k <= (from < i ? i : from); k++) {
      if (!widget.here.contains(k)) on ? _on.add(k) : _on.remove(k);
    }
    _last = i;
  });

  @override
  Widget build(BuildContext context) {
    final w = widget.work, l = widget.parts;
    final free = l.length - widget.here.length;
    final pics = _view('textPics', true), notes = _view('textNotes', false);
    final one = l.length == 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Взять текст'),
        actions: [
          if (!one)
            IconButton(
              key: const Key('textEvery'),
              tooltip: _on.length == free ? 'Снять все' : 'Отметить все',
              icon: Icon(
                _on.length == free ? Icons.deselect : Icons.select_all,
              ),
              onPressed: () => setState(() {
                final all = _on.length == free;
                _on.clear();
                if (!all) {
                  _on.addAll([
                    for (var i = 0; i < l.length; i++)
                      if (!widget.here.contains(i)) i,
                  ]);
                }
              }),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            key: const Key('textTake'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
            ),
            onPressed: _on.isEmpty
                ? null
                : () => Navigator.pop(
                    context,
                    TextWish(_on.toList()..sort(), pics, notes, _onward),
                  ),
            child: Text(
              one
                  ? 'Взять'
                  : _on.isEmpty
                  ? 'Ничего не отмечено'
                  : 'Взять ${partsLabel(_on.length)}',
            ),
          ),
        ),
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
                  child: Text(
                    w.title.isEmpty ? 'Без названия' : w.title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (w.author.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      w.author,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                if (widget.into case final n?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text(
                      free == 0
                          ? '«${n.displayTitle}» уже здесь, новых частей нет'
                          : 'Новое добавится в «${n.displayTitle}»',
                      style: TextStyle(color: context.accent),
                    ),
                  ),
                SwitchListTile(
                  key: const Key('textPics'),
                  title: const Text('Картинки из текста'),
                  subtitle: const Text(
                    'Арты встанут на свои места. Реклама не берётся',
                  ),
                  value: pics,
                  onChanged: (x) {
                    context.app.keepView('textPics', x);
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  key: const Key('textNotes'),
                  title: const Text('Слова автора'),
                  subtitle: const Text('Примечания, в конце каждой части'),
                  value: notes,
                  onChanged: (x) {
                    context.app.keepView('textNotes', x);
                    setState(() {});
                  },
                ),
                if (one && w.next.isNotEmpty)
                  SwitchListTile(
                    key: const Key('textOnward'),
                    title: const Text('И все следующие'),
                    subtitle: const Text(
                      'Списка частей не видно: пойду по кнопке «Следующая»',
                    ),
                    value: _onward,
                    onChanged: (x) => setState(() => _onward = x),
                  ),
                if (!one)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(
                      'Удержите часть, чтобы отметить всё между ней и '
                      'прошлой нажатой',
                      style: TextStyle(color: NColors.textDim, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
          SliverList.builder(
            itemCount: l.length,
            itemBuilder: (_, i) {
              final had = widget.here.contains(i);
              return ListTile(
                key: Key('textPart_$i'),
                dense: true,
                enabled: !had,
                leading: Text(
                  '${i + 1}',
                  style: TextStyle(color: NColors.textDim),
                ),
                title: Text(
                  taleName(l[i].title, i),
                  style: const TextStyle(fontSize: 15),
                ),
                trailing: had
                    ? const Text('есть')
                    : Checkbox(
                        value: _on.contains(i),
                        onChanged: (_) => _tap(i),
                      ),
                onTap: () => _tap(i),
                onLongPress: () => _upTo(i),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Pictures of [tales] by their addresses; those that did not come are left
/// out, and how many.
Future<(Map<String, Uint8List>, int)> picturesOfTales(
  Iterable<PageTale> tales,
  WebAsker asker, {
  required bool Function() stopped,
  required void Function(int at, int all) say,
}) async {
  final urls = {for (final t in tales) ...t.pics.values}.toList();
  final out = <String, Uint8List>{};
  var failed = 0;
  for (final (i, u) in urls.indexed) {
    if (stopped()) break;
    say(i + 1, urls.length);
    try {
      final a = await asker.picture(u, tries: 2, stopped: stopped);
      // Dots and signs are no drawings.
      if (a.ok && a.bytes.length >= 2500) {
        out[u] = a.bytes;
      } else {
        failed++;
      }
    } catch (_) {
      failed++;
    }
  }
  return (out, failed);
}
