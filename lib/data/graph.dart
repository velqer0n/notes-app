import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'models.dart';
import 'relations.dart';
import 'templates.dart';
import 'vault.dart';

enum EdgeKind { family, org, social, hostile, other, source, link }

EdgeKind _kindOf(RelGroup g) => switch (g) {
  RelGroup.family => EdgeKind.family,
  RelGroup.org => EdgeKind.org,
  RelGroup.social => EdgeKind.social,
  RelGroup.hostile => EdgeKind.hostile,
  RelGroup.other => EdgeKind.other,
};

/// A line between two notes: [from] → [to], "[to] is [from]'s [label]".
class GEdge {
  final String from;
  final String to;
  final String label;
  final EdgeKind kind;

  /// Relation type id when it is a relation ('parent', 'member'…).
  final String? type;
  const GEdge(this.from, this.to, this.label, this.kind, {this.type});
}

class RelGraph {
  final List<Node> nodes;
  final List<GEdge> edges;
  final String? centerId;
  const RelGraph(this.nodes, this.edges, this.centerId);

  bool get hasFamily => edges.any((e) => e.kind == EdgeKind.family);
}

/// What the graph shows; saved so it stays after leaving the screen.
class GraphFilter {
  /// Titles (or any notes) the whole graph is built around; empty = all.
  final Set<String> roots;

  /// Hidden kinds of notes (see [graphKind]).
  final Set<String> hide;
  final int depth;
  final bool links;
  const GraphFilter({
    this.roots = const {},
    this.hide = const {},
    this.depth = 1,
    this.links = true,
  });

  bool get active => roots.isNotEmpty || hide.isNotEmpty;

  GraphFilter copyWith({
    Set<String>? roots,
    Set<String>? hide,
    int? depth,
    bool? links,
  }) => GraphFilter(
    roots: roots ?? this.roots,
    hide: hide ?? this.hide,
    depth: depth ?? this.depth,
    links: links ?? this.links,
  );

  Map<String, dynamic> toJson() => {
    'roots': roots.toList(),
    'hide': hide.toList(),
    'depth': depth,
    'links': links,
  };

  factory GraphFilter.fromJson(Map<String, dynamic>? j) => j == null
      ? const GraphFilter()
      : GraphFilter(
          roots: {...?(j['roots'] as List?)?.whereType<String>()},
          hide: {...?(j['hide'] as List?)?.whereType<String>()},
          depth: ((j['depth'] as int?) ?? 1).clamp(1, 3),
          links: (j['links'] as bool?) ?? true,
        );
}

/// Kinds the graph filter can hide.
const graphKinds = {
  'character': 'Персонажи',
  'title': 'Тайтлы',
  'group': 'Группы',
  'other': 'Прочее',
};

String graphKind(Node n) => switch (n.template?.id) {
  'character' => 'character',
  'title' => 'title',
  'group' => 'group',
  _ => 'other',
};

