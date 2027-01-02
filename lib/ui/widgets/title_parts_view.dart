import '../../data/title_faces.dart' show isMovie;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../../data/vault.dart' show jsonClone;
import 'toasts.dart';
import '../poster_clean.dart';
import '../poster_offers.dart'
    show posterOffers, forgetOffers, posterOfferLabel;
import '../app_scope.dart';
import '../theme.dart';
import '../../data/episodes.dart';
import 'attachments_view.dart' show EncryptedImage, openImageViewer;
import 'title_header.dart' show choosePicture;
import 'episode_grid.dart' show episodeColor;
import 'watch_day.dart';
import 'star_rating.dart';
import '../../data/releases.dart';
import 'release_banner.dart' show addReleaseToCalendar;
import 'media_facts.dart';

IconData partIcon(String kind) => switch (kind) {
  'Фильм' => Icons.movie,
  'OVA / спешл' => Icons.star_border,
  'Эпилог' => Icons.last_page,
  'Том' => Icons.menu_book,
  'Другое' => Icons.more_horiz,
  _ => Icons.tv,
};

String _one(double v) =>
    v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1).replaceAll('.', ',');

/// Seasons, films, epilogues of one title: each with its episodes, year,
/// own rating and how far it is watched. The title's progress and episode
/// grid follow them.
class TitlePartsView extends StatelessWidget {
  final Node title;
  final bool viewMode;
  const TitlePartsView({
    super.key,
    required this.title,
    required this.viewMode,
  });

