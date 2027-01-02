import 'dart:async';

import '../services/net_gate.dart';
import 'lifestyle.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/crypto.dart';
import '../core/natural_sort.dart';
import 'copy_parts.dart';
import 'criteria.dart';
import 'custom_templates.dart';
import 'media_library.dart';
import 'day_log.dart';
import 'folder_rules.dart';
import 'file_date.dart';
import 'models.dart';
import 'page_who.dart' show movePagesWho;
import 'odd_pictures.dart';
import 'orgs.dart';
import 'search_query.dart';
import 'profile.dart';
import 'page_zip.dart' show SealedSource;
import 'relations.dart';
import 'settings.dart';
import 'trash_rules.dart';
import 'templates.dart';
import 'title_parts.dart';
import 'translate_text.dart';
import 'ages.dart';
import 'vault_store.dart';

class VaultException implements Exception {
  final String message;
  const VaultException(this.message);
  @override
  String toString() => message;
}

/// Work that went on after the notebook was locked.
class VaultClosedException implements Exception {
  const VaultClosedException();
  @override
  String toString() => 'Блокнот закрыт';
}

/// The unlocked vault: all nodes decrypted in memory, every change written
/// back encrypted. UI listens to it as a [ChangeNotifier].
class Vault extends ChangeNotifier {
  final VaultStore store;
  final Cipher cipher;
  final List<int> _rawKey;
  final Map<String, Node> _nodes = {};
  final List<String> broken;
  AppSettings settings;
  DateTime Function() clock;

  /// Folders whose password was entered during this session.
  final Set<String> unlockedFolders = {};

  /// Albums, playlists, favourites and deleted media.
  MediaLibrary media = MediaLibrary();

  /// Hidden albums opened during this session.
  final Set<String> unlockedAlbums = {};

  Future<void> _queue = Future.value();
  bool _disposed = false;
  bool get isDisposed => _disposed;

  Vault._(
    this.store,
    this.cipher,
    this._rawKey,
    List<Node> nodes,
    this.broken,
    this.settings,
    this.clock,
  ) {
    for (final n in nodes) {
      _nodes[n.id] = n;
    }
    _repairOrphans();
  }

  static Future<Vault> open(
    VaultStore store,
    List<int> rawKey, {
    DateTime Function()? clock,
  }) async {
    final cipher = await Cipher.fromBytes(rawKey);
    final sw = Stopwatch()..start();
    // None waits for another.
    final (r, said, own, media, log) = await (
      store.readAll(cipher),
      store.readSettings(),
      store.readTemplates(cipher),
      store.readMedia(cipher),
      store.readLog(cipher),
    ).wait;
    final read = sw.elapsed;
    final settings = AppSettings.fromJson(said);
    customTemplates
      ..clear()
      ..addAll(own.map(customTemplateFromJson).whereType<NoteTemplate>());
    final v = Vault._(
      store,
      cipher,
      List.unmodifiable(rawKey),
      r.nodes,
      r.broken,
      settings,
      clock ?? DateTime.now,
    );
    v.media = MediaLibrary.fromJson(media);
    v.log = DayLog.fromJson(log);
    await v.purgeExpiredTrash();
    await v.relinkMedia();
    await v._sweepGuests();
    v.openSteps = [
      if (store.readTimes case final t?) ...[
        ('список файлов', t.list),
        ('расшифровка', t.open),
        ('разбор', t.parse),
      ],
      ('остальное', sw.elapsed - read),
    ];
    return v;
  }

  /// What the opening was spent on, for the settings.
  List<(String, Duration)> openSteps = const [];

  List<int> get rawKey => _rawKey;

  // ------------------------------------------------------------------ io

