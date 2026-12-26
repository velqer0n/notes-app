import 'dart:math' as math;

import 'models.dart';
import 'relations.dart';
import 'vault.dart';

/// Which tree: family (parents, spouses, children) or teachers and
/// students.
enum TreeKind { family, mentor }

/// A link between two people as the tree sees it.
class KinLink {
  final String from;
  final String to;
  final Relation rel;
  const KinLink(this.from, this.to, this.rel);
}

/// Every family (or teacher) link in the vault, read once.
class KinGraph {
  final TreeKind kind;

  /// id → parents (teachers in a mentor tree).
  final parents = <String, Map<String, Relation>>{};

  /// id → children (students).
  final children = <String, Map<String, Relation>>{};

  /// id → spouses, in the order they were added.
  final spouses = <String, Map<String, Relation>>{};

  /// Brothers and sisters entered directly (not through parents).
  final siblings = <String, Set<String>>{};

  /// Every note in the graph.
  final nodes = <String, Node>{};

  KinGraph._(this.kind);

  factory KinGraph.of(Vault v, {TreeKind kind = TreeKind.family}) {
    final g = KinGraph._(kind);
    final up = kind == TreeKind.family ? 'parent' : 'mentor';
    final down = kind == TreeKind.family ? 'child' : 'student';
    for (final o in v.all) {
      if (o.isTrashed || v.isHidden(o) || v.isBehindLock(o)) continue;
      for (final r in o.relations) {
        final t = v.get(r.targetId);
        if (t == null ||
            t.id == o.id ||
            t.isTrashed ||
            v.isHidden(t) ||
            v.isBehindLock(t)) {
          continue;
        }
        if (r.type == up) {
          g._parent(t, o, r);
        } else if (r.type == down) {
          g._parent(o, t, r);
        } else if (kind == TreeKind.family && r.type == 'spouse') {
          g._add(o);
          g._add(t);
          g.spouses.putIfAbsent(o.id, () => {})[t.id] = r;
          g.spouses.putIfAbsent(t.id, () => {})[o.id] = r;
        } else if (kind == TreeKind.family && r.type == 'sibling') {
          g._add(o);
          g._add(t);
          g.siblings.putIfAbsent(o.id, () => {}).add(t.id);
          g.siblings.putIfAbsent(t.id, () => {}).add(o.id);
        }
      }
    }
    g._shareParents();
    return g;
  }

  void _add(Node n) => nodes[n.id] = n;

  void _parent(Node parent, Node child, Relation r) {
    _add(parent);
    _add(child);
    parents.putIfAbsent(child.id, () => {})[parent.id] = r;
    children.putIfAbsent(parent.id, () => {})[child.id] = r;
  }

  /// A brother entered only as "брат" gets the parents of his sibling.
  void _shareParents() {
    var changed = true;
    while (changed) {
      changed = false;
      for (final e in siblings.entries) {
        final mine = parents[e.key] ?? const {};
        for (final s in e.value) {
          for (final p in mine.entries) {
            final theirs = parents.putIfAbsent(s, () => {});
            if (!theirs.containsKey(p.key)) {
              theirs[p.key] = p.value;
              children.putIfAbsent(p.key, () => {})[s] = p.value;
              changed = true;
            }
          }
        }
      }
    }
  }

  Iterable<String> parentsOf(String id) => parents[id]?.keys ?? const [];
  Iterable<String> childrenOf(String id) => children[id]?.keys ?? const [];
  Iterable<String> spousesOf(String id) => spouses[id]?.keys ?? const [];

  /// Brothers and sisters: through a shared parent, or entered directly.
  Set<String> siblingsOf(String id) =>
      {for (final p in parentsOf(id)) ...childrenOf(p), ...?siblings[id]}
        ..remove(id);

  bool has(String id) => nodes.containsKey(id);

  /// How many descendants [id] has (each counted once).
  int descendants(String id) {
    final seen = <String>{};
    void walk(String x) {
      for (final c in childrenOf(x)) {
        if (seen.add(c)) walk(c);
      }
    }

    walk(id);
    return seen.length;
  }

