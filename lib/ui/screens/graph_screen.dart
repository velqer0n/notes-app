import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import '../../data/graph.dart';
import '../../data/models.dart';
import '../../data/relations.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/relations_view.dart' show relColor, addRelationFlow;
import '../widgets/title_picker.dart' show titleGroup;
import '../widgets/quiet_builder.dart';

Color edgeColor(EdgeKind k) => switch (k) {
  EdgeKind.family => relColor(RelGroup.family),
  EdgeKind.org => relColor(RelGroup.org),
  EdgeKind.social => relColor(RelGroup.social),
  EdgeKind.hostile => relColor(RelGroup.hostile),
  EdgeKind.other => relColor(RelGroup.other),
  EdgeKind.source => const Color(0xFFFFE082),
  EdgeKind.link => const Color(0xFF78909C),
};

const _legend = [
  (EdgeKind.family, 'семья'),
  (EdgeKind.org, 'организации'),
  (EdgeKind.social, 'отношения'),
  (EdgeKind.hostile, 'враги'),
  (EdgeKind.source, 'откуда'),
  (EdgeKind.link, 'ссылки'),
];

/// Who is connected with whom: a spring layout around one note, or the
/// family tree by generations.
class GraphScreen extends StatefulWidget {
  final String? centerId;
  const GraphScreen({super.key, this.centerId});

  @override
  State<GraphScreen> createState() => _GraphScreenState();
}

class _GraphScreenState extends State<GraphScreen> {
  late String? _center = widget.centerId;
  bool _tree = false;
  late GraphFilter _f = context.app.settings.graph;
  int get _depth => _f.depth;
  bool get _links => _f.links;
  final _transform = TransformationController();
  String? _centeredFor;

  /// The same notes with the same links lie as they lay: counting it again
  /// for every touch holds the screen up.
  String _laidOf = '';
  Map<String, Offset> _was = const {};
  Map<String, Offset> _laid(RelGraph g) {
    final of = [
      g.centerId,
      for (final n in g.nodes) n.id,
      '|',
      for (final e in g.edges) '${e.from}-${e.to}',
    ].join(' ');
    if (of != _laidOf) {
      _laidOf = of;
      _was = forceLayout(g);
    }
    return _was;
  }

