/// «Фото с сайта»: the page opened inside the app (signed in by hand if it
/// asks), scrolled to its end by itself, its photos gathered in order.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/vault.dart' show Vault;
import '../../data/web_files.dart';
import '../../data/web_photos.dart';
import '../../data/web_ways.dart';
import '../../services/web_page.dart';
import '../app_scope.dart';
import '../../services/pc_link.dart';
import '../dialogs/dialogs.dart';
import '../pc_files_screen.dart';
import '../theme.dart';
import 'web_download.dart';
import 'web_files_load.dart';
import 'web_files_screen.dart';
import 'web_pick_screen.dart';

/// [node]: the note they go to; without one a new note is made in
/// [parentId]. [address] is opened and gathered from at once, [look] only
/// opened.
Future<void> openWebPhotos(
  BuildContext context, {
  Node? node,
  String? parentId,
  String? address,
  String? look,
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
    _now?.page.dispose();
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

  /// The page is open already.
  final bool going;
  const WebPhotosScreen({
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
    _field.text = _page.address.value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _vault = context.vault..beforeClose.add(_lock);
      unawaited(PcLink.instance.look(context.services));
    });
    if (widget.look case final u?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _go(u));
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
    if (await _wait(800) && !_gathering) await _gather();
  }

  @override
  void dispose() {
    _stop = true;
    _tick?.cancel();
    _page.address.removeListener(_moved);
    _vault?.beforeClose.remove(_lock);
    if (_opened && _locked) {
      KeptWeb.keep(
        _page,
        widget.node?.id,
        widget.parentId,
        _vault!.store.root.path,
      );
    } else {
      _page.dispose();
    }
    _field.dispose();
    _focus.dispose();
    super.dispose();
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

  /// [inside]: files are looked for on the pages it leads to.
  Future<void> _gather({bool inside = false}) async {
    final from = _page.address.value;
    WebArea? area;
    if (_area != null) {
      try {
        area = WebArea.of(await _page.run(areaScript('say')));
      } catch (_) {}
      if (!mounted) return;
    }
    final links = inside || area != null;
    final script = links ? collecting(links: true) : collectScript;
    final g = _found = WebGathering();
    setState(() {
      _gathering = true;
      _stop = false;
      _looked = 1;
    });
    final seen = {from};
    try {
      await _page.run(startScript);
      if (area != null) await _page.run(areaScript('top'));
    } catch (_) {}
    var idle = 0, tall = 0, silent = 0, after = 0;
    while (!_stop && mounted && g.length < _most) {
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
      if (idle >= (g.length == 0 ? 14 : 5)) {
        if (!_pages || area != null || l.next.isEmpty || !seen.add(l.next)) {
          break;
        }
        idle = 0;
        await _page.open(l.next);
        if (mounted) setState(() => _looked++);
        if (!await _wait(1500)) break;
      }
      await _wait(700);
    }
    if (!mounted) return;
    setState(() => _gathering = false);
    if (area != null) g.cut(area);
    final files = g.files, photos = g.photos;
    final pages = files.isEmpty && links ? g.pages : const <WebFile>[];
    if (photos.isEmpty && files.isEmpty && pages.isEmpty) {
      Toasts.instance.show(
        'Ни фото, ни файлов здесь не нашлось. Если сайт просит войти, '
        'войдите и попробуйте ещё раз',
      );
      return;
    }
    final agent = await _page.agent();
    if (!mounted) return;
    final asker = WebAsker(context.services, agent, from);
    // What came from this page before were photos.
    final several =
        widget.address == null &&
        !inside &&
        [photos, files, pages].where((l) => l.isNotEmpty).length > 1;
    final what = several
        ? await _what(photos.length, files, pages.length)
        : inside && pages.isNotEmpty
        ? 'pages'
        : photos.isNotEmpty && (!inside || files.isEmpty)
        ? 'photos'
        : files.isNotEmpty
        ? 'files'
        : 'pages';
    if (what == null || !mounted) return;
    if (what != 'photos') {
      final done = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => WebFilesScreen(
            files: what == 'files' ? files : pages,
            address: from,
            title: g.title,
            asker: asker,
            node: widget.node,
            parentId: widget.parentId,
          ),
        ),
      );
      await _after(done == true, several);
      return;
    }
    final done = await Navigator.push<bool>(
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
    await _after(done == true, several);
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

  Future<String?> _what(int photos, List<WebFile> files, int pages) {
    final kinds = <String, int>{};
    for (final f in files) {
      kinds.update(
        f.ext.isEmpty ? 'другое' : f.ext,
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    }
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
              if (files.isNotEmpty)
                ListTile(
                  key: const Key('webTakeFiles'),
                  leading: const Icon(Icons.folder_zip_outlined),
                  title: Text('Файлы: ${files.length}'),
                  subtitle: Text(
                    [for (final e in kinds.entries) '${e.key} ${e.value}']
                        .join(', '),
                  ),
                  onTap: () => Navigator.pop(c, 'files'),
                ),
              if (photos > 0)
                ListTile(
                  key: const Key('webTakePhotos'),
                  leading: const Icon(Icons.photo_library_outlined),
                  title: Text('Фото: $photos'),
                  onTap: () => Navigator.pop(c, 'photos'),
                ),
              if (pages > 0)
                ListTile(
                  key: const Key('webTakePages'),
                  leading: const Icon(Icons.travel_explore),
                  title: Text('Файлы на страницах по ссылкам: $pages'),
                  subtitle: const Text('Зайти на каждую и взять файл оттуда'),
                  onTap: () => Navigator.pop(c, 'pages'),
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
    if (!mounted) return;
    final at = _page.address.value;
    loadOneMore(
      WebFilesRun(
        asker: WebAsker(context.services, agent, at),
        address: at,
        title: Uri.tryParse(at)?.host ?? '',
        files: [WebFile(url: w.url, name: nameInAddress(w.url))],
        vault: context.vault.store.root.path,
        nodeId: widget.node?.id,
        parentId: widget.parentId,
      ),
    );
    Toasts.instance.show('Качаю. Можно нажать и на следующий');
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_opened,
    onPopInvokedWithResult: (did, _) async {
      if (did) return;
      if (_gathering) {
        setState(() => _stop = true);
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
          enabled: !_gathering,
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
            enabled: !_gathering,
            onSelected: (x) async {
              switch (x) {
                case 'reload':
                  await _page.reload();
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
              if (_opened)
                const PopupMenuItem(
                  key: Key('webInside'),
                  value: 'inside',
                  child: Text('Искать файлы на страницах по ссылкам'),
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
                AbsorbPointer(absorbing: _gathering, child: _page.view()),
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
                      w == null ? const SizedBox.shrink() : _wish(context, w),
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
                  if (w.inside) {
                    _page.wish.value = null;
                    await context.services.openUrl(_page.address.value);
                    return;
                  }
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
                child: Text(
                  w.inside
                      ? 'В БРАУЗЕРЕ ТЕЛЕФОНА'
                      : w.file
                      ? 'СКАЧАТЬ'
                      : 'ОТКРЫТЬ',
                ),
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
        child: _gathering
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
                      'Листаю и собираю: ${_found?.length ?? 0}'
                      '${_looked > 1 ? ' · страница $_looked' : ''}',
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
                      icon: const Icon(Icons.download),
                      label: const Text('Собрать всё'),
                      onPressed: _gather,
                    ),
                  ),
                ],
              ),
      ),
    ),
  );

  Widget _marking(BuildContext context, WebArea a) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        a.miss
            ? 'Здесь нечего взять. Коснитесь самого фото или файла'
            : a.block
            ? a.whole
                  ? 'Весь список: ${a.words}. Лишнее снимайте касанием'
                  : 'Коснитесь любого фото или файла из списка'
            : a.whole
            ? 'Выбрано: ${a.words}. Лишнее снимайте касанием, дальше по '
                  'странице можно добавить'
            : a.begun
            ? 'Теперь листайте и коснитесь последнего'
            : 'Коснитесь первого фото или файла',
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
              subtitle: Text('Фото: $n. Открыть и взять только новые'),
              onTap: () => _go(u),
            ),
        ],
        const SizedBox(height: 20),
        Text(
          '1. Вставьте ссылку на альбом ВК или страницу сайта\n'
          '2. Если сайт просит войти, войдите прямо в нём: пароль видит '
          'только сайт\n'
          '3. «Собрать всё»: страница пролистается сама, найдутся и фото, и '
          'файлы (zip, cbz, pdf). «Участок»: только отсюда досюда\n'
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