/// Builds the graph around [centerId] up to [depth] steps away, or the whole
/// vault's linked notes when [centerId] is null. [maxNodes] keeps it light.
RelGraph buildGraph(
  Vault v, {
  String? centerId,
  int depth = 2,
  bool includeLinks = true,
  int maxNodes = 250,
  Set<String> roots = const {},
  Set<String> hide = const {},
}) {
  final all = <String, List<GEdge>>{};
  final edges = <GEdge>[];
  void add(GEdge e) {
    edges.add(e);
    all.putIfAbsent(e.from, () => []).add(e);
    all.putIfAbsent(e.to, () => []).add(e);
  }

  bool ok(Node? n) =>
      n != null &&
      !v.isHidden(n) &&
      !v.isBehindLock(n) &&
      (n.id == centerId ||
          roots.contains(n.id) ||
          !hide.contains(graphKind(n)));

  for (final n in v.all) {
    if (!ok(n) || n.isFolder) continue;
    for (final r in n.relations) {
      final t = v.get(r.targetId);
      if (!ok(t) || t!.id == n.id) continue;
      final label = r.type == 'custom'
          ? (r.label.isEmpty ? 'связь' : r.label)
          : r.kind.single;
      add(GEdge(n.id, t.id, label, _kindOf(r.kind.group), type: r.type));
    }
    final src = v.get(n.data['sourceId'] as String?);
    if (ok(src) && src!.id != n.id) {
      add(GEdge(n.id, src.id, 'из', EdgeKind.source));
    }
    final part = v.get(n.data['partOf'] as String?);
    if (ok(part) && part!.id != n.id) {
      add(GEdge(n.id, part.id, 'в', EdgeKind.other));
    }
    if (includeLinks) {
      final linked = <String>{
        for (final a in n.attachments)
          if (a.targetId != null) a.targetId!,
        for (final t in n.wikiTitles) ?v.resolveTitle(t, near: n)?.id,
      };
      for (final id in linked) {
        final t = v.get(id);
        if (ok(t) && !t!.isFolder && t.id != n.id) {
          add(GEdge(n.id, t.id, '', EdgeKind.link));
        }
      }
    }
  }

  final picked = <String>{};
  final starts = centerId != null
      ? {centerId}
      : {
          for (final r in roots)
            if (ok(v.get(r))) r,
        };
  if (starts.isEmpty) {
    // Whole vault: the most connected notes first.
    final ids = all.keys.toList()
      ..sort((a, b) => all[b]!.length.compareTo(all[a]!.length));
    picked.addAll(ids.take(maxNodes));
  } else {
    picked.addAll(starts);
    var frontier = starts;
    for (var d = 0; d < depth && picked.length < maxNodes; d++) {
      final next = <String>{};
      final ends = <String>{};
      for (final id in frontier) {
        for (final e in all[id] ?? const <GEdge>[]) {
          final o = e.from == id ? e.to : e.from;
          if (picked.length + next.length + ends.length >= maxNodes) break;
          if (picked.contains(o)) continue;
          // The title a note is from is shown, but the walk stops there:
          // otherwise one step on it pulls in everything from that title.
          if (e.kind == EdgeKind.source && e.to == o) {
            ends.add(o);
          } else {
            next.add(o);
          }
        }
      }
      ends.removeAll(next);
      picked.addAll(ends);
      picked.addAll(next);
      frontier = next;
      if (next.isEmpty) break;
    }
  }
  final nodes = picked.map(v.get).whereType<Node>().toList();
  final kept = <GEdge>[];
  final seen = <String>{};
  for (final e in edges) {
    if (!picked.contains(e.from) || !picked.contains(e.to)) continue;
    // Same pair & label twice (e.g. a link and a relation) → draw once.
    final a = e.from.compareTo(e.to) < 0 ? e.from : e.to;
    final b = a == e.from ? e.to : e.from;
    if (!seen.add('$a|$b|${e.kind.name}|${e.label}')) continue;
    kept.add(e);
  }
  return RelGraph(nodes, kept, centerId);
}

// ------------------------------------------------------------ force layout

