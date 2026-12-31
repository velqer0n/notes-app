/// What there is to read: comics with their chapters and stories with their
/// parts, how much of each is read.
library;

import '../core/natural_sort.dart';
import 'manga.dart';
import 'models.dart';
import 'search_query.dart' show normSearch;
import 'story.dart';
import 'templates.dart' show storyRead;
import 'vault.dart';

class ShelfBook {
  final Node node;
  final bool comic;
  final int all, read;

  /// Opened before; its place is remembered.
  final bool begun;
  const ShelfBook(this.node, this.comic, this.all, this.read, this.begun);

  ShelfKind get kind => _kindOf(node, comic);
  int get left => all - read;
  bool get done => left == 0;
  bool get fresh => !begun && read == 0;
}

enum ShelfKind {
  all('Всё'),
  manga('Манга'),
  manhwa('Манхва'),
  comics('Комиксы'),
  novels('Ранобэ'),
  books('Книги'),
  stories('Рассказы');

  const ShelfKind(this.label);
  final String label;
}

/// Where [n] stands, by its type; a story nobody named, that came out of a
/// book's file, is a book.
ShelfKind _kindOf(Node n, bool comic) {
  if (comic) {
    return switch (n.str('kind')) {
      'Манга' => ShelfKind.manga,
      'Манхва' || 'Маньхуа' => ShelfKind.manhwa,
      _ => ShelfKind.comics,
    };
  }
  return switch (n.str('form')) {
    'Ранобэ' => ShelfKind.novels,
    'Роман' || 'Книга' => ShelfKind.books,
    '' when n.attachments.any((a) => _bookFile.hasMatch(a.name)) =>
      ShelfKind.books,
    _ => ShelfKind.stories,
  };
}

final _bookFile = RegExp(r'\.(epub|fb2|fb2\.zip)$', caseSensitive: false);

enum ShelfState { any, reading, fresh, done }

enum ShelfOrder {
  last('Сначала последние'),
  name('По названию'),
  left('Больше непрочитанного');

  const ShelfOrder(this.label);
  final String label;
}

/// Everything readable that may be seen now (nothing behind a password).
List<ShelfBook> shelfOf(Vault v) => [for (final n in v.allNotes()) ?_book(n)];

ShelfBook? _book(Node n) {
  if (isStory(n)) {
    final parts = storyParts(n).where((s) => !s.isBlank).toList();
    if (parts.isEmpty) return null;
    final done = readParts(n);
    final read = n.str('status') == storyRead
        ? parts.length
        : parts.where((s) => done.contains(s.id)).length;
    return ShelfBook(n, false, parts.length, read, placeOf(n) != null);
  }
  final list = [
    for (final c in chaptersOf(n))
      if (c.of.isEmpty) c,
  ];
  if (list.isEmpty) return null;
  return ShelfBook(
    n,
    true,
    list.length,
    list.where((c) => c.read).length,
    mangaPlace(n) != null,
  );
}

List<ShelfBook> shelfShown(
  Vault v,
  List<ShelfBook> all, {
  ShelfKind kind = ShelfKind.all,
  ShelfState state = ShelfState.any,
  ShelfOrder order = ShelfOrder.last,
  String query = '',
}) {
  final words = normSearch(query).split(RegExp(r'\s+'))..remove('');
  final out = [
    for (final b in all)
      if ((kind == ShelfKind.all || b.kind == kind) &&
          switch (state) {
            ShelfState.any => true,
            ShelfState.reading => !b.done && !b.fresh,
            ShelfState.fresh => b.fresh,
            ShelfState.done => b.done,
          } &&
          words.every(normSearch(b.node.searchText).contains))
        b,
  ];
  final opened = <String, int>{};
  for (final (i, r) in v.log.recent.indexed) {
    opened.putIfAbsent(r.note, () => i);
  }
  int byName(ShelfBook a, ShelfBook b) =>
      naturalCompare(a.node.displayTitle, b.node.displayTitle);
  out.sort(switch (order) {
    ShelfOrder.name => byName,
    ShelfOrder.left => (a, b) {
      final c = b.left.compareTo(a.left);
      return c != 0 ? c : byName(a, b);
    },
    ShelfOrder.last => (a, b) {
      final c = (opened[a.node.id] ?? 1 << 20).compareTo(
        opened[b.node.id] ?? 1 << 20,
      );
      return c != 0 ? c : b.node.updatedAt.compareTo(a.node.updatedAt);
    },
  });
  return out;
}
