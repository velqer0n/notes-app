/// In-app updates: the build number baked in by CI and the latest release
/// published in the public `notty-releases` repository.
library;

/// Set by CI (`--dart-define=APP_BUILD=<run number>`); 0 in local builds.
const appBuild = int.fromEnvironment('APP_BUILD');

/// Version as shown to the user ("1.0.12").
String versionName(int build) => '1.0.$build';

/// Only the APK files live there; the code stays private.
const releasesApi =
    'https://api.github.com/repos/velqer0n/notty-releases/releases/latest';

class Release {
  final int build;
  final String apkUrl;
  final String apkName;
  final int size;

  /// What changed (the release text), may be empty.
  final String notes;
  const Release({
    required this.build,
    required this.apkUrl,
    required this.apkName,
    this.size = 0,
    this.notes = '',
  });

  String get version => versionName(build);
}

/// Reads GitHub's "latest release" answer. Null when it has no APK or the
/// tag is not like "v1.0.12".
Release? parseRelease(Object? json) {
  if (json is! Map) return null;
  final tag = json['tag_name'];
  if (tag is! String) return null;
  final m = RegExp(r'^v?\d+\.\d+\.(\d+)$').firstMatch(tag.trim());
  if (m == null) return null;
  final assets = json['assets'];
  if (assets is! List) return null;
  for (final a in assets) {
    if (a is! Map) continue;
    final name = a['name'];
    final url = a['browser_download_url'];
    if (name is String &&
        url is String &&
        name.toLowerCase().endsWith('.apk') &&
        url.startsWith('https://')) {
      return Release(
        build: int.parse(m.group(1)!),
        apkUrl: url,
        apkName: name,
        size: (a['size'] as num?)?.toInt() ?? 0,
        notes: (json['body'] as String? ?? '').trim(),
      );
    }
  }
  return null;
}

/// "4,7 МБ".
String formatSize(int bytes) {
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(1).replaceAll('.', ',')} МБ';
}