  @override
  Widget build(BuildContext context) {
    final ranges = title.partRanges;
    if (viewMode && ranges.isEmpty) return const SizedBox.shrink();
    // A single film has no seasons: no empty «Сезоны, фильмы» panel, just
    // a quiet way to split it if it really is part of something bigger.
    if (ranges.isEmpty && isMovie(title)) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('addPart'),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            foregroundColor: NColors.textDim,
          ),
          icon: const Icon(Icons.playlist_add, size: 18),
          label: const Text('Фильм из нескольких частей?'),
          onPressed: () => _edit(context, -1),
        ),
      );
    }
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    final avg = partsAverage(title);
    return Container(
      key: const Key('titleParts'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  ranges.isEmpty
                      ? (isRead(title) ? 'Тома' : 'Сезоны, фильмы, эпилоги')
                      : 'Части (${ranges.length})',
                  style: dim,
                ),
              ),
              if (avg > 0)
                Text(
                  'в среднем ${_one(avg)}',
                  key: const Key('partsAvg'),
                  style: TextStyle(color: episodeColor(avg.round())),
                ),
              if (avg > 0 && !viewMode && title.rating != avg.round())
                IconButton(
                  key: const Key('partsAvgToRating'),
                  tooltip: 'Сделать общей оценкой (${avg.round()})',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.south_west, size: 18),
                  onPressed: () async {
                    title.data['rating'] = avg.round();
                    await context.vault.save(title);
                  },
                ),
            ],
          ),
          for (final r in ranges) _row(context, r),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addPart'),
                icon: const Icon(Icons.playlist_add),
                label: Text(
                  ranges.isEmpty
                      ? 'Разделить на части (сезоны, фильм…)'
                      : 'Часть',
                ),
                onPressed: () => _edit(context, -1),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, PartRange r) {
    final p = partProgress(title, r);
    final score = partScore(title, r);
    final eps = partEpisodeAvg(title, r);
    final i = title.titleParts.indexWhere((x) => x.id == r.part.id);
    final unit = progressUnits(title.str('kind')).itemsShort;
    final sub = [
      if (r.part.year.isNotEmpty) r.part.year,
      if (p.total > 0) '${p.total} $unit',
      if (r.part.rating > 0 && eps > 0) 'серии ${_one(eps)}',
      if (r.part.note.isNotEmpty) r.part.note,
    ].join(' · ');
    final done = p.total > 0 && p.done >= p.total;
    return InkWell(
      key: Key('part_$i'),
      onTap: viewMode ? null : () => _edit(context, i),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Icon(
              partIcon(r.part.kind),
              size: 22,
              color: done ? NColors.ok : context.accent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(partLabel(title, r.part)),
                  if (sub.isNotEmpty)
                    Text(
                      sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: NColors.textDim, fontSize: 12),
                    ),
                  if (p.total > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: LinearProgressIndicator(
                        value: p.done / p.total,
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(2),
                        color: done ? NColors.ok : context.accent,
                        backgroundColor: NColors.background,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 56,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (score > 0)
                    Text(
                      _one(score),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: episodeColor(score.round()),
                      ),
                    ),
                  Text(
                    done
                        ? 'готово'
                        : p.done > 0
                        ? '${p.done}/${p.total}'
                        : '',
                    style: TextStyle(color: NColors.textDim, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, int index) =>
      editTitlePart(context, title, index);
}

/// Adds ([index] −1), changes, moves up or deletes a part of [title].
Future<void> editTitlePart(BuildContext context, Node title, int index) async {
  final vault = context.vault;
  final list = title.titleParts;
  final had = {for (final a in title.attachments) a.id};
  final r = await Navigator.push<TitlePart>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PartScreen(
        title: title,
        index: index,
        initial: index >= 0
            ? list[index]
            : TitlePart(
                kind: list.isEmpty ? 'Сезон' : list.last.kind,
                count: list.isEmpty ? progressOf(title).total : 0,
                year: list.isEmpty ? title.str('year') : '',
              ),
        canMoveUp: index > 0,
      ),
    ),
  );
  if (!context.mounted) return;
  // Posters picked on that screen and not kept.
  Future<void> dropPicked() async {
    for (final a in [...title.attachments]) {
      if (!had.contains(a.id) &&
          a.kind == AttachmentKind.image &&
          !posterShown(title, a.id)) {
        await vault.removeAttachment(title, a.id);
      }
    }
  }

  if (r == null) return dropPicked();
  if (r.kind.isEmpty) {
    await dropPicked();
    if (!context.mounted) return;
    return deleteParts(context, title, {list[index].id});
  }
  final old = index >= 0 ? list[index].poster : '';
  final oldLabel = index >= 0 ? partLabel(title, list[index]) : '';
  if (r.kind == '\u0000up') {
    list.insert(index - 1, list.removeAt(index));
  } else if (index >= 0) {
    list[index] = r;
  } else {
    list.add(r);
  }
  // "Together with the part before": that one joins the season too.
  final at = index >= 0 ? index : list.length - 1;
  if (r.season.isNotEmpty && at > 0) {
    final prev = list[at - 1];
    if (prev.season.isEmpty &&
        (prev.name == r.season || partLabel(title, prev) == r.season)) {
      prev.season = r.season;
      if (prev.name == r.season) prev.name = '';
    }
  }
  final before = title.titleParts;
  applyParts(title, list);
  syncSkipped(title, before);
  await vault.save(title);
  await dropPicked();
  // The poster it had is not left hidden in the note.
  if (old.isEmpty || old == r.poster) return;
  final gone = await dropPosters(vault, title, {old: oldLabel});
  toastPosterGone(vault, title, gone, () {
    title.titleParts = [
      for (final p in title.titleParts)
        if (p.id == r.id) p..poster = old else p,
    ];
  });
}

/// Takes parts [ids] out of [title]: their posters go to the trash with
/// them, «ВЕРНУТЬ» brings back all as it was.
Future<void> deleteParts(
  BuildContext context,
  Node title,
  Set<String> ids,
) async {
  final vault = context.vault;
  final gone = title.titleParts.where((p) => ids.contains(p.id)).toList();
  if (gone.isEmpty) return;
  final what = gone.length == 1
      ? '«${partLabel(title, gone.first)}» удалено'
      : 'Удалено частей: ${gone.length}';
  final saved = jsonClone(title.data);
  // New posters for them, still waiting for a yes or no, go with them.
  final offered = [
    for (final o in posterOffers(title))
      if (ids.contains(o.at)) o.got,
  ];
  removeParts(title, ids);
  final used = {
    title.str('photoId'),
    ...title.gallery,
    ...episodePhotoIds(title),
    for (final p in title.titleParts) p.poster,
  };
  final posters = {
    for (final p in gone)
      if (p.poster.isNotEmpty && !used.contains(p.poster)) p.poster,
    for (final id in offered)
      if (!used.contains(id)) id,
  };
  for (final id in posters) {
    await vault.trashAttachment(title, id);
  }
  await vault.save(title);
  Toasts.instance.show(
    what,
    action: ToastAction('ВЕРНУТЬ', () async {
      if (vault.get(title.id) == null) return;
      for (final x
          in vault.media.trash
              .where(
                (x) =>
                    x.nodeId == title.id && posters.contains(x.attachment.id),
              )
              .toList()) {
        await vault.restoreMedia(x);
      }
      title.data = jsonClone(saved);
      await vault.save(title);
    }),
  );
}

/// Whether [keepWatched] has anything to do: some parts were watched and
/// some never touched.
bool canKeepWatched(Node title) {
  final none = untouchedParts(title).length;
  return none > 0 && none < title.titleParts.where((p) => !p.soon).length;
}

/// «Оставить только просмотренное»: the parts never touched, all ticked,
/// and those announced, not ticked; the ticked ones go, with a way back.
Future<void> keepWatched(BuildContext context, Node title) async {
  final none = untouchedParts(title);
  final list = [...none, ...title.titleParts.where((p) => p.soon)];
  final picked = {for (final p in none) p.id};
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: StatefulBuilder(
        builder: (c, set) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * 0.8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Оставить только просмотренное'),
                subtitle: Text(
                  'Отмеченное удалится. Всё, что вы начали, оценили или '
                  'подписали, остаётся и здесь не показано.',
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final p in list)
                      CheckboxListTile(
                        key: Key('unwatched_${p.id}'),
                        dense: true,
                        value: picked.contains(p.id),
                        title: Text(partLabel(title, p)),
                        subtitle: Text(
                          [
                            if (p.soon) 'анонс' else p.kind,
                            if (p.year.isNotEmpty) p.year,
                            if (p.count > 0) '${p.count} эп.',
                          ].join(' · '),
                        ),
                        onChanged: (v) => set(
                          () => v! ? picked.add(p.id) : picked.remove(p.id),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const Key('keepWatchedOk'),
                    onPressed: picked.isEmpty
                        ? null
                        : () => Navigator.pop(c, true),
                    child: Text('УДАЛИТЬ · ${picked.length}'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (ok == true && context.mounted) {
    await deleteParts(context, title, picked);
  }
}

/// What to take off the picked parts.
enum PartWipe { posters, about, all, parts }

/// Asks what goes from parts [ids]: the posters, the descriptions, all but
/// the seasons themselves, or the seasons.
Future<PartWipe?> askPartWipe(
  BuildContext context,
  Node title,
  Set<String> ids,
) {
  final parts = title.titleParts.where((p) => ids.contains(p.id)).toList();
  final posters = parts.where((p) => p.poster.isNotEmpty).length;
  final about = parts.where((p) => p.about.isNotEmpty).length;
  final notes = parts.where((p) => p.note.isNotEmpty).length;
  return showModalBottomSheet<PartWipe>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) {
      Widget row(
        PartWipe what,
        IconData icon,
        String text, {
        String? sub,
        bool on = true,
        Color? color,
      }) => ListTile(
        key: Key('partWipe_${what.name}'),
        enabled: on,
        leading: Icon(icon, color: on ? color : null),
        title: Text(text, style: on ? TextStyle(color: color) : null),
        subtitle: sub == null ? null : Text(sub),
        onTap: () => Navigator.pop(c, what),
      );
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text('Что удалить · выбрано ${parts.length}')),
              row(
                PartWipe.posters,
                Icons.image_outlined,
                'Только постеры · $posters',
                on: posters > 0,
              ),
              row(
                PartWipe.about,
                Icons.notes,
                'Только описания · $about',
                on: about > 0,
              ),
              row(
                PartWipe.all,
                Icons.cleaning_services_outlined,
                'Всё, кроме самих сезонов',
                sub:
                    'Постеры, описания и свои заметки к сезонам. Серии, '
                    'отметки и оценки останутся',
                on: posters + about + notes > 0,
              ),
              row(
                PartWipe.parts,
                Icons.delete_outline,
                'Сезоны целиком',
                sub: 'Вместе с отметками просмотра и оценками',
                color: NColors.danger,
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Takes the posters, descriptions or all but the parts themselves off
/// parts [ids]: episodes, marks and scores stay. «ВЕРНУТЬ» undoes it.
Future<void> wipeParts(
  BuildContext context,
  Node title,
  Set<String> ids,
  PartWipe what,
) async {
  if (what == PartWipe.parts) return deleteParts(context, title, ids);
  final vault = context.vault;
  final saved = jsonClone(title.data);
  final posters = what != PartWipe.about;
  final about = what != PartWipe.posters;
  final old = <String, String>{};
  if (posters) {
    for (final p in title.titleParts) {
      if (ids.contains(p.id) && p.poster.isNotEmpty) {
        old[p.poster] = partLabel(title, p);
      }
    }
    // New ones waiting to be compared with them have nothing to replace.
    for (final o in forgetOffers(title, ids)) {
      old[o.got] = posterOfferLabel(title, o);
    }
  }
  title.titleParts = [
    for (final p in title.titleParts)
      if (!ids.contains(p.id))
        p
      else
        p
          ..noPoster = p.noPoster || posters && p.poster.isNotEmpty
          ..poster = posters ? '' : p.poster
          ..noAbout = p.noAbout || about && p.about.isNotEmpty
          ..about = about ? '' : p.about
          ..note = what == PartWipe.all ? '' : p.note,
  ];
  final gone = await dropPosters(vault, title, old);
  await vault.save(title);
  Toasts.instance.show(
    switch (what) {
      PartWipe.posters => 'Постеры убраны',
      PartWipe.about => 'Описания убраны',
      _ => 'Остались только сезоны с отметками',
    },
    action: ToastAction('ВЕРНУТЬ', () async {
      if (vault.get(title.id) == null) return;
      for (final x
          in vault.media.trash
              .where(
                (x) => x.nodeId == title.id && gone.contains(x.attachment.id),
              )
              .toList()) {
        await vault.restoreMedia(x);
      }
      title.data = jsonClone(saved);
      await vault.save(title);
    }),
  );
}

/// One season / film: poster, what it is, its score, when it was watched
/// and rewatched, a note. Pops the changed part; kind '' = delete.
class PartScreen extends StatefulWidget {
  final Node title;
  final int index;
  final TitlePart initial;
  final bool canMoveUp;
  const PartScreen({
    super.key,
    required this.title,
    required this.index,
    required this.initial,
    required this.canMoveUp,
  });

  @override
  State<PartScreen> createState() => _PartScreenState();
}

class _PartScreenState extends State<PartScreen> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _count = TextEditingController(
    text: widget.initial.count > 0 ? '${widget.initial.count}' : '',
  );
  late final _year = TextEditingController(text: widget.initial.year);
  late final _note = TextEditingController(text: widget.initial.note);
  late final _about = TextEditingController(text: widget.initial.about);
  late final _season = TextEditingController(text: widget.initial.season);
  late String _kind = widget.initial.kind;
  late int _rating = widget.initial.rating;
  late String _poster = widget.initial.poster;
  late final List<String> _rewatches = [...widget.initial.rewatches];
  late bool _soon = widget.initial.soon;
  late String _out = widget.initial.out;
  late bool _skip = widget.initial.skip;
  late bool? _extraSet = widget.initial.extraSet;
  bool get _extra => _extraSet ?? extraKinds.contains(_kind);
  late final _seasonNo = TextEditingController(
    text: widget.initial.seasonNo > 0 ? '${widget.initial.seasonNo}' : '',
  );
  late final _minutes = TextEditingController(
    text: widget.initial.minutes > 0 ? '${widget.initial.minutes}' : '',
  );

  bool get _isNew => widget.index < 0;

  static String _outLabel(String d) {
    final p = d.split('-');
    return p.length == 3 ? '${p[2]}.${p[1]}.${p[0]}' : d;
  }

  Future<void> _pickOut() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_out) ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 10),
    );
    if (d == null || !mounted) return;
    setState(() {
      _out = releaseDay(d);
      _year.text = '${d.year}';
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    _year.dispose();
    _note.dispose();
    _about.dispose();
    _season.dispose();
    _seasonNo.dispose();
    _minutes.dispose();
    super.dispose();
  }

  /// The part right before this one (to join its season).
  TitlePart? get _before {
    final list = widget.title.titleParts;
    final i = widget.index < 0 ? list.length : widget.index;
    return i > 0 ? list[i - 1] : null;
  }

  TitlePart _result() => TitlePart(
    id: widget.initial.id,
    name: _name.text.trim(),
    kind: _kind,
    count: int.tryParse(_count.text.trim()) ?? 0,
    year: _year.text.trim(),
    rating: _rating,
    note: _note.text.trim(),
    about: _about.text.trim(),
    src: widget.initial.src,
    poster: _poster,
    rewatches: _rewatches,
    season: _season.text.trim(),
    soon: _soon,
    skip: _skip && !_soon,
    extraSet: _extraSet,
    out: _out,
    seasonNo: _kind == 'Сезон' ? int.tryParse(_seasonNo.text.trim()) ?? 0 : 0,
    // A number changed here is the user's: Shikimori leaves it.
    ownCount:
        widget.initial.ownCount ||
        (!_isNew &&
            (int.tryParse(_count.text.trim()) ?? 0) != widget.initial.count),
    minutes: int.tryParse(_minutes.text.trim()) ?? 0,
    // Same for the length.
    noPoster:
        _poster.isEmpty &&
        (widget.initial.noPoster || widget.initial.poster.isNotEmpty),
    noAbout:
        _about.text.trim().isEmpty &&
        (widget.initial.noAbout || widget.initial.about.isNotEmpty),
    ownMinutes:
        widget.initial.ownMinutes ||
        (int.tryParse(_minutes.text.trim()) ?? 0) != widget.initial.minutes,
  );

  /// Where this part's episodes are in the title (null for a new one).
  PartRange? get _range => _isNew
      ? null
      : widget.title.partRanges
            .where((x) => x.part.id == widget.initial.id)
            .firstOrNull;

  /// "Когда смотрел": the date for the whole part, marks it watched.
  Future<void> _when() async {
    final r = _range;
    if (r == null || r.to < r.from) return;
    final vault = context.vault;
    final d = await askWatchDay(
      context,
      subtitle: partLabel(widget.title, widget.initial),
    );
    if (d == null || !mounted) return;
    setWatchDay(widget.title, r.from, r.to, d);
    await vault.save(widget.title);
    if (mounted) setState(() {});
  }

  Future<void> _posterMenu() async {
    final images = [
      for (final a in widget.title.attachments)
        if (a.kind == AttachmentKind.image) a.id,
    ];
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
                key: const Key('partPosterGallery'),
                leading: const Icon(Icons.add_photo_alternate_outlined),
                title: const Text('Сменить из галереи'),
                onTap: () => Navigator.pop(c, 'pick'),
              ),
              if (images.isNotEmpty)
                ListTile(
                  key: const Key('partPosterChoose'),
                  leading: const Icon(Icons.photo_library_outlined),
                  title: const Text('Выбрать из картинок тайтла'),
                  onTap: () => Navigator.pop(c, 'choose'),
                ),
              if (_poster.isNotEmpty)
                ListTile(
                  key: const Key('partPosterInfo'),
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Сведения'),
                  onTap: () => Navigator.pop(c, 'info'),
                ),
              if (_poster.isNotEmpty)
                ListTile(
                  key: const Key('partPosterRemove'),
                  leading: const Icon(Icons.hide_image_outlined),
                  title: const Text('Убрать постер'),
                  onTap: () => Navigator.pop(c, 'remove'),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    switch (r) {
      case 'info':
        await showMediaFacts(context, [
          for (final a in widget.title.attachments)
            if (a.id == _poster) (widget.title, a),
        ]);
      case 'pick':
        await _pickPoster();
      case 'choose':
        final id = await choosePicture(context, images, _poster);
        if (id != null && mounted) setState(() => _poster = id);
      case 'remove':
        setState(() => _poster = '');
    }
  }

  Future<void> _pickPoster() async {
    final files = await context.services.pickImages();
    if (files.isEmpty || !mounted) return;
    final a = await context.vault.addFileAttachment(
      widget.title,
      files.first,
      kind: AttachmentKind.image,
    );
    notePickedPoster(widget.title, a.id);
    if (!mounted) return;
    setState(() => _poster = a.id);
  }

  /// When this part was watched this time through, from the diary.
  String? _watched() {
    if (_isNew) return null;
    final r = widget.title.partRanges
        .where((x) => x.part.id == widget.initial.id)
        .firstOrNull;
    if (r == null) return null;
    final view = widget.title.viewNo;
    final days = [
      for (final e in widget.title.diary)
        if (e.view == view && e.to >= r.from && e.from <= r.to) e.day,
    ]..sort();
    if (days.isEmpty) return null;
    return spanLabel(days.first, days.last);
  }

  @override
  Widget build(BuildContext context) {
    final unit = progressUnits(widget.title.str('kind')).items;
    final hasPoster =
        _poster.isNotEmpty &&
        widget.title.attachments.any((a) => a.id == _poster);
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    final watched = _watched();
    // Back (arrow or gesture) keeps what was changed, like «ГОТОВО»: a
    // rewatch or score set here must not vanish. A new part left as it
    // was is not added.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final r = _result();
        final changed =
            jsonEncode(r.toJson()) != jsonEncode(widget.initial.toJson());
        Navigator.pop(context, changed ? r : null);
      },
      child: _page(context, unit, hasPoster, dim, watched),
    );
  }

  Widget _page(
    BuildContext context,
    String unit,
    bool hasPoster,
    TextStyle dim,
    String? watched,
  ) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? 'Новая часть' : 'Часть'),
        actions: [
          if (widget.canMoveUp)
            IconButton(
              key: const Key('partUp'),
              tooltip: 'Выше',
              icon: const Icon(Icons.arrow_upward),
              onPressed: () =>
                  Navigator.pop(context, TitlePart(kind: '\u0000up')),
            ),
          TextButton(
            key: const Key('partSave'),
            onPressed: () => Navigator.pop(context, _result()),
            child: const Text('ГОТОВО'),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  key: const Key('partPosterPick'),
                  borderRadius: BorderRadius.circular(8),
                  // Tap: look at it full size; long press: change it.
                  onTap: hasPoster
                      ? () =>
                            openImageViewer(context, widget.title, [_poster], 0)
                      : _pickPoster,
                  onLongPress: _posterMenu,
                  child: Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 96,
                          height: 136,
                          color: NColors.panel,
                          child: hasPoster
                              ? EncryptedImage(
                                  attachmentId: _poster,
                                  fit: BoxFit.cover,
                                  cacheWidth: 300,
                                )
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.add_photo_alternate_outlined,
                                      color: NColors.textDim,
                                    ),
                                    Text('Постер', style: dim),
                                  ],
                                ),
                        ),
                      ),
                      if (hasPoster)
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Material(
                            color: Colors.black54,
                            shape: const CircleBorder(),
                            child: InkWell(
                              key: const Key('partPosterEdit'),
                              customBorder: const CircleBorder(),
                              onTap: _posterMenu,
                              child: const Padding(
                                padding: EdgeInsets.all(5),
                                child: Icon(
                                  Icons.edit,
                                  size: 16,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final k in partKinds)
                        ChoiceChip(
                          key: Key('partKind_$k'),
                          showCheckmark: false,
                          avatar: Icon(partIcon(k), size: 16),
                          label: Text(k),
                          visualDensity: VisualDensity.compact,
                          selected: _kind == k,
                          onSelected: (_) => setState(() {
                            _kind = k;
                            if (k == 'Фильм' && _count.text.isEmpty) {
                              _count.text = '1';
                            }
                          }),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('partName'),
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Название (можно пусто)',
                hintText: 'Ultra Romantic, «Первый поцелуй…»',
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('partCount'),
                    controller: _count,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: unit),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const Key('partYear'),
                    controller: _year,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Год'),
                  ),
                ),
              ],
            ),
            if (!isRead(widget.title))
              TextField(
                key: const Key('partMinutes'),
                controller: _minutes,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: _kind == 'Фильм'
                      ? 'Длительность, мин'
                      : 'Минут в серии',
                  hintText: 'из Shikimori; для календаря и статистики',
                ),
              ),
            TextField(
              key: const Key('partSeason'),
              controller: _season,
              decoration: const InputDecoration(
                labelText: 'Часть сезона (можно пусто)',
                hintText: 'Тысячелетняя кровавая война',
                helperText:
                    'Части подряд с одним названием — один сезон из частей',
              ),
            ),
            if (_before case final prev?)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('partJoinPrev'),
                  icon: const Icon(Icons.layers, size: 18),
                  label: Text(
                    prev.season.isNotEmpty
                        ? 'В сезон «${prev.season}»'
                        : 'Вместе с «${partLabel(widget.title, prev)}» — один сезон',
                  ),
                  onPressed: () => setState(() {
                    _season.text = prev.season.isNotEmpty
                        ? prev.season
                        : (prev.name.isNotEmpty
                              ? prev.name
                              : partLabel(widget.title, prev));
                  }),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text('Оценка', style: dim),
                const Spacer(),
                RatingLabel(value: _rating, size: 22, empty: 'нет'),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 1; i <= 10; i++)
                  ChoiceChip(
                    key: Key('partRate_$i'),
                    label: Text('$i'),
                    showCheckmark: false,
                    selected: _rating == i,
                    selectedColor: episodeColor(i).withValues(alpha: 0.35),
                    onSelected: (_) =>
                        setState(() => _rating = _rating == i ? 0 : i),
                  ),
              ],
            ),
            if (_kind == 'Сезон') ...[
              const SizedBox(height: 8),
              TextField(
                key: const Key('partSeasonNo'),
                controller: _seasonNo,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Номер сезона',
                  hintText: 'по порядку',
                  helperText:
                      'Например 2, если 1-й сезон смотрел давно и в заметку '
                      'не добавлял. Следующие сезоны пойдут дальше.',
                  helperMaxLines: 3,
                ),
              ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('partSoonSwitch'),
              contentPadding: EdgeInsets.zero,
              value: _soon,
              title: const Text('Ещё не вышел (анонс)'),
              subtitle: Text(
                'Не считается в сериях, отметить нельзя',
                style: dim,
              ),
              onChanged: (v) => setState(() => _soon = v),
            ),
            if (_soon || _out.isNotEmpty)
              ListTile(
                key: const Key('partOut'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text(
                  _out.isEmpty
                      ? 'Дата выхода — не знаю'
                      : 'Выходит ${_outLabel(_out)}',
                ),
                subtitle: Text(
                  'В этот день на главной: «Сегодня выходит»',
                  style: dim,
                ),
                trailing: _out.isEmpty
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: const Key('partOutCalendar'),
                            tooltip: 'В календарь',
                            icon: const Icon(Icons.event_available_outlined),
                            onPressed: () => addReleaseToCalendar(
                              context,
                              Release(
                                widget.title,
                                partLabel(widget.title, _result()),
                                DateTime.parse(_out),
                              ),
                            ),
                          ),
                          IconButton(
                            key: const Key('partOutClear'),
                            tooltip: 'Убрать дату',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => _out = ''),
                          ),
                        ],
                      ),
                onTap: _pickOut,
              ),
            if (!_soon)
              SwitchListTile(
                key: const Key('partSkipSwitch'),
                contentPadding: EdgeInsets.zero,
                value: _skip,
                title: const Text('Пропущу — не буду смотреть'),
                subtitle: Text(
                  'Рекап и т.п.: считается пройденным, без даты в дневнике',
                  style: dim,
                ),
                onChanged: (v) => setState(() => _skip = v),
              ),
            if (!_skip)
              SwitchListTile(
                key: const Key('partExtraSwitch'),
                contentPadding: EdgeInsets.zero,
                value: _extra,
                title: const Text('Доп — можно потом'),
                subtitle: Text(
                  'OVA, спешл, побочная история: без неё тайтл всё равно '
                  '«Просмотрено»',
                  style: dim,
                ),
                onChanged: (v) => setState(() => _extraSet = v),
              ),
            if (!_isNew && !_soon) ...[
              const SizedBox(height: 10),
              Text('Просмотр', style: dim),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      watched == null
                          ? 'Дат в дневнике нет'
                          : '${isRead(widget.title) ? 'Читал' : 'Смотрел'}: $watched',
                      key: const Key('partWatched'),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('partWhen'),
                    icon: const Icon(Icons.event, size: 18),
                    label: Text(
                      watched == null
                          ? watchWords(widget.title).when
                          : 'Изменить',
                    ),
                    onPressed: (_range?.to ?? 0) >= (_range?.from ?? 1)
                        ? _when
                        : null,
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Сколько раз ${isRead(widget.title) ? 'читал' : 'смотрел'}',
                    ),
                  ),
                  IconButton(
                    key: const Key('partTimesLess'),
                    icon: const Icon(Icons.remove),
                    onPressed: _rewatches.isEmpty
                        ? null
                        : () => setState(() => _rewatches.removeLast()),
                  ),
                  Text(
                    '×${_rewatches.length + 1}',
                    key: const Key('partTimes'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  IconButton(
                    key: const Key('partTimesMore'),
                    icon: const Icon(Icons.add),
                    onPressed: () => setState(() => _rewatches.add('')),
                  ),
                ],
              ),
              for (final (i, d) in _rewatches.indexed)
                Row(
                  key: Key('partRewatch_$i'),
                  children: [
                    const Icon(Icons.replay, size: 16),
                    const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        key: Key('partRewatchDay_$i'),
                        onTap: () async {
                          final v = await askWatchDay(
                            context,
                            title: 'Когда пересматривал?',
                          );
                          if (v != null) setState(() => _rewatches[i] = v);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            '${timesLabel(i + 2)} · '
                            '${d.isEmpty ? 'когда — указать' : dayLabel(d)}',
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() => _rewatches.removeAt(i)),
                    ),
                  ],
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('partRewatch'),
                  icon: const Icon(Icons.replay),
                  label: Text('${watchWords(widget.title).again} ещё раз'),
                  onPressed: () async {
                    final d = await askWatchDay(
                      context,
                      title: 'Когда пересматривал?',
                    );
                    if (d == null) return;
                    setState(() => _rewatches.add(d));
                  },
                ),
              ),
            ],
            const SizedBox(height: 8),
            TextField(
              key: const Key('partAbout'),
              controller: _about,
              minLines: 1,
              maxLines: 12,
              decoration: const InputDecoration(
                labelText: 'Описание — о чём эта часть',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('partNote'),
              controller: _note,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(labelText: 'Заметка'),
            ),
            if (!_isNew) ...[
              const SizedBox(height: 24),
              OutlinedButton.icon(
                key: const Key('partDelete'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: NColors.danger,
                ),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Удалить часть'),
                onPressed: () => Navigator.pop(context, TitlePart(kind: '')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
