import 'copy_parts.dart';
import 'graph.dart';
import 'models.dart';

/// Dark or light colours; system follows the phone's setting.
enum ThemeChoice { dark, light, system }

/// When screenshots are blocked: always, only on secret screens, never.
enum SecureMode { sensitive, always, off }

/// Where posters come from, tried in the user's order.
enum PosterSource {
  shiki('Shikimori'),
  kitsu('Kitsu'),
  anilist('AniList'),
  tmdb('TMDB');

  const PosterSource(this.label);
  final String label;
}

/// The sources that are on, in order: set from the settings when they are
/// read or changed; picture downloads read it.
List<PosterSource> posterSources = PosterSource.values;

/// The user's TMDB key ('' = none: TMDB is skipped), set as above.
String tmdbKey = '';

class AppSettings {
  /// Lock the app after this many seconds in background. 0 = immediately,
  /// -1 = never.
  final int autoLockSeconds;
  final bool biometrics;
  final bool openInViewMode;

  /// After unlocking, open the folder or note that was open last.
  final bool reopenLast;

  /// Blur notes that first appear after the episode reached in their title.
  final bool hideSpoilers;

  /// Nothing of the app goes to the internet (see NetGate).
  final bool offline;

  /// Names of the title's characters in episode notes shown as links.
  final bool linkNames;
  final SecureMode secureMode;

  /// Re-lock a password folder when you leave its screen (not just when the
  /// whole app locks).
  final bool relockOnLeave;
  final int trashDays;

  /// The user's own terms for some things in the trash (TrashRule).
  final List<Object?> trashRules;
  final int gridColumns;
  final SortSpec rootSort;
  final bool compressImages;

  /// Site → how its chapters follow one another, as the user showed it.
  final Map<String, dynamic> webNext;

  /// What was ticked in the browser and not started ([WebReady]).
  final Map<String, dynamic> webReady;

  /// Photos are chosen in the window of this app, not in the phone's gallery.
  final bool ownPicker;

  /// Files saved to the phone get the date they had, not today's.
  final bool keepFileDate;

  /// The last choice for big videos: the shorter side, 0 — as they are.
  final int videoSide;

  /// Show the home screen as a list instead of the grid.
  final bool rootList;

  /// The trash shown as a list instead of the grid.
  final bool trashList;

  /// Accent colour (buttons, highlights).
  final int accent;

  /// Automatic backup every N days, 0 = off.
  final int autoBackupDays;

  /// How many automatic copies to keep.
  final int autoBackupKeep;

  /// What stays out of the automatic copies, and of the last one made by
  /// hand.
  final Set<CopyPart> autoCopySkip;
  final Set<CopyPart> copySkip;
  final int lastAutoBackup;

  /// Notification shows the note's title (otherwise a neutral text).
  final bool notificationTitles;

  /// Remind about birthdays of people at 9:00.
  final bool birthdayReminders;

  /// Birthdays of characters (from their "Анкета") remind too.
  final bool characterBirthdays;

  /// «Сегодня выходит» on the home screen.
  final bool releaseBanner;

  /// Keep earlier versions of notes.
  final bool history;

  /// How many versions of each note to keep.
  final int historyKeep;

  /// Versions of a note not edited for so many days go; 0 = never.
  final int historyDays;

  /// A note not opened for a day tells what was changed the last time.
  final bool showChanges;
  static const historyKeeps = [5, 10, 20, 30, 50, 100];

  /// Copied passwords and card data are wiped from the clipboard after this
  /// many seconds; 0 = never.
  final int clipboardSeconds;

  /// Side menu: shown items in order (ids from drawer_items.dart);
  /// null = the default menu.
  final List<String>? drawerItems;

  /// "+" menu: templates shown right away, and those under "Ещё", each in
  /// order (CreateOption keys); null = default.
  final List<String>? createItems;
  final List<String>? createMore;

  final ThemeChoice theme;

  /// Text size multiplier on top of the phone's own setting.
  final double textScale;

  /// Criteria sets changed by the user (set id → items).
  final Map<String, List<String>> criteriaSets;

  /// What the graph of links shows.
  final GraphFilter graph;

  /// How a title's parts are shown: 0 по порядку, 1 по выходу, 2 по типу.
  final int partsView;