  static const _nodeW = 76.0, _nodeH = 78.0;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final center = vault.get(_center);
        final g = buildGraph(
          vault,
          centerId: center == null ? null : _center,
          depth: _depth,
          includeLinks: _links,
          roots: center == null ? _f.roots : const {},
          hide: _f.hide,
        );
        final tree = _tree && g.hasFamily && center != null;
        final FamilyTree? fam = tree ? familyLayout(g) : null;
        final pos = fam?.positions ?? _laid(g);
        final nodes = g.nodes.where((n) => pos.containsKey(n.id)).toList();
        return Scaffold(
          appBar: AppBar(
            title: Text(
              center == null ? 'Граф связей' : center.displayTitle,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              IconButton(
                key: const Key('graphFilter'),
                tooltip: 'Фильтр',
                icon: Icon(
                  _f.active ? Icons.filter_alt : Icons.filter_alt_outlined,
                  color: _f.active ? NColors.yellow : null,
                ),
                onPressed: _editFilter,
              ),
              if (center != null && (g.hasFamily || _tree))
                IconButton(
                  key: const Key('treeToggle'),
                  tooltip: tree ? 'Граф' : 'Родословная',
                  icon: Icon(tree ? Icons.hub : Icons.account_tree),
                  onPressed: () => setState(() {
                    _tree = !_tree;
                    _centeredFor = null;
                  }),
                ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'links') {
                    _save(_f.copyWith(links: !_links));
                  } else if (v == 'all') {
                    setState(() {
                      _centeredFor = null;
                      _center = null;
                      _tree = false;
                    });
                  } else {
                    _save(_f.copyWith(depth: int.parse(v)));
                  }
                },
                itemBuilder: (c) => [
                  if (center != null || _f.roots.isNotEmpty)
                    for (final d in const [1, 2, 3])
                      CheckedPopupMenuItem(
                        value: '$d',
                        checked: _depth == d,
                        child: Text(switch (d) {
                          1 => 'Только прямые связи',
                          2 => 'Связи связей',
                          _ => 'Три шага',
                        }),
                      ),
                  CheckedPopupMenuItem(
                    value: 'links',
                    checked: _links,
                    child: const Text('Показывать ссылки [[…]]'),
                  ),
                  if (center != null)
                    const PopupMenuItem(value: 'all', child: Text('Весь граф')),
                ],
              ),
            ],
          ),
          body: nodes.length < 2
              ? _empty(center)
              : LayoutBuilder(
                  builder: (context, box) {
                    var w = 0.0, h = 0.0;
                    for (final o in pos.values) {
                      w = math.max(w, o.dx);
                      h = math.max(h, o.dy);
                    }
                    final size = Size(w + _nodeW * 1.5, h + _nodeH * 1.5);
                    _centerView(center?.id ?? nodes.first.id, pos, box.biggest);
                    return InteractiveViewer(
                      transformationController: _transform,
                      constrained: false,
                      boundaryMargin: const EdgeInsets.all(600),
                      minScale: 0.15,
                      maxScale: 2.5,
                      child: SizedBox(
                        width: size.width,
                        height: size.height,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: CustomPaint(
                                painter: fam == null
                                    ? _EdgePainter(
                                        g.edges,
                                        pos,
                                        labels: nodes.length <= 60,
                                      )
                                    : _TreePainter(fam),
                              ),
                            ),
                            for (final n in nodes)
                              Positioned(
                                left: pos[n.id]!.dx - _nodeW / 2,
                                top: pos[n.id]!.dy - _nodeH / 2,
                                width: _nodeW,
                                height: _nodeH,
                                child: _GraphNode(
                                  node: n,
                                  vault: vault,
                                  isCenter: n.id == _center,
                                  onTap: () => _tapNode(n),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
          bottomNavigationBar: nodes.length < 2
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 2,
                      children: [
                        for (final (k, label) in _legend)
                          if (g.edges.any((e) => e.kind == k))
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 14,
                                  height: 3,
                                  color: edgeColor(k),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: NColors.textDim,
                                  ),
                                ),
                              ],
                            ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }

  void _save(GraphFilter f) {
    setState(() {
      _f = f;
      _centeredFor = null;
    });
    final app = context.app;
    app.updateSettings(app.vault.settings.copyWith(graph: f));
  }

  Future<void> _editFilter() async {
    final f = await showDialog<GraphFilter>(
      context: context,
      builder: (_) => GraphFilterDialog(
        vault: context.vault,
        filter: _f,
        centered: context.vault.get(_center) != null,
      ),
    );
    if (f != null && mounted) _save(f);
  }

  /// Puts the centre note in the middle of the screen once per layout.
  void _centerView(String id, Map<String, Offset> pos, Size view) {
    final key = '$id|$_tree|$_depth|$_links|${pos.length}|${_f.hashCode}';
    if (_centeredFor == key) return;
    _centeredFor = key;
    final p = pos[id] ?? Offset.zero;
    _transform.value = Matrix4.identity()
      ..translateByDouble(view.width / 2 - p.dx, view.height / 2 - p.dy, 0, 1);
  }

  Widget _empty(Node? center) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.hub, size: 64, color: NColors.textDim),
            const SizedBox(height: 12),
            Text(
              center == null && _f.active
                  ? 'По фильтру ничего не нашлось. Нажмите на воронку '
                        'вверху, чтобы изменить или сбросить его.'
                  : center == null
                  ? 'Пока нет связей. Откройте персонажа и нажмите «Связь» — '
                        'например, «Состоит в: Акацуки» или «Брат: Саске».'
                  : 'У «${center.displayTitle}» пока нет связей.',
              textAlign: TextAlign.center,
              style: TextStyle(color: NColors.textDim),
            ),
            if (center != null) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                icon: const Icon(Icons.add_link),
                label: const Text('Добавить связь'),
                onPressed: () => addRelationFlow(context, center),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _tapNode(Node n) async {
    if (n.id == _center) {
      await openNode(context, n);
      return;
    }
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(n.displayTitle)),
              ListTile(
                key: const Key('graphOpen'),
                leading: const Icon(Icons.open_in_new),
                title: const Text('Открыть заметку'),
                onTap: () => Navigator.pop(c, 'open'),
              ),
              ListTile(
                key: const Key('graphFocus'),
                leading: const Icon(Icons.center_focus_strong),
                title: const Text('Показать связи отсюда'),
                onTap: () => Navigator.pop(c, 'focus'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (r == 'open') await openNode(context, n);
    if (r == 'focus') {
      setState(() {
        _center = n.id;
        _centeredFor = null;
      });
    }
  }
}

class _GraphNode extends StatelessWidget {
  final Node node;
  final Vault vault;
  final bool isCenter;
  final VoidCallback onTap;
  const _GraphNode({
    required this.node,
    required this.vault,
    required this.isCenter,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: Key('gnode_${node.displayTitle}'),
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 50,
            height: 50,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: NColors.background,
              shape: BoxShape.circle,
              border: Border.all(
                color: isCenter ? context.accent : NColors.border,
                width: isCenter ? 3 : 1,
              ),
            ),
            child: FittedBox(
              child: CoverIcon(node: node, vault: vault),
            ),
          ),
          const SizedBox(height: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: NColors.background.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(
              node.displayTitle,
              maxLines: 2,
              // The place of a node is fixed; the graph is pinched instead.
              textScaler: TextScaler.noScaling,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                fontWeight: isCenter ? FontWeight.bold : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Node circles sit 25 px above the node's centre point (label below).
Offset _anchor(Offset p) => p.translate(0, -14);

class _EdgePainter extends CustomPainter {
  final List<GEdge> edges;
  final Map<String, Offset> pos;
  final bool labels;
  _EdgePainter(this.edges, this.pos, {required this.labels});

  static const _directed = {
    'parent',
    'child',
    'member',
    'hasMember',
    'leader',
    'leads',
    'mentor',
    'student',
  };

  @override
  void paint(Canvas canvas, Size size) {
    // Several edges between the same pair are bent apart.
    final seen = <String, int>{};
    for (final e in edges) {
      final a0 = pos[e.from], b0 = pos[e.to];
      if (a0 == null || b0 == null) continue;
      final a = _anchor(a0), b = _anchor(b0);
      final key = e.from.compareTo(e.to) < 0
          ? '${e.from}|${e.to}'
          : '${e.to}|${e.from}';
      final nth = seen[key] = (seen[key] ?? -1) + 1;
      final paint = Paint()
        ..color = edgeColor(e.kind)
            .withValues(alpha: e.kind == EdgeKind.link ? 0.55 : 0.9)
        ..strokeWidth = e.kind == EdgeKind.link ? 1.2 : 2
        ..style = PaintingStyle.stroke;
      final d = b - a;
      final len = d.distance;
      if (len < 1) continue;
      final normal = Offset(-d.dy / len, d.dx / len);
      final bend = nth == 0
          ? 0.0
          : (nth.isOdd ? 1 : -1) * 22.0 * ((nth + 1) ~/ 2);
      final mid = (a + b) / 2 + normal * bend;
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, b.dx, b.dy);
      if (e.kind == EdgeKind.link) {
        _dashed(canvas, path, paint);
      } else {
        canvas.drawPath(path, paint);
      }
      if (_directed.contains(e.type) || e.kind == EdgeKind.source) {
        // Arrow at the target circle's edge.
        final dir = (b - mid) / (b - mid).distance;
        final tip = b - dir * 27;
        final side = Offset(-dir.dy, dir.dx);
        canvas.drawPath(
          Path()
            ..moveTo(tip.dx, tip.dy)
            ..lineTo(
              (tip - dir * 9 + side * 5).dx,
              (tip - dir * 9 + side * 5).dy,
            )
            ..lineTo(
              (tip - dir * 9 - side * 5).dx,
              (tip - dir * 9 - side * 5).dy,
            )
            ..close(),
          Paint()..color = paint.color,
        );
      }
      if (labels && e.label.isNotEmpty && e.kind != EdgeKind.source) {
        final at = (a + b) / 4 + mid / 2;
        final tp = TextPainter(
          text: TextSpan(
            text: e.label,
            style: TextStyle(fontSize: 9.5, color: edgeColor(e.kind)),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: 90);
        final r = Rect.fromCenter(
          center: at,
          width: tp.width + 6,
          height: tp.height + 2,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(r, const Radius.circular(3)),
          Paint()..color = NColors.background.withValues(alpha: 0.85),
        );
        tp.paint(canvas, r.topLeft + const Offset(3, 1));
      }
    }
  }

  void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 6, m.length)), paint);
        d += 11;
      }
    }
  }

  @override
  bool shouldRepaint(_EdgePainter old) => true;
}

