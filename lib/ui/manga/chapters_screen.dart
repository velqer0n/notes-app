/// The chapters of a title: the card in its note, the whole list, and what
/// can be done with several of them (read, sent away, deleted).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../part_lock.dart';
import '../web/web_photos_screen.dart' show openWebPhotos;

import 'chapters_order.dart';
import '../compare/compare_screen.dart';
import '../../data/chapter_twins.dart';
import '../../data/manga.dart';
import '../../data/manga_archive.dart';
import '../../data/models.dart';
import '../../data/story.dart' show manyWord;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show setReminder;
import '../save_chapters.dart';
import '../folder_pack_ui.dart' show packSize;
import '../theme.dart';
import '../../data/page_fix.dart' show oldPagesOf;
import 'comic_about.dart';
import 'comic_check_screen.dart';
import 'comic_words_ui.dart';
import 'cuts_screen.dart';
import '../../services/background_work.dart';
import '../../services/chapter_finder.dart';
import '../../services/whole_comic_maker.dart';
import '../../services/comic_words.dart';
import 'manga_archive_ui.dart';
import 'manga_reader.dart';
import 'pages_screen.dart';
import 'phone_folder_screen.dart';
import '../../services/strip_maker.dart' show triesOf;
import 'scenes_screen.dart';
import 'split_screen.dart';
import '../widgets/quiet_builder.dart';
import '../widgets/watch_day.dart';
import '../../data/title_parts.dart' show isRead;
import 'photo_twins.dart';
import '../widgets/up_button.dart';

String chaptersWord(int n) => '$n ${manyWord(n, 'глава', 'главы', 'глав')}';

/// What came of putting a whole comic together.
String wholeSaid(WholeMade r) {
  final o = r.order;
  String names(List<int> l) =>
      [for (final i in l) '«${r.from[i].label}»'].join(', ');
  return [
    if (r.chapter case final c?)
      '«${c.name}»: ${c.pages} стр. из файлов: ${o.files.length}. Прежние '
          'главы на месте'
    else if (o.files.length > 1)
      'Всё уже есть в ${names([o.files.first])}, остальные можно удалить'
    else
      'Собирать не из чего',
    if (o.changed > 0) 'с отличиями, оставлены обе: ${o.changed}',
    if (o.doubtful > 0) 'проверьте порядок, мест: ${o.doubtful}',
    if (o.apart.isNotEmpty) 'нет общих страниц: ${names(o.apart)}',
    if (o.editions.isNotEmpty) 'другой язык или версия: ${names(o.editions)}',
  ].join('; ');
}

/// More chapters from the phone, right into [n].
Future<void> addChapters(BuildContext context, Node n) =>
    addPhoneFolder(context, n.parentId, titleId: n.id);

/// Why a chapter does not open, and how it comes back.
Future<void> explainAway(BuildContext context, Node n, Chapter c) =>
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        scrollable: true,
        key: const Key('chapterAway'),
        title: Text('${c.label} в архиве'),
        content: Text(
          'Страниц на телефоне нет: вы отправили их в архив и освободили '
          'место. Найдите в Телеграме файл «${safeFileName(n.displayTitle)} '
          '…» с этой главой, скачайте его и нажмите «Поделиться» → Notty '
          '(или «Вернуть из файла» здесь). Глава встанет на своё место.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(d);
              unawaited(takeBackFromFile(context));
            },
            child: const Text('ВЕРНУТЬ ИЗ ФАЙЛА'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('ПОНЯТНО'),
          ),
        ],
      ),
    );

/// «Читать: глава 80» and the way to the list, in the note of the title.
class ChaptersCard extends StatelessWidget {
  final Node node;
  const ChaptersCard({super.key, required this.node});