  /// The ancestor to draw the tree of [id] from: up through the parent
  /// with the most descendants. A child with only brothers entered (no
  /// parents) starts from the eldest of them.
  String rootOf(String id) {
    var cur = id;
    final seen = {cur};
    while (true) {
      final ps = parentsOf(cur).where((p) => !seen.contains(p)).toList();
      if (ps.isEmpty) break;
      ps.sort((a, b) => descendants(b).compareTo(descendants(a)));
      cur = ps.first;
      seen.add(cur);
    }
    return cur;
  }

  /// Family roots: the eldest of each family with at least one link
  /// down (for "все древа").
  List<String> roots() {
    final out = <String>[];
    for (final id in nodes.keys) {
      if (parentsOf(id).isNotEmpty) continue;
      if (childrenOf(id).isEmpty && siblingsOf(id).isEmpty) continue;
      // A spouse who married in is drawn in the partner's family; of a
      // couple with no parents entered, one tree is enough.
      final kids = childrenOf(id).toSet();
      if (kids.isNotEmpty &&
          spousesOf(id).any((s) {
            if (!childrenOf(s).toSet().containsAll(kids)) return false;
            if (parentsOf(s).isNotEmpty) return true;
            final d = descendants(s).compareTo(descendants(id));
            return d > 0 || (d == 0 && s.compareTo(id) < 0);
          })) {
        continue;
      }
      out.add(id);
    }
    out.sort((a, b) => descendants(b).compareTo(descendants(a)));
    return out;
  }
}

// ------------------------------------------------------------------ layout

/// Sizes of the tree, in logical pixels.
class TreeMetrics {
  static const nodeW = 112.0;
  static const nodeH = 150.0;
  static const gapX = 20.0;

  /// Between a person and the spouse beside them.
  static const spouseGap = 34.0;
  static const genGap = 92.0;
  static const margin = 48.0;
  static const genLabelW = 34.0;
}

/// One card on the tree.
class TreeSlot {
  final String id;
  final double x;
  final double y;
  final int gen;

  /// Married into the family drawn (has a family of their own elsewhere).
  final bool inLaw;

  /// Drawn a second time (already shown elsewhere in this tree).
  final bool repeat;

  /// How many descendants are folded away under it.
  final int folded;

  /// An unknown parent of brothers entered without parents.
  final bool unknown;
  const TreeSlot(
    this.id,
    this.x,
    this.y,
    this.gen, {
    this.inLaw = false,
    this.repeat = false,
    this.folded = 0,
    this.unknown = false,
  });

  double get cx => x + TreeMetrics.nodeW / 2;
  double get bottom => y + TreeMetrics.nodeH;
}

/// A line between cards.
enum TreeLineKind { spouse, child }

class TreeLine {
  final TreeLineKind kind;

  /// Spouse: the two cards. Child: the parent link's middle point (x,y)
  /// to the child card's top.
  final double x1, y1, x2, y2;
  final bool dashed;

  /// Child lines from the same parents share a horizontal bar at this y.
  final double barY;
  final String? source;
  const TreeLine(
    this.kind,
    this.x1,
    this.y1,
    this.x2,
    this.y2, {
    this.dashed = false,
    this.barY = 0,
    this.source,
  });
}

class TreeLayout {
  final List<TreeSlot> slots;
  final List<TreeLine> lines;
  final double width;
  final double height;
  final int generations;
  const TreeLayout(
    this.slots,
    this.lines,
    this.width,
    this.height,
    this.generations,
  );

  TreeSlot? slotOf(String id) {
    for (final s in slots) {
      if (s.id == id && !s.repeat) return s;
    }
    return null;
  }
}

/// Id of the unknown parent drawn above brothers with no parents.
const unknownPrefix = '?:';

/// Someone in the tree of one person, with those above.
class _Up {
  final String id;
  final bool unknown;

