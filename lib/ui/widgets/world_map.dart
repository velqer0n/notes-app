import 'package:material_ui/material_ui.dart';

import '../../core/image_size.dart';
import '../../data/models.dart';
import '../../data/world_map.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show openNode;
import '../theme.dart';
import 'attachments_view.dart';
import 'item_icon.dart' show templateColor;
import 'gone_page.dart';

/// Picks the picture of map [node] (and remembers its proportions).
Future<bool> pickMapImage(BuildContext context, Node node) async {
  final vault = context.vault;
  final services = context.services;
  final pick = await chooseImageSource(context);
  if (pick == null) return false;
  final files = await pickImagesFor(services, pick);
  if (files.isEmpty) return false;
  final f = files.first;
  final size = imageSize(await f.readAsBytes());
  final old = node.mapImage;
  final a = await vault.addFileAttachment(
    node,
    f,
    kind: AttachmentKind.image,
    name: 'Карта',
  );
  await services.discardPicked(f);
  node.data['mapImage'] = a.id;
  if (size != null && size.$1 > 0 && size.$2 > 0) {
    node.data['mapRatio'] = size.$1 / size.$2;
  }
  await vault.save(node);
  if (old != null && old != a.id) await vault.removeAttachment(node, old);
  return true;
}

Color pinColor(Node? target) =>
    target == null ? const Color(0xFFFFD54F) : templateColor(target);

/// The map picture with its marks. [scale] keeps marks the same size on
/// screen while the picture is zoomed.
class MapCanvas extends StatelessWidget {
  final Node node;
  final double scale;
  final bool editing;
  final bool showLabels;
  final String? highlight;
  final void Function(Offset at)? onTapEmpty;
  final void Function(MapPin p)? onTapPin;
  final void Function(MapPin p, Offset at)? onMovePin;
  final VoidCallback? onMoveEnd;
  const MapCanvas({
    super.key,
    required this.node,
    this.scale = 1,
    this.editing = false,
    this.showLabels = true,
    this.highlight,
    this.onTapEmpty,
    this.onTapPin,
    this.onMovePin,
    this.onMoveEnd,
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final img = node.mapImage;
    return AspectRatio(
      aspectRatio: node.mapRatio,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth, h = box.maxHeight;
          Offset rel(Offset local) => Offset(
            (local.dx / w).clamp(0.0, 1.0),
            (local.dy / h).clamp(0.0, 1.0),
          );
          final k = 1 / scale;
          return GestureDetector(
            key: const Key('mapCanvas'),
            behavior: HitTestBehavior.opaque,
            onTapUp: onTapEmpty == null
                ? null
                : (d) => onTapEmpty!(rel(d.localPosition)),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: img == null
                      ? Container(color: NColors.panel)
                      : EncryptedImage(
                          attachmentId: img,
                          fit: BoxFit.fill,
                          cacheWidth: 2400,
                        ),
                ),
                for (final p in node.pins)
                  Positioned(
                    left: p.x * w - 60 * k,
                    top: p.y * h - 34 * k,
                    width: 120 * k,
                    child: Transform.scale(
                      scale: k,
                      alignment: Alignment.topCenter,
                      child: _Pin(
                        pin: p,
                        target: vault.get(p.target),
                        showLabel: showLabels,
                        lit: p.id == highlight,
                        editing: editing,
                        onTap: onTapPin == null ? null : () => onTapPin!(p),
                        onMove: onMovePin == null
                            ? null
                            : (global) {
                                final rb =
                                    context.findRenderObject() as RenderBox?;
                                if (rb == null) return;
                                final l = rb.globalToLocal(global);
                                // The point of the pin sits 34 px above
                                // the finger's anchor.
                                onMovePin!(p, rel(l));
                              },
                        onMoveEnd: onMoveEnd,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Pin extends StatelessWidget {
  final MapPin pin;
  final Node? target;
  final bool showLabel, lit, editing;
  final VoidCallback? onTap;
  final void Function(Offset global)? onMove;
  final VoidCallback? onMoveEnd;
  const _Pin({
    required this.pin,
    required this.target,
    required this.showLabel,
    required this.lit,
    required this.editing,
    this.onTap,
    this.onMove,
    this.onMoveEnd,
  });

  @override
  Widget build(BuildContext context) {
    final c = pinColor(target);
    final title = pinTitle(pin, target);
    return GestureDetector(
      key: Key('pin_$title'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onPanUpdate: editing && onMove != null
          ? (d) => onMove!(d.globalPosition + const Offset(0, 17))
          : null,
      onPanEnd: editing ? (_) => onMoveEnd?.call() : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.location_on,
            size: lit ? 40 : 34,
            color: c,
            shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
          ),
          if (showLabel || lit)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(6),
                border: lit ? Border.all(color: c) : null,
              ),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}

/// In the editor of a map note: the picture (tap = full screen) and how
/// many marks it has.
class MapBody extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const MapBody({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (node.mapImage == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: OutlinedButton.icon(
          key: const Key('mapPick'),
          onPressed: () async {
            if (await pickMapImage(context, node)) onChanged();
          },
          icon: const Icon(Icons.add_photo_alternate),
          label: const Text('Выбрать картинку карты'),
        ),
      );
    }
    final n = node.pins.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            children: [
              MapCanvas(node: node, showLabels: n <= 12),
              Positioned.fill(
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const Key('mapOpen'),
                    onTap: () => openMap(context, node),
                  ),
                ),
              ),
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                n == 0
                    ? 'Откройте карту и нажмите ✎, чтобы ставить метки'
                    : 'Меток: $n · нажмите, чтобы открыть',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ),
            if (!viewMode)
              TextButton(
                key: const Key('mapReplace'),
                onPressed: () async {
                  if (await pickMapImage(context, node)) onChanged();
                },
                child: const Text('Сменить картинку'),
              ),
          ],
        ),
      ],
    );
  }
}

Future<void> openMap(BuildContext context, Node map, {String? focus}) =>
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => MapScreen(nodeId: map.id, focus: focus),
      ),
    );