  /// Tiles a row in the gallery (2–5), changed by pinching.
  /// Poster sources in the order they are tried, and those switched off.
  final List<PosterSource> posterOrder;
  final Set<PosterSource> posterOff;

  /// The user's own TMDB "API Key" ('' = none).
  final String tmdbKey;

  /// The sources that are on, in order (never none).
  List<PosterSource> get posterSources {
    final on = [
      for (final p in posterOrder)
        if (!posterOff.contains(p)) p,
    ];
    // TMDB without a key gives nothing: alone it would leave no source.
    final works = on.where((p) => p != PosterSource.tmdb || tmdbKey.isNotEmpty);
    return works.isEmpty ? const [PosterSource.shiki] : on;
  }

  final int galleryColumns;

  /// Own default ticks of «Заполнить из Shikimori» (the last ones used).
  final Map<String, Object> shikiDefaults;

  /// How stories are read: size, font, background… (see ReaderLook).
  final Map<String, dynamic> reader;

  /// The order and the look last chosen in lists that are not folders.
  final Map<String, dynamic> views;

  /// Reading aloud: 'rate', 'fine' (slower, cleaner), 'words' (how to say
  /// a word), 'author' (the voice new stories begin with).
  final Map<String, dynamic> speech;

  /// How manga is shown, and how its archives are made (see MangaLook).
  final Map<String, dynamic> manga;

  static const textScales = [0.85, 1.0, 1.15, 1.3, 1.5];

  const AppSettings({
    this.autoLockSeconds = 60,
    this.biometrics = false,
    this.openInViewMode = false,
    this.reopenLast = true,
    this.hideSpoilers = false,
    this.offline = false,
    this.linkNames = true,
    this.secureMode = SecureMode.sensitive,
    this.relockOnLeave = true,
    this.trashDays = 30,
    this.trashRules = const [],
    this.gridColumns = 4,
    this.rootSort = SortSpec.defaultSpec,
    this.compressImages = false,
    this.webNext = const {},
    this.webReady = const {},
    this.ownPicker = false,
    this.keepFileDate = true,
    this.videoSide = 0,
    this.rootList = false,
    this.trashList = false,
    this.accent = defaultAccent,
    this.autoBackupDays = 7,
    this.autoBackupKeep = 3,
    this.autoCopySkip = const {CopyPart.videos, CopyPart.chapters},
    this.copySkip = const {},
    this.lastAutoBackup = 0,
    this.notificationTitles = true,
    this.birthdayReminders = true,
    this.characterBirthdays = true,
    this.releaseBanner = true,
    this.history = true,
    this.historyKeep = 30,
    this.historyDays = 0,
    this.showChanges = true,
    this.clipboardSeconds = 60,
    this.drawerItems,
    this.createItems,
    this.createMore,
    this.theme = ThemeChoice.dark,
    this.textScale = 1.0,
    this.graph = const GraphFilter(),
    this.criteriaSets = const {},
    this.shikiDefaults = const {},
    this.partsView = 0,
    this.galleryColumns = 3,
    this.posterOrder = PosterSource.values,
    this.posterOff = const {},
    this.tmdbKey = '',
    this.reader = const {},
    this.views = const {},
    this.speech = const {},
    this.manga = const {},
  });

  static const defaultAccent = 0xFFF6D23E;