  /// Drawn already on the other side (the parents are relatives).
  final bool repeat;
  final List<String> sibs;
  final List<_Up> parents;
  const _Up(
    this.id, {
    this.unknown = false,
    this.repeat = false,
    this.sibs = const [],
    this.parents = const [],
  });

  int get depth => parents.fold(0, (d, p) => math.max(d, p.depth + 1));

  static _Up of(KinGraph g, String focus, {required bool kin}) {
    final seen = {focus, ...g.spousesOf(focus)};
    _Up at(String id, int above) {
      final sibs = [
        if (kin && above < 2)
          for (final s in g.siblingsOf(id))
            if (seen.add(s)) s,
      ];
      final ps = [
        for (final p in g.parentsOf(id))
          if (p != id) p,
      ];
      return _Up(
        id,
        sibs: sibs,
        parents: ps.isEmpty
            ? [
                // The grandparents of the one looked at stand on both sides,
                // known or not; brothers need someone to hang from.
                if (above == 1 || sibs.isNotEmpty)
                  _Up('$unknownPrefix$id', unknown: true),
              ]
            : [
                for (final p in ps)
                  seen.add(p) ? at(p, above + 1) : _Up(p, repeat: true),
              ],
      );
    }

    return at(focus, 0);
  }
}

/// Brothers, sisters, uncles and aunts that the tree of [focus] leaves out
/// unless asked for them.
Set<String> sideKin(KinGraph g, String focus) => {
  ...g.siblingsOf(focus),
  for (final p in g.parentsOf(focus)) ...g.siblingsOf(p),
}..removeAll({focus, ...g.parentsOf(focus), ...g.spousesOf(focus)});