/// The map full screen: zoom with two fingers, tap a mark to open its
/// note; in ✎ mode tap anywhere to add a mark, drag marks to move them.
class MapScreen extends StatefulWidget {
  final String nodeId;
  final String? focus;
  const MapScreen({super.key, required this.nodeId, this.focus});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _tc = TransformationController();
  bool _editing = false;
  double _scale = 1;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tc.addListener(() {
      final s = _tc.value.getMaxScaleOnAxis();
      if ((s - _scale).abs() > 0.02) setState(() => _scale = s);
    });
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  Node? get _node => context.vault.get(widget.nodeId);

  Future<void> _save(Node n, List<MapPin> pins) async {
    n.pins = pins;
    setState(() {});
    await context.vault.save(n);
  }

  Future<Node?> _pickNote(Node map) => showDialog<Node>(
    context: context,
    builder: (_) => NotePickerDialog(
      vault: context.vault,
      exclude: map.id,
      hint: 'Локация, персонаж, событие…',
      allowCreate: true,
      createTemplate: 'location',
      createIn: map.parentId,
    ),
  );

  Future<void> _add(Node map, Offset at) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Метка здесь')),
              ListTile(
                key: const Key('pinLink'),
                leading: const Icon(Icons.link),
                title: const Text('Связать с заметкой'),
                subtitle: const Text('Локация, персонаж, событие… или новая'),
                onTap: () => Navigator.pop(c, 'link'),
              ),
              ListTile(
                key: const Key('pinText'),
                leading: const Icon(Icons.short_text),
                title: const Text('Просто подпись'),
                onTap: () => Navigator.pop(c, 'text'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || r == null) return;
    MapPin? p;
    if (r == 'link') {
      final t = await _pickNote(map);
      if (t != null) p = MapPin(x: at.dx, y: at.dy, target: t.id);
    } else {
      final label = await promptText(context, 'Подпись', ok: 'ДОБАВИТЬ');
      if (label != null && label.trim().isNotEmpty) {
        p = MapPin(x: at.dx, y: at.dy, label: label.trim());
      }
    }
    if (p == null || !mounted) return;
    await _save(map, [...map.pins, p]);
  }

