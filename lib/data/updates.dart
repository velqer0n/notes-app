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

  /// What CI lists for this version (sizes, SHA-256, patches and gzip
  /// copies): `notty-1.0.N.json` next to the APKs. Older releases have none.
  String get manifestUrl => '$_downloads/v$version/notty-$version.json';

  /// A file of this release by name.
  String fileUrl(String name) => '$_downloads/v$version/$name';
}

/// A patch from an installed version to the release's APK.
class ApkPatch {
  final String name;
  final int size;
  final int oldSize;
  final String oldSha256;
  const ApkPatch(this.name, this.size, this.oldSize, this.oldSha256);
}

/// The release's APK for one processor, as `notty-1.0.N.json` lists it.
class ApkEntry {
  final String name;
  final int size;
  final String sha256;

  /// The gzip copy (about half the size): (file name, size).
  final (String, int)? gz;

  /// Patches by the build they start from.
  final Map<int, ApkPatch> patches;
  const ApkEntry({
    required this.name,
    required this.size,
    required this.sha256,
    this.gz,
    this.patches = const {},
  });

  /// The entry for [apkName] in [json]; null when it is not there or the
  /// file is not like CI writes it (then the APK is downloaded as before).
  static ApkEntry? parse(Object? json, String apkName) {
    final apks = json is Map ? json['apks'] : null;
    if (apks is! Map) return null;
    for (final e in apks.values) {
      if (e is! Map || e['name'] != apkName) continue;
      final size = e['size'], sha = e['sha256'];
      if (size is! num || sha is! String || sha.length != 64) return null;
      final gz = e['gz'];
      final patches = <int, ApkPatch>{};
      final ps = e['patches'];
      if (ps is Map) {
        for (final MapEntry(:key, :value) in ps.entries) {
          final from = int.tryParse('$key');
          if (from == null || value is! Map) continue;
          final (n, sz, os, oh) = (
            value['name'],
            value['size'],
            value['oldSize'],
            value['oldSha256'],
          );
          if (n is String && sz is num && os is num && oh is String) {
            patches[from] = ApkPatch(n, sz.toInt(), os.toInt(), oh);
          }
        }
      }
      return ApkEntry(
        name: apkName,
        size: size.toInt(),
        sha256: sha,
        gz: gz is Map && gz['name'] is String && gz['size'] is num
            ? (gz['name'] as String, (gz['size'] as num).toInt())
            : null,
        patches: patches,
      );
    }
    return null;
  }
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
