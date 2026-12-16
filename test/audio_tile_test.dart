import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/attachments_view.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  testWidgets('audio has speed and loop; videos get their own row', (
    tester,
  ) async {
    // No real player in tests: thumbnails fall back to a film icon.
    VideoPlayerPlatform.instance = _NoVideo();
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Звук');
      final dir = await tempDir();
      final a = File('${dir.path}/bankai.mp3')..writeAsBytesSync([1, 2, 3]);
      await v.addFileAttachment(n, a, kind: AttachmentKind.audio);
      final m = File('${dir.path}/clip.mp4')..writeAsBytesSync([1, 2, 3]);
      await v.addFileAttachment(n, m, kind: AttachmentKind.video);
      return n;
    }))!;
    final audio = n.attachments.first;
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: ListView(
              children: [AttachmentsView(node: n, readOnly: false)],
            ),
          ),
        ),
      ),
    );
    await pumpIo(tester);
    await tester.pump();
    expect(find.byKey(const Key('videoGrid')), findsOneWidget);
    expect(find.byKey(const Key('videoThumb_0')), findsOneWidget);

    expect(find.text('1×'), findsOneWidget);
    await tester.tap(find.byKey(Key('audioSpeed_${audio.id}')));
    await tester.pumpAndSettle();
    expect(find.text('0,25×'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rate_1.5')).last);
    await tester.pumpAndSettle();
    expect(find.text('1,5×'), findsOneWidget);

    Color? loopColor() => tester
        .widget<Icon>(
          find.descendant(
            of: find.byKey(Key('audioLoop_${audio.id}')),
            matching: find.byType(Icon),
          ),
        )
        .color;
    final off = loopColor();
    await tester.tap(find.byKey(Key('audioLoop_${audio.id}')));
    await tester.pump();
    expect(loopColor(), isNot(off));
  });
}

class _NoVideo extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Future<int?> create(DataSource dataSource) async =>
      throw UnsupportedError('test');
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async =>
      throw UnsupportedError('test');
}