  Future<void> _pinActions(Node map, MapPin p) async {
    final vault = context.vault;
    final target = vault.get(p.target);
    if (!_editing) {
      if (target != null) {
        await openNode(context, target);
        if (mounted) setState(() {});
      } else {
        showSnack(context, pinTitle(p, null));
      }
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
              ListTile(title: Text(pinTitle(p, target))),
              if (target != null)
                ListTile(
                  key: const Key('pinOpen'),
                  leading: const Icon(Icons.open_in_new),
                  title: Text('Открыть «${target.displayTitle}»'),
                  onTap: () => Navigator.pop(c, 'open'),
                ),
              ListTile(
                key: const Key('pinRename'),
                leading: const Icon(Icons.edit),
                title: const Text('Подпись'),
                subtitle: Text(
                  p.label.isEmpty ? 'как у заметки' : p.label,
                  style: TextStyle(color: NColors.textDim),
                ),
                onTap: () => Navigator.pop(c, 'rename'),
              ),
              ListTile(
                key: const Key('pinRelink'),
                leading: const Icon(Icons.link),
                title: Text(
                  target == null ? 'Связать с заметкой' : 'Связать с другой',
                ),
                onTap: () => Navigator.pop(c, 'relink'),
              ),
              ListTile(
                key: const Key('pinDelete'),
                leading: Icon(Icons.delete_outline, color: NColors.danger),
                title: const Text('Убрать метку'),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || r == null) return;
    final pins = map.pins;
    final i = pins.indexWhere((x) => x.id == p.id);
    if (i < 0) return;
    switch (r) {
      case 'open':
        await openNode(context, target!);
        if (mounted) setState(() {});
      case 'rename':
        final l = await promptText(
          context,
          'Подпись',
          initial: pins[i].label,
          hint: target == null ? '' : 'пусто = «${target.displayTitle}»',
        );
        if (l == null) return;
        pins[i].label = l.trim();
        await _save(map, pins);
      case 'relink':
        final t = await _pickNote(map);
        if (t == null) return;
        pins[i].target = t.id;
        await _save(map, pins);
      case 'delete':
        pins.removeAt(i);
        await _save(map, pins);
    }
  }

  @override
  Widget build(BuildContext context) {
    final map = _node;
    if (map == null) return const GonePage(leave: false);
    final vault = context.vault;
    final q = _query.toLowerCase();
    final found = q.isEmpty
        ? const <MapPin>[]
        : [
            for (final p in map.pins)
              if (pinTitle(p, vault.get(p.target)).toLowerCase().contains(q)) p,
          ];
    return Scaffold(
      appBar: AppBar(
        title: Text(map.displayTitle),
        actions: [
          IconButton(
            key: const Key('mapEdit'),
            tooltip: _editing ? 'Готово' : 'Ставить и двигать метки',
            isSelected: _editing,
            icon: Icon(_editing ? Icons.check : Icons.edit_location_alt),
            onPressed: () => setState(() => _editing = !_editing),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TextField(
              key: const Key('mapSearch'),
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search),
                hintText: 'Найти на карте',
              ),
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          if (_editing)
            Container(
              width: double.infinity,
              color: NColors.panel,
              padding: const EdgeInsets.all(8),
              child: Text(
                'Нажмите на карту, чтобы поставить метку. Метку можно тащить.',
                textAlign: TextAlign.center,
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ),
          Expanded(
            child: InteractiveViewer(
              transformationController: _tc,
              maxScale: 8,
              minScale: 1,
              panEnabled: true,
              child: Center(
                child: MapCanvas(
                  node: map,
                  scale: _scale,
                  editing: _editing,
                  highlight: found.length == 1
                      ? found.single.id
                      : (q.isEmpty ? widget.focus : null),
                  showLabels: _scale > 1.6 || map.pins.length <= 15,
                  onTapEmpty: _editing ? (at) => _add(map, at) : null,
                  onTapPin: (p) => _pinActions(map, p),
                  onMovePin: (p, at) {
                    final pins = map.pins;
                    final i = pins.indexWhere((x) => x.id == p.id);
                    if (i < 0) return;
                    pins[i]
                      ..x = at.dx
                      ..y = at.dy;
                    map.pins = pins;
                    setState(() {});
                  },
                  onMoveEnd: () => vault.save(map),
                ),
              ),
            ),
          ),
          if (found.length > 1)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  for (final p in found)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        label: Text(pinTitle(p, vault.get(p.target))),
                        onPressed: () => _pinActions(map, p),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// "На карте": chips in a note shown on some map; a tap opens the map
/// with the mark lit.
class OnMapsChips extends StatelessWidget {
  final Node node;
  const OnMapsChips({super.key, required this.node});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final list = mapsShowing(v.all.where((n) => !v.isAgeOut(n)), node.id);
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final (m, p) in list)
            ActionChip(
              key: Key('onMap_${m.id}'),
              avatar: const Icon(Icons.map, size: 16),
              label: Text('На карте «${m.displayTitle}»'),
              onPressed: () => openMap(context, m, focus: p.id),
            ),
        ],
      ),
    );
  }
}
