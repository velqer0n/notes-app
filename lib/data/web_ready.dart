/// What was open in the browser and ticked there, but not started yet: the
/// phone drops the app from its memory behind others, and a choice made by
/// hand must not be gone with it.
library;

import 'models.dart';
import 'vault.dart';
import 'web_files.dart';

/// Which list stood open over the page.
enum ReadyKind { page, photos, files, chapters }

class WebReady {
  final String address, agent, title;
  final String? node, parent;
  final ReadyKind kind;

  /// The links of a list; photos are gathered from the page anew.
  final List<WebFile> files;

  /// By key: what was ticked or not. What is not named is as it would be.
  final Map<String, bool> marks;
  final DateTime at;
  WebReady({
    required this.address,
    this.agent = '',
    this.title = '',
    this.node,
    this.parent,
    this.kind = ReadyKind.page,
    this.files = const [],
    this.marks = const {},
    DateTime? at,
  }) : at = at ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'a': address,
    'g': agent,
    if (title.isNotEmpty) 't': title,
    'n': ?node,
    'p': ?parent,
    'k': kind.name,
    if (files.isNotEmpty)
      'f': [
        for (final f in files)
          {
            'y': f.page ? 'l' : 'f',
            'u': f.url,
            if (f.label.isNotEmpty) 'x': f.label,
            if (f.name.isNotEmpty) 'n': f.name,
          },
      ],
    if (marks.isNotEmpty) ...{
      'on': [
        for (final e in marks.entries)
          if (e.value) e.key,
      ],
      'off': [
        for (final e in marks.entries)
          if (!e.value) e.key,
      ],
    },
    'd': at.millisecondsSinceEpoch,
  };

  static WebReady? _of(Map j) {
    final address = '${j['a'] ?? ''}';
    if (address.isEmpty) return null;
    return WebReady(
      address: address,
      agent: '${j['g'] ?? ''}',
      title: '${j['t'] ?? ''}',
      node: j['n'] as String?,
      parent: j['p'] as String?,
      kind: ReadyKind.values.asNameMap()[j['k']] ?? ReadyKind.page,
      files: [
        for (final x in j['f'] as List? ?? const []) ?WebFile.fromJson(x),
      ],
      marks: {
        for (final k in j['on'] as List? ?? const []) '$k': true,
        for (final k in j['off'] as List? ?? const []) '$k': false,
      },
      at: DateTime.fromMillisecondsSinceEpoch((j['d'] as num?)?.toInt() ?? 0),
    );
  }

  /// What [v] was left with; null = nothing, too old, or it was for a note
  /// that is gone or behind a password now.
  static WebReady? left(Vault v) {
    if (v.settings.webReady.isEmpty) return null;
    final WebReady r;
    try {
      final x = _of(v.settings.webReady);
      if (x == null) return null;
      r = x;
    } catch (_) {
      return null;
    }
    final old = DateTime.now().difference(r.at);
    if (old > (r.kind == ReadyKind.page ? _pageLives : _listLives)) return null;
    for (final id in [?r.node, ?r.parent]) {
      final n = v.get(id);
      if (n == null || n.isTrashed || mayNotTell(v, n)) return null;
    }
    return r;
  }

  static const _pageLives = Duration(hours: 6), _listLives = Duration(days: 3);
}

/// Nothing of it is written down outside of the folder with a password.
bool mayNotTell(Vault v, Node n) => v.isHidden(n) || v.isBehindLock(n);
