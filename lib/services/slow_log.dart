/// Where the app stumbles: how long the frames of each screen took. Only
/// names of screens and numbers, kept on this phone and sent nowhere.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

class SlowRow {
  /// Frames in all, those that came late (seen as a jerk) and those the
  /// screen stood still for.
  int frames, late, stops;

  /// The longest stop, in milliseconds.
  int worst;

  /// How much there was on the screen at that stop, '' = not known.
  String what;
  SlowRow([
    this.frames = 0,
    this.late = 0,
    this.stops = 0,
    this.worst = 0,
    this.what = '',
  ]);

  void add(SlowRow o) {
    frames += o.frames;
    late += o.late;
    stops += o.stops;
    if (o.worst > worst) {
      worst = o.worst;
      what = o.what;
    }
  }

  List<Object> toJson() => [
    frames,
    late,
    stops,
    worst,
    if (what.isNotEmpty) what,
  ];
  static SlowRow? of(Object? j) => j is List && j.length >= 4
      ? SlowRow(
          j[0] as int,
          j[1] as int,
          j[2] as int,
          j[3] as int,
          j.length > 4 ? '${j[4]}' : '',
        )
      : null;
}

class SlowLog extends NavigatorObserver {
  SlowLog._();
  static final instance = SlowLog._();

  /// A frame later than two of a usual screen is seen; a sixth of a second
  /// is a stop.
  static const lateMs = 34, stopMs = 160;
  static const days = 7;

  final _days = <String, Map<String, SlowRow>>{};
  final _routes = <Route<dynamic>>[];
  File? _file;
  bool _on = false;

  /// Not measured: the app is in the background, or the decoy is open.
  bool paused = false;

  DateTime _touched = DateTime(0);

  Future<void> start(Directory dir) async {
    if (_on) return;
    _on = true;
    final f = _file = File('${dir.path}/slow.json');
    try {
      if (await f.exists()) read(await f.readAsString());
    } catch (_) {
      // Spoiled: begun anew.
    }
    SchedulerBinding.instance.addTimingsCallback(_frames);
    GestureBinding.instance.pointerRouter.addGlobalRoute(
      (_) => _touched = DateTime.now(),
    );
  }

  /// What a screen open now can say of its size: numbers, never words of
  /// the notes.
  final about = <String, String Function()>{};

  /// Nobody has touched the screen for [d].
  bool still(Duration d) => DateTime.now().difference(_touched) > d;

  void _frames(List<FrameTiming> l) {
    if (paused || l.isEmpty) return;
    count(screen(), [for (final t in l) t.totalSpan.inMilliseconds]);
  }

  @visibleForTesting
  void count(String screen, List<int> ms, {DateTime? now}) {
    final day = (now ?? DateTime.now()).toIso8601String().substring(0, 10);
    final row = (_days[day] ??= {})[screen] ??= SlowRow();
    for (final t in ms) {
      // The phone slept, it was not the app.
      if (t > 20000) continue;
      row.frames++;
      if (t >= lateMs) row.late++;
      if (t < stopMs) continue;
      row.stops++;
      if (t > row.worst) {
        row
          ..worst = t
          ..what = about[screen]?.call() ?? '';
      }
    }
    while (_days.length > days) {
      _days.remove((_days.keys.toList()..sort()).first);
    }
  }

  /// The screens, those with most stops first.
  List<(String, SlowRow)> rows() {
    final by = <String, SlowRow>{};
    for (final d in _days.values) {
      for (final e in d.entries) {
        (by[e.key] ??= SlowRow()).add(e.value);
      }
    }
    return [for (final e in by.entries) (e.key, e.value)]..sort((a, b) {
      final c = b.$2.stops.compareTo(a.$2.stops);
      return c != 0 ? c : b.$2.late.compareTo(a.$2.late);
    });
  }

  @visibleForTesting
  String write() => jsonEncode({
    for (final d in _days.entries)
      d.key: {for (final e in d.value.entries) e.key: e.value.toJson()},
  });

  @visibleForTesting
  void read(String s) {
    for (final d in (jsonDecode(s) as Map<String, dynamic>).entries) {
      for (final e in (d.value as Map<String, dynamic>).entries) {
        if (SlowRow.of(e.value) case final r?) {
          ((_days[d.key] ??= {})[e.key] ??= SlowRow()).add(r);
        }
      }
    }
  }

  Future<void> save() async {
    try {
      await _file?.writeAsString(write());
    } on FileSystemException {
      // No room: only these numbers are lost.
    }
  }

  Future<void> clear() async {
    _days.clear();
    await save();
  }

  // ---------------- which screen ----------------

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Another session has another navigator.
    if (previousRoute == null) _routes.clear();
    _routes.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = _routes.indexWhere((r) => r == oldRoute);
    if (i >= 0 && newRoute != null) _routes[i] = newRoute;
  }

  String screen() {
    final top = _routes.lastOrNull;
    if (top is! ModalRoute) return 'Другое';
    if (top is! PageRoute) return 'Окно или меню';
    final at = top.subtreeContext;
    if (at == null || !at.mounted) return 'Другое';
    String? found;
    var left = 600;
    void look(Element e) {
      if (found != null || left-- <= 0) return;
      final w = e.widget;
      if (w is StatefulWidget || w is StatelessWidget) {
        found = _names['${w.runtimeType}'];
        if (found != null) return;
      }
      e.visitChildren(look);
    }

    (at as Element).visitChildren(look);
    return found ?? 'Другое';
  }

  static const _names = {
    'FolderScreen': 'Главная и папки',
    'EditorScreen': 'Запись',
    'SearchScreen': 'Поиск',
    'MangaReader': 'Чтение комиксов',
    'PagesScreen': 'Страницы главы',
    'ReaderScreen': 'Чтение рассказа',
    'ChaptersScreen': 'Главы рассказа',
    'WriterScreen': 'Письмо рассказа',
    'PdfReader': 'Чтение PDF',
    'NoteMediaScreen': 'Фото и файлы записи',
    'AlbumScreen': 'Альбом',
    'PhoneGalleryScreen': 'Галерея телефона',
    'PhotoEditorScreen': 'Редактор фото',
    'VideoEditorScreen': 'Редактор видео',
    'SoundEditorScreen': 'Редактор звука',
    'AudioPlayerScreen': 'Плеер',
    'PlaylistScreen': 'Плейлист',
    'VideoPage': 'Видео',
    'SettingsScreen': 'Настройки',
    'CalendarScreen': 'Календарь',
    'WatchCalendarScreen': 'Календарь просмотров',
    'StatsScreen': 'Статистика',
    'ReadingStatsScreen': 'Статистика чтения',
    'YearScreen': 'Итоги года',
    'GraphScreen': 'Граф',
    'TreeScreen': 'Древо',
    'TimelineScreen': 'Хронология',
    'MapScreen': 'Карта',
    'ListScreen': 'Список записей',
    'SmartFolderScreen': 'Умная папка',
    'ShelfScreen': 'Полка',
    'RecentScreen': 'Недавнее',
    'TidyScreen': 'Разобрать',
    'SimilarScreen': 'Похожие',
    'PlaceScreen': 'Место',
    'BigFilesScreen': 'Самое большое',
    'TrashScreen': 'Корзина',
    'BackupsScreen': 'Копии',
    'HistoryScreen': 'История',
    'PartScreen': 'Часть тайтла',
    'CompareScreen': 'Сравнение',
    'FoldersScreen': 'Папки',
    'DayLogScreen': 'Дневник',
    'LockScreen': 'Вход',
    'TableScreen': 'Таблица',
    'ArchiveScreen': 'Архив',
  };
}
