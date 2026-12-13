import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'episode_grid.dart' show episodeLabel, episodeWord;
import 'star_rating.dart';

const titleStatuses = [
  'Хочу',
  'В процессе',
  'Завершено',
  'Отложено',
  'Брошено',
];

/// Status as said for the kind: "Смотрю", "Читаю", "Играю"…
String statusLabel(String status, String kind) {
  final read = const {'Манга', 'Манхва', 'Ранобэ', 'Книга'}.contains(kind);
  final game = kind == 'Игра';
  return switch (status) {
    'Хочу' =>
      game
          ? 'Хочу пройти'
          : read
          ? 'Хочу прочитать'
          : 'Хочу посмотреть',
    'В процессе' =>
      game
          ? 'Играю'
          : read
          ? 'Читаю'
          : 'Смотрю',
    'Завершено' =>
      game
          ? 'Пройдено'
          : read
          ? 'Прочитано'
          : 'Просмотрено',
    'Отложено' => 'Отложено',
    'Брошено' => 'Брошено',
    _ => status,
  };
}

IconData statusIcon(String s) => switch (s) {
  'Хочу' => Icons.bookmark_border,
  'В процессе' => Icons.play_arrow_rounded,
  'Завершено' => Icons.check_rounded,
  'Отложено' => Icons.pause_rounded,
  'Брошено' => Icons.close_rounded,
  _ => Icons.flag_outlined,
};

