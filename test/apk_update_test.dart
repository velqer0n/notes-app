import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/bspatch.dart';
import 'package:notty/data/updates.dart';
import 'package:notty/services/apk_update.dart';

import 'fakes.dart';
import 'helpers.dart';

// Made by Python's bsdiff4, as CI makes the patches.
final _old = File('test/fixtures/patch_old.bin').readAsBytesSync();
final _new = File('test/fixtures/patch_new.bin').readAsBytesSync();
final _patch = File('test/fixtures/patch_old_to_new.bsdiff').readAsBytesSync();

const _apk = 'notty-1.0.15-arm64-v8a.apk';
const _release = Release(
  build: 15,
  apkUrl:
      'https://github.com/velqer0n/notty-releases/releases/download/v1.0.15/$_apk',
  apkName: _apk,
  size: 55004,
);

Map<String, Object?> _manifest({
  bool patch = true,
  bool gz = true,
  String? oldSha,
  String? sha,
}) => {
  'build': 15,
  'apks': {
    'arm64-v8a': {
      'name': _apk,
      'size': _new.length,
      'sha256': sha ?? sha256Hex(_new),
      if (gz) 'gz': {'name': '$_apk.gz', 'size': 30000},
      'patches': {
        if (patch)
          '14': {
            'name': 'notty-1.0.15-arm64-v8a.from-14.patch',
            'size': _patch.length,
            'oldSize': _old.length,
            'oldSha256': oldSha ?? sha256Hex(_old),
          },
      },
    },
  },
};

String _url(String name) => _release.fileUrl(name);

Future<(FakeServices, File)> _setUp({List<int>? installed}) async {
  final dir = await tempDir();
  final s = FakeServices(dir);
  final apk = File('${dir.path}/base.apk')..writeAsBytesSync(installed ?? _old);
  s.apkPath = apk.path;
  s.files[_url('notty-1.0.15-arm64-v8a.from-14.patch')] = _patch;
  s.files[_url('$_apk.gz')] = gzip.encode(_new);
  s.files[_release.apkUrl] = _new;
  return (s, File('${dir.path}/notty-1.0.15.apk'));
}

void main() {
  test('bspatch makes the new file of the old one, byte for byte', () {
    expect(bspatch(_old, _patch), _new);
    expect(() => bspatch(_old, Uint8List(40)), throwsFormatException);
  });

  test('the release list of a version: patches, gzip copy, checksums', () {
    final e = ApkEntry.parse(_manifest(), _apk)!;
    expect(e.sha256, sha256Hex(_new));
    expect(e.gz, ('$_apk.gz', 30000));
    expect(e.patches[14]!.oldSize, _old.length);
    expect(ApkEntry.parse(_manifest(), 'notty-1.0.15.apk'), isNull);
    expect(ApkEntry.parse({'apks': 'x'}, _apk), isNull);
    expect(_release.manifestUrl, endsWith('/v1.0.15/notty-1.0.15.json'));
  });

  test('a patch to the installed version: only the patch is downloaded, '
      'the APK made of it is the release\'s', () async {
    final (s, done) = await _setUp();
    s.web[_release.manifestUrl] = _manifest();
    final got = await fetchApk(s, _release, done, build: 14);
    expect(got!.$2, ApkWay.patch);
    expect(got.$1.readAsBytesSync(), _new);
    expect(s.downloads, [_url('notty-1.0.15-arm64-v8a.from-14.patch')]);
    // Nothing left over beside it.
    expect(
      done.parent.listSync().map((f) => f.uri.pathSegments.last),
      isNot(contains(endsWith('.patch'))),
    );
  });

  test('another version installed (not the one the patch is for): the '
      'gzip copy instead', () async {
    final (s, done) = await _setUp(
      installed: [..._old.sublist(0, 100), 9, ..._old.sublist(101)],
    );
    s.web[_release.manifestUrl] = _manifest();
    final got = await fetchApk(s, _release, done, build: 14);
    expect(got!.$2, ApkWay.gzip);
    expect(got.$1.readAsBytesSync(), _new);
  });

  test('no patch from this version, or a different size installed: the '
      'patch is not even downloaded', () async {
    final (s, done) = await _setUp();
    s.web[_release.manifestUrl] = _manifest();
    final got = await fetchApk(s, _release, done, build: 12);
    expect(got!.$2, ApkWay.gzip);
    expect(s.downloads, [_url('$_apk.gz')]);

    final (s2, done2) = await _setUp(installed: _old.sublist(1));
    s2.web[_release.manifestUrl] = _manifest();
    expect((await fetchApk(s2, _release, done2, build: 14))!.$2, ApkWay.gzip);
    expect(s2.downloads, [_url('$_apk.gz')]);
  });

  test('a result that does not match the checksum is never given: next '
      'way, and the full APK as the last', () async {
    final (s, done) = await _setUp();
    // The release says another checksum: patch, gzip and APK all differ.
    s.web[_release.manifestUrl] = _manifest(sha: 'a' * 64);
    expect(await fetchApk(s, _release, done, build: 14), isNull);
    expect(done.existsSync(), isFalse);
    expect(s.downloads, hasLength(3));
  });

  test(
    'the patch does not come: the gzip copy; that neither: the APK',
    () async {
      final (s, done) = await _setUp();
      s.web[_release.manifestUrl] = _manifest();
      s.files.remove(_url('notty-1.0.15-arm64-v8a.from-14.patch'));
      s.failing.add(_url('notty-1.0.15-arm64-v8a.from-14.patch'));
      s.files.remove(_url('$_apk.gz'));
      s.failing.add(_url('$_apk.gz'));
      final log = <String>[];
      final got = await fetchApk(s, _release, done, build: 14, log: log.add);
      expect(got!.$2, ApkWay.full);
      expect(got.$1.readAsBytesSync(), _new);
      expect(log, hasLength(2));
    },
  );

  test('an older release without the list: the APK as before', () async {
    final (s, done) = await _setUp();
    final got = await fetchApk(s, _release, done, build: 14);
    expect(got!.$2, ApkWay.full);
    expect(s.downloads, [_release.apkUrl]);
  });

  test('already downloaded whole: not again', () async {
    final (s, done) = await _setUp();
    s.web[_release.manifestUrl] = _manifest();
    await fetchApk(s, _release, done, build: 14);
    s.downloads.clear();
    final again = await fetchApk(s, _release, done, build: 14);
    expect(again!.$1.readAsBytesSync(), _new);
    expect(s.downloads, isEmpty);
  });

  test('the manifest CI writes is read as it is written', () {
    final ci = jsonDecode('''
{"build": 124, "apks": {"arm64-v8a": {"name": "notty-1.0.124-arm64-v8a.apk",
 "size": 40806811, "sha256": "${'9' * 64}", "patches": {"122":
 {"name": "notty-1.0.124-arm64-v8a.from-122.patch", "size": 1398506,
 "oldSize": 40741271, "oldSha256": "${'e' * 64}"}},
 "gz": {"name": "notty-1.0.124-arm64-v8a.apk.gz", "size": 20855345}}}}''');
    final e = ApkEntry.parse(ci, 'notty-1.0.124-arm64-v8a.apk')!;
    expect(e.patches.keys, [122]);
    expect(e.gz!.$2, 20855345);
  });
}