class _TreePainter extends CustomPainter {
  final FamilyTree t;
  _TreePainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final family = Paint()
      ..color = edgeColor(EdgeKind.family)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final p = t.positions;
    // Spouses: a double line between them.
    for (final (a, b) in t.spouses) {
      final pa = p[a], pb = p[b];
      if (pa == null || pb == null) continue;
      final y = _anchor(pa).dy;
      final l = math.min(pa.dx, pb.dx) + 26, r = math.max(pa.dx, pb.dx) - 26;
      canvas.drawLine(Offset(l, y - 2), Offset(r, y - 2), family);
      canvas.drawLine(Offset(l, y + 2), Offset(r, y + 2), family);
    }
    // Children hang from the middle of their parents.
    final byParents = <String, List<String>>{};
    t.parents.forEach((child, ps) {
      final known = ps.where(p.containsKey).toList()..sort();
      if (known.isEmpty || !p.containsKey(child)) return;
      byParents.putIfAbsent(known.join('|'), () => []).add(child);
    });
    byParents.forEach((key, kids) {
      final ps = key.split('|').map((id) => p[id]!).toList();
      final top = Offset(
        ps.map((o) => o.dx).reduce((a, b) => a + b) / ps.length,
        ps.map((o) => _anchor(o).dy).reduce(math.max) +
            (ps.length > 1 ? 0 : 26),
      );
      final kidTop = kids.map((k) => _anchor(p[k]!).dy - 27).reduce(math.min);
      final busY = (top.dy + kidTop) / 2 + 10;
      canvas.drawLine(top, Offset(top.dx, busY), family);
      final xs = [top.dx, ...kids.map((k) => p[k]!.dx)];
      canvas.drawLine(
        Offset(xs.reduce(math.min), busY),
        Offset(xs.reduce(math.max), busY),
        family,
      );
      for (final k in kids) {
        canvas.drawLine(
          Offset(p[k]!.dx, busY),
          Offset(p[k]!.dx, _anchor(p[k]!).dy - 27),
          family,
        );
      }
    });
    // Siblings with no parents in the tree: a dotted bracket above them.
    final dotted = Paint()
      ..color = edgeColor(EdgeKind.family).withValues(alpha: 0.7)
      ..strokeWidth = 1.5;
    for (final (a, b) in t.siblings) {
      final pa = p[a], pb = p[b];
      if (pa == null || pb == null) continue;
      final sharedParent = (t.parents[a] ?? const <String>{})
          .intersection(t.parents[b] ?? const <String>{})
          .isNotEmpty;
      if (sharedParent) continue;
      final y = _anchor(pa).dy - 34;
      for (var x = math.min(pa.dx, pb.dx); x < math.max(pa.dx, pb.dx); x += 8) {
        canvas.drawLine(Offset(x, y), Offset(x + 4, y), dotted);
      }
      canvas.drawLine(Offset(pa.dx, y), Offset(pa.dx, y + 7), dotted);
      canvas.drawLine(Offset(pb.dx, y), Offset(pb.dx, y + 7), dotted);
    }
  }

  @override
  bool shouldRepaint(_TreePainter old) => true;
}

