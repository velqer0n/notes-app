import 'models.dart';

class AppSettings {
  /// Lock the app after this many seconds in background. 0 = immediately,
  /// -1 = never.
  final int autoLockSeconds;
  final bool biometrics;
  final bool openInViewMode;
  final bool secureScreen;
  final int trashDays;
  final int gridColumns;
  final SortSpec rootSort;
  final bool compressImages;

  const AppSettings({
    this.autoLockSeconds = 60,
    this.biometrics = false,
    this.openInViewMode = false,
    this.secureScreen = true,
    this.trashDays = 30,
    this.gridColumns = 4,
    this.rootSort = SortSpec.defaultSpec,
    this.compressImages = true,
  });

  AppSettings copyWith({
    int? autoLockSeconds,
    bool? biometrics,
    bool? openInViewMode,
    bool? secureScreen,
    int? trashDays,
    int? gridColumns,
    SortSpec? rootSort,
    bool? compressImages,
  }) =>
      AppSettings(
        autoLockSeconds: autoLockSeconds ?? this.autoLockSeconds,
        biometrics: biometrics ?? this.biometrics,
        openInViewMode: openInViewMode ?? this.openInViewMode,
        secureScreen: secureScreen ?? this.secureScreen,
        trashDays: trashDays ?? this.trashDays,
        gridColumns: gridColumns ?? this.gridColumns,
        rootSort: rootSort ?? this.rootSort,
        compressImages: compressImages ?? this.compressImages,
      );

  Map<String, dynamic> toJson() => {
        'autoLockSeconds': autoLockSeconds,
        'biometrics': biometrics,
        'openInViewMode': openInViewMode,
        'secureScreen': secureScreen,
        'trashDays': trashDays,
        'gridColumns': gridColumns,
        'rootSort': rootSort.toJson(),
        'compressImages': compressImages,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    const d = AppSettings();
    return AppSettings(
      autoLockSeconds: (j['autoLockSeconds'] as int?) ?? d.autoLockSeconds,
      biometrics: (j['biometrics'] as bool?) ?? d.biometrics,
      openInViewMode: (j['openInViewMode'] as bool?) ?? d.openInViewMode,
      secureScreen: (j['secureScreen'] as bool?) ?? d.secureScreen,
      trashDays: (j['trashDays'] as int?) ?? d.trashDays,
      gridColumns: ((j['gridColumns'] as int?) ?? d.gridColumns).clamp(3, 6),
      rootSort: SortSpec.fromJson((j['rootSort'] as Map?)?.cast<String, dynamic>()),
      compressImages: (j['compressImages'] as bool?) ?? d.compressImages,
    );
  }
}
