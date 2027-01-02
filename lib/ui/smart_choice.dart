import 'dart:io';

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
    const {
      'smart',
      'small',
      'talk',
    }.contains(context.vault.settings.views[_key]);

/// Which of the smart ones it is.
SmartPart smartPart(BuildContext context) =>
    SmartPart.by(context.vault.settings.views[_key]);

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
  if (!await partReady(context, smartPart(context), later: later) ||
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

/// «Лёгкий / Умный / Разговорный / Большой»: one choice for every place that translates.
class SmartChoice extends StatelessWidget {
  final VoidCallback? onChanged;
  const SmartChoice({super.key, this.onChanged});

  Future<void> _pick(BuildContext context, String choice) async {
    final app = context.app;
    final smart = choice != 'light', big = choice != 'small';
    if (smart) {
      final part = SmartPart.by(choice);
      await part.look(context.services);
      if (!context.mounted) return;
      if (!part.ready) {
        final m = phoneMemory();
        final small = m != null && m.all < (big ? 5 : 3) * (1 << 30);
        if (!await confirm(
          context,
          part.name,
          message:
              '${switch (choice) {
                'talk' => 'Лучший для английского: понимает обороты, шутки, сленг',
                'smart' => 'Прежний умный: знает любые пары языков',
                _ => 'Китайский и английский на русский и обратно, точнее лёгкого',
              }}, '
              'но это ${big ? 3 : '1,2'} ГБ на '
              'телефоне и заметно дольше: страница комикса может занять '
              'минуту и больше.\n\n'
              '${small ? 'На этом телефоне ${_gb(m.all)} ГБ оперативной памяти, а '
                        'нужно от ${big ? 6 : 4}. Скорее всего, он не потянет: лучше '
                        'оставить лёгкий.' : 'Во время работы нужно около 1,5 ГБ свободной памяти.'}'
              '\n\nСкачивать лучше по Wi-Fi.',
          ok: small ? 'ВСЁ РАВНО' : 'ВЫБРАТЬ',
        )) {
          return;
        }
      }
    }
    app.keepView(_key, choice);
    onChanged?.call();
    if (smart && context.mounted) {
      await partReady(context, SmartPart.by(choice));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (context.services.smartTranslator == null) return const SizedBox();
    final now = smartOn(context)
        ? '${context.vault.settings.views[_key]}'
        : 'light';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          key: const Key('smartChoice'),
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (value, name, icon) in const [
              ('light', 'Лёгкий', Icons.bolt),
              ('small', 'Умный', Icons.psychology_outlined),
              ('talk', 'Разговорный', Icons.record_voice_over_outlined),
              ('smart', 'Большой', Icons.psychology_outlined),
            ])
              ChoiceChip(
                avatar: Icon(icon, size: 18),
                showCheckmark: false,
                label: Text(name),
                selected: now == value,
                onSelected: (_) {
                  if (now != value) _pick(context, value);
                },
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(switch (now) {
            'small' =>
              'С китайского и английского на русский и обратно: точнее и '
                  'живее, но дольше',
            'talk' =>
              'Лучший для английского: обороты, шутки, сленг. Просит больше '
                  'места и памяти',
            'smart' => 'Прежний умный: больше места и памяти',
            _ => 'Быстро, но бывает коряво',
          }, style: TextStyle(color: NColors.textDim, fontSize: 12)),
        ),
      ],
    );
  }
}

/// A text by the smart one. [around]: by way of English, another try at
/// what came out wrong. What it would not say stays as it was.
Future<(String, bool)> smartText(
  SmartTranslator engine,
  File file,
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
        final r = await smartLines(engine, file, flat, from: from, to: to);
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