  @override
  Widget build(BuildContext context) {
    final list = [
      for (final c in chaptersOf(node))
        if (c.of.isEmpty) c,
    ];
    if (list.isEmpty) return const SizedBox.shrink();
    final next = nextChapter(node);
    final at = mangaPlace(node);
    final going = next != null && at?.chapter == next.id && at!.page > 0;
    final read = list.where((c) => c.read).length;
    final away = list.where((c) => c.away).length;
    final before = chaptersBefore(node);
    Future<void> answer(bool read) async {
      final vault = context.vault;
      final day = read
          ? await askWatchDay(
              context,
              read: true,
              subtitle: before == 1 ? 'Глава 1' : 'Главы 1–$before',
            )
          : '';
      if (day == null) return;
      setChaptersBefore(node, before, read, day: day);
      await vault.save(node);
    }

    final all = list.first.number.isEmpty || list.length == 1
        ? ''
        : ' · ${list.first.number}–${list.last.number}';
    return Container(
      key: const Key('chaptersCard'),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('chaptersOpen'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => unawaited(openChapters(context, node)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  const Icon(Icons.auto_stories),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${chaptersWord(list.length)}$all',
                          style: const TextStyle(fontSize: 16),
                        ),
                        Text(
                          [
                            read == 0
                                ? (going ? 'начато' : 'не начато')
                                : 'прочитано $read из ${list.length}',
                            if (away > 0) 'в архиве $away',
                          ].join(' · '),
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: NColors.textDim),
                ],
              ),
            ),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: read / list.length,
              minHeight: 3,
              backgroundColor: Colors.transparent,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.icon(
              key: const Key('chaptersRead'),
              icon: Icon(
                next?.away ?? false ? Icons.cloud_download : Icons.play_arrow,
              ),
              label: Text(
                next == null
                    ? 'Перечитать'
                    : '${going
                              ? 'Продолжить'
                              : read > 0
                              ? 'Дальше'
                              : 'Читать'}'
                          // The only one, called as its file: nothing to say.
                          '${list.length == 1 && next.number.isEmpty ? '' : ': ${next.label}'}'
                          '${going ? ', стр. ${at.page + 1}' : ''}',
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () => unawaited(readManga(context, node)),
            ),
          ),
          TextButton.icon(
            key: const Key('chaptersAdd'),
            icon: const Icon(Icons.add, size: 20),
            label: const Text('Добавить главы'),
            onPressed: () => unawaited(addChapters(context, node)),
          ),
          if (before > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 4, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      before == 1
                          ? 'Глава 1 уже прочитана?'
                          : 'Главы 1–$before уже прочитаны?',
                      style: TextStyle(color: NColors.textDim, fontSize: 13),
                    ),
                  ),
                  TextButton(
                    key: const Key('beforeNo'),
                    onPressed: () => unawaited(answer(false)),
                    child: const Text('НЕТ'),
                  ),
                  TextButton(
                    key: const Key('beforeYes'),
                    onPressed: () => unawaited(answer(true)),
                    child: const Text('ДА'),
                  ),
                ],
              ),
            ),
          if (before > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('ownComic'),
                onPressed: () => unawaited(makeOwnComic(context, node)),
                child: const Text('Это отдельный комикс: считать с главы 1'),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> openChapters(BuildContext context, Node n) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => ChaptersScreen(nodeId: n.id)),
);

class ChaptersScreen extends StatefulWidget {
  final String nodeId;

  /// The chapter being read.
  final String? now;

  /// Opened from the reader: a tap gives the chapter back.
  final bool pick;
  const ChaptersScreen({
    super.key,
    required this.nodeId,
    this.now,
    this.pick = false,
  });

  @override
  State<ChaptersScreen> createState() => _ChaptersScreenState();
}

class _ChaptersScreenState extends State<ChaptersScreen> {
  final _chosen = <String>{};
  static const _row = 60.0;

  /// Only what is not read; the order is kept for all comics.
  bool _fresh = false;
  bool get _back => context.app.settings.views['chapters.back'] == true;
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  /// The line touched says how it is read: as it is, or translated.
  Future<void> _read(Node n, Chapter c, String? lang) async {
    if (wordsShown(n) != lang && c.words.isNotEmpty) {
      await showWords(context.vault, n, lang);
      if (!mounted) return;
    }
    await readManga(context, n, c);
  }

  Future<void> _dropWords(Node n, Chapter c, String lang) async {
    final v = context.vault, s = context.services;
    if (!await confirm(
      context,
      'Удалить перевод?',
      message:
          '«${wordsTitle(c, lang)}». Сама глава останется, как есть; '
          'исправления в этом переводе пропадут',
      ok: 'УДАЛИТЬ',
    )) {
      return;
    }
    await saveWords(v, s, n, c.id, lang, null);
    if (wordsShown(n) == lang && !wordsOf(n).contains(lang)) {
      await showWords(v, n, null);
    }
    ComicTranslator.of(v).changed();
  }

