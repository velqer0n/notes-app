import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/screens/settings_screen.dart' show entryWords;
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';

void main() {
  test('how long the way in took', () {
    expect(entryWords(const EntryTimes()), '');
    expect(
      entryWords(
        const EntryTimes(
          start: Duration(milliseconds: 420),
          password: Duration(milliseconds: 90),
          notes: Duration(milliseconds: 1840),
          count: 1200,
        ),
      ),
      'до первого экрана 0,4 с\n'
      'проверка пароля 0,1 с\n'
      'чтение записей (1200) 1,8 с',
    );
  });

  testWidgets('an .xapk goes in with its parts; an .svg put in as a file is '
      'shown', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    expect(app.entry.notes, isNotNull);
    final (n, a, svg) = (await t.runAsync(() async {
      final n = await app.vault.createNode(NodeType.note, null, title: 'А');
      Future<Attachment> put(String name, List<int> b) async =>
          app.vault.addFileAttachment(
            n,
            await File('${(await s.tempDir()).path}/$name').writeAsBytes(b),
            kind: AttachmentKind.file,
            name: name,
          );
      ArchiveFile f(String n, int size) =>
          ArchiveFile.bytes(n, List.filled(size, 65));
      return (
        n,
        await put(
          'игра.xapk',
          ZipEncoder().encode(
            Archive()
              ..addFile(f('com.game.apk', 50))
              ..addFile(f('config.arm64_v8a.apk', 30))
              ..addFile(f('config.x86.apk', 20)),
          ),
        ),
        await put(
          'знак.svg',
          utf8.encode(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9">'
            '<rect width="9" height="9"/></svg>',
          ),
        ),
      );
    }))!;
    s.apk = const ApkInfo(
      id: 'com.game',
      label: 'Игра',
      version: '2.0',
      code: 2,
    );
    final context = t.element(find.byType(Scaffold).last);
    unawaited(openOther(context, a, node: n));
    await pumpUntil(t, find.byKey(const Key('apkInstall')));
    expect(find.textContaining('частей: 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('apkInstall')));
    await t.pumpAndSettle();
    await pumpIo(t);
    expect(s.installed, [
      [50, 30],
    ]);
    // Nothing of it stays behind.
    final left = await t.runAsync(
      () async => (await s.tempDir())
          .listSync()
          .where((e) => e.path.contains('/app_'))
          .length,
    );
    expect(left, 0);
    await t.pump(const Duration(seconds: 12));

    unawaited(openOther(context, svg, node: n));
    await pumpUntil(t, find.byType(Image));
    expect(find.byIcon(Icons.broken_image), findsNothing);
    expect(find.text('знак.svg'), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });
}