  Future<T> _enqueue<T>(Future<T> Function() job) {
    final c = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        c.complete(await job());
      } catch (e, s) {
        c.completeError(e, s);
      }
    });
    return c.future;
  }

  /// Another notebook is taking the place of this one on the disk: nothing
  /// of this one may be written over it. What was not written meanwhile is,
  /// when that came to nothing.
  bool _sealed = false;
  final _held = <Future<void> Function()>[];
  Future<void> _write(Future<void> Function() job) async {
    // Closed: the notebook may be open anew by now, and what a late work
    // remembers here is older than what is written there.
    if (_disposed) return;
    await _enqueue(() async {
      if (_sealed) {
        _held.add(job);
      } else {
        await job();
      }
    });
  }

  /// Nothing new is brought into a closed notebook: it would lie there with
  /// no note to show it.
  void _mustBeOpen() {
    if (_disposed) throw const VaultClosedException();
  }

  Future<void> seal() => _enqueue(() async => _sealed = true);
  Future<void> unseal() => _enqueue(() async {
    _sealed = false;
    for (final job in _held) {
      await job();
    }
    _held.clear();
  });

  /// Waits until every pending write has reached the disk.
  Future<void> flush() => _enqueue(() async {});

  /// Long notes waiting to be written: the next change of one joins it.
  /// Else a book saved every few seconds, each time for longer than that,
  /// lined up and held the app even after it was deleted.
  final _waiting = <String, _Waiting>{};

  Future<void> _persist(Node n) {
    final id = n.id;
    final snapshot = n.clone();
    final parts = n.data['sections'];
    if (!VaultStore.isLong(n)) {
      return _write(() => store.writeNode(cipher, snapshot));
    }
    if (_waiting[id] case final w?) {
      w
        ..node = snapshot
        ..parts = parts;
      return w.done;
    }
    final w = _waiting[id] = _Waiting(snapshot, parts);
    return w.done = _write(() async {
      if (!identical(_waiting[id], w)) return; // deleted for good meanwhile
      _waiting.remove(id);
      await store.writeNode(cipher, w.node, parts: w.parts);
    });
  }

  /// Own templates (Settings → Свои шаблоны), in menu order.
  List<NoteTemplate> get ownTemplates => List.unmodifiable(customTemplates);

  Future<void> saveOwnTemplates(List<NoteTemplate> list) async {
    customTemplates
      ..clear()
      ..addAll(list);
    notifyListeners();
    final json = [for (final t in list) t.toJson()];
    await _write(() => store.writeTemplates(cipher, json));
  }

  /// Adds templates brought by an imported folder that this vault lacks.
  Future<void> mergeOwnTemplates(Iterable<NoteTemplate> list) async {
    final known = {for (final t in customTemplates) t.id};
    final add = list.where((t) => !known.contains(t.id)).toList();
    if (add.isEmpty) return;
    await saveOwnTemplates([...customTemplates, ...add]);
  }

  /// Nothing on the screen shows it: nobody is told.
  Future<void> keepWebReady(Map<String, dynamic> j) async {
    if (_disposed || j.isEmpty && settings.webReady.isEmpty) return;
    settings = settings.copyWith(webReady: j);
    await _write(() => store.writeSettings(settings.toJson()));
  }

  Future<void> saveSettings(AppSettings s) async {
    settings = s;
    notifyListeners();
    await _write(() => store.writeSettings(s.toJson()));
  }

  /// A node whose parent disappeared (e.g. a partially restored backup) is
  /// shown at the root instead of vanishing.
  void _repairOrphans() {
    for (final n in _nodes.values) {
      if (n.parentId != null && !_nodes.containsKey(n.parentId)) {
        n.parentId = null;
      }
    }
  }

  // ---------------------------------------------------------------- read

  Node? get(String? id) => id == null ? null : _nodes[id] ?? _guests[id];

  /// Files looked at without being kept: notes in memory only, found by
  /// nothing but [get].
  final Map<String, Node> _guests = {};
  bool isGuest(Node n) => _guests.containsKey(n.id);

  Node addGuest(String title, {String? template}) {
    final n = Node(
      id: newId(),
      type: NodeType.note,
      title: title,
      createdAt: clock(),
      data: {'template': ?template},
    );
    return _guests[n.id] = n;
  }

  /// Their files, to be removed when the app opens next: it may be killed
  /// while one is looked at.
  File get _guestList => File('${store.root.path}/guests');
  Future<void> _noteGuests() => _enqueue(() async {
    final ids = [
      for (final n in _guests.values)
        for (final a in n.attachments) a.id,
    ];
    if (ids.isEmpty) {
      if (await _guestList.exists()) await _guestList.delete();
    } else {
      await _guestList.writeAsString(ids.join('\n'));
    }
  });

  Future<void> _sweepGuests() async {
    try {
      if (!await _guestList.exists()) return;
      final ids = {
        for (final l in await _guestList.readAsLines())
          if (l.trim().isNotEmpty) l.trim(),
      };
      // A note that was not read may need its files yet.
      if (broken.isNotEmpty) return;
      await _deleteFiles(ids.difference(usedFiles()));
      await _guestList.delete();
    } catch (_) {}
  }

  /// The guest [n] becomes a note like any other, in the folder [parentId].
  Future<void> keepGuest(Node n, String? parentId) async {
    _checkParent(parentId);
    if (_guests.remove(n.id) == null) return;
    n
      ..parentId = parentId
      ..updatedAt = clock();
    _nodes[n.id] = n;
    notifyListeners();
    await _persist(n);
    await _noteGuests();
  }

  /// Looked at and left: nothing of it stays.
  Future<void> dropGuest(Node n) async {
    if (_guests.remove(n.id) == null) return;
    await _deleteFiles(
      {
        for (final a in n.attachments) ...[a.id, ?a.orig],
      }.difference(usedFiles()),
    );
    await _noteGuests();
  }

  Iterable<Node> get all => _nodes.values;
  int get count => _nodes.length;

  /// Files of these [parts], those in the trash too: left out of a copy.
  Set<String> filesOf(Set<CopyPart> parts) => {
    if (parts.isNotEmpty)
      for (final e in copyPartsOf(all, media.toJson()).entries)
        if (parts.contains(e.value)) e.key,
  };

  /// Ancestors from the root down to [id] (inclusive).
  List<Node> path(String? id) {
    final out = <Node>[];
    var cur = get(id);
    final seen = <String>{};
    while (cur != null && seen.add(cur.id)) {
      out.insert(0, cur);
      cur = get(cur.parentId);
    }
    return out;
  }

  bool isDescendantOrSelf(String? candidate, String ancestorId) {
    for (final n in path(candidate)) {
      if (n.id == ancestorId) return true;
    }
    return false;
  }

  /// Trashed, or inside a trashed folder.
  bool isHidden(Node n) => _anyAbove(n.id, (a) => a.isTrashed);

  /// The same as asking [path], without a list of it: it is asked of every
  /// note, and there are thousands.
  bool _anyAbove(String? id, bool Function(Node) test) {
    var cur = get(id);
    // Folders lying in one another in a ring (a spoiled copy) end too.
    for (var i = 0; cur != null && i <= _nodes.length; i++) {
      if (test(cur)) return true;
      cur = get(cur.parentId);
    }
    return false;
  }

  /// Inside a folder with a password that was not entered this session.
  /// The locked folder itself is still visible (with a lock icon).
  bool isBehindLock(Node n) {
    return _anyAbove(n.parentId, needsUnlock);
  }

  /// In a folder with a password, open now or not.
  bool isInLocked(Node n) => _anyAbove(n.id, (a) => a.isFolder && a.isLocked);

  void openFolderByOwner(Node f) {
    unlockedFolders.add(f.id);
    notifyListeners();
  }

  // ----------------------------------------------------------------- ages

  /// Which ages are shown, kept over restarts.
  static const agesKey = 'agesShown';
  Set<Age> get agesShown => switch (settings.views[agesKey]) {
    final List l => {
      for (final a in Age.values)
        if (l.contains(a.name)) a,
    },
    _ => {...Age.values},
  };

  int _agesVersion = -1;
  AgeView _agesNow = AgeView.all;

  /// What is left out by «Что показывать».
  AgeView get ages {
    if (_agesVersion != _version) {
      final shown = agesShown;
      _agesNow = shown.isEmpty || shown.length == Age.values.length
          ? AgeView.all
          : AgeView.of(shown, all, media);
      _agesVersion = _version;
    }
    return _agesNow;
  }

  /// Not shown now for its age.
  bool isAgeOut(Node n) => ages.nodes.contains(n.id);

  /// Not to be seen now: behind a password or left out for its age. What
  /// changes notes or looks for doubles asks [isBehindLock] instead, or it
  /// would take such a note for one that is not there.
  bool isClosed(Node n) => isBehindLock(n) || isAgeOut(n);

  /// Notes and folders that may be seen now. What only offers words to pick
  /// from asks this too: a tag of a note behind a password tells of it.
  Iterable<Node> get inSight =>
      _nodes.values.where((n) => !isHidden(n) && !isClosed(n));

  /// What stands in place of a name that is not to be seen now.
  static const closedName = 'Скрыто';

  /// The name of the note [id] where another one speaks of it: empty when
  /// there is none, [closedName] when it is not to be seen now.
  String nameOf(String? id) {
    final n = get(id);
    if (n == null) return '';
    return isClosed(n) ? closedName : n.displayTitle;
  }

  /// Something in these [ids], however deep, is left out for its age: told
  /// before it is deleted or sent along.
  bool agesHideIn(Iterable<String> ids) {
    final v = ages;
    if (v.files.isEmpty && v.nodes.isEmpty) return false;
    final roots = ids.toSet();
    return all.any(
      (n) =>
          (v.nodes.contains(n.id) ||
              n.attachments.any((a) => v.files.contains(a.id))) &&
          _anyAbove(n.id, (x) => roots.contains(x.id)),
    );
  }

  Future<void> setAge(Iterable<String> files, Age? age) async {
    for (final id in files) {
      final sum = media.ages[id]?.sum ?? '';
      if (age != null) {
        media.ages[id] = AgeMark(age, AgeBy.own, full: true, sum: sum);
      } else {
        media.ages.remove(id);
      }
      if (sum.isEmpty) continue;
      // The same picture elsewhere.
      for (final e in media.ages.entries.toList()) {
        if (e.value.sum != sum || e.key == id) continue;
        if (age != null) {
          media.ages[e.key] = media.ages[id]!;
        } else if (e.value.by == AgeBy.own) {
          media.ages.remove(e.key);
        }
      }
    }
    await saveMedia();
  }

  Future<void> setAgeOfNotes(Iterable<String> ids, Age? age) async {
    for (final id in ids) {
      age == null ? media.ageNotes.remove(id) : media.ageNotes[id] = age;
    }
    await saveMedia();
  }

  bool needsUnlock(Node folder) =>
      folder.isLocked && !unlockedFolders.contains(folder.id);

  SortSpec sortFor(String? folderId) => folderId == null
      ? settings.rootSort
      : (get(folderId)?.sort ?? SortSpec.defaultSpec);

  Future<void> setSort(String? folderId, SortSpec spec) async {
    if (folderId == null) {
      await saveSettings(settings.copyWith(rootSort: spec));
      return;
    }
    final f = get(folderId);
    if (f == null) return;
    f.sort = spec;
    notifyListeners();
    await _persist(f);
  }

  /// Folder shown as a list instead of the grid.
  bool listViewFor(String? folderId) => folderId == null
      ? settings.rootList
      : get(folderId)?.data['view'] == 'list';

  Future<void> setListView(String? folderId, bool list) async {
    if (folderId == null) {
      await saveSettings(settings.copyWith(rootList: list));
      return;
    }
    final f = get(folderId);
    if (f == null) return;
    if (list) {
      f.data['view'] = 'list';
    } else {
      f.data.remove('view');
    }
    notifyListeners();
    await _persist(f);
  }

  List<Node> children(String? parentId) {
    final off = ages.nodes;
    final list = _nodes.values
        .where(
          (n) => n.parentId == parentId && !n.isTrashed && !off.contains(n.id),
        )
        .toList();
    sortNodes(list, sortFor(parentId), settings);
    return list;
  }

  /// Notes (not folders) anywhere inside [folderId] (null = everywhere),
  /// skipping locked folders that are not open; sorted like that folder.
  List<Node> notesUnder(String? folderId) {
    final list = _nodes.values.where((n) {
      if (n.isFolder || isHidden(n) || isClosed(n)) return false;
      return folderId == null || _anyAbove(n.parentId, (a) => a.id == folderId);
    }).toList();
    sortNodes(list, sortFor(folderId), settings);
    return list;
  }

  int childCount(String id) => _nodes.values
      .where((n) => n.parentId == id && !n.isTrashed && !isAgeOut(n))
      .length;

  static const _typeOrder = {
    NodeType.folder: 0,
    NodeType.account: 1,
    NodeType.person: 2,
    NodeType.checklist: 3,
    NodeType.note: 4,
  };

  /// Pinned items first, then favourites, then everything else; inside
  /// each group folders come before notes, then the chosen order.
  /// "Descending" only flips the chosen order, never these groups.
  static void sortNodes(
    List<Node> list,
    SortSpec spec, [
    AppSettings settings = const AppSettings(),
  ]) {
    int byName(Node a, Node b) =>
        naturalCompare(a.displayTitle, b.displayTitle);
    list.sort((a, b) {
      final p = (a.pinned ? 0 : 1).compareTo(b.pinned ? 0 : 1);
      if (p != 0) return p;
      final s = (a.starred ? 0 : 1).compareTo(b.starred ? 0 : 1);
      if (s != 0) return s;
      final f = (a.isFolder ? 0 : 1).compareTo(b.isFolder ? 0 : 1);
      if (f != 0) return f;
      int c;
      switch (spec.mode) {
        case SortMode.name:
          c = byName(a, b);
        case SortMode.created:
          c = a.createdAt.compareTo(b.createdAt);
        case SortMode.updated:
          c = a.updatedAt.compareTo(b.updatedAt);
        case SortMode.type:
          c = _typeOrder[a.type]!.compareTo(_typeOrder[b.type]!);
          if (c == 0) c = byName(a, b);
        case SortMode.rating:
          c = scoreOf(
            b,
            spec.score,
            settings,
          ).compareTo(scoreOf(a, spec.score, settings)); // best first
          if (c == 0) c = b.shownRating.compareTo(a.shownRating);
      }
      if (spec.descending) c = -c;
      if (c == 0) c = byName(a, b);
      if (c == 0) c = a.id.compareTo(b.id);
      return c;
    });
  }

  /// Visible, reachable notes (not folders) outside locked folders.
  Iterable<Node> _reachable() =>
      _nodes.values.where((n) => !isHidden(n) && !isClosed(n));

  /// All notes outside locked folders, those left out for their age too: for
  /// what looks for doubles or works on the notes by itself.
  Iterable<Node> get everyNote => _nodes.values.where(
    (n) => !n.isFolder && !isHidden(n) && !isBehindLock(n),
  );

  List<Node> allNotes() {
    final l = _reachable().where((n) => !n.isFolder).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return l;
  }

  List<Node> favorites() {
    final l = _reachable().where((n) => n.starred).toList();
    sortNodes(l, SortSpec.defaultSpec);
    return l;
  }

  /// Notes matching [test] that sit in locked folders not opened yet,
  /// grouped by the outermost such folder.
  Map<Node, List<Node>> lockedMatches(bool Function(Node) test) {
    final out = <Node, List<Node>>{};
    for (final n in _nodes.values) {
      if (n.isFolder || isHidden(n) || !isBehindLock(n) || !test(n)) continue;
      final outer = path(n.parentId).firstWhere(needsUnlock);
      out.putIfAbsent(outer, () => []).add(n);
    }
    return out;
  }

  List<Node> byType(NodeType t) {
    final l = _reachable().where((n) => n.type == t).toList();
    sortNodes(l, SortSpec.defaultSpec);
    return l;
  }

  static String _norm(String s) => s.toLowerCase().replaceAll('ё', 'е');

  /// Every word of [query] must appear somewhere in the item. Items whose
  /// title matches come first, then the most recently edited.
  ///
  /// Words it knows are filters: "персонаж кагуя", "фильм 2019",
  /// "аниме оценка 9+". When the filters find nothing, it is all text.
  List<Node> search(String query) {
    final q = parseSearch(query);
    if (q.hasFilters) {
      final found = _search(q.words, q.matches);
      if (found.isNotEmpty) return found;
    }
    return _search(
      _norm(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList(),
      null,
    );
  }

  List<Node> _search(List<String> words, bool Function(Node)? filter) {
    if (words.isEmpty && filter == null) return [];
    final hits = <(Node, bool)>[];
    for (final n in _reachable()) {
      if (filter != null && (n.isFolder || !filter(n))) continue;
      final hay = _hayOf(n);
      if (words.every(hay.contains)) {
        final title = _norm(n.displayTitle);
        hits.add((n, words.every(title.contains)));
      }
    }
    hits.sort((a, b) {
      if (a.$2 != b.$2) return a.$2 ? -1 : 1;
      return b.$1.updatedAt.compareTo(a.$1.updatedAt);
    });
    return hits.map((h) => h.$1).toList();
  }

  // Indexes rebuilt lazily after any change (see notifyListeners).
  int _version = 0;
  int _indexVersion = -1;
  Map<String, List<Node>> _byTitle = {};
  Map<String, Set<String>> _linksTo = {};

  OrgIndex? _orgs;
  int _orgsVersion = -1;

  /// Who is in which organisation, rebuilt after any change.
  OrgIndex orgIndex() {
    if (_orgs == null || _orgsVersion != _version) {
      _orgsVersion = _version;
      _orgs = OrgIndex(_reachable().where((n) => !n.isFolder));
    }
    return _orgs!;
  }

  /// What the indexes need of a note, read out of it once: every save used
  /// to look through the texts of all of them.
  final _gists = <String, _Gist>{};
  _Gist _gistOf(Node n) => _gists[n.id] ??= _Gist(n);

  /// [Node.searchText] with the names of the notes a top or a tier list
  /// holds, but not of those that are not to be seen now.
  String searchTextOf(Node n) {
    final names = [
      for (final e in linkedEntries(n))
        if (get(e.targetId) case final t? when !isHidden(t))
          if (isClosed(t)) null else t.displayTitle
        else
          e.text,
    ].nonNulls.toSet();
    return names.isEmpty
        ? n.searchText
        : '${n.searchText}\n${names.join('\n')}';
  }

  /// Texts as the search compares them, up to [_hayMax] letters in all.
  final _hays = <String, String>{};
  int _haySize = 0;
  static const _hayMax = 24000000;
  String _hayOf(Node n) {
    if (_hays[n.id] case final h?) return h;
    final h = _norm(searchTextOf(n));
    if (_haySize + h.length <= _hayMax) {
      _haySize += h.length;
      _hays[n.id] = h;
    }
    return h;
  }

  void _dropHays() {
    _hays.clear();
    _haySize = 0;
  }

  /// Gives back what is only kept to be quick.
  void freeMemory() {
    _dropHays();
    _images.clear();
    _smalls.clear();
  }

  /// [n] alone was changed.
  void _notifyOf(Node n) {
    _gists.remove(n.id);
    if (_hays.remove(n.id) case final h?) _haySize -= h.length;
    _version++;
    if (!_disposed) super.notifyListeners();
  }

  void _ensureIndex() {
    if (_indexVersion == _version) return;
    _indexVersion = _version;
    _byTitle = {};
    for (final n in _nodes.values) {
      if (n.isTrashed) continue;
      final t = _gistOf(n).title;
      if (t.isEmpty) continue;
      _byTitle.putIfAbsent(t, () => []).add(n);
    }
    _linksTo = {};
    for (final n in _nodes.values) {
      if (n.isTrashed) continue;
      final g = _gistOf(n);
      if (g.refs.isEmpty && g.wiki.isEmpty) continue;
      final targets = {...g.refs};
      for (final t in g.wiki) {
        final r = _resolveIndexed(t, n);
        if (r != null) targets.add(r.id);
      }
      for (final t in targets) {
        if (t != n.id) _linksTo.putIfAbsent(t, () => {}).add(n.id);
      }
    }
  }

  Node? _resolveIndexed(String title, Node? near) {
    final hits = (_byTitle[normTitle(title)] ?? const <Node>[])
        .where((n) => !isHidden(n))
        .toList();
    if (hits.isEmpty) return null;
    if (near != null) {
      for (final h in hits) {
        if (h.parentId == near.parentId && h.id != near.id) return h;
      }
    }
    // Notes before folders, then the oldest (most likely the "real" one).
    hits.sort((a, b) {
      final f = (a.isFolder ? 1 : 0).compareTo(b.isFolder ? 1 : 0);
      return f != 0 ? f : a.createdAt.compareTo(b.createdAt);
    });
    return hits.firstWhere((h) => h.id != near?.id, orElse: () => hits.first);
  }

  /// The note a `[[title]]` written in [near] points to.
  Node? resolveTitle(String title, {Node? near}) {
    _ensureIndex();
    return _resolveIndexed(title, near);
  }

  /// Notes that link to [id] (backlinks), most recently edited first.
  /// Explicit relations are not counted: they have their own panel.
  List<Node> backlinks(String id) {
    _ensureIndex();
    final l =
        (_linksTo[id] ?? const <String>{})
            .map(get)
            .whereType<Node>()
            .where((n) => !isHidden(n) && !isClosed(n))
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return l;
  }

  // ----------------------------------------------------------- relations

  bool _visible(Node? n) => n != null && !isHidden(n) && !isClosed(n);

  /// Every relation of [n], both the ones stored on it and the ones other
  /// notes have with it (shown inverted: "родитель" there = "ребёнок" here).
  List<RelView> relationsOf(Node n) {
    final out = <RelView>[];
    for (final r in n.relations) {
      final other = get(r.targetId);
      if (!_visible(other) || other!.id == n.id) continue;
      out.add(
        RelView(
          other: other,
          kind: r.kind,
          note: r.note,
          customLabel: r.label,
          ownerId: n.id,
          relationId: r.id,
          own: true,
          rel: r,
        ),
      );
    }
    for (final o in _inboundIndex()[n.id] ?? const <Node>[]) {
      if (o.id == n.id || !_visible(o)) continue;
      for (final r in o.relations) {
        if (r.targetId != n.id) continue;
        out.add(
          RelView(
            other: o,
            kind: relType(r.kind.inverseId),
            note: r.note,
            customLabel: r.inverseLabel.isNotEmpty ? r.inverseLabel : r.label,
            ownerId: o.id,
            relationId: r.id,
            own: false,
            rel: r,
          ),
        );
      }
    }
    return out;
  }

  // Reverse relation index: targetId -> owners that point at it. Scanning all
  // notes for every relationsOf call made "Хронология" and "Топ бойцов" O(n²);
  // this is built once per data change and reused.
  final Map<String, List<Node>> _inbound = {};
  int _inboundVersion = -1;

  Map<String, List<Node>> _inboundIndex() {
    if (_inboundVersion == _version) return _inbound;
    _inbound.clear();
    for (final o in _nodes.values) {
      for (final t in _gistOf(o).related) {
        (_inbound[t] ??= []).add(o);
      }
    }
    // One owner can point at the same target twice; keep it once here and let
    // the per-relation loop above emit each relation.
    for (final e in _inbound.entries) {
      if (e.value.length > 1) {
        final seen = <String>{};
        e.value.retainWhere((o) => seen.add(o.id));
      }
    }
    _inboundVersion = _version;
    return _inbound;
  }

  /// Is there already this relation between [a] and [b], in either
  /// direction ("A родитель B" = "B ребёнок A")?
  bool hasRelation(Node a, String type, Node b) {
    final inv = relType(type).inverseId;
    return a.relations.any((r) => r.targetId == b.id && r.type == type) ||
        b.relations.any((r) => r.targetId == a.id && r.type == inv);
  }

  Future<Relation?> addRelation(
    Node owner,
    String type,
    Node target, {
    String note = '',
    String label = '',
    String inverseLabel = '',
  }) async {
    if (owner.id == target.id) {
      throw const VaultException('Нельзя связать заметку саму с собой');
    }
    if (type != 'custom' && hasRelation(owner, type, target)) return null;
    final r = Relation(
      type: type,
      targetId: target.id,
      note: note.trim(),
      label: label.trim(),
      inverseLabel: inverseLabel.trim(),
    );
    owner.relations = [...owner.relations, r];
    await save(owner, touch: false);
    return r;
  }

  Future<void> removeRelation(String ownerId, String relationId) async {
    final o = get(ownerId);
    if (o == null) return;
    o.relations = o.relations.where((r) => r.id != relationId).toList();
    await save(o, touch: false);
  }

  Future<void> setRelationNote(
    String ownerId,
    String relationId,
    String note,
  ) async {
    final o = get(ownerId);
    if (o == null) return;
    final rels = o.relations;
    for (final r in rels) {
      if (r.id == relationId) r.note = note.trim();
    }
    o.relations = rels;
    await save(o, touch: false);
  }

  /// Changes the stored relation [relationId] of [ownerId] with [f].
  Future<void> updateRelation(
    String ownerId,
    String relationId,
    void Function(Relation r) f,
  ) async {
    final o = get(ownerId);
    if (o == null) return;
    final rels = o.relations;
    for (final r in rels) {
      if (r.id == relationId) f(r);
    }
    o.relations = rels;
    await save(o, touch: false);
  }

  /// Members of an organisation / clan, whichever side the link was added on.
  List<Node> membersOf(Node group) {
    final ids = <String>{};
    for (final v in relationsOf(group)) {
      if (v.kind.id == 'hasMember' || v.kind.id == 'leader') {
        ids.add(v.other.id);
      }
    }
    final l = ids.map(get).whereType<Node>().toList();
    sortNodes(l, const SortSpec(SortMode.rating), settings);
    return l;
  }

  /// Organisations, clans… whose "Откуда" is the title [id].
  List<Node> groupsOf(String id) {
    final l = _reachable()
        .where((n) => n.data['template'] == 'group' && n.data['sourceId'] == id)
        .toList();
    sortNodes(l, SortSpec.defaultSpec);
    return l;
  }

  /// Characters whose "Откуда" points to the title [id].
  List<Node> charactersOf(String id) {
    final l = _reachable()
        .where(
          (n) => n.data['template'] == 'character' && n.data['sourceId'] == id,
        )
        .toList();
    sortNodes(l, const SortSpec(SortMode.rating), settings);
    return l;
  }

  /// Characters of a title as a work: its own, those of the same title
  /// saved twice (same name or Shikimori id) and of titles in the same
  /// "Группа / франшиза" or the same universe folder. Main heroes first,
  /// then by rating.
  List<Node> workCharacters(Node title) {
    final same = {
      title.id,
      for (final t in relatedTitles(title)) t.id,
      for (final t in universeTitlesOf(title)) t.id,
    };
    final l = _reachable()
        .where(
          (n) =>
              n.data['template'] == 'character' &&
              same.contains(n.data['sourceId']),
        )
        .toList();
    sortNodes(l, const SortSpec(SortMode.rating), settings);
    int rank(Node n) => n.str('role') == 'Главный герой' ? 0 : 1;
    final order = {for (final (i, n) in l.indexed) n.id: i};
    l.sort(
      (a, b) =>
          rank(a) != rank(b) ? rank(a) - rank(b) : order[a.id]! - order[b.id]!,
    );
    return l;
  }

  /// The universe folder (Наруто, Госпожа Кагуя…) [n] is in, if any.
  Node? universeOf(Node n) {
    var p = get(n.parentId ?? '');
    for (var i = 0; p != null && i < 50; i++) {
      if (p.isFolder && p.data['universe'] == true) return p;
      p = get(p.parentId ?? '');
    }
    return null;
  }

  /// Titles in the same universe folder as [title] (not itself).
  List<Node> universeTitlesOf(Node title) {
    final u = universeOf(title);
    if (u == null) return const [];
    return [
      for (final t in notesUnder(u.id))
        if (t.id != title.id && t.data['template'] == 'title') t,
    ];
  }

  /// Other titles that are the same work or of the same franchise group
  /// (also the group of a copy of this title).
  List<Node> relatedTitles(Node title) {
    final twins = _sameNamed(title);
    final groups = {
      for (final t in [title, ...twins])
        if (t.str('franchise').trim().isNotEmpty)
          t.str('franchise').trim().toLowerCase(),
    };
    final ids = {for (final t in twins) t.id};
    return [
      for (final t in _reachable())
        if (t.id != title.id &&
            t.data['template'] == 'title' &&
            (ids.contains(t.id) ||
                groups.contains(t.str('franchise').trim().toLowerCase())))
          t,
    ];
  }

  /// The same title saved twice: same name or Shikimori id. A manga is not
  /// the anime made of it, nor the novel: each has a note of its own.
  /// [kind]: what [title] is about to become, when it is not said in it yet.
  List<Node> sameTitles(
    Node title, {
    List<String> names = const [],
    String? kind,
  }) {
    final own = mediumOf(kind ?? title.str('kind'));
    return [
      for (final t in _sameNamed(title, names: names))
        if (own == null || (mediumOf(t.str('kind')) ?? own) == own) t,
    ];
  }

  /// The same work made otherwise: the anime of this manga.
  List<Node> otherMakes(
    Node title, {
    List<String> names = const [],
    String? kind,
  }) {
    final same = {
      for (final t in sameTitles(title, names: names, kind: kind)) t.id,
    };
    return [
      for (final t in _sameNamed(title, names: names))
        if (!same.contains(t.id)) t,
    ];
  }

  /// Of the same name whatever they are: an anime, its manga, its novel.
  List<Node> _sameNamed(Node title, {List<String> names = const []}) {
    final want = {
      for (final x in [title.title, ...names])
        if (normTitle(x).isNotEmpty) normTitle(x),
    };
    final shiki = title.data['shiki'];
    return [
      for (final t in _reachable())
        if (t.id != title.id &&
            t.data['template'] == 'title' &&
            (want.contains(normTitle(t.title)) ||
                (shiki != null && t.data['shiki'] == shiki)))
          t,
    ];
  }

  List<Node> trashed() {
    // A note inside a locked folder stays hidden in the trash too, until
    // that folder is unlocked this session.
    final l =
        _nodes.values.where((n) => n.isTrashed && !isBehindLock(n)).toList()
          ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
    return l;
  }

  /// Notes with a reminder, with the next time it fires, soonest first.
  List<(Node, DateTime)> upcomingReminders({DateTime? from, int? days}) {
    final now = from ?? clock();
    final until = days == null ? null : now.add(Duration(days: days));
    final out = <(Node, DateTime)>[];
    for (final n in _nodes.values) {
      final r = n.reminder;
      if (r == null || isHidden(n)) continue;
      final next = r.nextAfter(now);
      if (next == null || (until != null && next.isAfter(until))) continue;
      out.add((n, next));
    }
    out.sort((a, b) => a.$2.compareTo(b.$2));
    return out;
  }

  /// Reminders and birthdays between [from] and [to] (for the calendar).
  List<CalendarEvent> events(DateTime from, DateTime to) {
    final out = <CalendarEvent>[];
    for (final n in _reachable()) {
      final r = n.reminder;
      if (r != null) {
        for (final d in r.occurrences(from, to)) {
          out.add(CalendarEvent(n, d, CalendarEventKind.reminder));
        }
      }
      for (final d in deadlinesOf(n)) {
        if (!d.day.isBefore(DateUtils.dateOnly(from)) && d.day.isBefore(to)) {
          out.add(
            CalendarEvent(n, d.day, CalendarEventKind.deadline, d.field.label),
          );
        }
      }
      final md = characterBirthday(n);
      if (md != null) {
        for (var y = from.year; y <= to.year; y++) {
          final d = DateTime(y, md.$1, md.$2);
          // 29 Feb rolls over in other years: skip those.
          if (d.month != md.$1) continue;
          if (!d.isBefore(DateUtils.dateOnly(from)) && d.isBefore(to)) {
            out.add(CalendarEvent(n, d, CalendarEventKind.birthday));
          }
        }
      }
      if (n.type == NodeType.person) {
        final b = DateTime.tryParse(n.str('birthday'));
        if (b != null) {
          for (var y = from.year; y <= to.year; y++) {
            final d = DateTime(y, b.month, b.day);
            if (!d.isBefore(DateUtils.dateOnly(from)) && d.isBefore(to)) {
              out.add(CalendarEvent(n, d, CalendarEventKind.birthday));
            }
          }
        }
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  /// People (and, with [characters], characters) with a birthday in the
  /// next [days] days, soonest first.
  List<(Node, DateTime)> upcomingBirthdays({
    int days = 30,
    bool characters = false,
  }) {
    final today = DateUtils.dateOnly(clock());
    final out = <(Node, DateTime)>[];
    void add(Node n, int month, int day) {
      var next = DateTime(today.year, month, day);
      if (next.isBefore(today)) next = DateTime(today.year + 1, month, day);
      if (next.difference(today).inDays <= days) out.add((n, next));
    }

    for (final n in byType(NodeType.person)) {
      final b = DateTime.tryParse(n.str('birthday'));
      if (b != null) add(n, b.month, b.day);
    }
    if (characters) {
      for (final n in _reachable()) {
        final md = characterBirthday(n);
        if (md != null) add(n, md.$1, md.$2);
      }
    }
    out.sort((a, b) => a.$2.compareTo(b.$2));
    return out;
  }

  // --------------------------------------------------------------- write

  void _checkParent(String? parentId) {
    if (parentId == null) return;
    final p = get(parentId);
    if (p == null || !p.isFolder) {
      throw const VaultException('Папка не найдена');
    }
  }

  Future<Node> createFolder(
    String? parentId,
    String title, {
    int? color,
    String? emblem,
    String? password,
  }) async {
    _checkParent(parentId);
    final now = clock();
    final n = Node(
      id: newId(),
      type: NodeType.folder,
      parentId: parentId,
      title: title.trim(),
      createdAt: now,
      data: {'color': ?color, 'emblem': ?emblem},
    );
    if (password != null && password.isNotEmpty) {
      n.data['lock'] = await PasswordHash.create(password);
      unlockedFolders.add(n.id); // the creator obviously knows it
    }
    _nodes[n.id] = n;
    notifyListeners();
    await _persist(n);
    return n;
  }

  Future<Node> createNode(
    NodeType type,
    String? parentId, {
    String title = '',
    String? template,
  }) async {
    if (type == NodeType.folder) return createFolder(parentId, title);
    _checkParent(parentId);
    final n = Node(
      id: newId(),
      type: type,
      parentId: parentId,
      title: title,
      createdAt: clock(),
      data: {'template': ?template},
    );
    final defaults = templateById(template)?.defaultSections ?? const [];
    if (defaults.isNotEmpty) {
      n.sections = [for (final t in defaults) Section(title: t)];
    }
    applyRules(this, n);
    _nodes[n.id] = n;
    notifyListeners();
    await _persist(n);
    return n;
  }

  /// Persists edits made to [n]; bumps "edited" time unless [touch] is false.
  Future<void> save(Node n, {bool touch = true}) async {
    if (!_disposed && _guests.containsKey(n.id)) {
      notifyListeners();
      return _noteGuests();
    }
    if (_disposed || !_nodes.containsKey(n.id)) {
      return; // locked / purged meanwhile
    }
    if (touch) n.updatedAt = clock();
    _notifyOf(n);
    await _persist(n);
  }

  /// What was done and what was opened last.
  DayLog log = DayLog();
  Future<void> saveLog() async {
    if (_disposed) return;
    final json = log.toJson();
    await _write(() => store.writeLog(cipher, json));
  }

  /// What was translated last, the newest first.
  Future<List<Translated>> readTranslated() async => [
    for (final x in await store.readTranslated(cipher)) ?Translated.fromJson(x),
  ];
  Future<void> saveTranslated(List<Translated> l) async {
    if (_disposed) return;
    final json = [for (final x in l) x.toJson()];
    await _write(() => store.writeTranslated(cipher, json));
  }

  /// Which sites the app asked and when (see NetGate).
  Future<List<NetRow>> readNet() async => [
    for (final x in await store.readNet(cipher)) ?NetRow.of(x),
  ];
  Future<void> saveNet(List<NetRow> l) async {
    if (_disposed) return;
    final json = [for (final x in l) x.toJson()];
    await _write(() => store.writeNet(cipher, json));
  }

  Future<void> rename(String id, String title) async {
    final n = get(id);
    if (n == null) return;
    final saved = remember([id]);
    final was = n.displayTitle;
    n.title = title.trim();
    await save(n);
    logChange(this, 'Название: «$was» → «${n.displayTitle}»', saved);
  }

  Future<void> toggleStar(String id) async {
    final n = get(id);
    if (n == null) return;
    n.starred = !n.starred;
    await save(n, touch: false);
  }

  Future<void> togglePin(String id) async {
    final n = get(id);
    if (n == null) return;
    n.pinned = !n.pinned;
    await save(n, touch: false);
  }

  bool canMove(String id, String? target) {
    if (target == null) return true;
    final t = get(target);
    if (t == null || !t.isFolder) return false;
    return !isDescendantOrSelf(target, id);
  }

  Future<void> move(Iterable<String> ids, String? target) async {
    _checkParent(target);
    for (final id in ids) {
      if (!canMove(id, target)) {
        throw const VaultException(
          'Нельзя переместить папку внутрь самой себя',
        );
      }
    }
    for (final id in ids) {
      final n = get(id);
      if (n == null || n.parentId == target) continue;
      n.parentId = target;
      await save(n, touch: false);
    }
  }

  /// How [ids] are now, to put back with [putBack] ("Отменить").
  Map<String, Map<String, dynamic>> remember(Iterable<String> ids) => {
    for (final id in ids)
      if (get(id) case final n?) id: jsonClone(n.toJson()),
  };

  /// Undoes a mass change: place, title, marks, fields and relations.
  Future<void> putBack(Map<String, Map<String, dynamic>> saved) async {
    for (final e in saved.entries) {
      final n = get(e.key);
      if (n == null) continue;
      final old = Node.fromJson(e.value);
      final parent = old.parentId;
      n.parentId = parent == null || get(parent) != null ? parent : null;
      n.title = old.title;
      n.tags = old.tags;
      n.data = old.data;
      n.starred = old.starred;
      n.pinned = old.pinned;
      await save(n, touch: false);
    }
  }

  /// Deep copy, attachments included. Returns the copy.
  Future<Node> duplicate(
    String id, {
    String? target,
    bool rename = true,
  }) async {
    final src = get(id);
    if (src == null) throw const VaultException('Не найдено');
    final copy = src.clone(id: newId(), parentId: target ?? src.parentId);
    if (rename && copy.title.isNotEmpty) copy.title = '${copy.title} (копия)';
    copy.starred = false;
    copy.pinned = false;
    copy.updatedAt = clock();
    // Its own note from here on: a newer pack updates the original.
    for (final k in const ['lid', 'packAt', 'packBase']) {
      copy.data.remove(k);
    }
    // The copy shows the same files: they stand once on the phone.
    copy.attachments = [...copy.attachments];
    _nodes[copy.id] = copy;
    await _persist(copy);
    if (media.ageNotes[id] case final age?) {
      media.ageNotes[copy.id] = age;
      await saveMedia();
    }
    // Those not shown now too: a copy is whole.
    final inside = [
      for (final n in _nodes.values)
        if (n.parentId == id && !n.isTrashed && n.id != copy.id) n,
    ];
    for (final child in inside) {
      await duplicate(child.id, target: copy.id, rename: false);
    }
    notifyListeners();
    return copy;
  }

  Future<void> trash(String id) async {
    final n = get(id);
    if (n == null || n.isTrashed) return;
    n.deletedAt = clock();
    await save(n, touch: false);
  }

  Future<void> restore(String id) async {
    final n = get(id);
    if (n == null) return;
    n.deletedAt = null;
    final parent = get(n.parentId);
    if (parent == null || isHidden(parent)) n.parentId = null;
    await save(n, touch: false);
  }

  /// Deletes forever, with everything inside and all attachment files.
  Future<void> purge(String id) async {
    if (_disposed) return;
    final n = get(id);
    if (n == null) return;
    final doomed = <Node>[];
    void collect(Node x) {
      doomed.add(x);
      for (final c in _nodes.values.where((c) => c.parentId == x.id).toList()) {
        collect(c);
      }
    }

    collect(n);
    final ids = {for (final d in doomed) d.id};
    final orphans = media.trash.where((t) => ids.contains(t.nodeId)).toList();
    if (orphans.isNotEmpty) await purgeMedia(orphans);
    for (final d in doomed) {
      _nodes.remove(d.id);
      _waiting.remove(d.id);
      unlockedFolders.remove(d.id);
    }
    notifyListeners();
    final used = usedFiles();
    await _deleteFiles(
      {
        for (final d in doomed)
          for (final a in d.attachments)
            if (a.hasBlob) ...[a.id, ?a.orig],
      }.difference(used),
    );
    await _enqueue(() async {
      for (final d in doomed) {
        await store.deleteNode(d.id);
        await store.deleteHistory(d.id);
      }
    });
  }

  Future<void> emptyTrash() async {
    for (final n in trashed()) {
      await purge(n.id);
    }
  }

  /// These things of the trash go for good.
  Future<void> purgeTrashed(List<Trashed> list) async {
    for (final t in list) {
      if (t.node case final n?) await purge(n.id);
    }
    final files = [
      for (final t in list)
        if (t.media case final m? when media.trash.contains(m)) m,
    ];
    if (files.isNotEmpty) await purgeMedia(files);
  }

  /// What lay there longer than its rule, or the common term, allows.
  Future<void> purgeExpiredTrash() async {
    await purgeTrashed(expired(this));
  }

  // --------------------------------------------------------- folder lock

  Future<void> setFolderPassword(String id, String? password) async {
    final f = get(id);
    if (f == null || !f.isFolder) return;
    if (password == null || password.isEmpty) {
      f.data.remove('lock');
      unlockedFolders.remove(id);
    } else {
      f.data['lock'] = await PasswordHash.create(password);
      unlockedFolders.add(id);
    }
    await save(f, touch: false);
  }

  Future<bool> unlockFolder(String id, String password) async {
    final f = get(id);
    if (f == null || f.lock == null) return true;
    final ok = await PasswordHash.verify(password, f.lock!);
    if (ok) {
      unlockedFolders.add(id);
      notifyListeners();
    }
    return ok;
  }

  /// Unlock with the master password instead (it was proved at login).
  void unlockFolderTrusted(String id) {
    unlockedFolders.add(id);
    notifyListeners();
  }

  /// Re-locks one folder (and any locked folders inside it): used when
  /// leaving its screen, if "закрывать при выходе" is on.
  void relockFolder(String id) {
    var any = unlockedFolders.remove(id);
    for (final n in _nodes.values) {
      if (n.isFolder &&
          n.isLocked &&
          unlockedFolders.contains(n.id) &&
          path(n.parentId).any((a) => a.id == id)) {
        if (unlockedFolders.remove(n.id)) any = true;
      }
    }
    if (any) notifyListeners();
  }

  void relockFolders() {
    unlockedFolders.clear();
    unlockedAlbums.clear();
    notifyListeners();
  }

  // ------------------------------------------------------------- history

  /// Versions kept per note unless the settings say otherwise.
  static const historyLimit = 30;

  /// Work that writes here and has to stop before it is locked.
  final beforeClose = <Future<void> Function()>{};

  /// [stop] is called when the notebook is being locked.
  void stopAtLock(void Function() stop) => beforeClose.add(() async => stop());

  /// Bytes [n] takes on the phone: the note itself, its files, its history.
  Future<({int note, int files, int history})> storageOf(Node n) async =>
      (await storagesOf([n])).single;

  /// The same for many at once, in their order.
  Future<List<({int note, int files, int history})>> storagesOf(
    List<Node> nodes,
  ) async {
    await flush();
    final paths = <String>[];
    for (final n in nodes) {
      paths
        ..add(store.nodeFile(n.id).path)
        ..add(store.historyFile(n.id).path);
      for (final a in n.attachments) {
        if (!a.hasBlob) continue;
        paths.add(store.attachmentFile(a.id).path);
        // An edited one keeps the file as it was beside it.
        if (a.orig case final o?) paths.add(store.attachmentFile(o).path);
      }
    }
    final sizes = await _enqueue(() => VaultStore.sizesAt(paths));
    var at = 0;
    return [
      for (final n in nodes)
        () {
          final note = sizes[at++], history = sizes[at++];
          var files = 0;
          for (final a in n.attachments) {
            if (!a.hasBlob) continue;
            files += sizes[at++];
            if (a.orig != null) files += sizes[at++];
          }
          return (note: note, files: files, history: history);
        }(),
    ];
  }

  /// Earlier versions of notes not edited for [age] go (the notes stay).
  /// With [count] they are only counted. (notes, bytes)
  Future<(int, int)> dropOldHistory(Duration age, {bool count = false}) async {
    await flush();
    final before = clock().subtract(age);
    var notes = 0, bytes = 0;
    for (final n in [..._nodes.values]) {
      if (n.updatedAt.isAfter(before)) continue;
      await _enqueue(() async {
        final f = store.historyFile(n.id);
        if (!await f.exists()) return;
        notes++;
        bytes += await f.length();
        if (!count) await store.deleteHistory(n.id);
      });
    }
    return (notes, bytes);
  }

  /// Earlier versions of [id], newest first.
  Future<List<NoteVersion>> versions(String id) async {
    await flush();
    final raw = await _enqueue(() => store.readHistory(cipher, id));
    // Stored oldest first.
    return raw.reversed.map(NoteVersion.fromJson).toList();
  }

  /// [n] as it was before it was last worked on, when that was a day ago or
  /// more and was not shown yet. Null — nothing to tell.
  Future<NoteVersion?> unseenChange(Node n) async {
    if (!settings.showChanges || !settings.history) return null;
    // Whole books are not compared word by word.
    if (VaultStore.isLong(n)) return null;
    if (clock().difference(n.updatedAt) < const Duration(days: 1)) return null;
    final (raw, seen) = await _enqueue(
      () async => (
        await store.readHistory(cipher, n.id),
        await store.readSeen(cipher, n.id),
      ),
    );
    if (raw.isEmpty || seen == n.updatedAt.millisecondsSinceEpoch) return null;
    // Versions a few hours apart are one sitting.
    final list = raw.map(NoteVersion.fromJson).toList();
    var i = list.length - 1;
    while (i > 0 &&
        list[i].at.difference(list[i - 1].at) < const Duration(hours: 6)) {
      i--;
    }
    return list[i];
  }

  Future<void> changeSeen(Node n) => _enqueue(() async {
    final raw = await store.readHistory(cipher, n.id);
    if (raw.isEmpty) return;
    await store.writeHistory(
      cipher,
      n.id,
      raw,
      seen: n.updatedAt.millisecondsSinceEpoch,
    );
  });

  /// Stores [before] (the note as it was) as a version, unless the newest
  /// version is the same or younger than [minGap].
  Future<void> snapshot(
    Node before, {
    Duration minGap = const Duration(minutes: 10),
  }) async {
    final v = NoteVersion.of(before, clock()).toJson();
    await _write(
      () => store.addVersion(
        cipher,
        before.id,
        v,
        minGap: minGap,
        keep: settings.historyKeep,
      ),
    );
  }

  /// Puts an old version back. The current state becomes a version itself,
  /// so restoring can be undone the same way.
  Future<void> restoreVersion(Node n, NoteVersion v) async {
    await snapshot(n.clone(), minGap: Duration.zero);
    n.title = v.title;
    n.tags = List.of(v.tags);
    final pack = {
      // What lies on the phone and what was read is as it is now, whatever
      // the words were.
      for (final k in const [
        'packAt',
        'packBase',
        'chapters',
        'mangaAt',
        'phone',
      ])
        k: ?n.data[k],
    };
    n.data = jsonClone(v.data)
      ..remove('chapters')
      ..remove('mangaAt')
      ..addAll(pack);
    // Files deleted since then are gone for good: drop references to them.
    final ids = n.attachments.map((a) => a.id).toSet();
    if (n.data['photoId'] is String && !ids.contains(n.data['photoId'])) {
      n.data.remove('photoId');
    }
    if (n.data['gallery'] != null) n.gallery = n.gallery;
    final secs = n.sections;
    for (final s in secs) {
      s.images = s.images.where(ids.contains).toList();
      s.dropMedia((id) => !ids.contains(id));
    }
    n.sections = secs;
    await save(n);
  }

  // --------------------------------------------------------- attachments

  Future<Attachment> addFileAttachment(
    Node n,
    File source, {
    required AttachmentKind kind,
    String? name,
    DateTime? madeAt,
  }) async {
    final id = newId();
    final made = madeAt ?? await madeAtOf(source, name);
    final size = await _enqueue(
      () => store.importAttachment(cipher, source, id),
    );
    final a = Attachment(
      id: id,
      kind: kind,
      name: name ?? source.uri.pathSegments.last,
      size: size,
      createdAt: clock(),
      madeAt: made,
    );
    n.attachments.add(a);
    await save(n);
    return a;
  }

  /// Encrypts [source] as a new file of the vault, that no note has yet. Not
  /// one after another with the saving of notes: a long video would hold
  /// them up. [onPart]: see [Cipher.encryptFile].
  Future<({String id, int size})> importFile(
    File source, {
    bool Function(int done, int all)? onPart,
  }) async {
    _mustBeOpen();
    final id = newId();
    final size = await store.importAttachment(
      cipher,
      source,
      id,
      onPart: onPart,
    );
    return (id: id, size: size);
  }

  /// Puts files made by [importFile], or ones of other notes, into [n];
  /// photos also into its gallery when it has one ([gallery]).
  Future<void> attachAll(
    Node n,
    List<Attachment> list, {
    bool gallery = false,
  }) async {
    final have = {for (final a in n.attachments) a.id};
    final fresh = [
      for (final a in list)
        if (have.add(a.id)) a,
    ];
    if (fresh.isEmpty) return;
    n.attachments.addAll(fresh);
    if (gallery) {
      final g = n.gallery;
      n.gallery = [
        ...g,
        for (final a in fresh)
          if (a.kind == AttachmentKind.image) a.id,
      ];
    }
    await save(n);
  }

  /// A file with the same content as [f]: in [first], else in a note that
  /// can be seen. Only files of the same size are looked into.
  Future<(Node, Attachment)?> sameFile(File f, Node first) async {
    final size = await f.length();
    final seen = <String>{};
    for (final n in [first, ..._nodes.values]) {
      if (n.id != first.id && (n.isTrashed || isHidden(n) || isBehindLock(n))) {
        continue;
      }
      for (final a in n.attachments) {
        if (a.size != size || !a.hasBlob || !seen.add(a.id)) continue;
        if (await sameContent(f, a.id)) return (n, a);
      }
    }
    return null;
  }

  Future<bool> sameContent(File f, String id) async {
    final enc = store.attachmentFile(id);
    if (!await enc.exists()) return false;
    try {
      return await cipher.sameAs(f, enc);
    } catch (_) {
      return false;
    }
  }

  /// The words under a file, the same in every note it stands in.
  Future<void> setCaption(String id, String text) async {
    for (final n in notesWith(id)) {
      for (final a in n.attachments) {
        if (a.id == id) a.caption = text.trim();
      }
      await save(n);
    }
  }

  /// Takes [ids] out of [from] into [to]: files, words and albums go along.
  Future<void> moveAttachments(Node from, Node to, Set<String> ids) async {
    if (from.id == to.id) return;
    final list = [
      for (final a in from.attachments)
        if (ids.contains(a.id)) a,
    ];
    for (final a in list) {
      await shareAttachmentTo(to, a);
      for (final al in media.albums) {
        al.items = [
          for (final r in al.items)
            r.att == a.id && r.node == from.id ? MediaRef(to.id, a.id) : r,
        ];
      }
      await removeAttachment(from, a.id, keepFile: true);
    }
    await saveMedia();
  }

  /// The attachments [ids] of [n] in this order, in the places they had; the
  /// photos among them so in the gallery too.
  Future<void> orderAttachments(Node n, List<String> ids) async {
    final by = {for (final a in n.attachments) a.id: a};
    final all = [
      for (final id in ids)
        if (by.containsKey(id)) id,
    ];
    final set = all.toSet();
    var i = 0;
    n.attachments = [
      for (final a in n.attachments) set.contains(a.id) ? by[all[i++]]! : a,
    ];
    final g = n.gallery;
    final mine = g.toSet();
    final inG = [
      for (final id in all)
        if (mine.contains(id)) id,
    ];
    if (inG.length > 1) {
      final inSet = inG.toSet();
      var k = 0;
      n.gallery = [for (final id in g) inSet.contains(id) ? inG[k++] : id];
    }
    await save(n);
  }

  /// Puts a new file in place of an attachment's (a smaller copy of a
  /// photo). The id stays, so galleries and links keep pointing at it; the
  /// old file is replaced only once the new one is written and reads back
  /// the same. False: it did not, the old one stays.
  Future<bool> replaceAttachmentFile(
    Node n,
    String id,
    File source, {
    String? name,
  }) async {
    final i = n.attachments.indexWhere((a) => a.id == id);
    if (i < 0) return false;
    final old = n.attachments[i];
    final tmp = '${id}_new';
    final size = await _enqueue(() async {
      try {
        final s = await store.importAttachment(cipher, source, tmp);
        if (!await sameContent(source, tmp)) {
          await store.deleteAttachment(tmp);
          return null;
        }
        await store.attachmentFile(tmp).rename(store.attachmentFile(id).path);
        return s;
      } catch (_) {
        // No room: half a file is of no use.
        final half = store.attachmentFile(tmp);
        if (await half.exists()) await half.delete();
        rethrow;
      }
    });
    if (size == null) return false;
    _touchFile(id);
    final now = Attachment(
      id: id,
      kind: old.kind,
      name: name ?? old.name,
      size: size,
      createdAt: old.createdAt,
      madeAt: old.madeAt,
      caption: old.caption,
      tags: [...old.tags],
      orig: old.orig,
      origName: old.origName,
      origSize: old.origSize,
      was: old.was ?? old.sha,
      still: old.still,
    );
    for (final x in notesWith(id)) {
      final k = x.attachments.indexWhere((a) => a.id == id);
      x.attachments[k] = now;
      await save(x, touch: false);
    }
    return true;
  }

  /// Every note the attachment stands in, the trash included.
  List<Node> notesWith(String attachmentId) => [
    for (final n in _nodes.values)
      if (n.attachments.any((a) => a.id == attachmentId)) n,
  ];

  /// Files some note or the media trash still needs.
  Set<String> usedFiles() => {
    for (final n in [..._nodes.values, ..._guests.values])
      for (final a in n.attachments) ...[a.id, ?a.orig],
    for (final t in media.trash) ...[t.attachment.id, ?t.attachment.orig],
  };

  /// Raised when the content of file [changedFile] is another one now, so
  /// what shows it reads it again.
  final fileChanged = ValueNotifier(0);
  String? changedFile;
  void _touchFile(String id) {
    _images.remove(id);
    _smalls.remove(id);
    // Pieces of the old content must not mix with the new.
    SealedSource.forget();
    media.hashes.remove(id);
    changedFile = id;
    fileChanged.value++;
  }

  /// Saves an edited file as a new one next to [a] in [n].
  Future<Attachment> addEdited(
    Node n,
    Attachment a,
    File f,
    String name, {
    AttachmentKind? kind,
  }) async {
    final g = n.gallery;
    final now = await addFileAttachment(
      n,
      f,
      kind: kind ?? a.kind,
      name: name,
      madeAt: a.madeAt,
    );
    final i = g.indexOf(a.id);
    if (now.kind == AttachmentKind.image && i >= 0) {
      n.gallery = g..insert(i + 1, now.id);
      await save(n);
    }
    return now;
  }

  /// Puts the edited file [f] in place of [a]: in every note, or only in
  /// [n]. The file as it was stays beside it for [revertEdited], or goes to
  /// the media trash when not [keep].
  Future<Attachment> replaceEdited(
    Node n,
    Attachment a,
    File f, {
    required String name,
    bool everywhere = true,
    bool keep = true,
  }) async {
    await flush();
    _mustBeOpen();
    final others = [
      for (final x in notesWith(a.id))
        if (x.id != n.id) x,
    ];
    final alone = everywhere || others.isEmpty;
    final id = alone ? a.id : newId();
    // The untouched file: kept from an earlier edit, or the one there now.
    var orig = a.orig;
    final tmp = '${id}_new';
    final size = await _enqueue(() async {
      final s = await store.importAttachment(cipher, f, tmp);
      if (alone && orig == null) {
        orig = newId();
        await store
            .attachmentFile(a.id)
            .rename(store.attachmentFile(orig!).path);
      }
      await store.attachmentFile(tmp).rename(store.attachmentFile(id).path);
      return s;
    });
    orig ??= a.id;
    final old = Attachment(
      id: orig!,
      kind: a.kind,
      name: a.origName ?? a.name,
      size: a.origSize ?? a.size,
      sha: a.was ?? a.sha,
      createdAt: a.createdAt,
      madeAt: a.madeAt,
      caption: a.caption,
      tags: [...a.tags],
    );
    final now = Attachment(
      id: id,
      kind: a.kind,
      name: name,
      size: size,
      orig: keep ? orig : null,
      origName: keep ? old.name : null,
      origSize: keep ? old.size : null,
      was: old.sha,
      createdAt: a.createdAt,
      madeAt: a.madeAt,
      caption: a.caption,
      tags: [...a.tags],
    );
    if (!keep && alone) {
      media.trash.insert(
        0,
        TrashedMedia(
          attachment: old,
          nodeId: n.id,
          deletedAt: clock(),
          galleryIndex: n.gallery.indexOf(a.id),
        ),
      );
    }
    _newLook(a.id, id);
    for (final x in [n, if (everywhere) ...others]) {
      await _putInstead(x, a.id, now);
    }
    if (!alone) {
      for (final al in media.albums) {
        al.items = [
          for (final r in al.items)
            r.node == n.id && r.att == a.id ? MediaRef(n.id, id) : r,
        ];
      }
      if (media.favorites.contains(a.id)) media.favorites.add(id);
      media.copyWho(a.id, id);
      media.copyFrame(a.id, id);
    }
    _touchFile(id);
    await saveMedia();
    return now;
  }

  /// Files with another picture in them than the one that was looked at.
  final newLooks = <String>{};

  /// [to] shows [from] changed. The user's word stays, but what the app said
  /// was of the picture before: with the mosaic, say.
  void _newLook(String from, String to) {
    media.copyAge(from, to);
    if (from != to) return;
    if (media.ages[to]?.by != AgeBy.own) media.ages.remove(to);
    newLooks.add(to);
  }

  /// [now] stands where the file [id] stood in [n], everything that pointed
  /// at it included.
  Future<void> _putInstead(Node n, String id, Attachment now) async {
    final k = n.attachments.indexWhere((a) => a.id == id);
    if (k < 0) return;
    n.attachments[k] = now;
    if (id != now.id) {
      Object? swap(Object? x) => switch (x) {
        String s when s == id => now.id,
        List l => [for (final e in l) swap(e)],
        Map m => {for (final e in m.entries) '${e.key}': swap(e.value)},
        _ => x,
      };
      final data = (swap(n.data) as Map).cast<String, dynamic>();
      n.data
        ..clear()
        ..addAll(data);
    }
    await save(n, touch: false);
  }

  /// The file [lost] is the same as [best]: everywhere it stands, [best]
  /// stands instead. One that is only alike ([exact] false) goes to the
  /// trash of files, to be looked at again; the same one is just deleted.
  Future<void> putBestInstead(
    Attachment lost,
    (Node, Attachment) best, {
    required bool exact,
  }) async {
    final (home, keep) = best;
    if (lost.id == keep.id) return;
    final where = notesWith(lost.id);
    if (!exact && where.isNotEmpty) {
      media.trash.insert(
        0,
        TrashedMedia(
          attachment: lost,
          nodeId: where.first.id,
          deletedAt: clock(),
          galleryIndex: where.first.gallery.indexOf(lost.id),
        ),
      );
    }
    for (final n in where) {
      final had = n.attachments.any((a) => a.id == keep.id);
      final mine = n.attachments.firstWhere((a) => a.id == lost.id);
      // Its name and words are of this note, only the file is another.
      final now = Attachment(
        id: keep.id,
        kind: keep.kind,
        name: exact ? mine.name : keep.name,
        size: keep.size,
        sha: keep.sha,
        orig: keep.orig,
        origName: keep.origName,
        origSize: keep.origSize,
        was: keep.was,
        createdAt: mine.createdAt,
        madeAt: mine.madeAt ?? keep.madeAt,
        caption: mine.caption.isEmpty ? keep.caption : mine.caption,
        tags: {...mine.tags, ...keep.tags}.toList(),
      );
      await _putInstead(n, lost.id, now);
      if (had) {
        // It stood here twice.
        var seen = false;
        n.attachments.removeWhere((a) {
          if (a.id != keep.id) return false;
          if (seen) return true;
          seen = true;
          return false;
        });
        if (n.data['gallery'] != null) n.gallery = {...n.gallery}.toList();
        await save(n, touch: false);
      }
    }
    media.moveTo({lost.id: (home.id, keep.id)});
    media.hashes.remove(lost.id);
    await saveMedia();
    await _deleteFiles({lost.id, ?lost.orig}.difference(usedFiles()));
  }

  /// The untouched file back in place of the edited one, everywhere the
  /// edited one stands.
  Future<Attachment?> revertEdited(Attachment a) async {
    final orig = a.orig;
    if (orig == null) return null;
    await flush();
    _mustBeOpen();
    // Another note may show the untouched file itself: then it is shared,
    // not moved.
    final shared = notesWith(orig).isNotEmpty;
    if (!shared) {
      await _enqueue(
        () =>
            store.attachmentFile(orig).rename(store.attachmentFile(a.id).path),
      );
    }
    final now = Attachment(
      id: shared ? orig : a.id,
      kind: a.kind,
      name: a.origName ?? a.name,
      size: a.origSize ?? a.size,
      sha: a.was,
      createdAt: a.createdAt,
      madeAt: a.madeAt,
      caption: a.caption,
      tags: [...a.tags],
    );
    for (final x in notesWith(a.id)) {
      await _putInstead(x, a.id, now);
    }
    if (shared) {
      for (final al in media.albums) {
        al.items = [
          for (final r in al.items) r.att == a.id ? MediaRef(r.node, orig) : r,
        ];
      }
      if (media.favorites.remove(a.id)) media.favorites.add(orig);
      media.copyWho(a.id, orig);
      media.copyFrame(a.id, orig);
      if (!usedFiles().contains(a.id)) {
        await _enqueue(() => store.deleteAttachment(a.id));
      }
    }
    _newLook(a.id, now.id);
    await writeEdit(a.id, null);
    await dropEditPictures(a.id);
    _touchFile(a.id);
    await saveMedia();
    return now;
  }

  /// The untouched file beside the edited [a] goes for good.
  Future<void> dropOriginal(Attachment a) async {
    final orig = a.orig;
    if (orig == null) return;
    final now = Attachment(
      id: a.id,
      kind: a.kind,
      name: a.name,
      size: a.size,
      createdAt: a.createdAt,
      madeAt: a.madeAt,
      caption: a.caption,
      tags: [...a.tags],
      was: a.was,
      still: a.still,
    );
    for (final x in notesWith(a.id)) {
      await _putInstead(x, a.id, now);
    }
    await _deleteFiles({orig}.difference(usedFiles()));
  }

  static String _editId(String id, bool draft) =>
      '${draft ? 'draft' : 'edit'}_$id';

  /// What was changed in a file, so an edit can be gone on with: the last
  /// saved one, or an unfinished one ([draft]).
  Future<Map<String, dynamic>?> readEdit(String id, {bool draft = false}) =>
      _enqueue(() async {
        final f = store.attachmentFile(_editId(id, draft));
        try {
          if (!await f.exists()) return null;
          final s = await cipher.decryptString(await f.readAsBytes());
          return (jsonDecode(s) as Map).cast<String, dynamic>();
        } catch (_) {
          return null;
        }
      });

  Future<void> writeEdit(
    String id,
    Map<String, dynamic>? edit, {
    bool draft = false,
  }) => _enqueue(() async {
    if (edit == null) return store.deleteAttachment(_editId(id, draft));
    await store.filesDir.create(recursive: true);
    await writeAtomic(
      store.attachmentFile(_editId(id, draft)),
      await cipher.encryptString(jsonEncode(edit)),
    );
  });

  /// Pictures put into an edit of file [id] are named after it.
  String editPictureId(String id) => 'edit_${id}_${newId().substring(0, 8)}';

  /// Forgets the pictures of the edits of [id] that none of [keep] needs.
  Future<void> dropEditPictures(String id, {Set<String> keep = const {}}) =>
      _enqueue(() => _dropPictures(id, keep));

  Future<void> _dropPictures(String id, Set<String> keep) async {
    if (!await store.filesDir.exists()) return;
    await for (final f in store.filesDir.list()) {
      final name = f.uri.pathSegments.last;
      if (!name.startsWith('edit_${id}_') || f is! File) continue;
      if (!keep.contains(name.replaceFirst('.bin', ''))) await f.delete();
    }
  }

  /// Deletes a file no note shows.
  Future<void> dropFile(String id) =>
      _deleteFiles({id}.difference(usedFiles()));

  Future<void> _deleteFiles(Iterable<String> ids) => _enqueue(() async {
    // What a closed notebook knows of who uses them is out of date.
    if (_disposed) return;
    for (final id in ids) {
      if (await store.attachmentFile(_editId(id, true)).exists() ||
          await store.attachmentFile(_editId(id, false)).exists()) {
        await _dropPictures(id, const {});
      }
      await store.deleteAttachment(id);
      await store.deleteAttachment(_editId(id, true));
      await store.deleteAttachment(_editId(id, false));
    }
  });

  /// Puts a file of another note into [n] too: the same file, not a copy.
  /// False when it is there already.
  Future<bool> shareAttachmentTo(Node n, Attachment a) async {
    if (n.attachments.any((x) => x.id == a.id)) return false;
    // The note may show only its gallery: a photo goes there as well.
    final g = n.gallery;
    n.attachments.add(a);
    if (a.kind == AttachmentKind.image) n.gallery = [...g, a.id];
    await save(n);
    return true;
  }

  Future<Attachment> addLink(Node n, String url, {String? name}) async {
    var u = url.trim();
    if (!u.contains('://') &&
        !u.startsWith('geo:') &&
        !u.startsWith('tel:') &&
        !u.startsWith('mailto:')) {
      u = 'https://$u';
    }
    final a = Attachment(
      id: newId(),
      kind: AttachmentKind.link,
      name: (name == null || name.trim().isEmpty) ? u : name.trim(),
      url: u,
      createdAt: clock(),
    );
    n.attachments.add(a);
    await save(n);
    return a;
  }

  Future<Attachment> addNoteLink(Node n, Node target) async {
    final a = Attachment(
      id: newId(),
      kind: AttachmentKind.noteLink,
      name: target.displayTitle,
      targetId: target.id,
      createdAt: clock(),
    );
    n.attachments.add(a);
    await save(n);
    return a;
  }

  Future<void> removeAttachment(
    Node n,
    String attachmentId, {
    bool keepFile = false,
    bool touch = true,
  }) async {
    final a = _takeOut(n, attachmentId);
    if (a == null) return;
    await save(n, touch: touch);
    if (a.hasBlob && !keepFile) {
      await _deleteFiles({a.id, ?a.orig}.difference(usedFiles()));
    }
  }

  /// Takes the attachment out of [n] and all that shows it there; not
  /// written yet.
  Attachment? _takeOut(Node n, String attachmentId) {
    final idx = n.attachments.indexWhere((a) => a.id == attachmentId);
    if (idx < 0) return null;
    final g = n.gallery;
    final a = n.attachments.removeAt(idx);
    if (n.data['photoId'] == a.id) n.data.remove('photoId');
    if (g.contains(a.id) || n.data['gallery'] != null) {
      n.gallery = g..remove(a.id);
    }
    final secs = n.sections;
    if (secs.any((s) => s.images.contains(a.id) || s.mediaIds.contains(a.id))) {
      for (final s in secs) {
        s.images.remove(a.id);
        s.dropMedia((id) => id == a.id);
      }
      n.sections = secs;
    }
    _remapEpisodePhoto(n, a.id, null);
    return a;
  }

  // ------------------------------------------------- media library

  Future<void> saveMedia() async {
    notifyListeners();
    _rememberNames();
    final json = media.toJson();
    await _write(() => store.writeMedia(cipher, json));
  }

  static String _nameKey(Node n, Attachment a) => '${n.title}\u0001${a.name}';

  /// Notes that are here, not in the trash, with their files by id.
  Map<String, (Node, Attachment)> _liveFiles() => {
    for (final n in all)
      if (!isHidden(n))
        for (final a in n.attachments) a.id: (n, a),
  };

  void _rememberNames() {
    final want = media.referred;
    final live = _liveFiles();
    for (final id in want) {
      final f = live[id];
      if (f != null) media.names[id] = _nameKey(f.$1, f.$2);
    }
    media.names.removeWhere((id, _) => !want.contains(id));
  }

  /// Albums, hearts, marks and the rest whose files are gone (an old pack
  /// deleted) move to a file of the same name in a note of the same title
  /// (the pack put in again). Only an unmistakable match: one such file.
  Future<int> relinkMedia() async {
    final live = _liveFiles();
    // A file in the media trash is not lost: «Восстановить» brings it.
    final trashed = {for (final t in media.trash) t.attachment.id};
    final lost = [
      for (final id in media.referred)
        if (!live.containsKey(id) &&
            !trashed.contains(id) &&
            media.names.containsKey(id))
          id,
    ];
    if (lost.isEmpty) return 0;
    final byName = <String, List<(Node, Attachment)>>{};
    for (final f in live.values) {
      (byName[_nameKey(f.$1, f.$2)] ??= []).add(f);
    }
    final taken = media.referred;
    final to = <String, (String, String)>{};
    for (final id in lost) {
      final l = byName[media.names[id]!];
      if (l == null || l.length != 1 || taken.contains(l.single.$2.id)) {
        continue;
      }
      to[id] = (l.single.$1.id, l.single.$2.id);
    }
    media.moveTo(to);
    if (to.isNotEmpty) await saveMedia();
    return to.length;
  }

  /// The note and attachment an album points at, or null when either is
  /// gone, deleted or behind a folder password.
  (Node, Attachment)? resolveMedia(MediaRef r) {
    final n = get(r.node);
    if (n == null || isHidden(n) || isBehindLock(n)) return null;
    if (ages.files.contains(r.att)) return null;
    for (final a in n.attachments) {
      if (a.id == r.att) return (n, a);
    }
    // Taken out of that note, but another one shows the same file.
    for (final x in notesWith(r.att)) {
      if (isHidden(x) || isBehindLock(x)) continue;
      return (x, x.attachments.firstWhere((a) => a.id == r.att));
    }
    return null;
  }

  /// Deletes a photo, video or sound into the media trash: gone from the
  /// note, its file kept so «Восстановить» puts it back.
  Future<void> trashAttachment(
    Node n,
    String attachmentId, {
    bool touch = true,
  }) async {
    final a = n.attachments.where((a) => a.id == attachmentId).firstOrNull;
    if (a == null) return;
    if (!a.hasBlob) return removeAttachment(n, attachmentId);
    await trashAttachments([(n, a)], touch: touch);
  }

  /// Many at once, each note and the trash written one time.
  Future<void> trashAttachments(
    List<(Node, Attachment)> list, {
    bool touch = true,
  }) async {
    final notes = <Node>{};
    for (final (n, x) in list) {
      final at = n.gallery.indexOf(x.id);
      final a = _takeOut(n, x.id);
      if (a == null) continue;
      notes.add(n);
      if (!a.hasBlob) continue;
      media.trash.insert(
        0,
        TrashedMedia(
          attachment: a,
          nodeId: n.id,
          deletedAt: clock(),
          galleryIndex: at,
        ),
      );
    }
    if (notes.isEmpty) return;
    // The trash first: closed in between, nothing is lost sight of.
    await saveMedia();
    for (final n in notes) {
      await save(n, touch: touch);
    }
  }

  /// Back into its note (and its place in the gallery). When that note is
  /// gone or in the trash, into the note «Восстановленное», made once, so
  /// nothing deleted by mistake is lost. Returns the note it went to.
  Future<Node> restoreMedia(TrashedMedia t) async {
    final n = await _putBackMedia(t);
    await save(n);
    await saveMedia();
    return n;
  }

  /// Many at once, each note written one time; the last deleted first.
  Future<void> restoreAll(List<TrashedMedia> list) async {
    final notes = <Node>{};
    for (final t in list) {
      notes.add(await _putBackMedia(t));
    }
    for (final n in notes) {
      await save(n);
    }
    await saveMedia();
  }

  Future<Node> _putBackMedia(TrashedMedia t) async {
    var n = get(t.nodeId);
    var index = t.galleryIndex;
    if (n == null || n.isTrashed) {
      n =
          restoredNote ??
          await createNode(NodeType.note, null, title: restoredTitle);
      index = n.gallery.length;
      // Albums follow the file to its new note.
      for (final al in media.albums) {
        al.items = [
          for (final r in al.items)
            r.node == t.nodeId && r.att == t.attachment.id
                ? MediaRef(n.id, r.att)
                : r,
        ];
      }
    }
    media.trash.remove(t);
    if (n.attachments.any((a) => a.id == t.attachment.id)) {
      index = -1;
    } else {
      n.attachments.add(t.attachment);
    }
    if (index >= 0 && t.attachment.kind == AttachmentKind.image) {
      final g = n.gallery;
      g.insert(index.clamp(0, g.length), t.attachment.id);
      n.gallery = g;
    } else if (!n.titleParts.any((p) => p.poster == t.attachment.id)) {
      // A poster shown nowhere comes back as a plain photo of the note:
      // else it would be hidden there, and thrown away again.
      for (final k in const ['shikiImg', 'posterPics']) {
        switch (n.data[k]) {
          case final Map m:
            m.remove(t.attachment.id);
          case final List l:
            l.remove(t.attachment.id);
        }
      }
    }
    return n;
  }

  static const restoredTitle = 'Восстановленное';

  /// Where media of deleted notes is restored to.
  Node? get restoredNote => all
      .where(
        (x) =>
            !x.isTrashed &&
            x.parentId == null &&
            x.type == NodeType.note &&
            x.title == restoredTitle,
      )
      .firstOrNull;

  /// Deletes trashed media for good.
  Future<void> purgeMedia(List<TrashedMedia> list) async {
    media.trash.removeWhere(list.contains);
    // What another note shows, or was deleted from one more, stays.
    final ids = {
      for (final t in list) ...[t.attachment.id, ?t.attachment.orig],
    }..removeAll(usedFiles());
    media.favorites.removeAll(ids);
    media.hidden.removeAll(ids);
    media.forgetFrames(ids);
    for (final id in ids) {
      media.hashes.remove(id);
      media.resume.remove(id);
      media.marks.remove(id);
      media.who.remove(id);
      media.whoNot.remove(id);
      media.ages.remove(id);
    }
    for (final al in media.albums) {
      al.items.removeWhere((r) => ids.contains(r.att));
    }
    await saveMedia();
    await _deleteFiles(ids);
  }

  Future<void> toggleFavorite(String attachmentId) async {
    if (!media.favorites.remove(attachmentId)) {
      media.favorites.add(attachmentId);
    }
    await saveMedia();
  }

  Future<MediaAlbum> createAlbum(
    String name, {
    String kind = 'album',
    List<MediaRef> items = const [],
  }) async {
    final a = MediaAlbum(
      id: newId(),
      name: name,
      kind: kind,
      items: [...items],
      createdAt: clock(),
    );
    media.albums.add(a);
    await saveMedia();
    return a;
  }

  /// Adds what the album lacks, at its end; returns how many were new.
  Future<int> addToAlbum(MediaAlbum a, Iterable<MediaRef> refs) async {
    // The same file shown in two notes is one file.
    final have = media.filesOf(a);
    final add = refs.where((r) => have.add(r.att)).toList();
    final ids = {for (final r in add) r.att};
    if (a.gathers) {
      a.own.addAll(ids);
      a.out.removeAll(ids);
      a.items.removeWhere((r) => ids.contains(r.att));
    }
    a.items.addAll(add);
    await saveMedia();
    return add.length;
  }

  Future<void> deleteAlbum(MediaAlbum a) async {
    media.albums.remove(a);
    unlockedAlbums.remove(a.id);
    await saveMedia();
  }

  Future<void> setAlbumPassword(MediaAlbum a, String? password) async {
    if (password == null || password.isEmpty) {
      a.lock = null;
    } else {
      a.lock = await PasswordHash.create(password);
      unlockedAlbums.add(a.id);
    }
    await saveMedia();
  }

  Future<bool> unlockAlbum(MediaAlbum a, String password) async {
    if (a.lock == null) return true;
    final ok = await PasswordHash.verify(password, a.lock!);
    if (ok) {
      unlockedAlbums.add(a.id);
      notifyListeners();
    }
    return ok;
  }

  /// The owner showed a finger to the phone.
  void openAlbumByOwner(MediaAlbum a) {
    unlockedAlbums.add(a.id);
    notifyListeners();
  }

  bool albumOpen(MediaAlbum a) => !a.isLocked || unlockedAlbums.contains(a.id);

  /// Attachments inside hidden albums that are not open: kept out of the
  /// common gallery.
  Set<String> get closedMedia => {
    for (final a in media.albums)
      if (!albumOpen(a)) ...media.filesOf(a),
  };

  /// The same with what is left out for its age: not to be shown anywhere.
  Set<String> get hiddenMedia => {...closedMedia, ...ages.files};

  /// What stands in [a] and can be shown: in its order, then what it
  /// gathered itself, the oldest first.
  List<(Node, Attachment)> albumMedia(MediaAlbum a) {
    if (!a.gathers) return [for (final r in a.items) ?resolveMedia(r)];
    final left = media.filesOf(a);
    return [
      for (final r in a.items)
        if (left.remove(r.att)) ?resolveMedia(r),
      ...filesShown(left),
    ];
  }

  /// The files [ids] with a note each is seen in, the oldest first; what is
  /// deleted, in a closed album or behind a password is left out.
  List<(Node, Attachment)> filesShown(Set<String> ids) {
    final seen = {...hiddenMedia};
    return [
      if (ids.isNotEmpty)
        for (final n in all)
          if (!n.isFolder && !isHidden(n) && !isBehindLock(n))
            for (final a in n.attachments)
              if (ids.contains(a.id) && seen.add(a.id)) (n, a),
    ]..sort((x, y) => x.$2.createdAt.compareTo(y.$2.createdAt));
  }

  /// Takes [ids] out of the album; the notes keep them.
  Future<void> takeFromAlbum(MediaAlbum a, Set<String> ids) async {
    a.items.removeWhere((r) => ids.contains(r.att));
    if (a.gathers) {
      a.own.removeAll(ids);
      a.out.addAll(media.marked(a.who, all: a.whoAll).intersection(ids));
    }
    await saveMedia();
  }

  // ------------------------------------------------- who is on a photo

  /// The name of [id] (a note or a name of its own), or null when its note
  /// is behind a password or in the trash.
  String? whoName(String id) {
    final n = get(id);
    if (n == null) return media.whoNames[id];
    return isHidden(n) || isClosed(n) ? null : n.displayTitle;
  }

  /// Everyone marked on something that can be seen now, by name, with
  /// those photos and videos. Somebody marked only behind a password is not
  /// here.
  Map<String, List<(Node, Attachment)>> whoShown() {
    final out = <String, List<(Node, Attachment)>>{};
    for (final it in filesShown({...media.who.keys})) {
      for (final id in media.who[it.$2.id]!) {
        (out[id] ??= []).add(it);
      }
    }
    final by = {for (final id in out.keys) id: ?whoName(id)?.toLowerCase()};
    return {
      for (final id
          in by.keys.toList()..sort((a, b) => by[a]!.compareTo(by[b]!)))
        id: out[id]!,
    };
  }

  List<String> get everyoneMarked => whoShown().keys.toList();

  /// A name for the marks without a note of its own; the same name is the
  /// same one.
  String nameForMarks(String name) {
    final want = name.trim();
    for (final e in media.whoNames.entries) {
      if (get(e.key) == null && e.value.toLowerCase() == want.toLowerCase()) {
        return e.key;
      }
    }
    final id = newId();
    media.whoNames[id] = want;
    return id;
  }

  /// Marks [who] on the files, or takes the mark off.
  Future<void> markWho(
    Iterable<String> files,
    String who, {
    bool on = true,
  }) async {
    if (get(who) case final n?) media.whoNames[who] = n.displayTitle;
    for (final f in files) {
      if (on) {
        (media.who[f] ??= {}).add(who);
        media.whoNot[f]?.remove(who);
      } else {
        media.who[f]?.remove(who);
        if (media.who[f]?.isEmpty ?? false) media.who.remove(f);
      }
    }
    await saveMedia();
  }

  /// «Не он»: this guess is not made about these files again.
  Future<void> notWho(Iterable<String> files, String who) async {
    for (final f in files) {
      (media.whoNot[f] ??= {}).add(who);
    }
    await saveMedia();
  }

  /// All marks of [who] become marks of [to] (a name got a note).
  Future<void> moveWho(String who, String to) async {
    for (final m in [media.who, media.whoNot]) {
      for (final s in m.values) {
        if (s.remove(who)) s.add(to);
      }
    }
    for (final a in media.albums) {
      a.who = {for (final x in a.who) x == who ? to : x}.toList();
    }
    await movePagesWho(this, who, to);
    media.whoNames.remove(who);
    if (get(to) case final n?) media.whoNames[to] = n.displayTitle;
    await saveMedia();
  }

  /// No marks of [who] any more.
  Future<void> forgetWho(String who) async {
    for (final m in [media.who, media.whoNot]) {
      for (final s in m.values) {
        s.remove(who);
      }
      m.removeWhere((_, s) => s.isEmpty);
    }
    await movePagesWho(this, who, null);
    media.whoNames.remove(who);
    await saveMedia();
  }

  /// Episode cards keep photos by id: follow a copy, or drop a deleted one.
  void _remapEpisodePhoto(Node n, String from, String? to) {
    final cards = [
      if (n.data['eps'] case final Map eps) ...eps.values,
      if (n.data['xeps'] case final Map extra)
        for (final e in extra.values)
          if (e is Map) e['m'],
    ];
    for (final e in cards) {
      if (e is! Map || e['p'] is! List) continue;
      final l = [
        for (final x in e['p'] as List)
          if (x != from) x else ?to,
      ];
      if (l.isEmpty) {
        e.remove('p');
      } else {
        e['p'] = l;
      }
    }
  }

  /// The pictures shown last, by what they weigh and not by their number:
  /// sixty photos of a good camera are hundreds of megabytes.
  final _images = WeighedCache(48 << 20);

  /// The file [id] as the app shows it: a picture the phone cannot draw
  /// comes as one it can. [exportAttachment] gives the file itself.
  Future<Uint8List> readAttachment(String id) async {
    final cached = _images[id];
    if (cached != null) return cached;
    await flush(); // make sure a just-added file is fully written
    var bytes = await cipher.decryptFileToBytes(store.attachmentFile(id));
    if (isOddBytes(bytes)) bytes = await _drawn(id, bytes);
    if (!_disposed) _images[id] = bytes;
    return bytes;
  }

  final _smalls = WeighedCache(24 << 20);

  /// Pictures that are .avif, by their names.
  late final _avifs = {
    for (final n in _nodes.values)
      for (final a in n.attachments)
        if (a.name.toLowerCase().endsWith('.avif')) a.id,
  };

  /// Tells a file from the same one edited or brought back from a copy; null
  /// when there is no file (yet).
  String? _smallMark(String id) {
    final s = store.attachmentFile(id).statSync();
    if (s.type != FileSystemEntityType.file) return null;
    final of = 'small_${s.size}_${s.modified.millisecondsSinceEpoch}';
    // Of these the copies made before were squeezed.
    return _avifs.contains(id) ? '${of}_2' : of;
  }

  /// How much the file [id] takes, 0 when it is not written yet.
  int fileLength(String id) {
    final s = store.attachmentFile(id).statSync();
    return s.type == FileSystemEntityType.file ? s.size : 0;
  }

  Uint8List? smallReady(String id) => _smalls[id];

  bool hasSmall(String id) => store.smallFile(id).existsSync();

  /// The small copy of a picture ([makeSmall]), null when there is none of
  /// the file as it is now.
  Future<Uint8List?> readSmall(String id) async {
    if (_smalls[id] case final b?) return b;
    final mark = _smallMark(id);
    if (mark == null) return null;
    try {
      final b = await cipher.decrypt(
        await store.smallFile(id).readAsBytes(),
        aad: utf8.encode(mark),
      );
      if (!_disposed) _smalls[id] = b;
      return b;
    } catch (_) {
      return null; // none, or of the file before an edit
    }
  }

  /// Keeps what [make] gives as the small copy of [id].
  Future<Uint8List?> makeSmall(
    String id,
    Future<Uint8List?> Function(Uint8List whole) make,
  ) async {
    await flush(); // just added: written to its end
    final mark = _smallMark(id);
    if (mark == null) return null;
    var whole =
        _images[id] ??
        await cipher.decryptFileToBytes(store.attachmentFile(id));
    if (isOddBytes(whole)) whole = await _drawn(id, whole);
    final b = await make(whole);
    // Edited or locked meanwhile: not of this file any more.
    if (b == null || _disposed || _smallMark(id) != mark) return b;
    _smalls[id] = b;
    try {
      await store.stillsDir.create(recursive: true);
      await writeAtomic(
        store.smallFile(id),
        await cipher.encrypt(b, aad: utf8.encode(mark)),
      );
    } on FileSystemException {
      // No room: made again the next time.
    }
    return b;
  }

  final _drawing = <String, Future<Uint8List>>{};

  /// Drawn once, and kept beside the previews of videos.
  Future<Uint8List> _drawn(String id, Uint8List bytes) =>
      _drawing[id] ??= () async {
        try {
          final f = store.shownFile(id);
          final mark = utf8.encode('shown_${bytes.length}');
          try {
            if (await f.exists()) {
              return await cipher.decrypt(await f.readAsBytes(), aad: mark);
            }
          } catch (_) {
            // Of the file before an edit: made anew.
          }
          final made = await drawOdd(bytes);
          try {
            await store.stillsDir.create(recursive: true);
            await f.writeAsBytes(await cipher.encrypt(made, aad: mark));
          } on FileSystemException {
            // No room: drawn again the next time.
          }
          return made;
        } finally {
          unawaited(Future(() => _drawing.remove(id)));
        }
      }();

  /// Stores a plain file as attachment blob [id] (folder import).
  Future<int> storePlainAttachment(File plain, String id) =>
      _enqueue(() => store.importAttachment(cipher, plain, id));

  /// Adds nodes made elsewhere (folder import); parents first.
  Future<void> insertNodes(List<Node> nodes) async {
    _mustBeOpen();
    for (final n in nodes) {
      _nodes[n.id] = n;
    }
    notifyListeners();
    for (final n in nodes) {
      await _persist(n);
    }
  }

  /// The preview of a video, null when none was made for it as it is now:
  /// [mark] tells one file or chosen frame from another.
  Future<Uint8List?> readStill(String id, String mark) async {
    try {
      final f = store.stillFile(id);
      if (!await f.exists()) return null;
      return await cipher.decrypt(
        await f.readAsBytes(),
        aad: utf8.encode(mark),
      );
    } catch (_) {
      return null; // of another frame, or spoiled: made anew
    }
  }

  Future<void> writeStill(String id, String mark, List<int> jpg) async {
    await store.stillsDir.create(recursive: true);
    await store
        .stillFile(id)
        .writeAsBytes(await cipher.encrypt(jpg, aad: utf8.encode(mark)));
  }

  /// Decrypts an attachment into [target] (e.g. a temp file to play/open).
  Future<File> exportAttachment(String id, File target) async {
    await flush();
    await cipher.decryptFile(store.attachmentFile(id), target);
    return target;
  }

  @override
  void notifyListeners() {
    _gists.clear();
    _dropHays();
    _version++;
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    freeMemory();
    _gists.clear();
    unlockedFolders.clear();
    customTemplates.clear();
    super.dispose();
  }
}

/// See [Vault._gistOf].
class _Gist {
  final String title;
  final Set<String> refs, wiki;
  final List<String> related;
  _Gist(Node n)
    : title = normTitle(n.title),
      refs = n.referencedIds,
      wiki = n.wikiTitles,
      related = switch (n.data['relations']) {
        final List l when l.isNotEmpty => [
          for (final r in n.relations) r.targetId,
        ],
        _ => const [],
      };
}

/// Bytes by their ids, those used longest ago go first. One that would take
/// a quarter of the room alone is not kept.
class WeighedCache {
  final int room;
  WeighedCache(this.room);
  final _all = <String, Uint8List>{};
  int weight = 0;

  Uint8List? operator [](String id) {
    final b = _all.remove(id);
    if (b != null) _all[id] = b;
    return b;
  }

  void operator []=(String id, Uint8List b) {
    remove(id);
    if (b.length > room ~/ 4) return;
    _all[id] = b;
    weight += b.length;
    while (weight > room) {
      remove(_all.keys.first);
    }
  }

  void remove(String id) => weight -= _all.remove(id)?.length ?? 0;

  void clear() {
    _all.clear();
    weight = 0;
  }
}

enum CalendarEventKind { reminder, birthday, deadline }

class CalendarEvent {
  final Node node;
  final DateTime at;
  final CalendarEventKind kind;

  /// What is due (deadlines): "Действует до".
  final String label;
  const CalendarEvent(this.node, this.at, this.kind, [this.label = '']);
}

/// One saved earlier state of a note.
class _Waiting {
  Node node;
  Object? parts;
  late Future<void> done;
  _Waiting(this.node, this.parts);
}

class NoteVersion {
  final DateTime at;
  final String title;
  final List<String> tags;
  final Map<String, dynamic> data;
  const NoteVersion(this.at, this.title, this.tags, this.data);

  factory NoteVersion.of(Node n, DateTime at) =>
      NoteVersion(at, n.title, List.of(n.tags), n.clone().data);

  factory NoteVersion.fromJson(Map<String, dynamic> j) => NoteVersion(
    DateTime.fromMillisecondsSinceEpoch((j['at'] as int?) ?? 0),
    (j['title'] as String?) ?? '',
    ((j['tags'] as List?) ?? []).whereType<String>().toList(),
    ((j['data'] as Map?) ?? {}).cast<String, dynamic>(),
  );

  Map<String, dynamic> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'title': title,
    'tags': tags,
    'data': data,
  };

  bool sameContent(NoteVersion o) =>
      o.title == title &&
      jsonEncode(o.tags) == jsonEncode(tags) &&
      jsonEncode(o.data) == jsonEncode(data);

  /// The note as it was (for previews).
  Node asNode(Node current) {
    final n = current.clone();
    n.title = title;
    n.tags = List.of(tags);
    n.data = jsonClone(data);
    return n;
  }
}

Map<String, dynamic> jsonClone(Map<String, dynamic> m) =>
    (jsonDecode(jsonEncode(m)) as Map).cast<String, dynamic>();

/// Same as Flutter's DateUtils.dateOnly, without importing material here.
class DateUtils {
  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
}

/// A title name for comparing: case, ё, spaces and punctuation ignored.
String normTitle(String s) => s
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
