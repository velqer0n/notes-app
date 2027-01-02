/// «Новые главы»: goes round the pages comics were taken from and says what
/// has come out since.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../../data/web_chapters.dart';
import '../../data/web_files.dart';
import '../../data/web_photos.dart';
import '../../data/web_watch.dart';
import '../../services/web_page.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import 'web_photos_screen.dart';
import 'web_watch.dart';
import 'web_where.dart';

/// Comics that remember their page on a site.
List<Node> comicsOfSites(Vault v) => [
  for (final n in v.all)
    if (!n.isFolder &&
        !n.isTrashed &&
        n.data['web'] is Map &&
        isComicNote(n) &&
        sitesOf(n).isNotEmpty &&
        !v.isHidden(n) &&
        !v.isClosed(n) &&
        !v.isAgeOut(n))
      n,
]..sort((a, b) => a.displayTitle.compareTo(b.displayTitle));

class SiteNews {
  /// The page with the list, and what is on it.
  final String address;
  final List<WebFile> links;

  /// Why there is nothing to compare with.
  final String why;
  static const shut = 'Страница не открылась';
  const SiteNews(this.address, this.links, [this.why = '']);
}

Future<void> openNewChapters(BuildContext context) async {
  final page = context.services.openWeb();
  if (page == null) {
    Toasts.instance.show('Здесь сайты не открываются');
    return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => NewChaptersScreen(page)),
  );
}

/// Goes to the pages of comics, one after another, and looks what is there.
class SiteLook {
  final WebPage page;
  final bool Function() stopped;
  SiteLook(this.page, this.stopped);

  Future<bool> _wait(int ms) async {
    for (var i = 0; i < ms && !stopped(); i += 100) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return !stopped();
  }

  /// Null = stopped.
  Future<SiteNews?> ask(Node n) async {
    var why = '';
    var first = '';
    // The last one it was taken from is asked first.
    for (final u in sitesOf(n).reversed.take(3)) {
      if (first.isEmpty) first = u;
      final (x, l) = await _links(u);
      if (stopped()) return null;
      if (l.isNotEmpty) return SiteNews(u, l);
      if (x == null) {
        why = SiteNews.shut;
        continue;
      }
      // A chapter was open when it was taken: its comic is above.
      if (listAbove(u, x.links) case final up?) {
        final (_, l) = await _links(up);
        if (stopped()) return null;
        if (l.isNotEmpty) return SiteNews(up, l);
      }
      why = 'Список глав на странице не виден';
    }
    return SiteNews(first, const [], why);
  }

  Future<(PageSniff?, List<WebFile>)> _links(String u) async {
    PageSniff? x;
    // The page before this one must not be taken for it.
    try {
      await page.run("document.documentElement.setAttribute('nottywas','1')");
    } catch (_) {
      // Nothing is open yet.
    }
    await page.open(phoneAddress(u));
    for (var i = 0; i < 40 && page.loaded.value < 100; i++) {
      if (!await _wait(500)) return (null, const <WebFile>[]);
    }
    // What the page draws by itself comes a little later.
    for (final ms in const [900, 1800, 2500]) {
      if (!await _wait(ms)) return (null, const <WebFile>[]);
      try {
        final was = await page.run(
          "document.documentElement.getAttribute('nottywas') || ''",
        );
        if ('$was'.contains('1')) continue;
        x = PageSniff.of(await page.run(sniffScript)) ?? x;
      } catch (_) {
        // The page is changing.
      }
      final l = x == null ? const <WebFile>[] : chapterLinks(x.links);
      if (l.isNotEmpty) return (x, l);
    }
    return (x, const <WebFile>[]);
  }
}

/// What was seen, till the app is closed: only of the notebook it is of.
class SeenNews {
  SeenNews._();
  static Object? _of;
  static final _seen = <String, SiteNews>{};
  static Map<String, SiteNews> of(Vault v) {
    if (_of != v.store.root.path) {
      _of = v.store.root.path;
      _seen.clear();
    }
    return _seen;
  }
}

class NewChaptersScreen extends StatefulWidget {
  final WebPage page;
  const NewChaptersScreen(this.page, {super.key});

  @override
  State<NewChaptersScreen> createState() => _NewChaptersScreenState();
}

class _NewChaptersScreenState extends State<NewChaptersScreen> {
  WebPage get _page => widget.page;

  Map<String, SiteNews> get _seen => SeenNews.of(_vault);
  late final _look = SiteLook(_page, () => _stop || !mounted);
  var _whole = false;

