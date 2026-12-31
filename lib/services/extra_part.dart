import 'dart:io';

import 'package:flutter/foundation.dart';

import 'background_work.dart';
import 'platform_services.dart';
import 'voice_store.dart' show VoiceFile, VoiceStore;

const _repo =
    'https://raw.githubusercontent.com/velqer0n/notes-app/'
    '99bfb9595da7498b954f1966673c0656b0ae3ad7/assets';

const _ocr =
    'https://raw.githubusercontent.com/velqer0n/notes-app/'
    '22503b3c13af7d39b8f6697dae131376f2386795/models/ocr';

/// A heavy piece of the app that not everyone needs: got once by a button,
/// works without the internet, can be removed.
class ExtraPart extends ChangeNotifier {
  final String id, name, what;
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

  /// Reading words off pages, columns of signs too (PP-OCR).
  static final pages = ExtraPart(
    'ocr',
    'Текст со страниц комиксов',
    'Читает русский, английский, японский и китайский на страницах: нужен '
        'для перевода комиксов и поиска по словам',
    const [
      VoiceFile(
        'find.onnx',
        '$_ocr/find.onnx',
        9929594,
        '090f04abcd9d9a7498bc4ebf677e4cb9bdce1fe4197ddb7e529f1ef44e1ff94f',
      ),
      VoiceFile(
        'read.onnx',
        '$_ocr/read.onnx',
        21159558,
        '4c6689f411e68e65426126b2fada8fb1fc060959d3c4838631fe50be4905e324',
      ),
      VoiceFile(
        'read.txt',
        '$_ocr/read.txt',
        74946,
        'f7aa897ca828a4c7c9e2739c30f9161a33306d532f020bcdb91dcfb664a5507e',
      ),
      VoiceFile(
        'read_ru.onnx',
        '$_ocr/read_ru.onnx',
        8071435,
        'cc2d5b0e1b5d386a63851418592afe9c77f088e5642a3d205f865cda8d637f91',
      ),
      VoiceFile(
        'read_ru.txt',
        '$_ocr/read_ru.txt',
        2780,
        '2de016b31edd687acfc1bf72170f4feff9f0c4893edac87cef30b2c5a82443ec',
      ),
    ],
  );

  Directory? dir;
  bool ready = false;
  WorkTask? task;
  bool get loading => _done != null || (task?.running ?? false);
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

  /// How the getting that goes on now ends.
  Future<bool> get done => _done ?? Future.value(ready);
  Future<bool>? _done;

  Future<bool> install(PlatformServices s) =>
      _done ??= fetch(s).whenComplete(() => _done = null);

  @protected
  Future<bool> fetch(PlatformServices s) async {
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