/// Lays out the descendants of [rootId] by generations: spouses beside
/// the person (the first on the right, the second on the left…), children
/// under the middle of their parents' link, each family as wide as its
/// widest generation. [folded] hides descendants.
///
/// With [focus] it is the tree of one person instead: their descendants
/// below and every known ancestor above, the father's and the mother's side
/// alike (a parent with no parents entered gets a "?"). Their brothers and
/// sisters, uncles and aunts come only with [kin], on both sides or neither.
TreeLayout layoutTree(
  KinGraph g,
  String rootId, {
  Set<String> folded = const {},
  String? focus,
  bool kin = false,
}) {
  final slots = <TreeSlot>[];
  final lines = <TreeLine>[];
  final placed = <String>{};
  var maxGen = 0;
  const w = TreeMetrics.nodeW, h = TreeMetrics.nodeH;
  const step = w + TreeMetrics.spouseGap;
  double yOf(int gen) => TreeMetrics.margin + gen * (h + TreeMetrics.genGap);

  List<String> spousesOf(String id) =>
      g.spousesOf(id).where((s) => s != id).toList();

  /// Spouses on the left (nearest first) and on the right.
  (List<String>, List<String>) sides(List<String> sp) => (
    [
      for (final (i, s) in sp.indexed)
        if (i.isOdd) s,
    ],
    [
      for (final (i, s) in sp.indexed)
        if (i.isEven) s,
    ],
  );

  /// Children of [id] by the other parent, left to right.
  List<(String?, List<String>)> groups(String id, List<String> sp) {
    final byOther = <String?, List<String>>{};
    for (final c in g.childrenOf(id)) {
      String? other;
      for (final s in sp) {
        if (g.parentsOf(c).contains(s)) {
          other = s;
          break;
        }
      }
      byOther.putIfAbsent(other, () => []).add(c);
    }
    final (left, right) = sides(sp);
    return [
      for (final s in left.reversed)
        if (byOther.containsKey(s)) (s, byOther[s]!),
      if (byOther.containsKey(null)) (null, byOther[null]!),
      for (final s in right)
        if (byOther.containsKey(s)) (s, byOther[s]!),
    ];
  }

  final widths = <String, double>{};
  final measuring = <String>{};

  /// Width of the block of [id]: its row of spouses or its descendants.
  double measure(String id) {
    if (widths.containsKey(id)) return widths[id]!;
    if (!measuring.add(id)) return w;
    final sp = spousesOf(id);
    final row = w + sp.length * step;
    var kids = 0.0;
    if (!folded.contains(id)) {
      var i = 0;
      for (final (_, cs) in groups(id, sp)) {
        for (final c in cs) {
          kids += measure(c) + (i++ > 0 ? TreeMetrics.gapX : 0);
        }
      }
    }
    measuring.remove(id);
    return widths[id] = math.max(row, kids);
  }

  /// Where [id]'s own card is inside its block that starts at [left].
  double cardX(String id, double left, {required bool repeat}) {
    final sp = repeat ? const <String>[] : spousesOf(id);
    final row = w + sp.length * step;
    return left + (measure(id) - row) / 2 + sides(sp).$1.length * step;
  }

  void place(String id, double left, int gen) {
    maxGen = math.max(maxGen, gen);
    final repeat = !placed.add(id);
    final sp = repeat ? <String>[] : spousesOf(id);
    final (lefts, rights) = sides(sp);
    final x = cardX(id, left, repeat: repeat);
    final y = yOf(gen);
    slots.add(
      TreeSlot(
        id,
        x,
        y,
        gen,
        repeat: repeat,
        folded: folded.contains(id) && !repeat ? g.descendants(id) : 0,
      ),
    );
    // Spouses, and where each couple's children hang from.
    final hang = <String?, (double, double)>{null: (x + w / 2, y + h)};
    for (final (side, list) in [(-1, lefts), (1, rights)]) {
      for (final (i, s) in list.indexed) {
        final sx = x + side * (i + 1) * step;
        final again = placed.contains(s);
        placed.add(s);
        slots.add(
          TreeSlot(
            s,
            sx,
            y,
            gen,
            inLaw: g.parentsOf(s).isNotEmpty,
            repeat: again,
          ),
        );
        final rel = g.spouses[id]?[s];
        final near = i == 0;
        // The nearest spouse: a short line between the cards. Further
        // ones: an arc over the cards between.
        final ly = y + h * (near ? 0.42 : 0.0);
        lines.add(
          TreeLine(
            TreeLineKind.spouse,
            near ? (side > 0 ? x + w : x) : x + w / 2,
            ly,
            near ? (side > 0 ? sx : sx + w) : sx + w / 2,
            ly,
            dashed: rel?.former ?? false,
            source: rel?.source,
            barY: near ? 0 : y - 18.0 * i,
          ),
        );
        hang[s] = near
            ? (
                side > 0
                    ? x + w + TreeMetrics.spouseGap / 2
                    : x - TreeMetrics.spouseGap / 2,
                ly,
              )
            : (sx + w / 2, y + h);
      }
    }
    if (repeat || folded.contains(id)) return;
    final gs = groups(id, sp);
    var kidsW = 0.0;
    var n = 0;
    for (final (_, cs) in gs) {
      for (final c in cs) {
        kidsW += measure(c) + (n++ > 0 ? TreeMetrics.gapX : 0);
      }
    }
    var cx = left + (measure(id) - kidsW) / 2;
    for (final (other, kids) in gs) {
      final (px, py) = hang[other]!;
      for (final c in kids) {
        final cw = measure(c);
        final rel = g.parents[c]?[id];
        final childX = cardX(c, cx, repeat: placed.contains(c));
        lines.add(
          TreeLine(
            TreeLineKind.child,
            px,
            py,
            childX + w / 2,
            yOf(gen + 1),
            barY: yOf(gen + 1) - TreeMetrics.genGap / 2,
            dashed: (rel?.former ?? false) || rel?.role == 'приёмный',
            source: rel?.source,
          ),
        );
        place(c, cx, gen + 1);
        cx += cw + TreeMetrics.gapX;
      }
    }
  }

  final left0 = TreeMetrics.margin + TreeMetrics.genLabelW;

  if (focus != null) {
    final me = _Up.of(g, focus, kin: kin);
    final deep = me.depth;
    double rowOf(_Up u) =>
        u.sibs.length * (w + TreeMetrics.gapX) +
        (identical(u, me) ? measure(u.id) : w);
    double gapAt(int i) => i == 1 ? TreeMetrics.spouseGap : TreeMetrics.gapX;
    double widthOf(_Up u) {
      var over = 0.0;
      for (final (i, p) in u.parents.indexed) {
        over += widthOf(p) + (i > 0 ? gapAt(i) : 0);
      }
      return math.max(rowOf(u), over);
    }

    /// Draws [u] with everyone above in its block from [left]; returns where
    /// its own card is. [sibsLeft]: the side its brothers and sisters are on,
    /// the outer one, so that the couple stays side by side.
    double up(_Up u, double left, int above, {bool sibsLeft = true}) {
      final gen = deep - above;
      final mine = identical(u, me);
      final all = widthOf(u);
      var cx = left + (all - rowOf(u)) / 2;
      final sibX = <String, double>{};
      late double x;
      void own() {
        x = mine ? cardX(u.id, cx, repeat: false) : cx;
        cx += (mine ? measure(u.id) : w) + TreeMetrics.gapX;
      }

      if (!sibsLeft) own();
      for (final s in u.sibs) {
        sibX[s] = cx;
        placed.add(s);
        slots.add(TreeSlot(s, cx, yOf(gen), gen));
        cx += w + TreeMetrics.gapX;
      }
      if (sibsLeft) own();
      if (mine) {
        place(u.id, x - cardX(u.id, 0, repeat: false), gen);
      } else {
        placed.add(u.id);
        slots.add(
          TreeSlot(
            u.id,
            x,
            yOf(gen),
            gen,
            unknown: u.unknown,
            repeat: u.repeat,
          ),
        );
      }
      if (u.parents.isEmpty) return x;

      var over = 0.0;
      for (final (i, p) in u.parents.indexed) {
        over += widthOf(p) + (i > 0 ? gapAt(i) : 0);
      }
      var px = left + (all - over) / 2;
      final at = <double>[];
      for (final (i, p) in u.parents.indexed) {
        if (i > 0) px += gapAt(i);
        at.add(up(p, px, above + 1, sibsLeft: i == 0));
        px += widthOf(p);
      }
      final py = yOf(gen - 1);
      final ids = [for (final p in u.parents) p.id];
      final pair = ids.length < 2
          ? null
          : (g.spouses[ids[0]] ?? const {})[ids[1]];
      final couple = ids.length > 1 && g.spousesOf(ids[0]).contains(ids[1]);
      if (couple) {
        lines.add(
          TreeLine(
            TreeLineKind.spouse,
            at[0] + w,
            py + h * 0.42,
            at[1],
            py + h * 0.42,
            dashed: pair?.former ?? false,
            source: pair?.source,
          ),
        );
      }
      void hang(String child, double childX, List<int> from) {
        void line(double x1, double y1, String parent) {
          final rel = g.parents[child]?[parent];
          lines.add(
            TreeLine(
              TreeLineKind.child,
              x1,
              y1,
              childX + w / 2,
              yOf(gen),
              barY: yOf(gen) - TreeMetrics.genGap / 2,
              dashed:
                  parent.startsWith(unknownPrefix) ||
                  (rel?.former ?? false) ||
                  rel?.role == 'приёмный',
              source: rel?.source,
            ),
          );
        }

        final both = couple && from.contains(0) && from.contains(1);
        if (both) line((at[0] + w + at[1]) / 2, py + h * 0.42, ids[0]);
        for (final i in from) {
          if (both && i < 2) continue;
          line(at[i] + w / 2, py + h, ids[i]);
        }
      }

      final everyone = [for (var i = 0; i < ids.length; i++) i];
      hang(u.id, x, everyone);
      for (final MapEntry(key: s, value: sx) in sibX.entries) {
        final shared = [
          for (final i in everyone)
            if (g.parentsOf(s).contains(ids[i])) i,
        ];
        // Entered as a brother only: he hangs where the other does.
        hang(s, sx, shared.isEmpty ? everyone : shared);
      }
      return x;
    }

    up(me, left0, 0);
  } else {
    // Brothers with no parents entered hang from an unknown "?".
    final top = g.parentsOf(rootId).isEmpty
        ? [rootId, ...g.siblingsOf(rootId).where((s) => s != rootId)]
        : [rootId];
    if (top.length > 1) {
      var total = 0.0;
      for (final (i, s) in top.indexed) {
        total += measure(s) + (i > 0 ? TreeMetrics.gapX : 0);
      }
      final ux = left0 + (total - w) / 2;
      slots.add(
        TreeSlot('$unknownPrefix$rootId', ux, yOf(0), 0, unknown: true),
      );
      var cx = left0;
      for (final s in top) {
        final cw = measure(s);
        lines.add(
          TreeLine(
            TreeLineKind.child,
            ux + w / 2,
            yOf(0) + h,
            cardX(s, cx, repeat: placed.contains(s)) + w / 2,
            yOf(1),
            barY: yOf(1) - TreeMetrics.genGap / 2,
            dashed: true,
          ),
        );
        place(s, cx, 1);
        cx += cw + TreeMetrics.gapX;
      }
    } else {
      place(rootId, left0, 0);
    }
  }
  var minX = double.infinity, right = 0.0;
  for (final s in slots) {
    minX = math.min(minX, s.x);
    right = math.max(right, s.x + w);
  }
  // Left spouses of the root can stick out to the left: shift everything.
  final dx = minX < left0 ? left0 - minX : 0.0;
  return TreeLayout(
    [
      for (final s in slots)
        TreeSlot(
          s.id,
          s.x + dx,
          s.y,
          s.gen,
          inLaw: s.inLaw,
          repeat: s.repeat,
          folded: s.folded,
          unknown: s.unknown,
        ),
    ],
    [
      for (final l in lines)
        TreeLine(
          l.kind,
          l.x1 + dx,
          l.y1,
          l.x2 + dx,
          l.y2,
          dashed: l.dashed,
          barY: l.barY,
          source: l.source,
        ),
    ],
    right + dx + TreeMetrics.margin,
    yOf(maxGen) + h + TreeMetrics.margin,
    maxGen + 1,
  );
}