/// Spring layout (Fruchterman–Reingold). Deterministic: the same graph
/// always gets the same picture.
Map<String, Offset> forceLayout(
  RelGraph g, {
  double spacing = 130,
  int iterations = 250,
}) {
  final n = g.nodes.length;
  final pos = <String, Offset>{};
  if (n == 0) return pos;
  final ids = g.nodes.map((e) => e.id).toList()..sort();
  if (g.centerId != null) {
    ids
      ..remove(g.centerId)
      ..insert(0, g.centerId!);
  }
  final index = {for (var i = 0; i < n; i++) ids[i]: i};
  final xs = List<double>.filled(n, 0), ys = List<double>.filled(n, 0);
  // Start on a spiral: no randomness, nothing on top of each other.
  for (var i = 0; i < n; i++) {
    final a = i * 2.399963; // golden angle
    final r = spacing * 0.6 * math.sqrt(i.toDouble());
    xs[i] = r * math.cos(a);
    ys[i] = r * math.sin(a);
  }
  final links = <(int, int)>[
    for (final e in g.edges)
      if (index.containsKey(e.from) && index.containsKey(e.to))
        (index[e.from]!, index[e.to]!),
  ];
  final k = spacing;
  var temp = spacing * 2;
  final dx = List<double>.filled(n, 0), dy = List<double>.filled(n, 0);
  final steps = n > 150
      ? (iterations * 150 / n).round().clamp(60, iterations)
      : iterations;
  for (var it = 0; it < steps; it++) {
    dx.fillRange(0, n, 0);
    dy.fillRange(0, n, 0);
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        var ddx = xs[i] - xs[j], ddy = ys[i] - ys[j];
        var d2 = ddx * ddx + ddy * ddy;
        if (d2 < 0.01) {
          ddx = 0.1 * (i - j);
          ddy = 0.1;
          d2 = ddx * ddx + ddy * ddy;
        }
        final d = math.sqrt(d2);
        final f = k * k / d;
        final fx = ddx / d * f, fy = ddy / d * f;
        dx[i] += fx;
        dy[i] += fy;
        dx[j] -= fx;
        dy[j] -= fy;
      }
    }
    for (final (a, b) in links) {
      final ddx = xs[a] - xs[b], ddy = ys[a] - ys[b];
      final d = math.max(0.01, math.sqrt(ddx * ddx + ddy * ddy));
      final f = d * d / k;
      final fx = ddx / d * f, fy = ddy / d * f;
      dx[a] -= fx;
      dy[a] -= fy;
      dx[b] += fx;
      dy[b] += fy;
    }
    // Gentle pull to the middle keeps separate islands on screen.
    for (var i = 0; i < n; i++) {
      dx[i] -= xs[i] * 0.02 * k / spacing;
      dy[i] -= ys[i] * 0.02 * k / spacing;
    }
    for (var i = 0; i < n; i++) {
      if (g.centerId != null && i == 0) continue; // centre stays put
      final d = math.sqrt(dx[i] * dx[i] + dy[i] * dy[i]);
      if (d < 1e-9) continue;
      final m = math.min(d, temp);
      xs[i] += dx[i] / d * m;
      ys[i] += dy[i] / d * m;
    }
    temp = math.max(2, temp * 0.97);
  }
  // Crowds (hundreds of notes around one title) can still squeeze
  // together: push apart any two closer than a circle with its label.
  final minGap = spacing * 0.7;
  for (var pass = 0; pass < 40; pass++) {
    var moved = false;
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        var ddx = xs[j] - xs[i], ddy = ys[j] - ys[i];
        final d2 = ddx * ddx + ddy * ddy;
        if (d2 >= minGap * minGap) continue;
        var d = math.sqrt(d2);
        if (d < 1e-6) {
          ddx = 1;
          ddy = 0.5;
          d = 1.118;
        }
        final push = (minGap - d) / 2;
        final px = ddx / d * push, py = ddy / d * push;
        final fixedI = g.centerId != null && i == 0;
        // The centre stays put: the other one moves the whole way.
        xs[i] -= fixedI ? 0 : px;
        ys[i] -= fixedI ? 0 : py;
        xs[j] += fixedI ? 2 * px : px;
        ys[j] += fixedI ? 2 * py : py;
        moved = true;
      }
    }
    if (!moved) break;
  }
  for (var i = 0; i < n; i++) {
    pos[ids[i]] = Offset(xs[i], ys[i]);
  }
  return normalize(pos, margin: spacing * 0.6);
}

/// Shifts positions so the smallest x/y is [margin].
Map<String, Offset> normalize(Map<String, Offset> p, {double margin = 60}) {
  if (p.isEmpty) return p;
  var minX = double.infinity, minY = double.infinity;
  for (final o in p.values) {
    minX = math.min(minX, o.dx);
    minY = math.min(minY, o.dy);
  }
  return p.map(
    (k, o) => MapEntry(k, Offset(o.dx - minX + margin, o.dy - minY + margin)),
  );
}

// ------------------------------------------------------------- family tree

class FamilyTree {
  /// Generation of each person, 0 = the centre, -1 = parents, 1 = children.
  final Map<String, int> generation;
  final Map<String, Offset> positions;

  /// child → its parents in the tree.
  final Map<String, Set<String>> parents;
  final Set<(String, String)> spouses;
  final Set<(String, String)> siblings;
  const FamilyTree(
    this.generation,
    this.positions,
    this.parents,
    this.spouses,
    this.siblings,
  );
}

