import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';
import '../../data/family.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show NotePickerDialog;
import '../widgets/note_multi_picker.dart';
import '../widgets/relations_view.dart' show addRelationFlow;
import '../widgets/quiet_builder.dart';
import '../widgets/picture_file.dart';

/// Opens the family (or teachers) tree around [node].
Future<void> openTree(
  BuildContext context,
  Node? node, {
  TreeKind kind = TreeKind.family,
}) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) => TreeScreen(focusId: node?.id, kind: kind),
  ),
);

/// Colours given to clans, in order.
const clanColors = [
  Color(0xFFE57373),
  Color(0xFF64B5F6),
  Color(0xFFFFD54F),
  Color(0xFF81C784),
  Color(0xFFBA68C8),
  Color(0xFF4DD0E1),
  Color(0xFFFF8A65),
  Color(0xFFA1887F),
];

class TreeScreen extends StatefulWidget {
  final String? focusId;
  final TreeKind kind;
  const TreeScreen({super.key, this.focusId, this.kind = TreeKind.family});

  @override
  State<TreeScreen> createState() => _TreeScreenState();
}

class _TreeScreenState extends State<TreeScreen> {
  late TreeKind _kind = widget.kind;
  late String? _focus = widget.focusId;
  String? _root;

  /// Brothers, sisters, uncles and aunts too. Off: the direct line only.
  bool _kin = false;
  final _folded = <String>{};
  final _ctrl = TransformationController();
  final _boundary = GlobalKey();
  final _photos = <String, Future<Uint8List?>>{};
  Size _view = Size.zero;
  bool _fitted = false;
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<Uint8List?> _photo(Vault v, Node n) {
    final id = n.data['photoId'] as String?;
    if (id == null || v.ages.files.contains(id)) return Future.value(null);
    return _photos.putIfAbsent(id, () async {
      try {
        return await drawable(await v.readAttachment(id));
      } catch (_) {
        return null;
      }
    });
  }

  /// Clan of each person (first "Клан" they are in) and its colour.
  Map<String, (Node, Color)> _clans(Vault v, KinGraph g) {
    final clanOf = <String, Node>{};
    for (final id in g.nodes.keys) {
      final n = g.nodes[id]!;
      for (final r in v.relationsOf(n)) {
        if ((r.kind.id == 'member' || r.kind.id == 'leads') &&
            r.other.str('kind') == 'Клан') {
          clanOf[id] = r.other;
          break;
        }
      }
    }
    final ids = {for (final c in clanOf.values) c.id}.toList()..sort();
    return {
      for (final e in clanOf.entries)
        e.key: (
          e.value,
          clanColors[ids.indexOf(e.value.id) % clanColors.length],
        ),
    };
  }

