import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/pc_link.dart';
import 'package:notty/ui/pc_link_screen.dart';

import 'fakes.dart';

void main() {
  testWidgets('what came from the computer goes into the notebook', (
    tester,
  ) async {
    packIterations = 1000;
    PcLink.findAddress = () async => '127.0.0.1';
    final link = PcLink.instance;
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    Future<void> put(String name, List<int> bytes, int size) async {
      final d = Directory(
        '${services.root.path}/from_computer/${name.hashCode}',
      )..createSync(recursive: true);
      File('${d.path}/about.json')
          .writeAsStringSync(jsonEncode({'name': name, 'size': size}));
      File('${d.path}/$name').writeAsBytesSync(bytes);
    }

    await tester.runAsync(() async {
      final world = await v.createNode(NodeType.folder, null, title: 'Мир');
      await v.createNode(NodeType.note, world.id, title: 'Герой');
      final f = File('${services.root.path}/w.notty');
      final t = await services.tempDir();
      await exportFolder(v, world, '1', f, t, iterations: 1000);
      final b = f.readAsBytesSync();
      await put('Мир.notty', b, b.length);
      await put('Запись.mp3', [1, 2, 3], 3);
      await put('Фильм.mp4', List.filled(4000, 1), 9000);
    });
    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(
      Navigator.push<void>(
        ctx,
        MaterialPageRoute(builder: (_) => const PcLinkScreen()),
      ),
    );
    await pumpUntil(tester, find.text('Фильм.mp4'));
    // On its way still: nothing to take yet.
    expect(find.byKey(const Key('pcTake_Фильм.mp4')), findsNothing);

    await tester.tap(find.byKey(const Key('pcStart')));
    await pumpUntil(tester, find.byKey(const Key('pcCode')));
    expect(find.text(link.address!), findsOneWidget);
    await tester.tap(find.byKey(const Key('pcStop')));
    await pumpUntil(tester, find.byKey(const Key('pcStart')));

    // Changed their mind: the file waits.
    final sound = find.byKey(const Key('pcTake_Запись.mp3'));
    await tester.ensureVisible(sound);
    await tester.tap(sound);
    await pumpUntil(tester, find.byKey(const Key('shareNew')));
    await tester.pump(const Duration(seconds: 1));
    await tester.binding.handlePopRoute();
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(sound, findsOneWidget);
    expect(link.incoming, hasLength(3));

    final pack = find.byKey(const Key('pcTake_Мир.notty'));
    await tester.ensureVisible(pack);
    await tester.tap(pack);
    await pumpUntil(tester, find.byType(TextField).hitTestable());
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField).last, '1');
    await tester.pump();
    await tester.tap(find.text('ЗАГРУЗИТЬ').last);
    for (var i = 0; i < 100 && link.incoming.length > 2; i++) {
      await pumpIo(tester, rounds: 10);
    }
    expect(link.incoming, hasLength(2));
    expect(v.all.where((n) => n.title == 'Герой'), hasLength(2));

    await tester.ensureVisible(sound);
    await tester.tap(sound);
    await pumpUntil(tester, find.byKey(const Key('shareNew')));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('shareNew')));
    for (var i = 0; i < 100 && link.incoming.length > 1; i++) {
      await pumpIo(tester, rounds: 10);
    }
    expect(link.incoming.single.name, 'Фильм.mp4');
    expect(
      v.all.expand((n) => n.attachments).map((a) => a.name),
      contains('Запись.mp3'),
    );
    await tester.pump(const Duration(seconds: 5));
  });
}
