import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/toasts.dart';
import 'package:notty/ui/media_add.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('kinds of files are known the same everywhere', () {
    for (final (name, kind) in [
      ('a.TS', AttachmentKind.video),
      ('a.wmv', AttachmentKind.video),
      ('a.amr', AttachmentKind.audio),
      ('a.heic', AttachmentKind.image),
      ('a.avif', AttachmentKind.image),
      ('a.djvu', AttachmentKind.file),
    ]) {
      expect(kindOfFile(name), kind, reason: name);
    }
  });

  testWidgets('saved to the phone without a copy between; no room is told', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final note = await io(t, () async {
      final n = await app.vault.createNode(NodeType.note, null, title: 'Т');
      final d = await tempDir();
      for (final (name, kind) in [
        ('фильм.mp4', AttachmentKind.video),
        ('фото.jpg', AttachmentKind.image),
      ]) {
        final f = File('${d.path}/$name')..writeAsBytesSync([1, 2, 3]);
        await app.vault.addFileAttachment(n, f, kind: kind, name: name);
      }
      return n;
    });
    final context = t.element(find.byType(Scaffold).last);
    services
      ..opensSealed = true
      ..free = 1 << 30;
    await io(t, () => downloadAttachments(context, note.attachments));
    // The picture goes as before: the phone looks into it first.
    expect(services.savedSealed, ['фильм.mp4']);
    expect(services.saved.keys, ['фото.jpg']);
    services.free = 1 << 20;
    await io(t, () => downloadAttachments(context, note.attachments));
    expect(services.savedSealed.length, 1);
    expect(Toasts.instance.items.last.message, contains('мало места'));
    await t.pump(const Duration(seconds: 30));
  });
}
