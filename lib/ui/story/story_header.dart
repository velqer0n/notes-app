/// Top of a story: its cover, who wrote it, what it is, how it is liked.
library;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../dialogs/dialogs.dart' show promptText;
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/entity_header.dart' show FactChip, pickChoice;
import '../widgets/photo_gallery.dart' show addGalleryPhoto, openGallery;
import '../widgets/star_rating.dart';

class StoryHeader extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const StoryHeader({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cover = node.gallery.firstOrNull;
    final author = node.str('author').trim();
    final t = node.template!;
    final genres = node.fieldValues(
      t.fields.firstWhere((f) => f.key == 'genres'),
    );
    final edit = !viewMode;

    Widget choice(String key, IconData icon) {
      final f = t.fields.firstWhere((f) => f.key == key);
      final v = node.str(key);
      if (v.isEmpty && !edit) return const SizedBox.shrink();
      return FactChip(
        key: Key('story_$key'),
        avatar: Icon(icon, size: 16, color: context.accent),
        label: Text(v.isEmpty ? f.label : v),
        onPressed: !edit
            ? null
            : () async {
                if (await pickChoice(context, node, f)) onChanged();
              },
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        key: const Key('storyHeader'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cover != null || edit)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: GestureDetector(
                    key: const Key('storyCover'),
                    onTap: () async {
                      if (cover != null) return openGallery(context, node, 0);
                      await addGalleryPhoto(context, node);
                      onChanged();
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 116,
                        height: 168,
                        color: NColors.panel,
                        child: cover == null
                            ? Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.add_photo_alternate_outlined,
                                    size: 32,
                                    color: NColors.textDim,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Обложка',
                                    style: TextStyle(
                                      color: NColors.textDim,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              )
                            : EncryptedImage(
                                attachmentId: cover,
                                cacheWidth: 420,
                              ),
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (author.isNotEmpty || edit)
                      InkWell(
                        key: const Key('storyAuthor'),
                        onTap: !edit
                            ? null
                            : () async {
                                final a = await promptText(
                                  context,
                                  'Автор',
                                  initial: author,
                                );
                                if (a == null) return;
                                a.trim().isEmpty
                                    ? node.data.remove('author')
                                    : node.data['author'] = a.trim();
                                onChanged();
                              },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Icon(
                                Icons.person_outline,
                                size: 18,
                                color: NColors.textDim,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  author.isEmpty ? 'Указать автора' : author,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: author.isEmpty
                                        ? NColors.textDim
                                        : null,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Wrap(
                      spacing: 6,
                      children: [
                        choice('status', Icons.flag_outlined),
                        choice('form', Icons.menu_book_outlined),
                      ],
                    ),
                    if (node.rating > 0 || edit)
                      InkWell(
                        key: const Key('storyRating'),
                        onTap: !edit
                            ? null
                            : () async {
                                final v = await pickRating(
                                  context,
                                  title: node.displayTitle,
                                  value: node.shownRating,
                                  top: true,
                                );
                                if (v == null) return;
                                v == 0
                                    ? node.data.remove('rating')
                                    : node.data['rating'] = v;
                                onChanged();
                              },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: node.rating == 0
                              ? Row(
                                  children: [
                                    Icon(
                                      Icons.star_border,
                                      size: 20,
                                      color: context.accent,
                                    ),
                                    const SizedBox(width: 6),
                                    const Text('Оценить'),
                                  ],
                                )
                              : RatingLabel(value: node.shownRating, size: 20),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (genres.isNotEmpty)
            SingleChildScrollView(
              key: const Key('storyGenres'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  for (final g in genres)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FactChip(label: Text(g)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