  void _fit(TreeLayout t, String? focus) {
    if (_view == Size.zero) return;
    final scale = math
        .min(_view.width / t.width, _view.height / t.height)
        .clamp(0.35, 1.0);
    final s = t.slotOf(focus ?? '');
    double dx, dy;
    if (s != null &&
        (t.width * scale > _view.width || t.height * scale > _view.height)) {
      dx = _view.width / 2 - s.cx * scale;
      dy = _view.height / 3 - (s.y + TreeMetrics.nodeH / 2) * scale;
    } else {
      dx = (_view.width - t.width * scale) / 2;
      dy = math.max(0, (_view.height - t.height * scale) / 2);
    }
    _ctrl.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _center(TreeLayout t, String id) {
    final s = t.slotOf(id);
    if (s == null) return;
    final scale = _ctrl.value.getMaxScaleOnAxis();
    _ctrl.value = Matrix4.identity()
      ..translateByDouble(
        _view.width / 2 - s.cx * scale,
        _view.height / 3 - (s.y + TreeMetrics.nodeH / 2) * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final g = KinGraph.of(vault, kind: _kind);
        final family = _kind == TreeKind.family;
        if (_focus != null && !g.has(_focus!)) {
          // Not in this tree (yet): the tree of the first family.
          _root = null;
        }
        final roots = g.roots();
        final root = _root != null && g.has(_root!)
            ? _root!
            : _focus != null && g.has(_focus!)
            ? g.rootOf(_focus!)
            : roots.firstOrNull;
        final focusNode = vault.get(_focus);
        if (root == null) {
          return Scaffold(
            appBar: AppBar(title: Text(family ? 'Семейное древо' : 'Учителя')),
            body: _Empty(
              family: family,
              node: focusNode,
              onAdd: focusNode == null
                  ? null
                  : (type) => addRelationFlow(context, focusNode, type: type),
            ),
          );
        }
        final mine = _mine(g);
        final t = _layout(g, root);
        final clans = _clans(vault, g);
        if (!_fitted && _view != Size.zero) {
          _fitted = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _fit(t, _focus);
          });
        }
        // What the tree of one person leaves out is said, not just left out.
        final side = mine ? sideKin(g, _focus!).length : 0;
        final whole = !family || _focus == null
            ? null
            : mine
            ? layoutTree(g, g.rootOf(_focus!)).slots
                  .where((s) => !s.unknown && t.slotOf(s.id) == null)
                  .map((s) => s.id)
                  .toSet()
                  .length
            : 0;
        final rootName = mine
            ? g.nodes[_focus]?.displayTitle
            : root.startsWith(unknownPrefix)
            ? g.nodes[root.substring(unknownPrefix.length)]?.displayTitle
            : g.nodes[root]?.displayTitle;
        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(family ? 'Семейное древо' : 'Учителя и ученики'),
                Text(
                  'от: ${rootName ?? '?'} · поколений: ${t.generations}',
                  style: TextStyle(fontSize: 12, color: NColors.textDim),
                ),
              ],
            ),
            actions: [
              IconButton(
                key: const Key('treeKind'),
                tooltip: family ? 'Учителя и ученики' : 'Семья',
                icon: Icon(family ? Icons.school : Icons.family_restroom),
                onPressed: () => setState(() {
                  _kind = family ? TreeKind.mentor : TreeKind.family;
                  _root = null;
                  _folded.clear();
                  _fitted = false;
                }),
              ),
              IconButton(
                key: const Key('treeSearch'),
                tooltip: 'Найти на древе',
                icon: const Icon(Icons.search),
                onPressed: () => _search(g, t),
              ),
              PopupMenuButton<String>(
                key: const Key('treeMenu'),
                onSelected: (v) => switch (v) {
                  'roots' => _pickRoot(g, roots),
                  'fit' => _fit(t, null),
                  'image' => _export(),
                  'expand' => setState(_folded.clear),
                  _ => null,
                },
                itemBuilder: (_) => [
                  if (roots.length > 1)
                    PopupMenuItem(
                      key: const Key('treeRoots'),
                      value: 'roots',
                      child: Text(
                        family
                            ? 'Другие семьи (${roots.length})'
                            : 'Другие школы (${roots.length})',
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'fit',
                    child: Text('Показать всё'),
                  ),
                  if (_folded.isNotEmpty)
                    const PopupMenuItem(
                      value: 'expand',
                      child: Text('Развернуть все ветки'),
                    ),
                  const PopupMenuItem(
                    key: Key('treeImage'),
                    value: 'image',
                    child: Text('Картинкой…'),
                  ),
                ],
              ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, box) {
              final size = Size(box.maxWidth, box.maxHeight);
              if (size != _view) {
                _view = size;
                if (!_fitted) {
                  _fitted = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _fit(t, _focus);
                  });
                }
              }
              return Stack(
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0, -0.6),
                          radius: 1.3,
                          colors: [
                            Color.lerp(NColors.panel, context.accent, 0.06)!,
                            NColors.background,
                          ],
                        ),
                      ),
                    ),
                  ),
                  InteractiveViewer(
                    key: const Key('treeView'),
                    transformationController: _ctrl,
                    constrained: false,
                    minScale: 0.15,
                    maxScale: 2.5,
                    boundaryMargin: const EdgeInsets.all(600),
                    child: RepaintBoundary(
                      key: _boundary,
                      child: _TreeCanvas(
                        layout: t,
                        graph: g,
                        clans: clans,
                        focus: _focus,
                        family: family,
                        photo: (n) => _photo(vault, n),
                        onTap: (id) => _nodeMenu(g, t, id),
                        onLongPress: (id) => _foldable(g, id)
                            ? setState(() {
                                if (!_folded.remove(id)) _folded.add(id);
                              })
                            : showSnack(
                                context,
                                'Ветви предков сворачиваются в «Весь род»',
                              ),
                      ),
                    ),
                  ),
                  if (_busy)
                    const Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(),
                    ),
                  if (side > 0 || (whole ?? 0) > 0 || whole == 0 && !mine)
                    Positioned(
                      left: 8,
                      top: 8,
                      right: 8,
                      child: Wrap(
                        spacing: 8,
                        children: [
                          if (side > 0)
                            FilterChip(
                              key: const Key('treeSideKin'),
                              label: Text('Братья, сёстры, дяди, тёти · $side'),
                              selected: _kin,
                              onSelected: (on) => setState(() {
                                _kin = on;
                                _fitted = false;
                              }),
                            ),
                          FilterChip(
                            key: const Key('treeWhole'),
                            label: const Text('Весь род'),
                            selected: !mine,
                            onSelected: (on) => setState(() {
                              _root = on ? g.rootOf(_focus!) : null;
                              _fitted = false;
                            }),
                          ),
                        ],
                      ),
                    ),
                  if (clans.isNotEmpty)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      right: 156,
                      child: _Legend(clans: clans),
                    ),
                  if (t.width > _view.width || t.height > _view.height)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: _MiniMap(
                        layout: t,
                        clans: clans,
                        ctrl: _ctrl,
                        view: _view,
                        focus: _focus,
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  /// The tree of the one it was opened for, not of a whole family.
  bool _mine(KinGraph g) =>
      _kind == TreeKind.family &&
      _root == null &&
      _focus != null &&
      g.has(_focus!);

  TreeLayout _layout(KinGraph g, String root) => layoutTree(
    g,
    root,
    folded: _folded,
    focus: _mine(g) ? _focus : null,
    kin: _kin,
  );

  Future<void> _search(KinGraph g, TreeLayout t) async {
    final vault = context.vault;
    final n = await showDialog<Node>(
      context: context,
      builder: (_) => NotePickerDialog(
        vault: vault,
        exclude: '',
        hint: 'Кого найти на древе?',
        filter: (n) => g.has(n.id),
      ),
    );
    if (n == null || !mounted) return;
    setState(() {
      _focus = n.id;
      if (_mine(g)) {
        _fitted = false;
      } else if (t.slotOf(n.id) == null) {
        _root = g.rootOf(n.id);
        _fitted = false;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final g2 = KinGraph.of(vault, kind: _kind);
      _center(_layout(g2, _root ?? g2.rootOf(n.id)), n.id);
    });
  }

  Future<void> _pickRoot(KinGraph g, List<String> roots) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final id in roots)
                ListTile(
                  key: Key('treeRoot_$id'),
                  leading: const Icon(Icons.account_tree),
                  title: Text(g.nodes[id]?.displayTitle ?? '?'),
                  subtitle: Text('потомков: ${g.descendants(id)}'),
                  onTap: () => Navigator.pop(c, id),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      _root = r;
      _focus = r;
      _folded.clear();
      _fitted = false;
    });
  }

  Future<void> _nodeMenu(KinGraph g, TreeLayout t, String id) async {
    final vault = context.vault;
    if (id.startsWith(unknownPrefix)) {
      final child = vault.get(id.substring(unknownPrefix.length));
      if (child != null) {
        await addRelationFlow(context, child, type: 'parent');
      }
      return;
    }
    final n = vault.get(id);
    if (n == null) return;
    final family = _kind == TreeKind.family;
    final focus = _focus != null && _focus != id && g.has(_focus!)
        ? _focus
        : null;
    final path = focus == null ? null : kinPath(g, focus, id);
    final term = path == null ? null : kinTerm(g, focus!, path);
    final ownFamily = family && g.parentsOf(id).isNotEmpty
        ? g.rootOf(id)
        : null;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  n.displayTitle,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: path == null || path.isEmpty
                    ? null
                    : Text(
                        '${term == null ? '' : 'Для «${g.nodes[focus]!.displayTitle}»: $term\n'}'
                        '${kinChain(g, focus!, path)}',
                        key: const Key('treeKin'),
                      ),
              ),
              ListTile(
                key: const Key('treeOpen'),
                leading: const Icon(Icons.open_in_new),
                title: const Text('Открыть карточку'),
                onTap: () => Navigator.pop(c, 'open'),
              ),
              if (_focus != id)
                ListTile(
                  key: const Key('treeFocus'),
                  leading: const Icon(Icons.center_focus_strong),
                  title: const Text('Считать родство отсюда'),
                  onTap: () => Navigator.pop(c, 'focus'),
                ),
              ListTile(
                key: const Key('treeKinOf'),
                leading: const Icon(Icons.alt_route),
                title: const Text('Кем приходится…'),
                onTap: () => Navigator.pop(c, 'kin'),
              ),
              if (ownFamily != null && ownFamily != _root)
                ListTile(
                  key: const Key('treeOwnFamily'),
                  leading: const Icon(Icons.north),
                  title: Text(
                    'Древо его семьи (от «${g.nodes[ownFamily]?.displayTitle}»)',
                  ),
                  onTap: () => Navigator.pop(c, 'reroot'),
                ),
              if (g.childrenOf(id).isNotEmpty && _foldable(g, id))
                ListTile(
                  key: const Key('treeFold'),
                  leading: Icon(
                    _folded.contains(id)
                        ? Icons.unfold_more
                        : Icons.unfold_less,
                  ),
                  title: Text(
                    _folded.contains(id)
                        ? 'Развернуть ветку'
                        : 'Свернуть ветку (${g.descendants(id)})',
                  ),
                  onTap: () => Navigator.pop(c, 'fold'),
                ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final (key, label)
                        in family
                            ? const [
                                ('child', '+ Ребёнок'),
                                ('children', '+ Несколько детей'),
                                ('spouse', '+ Супруг(а)'),
                                ('parent', '+ Родитель'),
                                ('sibling', '+ Брат / сестра'),
                              ]
                            : const [
                                ('student', '+ Ученик'),
                                ('children', '+ Несколько учеников'),
                                ('mentor', '+ Учитель'),
                              ])
                      ActionChip(
                        key: Key('treeAdd_$key'),
                        label: Text(label),
                        onPressed: () => Navigator.pop(c, 'add:$key'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    switch (r) {
      case 'open':
        await openNode(context, n);
      case 'focus':
        setState(() {
          _focus = id;
          if (_mine(g)) _fitted = false;
        });
      case 'reroot':
        setState(() {
          _root = ownFamily;
          _focus = id;
          _fitted = false;
        });
      case 'fold':
        setState(() {
          if (!_folded.remove(id)) _folded.add(id);
        });
      case 'kin':
        await _kinOf(g, n);
      case 'add:children':
        await _addMany(n, family ? 'child' : 'student');
        _reveal(g, id);
      default:
        if (r.startsWith('add:')) {
          await addRelationFlow(context, n, type: r.substring(4));
          _reveal(g, id);
        }
    }
  }

  /// In the tree of one person only what is below them folds: the way up to
  /// the ancestors is what it is for.
  bool _foldable(KinGraph g, String id) {
    if (!_mine(g)) return true;
    final seen = <String>{};
    final up = [id];
    while (up.isNotEmpty) {
      final x = up.removeLast();
      if (x == _focus) return true;
      if (seen.add(x)) up.addAll(g.parentsOf(x));
    }
    return false;
  }

  /// Someone added to [id] who has no place in the tree of one person: the
  /// tree opens as wide as it takes, or it would seem nobody was added.
  void _reveal(KinGraph before, String id) {
    if (!mounted) return;
    final g = KinGraph.of(context.vault, kind: _kind);
    if (!_mine(g)) return;
    Set<String> near(KinGraph g) => {
      ...g.childrenOf(id),
      ...g.parentsOf(id),
      ...g.spousesOf(id),
      ...g.siblingsOf(id),
    };
    final added = near(g).difference(near(before));
    bool shown() {
      final on = {for (final s in _layout(g, g.rootOf(_focus!)).slots) s.id};
      return on.containsAll(added);
    }

    if (added.isEmpty || shown()) return;
    setState(() {
      if (!_kin) {
        _kin = true;
        if (!shown()) _kin = false;
      }
      if (!_kin) _root = g.rootOf(id);
      _fitted = false;
    });
  }

  Future<void> _kinOf(KinGraph g, Node from) async {
    final vault = context.vault;
    final to = await showDialog<Node>(
      context: context,
      builder: (_) => NotePickerDialog(
        vault: vault,
        exclude: from.id,
        hint: 'Кем приходится «${from.displayTitle}» для…',
        filter: (n) => g.has(n.id),
      ),
    );
    if (to == null || !mounted) return;
    // What [from] is to [to].
    final path = kinPath(g, to.id, from.id);
    final term = path == null ? null : kinTerm(g, to.id, path);
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text('${from.displayTitle} для ${to.displayTitle}'),
        content: Text(
          path == null
              ? 'Не родственники (на древе нет пути между ними)'
              : '${term ?? 'родственник'}\n\n${kinChain(g, to.id, path)}',
          key: const Key('kinResult'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _addMany(Node n, String type) async {
    final vault = context.vault;
    final picked = await pickNotes(
      context,
      vault,
      exclude: n.id,
      kind: PickKind.characters,
      near: n,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    var added = 0;
    for (final c in picked) {
      if (await vault.addRelation(n, type, c) != null) added++;
    }
    if (mounted) showSnack(context, 'Добавлено: $added');
  }

  Future<void> _export() async {
    final services = context.services;
    setState(() => _busy = true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final box =
          _boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final side = math.max(box.size.width, box.size.height);
      final image = await box.toImage(pixelRatio: math.min(2.5, 6000 / side));
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final dir = await services.tempDir();
      final f = File('${dir.path}/notty-tree.png');
      await f.writeAsBytes(png!.buffer.asUint8List());
      await services.shareFile(f);
    } catch (e) {
      if (mounted) showSnack(context, 'Не удалось: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _Empty extends StatelessWidget {
  final bool family;
  final Node? node;
  final void Function(String type)? onAdd;
  const _Empty({required this.family, this.node, this.onAdd});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            family ? Icons.family_restroom : Icons.school,
            size: 56,
            color: NColors.textDim,
          ),
          const SizedBox(height: 12),
          Text(
            family
                ? 'Пока нет ни одной семьи.\nДобавьте персонажу родителей, детей или супруга.'
                : 'Пока нет учителей и учеников.',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim),
          ),
          if (onAdd != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              alignment: WrapAlignment.center,
              children: [
                for (final (k, l)
                    in family
                        ? const [
                            ('parent', '+ Родитель'),
                            ('child', '+ Ребёнок'),
                            ('spouse', '+ Супруг(а)'),
                          ]
                        : const [
                            ('mentor', '+ Учитель'),
                            ('student', '+ Ученик'),
                          ])
                  ActionChip(
                    key: Key('treeAdd_$k'),
                    label: Text(l),
                    onPressed: () => onAdd!(k),
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}

/// The whole tree at full size: lines below, cards above.
class _TreeCanvas extends StatelessWidget {
  final TreeLayout layout;
  final KinGraph graph;
  final Map<String, (Node, Color)> clans;
  final String? focus;
  final bool family;
  final Future<Uint8List?> Function(Node) photo;
  final void Function(String id) onTap;
  final void Function(String id) onLongPress;
  const _TreeCanvas({
    required this.layout,
    required this.graph,
    required this.clans,
    required this.focus,
    required this.family,
    required this.photo,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: layout.width,
      height: layout.height,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _LinesPainter(layout, family, context.accent),
            ),
          ),
          for (final s in layout.slots)
            Positioned(
              left: s.x,
              top: s.y,
              width: TreeMetrics.nodeW,
              height: TreeMetrics.nodeH,
              child: _NodeCard(
                key: Key('tree_${s.id}${s.repeat ? '_again' : ''}'),
                slot: s,
                node: graph.nodes[s.id],
                clan: clans[s.id],
                focused: s.id == focus && !s.repeat,
                family: family,
                photo: photo,
                onTap: () => onTap(s.id),
                onLongPress: () => onLongPress(s.id),
              ),
            ),
        ],
      ),
    );
  }
}

class _NodeCard extends StatelessWidget {
  final TreeSlot slot;
  final Node? node;
  final (Node, Color)? clan;
  final bool focused;
  final bool family;
  final Future<Uint8List?> Function(Node) photo;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  const _NodeCard({
    super.key,
    required this.slot,
    required this.node,
    required this.clan,
    required this.focused,
    required this.family,
    required this.photo,
    required this.onTap,
    required this.onLongPress,
  });

  String _subtitle() {
    final n = node;
    if (slot.unknown) return 'не указан';
    if (n == null) return '';
    if (slot.repeat) return 'есть ещё на древе';
    final parts = [
      if (n.str('role').isNotEmpty && n.str('role') != 'Второстепенный')
        n.str('role'),
      if (clan != null) clan!.$1.displayTitle,
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final accent = context.accent;
    final color = clan?.$2 ?? (slot.unknown ? NColors.textDim : accent);
    final n = node;
    final name = slot.unknown ? '?' : (n?.displayTitle ?? '?');
    final dim = slot.repeat || slot.unknown;
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Opacity(
        opacity: dim ? 0.6 : 1,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.lerp(NColors.panelLight, color, 0.16)!,
                NColors.panel,
              ],
            ),
            border: Border.all(
              color: focused ? accent : color.withValues(alpha: 0.75),
              width: focused ? 2.5 : 1.4,
            ),
            boxShadow: [
              BoxShadow(
                color: (focused ? accent : Colors.black).withValues(
                  alpha: focused ? 0.45 : 0.35,
                ),
                blurRadius: focused ? 18 : 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
                child: Column(
                  // As wide as the card, or a short name sits to the left.
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: _Avatar(
                        node: slot.unknown ? null : n,
                        color: color,
                        photo: photo,
                        name: name,
                      ),
                    ),
                    const SizedBox(height: 6),
                    // Flexible so a long name or a large font size clips with
                    // an ellipsis instead of overflowing the fixed-height card.
                    Flexible(
                      flex: 3,
                      child: Text(
                        name,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          height: 1.15,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Flexible(
                      child: Text(
                        _subtitle(),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: NColors.textDim,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (slot.inLaw && family)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Tooltip(
                    message: 'Есть своя семья на древе',
                    child: Icon(Icons.north, size: 14, color: color),
                  ),
                ),
              if (genderOf(n) != null && !slot.unknown)
                Positioned(
                  top: 4,
                  left: 6,
                  child: Icon(
                    genderOf(n)! ? Icons.male : Icons.female,
                    size: 14,
                    color: genderOf(n)!
                        ? const Color(0xFF64B5F6)
                        : const Color(0xFFF48FB1),
                  ),
                ),
              if (slot.folded > 0)
                Positioned(
                  bottom: -1,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      key: Key('treeFolded_${slot.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '+${slot.folded}',
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final Node? node;
  final Color color;
  final String name;
  final Future<Uint8List?> Function(Node) photo;
  const _Avatar({
    required this.node,
    required this.color,
    required this.photo,
    required this.name,
  });

  @override
  Widget build(BuildContext context) {
    const d = 62.0;
    Widget letters() => Container(
      width: d,
      height: d,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [color.withValues(alpha: 0.9), color.withValues(alpha: 0.45)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Text(
        node == null
            ? '?'
            : name
                  .split(RegExp(r'\s+'))
                  .where((w) => w.isNotEmpty)
                  .take(2)
                  .map((w) => w.characters.first.toUpperCase())
                  .join(),
        style: const TextStyle(
          color: Colors.black,
          fontSize: 22,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final n = node;
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: n == null || n.data['photoId'] == null
          ? letters()
          : FutureBuilder<Uint8List?>(
              future: photo(n),
              builder: (_, s) => s.data == null
                  ? letters()
                  : ClipOval(
                      child: pictureOf(
                        s.data!,
                        width: d,
                        height: d,
                        fit: BoxFit.cover,
                        cacheWidth: 200,
                        gaplessPlayback: true,
                      ),
                    ),
            ),
    );
  }
}

class _LinesPainter extends CustomPainter {
  final TreeLayout t;
  final bool family;
  final Color accent;
  _LinesPainter(this.t, this.family, this.accent);

  static const spouseColor = Color(0xFFF48FB1);
  static const childColor = Color(0xFF9FB3C8);
  static const sourceColor = Color(0xFFFFB74D);

  void _dashed(Canvas c, Path p, Paint paint) {
    for (final m in p.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        c.drawPath(m.extractPath(d, math.min(d + 7, m.length)), paint);
        d += 12;
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Generation bands.
    final band = Paint()..color = Colors.white.withValues(alpha: 0.025);
    final label = TextPainter(textDirection: TextDirection.ltr);
    for (var g = 0; g < t.generations; g++) {
      final y =
          TreeMetrics.margin + g * (TreeMetrics.nodeH + TreeMetrics.genGap);
      if (g.isEven) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              8,
              y - TreeMetrics.genGap / 4,
              size.width - 16,
              TreeMetrics.nodeH + TreeMetrics.genGap / 2,
            ),
            const Radius.circular(20),
          ),
          band,
        );
      }
      label.text = TextSpan(
        text: _roman(g + 1),
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.28),
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      );
      label.layout();
      label.paint(
        canvas,
        Offset(16, y + TreeMetrics.nodeH / 2 - label.height / 2),
      );
    }

    for (final l in t.lines) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = l.kind == TreeLineKind.spouse ? 2.6 : 2
        ..color = (l.source?.isNotEmpty ?? false)
            ? sourceColor
            : l.kind == TreeLineKind.spouse
            ? spouseColor
            : (family ? childColor : accent.withValues(alpha: 0.8));
      final p = Path();
      if (l.kind == TreeLineKind.spouse) {
        if (l.barY == 0) {
          p
            ..moveTo(l.x1, l.y1)
            ..lineTo(l.x2, l.y2);
        } else {
          // Over the cards between.
          p
            ..moveTo(l.x1, l.y1)
            ..lineTo(l.x1, l.barY + 10)
            ..quadraticBezierTo(
              l.x1,
              l.barY,
              l.x1 + 10 * (l.x2 > l.x1 ? 1 : -1),
              l.barY,
            )
            ..lineTo(l.x2 - 10 * (l.x2 > l.x1 ? 1 : -1), l.barY)
            ..quadraticBezierTo(l.x2, l.barY, l.x2, l.barY + 10)
            ..lineTo(l.x2, l.y2);
        }
      } else {
        const r = 10.0;
        final dir = (l.x2 - l.x1).sign;
        p.moveTo(l.x1, l.y1);
        if ((l.x2 - l.x1).abs() < 2 * r) {
          p.lineTo(l.x1, l.barY);
          p.lineTo(l.x2, l.barY);
          p.lineTo(l.x2, l.y2);
        } else {
          p
            ..lineTo(l.x1, l.barY - r)
            ..quadraticBezierTo(l.x1, l.barY, l.x1 + dir * r, l.barY)
            ..lineTo(l.x2 - dir * r, l.barY)
            ..quadraticBezierTo(l.x2, l.barY, l.x2, l.barY + r)
            ..lineTo(l.x2, l.y2);
        }
      }
      if (l.dashed) {
        _dashed(canvas, p, paint);
      } else {
        canvas.drawPath(p, paint);
      }
      if (l.kind == TreeLineKind.spouse && l.barY == 0 && !l.dashed) {
        // A small ring in the middle of a marriage.
        canvas.drawCircle(
          Offset((l.x1 + l.x2) / 2, l.y1),
          4.5,
          Paint()..color = spouseColor,
        );
      }
    }
  }

  static String _roman(int n) {
    const v = [10, 9, 5, 4, 1];
    const s = ['X', 'IX', 'V', 'IV', 'I'];
    final b = StringBuffer();
    for (var i = 0; i < v.length; i++) {
      while (n >= v[i]) {
        b.write(s[i]);
        n -= v[i];
      }
    }
    return b.toString();
  }

  @override
  bool shouldRepaint(_LinesPainter old) =>
      old.t != t || old.family != family || old.accent != accent;
}

class _Legend extends StatelessWidget {
  final Map<String, (Node, Color)> clans;
  const _Legend({required this.clans});

  @override
  Widget build(BuildContext context) {
    final seen = <String, (Node, Color)>{};
    for (final c in clans.values) {
      seen[c.$1.id] = c;
    }
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final (clan, color) in seen.values)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: NColors.panel.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: color),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(clan.displayTitle, style: const TextStyle(fontSize: 11)),
              ],
            ),
          ),
      ],
    );
  }
}

/// The whole tree small, with the part on screen framed; a tap moves there.
class _MiniMap extends StatelessWidget {
  final TreeLayout layout;
  final Map<String, (Node, Color)> clans;
  final TransformationController ctrl;
  final Size view;
  final String? focus;
  const _MiniMap({
    required this.layout,
    required this.clans,
    required this.ctrl,
    required this.view,
    required this.focus,
  });

  static const maxW = 140.0, maxH = 96.0;

  @override
  Widget build(BuildContext context) {
    final k = math.min(maxW / layout.width, maxH / layout.height);
    final size = Size(layout.width * k, layout.height * k);
    void jump(Offset p) {
      final scale = ctrl.value.getMaxScaleOnAxis();
      final x = p.dx / k, y = p.dy / k;
      ctrl.value = Matrix4.identity()
        ..translateByDouble(
          view.width / 2 - x * scale,
          view.height / 2 - y * scale,
          0,
          1,
        )
        ..scaleByDouble(scale, scale, 1, 1);
    }

    return GestureDetector(
      key: const Key('treeMiniMap'),
      onTapDown: (d) => jump(d.localPosition),
      onPanUpdate: (d) => jump(d.localPosition),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: NColors.panel.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: NColors.border),
        ),
        child: AnimatedBuilder(
          animation: ctrl,
          builder: (context, _) => CustomPaint(
            size: size,
            painter: _MiniPainter(
              layout,
              clans,
              k,
              ctrl.value,
              view,
              focus,
              context.accent,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniPainter extends CustomPainter {
  final TreeLayout t;
  final Map<String, (Node, Color)> clans;
  final double k;
  final Matrix4 m;
  final Size view;
  final String? focus;
  final Color accent;
  _MiniPainter(
    this.t,
    this.clans,
    this.k,
    this.m,
    this.view,
    this.focus,
    this.accent,
  );

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in t.slots) {
      final paint = Paint()
        ..color = s.id == focus
            ? accent
            : (clans[s.id]?.$2 ?? Colors.white54).withValues(alpha: 0.8);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            s.x * k,
            s.y * k,
            math.max(2, TreeMetrics.nodeW * k),
            math.max(2, TreeMetrics.nodeH * k),
          ),
          const Radius.circular(1.5),
        ),
        paint,
      );
    }
    // The part on screen.
    final inv = Matrix4.inverted(m);
    final tl = MatrixUtils.transformPoint(inv, Offset.zero);
    final br = MatrixUtils.transformPoint(inv, Offset(view.width, view.height));
    canvas.drawRect(
      Rect.fromPoints(tl * k, br * k).intersect(Offset.zero & size),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = accent,
    );
  }

  @override
  bool shouldRepaint(_MiniPainter old) => true;
}
