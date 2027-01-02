import 'package:material_ui/material_ui.dart';

import '../../data/character.dart';
import '../../data/criteria.dart';
import '../../data/models.dart';
import '../../data/profile.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../screens/compare_screen.dart' show compareWith;
import '../theme.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'photo_gallery.dart' show addGalleryPhoto, openGallery;
import 'star_rating.dart';
import 'entity_header.dart' show FactChip;

/// Top of a character (AniList / MAL style): photo, role, favourite place,
/// big facts (age, height, birthday) and the score in words.
class CharacterHeader extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const CharacterHeader({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  Future<void> _addPhoto(BuildContext context) async {
    await addGalleryPhoto(context, node);
    onChanged();
  }

  Future<void> _role(BuildContext context) async {
    final field = node.template!.fields.firstWhere((f) => f.key == 'role');
    final cur = node.str('role');
    final known = {
      ...field.options,
      for (final n in context.vault.allNotes())
        if (n.data['template'] == 'character' && n.str('role').isNotEmpty)
          n.str('role'),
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
              for (final s in known)
                ListTile(
                  key: Key('role_$s'),
                  title: Text(s),
                  trailing: cur == s ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(c, s),
                ),
              ListTile(
                key: const Key('role_own'),
                leading: const Icon(Icons.add),
                title: const Text('Своя роль'),
                onTap: () => Navigator.pop(c, '+'),
              ),
              if (cur.isNotEmpty)
                ListTile(
                  key: const Key('role_none'),
                  leading: const Icon(Icons.clear),
                  title: const Text('Без роли'),
                  onTap: () => Navigator.pop(c, ''),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    var v = r;
    if (r == '+') {
      final t = await promptText(context, 'Роль', hint: 'например: Шиноби');
      if (t == null || t.trim().isEmpty) return;
      v = t.trim();
    }
    if (v.isEmpty) {
      node.data.remove('role');
    } else {
      node.data['role'] = v;
    }
    onChanged();
  }

  Future<void> _favourite(BuildContext context) async {
    final vault = context.vault;
    final mark = favMarkFor(node);
    if (!node.isFavourite) {
      setFavourite(node, true);
      onChanged();
      final rank = favouriteRank(vault.allNotes(), node);
      if (rank != null) {
        showSnack(context, '$mark #${rank.$1} из ${rank.$2}');
      }
      return;
    }
    final rank = favouriteRank(vault.allNotes(), node);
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
                  rank == null ? mark : '$mark #${rank.$1} из ${rank.$2}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text('Место — по твоей оценке'),
              ),
              ListTile(
                key: const Key('favTier'),
                leading: const Icon(Icons.view_agenda_outlined),
                title: Text('Тир-лист «$mark»'),
                onTap: () => Navigator.pop(c, 'tier'),
              ),
              ListTile(
                key: const Key('favCompare'),
                leading: const Icon(Icons.compare_arrows),
                title: const Text('Сравнить с…'),
                onTap: () => Navigator.pop(c, 'compare'),
              ),
              ListTile(
                key: const Key('favRemove'),
                leading: const Icon(Icons.heart_broken_outlined),
                title: Text('Убрать из «$mark»'),
                onTap: () => Navigator.pop(c, 'remove'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    switch (r) {
      case 'tier':
        await openFavouriteTier(context, node);
      case 'compare':
        await compareWith(context, node);
      case 'remove':
        setFavourite(node, false);
        onChanged();
    }
  }

  Future<void> _rate(BuildContext context) async {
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
  }

  /// No photo yet: initials on a colour of their own (the same for the same
  /// name), with a small "add" sign when it can be changed.
  Widget _noPhoto(BuildContext context, bool viewMode) {
    final name = node.displayTitle.trim();
    final words = name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final initials = words.take(2).map((w) => w.characters.first).join();
    const hues = [0, 25, 45, 140, 175, 200, 225, 260, 290, 330];
    final hue = hues[name.codeUnits.fold(0, (a, b) => a + b) % hues.length]
        .toDouble();
    final color = HSLColor.fromAHSL(1, hue, 0.35, 0.32).toColor();
    return Container(
      color: color,
      child: Stack(
        children: [
          Center(
            child: Text(
              initials.isEmpty ? '?' : initials.toUpperCase(),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 38,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!viewMode)
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.all(5),
                decoration: const BoxDecoration(
                  color: Colors.black45,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.add_a_photo_outlined,
                  size: 16,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final photo = node.gallery.firstOrNull;
    final role = node.str('role');
    final mark = favMarkFor(node);
    final fav = node.isFavourite;
    final rank = fav ? favouriteRank(vault.allNotes(), node) : null;
    final source = vault.get(node.data['sourceId'] as String?);
    final aliases = [
      if (node.profileValue('Имя в оригинале').isNotEmpty)
        node.profileValue('Имя в оригинале'),
      for (final a in (node.data['aliases'] as List?) ?? const []) '$a',
    ];
    final tags = [
      for (final t in node.traits)
        if (t.toLowerCase() != mark.toLowerCase()) t,
      ...archetypesOf(node),
    ];
    final facts = characterFacts(node);
    final accent = context.accent;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    final chipText = TextStyle(
      color: Colors.black87,
      fontWeight: FontWeight.w600,
    );
    return Column(
      key: const Key('charHeader'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                key: const Key('charPhoto'),
                onTap: photo != null
                    ? () => openGallery(context, node, 0)
                    : viewMode
                    ? null
                    : () => _addPhoto(context),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 110,
                    height: 150,
                    color: NColors.panel,
                    child: photo == null
                        ? _noPhoto(context, viewMode)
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
                    if (aliases.isNotEmpty)
                      Text(
                        aliases.take(2).join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: dim,
                      ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        FactChip(
                          key: const Key('charRole'),
                          avatar: Icon(
                            role == 'Главный герой'
                                ? Icons.star_rounded
                                : Icons.person_outline,
                            size: 18,
                            color: role.isEmpty ? null : Colors.black87,
                          ),
                          label: Text(
                            role.isEmpty ? 'Роль' : role,
                            style: role.isEmpty ? null : chipText,
                          ),
                          backgroundColor: role.isEmpty ? null : accent,

                          onPressed: viewMode ? null : () => _role(context),
                        ),
                        if (fav || !viewMode)
                          FactChip(
                            key: const Key('charFav'),
                            avatar: Icon(
                              fav ? Icons.favorite : Icons.favorite_border,
                              size: 18,
                              color: const Color(0xFFF06292),
                            ),
                            label: Text(
                              fav
                                  ? (rank == null ? mark : '$mark #${rank.$1}')
                                  : 'В $mark',
                            ),

                            onPressed: viewMode
                                ? null
                                : () => _favourite(context),
                          ),
                      ],
                    ),
                    if (source != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: InkWell(
                          key: const Key('charSource'),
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
                    if (tags.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final t in tags.take(6))
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: NColors.panelLight,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  t,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (facts.isNotEmpty)
          Padding(
            key: const Key('charFacts'),
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                for (final (i, f) in facts.indexed) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    child: Container(
                      key: Key('fact_$i'),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: NColors.panel,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              f.$1,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            f.$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: NColors.textDim,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ScoreCard(node: node, viewMode: viewMode, onTap: () => _rate(context)),
      ],
    );
  }
}

/// The score in big digits with its word, criteria under it; tap to rate.
class ScoreCard extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onTap;
  const ScoreCard({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final crit = node.criteria.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (viewMode && node.rating == 0 && crit.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: const Key('charScore'),
          borderRadius: BorderRadius.circular(10),
          onTap: viewMode ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      node.rating > 0
                          ? RatingLabel(value: node.shownRating, size: 28)
                          : Row(
                              children: [
                                Icon(
                                  Icons.star_border_rounded,
                                  color: NColors.yellow,
                                  size: 26,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  viewMode ? 'Без оценки' : 'Оценить',
                                  style: const TextStyle(fontSize: 16),
                                ),
                              ],
                            ),
                      if (crit.isNotEmpty)
                        Text(
                          [
                            for (final e in crit.take(3))
                              '${e.key.toLowerCase()} ${e.value}',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                if (!viewMode && node.rating > 0)
                  Icon(Icons.edit_outlined, size: 18, color: NColors.textDim),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the tier list of favourites (Вайфу / Хасбандо), making it once.
Future<void> openFavouriteTier(BuildContext context, Node ch) async {
  final vault = context.vault;
  final mark = favMarkFor(ch);
  var tier = vault
      .allNotes()
      .where(
        (n) =>
            !n.isTrashed &&
            n.data['template'] == 'tier' &&
            n.str('tierTag').toLowerCase() == mark.toLowerCase(),
      )
      .firstOrNull;
  if (tier == null) {
    tier = await vault.createNode(
      NodeType.note,
      ch.parentId,
      title: mark == waifuMark ? 'Мои вайфу' : 'Мои хасбандо',
      template: 'tier',
    );
    tier.data['category'] = 'Персонажи';
    tier.data['tierTag'] = mark;
    setTiers(tier, defaultTiers(), []);
    syncTier(tier, vault);
    await vault.save(tier);
  }
  if (context.mounted) await openNode(context, tier);
}