  AppSettings copyWith({
    int? autoLockSeconds,
    bool? biometrics,
    bool? openInViewMode,
    bool? reopenLast,
    bool? hideSpoilers,
    bool? offline,
    bool? linkNames,
    SecureMode? secureMode,
    bool? relockOnLeave,
    int? trashDays,
    List<Object?>? trashRules,
    int? gridColumns,
    SortSpec? rootSort,
    bool? compressImages,
    Map<String, dynamic>? webNext,
    Map<String, dynamic>? webReady,
    bool? ownPicker,
    bool? keepFileDate,
    int? videoSide,
    bool? rootList,
    bool? trashList,
    int? accent,
    int? autoBackupDays,
    int? autoBackupKeep,
    Set<CopyPart>? autoCopySkip,
    Set<CopyPart>? copySkip,
    int? lastAutoBackup,
    bool? notificationTitles,
    bool? birthdayReminders,
    bool? characterBirthdays,
    bool? releaseBanner,
    bool? history,
    int? historyKeep,
    int? historyDays,
    bool? showChanges,
    int? clipboardSeconds,
    List<String>? drawerItems,
    bool resetDrawer = false,
    List<String>? createItems,
    List<String>? createMore,
    bool resetCreate = false,
    ThemeChoice? theme,
    double? textScale,
    GraphFilter? graph,
    Map<String, List<String>>? criteriaSets,
    Map<String, Object>? shikiDefaults,
    int? partsView,
    List<PosterSource>? posterOrder,
    Set<PosterSource>? posterOff,
    String? tmdbKey,
    int? galleryColumns,
    Map<String, dynamic>? reader,
    Map<String, dynamic>? views,
    Map<String, dynamic>? speech,
    Map<String, dynamic>? manga,
  }) => AppSettings(
    autoLockSeconds: autoLockSeconds ?? this.autoLockSeconds,
    biometrics: biometrics ?? this.biometrics,
    openInViewMode: openInViewMode ?? this.openInViewMode,
    reopenLast: reopenLast ?? this.reopenLast,
    hideSpoilers: hideSpoilers ?? this.hideSpoilers,
    offline: offline ?? this.offline,
    linkNames: linkNames ?? this.linkNames,
    secureMode: secureMode ?? this.secureMode,
    relockOnLeave: relockOnLeave ?? this.relockOnLeave,
    trashDays: trashDays ?? this.trashDays,
    trashRules: trashRules ?? this.trashRules,
    gridColumns: gridColumns ?? this.gridColumns,
    rootSort: rootSort ?? this.rootSort,
    compressImages: compressImages ?? this.compressImages,
    webNext: webNext ?? this.webNext,
    webReady: webReady ?? this.webReady,
    ownPicker: ownPicker ?? this.ownPicker,
    keepFileDate: keepFileDate ?? this.keepFileDate,
    videoSide: videoSide ?? this.videoSide,
    rootList: rootList ?? this.rootList,
    trashList: trashList ?? this.trashList,
    accent: accent ?? this.accent,
    autoBackupDays: autoBackupDays ?? this.autoBackupDays,
    autoBackupKeep: autoBackupKeep ?? this.autoBackupKeep,
    autoCopySkip: autoCopySkip ?? this.autoCopySkip,
    copySkip: copySkip ?? this.copySkip,
    lastAutoBackup: lastAutoBackup ?? this.lastAutoBackup,
    notificationTitles: notificationTitles ?? this.notificationTitles,
    birthdayReminders: birthdayReminders ?? this.birthdayReminders,
    characterBirthdays: characterBirthdays ?? this.characterBirthdays,
    releaseBanner: releaseBanner ?? this.releaseBanner,
    history: history ?? this.history,
    historyKeep: historyKeep ?? this.historyKeep,
    historyDays: historyDays ?? this.historyDays,
    showChanges: showChanges ?? this.showChanges,
    clipboardSeconds: clipboardSeconds ?? this.clipboardSeconds,
    drawerItems: resetDrawer ? null : (drawerItems ?? this.drawerItems),
    createItems: resetCreate ? null : (createItems ?? this.createItems),
    createMore: resetCreate ? null : (createMore ?? this.createMore),
    theme: theme ?? this.theme,
    textScale: textScale ?? this.textScale,
    graph: graph ?? this.graph,
    criteriaSets: criteriaSets ?? this.criteriaSets,
    shikiDefaults: shikiDefaults ?? this.shikiDefaults,
    partsView: partsView ?? this.partsView,
    galleryColumns: galleryColumns ?? this.galleryColumns,
    posterOrder: posterOrder ?? this.posterOrder,
    posterOff: posterOff ?? this.posterOff,
    tmdbKey: tmdbKey ?? this.tmdbKey,
    reader: reader ?? this.reader,
    views: views ?? this.views,
    speech: speech ?? this.speech,
    manga: manga ?? this.manga,
  );

