import 'package:material_ui/material_ui.dart';

import '../data/translate_text.dart';
import '../services/light_translator.dart';
import '../services/smart_translator.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'parts.dart';
import 'theme.dart';

const _key = 'translator';

/// Whether the smart translator was chosen, on a phone that can run it.
bool smartOn(BuildContext context) =>
    context.services.smartTranslator != null &&
    context.vault.settings.views[_key] == 'smart';

String _gb(int bytes) =>
    (bytes / (1 << 30)).toStringAsFixed(1).replaceAll('.', ',');

/// The files of the translator chosen, asked for where they are not there.
Future<bool> translatorReady(
  BuildContext context, {
  required String from,
  required String to,
  VoidCallback? later,
}) async {
  if (!smartOn(context)) {
    return partReady(context, LightPart.of(from, to), later: later);
  }
  if (!await partReady(context, SmartPart.instance, later: later) ||
      !context.mounted) {
    return false;
  }
  final m = phoneMemory();
  if (m == null || m.free > 3 * (1 << 29)) return true;
  // Android ends an app that asks for too much.
  return confirm(
    context,
    'Мало свободной памяти',
    message:
        'Свободно ${_gb(m.free)} ГБ, умному переводчику надо около 1,5. '
        'Закройте другие приложения или переведите лёгким, иначе телефон '
        'может закрыть Notty. Заметки от этого не пострадают',
    ok: 'ВСЁ РАВНО',
  );
}

/// «Лёгкий / Умный»: one choice for every place that translates.
class SmartChoice extends StatelessWidget {
  final VoidCallback? onChanged;
  const SmartChoice({super.key, this.onChanged});

  Future<void> _pick(BuildContext context, bool smart) async {
    final app = context.app;
    if (smart) {
      final part = SmartPart.instance;
      await part.look(context.services);
      if (!context.mounted) return;
      if (!part.ready) {
        final m = phoneMemory();
        final small = m != null && m.all < 5 * (1 << 30);
        if (!await confirm(
          context,
          'Умный переводчик',
          message:
              'Переводит живее и сразу с языка на язык, но это 3 ГБ на '
              'телефоне и заметно дольше: страница комикса может занять '
              'минуту и больше.\n\n'
              '${small ? 'На этом телефоне ${_gb(m.all)} ГБ оперативной памяти, а '
                        'нужно от 6. Скорее всего, он не потянет: лучше '
                        'оставить лёгкий.' : 'Во время работы нужно около 1,5 ГБ свободной памяти.'}'
              '\n\nСкачивать лучше по Wi-Fi.',
          ok: small ? 'ВСЁ РАВНО' : 'ВЫБРАТЬ',
        )) {
          return;
        }
      }
    }
    app.keepView(_key, smart ? 'smart' : 'light');
    onChanged?.call();
    if (smart && context.mounted) await partReady(context, SmartPart.instance);
  }

  @override
  Widget build(BuildContext context) {
    if (context.services.smartTranslator == null) return const SizedBox();
    final smart = smartOn(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          key: const Key('smartChoice'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: false,
              icon: Icon(Icons.bolt, size: 18),
              label: Text('Лёгкий'),
            ),
            ButtonSegment(
              value: true,
              icon: Icon(Icons.psychology_outlined, size: 18),
              label: Text('Умный'),
            ),
          ],
          selected: {smart},
          onSelectionChanged: (s) => _pick(context, s.single),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            smart
                ? 'Точнее и живее, но намного дольше'
                : 'Быстро, но бывает коряво',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

/// A text by the smart one. [around]: by way of English, another try at
/// what came out wrong. What it would not say stays as it was.
Future<(String, bool)> smartText(
  SmartTranslator engine,
  String text, {
  required String from,
  required String to,
  bool around = false,
}) async {
  var whole = true;
  Future<String> go(String text, String from, String to) =>
      translateText(text, (lines) async {
        final parts = [for (final l in lines) sentencesOf(l)];
        final flat = [for (final p in parts) ...p];
        final r = await smartLines(
          engine,
          SmartPart.instance.file,
          flat,
          from: from,
          to: to,
        );
        var at = 0;
        return [
          for (final p in parts)
            [
              for (final own in p)
                r[at++] ??
                    () {
                      whole = false;
                      return own;
                    }(),
            ].join(to == 'ja' || to == 'zh' ? '' : ' '),
        ];
      });
  final r = around
      ? await go(await go(text, from, 'en'), 'en', to)
      : await go(text, from, to);
  return (r, whole);
}
