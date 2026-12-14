import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/orgs.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import 'item_tile.dart' show CoverIcon;

/// A round picture of a character (or its sheet when it has none).
class OrgAvatar extends StatelessWidget {
  final Node node;
  final Vault vault;
  final double size;
  const OrgAvatar({
    super.key,
    required this.node,
    required this.vault,
    this.size = 36,
  });

  @override
  Widget build(BuildContext context) => ClipOval(
    child: SizedBox(
      width: size,
      height: size,
      child: FittedBox(
        fit: BoxFit.cover,
        child: CoverIcon(node: node, vault: vault),
      ),
    ),
  );
}

/// Who to show on an organisation's "folder": the heads first, then the
/// rest and those of its subdivisions; nobody from the past.
List<Node> orgFaces(OrgIndex index, Node g, {int count = 4}) {
  final out = <Node>[];
  final seen = <String>{};
  void walk(Node x, int depth) {
    if (out.length >= count || depth > 20) return;
    for (final m in index.membersOf(x)) {
      if (m.former || !seen.add(m.member.id)) continue;
      out.add(m.member);
      if (out.length >= count) return;
    }
    for (final c in index.childrenOf(x)) {
      walk(c, depth + 1);
    }
  }

  walk(g, 0);
  return out;
}

/// A few faces on top of each other, and "+N" for the rest.
class OrgFaces extends StatelessWidget {
  final List<Node> faces;
  final int total;
  final Vault vault;
  final double size;
  const OrgFaces({
    super.key,
    required this.faces,
    required this.total,
    required this.vault,
    this.size = 24,
  });

