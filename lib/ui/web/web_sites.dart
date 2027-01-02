/// Chosen sites: one touch from the first screen of the app's browser.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

typedef WebSite = ({String url, String name});

const _key = 'webSites';

List<WebSite> keptSites(Map<String, dynamic> views) => [
  if (views[_key] case final List l)
    for (final x in l)
      if (x is Map && '${x['u'] ?? ''}'.startsWith('http'))
        (
          url: '${x['u']}',
          name: '${x['n'] ?? ''}'.trim().isEmpty
              ? hostName('${x['u']}')
              : '${x['n']}'.trim(),
        ),
];

/// One place, however its address is written.
String siteKey(String url) => url
    .split('#')
    .first
    .replaceFirst(RegExp(r'^https?://(www\.|m\.)?', caseSensitive: false), '')
    .replaceFirst(RegExp(r'/+$'), '')
    .toLowerCase();

/// «a.site», without «www.».
String hostName(String url) =>
    (Uri.tryParse(url)?.host ?? url).replaceFirst(RegExp(r'^(www|m)\.'), '');

String homeOf(String url) {
  final u = Uri.tryParse(url);
  return u == null ? url : '${u.scheme}://${u.authority}/';
}

void _keep(BuildContext context, List<WebSite> l) =>
    context.app.keepView(_key, [
      for (final x in l) {'u': x.url, 'n': x.name},
    ]);

List<WebSite> _now(BuildContext context) =>
    keptSites(context.vault.settings.views);

bool isSiteKept(BuildContext context, String url) {
  final k = siteKey(url);
  return _now(context).any((x) => siteKey(x.url) == k);
}

/// The star: keeps the open page or the whole site, or lets it go.
Future<void> starSite(BuildContext context, String url, String title) async {
  final had = _now(context), k = siteKey(url);
  if (had.any((x) => siteKey(x.url) == k)) {
    return _drop(context, had.firstWhere((x) => siteKey(x.url) == k));
  }
  var to = (url: homeOf(url), name: hostName(url));
  final home = siteKey(to.url);
  if (home != k) {
    final page = (
      url: url.split('#').first,
      name: title.trim().isEmpty ? hostName(url) : title.trim(),
    );
    final whole = had.any((x) => siteKey(x.url) == home);
    final got = await showModalBottomSheet<WebSite>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('В избранные сайты')),
            if (!whole)
              ListTile(
                key: const Key('siteHome'),
                leading: const Icon(Icons.home_outlined),
                title: const Text('Весь сайт'),
                subtitle: Text(to.name),
                onTap: () => Navigator.pop(c, to),
              ),
            ListTile(
              key: const Key('sitePage'),
              leading: const Icon(Icons.article_outlined),
              title: const Text('Эту страницу'),
              subtitle: Text(
                page.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.pop(c, page),
            ),
          ],
        ),
      ),
    );
    if (got == null || !context.mounted) return;
    to = got;
  }
  _keep(context, [..._now(context), to]);
  Toasts.instance.show('«${to.name}» в избранных сайтах');
}

void _drop(BuildContext context, WebSite x) {
  final app = context.app, l = _now(context);
  final at = l.indexOf(x);
  if (at < 0) return;
  _keep(context, [...l]..removeAt(at));
  Toasts.instance.show(
    '«${x.name}» убран из избранных',
    action: ToastAction('ВЕРНУТЬ', () {
      if (!app.isUnlocked) return;
      final now = keptSites(app.vault.settings.views);
      app.keepView(_key, [
        for (final y in [...now]..insert(at.clamp(0, now.length), x))
          {'u': y.url, 'n': y.name},
      ]);
    }),
  );
}

Future<void> _menu(BuildContext context, WebSite x) async {
  final l = _now(context), at = l.indexOf(x);
  final what = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(x.url, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          for (final (id, icon, words) in [
            ('name', Icons.edit_outlined, 'Переименовать'),
            if (at > 0) ('first', Icons.vertical_align_top, 'Поставить первым'),
            ('drop', Icons.star_border, 'Убрать из избранных'),
          ])
            ListTile(
              key: Key('site_$id'),
              leading: Icon(icon),
              title: Text(words),
              onTap: () => Navigator.pop(c, id),
            ),
        ],
      ),
    ),
  );
  if (what == null || !context.mounted) return;
  switch (what) {
    case 'name':
      final n = await promptText(
        context,
        'Как назвать сайт',
        initial: x.name,
        required: true,
      );
      if (n == null || n.trim().isEmpty || !context.mounted) return;
      _keep(context, [
        for (final y in _now(context))
          y == x ? (url: x.url, name: n.trim()) : y,
      ]);
    case 'first':
      _keep(context, [x, ..._now(context).where((y) => y != x)]);
    case 'drop':
      _drop(context, x);
  }
}

/// The chosen sites as squares with a letter; held, one can be renamed.
class WebSites extends StatelessWidget {
  final void Function(String url) onOpen;
  const WebSites({super.key, required this.onOpen});

  static const _colors = [
    Color(0xFF5C7CFA),
    Color(0xFFE8590C),
    Color(0xFF2B8A3E),
    Color(0xFFC2255C),
    Color(0xFF6741D9),
    Color(0xFF0B7285),
    Color(0xFF8D6E00),
  ];

  @override
  Widget build(BuildContext context) {
    final l = _now(context);
    if (l.isEmpty) {
      return Text(
        'Откройте сайт и нажмите звёздочку в строке адреса: он встанет сюда',
        style: TextStyle(color: NColors.textDim, height: 1.4),
      );
    }
    return GridView.extent(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      maxCrossAxisExtent: 96,
      childAspectRatio: 0.92,
      children: [
        for (final (i, x) in l.indexed)
          InkWell(
            key: Key('site_$i'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => onOpen(x.url),
            onLongPress: () => unawaited(_menu(context, x)),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color:
                        _colors[hostName(x.url).codeUnits
                                .fold(0, (a, b) => a + b) %
                            _colors.length],
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    x.name.characters.first.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 21,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    x.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The same from an open page; gives the address chosen.
Future<String?> pickSite(BuildContext context) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (c) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: ListenableBuilder(
        listenable: Listenable.merge([context.app, context.vault]),
        builder: (_, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Избранные сайты',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            WebSites(onOpen: (u) => Navigator.pop(c, u)),
          ],
        ),
      ),
    ),
  ),
);
