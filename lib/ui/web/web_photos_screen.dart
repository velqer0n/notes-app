/// «Фото с сайта»: the page opened inside the app (signed in by hand if it
/// asks), scrolled to its end by itself, its photos gathered in order.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/book_reader.dart';
import '../../data/models.dart';
import '../../data/story.dart' show isStory, partsLabel;
import '../../data/templates.dart' show storyRead, storyReading;
import '../../data/vault.dart' show Vault;
import '../../data/web_about.dart';
import '../../data/web_chapters.dart';
import '../../data/web_files.dart';
import '../../data/web_list.dart';
import '../../data/web_photos.dart';
import '../../data/web_ready.dart';
import '../../data/web_taught.dart';
import '../../data/web_ways.dart';
import '../../services/web_page.dart';
import '../app_scope.dart';
import '../../services/pc_link.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show openNode;
import '../story/story_add.dart' show fillStory, keepBooks;
import '../pc_files_screen.dart';
import '../theme.dart';
import '../widgets/work_bar.dart' show WorkScreen;
import 'web_article_ui.dart';
import 'web_chapters_load.dart';
import 'web_download.dart';
import 'web_files_load.dart';
import 'web_files_screen.dart';
import 'web_pick_screen.dart';
import 'web_sites.dart';
import 'web_text.dart';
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
  bool whole = false,
  bool text = false,
  bool article = false,
  bool about = false,
  WebReady? ready,
}) async {
  // The browser may be open in several tabs, each a page of its own; a phone
  // does not hold many.
  final tabs = _WebPhotosScreenState._tabs;
  if (tabs.length >= webTabsMost) {
    Toasts.instance.show(
      'Открыто вкладок: ${tabs.length}, больше телефон не потянет. Закройте '
      'лишнюю',
    );
    (tabs.where((t) => !t._works).firstOrNull ?? tabs.first)._unfold();
    return;
  }
  final page = context.services.openWeb();
  if (page == null) {
    Toasts.instance.show('Здесь сайты не открываются');
    return;
  }
  final closed = Completer<void>();
  final screen = WebPhotosScreen(
    key: GlobalKey(),
    page: page,
    node: node,
    parentId: parentId,
    address: address,
    look: look,
    rest: rest,
    whole: whole,
    text: text,
    article: article,
    about: about,
    ready: ready,
    closed: closed,
  );
  unawaited(
    Navigator.push<void>(context, MaterialPageRoute(builder: (_) => screen)),
  );
  // Made small it still goes on: this is over when that is.
  await closed.future;
}

/// So many pages at once and no more.
const webTabsMost = 5;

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

/// What a site says of the comic [n], in place of Shikimori: its page is
/// opened by the user or is the one the chapters came from.
Future<void> aboutFromSite(BuildContext context, Node n) => openWebPhotos(
  context,
  node: n,
  look: sitesOf(n).length == 1 ? sitesOf(n).single : null,
  about: true,
);

/// A page that was open when the app locked itself: the code to sign in with
/// comes in another app, and the page that asked for it must not be gone.
class KeptWeb {
  KeptWeb._();
  static final _all =
      <({WebPage page, String? node, String? parent, Object vault})>[];
  static Timer? _till;

  /// [first]: the one that was looked at, if there were several.
  static void keep(
    WebPage page,
    String? node,
    String? parent,
    Object vault, {
    bool first = true,
  }) {
    if (_all.any((k) => k.vault != vault)) drop();
    final k = (page: page, node: node, parent: parent, vault: vault);
    first ? _all.insert(0, k) : _all.add(k);
    _till?.cancel();
    _till = Timer(const Duration(minutes: 15), drop);
  }

  static void drop() {
    _till?.cancel();
    for (final k in _all) {
      k.page.leave();
    }
    _all.clear();
  }

