import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'character_header.dart' show ScoreCard;
import 'episode_grid.dart' show episodeLabel, episodeWord;
import 'photo_gallery.dart' show addGalleryPhoto, openGallery;
import 'star_rating.dart';

/// Top of an event, organisation or technique: picture, chips (kind,
/// title, own ones) and the score in words.
class EntityHeader extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;

  /// Chips after the kind chip.
  final List<Widget> chips;

  /// Under the chips (e.g. the power bar of a technique).
  final Widget? below;

  /// Kind chip look: icon and colour for the current value.
  final IconData Function(String kind)? kindIcon;
  final Color Function(String kind)? kindColor;

  /// What the empty picture asks for: "Кадр", "Эмблема".
  final String photoLabel;
  const EntityHeader({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
    this.chips = const [],
    this.below,
    this.kindIcon,
    this.kindColor,
    this.photoLabel = 'Фото',
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final photo = node.gallery.firstOrNull;
    final kindField = node.template?.fields
        .where((f) => f.key == 'kind')
        .firstOrNull;
    final kind = node.str('kind');
    final source = vault.get(node.data['sourceId'] as String?);
    final accent = context.accent;
    final color = kind.isEmpty ? null : (kindColor?.call(kind) ?? accent);
    return Column(
      key: const Key('entityHeader'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                key: const Key('entityPhoto'),
                onTap: photo != null
                    ? () => openGallery(context, node, 0)
                    : viewMode
                    ? null
                    : () async {
                        await addGalleryPhoto(context, node);
                        onChanged();
                      },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 104,
                    height: 104,
                    color: NColors.panel,
                    child: photo == null
                        ? Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                kind.isNotEmpty && kindIcon != null
                                    ? kindIcon!(kind)
                                    : Icons.add_photo_alternate_outlined,
                                color: color ?? NColors.textDim,
                                size: 34,
                              ),
                              if (!viewMode)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    '+ $photoLabel',
                                    style: TextStyle(
                                      color: NColors.textDim,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                            ],
                          )
                        : EncryptedImage(
                            attachmentId: photo,
                            fit: BoxFit.cover,
                            cacheWidth: 360,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (kindField != null)
                          FactChip(
                            key: const Key('entityKind'),
                            avatar: kindIcon == null
                                ? null
                                : Icon(
                                    kindIcon!(kind),
                                    size: 18,
                                    color: kind.isEmpty ? null : Colors.black87,
                                  ),
                            label: Text(
                              kind.isEmpty ? kindField.label : kind,
                              style: kind.isEmpty
                                  ? null
                                  : const TextStyle(
                                      color: Colors.black87,
                                      fontWeight: FontWeight.w600,
                                    ),
                            ),
                            backgroundColor: color,
                            onPressed: viewMode
                                ? null
                                : () async {
                                    if (await pickChoice(
                                      context,
                                      node,
                                      kindField,
                                    )) {
                                      onChanged();
                                    }
                                  },
                          ),
                        ...chips,
                      ],
                    ),
                    if (source != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: InkWell(
                          key: const Key('entitySource'),
                          onTap: () => openNode(context, source),
                          child: Row(
                            children: [
                              Icon(
                                Icons.menu_book_outlined,
                                size: 16,
                                color: accent,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  vault.nameOf(source.id),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: accent, fontSize: 13),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        ?below,
        ScoreCard(
          node: node,
          viewMode: viewMode,
          onTap: () async {
            final v = await pickRating(
              context,
              title: node.displayTitle,
              value: node.shownRating,
              top: true,
            );
            if (v == null) return;
            if (v == 0) {
              node.data.remove('rating');
            } else {
              node.data['rating'] = v;
            }
            onChanged();
          },
        ),
      ],
    );
  }
}

/// A sheet with the options of a choice field; true when changed.
Future<bool> pickChoice(
  BuildContext context,
  Node node,
  TemplateField field,
) async {
  final cur = node.str(field.key);
  final options = {
    ...field.options,
    for (final n in context.vault.allNotes())
      if (n.data['template'] == node.data['template'] &&
          n.str(field.key).isNotEmpty)
        n.str(field.key),
  };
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
                field.label,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            for (final o in options)
              ListTile(
                key: Key('pick_${field.key}_$o'),
                title: Text(o),
                trailing: cur == o ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, o),
              ),
            if (cur.isNotEmpty)
              ListTile(
                key: Key('pick_${field.key}_none'),
                leading: const Icon(Icons.clear),
                title: const Text('Не указано'),
                onTap: () => Navigator.pop(c, ''),
              ),
          ],
        ),
      ),
    ),
  );
  if (r == null || r == cur) return false;
  if (r.isEmpty) {
    node.data.remove(field.key);
  } else {
    node.data[field.key] = r;
  }
  return true;
}

/// "Фолдер" like a chip for one extra fact.
Widget factChip({
  required Key key,
  required String label,
  IconData? icon,
  Color? color,
  VoidCallback? onTap,
}) => FactChip(
  key: key,
  avatar: icon == null ? null : Icon(icon, size: 17, color: color),
  // A long one («впервые: Прощание · серия 13») goes on, not fades out.
  label: Text(
    label,
    maxLines: 2,
    softWrap: true,
    overflow: TextOverflow.ellipsis,
  ),
  onPressed: onTap,
);

