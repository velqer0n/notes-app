/// What a site was giving when the app was closed: kept in the note it was
/// going to, so that the rest can be taken later.
library;

import 'models.dart';
import 'vault.dart';
import 'web_chapters.dart';
import 'web_files.dart';
import 'web_photos.dart';

const _key = 'webLeft';

Map<String, Object?> photoJson(WebPhoto w) => {
  'k': w.key,
  'u': w.url,
  if (w.page != null) 'p': w.page,
};

/// A chapter whose pages are known.
typedef LeftChapter = ({
  String url,
  String label,
  WebChapterName name,
  List<WebPhoto> photos,
  bool openPages,
});

class WebLeft {
  /// The page it all is from and how the browser called itself.
  final String address, agent;
  final List<LeftChapter> chapters;

  /// Chapters nobody has looked into yet.
  final List<WebFile> links;

  /// Plain photos of a note: all of them, and how many stood there before.
  final List<WebPhoto> photos;
  final int from;
  final bool openPages, twins;
  const WebLeft({
    required this.address,
    required this.agent,
    this.chapters = const [],
    this.links = const [],
    this.photos = const [],
    this.from = 0,
    this.openPages = false,
    this.twins = true,
  });

  Map<String, Object?> toJson() => {
    'a': address,
    'g': agent,
    if (chapters.isNotEmpty)
      'c': [
        for (final c in chapters)
          {
            'u': c.url,
            'l': c.label,
            'v': c.name.volume,
            'n': c.name.number,
            'm': c.name.name,
            if (c.openPages) 'o': true,
            'p': [for (final w in c.photos) photoJson(w)],
          },
      ],
    if (links.isNotEmpty)
      'f': [
        for (final f in links) {'y': 'l', 'u': f.url, 'x': f.label},
      ],
    if (photos.isNotEmpty) 'p': [for (final w in photos) photoJson(w)],
    if (from > 0) 'i': from,
    if (openPages) 'o': true,
    if (!twins) 't': false,
  };

  /// What [n] still waits for; null = nothing.
  static WebLeft? of(Node n) {
    final j = n.data[_key];
    if (j is! Map) return null;
    final address = '${j['a'] ?? ''}';
    final got = gotFrom(n, address);
    List<WebPhoto> pics(Object? l) => [
      for (final x in l as List? ?? const []) ?WebPhoto.fromJson(x),
    ];
    final links = [
      for (final x in j['f'] as List? ?? const []) ?WebFile.fromJson(x),
    ];
    final chapters = <LeftChapter>[];
    for (final c in j['c'] as List? ?? const []) {
      if (c is! Map) continue;
      final url = '${c['u'] ?? ''}', label = '${c['l'] ?? ''}';
      if (got.containsKey(url)) continue;
      final photos = pics(c['p']);
      // Pictures the page made itself are gone with it: looked at anew.
      if (photos.isEmpty || photos.any((w) => isOwnOfPage(w.url))) {
        links.insert(0, WebFile(url: url, label: label, page: true));
        continue;
      }
      chapters.add((
        url: url,
        label: label,
        name: (
          volume: '${c['v'] ?? ''}',
          number: '${c['n'] ?? ''}',
          name: '${c['m'] ?? ''}',
        ),
        photos: photos,
        openPages: c['o'] == true,
      ));
    }
    final photos = pics(j['p']);
    final left = photos
        .where((w) => !got.containsKey(w.key) && !isOwnOfPage(w.url))
        .length;
    if (chapters.isEmpty && links.isEmpty && left == 0) return null;
    return WebLeft(
      address: address,
      agent: '${j['g'] ?? ''}',
      chapters: chapters,
      links: links,
      photos: photos,
      from: (j['i'] as num?)?.toInt() ?? 0,
      openPages: j['o'] == true,
      twins: j['t'] != false,
    );
  }

  /// How many photos have not come.
  int missing(Node n) {
    final got = gotFrom(n, address);
    return photos.where((w) => !got.containsKey(w.key)).length;
  }
}

/// What came to [n] from the page [address]: a photo or a chapter → its id.
Map<String, String> gotFrom(Node n, String address) => {
  if (n.data['web'] case final Map web)
    if (web[address] case final Map page)
      if (page['got'] case final Map got)
        for (final e in got.entries) '${e.key}': '${e.value}',
};

/// Null = all is here or not wanted. Saved with the note's next saving when
/// [now] is false.
Future<void> keepLeft(Vault v, Node n, WebLeft? l, {bool now = true}) async {
  if (l == null && !n.data.containsKey(_key)) return;
  l == null ? n.data.remove(_key) : n.data[_key] = l.toJson();
  if (now && v.get(n.id) != null) await v.save(n, touch: false);
}

/// Notes something is coming to right now.
final webGoing = <String>[];

/// Notes that wait for the rest; those behind a password are not named.
List<Node> waitingForRest(Vault v) => [
  for (final n in v.allNotes())
    if (n.data.containsKey(_key) &&
        !webGoing.contains(n.id) &&
        !n.isTrashed &&
        !v.isHidden(n) &&
        !v.isBehindLock(n) &&
        WebLeft.of(n) != null)
      n,
];