/// Top of a title (AniList style): poster, what it is, status, the score
/// in big digits with its word; tapping the score opens the stars.
class TitleHeader extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const TitleHeader({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  String? get _poster => node.gallery.firstOrNull;

  Future<void> _addPoster(BuildContext context) async {
    final vault = context.vault;
    final files = await context.services.pickImages();
    if (files.isEmpty) return;
    final a = await vault.addFileAttachment(
      node,
      files.first,
      kind: AttachmentKind.image,
    );
    node.data['photoId'] = a.id;
    final g = node.data['gallery'];
    if (g is List) g.insert(0, a.id);
    onChanged();
  }

  Future<void> _status(BuildContext context) async {
    final kind = node.str('kind');
    final cur = node.str('status');
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final s in titleStatuses)
              ListTile(
                key: Key('status_$s'),
                leading: Icon(statusIcon(s)),
                title: Text(statusLabel(s, kind)),
                trailing: cur == s ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, s),
              ),
            if (cur.isNotEmpty)
              ListTile(
                key: const Key('status_none'),
                leading: const Icon(Icons.clear),
                title: const Text('Без статуса'),
                onTap: () => Navigator.pop(c, ''),
              ),
          ],
        ),
      ),
    );
    if (r == null) return;
    if (r.isEmpty) {
      node.data.remove('status');
    } else {
      node.data['status'] = r;
      final total = progressOf(node).total;
      if (r == 'Завершено' && total > 0 && progressOf(node).done < total) {
        advanceProgress(node, total);
      }
    }
    onChanged();
  }

  Future<void> _rate(BuildContext context) async {
    final avg = partsAverage(node);
    final eps = episodeStats(node);
    final v = await pickRating(
      context,
      title: node.displayTitle,
      subtitle: [
        if (avg > 0) 'по сезонам ${_one(avg)}',
        if (eps.rated > 0) 'по сериям ${_one(eps.avg)}',
      ].join(' · ').ifEmpty(null),
      value: node.rating,
    );
    if (v == null) return;
    if (v == 0) {
      node.data.remove('rating');
    } else {
      node.data['rating'] = v;
    }
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final kind = node.str('kind');
    final status = node.str('status');
    final poster = _poster;
    final info = [
      if (kind.isNotEmpty) kind,
      if (node.str('year').isNotEmpty) node.str('year'),
      if (node.str('author').isNotEmpty) node.str('author'),
    ].join(' · ');
    final genres = [
      for (final g in (node.data['genres'] as List?) ?? const []) '$g',
    ];
    final avg = partsAverage(node);
    final eps = episodeStats(node);
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    return Padding(
      key: const Key('titleHeader'),
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: poster == null && !viewMode
                ? () => _addPoster(context)
                : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 100,
                height: 144,
                color: NColors.panel,
                child: poster == null
                    ? Icon(
                        Icons.add_photo_alternate_outlined,
                        color: NColors.textDim,
                        size: 32,
                      )
                    : EncryptedImage(
                        attachmentId: poster,
                        fit: BoxFit.cover,
                        cacheWidth: 320,
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (info.isNotEmpty) Text(info, style: dim),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      key: const Key('statusChip'),
                      avatar: Icon(
                        statusIcon(status),
                        size: 18,
                        color: status.isEmpty ? null : Colors.black87,
                      ),
                      label: Text(
                        status.isEmpty ? 'Статус' : statusLabel(status, kind),
                        style: TextStyle(
                          color: status.isEmpty ? null : Colors.black87,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      backgroundColor: status.isEmpty ? null : context.accent,
                      side: BorderSide.none,
                      visualDensity: VisualDensity.compact,
                      onPressed: viewMode ? null : () => _status(context),
                    ),
                    for (final g in genres.take(3))
                      Chip(
                        label: Text(g, style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                        side: BorderSide.none,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                InkWell(
                  key: const Key('titleScore'),
                  borderRadius: BorderRadius.circular(6),
                  onTap: viewMode ? null : () => _rate(context),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: node.rating > 0
                        ? RatingLabel(value: node.rating, size: 30)
                        : Row(
                            mainAxisSize: MainAxisSize.min,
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
                  ),
                ),
                if (avg > 0 || eps.rated > 0)
                  Text(
                    [
                      if (avg > 0) 'по сезонам ${_one(avg)}',
                      if (eps.rated > 0) 'по сериям ${_one(eps.avg)}',
                    ].join(' · '),
                    style: dim,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Смотрю дальше: 2 сезон · серия 5" with a big +1 (Trakt "Up next").
class ContinueCard extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const ContinueCard({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final total = progressOf(node).total;
    final seen = watchedTotal(node);
    final next = nextEpisode(node);
    final kind = node.str('kind');
    final read = const {'Манга', 'Манхва', 'Ранобэ', 'Книга'}.contains(kind);
    if (total > 0 && seen >= total) {
      return Container(
        key: const Key('continueCard'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: NColors.ok.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(Icons.check_circle, color: NColors.ok),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${read ? 'Прочитано' : 'Просмотрено'} всё · $total',
                style: const TextStyle(fontSize: 15),
              ),
            ),
          ],
        ),
      );
    }
    if (viewMode && seen == 0) return const SizedBox.shrink();
    final at = partOf(node, next);
    final ofPart = at == null ? '' : 'из ${at.$1.to - at.$1.from + 1} · ';
    final accent = context.accent;
    return Container(
      key: const Key('continueCard'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            seen == 0
                ? (read ? 'НАЧАТЬ ЧИТАТЬ' : 'НАЧАТЬ СМОТРЕТЬ')
                : (read ? 'ЧИТАЮ ДАЛЬШЕ' : 'СМОТРЮ ДАЛЬШЕ'),
            style: TextStyle(
              color: NColors.textDim,
              fontSize: 11.5,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      episodeLabel(node, next),
                      key: const Key('continueLabel'),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      total > 0
                          ? '$ofPart${read ? 'прочитано' : 'всего'} $seen из $total'
                          : '${read ? 'прочитано' : 'просмотрено'} $seen',
                      style: TextStyle(color: NColors.textDim, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              if (!viewMode)
                FilledButton.icon(
                  key: const Key('continuePlus'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: Text('1 ${episodeWord(node).toLowerCase()}'),
                  onPressed: () {
                    toggleWatched(node, next);
                    onChanged();
                  },
                ),
            ],
          ),
          if (total > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(
                value: seen / total,
                minHeight: 5,
                borderRadius: BorderRadius.circular(3),
                backgroundColor: NColors.background,
              ),
            ),
        ],
      ),
    );
  }
}

String _one(double v) => v == v.roundToDouble()
    ? '${v.round()}'
    : v.toStringAsFixed(1).replaceAll('.', ',');

extension on String {
  String? ifEmpty(String? other) => isEmpty ? other : this;
}
