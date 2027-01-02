/// «Фото с сайта»: the page opened inside the app (signed in by hand if it
/// asks), scrolled to its end by itself, its photos gathered in order.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/vault.dart' show Vault;
import '../../data/web_chapters.dart';
import '../../data/web_files.dart';
import '../../data/web_photos.dart';
import '../../data/web_ways.dart';
import '../../services/web_page.dart';
import '../app_scope.dart';
import '../../services/pc_link.dart';
import '../dialogs/dialogs.dart';
import '../pc_files_screen.dart';
import '../theme.dart';
import 'web_chapters_load.dart';
import 'web_download.dart';
import 'web_files_load.dart';
import 'web_files_screen.dart';
import 'web_pick_screen.dart';
import 'web_where.dart';

/// [node]: the note they go to; without one a new note is made in
/// [parentId]. [address] is opened and gathered from at once, [look] only
/// opened.
Future<void> openWebPhotos(
  BuildContext context, {
  Node? node,
  String? parentId,
  String? address,
  String? look,
  List<WebFile>? rest,
}) async {
  final page = context.services.openWeb();
  if (page == null) {
    Toasts.instance.show('Здесь сайты не открываются');
    return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => WebPhotosScreen(
        page: page,
        node: node,
        parentId: parentId,
        address: address,
        look: look,
        rest: rest,
      ),
    ),
  );
}

/// The pages photos of [n] were taken from.
List<String> sitesOf(Node n) => [
  if (n.data['web'] case final Map m)
    for (final MapEntry(:key, :value) in m.entries)
      if (value is Map) '$key',
];

/// Looks at the page [n] came from again: only new photos are ticked. Of
/// several pages one is chosen on the screen itself.
Future<void> checkSite(BuildContext context, Node n) => openWebPhotos(
  context,
  node: n,
  address: sitesOf(n).length == 1 ? sitesOf(n).single : null,
);

/// A page that was open when the app locked itself: the code to sign in with
/// comes in another app, and the page that asked for it must not be gone.
class KeptWeb {
  KeptWeb._();
  static ({WebPage page, String? node, String? parent, Object vault})? _now;
  static Timer? _till;

  static void keep(WebPage page, String? node, String? parent, Object vault) {
    drop();
    _now = (page: page, node: node, parent: parent, vault: vault);
    _till = Timer(const Duration(minutes: 15), drop);
  }

  static void drop() {
    _till?.cancel();
    _now?.page.leave();
    _now = null;
  }

  /// Opens it again after the way in; only in the notebook it was open in.
  static Future<void> back(BuildContext context) async {
    final k = _now;
    if (k == null) return;
    final v = context.vault;
    if (k.vault != v.store.root.path) return;
    _till?.cancel();
    _now = null;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => WebPhotosScreen(
          page: k.page,
          node: k.node == null ? null : v.get(k.node!),
          parentId: k.parent,
          going: true,
        ),
      ),
    );
  }
}

class WebPhotosScreen extends StatefulWidget {
  final WebPage page;
  final Node? node;
  final String? parentId;

  /// Opened and gathered from at once: what is new there.
  final String? address;

  /// Only opened.
  final String? look;

  /// Chapters left from the last time: gone into at once.
  final List<WebFile>? rest;

  /// The page is open already.
  final bool going;
  const WebPhotosScreen({
    this.rest,
    super.key,
    required this.page,
    this.node,
    this.parentId,
    this.address,
    this.look,
    this.going = false,
  });

  @override
  State<WebPhotosScreen> createState() => _WebPhotosScreenState();
}

class _WebPhotosScreenState extends State<WebPhotosScreen> {
  final _field = TextEditingController();
  final _focus = FocusNode();
  WebPage get _page => widget.page;

  late var _opened = widget.going;

  /// Closed by the lock, and not left by the user.
  var _locked = false;
  Vault? _vault;
  Future<void> _lock() async => _locked = true;
  var _gathering = false;
  var _stop = false;
  var _pages = false;
  var _looked = 1;
  WebGathering? _found;

  /// The part that is being marked on the page.
  WebArea? _area;
  Timer? _tick;

  /// No page needs more; a list without an end is stopped here.
  static const _most = 5000;