/// Which titles the whole graph is built around, and which kinds of notes
/// to hide.
class GraphFilterDialog extends StatefulWidget {
  final Vault vault;
  final GraphFilter filter;

  /// Built around one note: title choice only works in the whole graph.
  final bool centered;
  const GraphFilterDialog({
    super.key,
    required this.vault,
    required this.filter,
    this.centered = false,
  });

  @override
  State<GraphFilterDialog> createState() => _GraphFilterDialogState();
}

class _GraphFilterDialogState extends State<GraphFilterDialog> {
  late final Set<String> _roots = {...widget.filter.roots};
  late final Set<String> _hide = {...widget.filter.hide};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final v = widget.vault;
    final titles =
        v.all
            .where(
              (n) =>
                  n.template?.id == 'title' && !v.isHidden(n) && !v.isClosed(n),
            )
            .toList()
          ..sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
    final groups = <String, List<Node>>{};
    for (final t in titles) {
      final g = titleGroup(t);
      if (g.isNotEmpty) groups.putIfAbsent(g, () => []).add(t);
    }
    final q = _q.trim().toLowerCase();
    final shown =
        titles
            .where(
              (t) =>
                  q.isEmpty ||
                  t.displayTitle.toLowerCase().contains(q) ||
                  titleGroup(t).toLowerCase().contains(q),
            )
            .toList()
          // Chosen ones on top.
          ..sort(
            (a, b) => (_roots.contains(a.id) ? 0 : 1).compareTo(
              _roots.contains(b.id) ? 0 : 1,
            ),
          );
    final dim = TextStyle(fontSize: 12, color: NColors.textDim);
    return AlertDialog(
      title: const Text('Что показывать'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 420,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final MapEntry(:key, :value) in graphKinds.entries)
                  FilterChip(
                    key: Key('gKind_$key'),
                    label: Text(value),
                    selected: !_hide.contains(key),
                    onSelected: (on) =>
                        setState(() => on ? _hide.remove(key) : _hide.add(key)),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              (_roots.isEmpty
                      ? 'Тайтлы: все. Отметьте, чтобы видеть только их связи.'
                      : 'Только связи отмеченных: ${_roots.length}') +
                  (widget.centered ? ' Действует в «Весь граф» (меню ⋮).' : ''),
              style: dim,
            ),
            if (groups.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final MapEntry(:key, :value) in groups.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 6, top: 6),
                        child: ActionChip(
                          key: Key('gGroup_$key'),
                          avatar: Icon(
                            value.every((t) => _roots.contains(t.id))
                                ? Icons.check_box
                                : Icons.folder_special_outlined,
                            size: 18,
                          ),
                          label: Text('$key ${value.length}'),
                          onPressed: () => setState(() {
                            final all = value.every(
                              (t) => _roots.contains(t.id),
                            );
                            for (final t in value) {
                              all ? _roots.remove(t.id) : _roots.add(t.id);
                            }
                          }),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('gSearch'),
              decoration: const InputDecoration(
                hintText: 'Поиск тайтла',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
              onChanged: (s) => setState(() => _q = s),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: Text(
                        titles.isEmpty ? 'Тайтлов пока нет' : 'Не найдено',
                        style: dim,
                      ),
                    )
                  : ListView(
                      children: [
                        for (final t in shown)
                          CheckboxListTile(
                            key: Key('gRoot_${t.id}'),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            value: _roots.contains(t.id),
                            title: Text(
                              t.displayTitle,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              [
                                t.str('kind'),
                                titleGroup(t),
                              ].where((s) => s.isNotEmpty).join(' · '),
                              style: dim,
                            ),
                            onChanged: (on) => setState(
                              () => on == true
                                  ? _roots.add(t.id)
                                  : _roots.remove(t.id),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('gReset'),
          onPressed: () => setState(() {
            _roots.clear();
            _hide.clear();
          }),
          child: const Text('Сбросить'),
        ),
        FilledButton(
          key: const Key('gOk'),
          onPressed: () => Navigator.pop(
            context,
            widget.filter.copyWith(roots: {..._roots}, hide: {..._hide}),
          ),
          child: const Text('Показать'),
        ),
      ],
    );
  }
}
