import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/file_date.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/move_in.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';
import 'helpers.dart';

/// A photo with the time the camera wrote.
Uint8List _shot(String at) {
  final p = img.Image(width: 8, height: 8);
  p.exif.exifIfd['DateTimeOriginal'] = img.IfdValueAscii(at);
  return img.encodeJpg(p);
}

Uint8List _film(DateTime at) {
  final d = ByteData(16 + 8 + 28);
  void name(int i, String s) {
    for (var k = 0; k < 4; k++) {
      d.setUint8(i + k, s.codeUnitAt(k));
    }
  }

  d.setUint32(0, 16);
  name(4, 'ftyp');
  name(8, 'isom');
  d.setUint32(16, 36);
  name(20, 'moov');
  d.setUint32(24, 28);
  name(28, 'mvhd');
  d.setUint32(36, at.toUtc().difference(DateTime.utc(1904)).inSeconds);
  return d.buffer.asUint8List();
}

void main() {
  test('the date in a name', () {
    for (final (name, at) in [
      ('Screenshot_20230903_141715_App.jpg', DateTime(2023, 9, 3, 14, 17, 15)),
      ('Screenshot_2023-09-03-14-17-15.png', DateTime(2023, 9, 3, 14, 17, 15)),
      ('photo_2023-09-03_14-17-15 (2).jpg', DateTime(2023, 9, 3, 14, 17, 15)),
      ('IMG-20230903-WA0001.jpg', DateTime(2023, 9, 3, 12)),
      ('20230903141715.jpg', DateTime(2023, 9, 3, 14, 17, 15)),
      ('Кит 5.jpg', null),
      ('1693738635123.jpg', null),
      ('2023090314.jpg', null),
      ('20230231.jpg', null),
      ('20990101_101010.jpg', null),
      ('1920x1080.jpg', null),
    ]) {
      expect(madeInName(name), at, reason: name);
    }
  });

  test('the camera first, then the name, then the file', () async {
    final d = await tempDir();
    final old = DateTime(2019, 5, 6, 7, 8, 9);
    final f = File('${d.path}/20230903_141715.jpg')
      ..writeAsBytesSync(_shot('2020:01:02 03:04:05'));
    f.setLastModifiedSync(old);
    expect(await madeAtOf(f), DateTime(2020, 1, 2, 3, 4, 5));
    f.writeAsBytesSync(img.encodeJpg(img.Image(width: 8, height: 8)));
    f.setLastModifiedSync(old);
    expect(await madeAtOf(f), DateTime(2023, 9, 3, 14, 17, 15));
    expect(await madeAtOf(f, 'Кит.jpg'), old);
    // A copy just made tells nothing.
    f.setLastModifiedSync(DateTime.now());
    expect(await madeAtOf(f, 'Кит.jpg'), isNull);
    // A film, and spoiled ones.
    final v = File('${d.path}/a.mp4')..writeAsBytesSync(_film(old));
    expect(await madeInside(FileSource(v)), old);
    final photo = _shot('2020:01:02 03:04:05');
    for (var n = 0; n < photo.length; n += 7) {
      v.writeAsBytesSync(photo.sublist(0, n));
      await madeInside(FileSource(v));
    }
  });

  test('kept with the attachment, the setting and a move', () {
    final at = DateTime(2020, 1, 2);
    final a = Attachment(
      id: 'x',
      kind: AttachmentKind.image,
      name: 'a',
      madeAt: at,
    );
    expect(Attachment.fromJson(a.toJson()).madeAt, at);
    expect(Attachment.fromJson(a.toJson()..remove('madeAt')).madeAt, isNull);
    final r = MoveRecord(
      id: 'x',
      path: 'p',
      nodeId: 'n',
      name: 'a',
      size: 1,
      kind: AttachmentKind.video,
      madeAt: at,
    );
    expect(MoveRecord.fromJson(r.toJson()).madeAt, at);
    expect(AppSettings.fromJson({}).keepFileDate, isTrue);
    expect(
      AppSettings.fromJson(
        const AppSettings().copyWith(keepFileDate: false).toJson(),
      ).keepFileDate,
      isFalse,
    );
  });

  testWidgets('saved to the phone with the date it had, or today', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final old = DateTime(2019, 5, 6, 7, 8, 9);
    final added = DateTime(2024, 2, 3, 4, 5);
    final note = await io(t, () async {
      v.clock = () => added;
      final n = await v.createNode(NodeType.note, null, title: 'Т');
      final d = await tempDir();
      final f = File('${d.path}/кит.jpg')..writeAsBytesSync([1, 2, 3]);
      f.setLastModifiedSync(old);
      await v.addFileAttachment(n, f, kind: AttachmentKind.image);
      // As those attached by earlier versions: no date kept.
      for (final name in ['Screenshot_20230903_141715.jpg', 'без даты.jpg']) {
        final a = await v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.image,
          name: name,
        );
        a.madeAt = null;
      }
      final film = File('${d.path}/ф.mp4')..writeAsBytesSync(_film(old));
      (await v.addFileAttachment(n, film, kind: AttachmentKind.video)).madeAt =
          null;
      return n;
    });
    expect(note.attachments.first.madeAt, old);
    services.opensSealed = true;
    final context = t.element(find.byType(Scaffold).last);
    await io(t, () => downloadAttachments(context, note.attachments));
    expect(services.savedAt, {
      'кит.jpg': old,
      'Screenshot_20230903_141715.jpg': DateTime(2023, 9, 3, 14, 17, 15),
      'без даты.jpg': added,
      'ф.mp4': old,
    });
    // An edited photo keeps it too.
    await io(t, () async {
      final d = await tempDir();
      final f = File('${d.path}/new.jpg')..writeAsBytesSync([4, 5]);
      await v.replaceEdited(note, note.attachments.first, f, name: 'к2.jpg');
    });
    expect(note.attachments.first.madeAt, old);
    services.savedAt.clear();
    await io(t, () => v.saveSettings(v.settings.copyWith(keepFileDate: false)));
    await io(t, () => downloadAttachments(context, note.attachments));
    expect(services.savedAt.keys, contains('к2.jpg'));
    expect(services.savedAt.values.where((x) => x != null), isEmpty);
    await t.pump(const Duration(seconds: 12));
  });
}
