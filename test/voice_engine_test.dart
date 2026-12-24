import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/services/voice_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all but the network itself opens', () async {
    final d = Directory.systemTemp.createTempSync('voice');
    addTearDown(() => d.deleteSync(recursive: true));
    File('${d.path}/unicode_indexer.json').writeAsStringSync('[1,2,3]');
    final e = OnnxVoice(d);
    await e.warm();
    // There is no network here, but it is what is asked for.
    await expectLater(
      e.say('Да.', 'F1'),
      throwsA(isA<MissingPluginException>()),
    );
    await e.close();
  });

  test('the silence at the ends goes, what sounds stays', () {
    final x = Float32List(44100);
    for (var i = 20000; i < 30000; i++) {
      x[i] = i.isEven ? 0.5 : -0.5;
    }
    final y = trimmed(x, 44100);
    expect(y.length, inInclusiveRange(10000, 16000));
    expect(y.where((v) => v != 0).length, 10000);
  });
}