// ---------------------------------------------------------------- kinship

enum KinStep { parent, child, spouse, sibling }

/// The shortest path of family steps from [from] to [to], or null.
List<(KinStep, String)>? kinPath(KinGraph g, String from, String to) {
  if (from == to) return const [];
  final prev = <String, (String, KinStep)>{};
  final queue = [from];
  final seen = {from};
  while (queue.isNotEmpty) {
    final cur = queue.removeAt(0);
    final next = <(String, KinStep)>[
      for (final s in g.siblingsOf(cur)) (s, KinStep.sibling),
      for (final p in g.parentsOf(cur)) (p, KinStep.parent),
      for (final c in g.childrenOf(cur)) (c, KinStep.child),
      for (final s in g.spousesOf(cur)) (s, KinStep.spouse),
    ];
    for (final (n, step) in next) {
      if (!seen.add(n)) continue;
      prev[n] = (cur, step);
      if (n == to) {
        final out = <(KinStep, String)>[];
        var x = to;
        while (x != from) {
          final (p, st) = prev[x]!;
          out.insert(0, (st, x));
          x = p;
        }
        return out;
      }
      queue.add(n);
    }
  }
  return null;
}

/// true = male, false = female, null = unknown.
bool? genderOf(Node? n) => switch (n?.str('gender')) {
  'Мужской' => true,
  'Женский' => false,
  _ => null,
};

