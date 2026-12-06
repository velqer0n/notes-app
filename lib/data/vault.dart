import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/crypto.dart';
import '../core/natural_sort.dart';
import 'models.dart';
import 'settings.dart';
import 'templates.dart';
import 'vault_store.dart';

class VaultException implements Exception {
  final String message;
  const VaultException(this.message);
  @override
  String toString() => message;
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
    final r = await store.readAll(cipher);
    final settings = AppSettings.fromJson(await store.readSettings());
    final v = Vault._(
      store,
      cipher,
      List.unmodifiable(rawKey),
      r.nodes,
      r.broken,
      settings,
      clock ?? DateTime.now,
    );
    await v.purgeExpiredTrash();
    return v;
  }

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

  /// Waits until every pending write has reached the disk.
  Future<void> flush() => _enqueue(() async {});

  Future<void> _persist(Node n) {
    final snapshot = n.clone();
    return _enqueue(() => store.writeNode(cipher, snapshot));
  }

  Future<void> saveSettings(AppSettings s) async {
    settings = s;
    notifyListeners();
    await _enqueue(() => store.writeSettings(s.toJson()));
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

  Node? get(String? id) => id == null ? null : _nodes[id];
  Iterable<Node> get all => _nodes.values;
  int get count => _nodes.length;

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
  bool isHidden(Node n) => path(n.id).any((a) => a.isTrashed);

  /// Inside a folder with a password that was not entered this session.
  /// The locked folder itself is still visible (with a lock icon).
  bool isBehindLock(Node n) {
    final ancestors = path(n.parentId);
    return ancestors.any((a) => a.isLocked && !unlockedFolders.contains(a.id));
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

  List<Node> children(String? parentId) {
    final list = _nodes.values
        .where((n) => n.parentId == parentId && !n.isTrashed)
        .toList();
    sortNodes(list, sortFor(parentId));
    return list;
  }

  int childCount(String id) =>
      _nodes.values.where((n) => n.parentId == id && !n.isTrashed).length;

  static const _typeOrder = {
    NodeType.folder: 0,
    NodeType.account: 1,
    NodeType.person: 2,
    NodeType.checklist: 3,
    NodeType.note: 4,
  };

  /// Folders always come first, then pinned items, then the chosen order.
  /// "Descending" only flips the chosen order, never these groups.
  static void sortNodes(List<Node> list, SortSpec spec) {
    int byName(Node a, Node b) =>
        naturalCompare(a.displayTitle, b.displayTitle);
    list.sort((a, b) {
      final f = (a.isFolder ? 0 : 1).compareTo(b.isFolder ? 0 : 1);
      if (f != 0) return f;
      final p = (a.pinned ? 0 : 1).compareTo(b.pinned ? 0 : 1);
      if (p != 0) return p;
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
          c = b.rating.compareTo(a.rating); // best first
      }
      if (spec.descending) c = -c;
      if (c == 0) c = byName(a, b);
      if (c == 0) c = a.id.compareTo(b.id);
      return c;
    });
  }

  /// Visible, reachable notes (not folders) outside locked folders.
  Iterable<Node> _reachable() =>
      _nodes.values.where((n) => !isHidden(n) && !isBehindLock(n));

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

  List<Node> byType(NodeType t) {
    final l = _reachable().where((n) => n.type == t).toList();
    sortNodes(l, SortSpec.defaultSpec);
    return l;
  }

  static String _norm(String s) => s.toLowerCase().replaceAll('ё', 'е');

  /// Every word of [query] must appear somewhere in the item. Items whose
  /// title matches come first, then the most recently edited.
  List<Node> search(String query) {
    final words = _norm(query)
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return [];
    final hits = <(Node, bool)>[];
    for (final n in _reachable()) {
      final hay = _norm(n.searchText);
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

  /// Notes that link to [id] (backlinks), most recently edited first.
  List<Node> backlinks(String id) {
    final l =
        _reachable()
            .where((n) => n.id != id && n.referencedIds.contains(id))
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return l;
  }

  /// Characters whose "Откуда" points to the title [id].
  List<Node> charactersOf(String id) {
    final l = _reachable()
        .where(
          (n) => n.data['template'] == 'character' && n.data['sourceId'] == id,
        )
        .toList();
    sortNodes(l, const SortSpec(SortMode.rating));
    return l;
  }

  List<Node> trashed() {
    final l = _nodes.values.where((n) => n.isTrashed).toList()
      ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
    return l;
  }

  /// People with a birthday in the next [days] days, soonest first.
  List<(Node, DateTime)> upcomingBirthdays({int days = 30}) {
    final today = DateUtils.dateOnly(clock());
    final out = <(Node, DateTime)>[];
    for (final n in byType(NodeType.person)) {
      final b = DateTime.tryParse(n.str('birthday'));
      if (b == null) continue;
      var next = DateTime(today.year, b.month, b.day);
      if (next.isBefore(today)) next = DateTime(today.year + 1, b.month, b.day);
      if (next.difference(today).inDays <= days) out.add((n, next));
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
    _nodes[n.id] = n;
    notifyListeners();
    await _persist(n);
    return n;
  }

  /// Persists edits made to [n]; bumps "edited" time unless [touch] is false.
  Future<void> save(Node n, {bool touch = true}) async {
    if (_disposed || !_nodes.containsKey(n.id)) {
      return; // locked / purged meanwhile
    }
    if (touch) n.updatedAt = clock();
    notifyListeners();
    await _persist(n);
  }

  Future<void> rename(String id, String title) async {
    final n = get(id);
    if (n == null) return;
    n.title = title.trim();
    await save(n);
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
    final newAttachments = <Attachment>[];
    for (final a in copy.attachments) {
      final na = Attachment(
        id: newId(),
        kind: a.kind,
        name: a.name,
        size: a.size,
        url: a.url,
        targetId: a.targetId,
        createdAt: a.createdAt,
      );
      if (a.hasBlob) {
        final from = store.attachmentFile(a.id);
        await _enqueue(() async {
          if (await from.exists()) {
            await from.copy(store.attachmentFile(na.id).path);
          }
        });
      }
      if (copy.data['photoId'] == a.id) copy.data['photoId'] = na.id;
      final secs = copy.sections;
      if (secs.any((s) => s.images.contains(a.id))) {
        for (final s in secs) {
          s.images = [for (final i in s.images) i == a.id ? na.id : i];
        }
        copy.sections = secs;
      }
      newAttachments.add(na);
    }
    copy.attachments = newAttachments;
    _nodes[copy.id] = copy;
    await _persist(copy);
    for (final child in children(id).toList()) {
      if (child.id == copy.id) continue;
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
    for (final d in doomed) {
      _nodes.remove(d.id);
      unlockedFolders.remove(d.id);
    }
    notifyListeners();
    await _enqueue(() async {
      for (final d in doomed) {
        for (final a in d.attachments.where((a) => a.hasBlob)) {
          await store.deleteAttachment(a.id);
        }
        await store.deleteNode(d.id);
      }
    });
  }

  Future<void> emptyTrash() async {
    for (final n in trashed()) {
      await purge(n.id);
    }
  }

  Future<void> purgeExpiredTrash() async {
    final days = settings.trashDays;
    if (days <= 0) return;
    final limit = clock().subtract(Duration(days: days));
    for (final n in trashed()) {
      if (n.deletedAt!.isBefore(limit)) await purge(n.id);
    }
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

  void relockFolders() {
    unlockedFolders.clear();
    notifyListeners();
  }

  // --------------------------------------------------------- attachments

  Future<Attachment> addFileAttachment(
    Node n,
    File source, {
    required AttachmentKind kind,
    String? name,
  }) async {
    final id = newId();
    final size = await _enqueue(
      () => store.importAttachment(cipher, source, id),
    );
    final a = Attachment(
      id: id,
      kind: kind,
      name: name ?? source.uri.pathSegments.last,
      size: size,
      createdAt: clock(),
    );
    n.attachments.add(a);
    await save(n);
    return a;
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

  Future<void> removeAttachment(Node n, String attachmentId) async {
    final idx = n.attachments.indexWhere((a) => a.id == attachmentId);
    if (idx < 0) return;
    final a = n.attachments.removeAt(idx);
    if (n.data['photoId'] == a.id) n.data.remove('photoId');
    final secs = n.sections;
    if (secs.any((s) => s.images.contains(a.id))) {
      for (final s in secs) {
        s.images.remove(a.id);
      }
      n.sections = secs;
    }
    await save(n);
    if (a.hasBlob) await _enqueue(() => store.deleteAttachment(a.id));
  }

  final Map<String, Uint8List> _imageCache = {};

  Future<Uint8List> readAttachment(String id) async {
    final cached = _imageCache[id];
    if (cached != null) return cached;
    await flush(); // make sure a just-added file is fully written
    final bytes = await cipher.decryptFileToBytes(store.attachmentFile(id));
    if (bytes.length < 8 << 20) {
      if (_imageCache.length > 60) _imageCache.remove(_imageCache.keys.first);
      _imageCache[id] = bytes;
    }
    return bytes;
  }

  /// Decrypts an attachment into [target] (e.g. a temp file to play/open).
  Future<File> exportAttachment(String id, File target) async {
    await flush();
    await cipher.decryptFile(store.attachmentFile(id), target);
    return target;
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _imageCache.clear();
    unlockedFolders.clear();
    super.dispose();
  }
}

/// Same as Flutter's DateUtils.dateOnly, without importing material here.
class DateUtils {
  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
}
