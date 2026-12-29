import 'dart:io';

import 'package:flutter/foundation.dart';

import 'background_work.dart';
import 'platform_services.dart';
import 'voice_store.dart' show VoiceFile, VoiceStore;

const _repo =
    'https://raw.githubusercontent.com/velqer0n/notes-app/'
    '99bfb9595da7498b954f1966673c0656b0ae3ad7/assets';

/// A heavy piece of the app that not everyone needs: got once by a button,
/// works without the internet, can be removed.
class ExtraPart extends ChangeNotifier {
  final String id, name, what;
  @protected
  @visibleForTesting
  List<VoiceFile> files;
  ExtraPart(this.id, this.name, this.what, this.files);

  /// Cutting a figure out of a photo (MobileSAM).
  static final cut = ExtraPart(
    'cut',
    'Точное вырезание фигур',
    'В редакторе фото, «Вырезать»: само находит края персонажа. Без него '
        'вырезается по цветам, грубее',
    const [
      VoiceFile(
        'look.onnx',
        '$_repo/cut/look.onnx',
        14106884,
        '16fc28b994548bc64495da143d47caa75cda2ad44822a80af6dae22e00d0f514',
      ),
      VoiceFile(
        'ask.onnx',
        '$_repo/cut/ask.onnx',
        4675484,
        '05fa144303cc63c9074234b1fadf78d18c3b64e1092852ec18b73f6801ce782c',
      ),
    ],
  );

  /// Reading words off a photo (Tesseract).
  static final text = ExtraPart(
    'tessdata',
    'Текст с фото',
    'Читает русский и английский со снимков и сканов',
    const [
      VoiceFile(
        'rus.traineddata',
        '$_repo/tessdata/rus.traineddata',
        3861738,
        'e16e5e036cce1d9ec2b00063cf8b54472625b9e14d893a169e2b0dedeb4df225',
      ),
      VoiceFile(
        'eng.traineddata',
        '$_repo/tessdata/eng.traineddata',
        4113088,
        '7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2',
      ),
    ],
  );

  Directory? dir;
  bool ready = false;
  WorkTask? task;
  bool get loading => task?.running ?? false;
  int get size => files.fold(0, (a, f) => a + f.size);

  Future<void> look(PlatformServices s) async {
    // Tesseract wants its files in a folder of this very name.
    final d = dir = Directory('${(await s.appDir()).path}/parts/$id');
    var all = true;
    for (final f in files) {
      final x = File('${d.path}/${f.name}');
      if (!await x.exists() || await x.length() != f.size) all = false;
    }
    ready = all;
    notifyListeners();
  }

  Future<bool> install(PlatformServices s) async {
    if (loading) return false;
    await look(s);
    if (ready) return true;
    return VoiceStore.getFiles(
      s,
      dir!,
      files,
      name,
      done: 'Готово: $name',
      begun: (t) {
        task = t;
        notifyListeners();
      },
      look: () => look(s),
    );
  }

  Future<void> remove(PlatformServices s) async {
    final d = dir;
    if (d != null && await d.exists()) await d.delete(recursive: true);
    await look(s);
  }
}