/// Lays out the family of [g.centerId] in rows by generation.
FamilyTree familyLayout(
  RelGraph g, {
  double colWidth = 120,
  double rowHeight = 150,
}) {
  final parents = <String, Set<String>>{};
  final spouses = <(String, String)>{};
  final siblings = <(String, String)>{};
  final adj = <String, List<(String, int)>>{}; // other, generation delta
  void link(String a, String b, int delta) {
    adj.putIfAbsent(a, () => []).add((b, delta));
    adj.putIfAbsent(b, () => []).add((a, -delta));
  }

  (String, String) pair(String a, String b) =>
      a.compareTo(b) < 0 ? (a, b) : (b, a);

  for (final e in g.edges.where((e) => e.kind == EdgeKind.family)) {
    switch (e.type) {
      case 'parent': // e.to is e.from's parent
        parents.putIfAbsent(e.from, () => {}).add(e.to);
        link(e.from, e.to, -1);
      case 'child': // e.to is e.from's child
        parents.putIfAbsent(e.to, () => {}).add(e.from);
        link(e.from, e.to, 1);
      case 'spouse':
        spouses.add(pair(e.from, e.to));
        link(e.from, e.to, 0);
      case 'sibling':
        siblings.add(pair(e.from, e.to));
        link(e.from, e.to, 0);
    }
  }
  final gen = <String, int>{};
  final start =
      g.centerId ??
      (adj.keys.isEmpty ? null : (adj.keys.toList()..sort()).first);
  if (start == null) {
    return FamilyTree(const {}, const {}, parents, spouses, siblings);
  }
  // Breadth-first from the centre; the first generation found wins.
  final queue = [start];
  gen[start] = 0;
  final order = <String>[start];
  while (queue.isNotEmpty) {
    final cur = queue.removeAt(0);
    for (final (o, d) in adj[cur] ?? const <(String, int)>[]) {
      if (gen.containsKey(o)) continue;
      gen[o] = gen[cur]! + d;
      order.add(o);
      queue.add(o);
    }
  }
  // Rows, in discovery order, then reordered so children sit under parents.
  final rows = <int, List<String>>{};
  for (final id in order) {
    rows.putIfAbsent(gen[id]!, () => []).add(id);
  }
  final keys = rows.keys.toList()..sort();
  double xOf(String id) {
    final r = rows[gen[id]]!;
    return r.indexOf(id).toDouble();
  }

  for (var pass = 0; pass < 4; pass++) {
    // top-down: children follow parents' average place
    for (final k in keys) {
      final row = rows[k]!;
      final score = <String, double>{};
      for (final (i, id) in row.indexed) {
        final ps = (parents[id] ?? const <String>{})
            .where((p) => gen[p] == k - 1)
            .toList();
        score[id] = ps.isEmpty
            ? i.toDouble()
            : ps.map(xOf).reduce((a, b) => a + b) / ps.length;
      }
      row.sort((a, b) {
        final c = score[a]!.compareTo(score[b]!);
        return c != 0 ? c : order.indexOf(a).compareTo(order.indexOf(b));
      });
    }
    // bottom-up: parents follow their children
    for (final k in keys.reversed) {
      final row = rows[k]!;
      final score = <String, double>{};
      for (final (i, id) in row.indexed) {
        final kids = parents.entries
            .where((e) => e.value.contains(id) && gen[e.key] == k + 1)
            .map((e) => xOf(e.key))
            .toList();
        score[id] = kids.isEmpty
            ? i.toDouble()
            : kids.reduce((a, b) => a + b) / kids.length;
      }
      row.sort((a, b) {
        final c = score[a]!.compareTo(score[b]!);
        return c != 0 ? c : order.indexOf(a).compareTo(order.indexOf(b));
      });
    }
  }
  // Spouses side by side.
  for (final k in keys) {
    final row = rows[k]!;
    for (final (a, b) in spouses) {
      if (!row.contains(a) || !row.contains(b)) continue;
      final ia = row.indexOf(a), ib = row.indexOf(b);
      if ((ia - ib).abs() == 1) continue;
      row.remove(b);
      row.insert(row.indexOf(a) + 1, b);
    }
  }
  final widest = keys.map((k) => rows[k]!.length).reduce(math.max);
  final pos = <String, Offset>{};
  for (final (ri, k) in keys.indexed) {
    final row = rows[k]!;
    final shift = (widest - row.length) / 2;
    for (final (i, id) in row.indexed) {
      pos[id] = Offset((i + shift) * colWidth, ri * rowHeight);
    }
  }
  return FamilyTree(
    gen,
    normalize(pos, margin: colWidth * 0.6),
    parents,
    spouses,
    siblings,
  );
}