  @override
  Widget build(BuildContext context) {
    if (faces.isEmpty) return const SizedBox.shrink();
    final step = size * 0.68;
    final more = total - faces.length;
    return SizedBox(
      height: size,
      width: step * (faces.length - 1) + size + (more > 0 ? 30 : 0),
      child: Stack(
        children: [
          for (var i = 0; i < faces.length; i++)
            Positioned(
              left: step * i,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: NColors.panel, width: 1.5),
                ),
                child: OrgAvatar(node: faces[i], vault: vault, size: size - 3),
              ),
            ),
          if (more > 0)
            Positioned(
              left: step * (faces.length - 1) + size + 3,
              top: 0,
              bottom: 0,
              child: Center(
                child: Text(
                  '+$more',
                  style: TextStyle(fontSize: 11, color: NColors.textDim),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// An organisation shown like a folder: name, how many are inside (with
/// its subdivisions), a few faces.
class OrgFolderCard extends StatelessWidget {
  final Node group;
  final OrgIndex index;
  final Vault vault;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const OrgFolderCard({
    super.key,
    required this.group,
    required this.index,
    required this.vault,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final total = index.allMemberIds(group).length;
    final subs = index.childrenOf(group).length;
    final line = [
      if (total > 0) '$total ${_people(total)}',
      if (subs > 0) 'подразделений: $subs',
    ].join(' · ');
    return Material(
      color: NColors.panelLight,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: Key('orgCard_${group.id}'),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              const Icon(Icons.folder_shared, color: NColors.yellow, size: 30),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (line.isNotEmpty)
                      Text(
                        line,
                        style: TextStyle(fontSize: 11, color: NColors.textDim),
                      ),
                  ],
                ),
              ),
              OrgFaces(
                faces: orgFaces(index, group, count: 3),
                total: total,
                vault: vault,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _people(int n) {
  final d = n % 10, h = n % 100;
  if (d == 1 && h != 11) return 'участник';
  if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return 'участника';
  return 'участников';
}

/// Characters of a work laid out by organisation, like nested folders:
/// "Готей 13 › 11 отряд › Кэмпачи (капитан), Ячиру (лейтенант)…", and
/// at the end those in none.
class OrgTree extends StatefulWidget {
  final List<Node> groups;
  final List<Node> characters;
  final OrgIndex index;

  /// Which folders were open, kept while the app runs.
  final String memoryKey;
  const OrgTree({
    super.key,
    required this.groups,
    required this.characters,
    required this.index,
    required this.memoryKey,
  });

  static final Map<String, Set<String>> _remembered = {};

  @override
  State<OrgTree> createState() => _OrgTreeState();
}

class _OrgTreeState extends State<OrgTree> {
  late final Set<String> _open = OrgTree._remembered.putIfAbsent(
    widget.memoryKey,
    () => {
      // A small tree opens whole; a bigger one its top when it is narrow;
      // a big one stays closed.
      if (widget.groups.length <= 4)
        for (final g in widget.groups) g.id
      else if (widget.index.tops(widget.groups).length <= 2)
        for (final t in widget.index.tops(widget.groups)) t.id,
    },
  );

  void _toggle(String id) => setState(() {
    if (!_open.remove(id)) _open.add(id);
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final index = widget.index;
    final ids = {for (final g in widget.groups) g.id};
    final free = [
      for (final c in widget.characters)
        if (!index.inAny(c)) c,
    ];

    Widget memberTile(
      Node m,
      String caption, {
      bool head = false,
      bool dim = false,
    }) => Opacity(
      opacity: dim ? 0.5 : 1,
      child: SizedBox(
        width: 76,
        child: InkWell(
          key: Key('orgMember_${m.id}'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => openNode(context, m),
          child: Column(
            children: [
              const SizedBox(height: 2),
              OrgAvatar(node: m, vault: vault, size: 50),
              const SizedBox(height: 2),
              Text(
                m.displayTitle,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5),
              ),
              if (caption.isNotEmpty)
                Text(
                  caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: head ? NColors.yellow : NColors.textDim,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    Widget strip(List<Widget> tiles) => SizedBox(
      height: 100,
      child: ListView(scrollDirection: Axis.horizontal, children: tiles),
    );

    Widget header({
      required Key key,
      required String id,
      required double indent,
      required Widget icon,
      required String name,
      required int count,
      List<Node> faces = const [],
      VoidCallback? onOpen,
      Key? openKey,
    }) {
      final open = _open.contains(id);
      return InkWell(
        key: key,
        onTap: () => _toggle(id),
        child: Padding(
          padding: EdgeInsets.only(left: indent, top: 2, bottom: 2),
          child: Row(
            children: [
              Icon(
                open ? Icons.expand_more : Icons.chevron_right,
                size: 20,
                color: NColors.textDim,
              ),
              icon,
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(
                  '$count',
                  style: TextStyle(fontSize: 12, color: NColors.textDim),
                ),
              ),
              const Spacer(),
              if (!open)
                OrgFaces(faces: faces, total: faces.length, vault: vault),
              if (onOpen != null)
                IconButton(
                  key: openKey,
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Открыть',
                  icon: const Icon(Icons.open_in_new, size: 18),
                  onPressed: onOpen,
                ),
            ],
          ),
        ),
      );
    }

    final rows = <Widget>[];
    void org(Node g, int depth) {
      if (depth > 20) return;
      final indent = depth * 14.0;
      rows.add(
        header(
          key: Key('orgRow_${g.id}'),
          id: g.id,
          indent: indent,
          icon: const Icon(
            Icons.folder_shared,
            color: NColors.yellow,
            size: 22,
          ),
          name: g.displayTitle,
          count: index.allMemberIds(g).length,
          faces: orgFaces(index, g, count: 3),
          onOpen: () => openNode(context, g),
          openKey: Key('orgOpen_${g.id}'),
        ),
      );
      if (!_open.contains(g.id)) return;
      for (final c in index.childrenOf(g)) {
        if (ids.contains(c.id)) org(c, depth + 1);
      }
      final members = index.membersOf(g);
      if (members.isNotEmpty) {
        rows.add(
          Padding(
            padding: EdgeInsets.only(left: indent + 20),
            child: strip([
              for (final m in members)
                memberTile(
                  m.member,
                  m.label,
                  head: !m.former && rankOf(m) < 2,
                  dim: m.former,
                ),
            ]),
          ),
        );
      }
    }

    for (final t in index.tops(widget.groups)) {
      org(t, 0);
    }
    if (free.isNotEmpty) {
      rows.add(
        header(
          key: const Key('orgNone'),
          id: '',
          indent: 0,
          icon: Icon(Icons.person_outline, color: NColors.textDim, size: 22),
          name: 'Без организации',
          count: free.length,
          faces: free.take(3).toList(),
        ),
      );
      if (_open.contains('')) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(left: 20),
            child: strip([for (final c in free) memberTile(c, '')]),
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}
