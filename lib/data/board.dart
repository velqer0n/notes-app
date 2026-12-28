import 'dart:math' as math;

import 'models.dart' show Node, newId;

enum BoardKind { photo, note, text }

/// Something lying on a board, in points of the board.
class BoardItem {
  final String id;
  final BoardKind kind;
  final double x, y, w;

  /// Of a photo: its height for a width of 1.
  final double ratio;

  /// The photo or the note it shows.
  final String ref;
  final String text;
  final int? color;
  const BoardItem({
    required this.id,
    required this.kind,
    required this.x,
    required this.y,
    required this.w,
    this.ratio = 1,
    this.ref = '',
    this.text = '',
    this.color,
  });

  BoardItem copyWith({
    double? x,
    double? y,
    double? w,
    String? text,
    int? color,
  }) => BoardItem(
    id: id,
    kind: kind,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    ratio: ratio,
    ref: ref,
    text: text ?? this.text,
    color: color ?? this.color,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'k': kind.name,
    'x': (x * 10).round() / 10,
    'y': (y * 10).round() / 10,
    'w': (w * 10).round() / 10,
    if (kind == BoardKind.photo) 'r': (ratio * 1000).round() / 1000,
    if (ref.isNotEmpty) 'ref': ref,
    if (text.isNotEmpty) 't': text,
    if (color != null) 'c': color,
  };

  static BoardItem? fromJson(Object? j) {
    if (j is! Map) return null;
    double n(String k, double or) => (j[k] as num?)?.toDouble() ?? or;
    final kind = BoardKind.values.asNameMap()[j['k']];
    if (kind == null || j['id'] is! String) return null;
    return BoardItem(
      id: j['id'] as String,
      kind: kind,
      x: n('x', 0),
      y: n('y', 0),
      w: math.max(20, n('w', 200)),
      ratio: n('r', 1).clamp(0.05, 20),
      ref: j['ref'] as String? ?? '',
      text: j['t'] as String? ?? '',
      color: j['c'] as int?,
    );
  }
}

/// A line from one item to another. [heads]: 0 a plain line, 1 an arrow,
/// 2 arrows on both ends.
class BoardLink {
  final String id, from, to, text;
  final int heads;
  final int? color;
  const BoardLink({
    required this.id,
    required this.from,
    required this.to,
    this.text = '',
    this.heads = 1,
    this.color,
  });

  BoardLink copyWith({String? text, int? heads, int? color}) => BoardLink(
    id: id,
    from: from,
    to: to,
    text: text ?? this.text,
    heads: heads ?? this.heads,
    color: color ?? this.color,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'a': from,
    'b': to,
    if (text.isNotEmpty) 't': text,
    if (heads != 1) 'h': heads,
    if (color != null) 'c': color,
  };

  static BoardLink? fromJson(Object? j) =>
      j is Map && j['id'] is String && j['a'] is String && j['b'] is String
      ? BoardLink(
          id: j['id'] as String,
          from: j['a'] as String,
          to: j['b'] as String,
          text: j['t'] as String? ?? '',
          heads: j['h'] as int? ?? 1,
          color: j['c'] as int?,
        )
      : null;
}

/// «Доска»: photos, notes and words laid out freely, with arrows. Those
/// later in the list lie on top.
class Board {
  final List<BoardItem> items;
  final List<BoardLink> links;
  const Board([this.items = const [], this.links = const []]);

  static Board of(Node n) {
    final j = n.data['board'];
    if (j is! Map) return const Board();
    final items = [
      for (final x in (j['items'] as List?) ?? const []) ?BoardItem.fromJson(x),
    ];
    final ids = {for (final x in items) x.id};
    return Board(items, [
      for (final x in (j['links'] as List?) ?? const [])
        if (BoardLink.fromJson(x) case final l?
            when ids.contains(l.from) && ids.contains(l.to))
          l,
    ]);
  }

  void into(Node n) => n.data['board'] = {
    'items': [for (final x in items) x.toJson()],
    'links': [for (final x in links) x.toJson()],
  };

  BoardItem? item(String? id) {
    for (final x in items) {
      if (x.id == id) return x;
    }
    return null;
  }

  Board add(Iterable<BoardItem> more) => Board([...items, ...more], links);
  Board put(BoardItem x) =>
      Board([for (final i in items) i.id == x.id ? x : i], links);
  Board remove(String id) => Board(
    [
      for (final i in items)
        if (i.id != id) i,
    ],
    [
      for (final l in links)
        if (l.id != id && l.from != id && l.to != id) l,
    ],
  );
  Board putLink(BoardLink x) =>
      Board(items, [for (final l in links) l.id == x.id ? x : l]);

  Board toTop(String id) => Board([
    for (final i in items)
      if (i.id != id) i,
    ?item(id),
  ], links);
  Board toBottom(String id) => Board([
    ?item(id),
    for (final i in items)
      if (i.id != id) i,
  ], links);

  /// An arrow between the two; there already: taken as it is.
  Board connect(String from, String to) =>
      from == to ||
          links.any(
            (l) =>
                (l.from == from && l.to == to) ||
                (l.from == to && l.to == from),
          )
      ? this
      : Board(items, [...links, BoardLink(id: newId(), from: from, to: to)]);
}