String _g(bool? male, String m, String f, String any) =>
    male == null ? any : (male ? m : f);

/// What [path]'s last person is to the first one ("дядя", "двоюродная
/// сестра"), or null when there is no usual word.
String? kinTerm(KinGraph g, String from, List<(KinStep, String)> path) {
  if (path.isEmpty) return null;
  final me = genderOf(g.nodes[from]);
  final last = path.last.$2;
  final them = genderOf(g.nodes[last]);
  final steps = [for (final s in path) s.$1];
  // Parent-then-child through the same parent = sibling.
  final norm = <KinStep>[];
  for (final s in steps) {
    if (s == KinStep.child && norm.isNotEmpty && norm.last == KinStep.parent) {
      norm
        ..removeLast()
        ..add(KinStep.sibling);
    } else {
      norm.add(s);
    }
  }
  // p = parent, c = child, m = spouse, b = brother / sister.
  final key = norm
      .map(
        (s) => switch (s) {
          KinStep.parent => 'p',
          KinStep.child => 'c',
          KinStep.spouse => 'm',
          KinStep.sibling => 'b',
        },
      )
      .join();
  final spouseRel = g.spouses[from]?[last];
  if (key == 'm') {
    final ex = spouseRel?.former ?? false;
    return (ex ? 'бывш${_g(them, 'ий', 'ая', 'ий(-ая)')} ' : '') +
        _g(them, 'муж', 'жена', 'супруг(а)');
  }
  if (RegExp(r'^p+$').hasMatch(key)) {
    final n = key.length;
    if (n == 1) return _g(them, 'отец', 'мать', 'родитель');
    final pra = 'пра' * (n - 2);
    return pra + _g(them, 'дедушка', 'бабушка', 'дедушка / бабушка');
  }
  if (RegExp(r'^c+$').hasMatch(key)) {
    final n = key.length;
    if (n == 1) return _g(them, 'сын', 'дочь', 'ребёнок');
    final pra = 'пра' * (n - 2);
    return pra + _g(them, 'внук', 'внучка', 'внук / внучка');
  }
  return switch (key) {
    'b' => _g(them, 'брат', 'сестра', 'брат / сестра'),
    'pb' => _g(them, 'дядя', 'тётя', 'дядя / тётя'),
    'ppb' => _g(
      them,
      'двоюродный дедушка',
      'двоюродная бабушка',
      'двоюродный дедушка / бабушка',
    ),
    'bc' => _g(them, 'племянник', 'племянница', 'племянник / племянница'),
    'bcc' => _g(
      them,
      'внучатый племянник',
      'внучатая племянница',
      'внучатый племянник / племянница',
    ),
    'pbc' => _g(
      them,
      'двоюродный брат',
      'двоюродная сестра',
      'двоюродный брат / сестра',
    ),
    'ppbcc' => _g(
      them,
      'троюродный брат',
      'троюродная сестра',
      'троюродный брат / сестра',
    ),
    'pbcc' => _g(
      them,
      'двоюродный племянник',
      'двоюродная племянница',
      'двоюродный племянник / племянница',
    ),
    'mp' =>
      me == true
          ? _g(them, 'тесть', 'тёща', 'родитель жены')
          : me == false
          ? _g(them, 'свёкор', 'свекровь', 'родитель мужа')
          : _g(them, 'тесть / свёкор', 'тёща / свекровь', 'родитель супруга'),
    'cm' => _g(them, 'зять', 'невестка', 'зять / невестка'),
    'bm' => _g(
      them,
      'зять (муж сестры)',
      'невестка (жена брата)',
      'супруг(а) брата / сестры',
    ),
    'mb' =>
      me == true
          ? _g(them, 'шурин', 'свояченица', 'брат / сестра жены')
          : me == false
          ? _g(them, 'деверь', 'золовка', 'брат / сестра мужа')
          : _g(them, 'брат супруга', 'сестра супруга', 'брат / сестра супруга'),
    'mc' || 'cb' => _g(them, 'пасынок', 'падчерица', 'ребёнок супруга'),
    'pm' => _g(them, 'отчим', 'мачеха', 'супруг(а) родителя'),
    _ => null,
  };
}

/// "Минато → Наруто → Боруто".
String kinChain(KinGraph g, String from, List<(KinStep, String)> path) => [
  g.nodes[from]?.displayTitle ?? '?',
  for (final (_, id) in path) g.nodes[id]?.displayTitle ?? '?',
].join(' → ');