  Map<String, dynamic> toJson() => {
    'autoLockSeconds': autoLockSeconds,
    'biometrics': biometrics,
    'openInViewMode': openInViewMode,
    'reopenLast': reopenLast,
    'hideSpoilers': hideSpoilers,
    if (offline) 'offline': true,
    'linkNames': linkNames,
    'secureMode': secureMode.name,
    'relockOnLeave': relockOnLeave,
    'trashDays': trashDays,
    if (trashRules.isNotEmpty) 'trashRules': trashRules,
    'gridColumns': gridColumns,
    'rootSort': rootSort.toJson(),
    'shrinkPhotos': compressImages,
    if (webNext.isNotEmpty) 'webNext': webNext,
    if (webReady.isNotEmpty) 'webReady': webReady,
    // Not «ownPicker»: that one stayed on after a single try and hid the
    // gallery behind one more button.
    'ownPicker2': ownPicker,
    'keepFileDate': keepFileDate,
    if (videoSide > 0) 'videoSide': videoSide,
    'rootList': rootList,
    'trashList': trashList,
    'accent': accent,
    'autoBackupDays': autoBackupDays,
    'autoBackupKeep': autoBackupKeep,
    'autoCopySkip': copyPartsJson(autoCopySkip),
    'copySkip': copyPartsJson(copySkip),
    'lastAutoBackup': lastAutoBackup,
    'notificationTitles': notificationTitles,
    'birthdayReminders': birthdayReminders,
    'characterBirthdays': characterBirthdays,
    'releaseBanner': releaseBanner,
    'history': history,
    'historyKeep': historyKeep,
    if (historyDays > 0) 'historyDays': historyDays,
    if (!showChanges) 'showChanges': false,
    'clipboardSeconds': clipboardSeconds,
    'drawerItems': ?drawerItems,
    'createItems': ?createItems,
    'createMore': ?createMore,
    'theme': theme.name,
    'textScale': textScale,
    'graph': graph.toJson(),
    if (criteriaSets.isNotEmpty) 'criteriaSets': criteriaSets,
    if (shikiDefaults.isNotEmpty) 'shikiDefaults': shikiDefaults,
    if (partsView != 0) 'partsView': partsView,
    if (galleryColumns != 3) 'galleryColumns': galleryColumns,
    'posterOrder': [for (final p in posterOrder) p.name],
    if (posterOff.isNotEmpty) 'posterOff': [for (final p in posterOff) p.name],
    if (tmdbKey.isNotEmpty) 'tmdbKey': tmdbKey,
    if (reader.isNotEmpty) 'reader': reader,
    if (views.isNotEmpty) 'views': views,
    if (speech.isNotEmpty) 'speech': speech,
    if (manga.isNotEmpty) 'manga': manga,
  };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    const d = AppSettings();
    return AppSettings(
      autoLockSeconds: (j['autoLockSeconds'] as int?) ?? d.autoLockSeconds,
      biometrics: (j['biometrics'] as bool?) ?? d.biometrics,
      openInViewMode: (j['openInViewMode'] as bool?) ?? d.openInViewMode,
      reopenLast: (j['reopenLast'] as bool?) ?? d.reopenLast,
      hideSpoilers: (j['hideSpoilers'] as bool?) ?? d.hideSpoilers,
      offline: j['offline'] == true,
      linkNames: (j['linkNames'] as bool?) ?? d.linkNames,
      secureMode: SecureMode.values.firstWhere(
        (m) => m.name == j['secureMode'],
        // Older versions had an on/off switch.
        orElse: () =>
            j['secureScreen'] == false ? SecureMode.off : d.secureMode,
      ),
      relockOnLeave: (j['relockOnLeave'] as bool?) ?? d.relockOnLeave,
      trashDays: (j['trashDays'] as int?) ?? d.trashDays,
      trashRules: (j['trashRules'] as List?) ?? const [],
      gridColumns: ((j['gridColumns'] as int?) ?? d.gridColumns).clamp(3, 6),
      rootSort: SortSpec.fromJson(
        (j['rootSort'] as Map?)?.cast<String, dynamic>(),
      ),
      // Not the old «compressImages»: with every save it was written down as
      // true by itself, so it says nothing of what was chosen.
      compressImages: (j['shrinkPhotos'] as bool?) ?? d.compressImages,
      webNext: {...?(j['webNext'] as Map?)?.cast<String, dynamic>()},
      webReady: {...?(j['webReady'] as Map?)?.cast<String, dynamic>()},
      ownPicker: (j['ownPicker2'] as bool?) ?? d.ownPicker,
      keepFileDate: (j['keepFileDate'] as bool?) ?? d.keepFileDate,
      videoSide: (j['videoSide'] as num?)?.toInt() ?? 0,
      rootList: (j['rootList'] as bool?) ?? d.rootList,
      trashList: (j['trashList'] as bool?) ?? d.trashList,
      accent: (j['accent'] as int?) ?? d.accent,
      autoBackupDays: (j['autoBackupDays'] as int?) ?? d.autoBackupDays,
      // Before there was one switch for videos and chapters.
      autoCopySkip: j['autoCopySkip'] is List
          ? CopyPart.fromJson(j['autoCopySkip'])
          : j['autoBackupVideo'] == true
          ? const {}
          : d.autoCopySkip,
      copySkip: CopyPart.fromJson(j['copySkip']),
      autoBackupKeep: ((j['autoBackupKeep'] as int?) ?? d.autoBackupKeep).clamp(
        1,
        20,
      ),
      lastAutoBackup: (j['lastAutoBackup'] as int?) ?? d.lastAutoBackup,
      notificationTitles:
          (j['notificationTitles'] as bool?) ?? d.notificationTitles,
      birthdayReminders:
          (j['birthdayReminders'] as bool?) ?? d.birthdayReminders,
      characterBirthdays:
          (j['characterBirthdays'] as bool?) ?? d.characterBirthdays,
      releaseBanner: (j['releaseBanner'] as bool?) ?? d.releaseBanner,
      history: (j['history'] as bool?) ?? d.history,
      historyKeep: ((j['historyKeep'] as int?) ?? d.historyKeep).clamp(1, 500),
      showChanges: j['showChanges'] != false,
      historyDays: ((j['historyDays'] as num?)?.toInt() ?? 0).clamp(0, 36500),
      clipboardSeconds: (j['clipboardSeconds'] as int?) ?? d.clipboardSeconds,
      drawerItems: (j['drawerItems'] as List?)?.whereType<String>().toList(),
      createItems: (j['createItems'] as List?)?.whereType<String>().toList(),
      createMore: (j['createMore'] as List?)?.whereType<String>().toList(),
      theme: ThemeChoice.values.firstWhere(
        (t) => t.name == j['theme'],
        orElse: () => d.theme,
      ),
      textScale: ((j['textScale'] as num?)?.toDouble() ?? d.textScale).clamp(
        0.7,
        2.0,
      ),
      graph: GraphFilter.fromJson(
        (j['graph'] as Map?)?.cast<String, dynamic>(),
      ),
      partsView: ((j['partsView'] as num?)?.toInt() ?? 0).clamp(0, 2),
      galleryColumns: ((j['galleryColumns'] as num?)?.toInt() ?? 3).clamp(2, 6),
      posterOrder: _posterOrder(j['posterOrder']),
      tmdbKey: (j['tmdbKey'] as String?) ?? '',
      reader: ((j['reader'] as Map?) ?? const {}).cast<String, dynamic>(),
      views: ((j['views'] as Map?) ?? const {}).cast<String, dynamic>(),
      speech: ((j['speech'] as Map?) ?? const {}).cast<String, dynamic>(),
      manga: ((j['manga'] as Map?) ?? const {}).cast<String, dynamic>(),
      posterOff: {
        for (final n in (j['posterOff'] as List?) ?? const [])
          ...PosterSource.values.where((p) => p.name == n),
      },
      shikiDefaults: {
        for (final e in ((j['shikiDefaults'] as Map?) ?? {}).entries)
          if (e.key is String &&
              (e.value is bool || e.value is num || e.value is String))
            e.key as String: e.value as Object,
      },
      criteriaSets: {
        for (final e in ((j['criteriaSets'] as Map?) ?? {}).entries)
          if (e.key is String && e.value is List)
            e.key as String: (e.value as List).whereType<String>().toList(),
      },
    );
  }
}

/// The saved order; sources it lacks (added later) go at the end.
List<PosterSource> _posterOrder(Object? j) {
  final out = <PosterSource>[
    if (j is List)
      for (final n in j) ...PosterSource.values.where((p) => p.name == n),
  ];
  return [
    ...out.toSet(),
    for (final p in PosterSource.values)
      if (!out.contains(p)) p,
  ];
}