  /// Opens it again after the way in; only in the notebook it was open in.
  static Future<bool> back(BuildContext context, {WebReady? ready}) async {
    final k = _all.firstOrNull;
    if (k == null) return false;
    final v = context.vault;
    if (k.vault != v.store.root.path) return false;
    final same = ready != null && ready.node == k.node;
    _till?.cancel();
    final rest = _all.sublist(1);
    _all.clear();
    // The other tabs are there, too.
    final over = Navigator.of(context).overlay;
    for (final r in rest) {
      if (over == null) {
        r.page.leave();
        continue;
      }
      late final OverlayEntry e;
      final tab = WebPhotosScreen(
        key: GlobalKey(),
        page: r.page,
        node: r.node == null ? null : v.get(r.node!),
        parentId: r.parent,
        going: true,
        folded: () => e,
      );
      over.insert(e = OverlayEntry(builder: (_) => tab));
    }
    final screen = WebPhotosScreen(
      key: GlobalKey(),
      page: k.page,
      node: k.node == null ? null : v.get(k.node!),
      parentId: k.parent,
      going: true,
      ready: same ? ready : null,
    );
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    return true;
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

  /// The link is of a comic: all of its chapters are wanted.
  final bool whole;

  /// The link is of a story: its parts are wanted.
  final bool text;

  /// Saves the page as a note as soon as it is open.
  final bool article;

  /// What the page says of the comic is wanted: its button is in sight.
  final bool about;

  /// A list that stood open over the page when the app was closed.
  final WebReady? ready;

  /// Told when it is gone, made small in between or not.
  final Completer<void>? closed;

  /// It comes back as a tab behind another.
  final OverlayEntry Function()? folded;
  const WebPhotosScreen({
    this.closed,
    this.folded,
    this.ready,
    this.whole = false,
    this.text = false,
    this.article = false,
    this.about = false,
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
  Future<void> _lock() async {
    _locked = true;
    await _keepReady();
    // Over the lock nothing may stand.
    _close();
  }

  // ------------------------------------------- made small while it works

  /// Those that stand small in the corner or wait behind, and the one that is
  /// open.
  static final _tabs = <_WebPhotosScreenState>[];
  static _WebPhotosScreenState? _now;
  static final _told = ValueNotifier<int>(0);
  static void _tell() => scheduleMicrotask(() => _told.value++);

  /// Busy with something, or waits for the user: seen in the corner.
  bool get _works =>
      _gathering || _going != null || _stuck != null || _wanted != null;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    // What it does is seen in the corner and in the list of tabs.
    if (_entry != null) _tell();
  }

  String get _called {
    final t = comicNameOf(_sniff?.title ?? '');
    return t.isNotEmpty
        ? t
        : _page.address.value.isEmpty
        ? 'Новая вкладка'
        : _host(_page.address.value);
  }

  OverlayEntry? _entry;
  final _viewKey = GlobalKey();
  static Offset _corner = const Offset(12, 96);
  Size _room = const Size(360, 640);

  /// Waits for the user to open it again.
  Completer<void>? _wanted;

  /// The same screen goes over to a small window above everything: the page
  /// has to be drawn somewhere, or the browser stops it.
  void _fold() {
    final route = ModalRoute.of(context);
    final nav = Navigator.of(context);
    final over = nav.overlay;
    if (_entry != null || route == null || over == null) return;
    _focus.unfocus();
    final screen = widget;
    _tabs.add(this);
    if (_now == this) _now = null;
    _tell();
    final e = _entry = OverlayEntry(builder: (_) => screen);
    nav.removeRoute(route);
    over.insert(e);
    setState(() {});
  }

  /// Left while chapters are being gathered: they go on beside the app, as
  /// nobody else would look for the next ones.
  void _aside() {
    _fold();
    if (_entry != null) {
      Toasts.instance.show(
        'Собираю дальше в маленьком окне. Чтобы остановить, нажмите на него '
        'и «Хватит»',
      );
    }
  }

  Future<void> _unfold() async {
    if (_entry == null || !mounted) return;
    // In the place of the one that is open, unless a list lies over that.
    if (_now case final w?
        when w != this &&
            w.mounted &&
            (ModalRoute.of(w.context)?.isCurrent ?? false)) {
      w._fold();
      await WidgetsBinding.instance.endOfFrame;
    }
    final e = _entry;
    if (e == null || !mounted) return;
    final nav = Navigator.of(context);
    final screen = widget;
    _tabs.remove(this);
    _entry = null;
    _now = this;
    _tell();
    if (_ready case final r?) _readyIs(r);
    e
      ..remove()
      ..dispose();
    unawaited(nav.push<void>(MaterialPageRoute(builder: (_) => screen)));
    setState(() {});
    _wanted?.complete();
    _wanted = null;
    if (_calling case final id?) Toasts.instance.dismiss(id);
    _calling = null;
  }

  /// Done while small: goes by itself.
  void _close() {
    final e = _entry;
    if (e == null) return;
    _tabs.remove(this);
    _entry = null;
    _tell();
    e
      ..remove()
      ..dispose();
  }

  /// The message that calls back to the small window; gone with it, or it
  /// would lie over the buttons.
  int? _calling;
  void _call(String what) {
    Toasts.instance.show(what, action: ToastAction('ОТКРЫТЬ', _unfold));
    _calling = Toasts.instance.items.last.id;
  }

  /// Something is to be chosen: not pushed upon who is busy elsewhere.
  Future<bool> _wait4User() async {
    if (_entry == null) return mounted;
    final c = _wanted ??= Completer<void>();
    setState(() {});
    _call('С сайта собрано, осталось выбрать');
    await c.future;
    return mounted;
  }

  Widget _view() => KeyedSubtree(key: _viewKey, child: _page.view());

  /// Tabs to go back to, when none of them is open or at work.
  Widget _waits(BuildContext context) {
    final idle =
        _tabs.firstOrNull == this &&
        _now == null &&
        !_tabs.any((t) => t._works);
    return Stack(
      children: [
        // Kept alive, not drawn.
        Offstage(
          child: SizedBox.fromSize(size: _room, child: _view()),
        ),
        if (idle)
          Positioned(
            right: _corner.dx,
            bottom: _corner.dy,
            child: Material(
              elevation: 6,
              color: NColors.panel,
              shape: StadiumBorder(side: BorderSide(color: NColors.border)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    key: const Key('webTabsBack'),
                    customBorder: const StadiumBorder(),
                    onTap: () => _tabs.last._unfold(),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                      child: Row(
                        children: [
                          const Icon(Icons.language, size: 20),
                          const SizedBox(width: 8),
                          Text('Вкладок: ${_tabs.length}'),
                        ],
                      ),
                    ),
                  ),
                  InkWell(
                    key: const Key('webTabsDrop'),
                    customBorder: const CircleBorder(),
                    onTap: () {
                      for (final t in [..._tabs]) {
                        t._close();
                      }
                    },
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.close, size: 20),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// Another page beside this one: each gathers and downloads by itself.
  Future<void> _newTab() async {
    final nav = Navigator.of(context);
    final parent = widget.parentId ?? widget.node?.parentId;
    if (_tabs.length + 1 >= webTabsMost) {
      Toasts.instance.show(
        'Вкладок уже ${_tabs.length + 1}, больше телефон не потянет',
      );
      return;
    }
    _fold();
    // One screen leaves its place before another takes it.
    await WidgetsBinding.instance.endOfFrame;
    if (nav.mounted) unawaited(openWebPhotos(nav.context, parentId: parent));
  }

  Future<void> _showTabs() async {
    final to = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(
                  title: Text('Вкладки'),
                  subtitle: Text(
                    'Пока одна собирает и качает, в другой можно искать дальше',
                  ),
                ),
                for (final (i, t) in [this, ..._tabs].indexed)
                  ListTile(
                    key: Key('webTab_$i'),
                    leading: t._works
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            i == 0 ? Icons.check : Icons.language,
                            color: i == 0 ? context.accent : null,
                          ),
                    title: Text(
                      t._called,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      t._stuck != null
                          ? 'Нужна ваша помощь'
                          : t._wanted != null
                          ? 'Собрано, осталось выбрать'
                          : t._going ??
                                (t._gathering
                                    ? 'Собираю'
                                    : t._page.address.value),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: i == 0
                        ? null
                        : IconButton(
                            key: Key('webTabClose_$i'),
                            tooltip: 'Закрыть',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              t._close();
                              set(() {});
                            },
                          ),
                    onTap: () => Navigator.pop(c, t),
                  ),
                ListTile(
                  key: const Key('webTabNew'),
                  leading: const Icon(Icons.add),
                  title: const Text('Новая вкладка'),
                  onTap: () => Navigator.pop(c, 'new'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (to == null || to == this) return;
    // The sheet has to be gone: a route under one on its way out stays.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    if (to == 'new') return _newTab();
    if (to is _WebPhotosScreenState) await to._unfold();
  }

  Widget _mini(BuildContext context) {
    if (!_works) return _waits(context);
    const wide = 132.0;
    final k = wide / _room.width;
    final high = (_room.height * k).clamp(120.0, 210.0);
    final calls = _stuck != null || _wanted != null;
    final all = MediaQuery.sizeOf(context);
    // Two in a row, then above them.
    final no = _tabs.where((t) => t._works).toList().indexOf(this);
    final place = math.max(0, no);
    final at = Offset(
      (_corner.dx + place % 2 * (wide + 8)).clamp(
        4,
        math.max(4, all.width - wide - 8),
      ),
      (_corner.dy + place ~/ 2 * (high + 56)).clamp(
        40,
        math.max(40, all.height - high - 110),
      ),
    );
    return Stack(
      children: [
        Positioned(
          right: at.dx,
          bottom: at.dy,
          child: GestureDetector(
            key: const Key('webMini'),
            onTap: _unfold,
            onPanUpdate: (d) => setState(
              () => _corner = place == 0
                  ? Offset(at.dx - d.delta.dx, at.dy - d.delta.dy)
                  : _corner - d.delta,
            ),
            child: Material(
              elevation: 8,
              color: NColors.panel,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: calls ? context.accent : NColors.border,
                  width: calls ? 2 : 1,
                ),
              ),
              child: SizedBox(
                width: wide,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: wide,
                      height: high,
                      child: ClipRect(
                        child: FittedBox(
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          child: SizedBox.fromSize(
                            size: _room,
                            child: IgnorePointer(child: _view()),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                      child: Text(
                        _stuck != null
                            ? 'Нужна помощь, нажмите'
                            : _wanted != null
                            ? 'Готово, нажмите'
                            : _going ?? 'Собираю: ${_found?.things ?? 0}',
                        key: const Key('webMiniSays'),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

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
    if (widget.folded case final f?) {
      _entry = f();
      _tabs.add(this);
    } else {
      _now = this;
    }
    _tell();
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
        if (widget.ready != null && mounted) return _resume(widget.ready!);
        if (widget.whole && mounted) return _takeWhole();
        if (widget.text && mounted) return _takeTextOpened();
        if (widget.article && mounted) return _takeTextOpened(article: true);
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
    if (widget.going && widget.ready != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_resume(widget.ready!)),
      );
    }
    if (widget.address case final u?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _again(u));
    }
  }

  // ----------------------------------------- what is ticked but not started

  WebReady? _ready;
  Timer? _keeping;

  /// Ticks of the last time, for the list that opens first.
  Map<String, bool>? _marks;

  /// Written a little later: ticks come one after another.
  void _readyIs(WebReady? r) {
    _ready = r;
    _keeping?.cancel();
    _keeping = Timer(
      const Duration(milliseconds: 700),
      () => unawaited(_keepReady()),
    );
  }

  /// A list lies over the page or is on its way back: what the page does
  /// under it is nothing to remember.
  late var _listing = (widget.ready?.kind ?? ReadyKind.page) != ReadyKind.page;

  /// Only the page is open again.
  void _readyPage() {
    if (_listing || _going != null || !_opened) return;
    final u = _page.address.value;
    if (isWebAddress(u)) _readyIs(_readyOf(u));
  }

  WebReady _readyOf(
    String address, {
    ReadyKind kind = ReadyKind.page,
    WebAsker? asker,
    String title = '',
    List<WebFile> files = const [],
    Map<String, bool> marks = const {},
  }) => WebReady(
    address: address,
    agent: asker?.agent ?? '',
    title: title,
    node: widget.node?.id,
    parent: widget.parentId,
    kind: kind,
    files: files,
    marks: marks,
  );

  Future<void> _keepReady() async {
    _keeping?.cancel();
    final v = _vault, r = _ready;
    // Of several tabs the open one comes back with the app.
    if (v == null || r == null || _now != null && _now != this) return;
    final p = widget.parentId == null ? null : v.get(widget.parentId!);
    for (final n in [?widget.node, ?p]) {
      if (mayNotTell(v, n)) return;
    }
    await v.keepWebReady(r.toJson());
  }

  /// The same list with the same ticks as before the app was closed.
  Future<void> _resume(WebReady r) async {
    final services = context.services;
    switch (r.kind) {
      case ReadyKind.page:
        return;
      case ReadyKind.files || ReadyKind.chapters:
        if (r.files.isEmpty) return;
        final agent = r.agent.isEmpty ? await _page.agent() : r.agent;
        if (!mounted) return;
        _marks = r.marks;
        await _toFiles(
          r.files,
          r.kind == ReadyKind.chapters ? 'chapters' : 'files',
          r.address,
          r.title,
          WebAsker(services, agent, r.address, page: _page),
          others: true,
        );
      case ReadyKind.photos:
        for (var i = 0; i < 40 && _page.loaded.value < 100; i++) {
          if (!await _wait(500)) return;
        }
        if (!await _wait(800) || _gathering) return;
        await _look();
        if (!mounted) return;
        _marks = r.marks;
        await _gather(want: 'photos');
        _marks = null;
    }
    _listing = false;
  }

  /// The link of a comic is all that is asked: the chapters are found and
  /// gone through.
  Future<void> _takeWhole() async {
    setState(() => _going = 'Ищу главы');
    for (var i = 0; i < 40 && _page.loaded.value < 100; i++) {
      if (!await _wait(500)) break;
    }
    var ok = mounted && !_stop;
    for (var i = 0; i < 6 && ok; i++) {
      ok = await _wait(i == 0 ? 900 : 1500);
      if (!mounted) return;
      setState(() => _going = null);
      if (ok) await _look();
      if (!mounted) return;
      if (_chapters.length > 1 || (_sniff?.photos ?? 0) > 2) break;
      setState(() => _going = 'Ищу главы');
    }
    setState(() => _going = null);
    if (!ok) return;
    if ((_sniff?.photos ?? 0) > 2 && _offer.$3 == 'photos') {
      // A chapter and not the comic: from its first one on, when it is known.
      await _findList();
      if (!mounted) return;
      final l = _lists.whole(_page.address.value);
      // The page of the comic may have more of them than it shows at once.
      if (_comicPage.isNotEmpty) {
        final here = _page.address.value, key = pageShape(here);
        setState(() => _going = 'Ищу главы');
        if (!await _openPage(_comicPage)) return setState(() => _going = null);
        setState(() => _going = null);
        await _look();
        if (!mounted) return;
        if (_chapters.length > 1 && pageShape(_chapters.first.url) == key) {
          return _gather(want: 'chapters', whole: true);
        }
        setState(() => _going = 'Ищу главы');
        await _openPage(here);
        if (!mounted) return;
        setState(() => _going = null);
      }
      if (l.length < 2) return _gather(want: 'photos', more: webAllAhead);
      return _takeAll(l);
    }
    if (_chapters.length < 2) {
      Toasts.instance.show(
        'Списка глав здесь не видно. Откройте страницу, где он есть, или '
        'первую главу',
      );
      return;
    }
    await _gather(want: 'chapters', whole: true);
  }

  Future<void> _takeAll(List<WebFile> l) async {
    final agent = await _page.agent();
    if (!mounted) return;
    final asker = WebAsker(
      context.services,
      agent,
      _page.address.value,
      page: _page,
    );
    _about = null;
    await _through(l, asker, comicNameOf(_sniff?.title ?? ''), fresh: true);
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
    final last = _now == this || _now == null && _tabs.length < 2;
    _tabs.remove(this);
    if (_now == this) _now = null;
    _tell();
    if (widget.closed case final c? when !c.isCompleted) c.complete();
    _stop = true;
    // Who waits for an answer gets none: what has come is kept.
    _say?.complete('enough');
    _say = null;
    _tick?.cancel();
    _sniffing?.cancel();
    _keeping?.cancel();
    // Left by the user: nothing to come back to.
    if (!_locked && last) unawaited(_vault?.keepWebReady(const {}));
    _page.address.removeListener(_moved);
    _page.loaded.removeListener(_came);
    _vault?.beforeClose.remove(_lock);
    if (_opened && _locked) {
      KeptWeb.keep(
        _page,
        widget.node?.id,
        widget.parentId,
        _vault!.store.root.path,
        first: last,
      );
    } else {
      _page.leave();
    }
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  // -------------------------------------------------------- a story's text

  Future<void> _takeTextOpened({bool article = false}) async {
    setState(() => _going = 'Открываю');
    for (var i = 0; i < 60 && _page.loaded.value < 100; i++) {
      if (!await _wait(500)) break;
    }
    final ok = await _wait(900);
    if (mounted) setState(() => _going = null);
    if (ok) await (article ? _takeArticle() : _takeText());
  }

  /// News, a guide, a recipe: a note with the pictures in their places.
  Future<void> _takeArticle() async {
    final v = context.vault, services = context.services;
    final url = _page.address.value.split('#').first;
    _stop = false;
    setState(() => _going = 'Читаю страницу');
    WebArticle? a;
    try {
      final said = await _page
          .run(pageTextScript())
          .timeout(const Duration(seconds: 20));
      a = articleSaid(said, url);
    } catch (_) {}
    if (!mounted) return;
    if (a == null) {
      return _stay('Страница ещё открывается. Попробуйте чуть позже');
    }
    if (isShutSite(url) || a.shut) {
      return _stay('Этот сайт не разрешает копировать текст, поэтому не беру');
    }
    if (a.isEmpty) return _stay('Статьи здесь не видно');
    if (!await _wait4User() || !mounted) return;
    setState(() => _going = null);
    final here = widget.node;
    final w = await askArticle(
      context,
      a,
      node: here == null || here.isFolder || isStory(here) || isComicNote(here)
          ? null
          : here,
      parentId: widget.parentId ?? here?.parentId,
    );
    if (w == null || !mounted) return;
    final urls = !w.pictures
        ? const <String>[]
        : w.recipe
        ? [if (a.recipe!.picture.isNotEmpty) a.recipe!.picture]
        : a.pics.values.toList();
    final pics = <String, Uint8List>{};
    setState(() => _going = 'Сохраняю');
    final asker = WebAsker(services, await _page.agent(), url, page: _page);
    for (final (i, u) in urls.indexed) {
      if (_stop || !mounted) break;
      setState(() => _going = 'Картинка ${i + 1} из ${urls.length}');
      try {
        final x = await asker.picture(u, tries: 2, stopped: () => _stop);
        // Dots and signs are no pictures.
        if (x.ok && x.bytes.length >= 1500) pics[u] = x.bytes;
      } catch (_) {}
    }
    if (!mounted || v.isDisposed) return;
    setState(() => _going = 'Сохраняю');
    final nav = Navigator.of(context);
    final n = await keepArticle(v, services, a, w, url, pics);
    if (mounted) setState(() => _going = null);
    final lost = urls.length - pics.length;
    Toasts.instance.show(
      [
        w.recipe ? 'Рецепт сохранён' : 'Статья сохранена',
        if (lost > 0) 'Картинок не взялось: $lost',
      ].join('. '),
      action: ToastAction('ОТКРЫТЬ', () {
        if (nav.mounted && !v.isDisposed && v.get(n.id) != null) {
          unawaited(openNode(nav.context, n));
        }
      }),
    );
  }

  void _stay(String why) {
    setState(() => _going = null);
    Toasts.instance.show(why);
  }

  Future<void> _takeText() async {
    final v = context.vault, services = context.services;
    final url = _page.address.value.split('#').first;
    const shut =
        'Этот сайт не разрешает копировать текст, поэтому не беру. Если автор '
        'открыл скачивание, возьмите файл на сайте: fb2 и epub здесь читаются';
    if (isShutSite(url)) return _stay(shut);
    _stop = false;
    setState(() => _going = 'Смотрю, что здесь');
    final reader = TaleReader(_page, () => _stop || !mounted);
    final agent = await _page.agent();
    final open = await reader.here();
    if (!mounted) return;
    if (open == null) {
      return _stay('Страница ещё открывается. Попробуйте чуть позже');
    }
    if (open.shut) return _stay(shut);
    // A part knows little of the whole work.
    var work = open, address = url;
    final up = workOf(url);
    if (up.isNotEmpty) {
      final w = await reader.at(up);
      if (!mounted) return;
      if (w != null &&
          w.parts.length > 1 &&
          w.parts.length >= open.parts.length) {
        work = w;
        address = up;
        if (w.title.isEmpty) w.title = open.title;
        if (w.author.isEmpty) w.author = open.author;
      }
    }
    final many = work.parts.length > 1;
    if (!many && open.text.isEmpty) {
      return _stay(
        'Текста здесь не видно. Откройте страницу рассказа или его первую '
        'часть',
      );
    }
    if (many && address == url && up.isNotEmpty) address = up;
    final parts = many ? work.parts : [PagePart(url, open.part)];
    final node = widget.node;
    final into = node != null && isStory(node) ? node : storyOfSite(v, address);
    final had = many ? partsHere(into, parts) : const <int>{};
    if (!await _wait4User() || !mounted) return;
    setState(() => _going = null);
    final wish = await Navigator.push<TextWish>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            WebTextScreen(work: work, parts: parts, here: had, into: into),
      ),
    );
    if (wish == null || !mounted) return;
    _stop = false;
    final got = <(String, String, PageTale)>[];
    var why = '';
    Future<PageTale?> take(String u) async {
      if (samePage(u, url) && open.text.isNotEmpty) return open;
      var t = await reader.at(u);
      if ((t == null || t.text.isEmpty) && !_stop && mounted) {
        // Drawn by the site itself, or asked whether a person reads.
        if (await _openPage(u)) t = await reader.here();
        if ((t == null || t.text.isEmpty) && !_stop && mounted) {
          final x = await _askUser(
            'Части здесь не видно. Если сайт просит войти или подтвердить, '
            'что вы человек, сделайте это и нажмите «Ещё раз»',
          );
          if (x == 'enough') {
            _stop = true;
          } else if (x == 'again') {
            t = await reader.here();
          }
        }
      }
      return t;
    }

    final queue = [for (final i in wish.parts) (i, parts[i])];
    final seen = {url};
    for (var k = 0; k < queue.length; k++) {
      final (i, p) = queue[k];
      if (!mounted) return;
      setState(
        () => _going = wish.onward
            ? 'Часть ${k + 1}'
            : 'Часть ${k + 1} из ${queue.length}',
      );
      final t = await take(p.url);
      if (!mounted) return;
      if (t != null && t.shut) {
        why = 'Дальше сайт не разрешает копировать';
        break;
      }
      if (t != null && t.text.isNotEmpty) {
        final name = isBareName(p.title) && t.part.isNotEmpty
            ? t.part
            : p.title;
        got.add((taleName(name, i), p.url, t));
        if (wish.onward &&
            t.next.isNotEmpty &&
            queue.length < 3000 &&
            seen.add(t.next)) {
          queue.add((i + 1, PagePart(t.next, '')));
        }
      } else if (_stop) {
        break;
      } else {
        why = 'Не взялось: ${taleName(p.title, i)}';
      }
      if (k + 1 < queue.length && !await _wait(900)) break;
    }
    if (!mounted) return;
    if (got.isEmpty) {
      return _stay(why.isEmpty ? 'Ничего не взято' : why);
    }
    var pics = <String, Uint8List>{};
    var lost = 0;
    if (wish.pictures) {
      _stop = false;
      (pics, lost) = await picturesOfTales(
        [for (final g in got) g.$3],
        WebAsker(services, agent, url, page: _page),
        stopped: () => _stop || !mounted,
        say: (a, n) {
          if (mounted) setState(() => _going = 'Картинка $a из $n');
        },
      );
    }
    if (!mounted) return;
    _stop = false;
    final book = bookOfTale(
      work,
      [for (final g in got) (g.$1, g.$3)],
      notes: wish.notes,
      pictures: pics,
      source: address,
    );
    final taken = [for (final g in got) (g.$1, g.$2)];
    final order = many ? parts : [for (final g in got) PagePart(g.$2, g.$1)];
    final less = [
      if (why.isNotEmpty) why,
      if (many && got.length < wish.parts.length)
        'Взято ${got.length} из ${wish.parts.length}, остальное можно '
            'добрать так же',
      if (lost > 0) 'Картинок не отдали: $lost',
    ].join('. ');
    Node? n = into;
    if (into != null) {
      setState(() => _going = 'Сохраняю');
      final before = {for (final s in into.sections) s.id};
      await fillStory(v, services, into, book, book.found, cover: false);
      settleParts(into, before, taken, order);
      if (into.str('status') == storyRead) into.data['status'] = storyReading;
      await v.save(into);
    } else {
      if (!await _wait4User() || !mounted) return;
      setState(() => _going = null);
      n = await keepBooks(context, [book], parentId: widget.parentId);
      if (n != null) {
        settleParts(n, const {}, taken, order);
        await v.save(n);
      }
    }
    if (!mounted) return;
    setState(() => _going = null);
    if (n == null) return;
    final to = n, nav = Navigator.of(context);
    Toasts.instance.show(
      [
        into == null
            ? 'Рассказ сохранён'
            : 'Добавлено: ${partsLabel(got.length)}',
        if (less.isNotEmpty) less,
      ].join('. '),
      action: ToastAction('ОТКРЫТЬ', () {
        if (nav.mounted && !v.isDisposed && v.get(to.id) != null) {
          unawaited(openNode(nav.context, to));
        }
      }),
    );
  }

  // ------------------------------------------------- what kind of page it is

  PageSniff? _sniff;

  /// How many letters of one text stand here.
  var _letters = 0;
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
    _letters = 0;
    _chapters = const [];
  }

  bool get _busy => _gathering || _going != null;

  Future<void> _look() async {
    if (!mounted || _busy || _area != null || !_opened) return;
    try {
      final x = PageSniff.of(await _page.run(sniffScript));
      if (!mounted || _busy || x == null) return;
      final t = pageTextSaid(await _page.run(pageTextScript(whole: false)), '');
      if (!mounted || _busy) return;
      setState(() {
        _letters = t?.size ?? 0;
        _sniff = x;
        _chapters = chapterLinks(x.links);
      });
      if (x.photos < 3 && _chapters.length > 1) _lists.add(_chapters);
      if (_lesson ?? _before case final t?) {
        t.links[_page.address.value] = x.links;
        await _page.run(watchTapsScript);
      }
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
    const text = ('Взять текст', Icons.auto_stories_outlined, 'text');
    const article = ('Сохранить статью', Icons.article_outlined, 'article');
    if (isTextSite(_page.address.value) &&
        (_letters > 400 || _chapters.length > 1)) {
      return text;
    }
    if (x.photos >= 3) {
      final c = _nameHere(x.title, x.ahead, _page.address.value);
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
    if (x.photos < 3 && _letters > 1500) {
      return widget.node != null && isStory(widget.node!) ? text : article;
    }
    return ('Собрать всё', Icons.download, '');
  }

  /// Chapters this site has told of, wherever they were seen.
  final _lists = WebChapterLists();
  final _listed = <String>{};

  /// Asks the page of a chapter and the comic's own for the list they are in.
  Future<void> _findList() async {
    final u = _page.address.value.split('#').first;
    if (_lists.after(u).isNotEmpty || !_listed.add(u)) return;
    for (var i = 0; i < 20; i++) {
      try {
        final x = chapterListSaid(await _page.run(chapterListScript));
        if (x == null) return;
        if (x.up.isNotEmpty) _comicPage = x.up;
        if (x.done) return _lists.add(x.links);
      } catch (_) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;
    }
  }

  /// What the page of the comic says of it: asked while that is open.
  WebAbout? _about;
  Future<void> _seeAbout() async {
    final u = _page.address.value.split('#').first;
    if (_about?.address == u) return;
    _about = null;
    try {
      _about = WebAbout.of(await _page.run(aboutScript), u);
    } catch (_) {
      // It says nothing that is understood.
    }
  }

  /// Only what is said of the comic.
  Future<void> _takeAbout() async {
    final services = context.services;
    await _seeAbout();
    final a = _about, agent = await _page.agent();
    if (!mounted) return;
    if (a == null ||
        a.data.keys.every((k) => const {'cover', 'title'}.contains(k))) {
      Toasts.instance.show(
        'Описания здесь не видно. Откройте страницу самой манги, где её '
        'обложка и рассказ о ней',
      );
      return;
    }
    final place = await askWebPlace(
      context,
      node: widget.node,
      parentId: widget.parentId,
      title: a.words('title'),
      url: _chapters.firstOrNull?.url ?? a.address,
      about: a,
      only: true,
    );
    if (place == null || !mounted) return;
    final n = await place.comic(
      context.vault,
      widget.parentId ?? widget.node?.parentId,
    );
    if (!mounted) return;
    await _keepAbout(
      n,
      place,
      a,
      WebAsker(services, agent, a.address, page: _page),
    );
  }

  /// What the page is made of, as a small file to show to who can set it
  /// right.
  Future<void> _shareBuild() async {
    final services = context.services;
    final ok = await confirm(
      context,
      'Сохранить устройство страницы?',
      message:
          'Получится маленький файл: из каких блоков собрана страница и '
          'начало подписей, по 40 букв. Чат, комментарии и ваш профиль в '
          'него не попадают. По нему видно, почему сайт читается не так.',
      ok: 'СОХРАНИТЬ',
      danger: false,
    );
    if (!ok || !mounted) return;
    try {
      var said = await _page.run(pageBuildScript);
      if (said is String && said.startsWith('"')) said = jsonDecode(said);
      final f = File(
        '${(await services.tempDir()).path}/'
        '${hostName(_page.address.value)}.txt',
      );
      await f.writeAsString('$said');
      await services.shareFile(f);
    } catch (_) {
      Toasts.instance.show('Страница не открылась до конца, попробуйте ещё');
    }
  }

  Future<void> _keepAbout(
    Node n,
    WebPlace place,
    WebAbout a,
    WebAsker asker,
  ) async {
    final v = context.vault, nav = Navigator.of(context);
    final ok = await putAbout(v, n, a, place.about, asker);
    if (!place.only && ok) return;
    Toasts.instance.show(
      ok
          ? 'Описание сохранено'
          : place.about.length > 1
          ? 'Обложку сайт не отдал, остальное сохранено'
          : 'Обложку сайт не отдал',
      action: place.only
          ? ToastAction('ОТКРЫТЬ', () {
              if (nav.mounted && !v.isDisposed && v.get(n.id) != null) {
                unawaited(openNode(nav.context, n));
              }
            })
          : null,
    );
  }

  /// Where the comic of the open chapter lives, as far as it is known.
  String _comicPage = '';

  /// A site draws thirty chapters of a list and keeps the rest on its other
  /// pages: they are turned one after another, whichever of them is open.
  Future<List<WebFile>> _wholeList(List<WebFile> seen) async {
    final from = _page.address.value.split('#').first, one = seen.first.url;
    final by = {for (final f in seen) chapterKey(f.url): f};
    final was = _going;
    _stop = false;
    void say() {
      if (mounted) setState(() => _going = 'Ищу все главы: ${by.length}');
    }

    say();
    Future<bool> more() async {
      final had = by.length;
      try {
        final x = PageSniff.of(await _page.run(sniffScript));
        for (final f in chapterLinks(x?.links ?? const [])) {
          if (pageShape(f.url) == pageShape(one)) by[chapterKey(f.url)] ??= f;
        }
      } catch (_) {
        // The page is changing.
      }
      return by.length > had;
    }

    var all = false;
    try {
      final x = chapterListSaid(await _page.run(listInDataScript(one)));
      if (x != null && x.links.length > by.length) {
        for (final f in x.links) {
          by[chapterKey(f.url)] ??= f;
        }
        all = true;
      }
    } catch (_) {
      // It says nothing of itself.
    }
    final done = <String>[];
    for (var vain = 0; !all && vain < 2 && done.length < 400;) {
      var t = (now: '', to: '');
      try {
        t = listTurned(await _page.run(listTurnScript(one, done)));
      } catch (_) {}
      if (!mounted || t.to.isEmpty) break;
      if (done.isEmpty) {
        // Only asked where it is.
        done.add(t.now);
        continue;
      }
      done.add(t.to);
      var came = false;
      for (var i = 0; i < 14 && !came; i++) {
        if (!await _wait(500)) break;
        if (_page.loaded.value == 100) came = await more();
      }
      if (_stop || !mounted) break;
      say();
      vain = came ? 0 : vain + 1;
    }
    if (mounted && _page.address.value.split('#').first != from) {
      _stop = false;
      await _openPage(from);
    }
    if (mounted) setState(() => _going = was);
    return by.values.toList();
  }

  WebChapterName _nameHere(String title, PageAhead a, String url) =>
      _lists.name(url, openChapter(title, a, url: url));

  // ----------------------------------------- shown by the user how chapters go

  _Lesson? _lesson;

  /// Rules of this screen only: of a comic behind a password.
  final _rules = <String, Map<String, Object?>>{};

  String _host(String u) =>
      (Uri.tryParse(u)?.host ?? '').replaceFirst(RegExp(r'^(www|m)\.'), '');

  Map<String, Object?>? get _rule {
    final h = _host(_page.address.value);
    final r = _rules[h] ?? context.vault.settings.webNext[h];
    return r is Map ? r.cast<String, Object?>() : null;
  }

  Future<void> _keepRule(Map<String, Object?> rule) async {
    final h = _host(_page.address.value), v = context.vault;
    _rules[h] = rule;
    final n = widget.node,
        p = widget.parentId == null ? null : v.get(widget.parentId!);
    bool closed(Node? x) => x != null && (v.isHidden(x) || v.isBehindLock(x));
    if (context.app.isDecoy || closed(n) || closed(p)) return;
    await v.saveSettings(
      v.settings.copyWith(webNext: {...v.settings.webNext, h: rule}),
    );
  }

  /// What the page says of the next chapter, or what the user has shown.
  Future<PageAhead> _aheadHere(
    PageAhead own, [
    Iterable<String> seen = const [],
  ]) async {
    final x = await _aheadBy(own, seen);
    if (x.any && !x.guess) return x;
    final l = _lists.after(_page.address.value);
    return l.isEmpty ? x : PageAhead(url: l.first.url, names: own.names);
  }

  Future<PageAhead> _aheadBy(PageAhead own, Iterable<String> seen) async {
    final rule = _rule;
    if (rule == null) return own;
    if (rule['list'] case final List<String> l) {
      final i = l.indexOf(_page.address.value);
      return own.any || i < 0 || i + 1 >= l.length
          ? own
          : PageAhead(url: l[i + 1], names: own.names);
    }
    if (rule['step'] case final num at) {
      final u = own.any ? null : stepped(_page.address.value, at.toInt());
      return u == null ? own : PageAhead(url: u, names: own.names, guess: true);
    }
    try {
      return aheadSaid(await _page.run(taughtScript(rule, seen)), own) ?? own;
    } catch (_) {
      return own;
    }
  }

  Future<void> _teach() async {
    final c = _sniff;
    setState(
      () => _lesson = _Lesson(
        _page.address.value,
        c == null
            ? ''
            : openChapter(c.title, c.ahead, url: _page.address.value).number,
      ),
    );
    await _look();
  }

  /// What leads from the chapter of [t] to the one open now: a rule, or the
  /// list both stand in and the page it is on.
  Future<({Map<String, Object?>? rule, List<WebFile> list, String at})> _way(
    _Lesson t,
  ) async {
    String bare(String u) => u.split('#').first;
    final second = _page.address.value;
    Map<String, Object?>? tap;
    var found = false;
    try {
      tap = tapSaid(await _page.run(tappedScript));
      // Of a page between them: it is in its list then.
      if (bare('${tap?.remove('from')}') != bare(t.first)) tap = null;
      if (tap != null) {
        final x = await _page.run(taughtScript(tap, [t.first]));
        found = aheadSaid(x, const PageAhead()) != null;
      }
    } catch (_) {
      // The other ways are left.
    }
    if (!found) {
      for (final MapEntry(key: at, value: links) in t.links.entries) {
        final l = chaptersFrom(links, t.first, second);
        if (l.length > 1) return (rule: null, list: l, at: at);
      }
    }
    final step = stepBetween(bare(t.first), bare(second));
    return (
      rule: found || step == null ? tap : {'step': step},
      list: const <WebFile>[],
      at: '',
    );
  }

  Future<void> _learnt() async {
    final t = _lesson!;
    final services = context.services;
    await _look();
    final way = await _way(t);
    final agent = await _page.agent();
    if (!mounted) return;
    setState(() => _lesson = null);
    if (way.list.isNotEmpty) {
      return _toFiles(
        way.list,
        'chapters',
        way.at,
        _sniff?.title ?? '',
        WebAsker(services, agent, way.at, page: _page),
      );
    }
    if (way.rule case final r?) {
      await _keepRule(r);
    } else if (!(_sniff?.ahead.any ?? false)) {
      Toasts.instance.show(
        'Не понял, как сайт ведёт ко второй главе. Попробуйте ещё раз: '
        'кнопкой «Следующая» или через список глав',
      );
      return;
    }
    if (!mounted) return;
    setState(() => _going = 'Понял. Возвращаюсь к первой');
    _stop = false;
    final ok = await _openPage(t.first);
    if (!mounted) return;
    setState(() => _going = null);
    if (ok) await _gather(want: 'photos', more: webAllAhead);
  }

  /// The chapter taken last: how the user goes to the next one is seen without
  /// being asked.
  _Lesson? _before;

  Future<PageAhead> _learnQuietly(PageAhead own) async {
    final t = _before;
    if (t == null ||
        own.any ||
        t.first == _page.address.value ||
        _host(t.first) != _host(_page.address.value)) {
      return own;
    }
    final way = await _way(t);
    if (!mounted) return own;
    if (way.rule case final r?) {
      await _keepRule(r);
    } else if (way.list.isNotEmpty) {
      _rules[_host(_page.address.value)] = {
        'list': [for (final f in way.list) f.url],
      };
    } else {
      return own;
    }
    return mounted ? _aheadHere(own, [t.first]) : own;
  }

  Widget _teaching(BuildContext context, _Lesson t) {
    final there =
        _page.address.value.split('#').first != t.first.split('#').first;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          there
              ? 'Открыта вторая глава? Дальше пойду сам. Если это ещё не она, '
                    'идите дальше'
              : 'Первая — эта${t.number.isEmpty ? '' : ' (глава ${t.number})'}. '
                    'Теперь перейдите на вторую, как обычно: кнопкой или '
                    'через список глав',
          key: const Key('webTeachSays'),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          children: [
            TextButton(
              key: const Key('webTeachOff'),
              onPressed: () => setState(() => _lesson = null),
              child: const Text('ОТМЕНА'),
            ),
            if (there)
              FilledButton(
                key: const Key('webTeachYes'),
                onPressed: _learnt,
                child: const Text('Это вторая'),
              ),
          ],
        ),
      ],
    );
  }

  void _moved() {
    if (!mounted) return;
    _readyPage();
    if (_lesson != null) setState(() {});
    if (_focus.hasFocus) return;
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
    final t = (await context.services.pasteText()).trim();
    if (!mounted) return;
    final u = addressIn(t);
    if (u == null) {
      final s = t.replaceAll(RegExp(r'\s+'), ' ');
      Toasts.instance.show(
        t.isEmpty
            ? 'Телефон отдал пустой буфер. Коснитесь строки вверху и '
                  'вставьте с клавиатуры'
            : 'Последним скопировано «${s.length > 40 ? '${s.substring(0, 40)}…' : s}», '
                  'это не ссылка',
      );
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
          a.rest != _area!.rest ||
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
  /// The app is behind others: a page is not drawn there, and one that shows
  /// its pictures as they come to the screen shows none.
  static bool get _behind => switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.paused ||
    AppLifecycleState.hidden ||
    AppLifecycleState.detached => true,
    _ => false,
  };

  Future<WebGathering> _walk({
    required String script,
    required bool Function(String next) follow,
    WebArea? area,
    WebAsker? keeper,
    bool chapter = false,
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
    String? turning;
    var blind = false;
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
      // A page was turned and it was another chapter: what was before it is
      // all.
      final now = _page.address.value.split('#').first;
      if (turning != null && turning != now && !samePart(turning, now, {})) {
        await _openPage(turning);
        break;
      }
      turning = l.turn ? now : null;
      blind = blind || _behind;
      final fresh = g.take(l);
      if (fresh && mounted) setState(() {});
      if (keeper != null) {
        for (final w in l.fresh.values) {
          if (w is WebPhoto) await keeper.keep(w);
        }
      }
      // The page itself has the list of all its pages: no need to wait until
      // each is shown.
      // While the site has not said how many there are, the list may be only of
      // those that have come.
      if (chapter && g.said > 1 && g.listed.length >= g.said) break;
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
        if (blind && !(g.said > 1 && chapterOn(g).length >= g.said)) {
          // Passed unseen: waits to be looked at, and from the top again.
          while (_behind) {
            if (!await _wait(500)) break;
          }
          blind = false;
          idle = 0;
          if (!await _wait(1200)) break;
          try {
            await _page.run(startScript);
          } catch (_) {}
          continue;
        }
        if (l.next.isEmpty || !follow(l.next)) break;
        idle = 0;
        await _page.open(l.next);
        if (mounted) setState(() => _looked++);
        if (!await _wait(1500)) break;
      }
      await _wait(l.end ? 700 : 500);
    }
    if (mounted) setState(() => _gathering = false);
    return g;
  }

  /// Fewer pages came than the site itself says: worth one more look.
  static bool _short(WebGathering g, List<WebPhoto> pages) =>
      pages.length > 1 && g.said > pages.length;

  /// [want]: what of the page is meant («chapters», «photos»); [inside]: the
  /// pages it leads to.
  Future<void> _gather({
    bool inside = false,
    String want = '',
    int more = 0,
    bool whole = false,
  }) async {
    if (want == 'text') return _takeText();
    if (want == 'article') return _takeArticle();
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
    final chapter =
        want == 'photos' &&
        area == null &&
        _sniff != null &&
        _nameHere(_sniff!.title, _sniff!.ahead, from).number.isNotEmpty;
    Future<WebGathering> walk() => _walk(
      script: collecting(links: true),
      area: area,
      keeper: asker,
      // Of one open chapter nothing but its pages is wanted.
      chapter: chapter,
      follow: (next) => _pages && area == null && seen.add(next),
    );
    var g = await walk();
    if (chapter && !_stop && mounted && _short(g, chapterOn(g))) {
      // Not all has come: once more from the beginning.
      if (await _openPage(from)) {
        final h = await walk();
        if (chapterOn(h).length > chapterOn(g).length) g = h;
      }
    }
    if (!await _wait4User() || !mounted) return;
    if (area != null) g.cut(area);
    final onChapter =
        area == null &&
        g.photos.length > 1 &&
        g.photos.every((p) => p.page == null) &&
        (isComicNote(widget.node) ||
            _nameHere(g.title, g.ahead, from).number.isNotEmpty ||
            chapterOn(g).length > 9);
    if (onChapter) await _findList();
    if (!mounted) return;
    g.ahead = await _learnQuietly(await _aheadHere(g.ahead));
    if (!mounted) return;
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
    var chapters = marked ? g.pages : chapterLinks(g.pages);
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
    if (what == 'chapters' && !marked && !inside) {
      await _seeAbout();
      have[what] = chapters = await _wholeList(chapters);
      if (!mounted) return;
    }
    if (whole && what == 'chapters') {
      _lists.add(chapters);
      final l = _lists.whole(chapters.first.url);
      return _through(
        l.length < chapters.length ? chapters : l,
        asker,
        g.title,
        fresh: true,
      );
    }
    final others = have.length > 1;
    if (what == 'photos') {
      final marks = _marks ?? const {};
      _marks = null;
      _listing = true;
      _readyIs(
        _readyOf(from, kind: ReadyKind.photos, asker: asker, marks: marks),
      );
      final done = await Navigator.push<Object>(
        context,
        MaterialPageRoute(
          builder: (_) => WebPickScreen(
            found: g,
            address: from,
            asker: asker,
            node: widget.node,
            parentId: widget.parentId,
            more: more,
            name: _nameHere(g.title, g.ahead, from),
            rest: _lists.after(from).length,
            marks: marks,
            onMarks: (m) => _readyIs(
              _readyOf(from, kind: ReadyKind.photos, asker: asker, marks: m),
            ),
          ),
        ),
      );
      _listing = false;
      if (mounted) _readyPage();
      if (done == 'teach' && mounted) return _teach();
      if (done is WebOnward) return _onward(done, g, asker);
      if (done == true && _nextOne()) {
        _before = _Lesson(from, '');
        unawaited(_look());
        return;
      }
      await _after(done == true, others);
      return;
    }
    await _toFiles(
      have[what]! as List<WebFile>,
      what,
      from,
      g.title,
      asker,
      others: others,
    );
  }

  /// The list of files or chapters, and what was chosen in it.
  Future<void> _toFiles(
    List<WebFile> files,
    String what,
    String from,
    String title,
    WebAsker asker, {
    bool others = false,
  }) async {
    final marks = _marks ?? const {};
    _marks = null;
    // Buttons of a page live as long as the page does.
    void keep(Map<String, bool> m) => files.first.press > 0
        ? null
        : _readyIs(
            _readyOf(
              from,
              kind: what == 'chapters' ? ReadyKind.chapters : ReadyKind.files,
              asker: asker,
              title: title,
              files: files,
              marks: m,
            ),
          );
    _listing = true;
    if (files.isNotEmpty) keep(marks);
    final done = await Navigator.push<Object>(
      context,
      MaterialPageRoute(
        builder: (_) => WebFilesScreen(
          files: files,
          address: from,
          title: title,
          asker: asker,
          node: widget.node,
          parentId: widget.parentId,
          chapters: what == 'chapters',
          marks: marks,
          onMarks: keep,
        ),
      ),
    );
    _listing = false;
    if (mounted) _readyPage();
    if (done is List<WebFile> && done.isNotEmpty && mounted) {
      if (_area != null) await _unmark();
      if (!mounted) return;
      // A list that came back with the app: its page is there by now.
      if (what == 'chapters' && _page.address.value == from) await _seeAbout();
      if (!mounted) return;
      done.first.press > 0
          ? await _touch(done, asker, title)
          : await _through(done, asker, title);
      return;
    }
    await _after(done == true, others);
  }

  /// A chapter of a comic is taken: the browser stays for the next one.
  bool _nextOne() {
    final c = _sniff == null
        ? ''
        : _nameHere(_sniff!.title, _sniff!.ahead, _page.address.value).number;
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
    if (_entry != null) {
      _call('Сайту нужна ваша помощь');
    }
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
    String now() => _page.address.value.split('#').first;
    final was = now();
    try {
      if (!'${await _page.run(pressScript(a.press))}'.contains('1')) {
        return false;
      }
    } catch (_) {
      return false;
    }
    for (var i = 0; i < 40 && now() == was; i++) {
      if (!await _wait(400)) return false;
    }
    if (now() == was) return false;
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
        if (!_stop) {
          why = ahead.guess
              ? 'Дальше глав нет'
              : 'Следующая глава не открылась';
        }
        break;
      }
      final url = _page.address.value;
      if (!seen.add(bare(url))) break;
      final own = asker.at(url);
      late WebGathering at;
      var pages = const <WebPhoto>[];
      var on = const PageAhead();
      Future<void> walk() async {
        final others = {asker.referer, ?_sniff?.ahead.url, ...seen};
        at = await _walk(
          script: collecting(links: true),
          keeper: own,
          chapter: true,
          follow: (next) =>
              next != _found?.ahead.url &&
              samePart(url, next, others) &&
              seen.add(bare(next)),
        );
        pages = chapterOn(at);
        if (mounted) on = await _aheadHere(at.ahead, seen);
      }

      await walk();
      if (!mounted || _stop) break;
      if (pages.length < 2 && await _wait(2000)) await walk();
      if (_short(at, pages) && !_stop && mounted) {
        final (was, had, then) = (at, pages, on);
        if (!await _openPage(url)) break;
        await walk();
        if (pages.length < had.length) (at, pages, on) = (was, had, then);
      }
      if (!mounted || _stop) break;
      // After the last one sites lead to the comic itself.
      if (pages.length < 2 && (!on.any || on.guess)) {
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
      var name = _nameHere(at.title, at.ahead, url);
      final before = double.tryParse(last);
      if (name.number.isEmpty && before != null) {
        name = (
          volume: name.volume,
          number: '${before.floor() + 1}',
          name: name.name == at.title ? '' : name.name,
        );
      }
      if (name.number.isNotEmpty) last = name.number;
      ahead = on;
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
          said: at.listed.length < at.said ? at.said : 0,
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
    if (_entry != null) return _close();
    _came();
  }

  /// Each of [l] is opened, its pages gathered and given to the comic.
  Future<void> _through(
    List<WebFile> l,
    WebAsker asker,
    String title, {
    WebPlace? to,
    bool fresh = false,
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
          about: _about,
        );
    if (place == null || !mounted) return;
    final v = context.vault;
    final n = await place.comic(v, widget.parentId ?? widget.node?.parentId);
    if (!mounted) return;
    if (_about case final a? when place.about.isNotEmpty) {
      await _keepAbout(n, place, a, asker);
      if (!mounted) return;
    }
    if (place.only) return;
    if (fresh) {
      // Of all that the site has, those that the comic does not.
      final all = l;
      l = newChapters(n, l);
      if (l.isEmpty) {
        final again = await confirm(
          context,
          'Все главы уже есть: ${all.length}',
          message:
              'Проверить, все ли в них страницы? Где на сайте их больше, '
              'недостающие добавятся. Прежние страницы можно будет вернуть.',
          ok: 'ПРОВЕРИТЬ',
        );
        if (!again || !mounted) return;
        l = [
          for (final f in all)
            if (cameFrom(n, f.url) != null) f,
        ];
        if (l.isEmpty) {
          Toasts.instance.show('Эти главы взяты не отсюда, сверить не с чем');
          return;
        }
      }
    }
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
        chapter: true,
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
      if (_short(g, pages) && !_stop && mounted) {
        if (!await _openPage(f.url)) break;
        final h = await walk();
        final more = chapterOn(h);
        if (more.length > pages.length) (g, pages) = (h, more);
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
          said: g.listed.length < g.said ? g.said : 0,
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
    if (_entry != null) return _close();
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
  Widget build(BuildContext context) => _entry != null
      ? ListenableBuilder(listenable: _told, builder: (c, _) => _mini(c))
      : _full(context);

  Widget _full(BuildContext context) => PopScope(
    canPop: !_opened,
    onPopInvokedWithResult: (did, _) async {
      if (did) return;
      if (_going != null && _stuck == null) return _aside();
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
          onPressed: () => _going != null && _stuck == null
              ? _aside()
              : Navigator.pop(context),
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
          decoration: InputDecoration(
            hintText: 'Ссылка на альбом или страницу',
            isDense: true,
            suffixIconConstraints: const BoxConstraints(
              minWidth: 40,
              maxHeight: 40,
            ),
            suffixIcon: !_opened
                ? null
                : ValueListenableBuilder(
                    valueListenable: _page.address,
                    builder: (context, u, _) {
                      final on = isSiteKept(context, u);
                      return IconButton(
                        key: const Key('webStar'),
                        padding: EdgeInsets.zero,
                        iconSize: 22,
                        tooltip: on
                            ? 'Убрать из избранных сайтов'
                            : 'В избранные сайты',
                        icon: Icon(on ? Icons.star : Icons.star_border),
                        color: on ? context.accent : null,
                        onPressed: !u.startsWith('http')
                            ? null
                            : () async {
                                await starSite(
                                  context,
                                  u,
                                  comicNameOf(_sniff?.title ?? ''),
                                );
                                if (mounted) setState(() {});
                              },
                      );
                    },
                  ),
          ),
          onTap: () => _field.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _field.text.length,
          ),
          onSubmitted: (_) => _go(),
        ),
        actions: [
          if (_opened)
            ListenableBuilder(
              listenable: _told,
              builder: (context, _) => IconButton(
                key: const Key('webTabs'),
                tooltip: 'Вкладки',
                icon: _tabs.isEmpty
                    ? const Icon(Icons.add_box_outlined)
                    : Badge.count(
                        count: _tabs.length + 1,
                        backgroundColor: context.accent,
                        textColor: Colors.black,
                        child: const Icon(Icons.filter_none),
                      ),
                onPressed: () => unawaited(_showTabs()),
              ),
            ),
          PopupMenuButton<String>(
            key: const Key('webMore'),
            enabled: !_busy,
            onSelected: (x) async {
              switch (x) {
                case 'reload':
                  await _page.reload();
                case 'all':
                  await _gather();
                case 'text':
                  await _takeText();
                case 'article':
                  await _takeArticle();
                case 'about':
                  await _takeAbout();
                case 'sites':
                  final to = await pickSite(context);
                  if (to != null && mounted) await _go(to);
                case 'build':
                  await _shareBuild();
                case 'whole':
                  _stop = false;
                  await _takeWhole();
                case 'inside':
                  await _gather(inside: true);
                case 'teach':
                  if (_area != null) await _unmark();
                  if (mounted) await _teach();
                case 'pages':
                  setState(() => _pages = !_pages);
                case 'downloads':
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(builder: (_) => const WorkScreen()),
                  );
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
                const PopupMenuItem(
                  key: Key('webSitesMenu'),
                  value: 'sites',
                  child: Text('Избранные сайты'),
                ),
              if (_opened)
                const PopupMenuItem(value: 'reload', child: Text('Обновить')),
              if (_opened)
                const PopupMenuItem(
                  key: Key('webOutside'),
                  value: 'outside',
                  child: Text('Открыть в браузере телефона'),
                ),
              if (_opened && const {'chapters', 'photos'}.contains(_offer.$3))
                const PopupMenuItem(
                  key: Key('webWhole'),
                  value: 'whole',
                  child: Text('Скачать комикс целиком'),
                ),
              if (_opened && _offer.$3.isNotEmpty)
                const PopupMenuItem(
                  key: Key('webAll'),
                  value: 'all',
                  child: Text('Собрать всё на странице'),
                ),
              if (_opened && !_busy)
                const PopupMenuItem(
                  key: Key('webAbout'),
                  value: 'about',
                  child: Text('Взять описание и обложку'),
                ),
              if (_opened)
                const PopupMenuItem(
                  key: Key('webText'),
                  value: 'text',
                  child: Text('Взять текст рассказом'),
                ),
              if (_opened && !_busy)
                const PopupMenuItem(
                  key: Key('webArticle'),
                  value: 'article',
                  child: Text('Сохранить статью в заметку'),
                ),
              if (_opened)
                const PopupMenuItem(
                  key: Key('webInside'),
                  value: 'inside',
                  child: Text('Зайти на страницы по ссылкам'),
                ),
              if (_opened && !_busy)
                PopupMenuItem(
                  key: const Key('webTeachMenu'),
                  value: 'teach',
                  child: Text(
                    _rule == null
                        ? 'Показать, как идут главы'
                        : 'Показать заново, как идут главы',
                  ),
                ),
              const PopupMenuItem(
                key: Key('webDownloads'),
                value: 'downloads',
                child: Text('Загрузки'),
              ),
              CheckedPopupMenuItem(
                key: const Key('webPages'),
                value: 'pages',
                checked: _pages,
                child: const Text('Листать на следующие страницы'),
              ),
              if (_opened && !_busy)
                const PopupMenuItem(
                  key: Key('webBuild'),
                  value: 'build',
                  child: Text('Берётся не то: сохранить устройство страницы'),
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
          ? LayoutBuilder(
              builder: (context, c) {
                _room = c.biggest;
                // Scrolled by itself while it gathers: not to be touched.
                return AbsorbPointer(
                  absorbing: _busy && _stuck == null,
                  child: _view(),
                );
              },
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
                if (widget.about && !_busy)
                  Container(
                    width: double.infinity,
                    color: NColors.panel,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: FilledButton.icon(
                        key: const Key('webAboutTake'),
                        icon: const Icon(Icons.description_outlined),
                        label: const Text('Взять описание этой манги'),
                        onPressed: () => unawaited(_takeAbout()),
                      ),
                    ),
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
                  IconButton(
                    key: const Key('webFold'),
                    tooltip: 'Свернуть и пользоваться приложением',
                    icon: const Icon(Icons.picture_in_picture_alt),
                    onPressed: _fold,
                  ),
                  TextButton(
                    key: const Key('webEnough'),
                    onPressed: () => setState(() => _stop = true),
                    child: const Text('ХВАТИТ'),
                  ),
                ],
              )
            : _lesson != null
            ? _teaching(context, _lesson!)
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
          if (a.links && a.whole && !a.block && !a.rest)
            TextButton(
              key: const Key('webAreaRest'),
              onPressed: () => _mark('rest'),
              child: const Text('И ДАЛЬШЕ ВСЕ'),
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
        const SizedBox(height: 18),
        Text(
          'Избранные сайты',
          style: TextStyle(color: context.accent, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 10),
        ListenableBuilder(
          listenable: Listenable.merge([context.app, context.vault]),
          builder: (_, _) => WebSites(onOpen: _go),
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

/// The first chapter and what pages were on the way to the second.
class _Lesson {
  final String first, number;
  final links = <String, List<WebFile>>{};
  _Lesson(this.first, this.number);
}