  Node? _at;
  var _done = 0, _all = 0;
  var _stop = false;
  late Vault _vault;
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vault = context.vault;
    if (_started) return;
    _started = true;
    // What was seen by itself or a while ago is shown at once.
    if (_seen.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_go()));
    }
  }

  @override
  void dispose() {
    _stop = true;
    _page.leave();
    super.dispose();
  }

  Future<void> _go([List<Node>? only]) async {
    if (_at != null) return;
    final l = only ?? comicsOfSites(_vault);
    _stop = false;
    _done = 0;
    _all = l.length;
    for (final n in l) {
      if (_stop || !mounted) break;
      setState(() => _at = n);
      final x = await _look.ask(n);
      if (x == null) break;
      _seen[n.id] = x;
      _done++;
    }
    if (only == null && !_stop) _whole = true;
    if (mounted) setState(() => _at = null);
  }

  Future<void> _open(Node n, SiteNews s, {required bool take}) async {
    await openWebPhotos(
      context,
      node: n,
      address: take ? s.address : null,
      look: take ? null : s.address,
    );
    if (mounted) setState(() {});
  }

  String _said(List<WebFile> l) {
    final names = webChapters(l);
    final no = [
      for (final f in l)
        if (names[f]!.number.isNotEmpty) names[f]!.number,
    ]..sort(naturalCompare);
    if (no.isEmpty) return 'Новых: ${l.length}';
    return no.length <= 6
        ? 'Главы ${no.join(', ')}'
        : 'Главы ${no.first}–${no.last}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vault,
      builder: (context, _) {
        final all = comicsOfSites(_vault);
        final fresh = <(Node, SiteNews, List<WebFile>)>[];
        final blind = <(Node, SiteNews)>[], same = <Node>[];
        for (final n in all) {
          final s = _seen[n.id];
          if (s == null) continue;
          if (s.why.isNotEmpty) {
            blind.add((n, s));
          } else if (newChapters(n, s.links) case final l when l.isNotEmpty) {
            fresh.add((n, s, l));
          } else {
            same.add(n);
          }
        }
        fresh.sort((a, b) => b.$3.length - a.$3.length);
        final busy = _at != null;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Новые главы'),
            actions: [
              if (all.isNotEmpty)
                IconButton(
                  key: const Key('newsAgain'),
                  tooltip: busy ? 'Остановить' : 'Проверить ещё раз',
                  icon: Icon(busy ? Icons.stop : Icons.refresh),
                  onPressed: busy
                      ? () => setState(() => _stop = true)
                      : () => unawaited(_go()),
                ),
            ],
          ),
          body: Stack(
            children: [
              // The page works behind the list: unseen ones do not draw.
              if (busy)
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: IgnorePointer(child: _page.view()),
                  ),
                ),
              Positioned.fill(
                child: Material(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: all.isEmpty
                      ? _none()
                      : ListView(
                          key: const Key('newsList'),
                          padding: const EdgeInsets.only(bottom: 24),
                          children: [
                            _head(busy, fresh.length),
                            _watch(context),
                            for (final (n, s, l) in fresh)
                              _row(
                                n,
                                _said(l),
                                trailing: Text(
                                  '+${l.length}',
                                  style: const TextStyle(
                                    color: NColors.yellow,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                onTap: () => _open(n, s, take: true),
                              ),
                            if (blind.isNotEmpty)
                              _title('Посмотрите сами: ${blind.length}'),
                            for (final (n, s) in blind)
                              _row(
                                n,
                                s.why,
                                trailing: const Icon(Icons.open_in_browser),
                                onTap: () => _open(n, s, take: false),
                              ),
                            if (same.isNotEmpty)
                              ExpansionTile(
                                key: const Key('newsSame'),
                                title: Text('Без новых: ${same.length}'),
                                children: [
                                  for (final n in same)
                                    _row(
                                      n,
                                      'Всё скачано',
                                      onTap: () =>
                                          _open(n, _seen[n.id]!, take: false),
                                    ),
                                ],
                              ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Who is looked at without being asked.
  Widget _watch(BuildContext context) {
    final l = watchedOf(_vault);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (n, w) in l)
          ListTile(
            key: Key('watch_${n.id}'),
            dense: true,
            leading: Icon(n.isFolder ? Icons.folder : Icons.auto_stories),
            title: Text(n.displayTitle),
            subtitle: Text('Проверяется само: ${w.words}'),
            trailing: const Icon(Icons.tune, size: 20),
            onTap: () => unawaited(editWatch(context, n)),
          ),
        ListTile(
          key: const Key('watchAdd'),
          dense: true,
          leading: Icon(Icons.schedule, color: context.accent),
          title: const Text('Проверять папку по расписанию'),
          subtitle: l.isEmpty
              ? const Text('Например, по средам в 19:00 и 22:00')
              : null,
          onTap: () async {
            final r = await pickFolder(
              context,
              _vault,
              title: 'Какую папку проверять?',
              okLabel: 'ЭТУ',
              puts: false,
            );
            final n = r == null || r.$2 == null ? null : _vault.get(r.$2!);
            if (n != null && context.mounted) await editWatch(context, n);
          },
        ),
      ],
    );
  }

  Widget _title(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
    child: Text(s, style: TextStyle(color: NColors.textDim)),
  );

  Widget _head(bool busy, int fresh) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          busy
              ? 'Смотрю: ${_at!.displayTitle} · $_done из $_all'
              : fresh > 0
              ? 'Нажмите на комикс: новые главы будут уже отмечены'
              : !_whole && _stop
              ? 'Проверка остановлена'
              : 'Новых глав пока нет',
          key: const Key('newsSaid'),
          style: TextStyle(color: NColors.textDim),
        ),
        if (busy) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _all == 0 ? null : _done / _all),
        ],
      ],
    ),
  );

  Widget _none() => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        'Здесь появятся комиксы, главы которых вы скачали с сайта через '
        'приложение: оно запоминает страницу и проверит её',
        textAlign: TextAlign.center,
        style: TextStyle(color: NColors.textDim, height: 1.4),
      ),
    ),
  );

  Widget _row(
    Node n,
    String said, {
    Widget? trailing,
    required VoidCallback onTap,
  }) => ListTile(
    key: Key('news_${n.id}'),
    leading: ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 40,
        height: 56,
        child: n.gallery.isEmpty
            ? ColoredBox(
                color: NColors.panel,
                child: const Icon(Icons.auto_stories_outlined),
              )
            : EncryptedImage(attachmentId: n.gallery.first, cacheWidth: 160),
      ),
    ),
    title: Text(n.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(said),
    trailing: trailing,
    onTap: _at == null ? onTap : null,
  );
}
