/// In-app updates: the build number baked in by CI and the latest release
/// published in the public `notty-releases` repository.
library;

import 'dart:ffi' show Abi;

/// Set by CI (`--dart-define=APP_BUILD=<run number>`); 0 in local builds.
const appBuild = int.fromEnvironment('APP_BUILD');

/// Version as shown to the user ("1.0.12").
String versionName(int build) => '1.0.$build';

/// Only the APK files live there; the code stays private.
const releasesApi =
    'https://api.github.com/repos/velqer0n/notty-releases/releases/latest';

/// The same list as the site's feed: when the API does not answer.
const releasesFeed = 'https://github.com/velqer0n/notty-releases/releases.atom';

const _downloads =
    'https://github.com/velqer0n/notty-releases/releases/download';

/// The newest version in the release feed, with the APK named as CI names
/// it ("notty-1.0.N-arm64-v8a.apk", or "notty-1.0.N.apk" for any phone).
Release? parseReleaseFeed(String xml, {String? abi}) {
  var best = 0;
  for (final m in RegExp(r'/releases/tag/v?\d+\.\d+\.(\d+)').allMatches(xml)) {
    final n = int.parse(m.group(1)!);
    if (n > best) best = n;
  }
  if (best == 0) return null;
  final v = versionName(best);
  final known = const {'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains(abi);
  final name = known ? 'notty-$v-$abi.apk' : 'notty-$v.apk';
  return Release(build: best, apkUrl: '$_downloads/v$v/$name', apkName: name);
}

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

/// Reads GitHub's "latest release" answer. Takes the APK built for [abi]
/// ("arm64-v8a"…, about a third of the size), else the one for every phone.
/// Null when there is no APK or the tag is not like "v1.0.12".
Release? parseRelease(Object? json, {String? abi}) {
  if (json is! Map) return null;
  final tag = json['tag_name'];
  if (tag is! String) return null;
  final m = RegExp(r'^v?\d+\.\d+\.(\d+)$').firstMatch(tag.trim());
  if (m == null) return null;
  final assets = json['assets'];
  if (assets is! List) return null;
  Map? universal, forAbi;
  for (final a in assets) {
    if (a is! Map) continue;
    final name = a['name'];
    final url = a['browser_download_url'];
    if (name is! String ||
        url is! String ||
        !name.toLowerCase().endsWith('.apk') ||
        !url.startsWith('https://')) {
      continue;
    }
    final split = RegExp(r'-(arm64-v8a|armeabi-v7a|x86_64)\.apk$');
    final sm = split.firstMatch(name);
    if (sm == null) {
      universal ??= a;
    } else if (sm.group(1) == abi) {
      forAbi = a;
    }
  }
  final a = forAbi ?? universal;
  if (a == null) return null;
  return Release(
    build: int.parse(m.group(1)!),
    apkUrl: a['browser_download_url'] as String,
    apkName: a['name'] as String,
    size: (a['size'] as num?)?.toInt() ?? 0,
    notes: (json['body'] as String? ?? '').trim(),
  );
}

/// The processor this app runs on, named like the APK files.
String? currentAbi() => switch (Abi.current()) {
  Abi.androidArm64 => 'arm64-v8a',
  Abi.androidArm => 'armeabi-v7a',
  Abi.androidX64 => 'x86_64',
  _ => null,
};

/// "4,7 МБ".
String formatSize(int bytes) {
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(1).replaceAll('.', ',')} МБ';
}