  @override
  void initState() {
    super.initState();
    _page.address.addListener(_moved);
    _page.loaded.addListener(_came);
    _field.text = _page.address.value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _vault = context.vault..beforeClose.add(_lock);
      unawaited(PcLink.instance.look(context.services));
    });
    if (widget.look case final u?) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _go(u);
        if (widget.rest case final l? when mounted) {
          final services = context.services;
          final agent = await _page.agent();
          final asker = WebAsker(services, agent, u, page: _page);
          if (mounted) {
            await _through(l, asker, '', to: WebPlace(into: widget.node));
          }
        }
      });
    }
    if (widget.address case final u?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _again(u));
    }
  }

  Future<void> _again(String u) async {
    await _go(u);
    // Not longer than a slow site takes; then the button is there anyway.
    for (var i = 0; i < 40 && _page.loaded.value < 100; i++) {
      if (!await _wait(500)) return;
    }
    if (!await _wait(800) || _gathering) return;
    // A comic is looked at again for its chapters: nothing to ask.
    final comic = isComicNote(widget.node);
    if (comic) await _look();
    if (mounted) await _gather(want: comic ? _offer.$3 : '');
  }

  @override
  void dispose() {
    _stop = true;
    _tick?.cancel();
    _sniffing?.cancel();
    _page.address.removeListener(_moved);
    _page.loaded.removeListener(_came);
    _vault?.beforeClose.remove(_lock);
    if (_opened && _locked) {
      KeptWeb.keep(
        _page,
        widget.node?.id,
        widget.parentId,
        _vault!.store.root.path,
      );
    } else {
      _page.leave();
    }
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------- what kind of page it is

  PageSniff? _sniff;
  var _chapters = const <WebFile>[];
  Timer? _sniffing;

  void _came() {
    _sniffing?.cancel();
    if (!mounted || _busy) return;
    if (_page.loaded.value < 100) {
      if (_sniff != null) setState(_forget);
      return;
    }
    // What the page draws by itself comes a little later.
    var times = 0;
    void look() => _sniffing = Timer(
      Duration(milliseconds: times == 0 ? 900 : 2500),
      () async {
        await _look();
        if (mounted && ++times < 3) look();
      },
    );
    look();
  }

  void _forget() {
    _sniff = null;
    _chapters = const [];
  }

  bool get _busy => _gathering || _going != null;

  Future<void> _look() async {
    if (!mounted || _busy || _area != null || !_opened) return;
    try {
      final x = PageSniff.of(await _page.run(sniffScript));
      if (!mounted || _busy || x == null) return;
      setState(() {
        _sniff = x;
        _chapters = chapterLinks(x.links);
      });
    } catch (_) {
      // The page is changing.
    }
  }

  /// Chapters of the page that the comic does not have.
  int get _new => newChapters(widget.node, _chapters).length;

  /// What the big button offers here, and what it takes.
  (String, IconData, String) get _offer {
    final x = _sniff;
    if (x == null) return ('Собрать всё', Icons.download, '');
    if (x.photos >= 3) {
      final c = openChapter(x.title, x.ahead, url: _page.address.value);
      if (c.number.isNotEmpty) {
        return ('Глава ${c.number}', Icons.auto_stories_outlined, 'photos');
      }
    } else if (_chapters.isNotEmpty) {
      final n = _new;
      return (
        n < _chapters.length && n > 0
            ? 'Новые главы: $n'
            : 'Главы: ${_chapters.length}',
        Icons.auto_stories_outlined,
        'chapters',
      );
    }
    return ('Собрать всё', Icons.download, '');
  }

  void _moved() {
    if (!mounted || _focus.hasFocus) return;
    _field.text = _page.address.value;
  }

  Future<void> _go([String? to]) async {
    final u = addressIn(to ?? _field.text);
    if (u == null) {
      Toasts.instance.show('Это не похоже на ссылку');
      return;
    }
    _focus.unfocus();
    _field.text = u;
    setState(() => _opened = true);
    await _page.open(phoneAddress(u));
  }

  Future<void> _paste() async {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted) return;
    final u = addressIn(t);
    if (u == null) {
      Toasts.instance.show('В буфере нет ссылки');
      return;
    }
    await _go(u);
  }

  Future<bool> _wait(int ms) async {
    for (var i = 0; i < ms && !_stop; i += 100) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return !_stop && mounted;
  }

  // ------------------------------------------------------ a part of the page

  Future<void> _mark(String act) async {
    WebArea? a;
    try {
      a = WebArea.of(await _page.run(areaScript(act)));
    } catch (_) {
      // The page is changing.
    }
    if (!mounted) return;
    if (a == null && (act == 'range' || act == 'block')) {
      Toasts.instance.show('Страница ещё открывается. Попробуйте чуть позже');
    }
    setState(() => _area = a);
    _tick?.cancel();
    // The page tells of no touch by itself.
    if (a != null) {
      _tick = Timer.periodic(
        const Duration(milliseconds: 350),
        (_) => unawaited(_ask()),
      );
    }
  }

  var _asking = false;
  Future<void> _ask() async {
    if (_asking || _gathering) return;
    _asking = true;
    try {
      final a = WebArea.of(await _page.run(areaScript('say')));
      if (!mounted || _gathering || _area == null) return;
      // Another page has come: nothing is marked on it.
      if (a == null) _tick?.cancel();
      if (a == null ||
          a.count != _area!.count ||
          a.whole != _area!.whole ||
          a.begun != _area!.begun ||
          a.miss != _area!.miss) {
        setState(() => _area = a);
      }
    } catch (_) {
      // Asked again soon.
    } finally {
      _asking = false;
    }
  }

  Future<void> _unmark() async {
    _tick?.cancel();
    setState(() => _area = null);
    try {
      await _page.run(areaScript('off'));
    } catch (_) {}
  }

  /// Goes down the page and gathers what stands there. [follow]: whether to
  /// go on to the next page it names.
  Future<WebGathering> _walk({
    required String script,
    required bool Function(String next) follow,
    WebArea? area,
    WebAsker? keeper,
  }) async {
    final g = _found = WebGathering();
    setState(() {
      _gathering = true;
      _stop = false;
      _looked = 1;
    });
    try {
      await _page.run(startScript);
      if (area != null) await _page.run(areaScript('top'));
    } catch (_) {}
    var idle = 0, tall = 0, silent = 0, after = 0;
    while (!_stop && mounted && g.things < _most) {
      PageLook? l;
      try {
        l = PageLook.of(await _page.run(script));
      } catch (_) {
        // The page is changing or does not allow it.
      }
      if (l == null) {
        if (++silent > 6) break;
        if (!await _wait(900)) break;
        continue;
      }
      silent = 0;
      final fresh = g.take(l);
      if (fresh && mounted) setState(() {});
      if (keeper != null) {
        for (final w in l.fresh.values) {
          if (w is WebPhoto) await keeper.keep(w);
        }
      }
      idle = fresh || !l.end || l.tall != tall ? 0 : idle + 1;
      tall = l.tall;
      // Both ends were seen; a step more for what comes late.
      if (area != null &&
          !area.block &&
          area.whole &&
          g.has(area.from) &&
          g.has(area.to) &&
          ++after > 2) {
        break;
      }
      // Several steps at the very end bring nothing: that is all of it. A
      // page with no photos yet may still be drawing itself.
      if (idle >= (g.things == 0 ? 14 : 5)) {
        if (l.next.isEmpty || !follow(l.next)) break;
        idle = 0;
        await _page.open(l.next);
        if (mounted) setState(() => _looked++);
        if (!await _wait(1500)) break;
      }
      await _wait(700);
    }
    if (mounted) setState(() => _gathering = false);
    return g;
  }

  /// [want]: what of the page is meant («chapters», «photos»); [inside]: the
  /// pages it leads to.
  Future<void> _gather({bool inside = false, String want = ''}) async {
    final from = _page.address.value;
    WebArea? area;
    if (_area != null) {
      try {
        area = WebArea.of(await _page.run(areaScript('say')));
      } catch (_) {}
      if (!mounted) return;
    }
    final agent = await _page.agent();
    if (!mounted) return;
    final asker = WebAsker(context.services, agent, from, page: _page);
    final seen = {from};
    final g = await _walk(
      script: collecting(links: true),
      area: area,
      keeper: asker,
      follow: (next) => _pages && area == null && seen.add(next),
    );
    if (!mounted) return;
    if (area != null) g.cut(area);
    final marked = area != null && area.links;
    final files = [
      for (final f in g.files)
        if (f.press == 0) f,
    ];
    final buttons = [
      for (final f in g.files)
        if (f.press > 0) f,
    ];
    final photos = g.photos;
    final chapters = marked ? g.pages : chapterLinks(g.pages);
    final pages = inside || photos.isEmpty && files.isEmpty && buttons.isEmpty
        ? g.pages
        : const <WebFile>[];
    final have = {
      if (chapters.isNotEmpty) 'chapters': chapters,
      if (files.isNotEmpty) 'files': files,
      if (buttons.isNotEmpty) 'buttons': buttons,
      if (photos.isNotEmpty) 'photos': photos,
      if (pages.isNotEmpty && chapters.isEmpty) 'pages': pages,
    };
    if (have.isEmpty) {
      Toasts.instance.show(
        'Ни фото, ни файлов здесь не нашлось. Если сайт просит войти, '
        'войдите и попробуйте ещё раз',
      );
      return;
    }
    // What came from this page before were photos.
    final what = have.containsKey(want)
        ? want
        : inside
        ? have.containsKey('chapters')
              ? 'chapters'
              : 'pages'
        : have.length == 1
        ? have.keys.single
        : widget.address != null && photos.isNotEmpty && chapters.isEmpty
        ? 'photos'
        : await _what(have);
    if (what == null || !mounted) return;
    final more = have.length > 1;
    if (what == 'photos') {
      final done = await Navigator.push<Object>(
        context,
        MaterialPageRoute(
          builder: (_) => WebPickScreen(
            found: g,
            address: from,
            asker: asker,
            node: widget.node,
            parentId: widget.parentId,
          ),
        ),
      );
      if (done is WebOnward) return _onward(done, g, asker);
      if (done == true && _nextOne()) return;
      await _after(done == true, more);
      return;
    }
    final done = await Navigator.push<Object>(
      context,
      MaterialPageRoute(
        builder: (_) => WebFilesScreen(
          files: have[what]! as List<WebFile>,
          address: from,
          title: g.title,
          asker: asker,
          node: widget.node,
          parentId: widget.parentId,
          chapters: what == 'chapters',
        ),
      ),
    );
    if (done is List<WebFile> && done.isNotEmpty && mounted) {
      if (_area != null) await _unmark();
      if (!mounted) return;
      done.first.press > 0
          ? await _touch(done, asker, g.title)
          : await _through(done, asker, g.title);
      return;
    }
    await _after(done == true, more);
  }

  /// A chapter of a comic is taken: the browser stays for the next one.
  bool _nextOne() {
    final c = _sniff == null
        ? ''
        : openChapter(
            _sniff!.title,
            _sniff!.ahead,
            url: _page.address.value,
          ).number;
    if (c.isEmpty || !mounted) return false;
    Toasts.instance.show('Качаю. Можно открыть следующую главу');
    return true;
  }

  // ---------------------------------------------------- one page after another

  /// What goes on by itself now, in words; null = nothing does.
  String? _going;

  /// Why it waits for the user.
  String? _stuck;
  Completer<String>? _say;

  Future<String> _askUser(String why) async {
    final c = _say = Completer<String>();
    setState(() => _stuck = why);
    final x = await c.future;
    if (mounted) setState(() => _stuck = null);
    return mounted ? x : 'enough';
  }

  Future<bool> _openPage(String url) async {
    await _page.open(url);
    await _wait(600);
    for (var i = 0; i < 60 && _page.loaded.value < 100; i++) {
      if (!await _wait(500)) return false;
    }
    return _wait(900);
  }

  /// To the next chapter; false = the page did not go there.
  Future<bool> _toNext(PageAhead a) async {
    if (a.url.isNotEmpty) return _openPage(a.url);
    final was = _page.address.value;
    try {
      if (!'${await _page.run(pressScript(a.press))}'.contains('1')) {
        return false;
      }
    } catch (_) {
      return false;
    }
    for (var i = 0; i < 40 && _page.address.value == was; i++) {
      if (!await _wait(400)) return false;
    }
    if (_page.address.value == was) return false;
    for (var i = 0; i < 60 && _page.loaded.value < 100; i++) {
      if (!await _wait(500)) return false;
    }
    return _wait(900);
  }

  /// From a chapter to the next ones, as its own page names them.
  Future<void> _onward(WebOnward o, WebGathering g, WebAsker asker) async {
    final run = o.run;
    String bare(String u) => u.split('#').first;
    final seen = {bare(asker.referer)};
    var ahead = g.ahead;
    var last = o.name.number;
    var took = 0, passed = 0;
    String? why;
    _stop = false;
    if (o.more != webAllAhead) run.all = 1 + o.more;
    while (took + passed < o.more && !run.stopped) {
      if (!ahead.any) {
        why = 'Дальше глав нет';
        break;
      }
      setState(
        () => _going = o.more == webAllAhead
            ? 'Следующая глава · взято ${took + 1}'
            : 'Следующая глава · ${took + passed + 1} из ${o.more}',
      );
      if (!await _toNext(ahead)) {
        if (!_stop) why = 'Следующая глава не открылась';
        break;
      }
      final url = _page.address.value;
      if (!seen.add(bare(url))) break;
      final own = asker.at(url);
      late WebGathering at;
      var pages = const <WebPhoto>[];
      Future<void> walk() async {
        final others = {asker.referer, ?_sniff?.ahead.url, ...seen};
        at = await _walk(
          script: collecting(links: true),
          keeper: own,
          follow: (next) =>
              next != _found?.ahead.url &&
              samePart(url, next, others) &&
              seen.add(bare(next)),
        );
        pages = chapterOn(at);
      }

      await walk();
      if (!mounted || _stop) break;
      if (pages.length < 2 && await _wait(2000)) await walk();
      if (!mounted || _stop) break;
      // After the last one sites lead to the comic itself.
      if (pages.length < 2 && !at.ahead.any) {
        why = 'Дальше глав нет';
        break;
      }
      var leave = false;
      while (pages.length < 2 && !leave) {
        final x = await _askUser(
          'Здесь не видно страниц главы. Если сайт просит войти или нажать '
          'что-то, сделайте это и нажмите «Ещё раз»',
        );
        if (x != 'again') {
          leave = true;
          break;
        }
        _stop = false;
        await walk();
        if (!mounted || _stop) leave = true;
      }
      if (leave || !mounted) break;
      var name = openChapter(at.title, at.ahead, url: url);
      final before = double.tryParse(last);
      if (name.number.isEmpty && before != null) {
        name = (
          volume: name.volume,
          number: '${before.floor() + 1}',
          name: name.name == at.title ? '' : name.name,
        );
      }
      if (name.number.isNotEmpty) last = name.number;
      ahead = at.ahead;
      if (newChapters(run.n, [
        WebFile(url: url, label: 'Глава ${name.number}', page: true),
      ]).isEmpty) {
        passed++;
        run.all = math.max(1 + took, run.all - 1);
        continue;
      }
      took++;
      run.all = math.max(run.all, 1 + took);
      run.add(
        WebChapter(
          url: url,
          label: at.title,
          name: name,
          photos: pages,
          asker: own,
        ),
      );
      while (run.waiting > 2 && !run.stopped) {
        if (!await _wait(500)) break;
      }
      if (_stop) break;
    }
    run
      ..all = 1 + took
      ..close();
    if (!mounted) return;
    setState(() => _going = null);
    Toasts.instance.show(
      [
        ?why,
        'Глав собрано: ${1 + took}',
        if (passed > 0) 'уже были: $passed',
      ].join('. '),
    );
    _came();
  }

  /// Each of [l] is opened, its pages gathered and given to the comic.
  Future<void> _through(
    List<WebFile> l,
    WebAsker asker,
    String title, {
    WebPlace? to,
  }) async {
    final place =
        to ??
        await askWebPlace(
          context,
          node: widget.node,
          parentId: widget.parentId,
          title: title,
          chapters: l.length,
          url: l.first.url,
        );
    if (place == null || !mounted) return;
    final v = context.vault;
    final n = await place.comic(v, widget.parentId ?? widget.node?.parentId);
    if (!mounted) return;
    final names = webChapters(l);
    final others = {
      for (final f in [..._chapters, ...l]) f.url,
    };
    final run = WebChaptersRun(
      v: v,
      asker: asker,
      n: n,
      address: asker.referer,
      all: l.length,
      fresh: place.into == null,
    );
    var empty = 0, given = 0, added = 0;
    _stop = false;
    for (var i = 0; i < l.length && !run.stopped; i++) {
      final f = l[i];
      final name = names[f]!;
      final said = name.number.isEmpty ? f.label : 'Глава ${name.number}';
      setState(() => _going = '$said · ${i + 1} из ${l.length}');
      if (!await _openPage(f.url)) break;
      final own = asker.at(f.url);
      final seen = {f.url};
      Future<WebGathering> walk() => _walk(
        script: collecting(links: true),
        keeper: own,
        follow: (next) => samePart(f.url, next, others) && seen.add(next),
      );
      var g = await walk();
      if (!mounted || _stop) break;
      var pages = chapterOn(g);
      // Drawn late, or the site asks for something first.
      if (pages.isEmpty && g.files.isEmpty) {
        if (!await _wait(2000)) break;
        g = await walk();
        pages = chapterOn(g);
      }
      if (!mounted || _stop) break;
      if (pages.length < 2 && g.files.isNotEmpty && g.files.length < 4) {
        // No pages but the chapter as a file.
        for (final x in g.files) {
          if (x.press > 0) {
            await _touchOne(x, own, title, f.label);
          } else {
            _one(own, x, title);
          }
        }
        run.all--;
        given++;
        empty = 0;
        continue;
      }
      if (pages.length < 2 && (given == 0 || empty > 0)) {
        final x = await _askUser(
          pages.isEmpty
              ? 'Здесь не видно страниц. Если сайт просит войти или нажать '
                    'что-то, сделайте это и нажмите «Ещё раз»'
              : 'Здесь видна только одна страница. Если у сайта есть чтение '
                    'лентой, включите его и нажмите «Ещё раз»',
        );
        if (x == 'enough') break;
        if (x == 'again') {
          i--;
          continue;
        }
      }
      if (pages.isEmpty) {
        empty++;
        run.missed[said] = 'на странице не нашлось фото';
        run.all--;
        continue;
      }
      empty = 0;
      given++;
      added++;
      run.todo = l.sublist(i + 1);
      run.add(
        WebChapter(
          url: f.url,
          label: f.label,
          name: name,
          photos: pages,
          asker: own,
        ),
      );
      // Not further ahead than what is being taken.
      while (run.waiting > 2 && !run.stopped) {
        if (!await _wait(500)) break;
      }
      if (_stop) break;
    }
    run.close();
    // A comic made for nothing.
    if (added == 0 && run.fresh) await v.trash(n.id);
    if (!mounted) return;
    setState(() => _going = null);
    Toasts.instance.show(
      given == 0
          ? 'Ничего не нашлось'
          : 'Страницы собраны, остальное докачается само',
    );
    await _page.open(asker.referer);
  }

  void _one(WebAsker asker, WebFile f, String title) => loadOneMore(
    WebFilesRun(
      asker: asker,
      address: asker.referer,
      title: title,
      files: [f],
      vault: context.vault.store.root.path,
      nodeId: widget.node?.id,
      parentId: widget.parentId,
    ),
  );

  /// Touches the button [f] and takes the file the site gives for it.
  Future<bool> _touchOne(
    WebFile f,
    WebAsker asker,
    String title,
    String label,
  ) async {
    _page.wish.value = null;
    final at = _page.address.value;
    try {
      if (!'${await _page.run(pressScript(f.press))}'.contains('1')) {
        return false;
      }
    } catch (_) {
      return false;
    }
    for (var i = 0; i < 80; i++) {
      if (!await _wait(250)) return false;
      final w = _page.wish.value;
      if (w != null && w.file) {
        final name = w.inside
            ? await _page.nameOf(w.url)
            : nameInAddress(w.url);
        _page.wish.value = null;
        if (!mounted) return false;
        _one(asker, WebFile(url: w.url, name: name, label: label), title);
        return true;
      }
      if (_page.address.value != at) return false;
    }
    return false;
  }

  /// The buttons [l] one after another.
  Future<void> _touch(List<WebFile> l, WebAsker asker, String title) async {
    _stop = false;
    var got = 0, no = 0;
    for (final (i, f) in l.indexed) {
      setState(() => _going = 'Нажимаю «Скачать» · ${i + 1} из ${l.length}');
      if (await _touchOne(f, asker, title, f.label)) {
        got++;
        no = 0;
      } else if (!mounted || _stop || ++no > 1) {
        break;
      }
      if (!await _wait(1200)) break;
    }
    if (!mounted) return;
    setState(() => _going = null);
    Toasts.instance.show(
      got == l.length
          ? 'Качаю файлы: $got'
          : got == 0
          ? 'Кнопка на сайте не отдала файл. Посмотрите, что он просит, '
                'и нажмите её сами'
          : 'Качаю файлы: $got из ${l.length}. Дальше сайт не отдал',
    );
  }

  /// The page stays when there is more on it to take.
  Future<void> _after(bool done, bool more) async {
    if (!done || !mounted) return;
    if (!more) {
      Navigator.pop(context);
    } else if (_area != null) {
      await _unmark();
    }
  }

  Future<String?> _what(Map<String, List<Object>> have) {
    final kinds = <String, int>{};
    for (final f in have['files'] ?? const []) {
      final e = (f as WebFile).ext;
      kinds.update(e.isEmpty ? 'другое' : e, (n) => n + 1, ifAbsent: () => 1);
    }
    // A page of a chapter names other chapters too.
    final read = chapterPages([
      for (final x in have['photos'] ?? const [])
        if (x is WebPhoto) x,
    ]).length;
    final order = [
      if (read >= 5) 'photos',
      'chapters',
      'files',
      'buttons',
      if (read < 5) 'photos',
      'pages',
    ];
    (Key, IconData, String, String?) row(String k, int n) => switch (k) {
      'chapters' => (
        const Key('webTakeChapters'),
        Icons.auto_stories_outlined,
        'Главы по ссылкам: $n',
        'Зайти в каждую и собрать страницы в комикс',
      ),
      'files' => (
        const Key('webTakeFiles'),
        Icons.folder_zip_outlined,
        'Файлы: $n',
        [for (final e in kinds.entries) '${e.key} ${e.value}'].join(', '),
      ),
      'buttons' => (
        const Key('webTakeButtons'),
        Icons.file_download_outlined,
        'Кнопки «Скачать»: $n',
        'Нажать каждую и принять файл',
      ),
      'photos' => (
        const Key('webTakePhotos'),
        Icons.photo_library_outlined,
        'Фото: $n',
        null,
      ),
      _ => (
        const Key('webTakePages'),
        Icons.travel_explore,
        'Страницы по ссылкам: $n',
        'Зайти на каждую и взять фото или файл оттуда',
      ),
    };
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Что взять отсюда?')),
              for (final k in order)
                if (have[k] case final l?)
                  if (row(k, l.length) case (
                    final key,
                    final icon,
                    final t,
                    final sub,
                  ))
                    ListTile(
                      key: key,
                      leading: Icon(icon),
                      title: Text(t),
                      subtitle: sub == null ? null : Text(sub),
                      onTap: () => Navigator.pop(c, k),
                    ),
            ],
          ),
        ),
      ),
    );
  }

  /// A file touched on the page.
  Future<void> _takeOne(WebWish w) async {
    _page.wish.value = null;
    final agent = await _page.agent();
    final name = w.inside ? await _page.nameOf(w.url) : nameInAddress(w.url);
    if (!mounted) return;
    final at = _page.address.value;
    _one(
      WebAsker(context.services, agent, at, page: _page),
      WebFile(url: w.url, name: name),
      _sniff?.title ?? Uri.tryParse(at)?.host ?? '',
    );
    Toasts.instance.show('Качаю. Можно нажать и на следующий');
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_opened,
    onPopInvokedWithResult: (did, _) async {
      if (did) return;
      if (_busy) {
        setState(() => _stop = true);
        _say?.complete('enough');
        _say = null;
        return;
      }
      if (_area != null) {
        await _unmark();
        return;
      }
      final nav = Navigator.of(context);
      if (!await _page.back() && mounted) nav.pop();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const Key('webClose'),
          icon: const Icon(Icons.close),
          tooltip: 'Закрыть',
          onPressed: () => Navigator.pop(context),
        ),
        titleSpacing: 0,
        title: TextField(
          key: const Key('webAddress'),
          controller: _field,
          focusNode: _focus,
          enabled: !_busy,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          autocorrect: false,
          style: const TextStyle(fontSize: 15),
          decoration: const InputDecoration(
            hintText: 'Ссылка на альбом или страницу',
            isDense: true,
          ),
          onTap: () => _field.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _field.text.length,
          ),
          onSubmitted: (_) => _go(),
        ),
        actions: [
          PopupMenuButton<String>(
            key: const Key('webMore'),
            enabled: !_busy,
            onSelected: (x) async {
              switch (x) {
                case 'reload':
                  await _page.reload();
                case 'all':
                  await _gather();
                case 'inside':
                  await _gather(inside: true);
                case 'pages':
                  setState(() => _pages = !_pages);
                case 'outside':
                  await context.services.openUrl(_page.address.value);
                case 'forget':
                  await _page.forget();
                  if (_opened) await _page.reload();
                  Toasts.instance.show('Вы вышли со всех сайтов');
              }
            },
            itemBuilder: (_) => [
              if (_opened)
                const PopupMenuItem(value: 'reload', child: Text('Обновить')),
              if (_opened)
                const PopupMenuItem(
                  key: Key('webOutside'),
                  value: 'outside',
                  child: Text('Открыть в браузере телефона'),
                ),
              if (_opened && _offer.$3.isNotEmpty)
                const PopupMenuItem(
                  key: Key('webAll'),
                  value: 'all',
                  child: Text('Собрать всё на странице'),
                ),
              if (_opened)
                const PopupMenuItem(
                  key: Key('webInside'),
                  value: 'inside',
                  child: Text('Зайти на страницы по ссылкам'),
                ),
              CheckedPopupMenuItem(
                key: const Key('webPages'),
                value: 'pages',
                checked: _pages,
                child: const Text('Листать на следующие страницы'),
              ),
              const PopupMenuItem(
                key: Key('webForget'),
                value: 'forget',
                child: Text('Выйти со всех сайтов'),
              ),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: ValueListenableBuilder(
            valueListenable: _page.loaded,
            builder: (_, n, _) => n >= 100 || !_opened
                ? const SizedBox(height: 2)
                : LinearProgressIndicator(minHeight: 2, value: n / 100),
          ),
        ),
      ),
      body: _opened
          ? Stack(
              children: [
                // Scrolled by itself while it gathers: not to be touched.
                AbsorbPointer(
                  absorbing: _busy && _stuck == null,
                  child: _page.view(),
                ),
              ],
            )
          : _start(context),
      bottomNavigationBar: !_opened
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ValueListenableBuilder(
                  valueListenable: _page.wish,
                  builder: (context, w, _) =>
                      w == null || _busy && _stuck == null
                      ? const SizedBox.shrink()
                      : _wish(context, w),
                ),
                _bar(context),
              ],
            ),
    ),
  );

  /// The site would like to lead elsewhere.
  Widget _wish(BuildContext context, WebWish w) => Material(
    color: NColors.panelLight,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(w.words, key: const Key('webWish'), maxLines: 3),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const Key('webWishOpen'),
                onPressed: () async {
                  if (w.file) return _takeOne(w);
                  await _page.allow(w);
                  if (!w.app || !context.mounted) return;
                  if (await context.services.openUrl(w.url)) return;
                  if (w.instead.isNotEmpty) {
                    await _page.open(w.instead);
                  } else {
                    Toasts.instance.show('На телефоне нет такого приложения');
                  }
                },
                child: Text(w.file ? 'СКАЧАТЬ' : 'ОТКРЫТЬ'),
              ),
              TextButton(
                key: const Key('webWishStay'),
                onPressed: () => _page.wish.value = null,
                child: Text(w.file ? 'НЕ НАДО' : 'ОСТАТЬСЯ ЗДЕСЬ'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _bar(BuildContext context) => Material(
    color: NColors.panel,
    child: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        child: _stuck != null
            ? _waiting(context, _stuck!)
            : _busy
            ? Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _going == null
                          ? 'Листаю и собираю: ${_found?.things ?? 0}'
                                '${_looked > 1 ? ' · страница $_looked' : ''}'
                          : '$_going'
                                '${_gathering ? ' · фото ${_found?.things ?? 0}' : ''}',
                      key: const Key('webCount'),
                    ),
                  ),
                  TextButton(
                    key: const Key('webEnough'),
                    onPressed: () => setState(() => _stop = true),
                    child: const Text('ХВАТИТ'),
                  ),
                ],
              )
            : _area != null
            ? _marking(context, _area!)
            : Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('webArea'),
                      icon: const Icon(Icons.highlight_alt),
                      label: const Text('Участок'),
                      onPressed: () => _mark('range'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('webGather'),
                      icon: Icon(_offer.$2),
                      label: Text(
                        _offer.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () => _gather(want: _offer.$3),
                    ),
                  ),
                ],
              ),
      ),
    ),
  );

  /// It cannot go on by itself.
  Widget _waiting(BuildContext context, String why) {
    void say(String x) {
      _say?.complete(x);
      _say = null;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_going ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(why, key: const Key('webStuck')),
        Wrap(
          alignment: WrapAlignment.end,
          children: [
            TextButton(
              key: const Key('webEnough'),
              onPressed: () => say('enough'),
              child: const Text('ХВАТИТ'),
            ),
            TextButton(
              key: const Key('webSkipPage'),
              onPressed: () => say('skip'),
              child: const Text('ДАЛЬШЕ'),
            ),
            FilledButton(
              key: const Key('webAgain'),
              onPressed: () => say('again'),
              child: const Text('Ещё раз'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _marking(BuildContext context, WebArea a) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        a.miss
            ? 'Здесь нечего взять. Коснитесь самого фото, файла или ссылки '
                  'на главу'
            : a.block
            ? a.whole
                  ? 'Весь список: ${a.words}. Лишнее снимайте касанием'
                  : 'Коснитесь любого фото, файла или главы из списка'
            : a.whole
            ? 'Выбрано: ${a.words}. Лишнее снимайте касанием, дальше по '
                  'странице можно добавить'
            : a.begun
            ? 'Первое отмечено. Листайте и коснитесь последнего'
            : 'Коснитесь первого: фото, файла или главы',
        key: const Key('webAreaSays'),
      ),
      const SizedBox(height: 6),
      Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          TextButton(
            key: const Key('webAreaOff'),
            onPressed: _unmark,
            child: const Text('ОТМЕНА'),
          ),
          if (a.block && a.whole)
            TextButton(
              key: const Key('webAreaWide'),
              onPressed: () => _mark('wide'),
              child: const Text('ШИРЕ'),
            )
          else if (!a.begun)
            TextButton(
              key: const Key('webAreaKind'),
              onPressed: () => _mark(a.block ? 'range' : 'block'),
              child: Text(a.block ? 'ОТСЮДА ДОСЮДА' : 'ВЕСЬ СПИСОК'),
            )
          else
            TextButton(
              key: const Key('webAreaAgain'),
              onPressed: () => _mark('range'),
              child: const Text('ЗАНОВО'),
            ),
          if (a.begun)
            FilledButton(
              key: const Key('webGather'),
              onPressed: a.count == 0 ? null : _gather,
              child: Text(a.whole ? 'Собрать' : 'До конца страницы'),
            ),
        ],
      ),
    ],
  );

  Widget _start(BuildContext context) {
    final before = [
      if (widget.node?.data['web'] case final Map m)
        for (final MapEntry(:key, :value) in m.entries)
          if (value is Map) ('$key', (value['got'] as Map?)?.length ?? 0),
    ];
    final dim = TextStyle(color: NColors.textDim, height: 1.4);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.icon(
          key: const Key('webPaste'),
          icon: const Icon(Icons.content_paste),
          label: const Text('Вставить ссылку'),
          onPressed: _paste,
        ),
        if (!context.app.isDecoy)
          ListenableBuilder(
            listenable: PcLink.instance,
            builder: (context, _) {
              final n = PcLink.instance.ofSites.length;
              if (n == 0) return const SizedBox.shrink();
              return ListTile(
                key: const Key('webWaiting'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_zip_outlined),
                title: Text('Скачано и ждёт разбора: $n'),
                subtitle: const Text('Разложить по комиксам или удалить'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(builder: (_) => const PcFilesScreen()),
                ),
              );
            },
          ),
        if (before.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            'Отсюда уже качали',
            style: TextStyle(
              color: context.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final (i, (u, n)) in before.indexed)
            ListTile(
              key: Key('webBefore_$i'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.sync),
              title: Text(
                u.replaceFirst(RegExp(r'^https?://'), ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('Взято: $n. Открыть и взять только новое'),
              onTap: () => _go(u),
            ),
        ],
        const SizedBox(height: 20),
        Text(
          '1. Вставьте ссылку на альбом ВК или страницу сайта\n'
          '2. Если сайт просит войти, войдите прямо в нём: пароль видит '
          'только сайт\n'
          '3. Большая кнопка внизу сама подскажет, что здесь: глава, список '
          'глав, фото или файлы. «Участок»: только отсюда досюда\n'
          '4. Отметьте нужные. Те, что у вас уже есть, приложение покажет',
          style: dim,
        ),
        const SizedBox(height: 14),
        Text(
          'Берётся только то, что сайт показывает вам самим. Если он не '
          'отдаёт картинки, приложение так и скажет.',
          style: dim.copyWith(fontSize: 12),
        ),
      ],
    );
  }
}