  Widget _wordsRow(
    Node n,
    Chapter c,
    String lang, {
    required bool on,
    required bool some,
  }) => ListTile(
    key: Key('chapterWords_${c.id}_$lang'),
    selected: on,
    contentPadding: const EdgeInsets.only(left: 32, right: 8),
    leading: Icon(
      Icons.translate,
      size: 20,
      color: on ? context.accent : NColors.textDim,
    ),
    title: Text(
      wordsTitle(c, lang),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 14.5),
    ),
    trailing: some
        ? null
        : IconButton(
            key: Key('chapterWordsDrop_${c.id}_$lang'),
            tooltip: 'Удалить перевод',
            icon: Icon(Icons.close, size: 20, color: NColors.textDim),
            onPressed: () => _dropWords(n, c, lang),
          ),
    onTap: some ? () => _toggle(c.id) : () => unawaited(_read(n, c, lang)),
  );

  void _toggle(String id) => setState(
    () => _chosen.contains(id) ? _chosen.remove(id) : _chosen.add(id),
  );

  Future<void> _mark(Node n, bool read) async {
    final vault = context.vault;
    final ids = {..._chosen};
    final fresh = chaptersOf(n)
        .where((c) => ids.contains(c.id) && !c.read)
        .length;
    final day = read && fresh > 0 && isRead(n)
        ? await askWatchDay(context, read: true, subtitle: chaptersWord(fresh))
        : '';
    if (day == null || !mounted) return;
    markChapters(n, ids, read, day: day);
    setState(_chosen.clear);
    await vault.save(n);
  }

  Future<void> _rename(Node n, List<Chapter> picked) async {
    final vault = context.vault;
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _RenameDialog(node: n, chapters: picked),
    );
    if (done != true || !mounted) return;
    setState(_chosen.clear);
    await vault.save(n);
  }

  Future<void> _delete(Node n) async {
    final vault = context.vault;
    final ids = {..._chosen};
    final ok = await confirm(
      context,
      'Удалить ${chaptersWord(ids.length)}?',
      message:
          'Удалятся и страницы, и отметки. Чтобы только освободить место, '
          'отправьте главы в архив.',
      ok: 'УДАЛИТЬ',
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(_chosen.clear);
    await deleteChapters(vault, n, ids);
  }

  /// The longest chapter: it may be several in one file.
  static Chapter? _long(List<Chapter> all) {
    Chapter? best;
    for (final c in all) {
      if (!c.away && c.pages >= 4 && c.pages > (best?.pages ?? 0)) best = c;
    }
    return best;
  }

  /// The same chapters got twice: (the fullest, what it has all of).
  List<(Chapter, Chapter)> _same = const [];
  String _sameAt = '';
  Future<void> _lookSame(Node n, List<Chapter> all) async {
    final at = [for (final c in all) '${c.att}${c.number}${c.name}'].join('|');
    if (at == _sameAt) return;
    _sameAt = at;
    final l = await sameChapters(context.vault, n);
    if (mounted && at == _sameAt) setState(() => _same = l);
  }

  Future<void> _dropSame(Node n) async {
    final vault = context.vault;
    final l = _same;
    final ok = await confirm(
      context,
      'Убрать лишние копии: ${l.length}?',
      message: [
        for (final (keep, c) in l.take(8))
          '${keep.label}: останется ${keep.pages} стр., '
              'уйдёт ${c.pages} стр.',
        if (l.length > 8) 'и ещё ${l.length - 8}',
      ].join('\n'),
      ok: 'УБРАТЬ',
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _same = const []);
    await dropSame(vault, n, l);
  }

  /// How many chapters the files say are in the only long one.
  int _inside = 0;
  String _lookedAt = '';
  Future<void> _lookInside(Node n, List<Chapter> all) async {
    final c = _long(all);
    if (c == null || c.pages < 40 || all.length > 2 || _lookedAt == c.att) {
      return;
    }
    _lookedAt = c.att;
    try {
      final f = await ChapterFinder.of(context.vault).look(n, c);
      final many = f.cuts.where((c) => c.on).length;
      if (mounted && many > 1) setState(() => _inside = many);
    } catch (_) {
      // Only a hint.
    }
  }

  Future<void> _join(Node n, List<Chapter> l) async {
    final v = context.vault, s = context.services;
    if (!await confirm(
      context,
      'Соединить ${chaptersWord(l.length)} в одну?',
      message:
          'Получится «${l.first.label}», ${l.fold(0, (a, c) => a + c.pages)} '
          'стр. Страницы пойдут в том же порядке и не изменятся',
      ok: 'СОЕДИНИТЬ',
    )) {
      return;
    }
    Toasts.instance.show('Соединяю…');
    try {
      final c = await joinChapters(v, s, n, [for (final c in l) c.id]);
      Toasts.instance.show(
        c == null ? 'Главы с тех пор изменились' : 'Теперь это «${c.label}»',
      );
    } catch (e) {
      Toasts.instance.show('Не соединилось, главы остались: $e');
    }
  }

  Future<void> _whole(Node n, List<Chapter> l) async {
    final v = context.vault, s = context.services;
    if (!await confirm(
      context,
      'Собрать целый комикс?',
      message:
          'Для неполных файлов одного комикса. Порядок берётся из общих '
          'страниц, повторы не попадут, страницы с отличиями останутся обе. '
          'Получится новая глава, выбранные не изменятся',
      ok: 'СОБРАТЬ',
    )) {
      return;
    }
    final work = BackgroundWork.instance;
    var stop = false;
    final task = work.start(
      s,
      'Собираю целый комикс',
      onStop: () => stop = true,
    );
    try {
      await work.turn(task);
      final r = await makeWhole(
        v,
        s,
        n,
        [for (final c in l) c.id],
        progress: (t, x) => work.update(task, line: t, progress: x),
        stopped: () => stop,
      );
      work.finish(
        task,
        result: r == null
            ? (stop ? 'Остановлено' : 'Главы с тех пор изменились')
            : wholeSaid(r),
      );
    } catch (e) {
      work.finish(task, result: 'Не собралось: $e', failed: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final n = vault.get(widget.nodeId);
        final all = n == null ? const <Chapter>[] : chaptersOf(n);
        final list = [
          for (final c in _back ? all.reversed : all)
            if (!_fresh || !c.read) c,
        ];
        // A translation stands as a line of its own under its chapter.
        final rows = <(Chapter, String?)>[
          for (final c in list) ...[
            (c, null),
            if (!widget.pick && !c.away)
              for (final l in c.words.keys)
                if (l != readOnly) (c, l),
          ],
        ];
        final lang = n == null ? null : wordsShown(n);
        final now = widget.now ?? (n == null ? null : nextChapter(n)?.id);
        _chosen.removeWhere((id) => !all.any((c) => c.id == id));
        if (n != null) unawaited(_lookInside(n, all));
        if (n != null) unawaited(_lookSame(n, all));
        final some = _chosen.isNotEmpty;
        final tries = n == null ? const <Chapter>[] : triesOf(n);
        final picked = all.where((c) => _chosen.contains(c.id)).toList();
        final here = picked.where((c) => !c.away).toList();
        _scroll ??= ScrollController(
          initialScrollOffset:
              (rows.indexWhere((r) => r.$1.id == now) - 3).clamp(0, 1 << 20) *
              _row,
        );
        return PopScope(
          canPop: !some,
          onPopInvokedWithResult: (did, _) {
            if (!did) setState(_chosen.clear);
          },
          child: Scaffold(
            appBar: some
                ? AppBar(
                    leading: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(_chosen.clear),
                    ),
                    title: Text(
                      '${_chosen.length} · '
                      '${packSize(here.fold(0, (a, c) => a + c.size))}',
                    ),
                    actions: [
                      if (here.length == 1 && picked.length == 1)
                        IconButton(
                          key: const Key('chapterPages'),
                          tooltip: 'Страницы: заменить, добавить, удалить',
                          icon: const Icon(Icons.auto_stories_outlined),
                          onPressed: () {
                            setState(_chosen.clear);
                            unawaited(openPages(context, n!, here.single));
                          },
                        ),
                      if (picked.length <= 2 && here.length == picked.length)
                        IconButton(
                          key: const Key('chaptersCompare'),
                          tooltip: picked.length == 2
                              ? 'Сравнить эти две'
                              : 'Сравнить с другой версией',
                          icon: const Icon(Icons.compare),
                          onPressed: () {
                            final l = [
                              for (final c in here)
                                ?CompareSide.ofChapter(n!, c),
                            ];
                            if (l.length != picked.length) return;
                            setState(_chosen.clear);
                            unawaited(
                              l.length == 2
                                  ? openCompare(context, l[0], l[1])
                                  : compareWith(context, l.single),
                            );
                          },
                        ),
                      if (picked.length == 1 &&
                          all.first.id != picked.single.id)
                        IconButton(
                          key: const Key('chaptersBefore'),
                          tooltip: 'Прочитано всё до этой',
                          icon: const Icon(Icons.playlist_add_check),
                          onPressed: () {
                            final at = all.indexWhere(
                              (c) => c.id == picked.single.id,
                            );
                            _chosen
                              ..clear()
                              ..addAll([for (final c in all.take(at)) c.id]);
                            unawaited(_mark(n!, true));
                          },
                        ),
                      if (here.isNotEmpty)
                        PopupMenuButton<String>(
                          key: const Key('chaptersPicked'),
                          onSelected: (k) {
                            final l = [...here];
                            setState(_chosen.clear);
                            unawaited(switch (k) {
                              'join' => _join(n!, l),
                              'whole' => _whole(n!, l),
                              'cut' => openCuts(context, n!, l.single),
                              'add' => openPages(
                                context,
                                n!,
                                l.single,
                                add: -1,
                              ),
                              'scenes' => openScenes(
                                context,
                                n!,
                                stripChapters(n, l),
                              ),
                              _ => shareChapters(context, n!, l),
                            });
                          },
                          itemBuilder: (_) => [
                            if (here.length == 1 && picked.length == 1)
                              const PopupMenuItem(
                                key: Key('chapterAdd'),
                                value: 'add',
                                child: Text('Добавить фото, GIF'),
                              ),
                            const PopupMenuItem(
                              key: Key('chaptersShare'),
                              value: 'share',
                              child: Text('Поделиться'),
                            ),
                            if (stripChapters(n!, here).isNotEmpty)
                              const PopupMenuItem(
                                key: Key('chaptersScenesOf'),
                                value: 'scenes',
                                child: Text('Умная обрезка'),
                              ),
                            if (here.length == picked.length)
                              if (picked.length > 1) ...const [
                                PopupMenuItem(
                                  key: Key('chaptersJoin'),
                                  value: 'join',
                                  child: Text('Соединить в одну главу'),
                                ),
                                PopupMenuItem(
                                  key: Key('chaptersWhole'),
                                  value: 'whole',
                                  child: Text('Собрать целый из неполных'),
                                ),
                              ] else if (picked.single.pages > 1)
                                const PopupMenuItem(
                                  key: Key('chaptersCut'),
                                  value: 'cut',
                                  child: Text('Разбить на главы'),
                                ),
                          ],
                        ),
                      IconButton(
                        key: const Key('chaptersAll'),
                        tooltip: 'Выбрать все',
                        icon: const Icon(Icons.select_all),
                        onPressed: () => setState(
                          () => _chosen.addAll([for (final c in list) c.id]),
                        ),
                      ),
                    ],
                  )
                : AppBar(
                    title: Text(n?.displayTitle ?? 'Главы'),
                    actions: [
                      if (all.length > 1)
                        PopupMenuButton<String>(
                          key: const Key('chaptersLook'),
                          tooltip: 'Какие главы показать',
                          icon: Icon(
                            Icons.filter_list,
                            color: _fresh || _back ? context.accent : null,
                          ),
                          onSelected: (v) {
                            if (v == 'back') {
                              context.app.keepView('chapters.back', !_back);
                            } else {
                              _fresh = !_fresh;
                            }
                            setState(() {});
                            if (_scroll!.hasClients) _scroll!.jumpTo(0);
                          },
                          itemBuilder: (_) => [
                            CheckedPopupMenuItem(
                              key: const Key('chaptersUnread'),
                              value: 'unread',
                              checked: _fresh,
                              child: const Text('Только непрочитанные'),
                            ),
                            CheckedPopupMenuItem(
                              key: const Key('chaptersBack'),
                              value: 'back',
                              checked: _back,
                              child: const Text('Сначала последние'),
                            ),
                          ],
                        ),
                      PopupMenuButton<String>(
                        key: const Key('chaptersMenu'),
                        onSelected: (v) => unawaited(switch (v) {
                          'save' => saveChapters(context, n!, [
                            for (final c in all)
                              if (!c.away) c,
                          ]),
                          'send' => sendToArchive(context, n!, {
                            for (final c in all)
                              if (!c.away) c.id,
                          }),
                          'remind' => setReminder(
                            context,
                            n!,
                            repeat: Repeat.week,
                            text: 'Проверить новую главу',
                          ),
                          'free' => freeSpaceOf(context, n!),
                          'back' => takeBackFromFile(context),
                          'split' => openSplit(context, n!),
                          'one' => makeOwnComic(context, n!),
                          'about' => editAboutOf(context, n!),
                          'order' => Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  ChaptersOrderScreen(nodeId: n!.id),
                            ),
                          ),
                          'twins' => lookForPhotoTwins(
                            context.services,
                            context.vault,
                            [
                              for (final c in all)
                                if (!c.away) (n!.id, c.id),
                            ],
                          ),
                          'web' => openWebPhotos(context, node: n!),
                          'check' => checkComic(context, n!),
                          'words' => comicWordsSheet(context, n!),
                          'cuts' => openCuts(context, n!, _long(all)!),
                          'scenes' => openScenes(context, n!, stripChapters(n)),
                          'old' => askDropOldPages(context, n!, {
                            ...oldPagesOf(n).keys,
                          }),
                          _ => addChapters(context, n!),
                        }),
                        itemBuilder: (_) => [
                          if (all.length > 1)
                            const PopupMenuItem(
                              key: Key('chaptersOrder'),
                              value: 'order',
                              child: Text('Порядок глав'),
                            ),
                          if (all.any((c) => !c.away))
                            const PopupMenuItem(
                              key: Key('chaptersSave'),
                              value: 'save',
                              child: Text('Скачать все главы'),
                            ),
                          if (all.any((c) => !c.away))
                            const PopupMenuItem(
                              key: Key('chaptersWords'),
                              value: 'words',
                              child: Text('Перевод на другой язык'),
                            ),
                          if (n != null && stripChapters(n).isNotEmpty)
                            const PopupMenuItem(
                              key: Key('chaptersScenes'),
                              value: 'scenes',
                              child: Text('Умная обрезка'),
                            ),
                          if (_long(all) case final c?)
                            PopupMenuItem(
                              key: const Key('chaptersCuts'),
                              value: 'cuts',
                              child: Text(
                                all.length == 1
                                    ? 'Разбить на главы'
                                    : 'Разбить «${c.label}» на главы',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          if (all.any((c) => !c.away))
                            const PopupMenuItem(
                              key: Key('chaptersCheck'),
                              value: 'check',
                              child: Text('Проверить и заменить страницы'),
                            ),
                          if (all.any((c) => !c.away))
                            const PopupMenuItem(
                              key: Key('chaptersTwins'),
                              value: 'twins',
                              child: Text('Те же фото в заметках'),
                            ),
                          if (n != null && oldPagesOf(n).isNotEmpty)
                            const PopupMenuItem(
                              key: Key('chaptersOld'),
                              value: 'old',
                              child: Text('Убрать прежние страницы'),
                            ),
                          if (n?.data['template'] == 'title')
                            const PopupMenuItem(
                              key: Key('chaptersAbout'),
                              value: 'about',
                              child: Text('Автор, художник, перевод'),
                            ),
                          const PopupMenuItem(
                            key: Key('chaptersSend'),
                            value: 'send',
                            child: Text('Отправить всё в архив'),
                          ),
                          if (all.any((c) => !c.away && c.sent > 0))
                            const PopupMenuItem(
                              key: Key('chaptersFree'),
                              value: 'free',
                              child: Text('Освободить место'),
                            ),
                          const PopupMenuItem(
                            value: 'back',
                            child: Text('Вернуть главы из файла'),
                          ),
                          PopupMenuItem(
                            key: const Key('chaptersRemind'),
                            value: 'remind',
                            child: Text(
                              n?.reminder == null
                                  ? 'Напоминать о новой главе'
                                  : 'Напоминание',
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'folder',
                            child: Text('Добавить главы с телефона'),
                          ),
                          const PopupMenuItem(
                            key: Key('chaptersWeb'),
                            value: 'web',
                            child: Text('Скачать главы с сайта'),
                          ),
                          if (countedFromOne(all).isNotEmpty)
                            const PopupMenuItem(
                              key: Key('chaptersOne'),
                              value: 'one',
                              child: Text('Считать главы с 1'),
                            ),
                          if (all.length > 1)
                            const PopupMenuItem(
                              key: Key('chaptersSplit'),
                              value: 'split',
                              child: Text('Разделить на разные заметки'),
                            ),
                        ],
                      ),
                    ],
                  ),
            floatingActionButton: some || widget.pick || all.isEmpty
                ? null
                : FloatingActionButton.extended(
                    key: const Key('chaptersGo'),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(
                      nextChapter(n!) == null
                          ? 'Перечитать'
                          : mangaPlace(n) == null && all.every((c) => !c.read)
                          ? 'Читать'
                          : 'Продолжить',
                    ),
                    onPressed: () => unawaited(readManga(context, n)),
                  ),
            body: Column(
              children: [
                if (_same.isNotEmpty && !some && !widget.pick)
                  ListTile(
                    key: const Key('chaptersSame'),
                    leading: const Icon(Icons.layers_outlined),
                    title: Text('Лишние копии глав: ${_same.length}'),
                    subtitle: const Text(
                      'Все их страницы есть в более полной такой же главе',
                    ),
                    trailing: Text(
                      'УБРАТЬ',
                      style: TextStyle(color: context.accent),
                    ),
                    onTap: () => unawaited(_dropSame(n!)),
                  ),
                if (_inside > 1 &&
                    !some &&
                    !widget.pick &&
                    _long(all)?.att == _lookedAt)
                  ListTile(
                    key: const Key('chaptersInside'),
                    leading: const Icon(Icons.content_cut),
                    title: Text(
                      'Похоже, здесь ${chaptersWord(_inside)} в одном файле',
                    ),
                    trailing: Text(
                      'РАЗБИТЬ',
                      style: TextStyle(color: context.accent),
                    ),
                    onTap: () => openCuts(context, n!, _long(all)!),
                  ),
                if (tries.length > 1 && !some && !widget.pick)
                  Padding(
                    key: const Key('triesAll'),
                    padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                    child: Row(
                      children: [
                        Expanded(child: Text('Новых обрезок: ${tries.length}')),
                        TextButton(
                          key: const Key('triesNo'),
                          onPressed: () => unawaited(
                            settleTries(context, n!, tries, take: false),
                          ),
                          child: const Text('УБРАТЬ ВСЕ'),
                        ),
                        TextButton(
                          key: const Key('triesYes'),
                          onPressed: () => unawaited(
                            settleTries(context, n!, tries, take: true),
                          ),
                          child: const Text('ЗАМЕНИТЬ ВСЕ'),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: list.isEmpty && all.isNotEmpty
                      ? const Center(child: Text('Всё прочитано'))
                      : UpButton(
                          child: ListView.builder(
                            padding: const EdgeInsets.only(bottom: 84),
                            controller: _scroll,
                            itemExtent: _row,
                            itemCount: rows.length,
                            itemBuilder: (context, i) {
                              final (c, words) = rows[i];
                              if (words != null) {
                                return _wordsRow(
                                  n!,
                                  c,
                                  words,
                                  on: c.id == now && lang == words,
                                  some: some,
                                );
                              }
                              final on = _chosen.contains(c.id);
                              return ListTile(
                                key: Key('chapter_${c.id}'),
                                selected: on || c.id == now,
                                leading: Icon(
                                  on
                                      ? Icons.check_circle
                                      : c.read
                                      ? Icons.done_all
                                      : c.id == now
                                      ? Icons.play_arrow
                                      : Icons.circle_outlined,
                                  color: on || c.id == now
                                      ? context.accent
                                      : c.read
                                      ? NColors.textDim
                                      : NColors.textDim.withValues(alpha: 0.4),
                                ),
                                title: Text(
                                  c.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: c.read || c.away
                                      ? TextStyle(color: NColors.textDim)
                                      : null,
                                ),
                                subtitle: Text(
                                  [
                                    if (c.pages > 0)
                                      c.lack > 0
                                          ? '${c.pages} стр. из ${c.pages + c.lack}'
                                          : '${c.pages} стр.',
                                    c.away ? 'в архиве' : packSize(c.size),
                                    if (c.read) 'прочитано',
                                    if (!c.away && c.sent > 0)
                                      'есть копия в архиве',
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                                trailing: c.away
                                    ? Icon(
                                        Icons.cloud_outlined,
                                        color: NColors.textDim,
                                      )
                                    : !some &&
                                          !widget.pick &&
                                          tries.any((x) => x.id == c.id)
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          TextButton(
                                            key: Key('tryYes_${c.id}'),
                                            onPressed: () => unawaited(
                                              settleTries(context, n!, [
                                                c,
                                              ], take: true),
                                            ),
                                            child: const Text('ЗАМЕНИТЬ'),
                                          ),
                                          IconButton(
                                            key: Key('tryNo_${c.id}'),
                                            tooltip: 'Не надо, убрать',
                                            icon: const Icon(Icons.close),
                                            onPressed: () => unawaited(
                                              settleTries(context, n!, [
                                                c,
                                              ], take: false),
                                            ),
                                          ),
                                        ],
                                      )
                                    : null,
                                onTap: some
                                    ? () => _toggle(c.id)
                                    : c.away
                                    ? () =>
                                          unawaited(explainAway(context, n!, c))
                                    : widget.pick
                                    ? () => Navigator.pop(context, c)
                                    : () => unawaited(_read(n!, c, null)),
                                onLongPress: () => _toggle(c.id),
                              );
                            },
                          ),
                        ),
                ),
              ],
            ),
            bottomNavigationBar: !some
                ? null
                : BottomAppBar(
                    height: 68,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _act(
                          'chMark',
                          picked.every((c) => c.read)
                              ? Icons.remove_done
                              : Icons.done_all,
                          picked.every((c) => c.read)
                              ? 'Не читал'
                              : 'Прочитано',
                          () => _mark(n!, !picked.every((c) => c.read)),
                        ),
                        _act(
                          'chSave',
                          Icons.download,
                          'Скачать',
                          here.isEmpty
                              ? null
                              : () {
                                  final l = [...here];
                                  setState(_chosen.clear);
                                  unawaited(saveChapters(context, n!, l));
                                },
                        ),
                        _act(
                          'chWords',
                          Icons.translate,
                          'Перевести',
                          here.isEmpty
                              ? null
                              : () {
                                  final l = [...here];
                                  setState(_chosen.clear);
                                  unawaited(
                                    comicWordsSheet(context, n!, chosen: l),
                                  );
                                },
                        ),
                        _act(
                          'chSend',
                          Icons.send,
                          'В архив',
                          here.isEmpty
                              ? null
                              : () {
                                  final ids = {for (final c in here) c.id};
                                  setState(_chosen.clear);
                                  unawaited(sendToArchive(context, n!, ids));
                                },
                        ),
                        _act(
                          'chName',
                          Icons.edit_outlined,
                          'Название',
                          () => _rename(n!, picked),
                        ),
                        _act(
                          'chMove',
                          Icons.drive_file_move_outline,
                          'В заметку',
                          () => unawaited(
                            takeChaptersOut(context, n!, {..._chosen}),
                          ),
                        ),
                        _act(
                          'chDelete',
                          Icons.delete_outline,
                          'Удалить',
                          () => _delete(n!),
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _act(String key, IconData icon, String label, VoidCallback? onTap) =>
      Expanded(
        child: TextButton(
          key: Key(key),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 2),
          ),
          onPressed: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              key == 'chWords'
                  ? Locked.icon(const {
                      Needs.pages,
                      Needs.translate,
                    }, child: Icon(icon, size: 22))
                  : Icon(icon, size: 22),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      );
}

/// The volume, the number and the name of one chapter; of several, their
/// volume, the number of the first and whether they keep their names.
class _RenameDialog extends StatefulWidget {
  final Node node;
  final List<Chapter> chapters;
  const _RenameDialog({required this.node, required this.chapters});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  List<Chapter> get _all => widget.chapters;
  bool get _one => _all.length == 1;
  late final _volume = TextEditingController(
    text: _all.every((c) => c.volume == _all.first.volume)
        ? _all.first.volume
        : '',
  );
  late final _number = TextEditingController(
    text: _one ? _all.first.number : '',
  );
  late final _name = TextEditingController(
    text: _one ? _all.first.shownName : '',
  );
  late final String _volumeWas;
  bool _noNames = false;
  String? _wrong;

  @override
  void initState() {
    super.initState();
    _volumeWas = _volume.text;
  }

  @override
  void dispose() {
    _volume.dispose();
    _number.dispose();
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final vol = chapterNumber(_volume.text), no = chapterNumber(_number.text);
    if (vol == null || no == null) {
      return setState(
        () => _wrong = 'Том и глава — числа, например 3 или 12.5',
      );
    }
    final name = _noNames ? '' : _name.text.trim();
    if (_one && no.isEmpty && name.isEmpty) {
      return setState(
        () => _wrong = _noNames
            ? 'Впишите номер: без названия останется только он'
            : 'Нужен номер или название',
      );
    }
    final first = double.tryParse(no);
    final list = [
      for (final (i, c) in _all.indexed)
        if (_one)
          c.renamed(volume: vol, number: no, name: name)
        else
          c.renamed(
            // Left alone, different volumes stay different.
            volume: _volume.text.trim() == _volumeWas ? null : vol,
            number: first == null ? null : chapterNumber('${first + i}'),
            // Without a number the name is all there is.
            name: _noNames && (first != null || c.number.isNotEmpty)
                ? ''
                : null,
          ),
    ];
    if (!renameChapters(widget.node, list)) {
      return setState(
        () => _wrong = !_one
            ? 'Такие номера уже есть у других глав'
            : no.isEmpty
            ? 'Глава с таким названием уже есть'
            : 'Глава с таким номером уже есть. Дайте этой другое название, '
                  'например «цветная», и обе останутся',
      );
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    Widget number(String key, TextEditingController c, String label) =>
        Expanded(
          child: TextField(
            key: Key(key),
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: label),
          ),
        );
    return AlertDialog(
      title: Text(_one ? 'Название главы' : chaptersWord(_all.length)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                number('renameVolume', _volume, 'Том'),
                const SizedBox(width: 12),
                number('renameNumber', _number, _one ? 'Глава' : 'С номера'),
              ],
            ),
            const SizedBox(height: 12),
            if (_one)
              TextField(
                key: const Key('renameName'),
                controller: _name,
                enabled: !_noNames,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Название'),
              ),
            if (!_one || _all.first.shownName.isNotEmpty)
              CheckboxListTile(
                key: const Key('renameNoNames'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _one
                      ? 'Убрать название, оставить номер'
                      : 'Убрать названия, оставить номера',
                ),
                value: _noNames,
                onChanged: (v) => setState(() {
                  _noNames = v!;
                  _wrong = null;
                }),
              ),
            if (_wrong case final s?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(s, style: const TextStyle(color: NColors.danger)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('renameSave'),
          onPressed: _save,
          child: const Text('СОХРАНИТЬ'),
        ),
      ],
    );
  }
}