/// A chip that is a button only when there is something to tap. While
/// reading it stays a fact in its own colours: a switched-off button lost
/// them, and black words stood on black.
class FactChip extends StatelessWidget {
  final Widget? avatar;
  final Widget label;
  final Color? backgroundColor;
  final VoidCallback? onPressed;
  const FactChip({
    super.key,
    this.avatar,
    required this.label,
    this.backgroundColor,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) => onPressed == null
      ? Chip(
          avatar: avatar,
          label: label,
          backgroundColor: backgroundColor,
          side: BorderSide.none,
          visualDensity: VisualDensity.compact,
        )
      : ActionChip(
          avatar: avatar,
          label: label,
          backgroundColor: backgroundColor,
          side: BorderSide.none,
          visualDensity: VisualDensity.compact,
          onPressed: onPressed,
        );
}

/// "2 сезон · серия 5" of [title], or the plain number.
String episodeText(Node? title, int ep) =>
    title == null ? 'серия $ep' : episodeLabel(title, ep);

/// Choose an episode of [title]: by part first when it has parts.
/// Returns the episode counted through the title, 0 to clear, null = cancel.
Future<int?> pickEpisode(BuildContext context, Node title, int? current) =>
    showDialog<int>(
      context: context,
      builder: (_) => _EpisodePicker(title: title, current: current),
    );

class _EpisodePicker extends StatefulWidget {
  final Node title;
  final int? current;
  const _EpisodePicker({required this.title, required this.current});

  @override
  State<_EpisodePicker> createState() => _EpisodePickerState();
}

class _EpisodePickerState extends State<_EpisodePicker> {
  late final List<PartRange> _parts = widget.title.partRanges;
  late int _part = () {
    final c = widget.current;
    if (c == null) return 0;
    final i = _parts.indexWhere((r) => c >= r.from && c <= r.to);
    return i < 0 ? 0 : i;
  }();
  final _num = TextEditingController();

  @override
  void dispose() {
    _num.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.title;
    final total = progressOf(t).total;
    final word = episodeWord(t).toLowerCase();
    final (from, to) = _parts.isEmpty
        ? (1, total)
        : (_parts[_part].from, _parts[_part].to);
    final accent = context.accent;
    return AlertDialog(
      title: Text('Где: $word'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_parts.length > 1)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final (i, r) in _parts.indexed)
                      ChoiceChip(
                        key: Key('epPart_$i'),
                        label: Text(partLabel(t, r.part)),
                        selected: _part == i,
                        onSelected: (_) => setState(() => _part = i),
                      ),
                  ],
                ),
              const SizedBox(height: 10),
              if (to >= from)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = from; i <= to; i++)
                      SizedBox(
                        width: 44,
                        height: 40,
                        child: Material(
                          color: widget.current == i
                              ? accent
                              : NColors.panelLight,
                          borderRadius: BorderRadius.circular(20),
                          child: InkWell(
                            key: Key('epPick_$i'),
                            borderRadius: BorderRadius.circular(20),
                            onTap: () => Navigator.pop(context, i),
                            child: Center(
                              child: Text(
                                '${partOf(t, i)?.$2 ?? i}',
                                style: TextStyle(
                                  color: widget.current == i
                                      ? Colors.black87
                                      : null,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                )
              else
                TextField(
                  key: const Key('epNumber'),
                  controller: _num,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(hintText: 'Номер: $word'),
                  onSubmitted: (v) {
                    final n = int.tryParse(v.trim());
                    if (n != null && n > 0) Navigator.pop(context, n);
                  },
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.current != null)
          TextButton(
            key: const Key('epPickNone'),
            onPressed: () => Navigator.pop(context, 0),
            child: const Text('УБРАТЬ'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        if (to < from)
          TextButton(
            key: const Key('epNumberOk'),
            onPressed: () {
              final n = int.tryParse(_num.text.trim());
              if (n != null && n > 0) Navigator.pop(context, n);
            },
            child: const Text('ГОТОВО'),
          ),
      ],
    );
  }
}

/// Colour of a technique's rank: S hot, D cool.
Color? rankColor(String rank) => switch (rank) {
  'S' => const Color(0xFFE57373),
  'A' => const Color(0xFFFFB74D),
  'B' => const Color(0xFFFFD54F),
  'C' => const Color(0xFF81C784),
  'D' => const Color(0xFF64B5F6),
  'Запретная' => const Color(0xFFBA68C8),
  _ => null,
};

IconData elementIcon(String e) => switch (e) {
  'Огонь' => Icons.local_fire_department,
  'Вода' => Icons.water_drop,
  'Ветер' => Icons.air,
  'Земля' => Icons.landscape,
  'Молния' => Icons.bolt,
  'Свет' => Icons.light_mode,
  'Тьма' => Icons.dark_mode,
  _ => Icons.blur_on,
};

Color? elementColor(String e) => switch (e) {
  'Огонь' => const Color(0xFFFF7043),
  'Вода' => const Color(0xFF4FC3F7),
  'Ветер' => const Color(0xFFA5D6A7),
  'Земля' => const Color(0xFFBCAAA4),
  'Молния' => const Color(0xFFFFEE58),
  'Свет' => const Color(0xFFFFF59D),
  'Тьма' => const Color(0xFF9575CD),
  _ => null,
};
