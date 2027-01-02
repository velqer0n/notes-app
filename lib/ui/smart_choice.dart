import 'dart:async';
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
/// The one of Yandex speaks only English into Russian: of other pairs
/// ([from], [to]) the light one takes care.
bool smartOn(BuildContext context, {String from = '', String to = ''}) =>
    context.services.smartTranslator != null &&
    switch (context.vault.settings.views[_key]) {
      'yandex' => (from.isEmpty || from == 'en') && (to.isEmpty || to == 'ru'),
      final x => SmartPart.all.any((p) => p.choice == x),
    };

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
  if (!smartOn(context, from: from, to: to)) {
    return partReady(context, LightPart.of(from, to), later: later);
  }
  // Which one it is depends on what is here.
  for (final p in SmartPart.all) {
    await p.look(context.services);
    if (!context.mounted) return false;
  }
  final part = smartPart(context);
  if (!await partReady(context, part, later: later) || !context.mounted) {
    return false;
  }
  final m = phoneMemory();
  if (m == null || m.free > part.free) return true;
  // Android ends an app that asks for too much.
  return confirm(
    context,
    'Мало свободной памяти',
    message:
        'Свободно ${_gb(m.free)} ГБ, этому переводчику надо около ${_gb(part.free)}. '
        'Закройте другие приложения или переведите лёгким, иначе телефон '
        'может закрыть Notty. Заметки от этого не пострадают',
    ok: 'ВСЁ РАВНО',
  );
}

/// Chooses [part] for every place that translates, if the user still wants
/// it after what it costs is said, and gets its file. Null: the light one.
/// [chosen] is called before the file is asked for.
Future<void> chooseTranslator(
  BuildContext context,
  SmartPart? part, {
  VoidCallback? chosen,
}) async {
  final app = context.app;
  if (part != null) {
    await part.look(context.services);
    if (!context.mounted) return;
    if (!part.ready) {
      final m = phoneMemory();
      final weak = m != null && !part.fits(m.all);
      if (!await confirm(
        context,
        part.name,
        message:
            '${switch (part.choice) {
              'yandex' => 'Самый точный с английского на русский',
              'talk' => 'Понимает живой английский: обороты, шутки, сленг',
              'smart' => 'Прежний умный: знает любые пары языков',
              _ => 'Китайский и английский на русский и обратно, точнее лёгкого',
            }}, но это ${_gb(part.size)} ГБ на '
            'телефоне и заметно дольше: страница комикса может занять '
            'минуту и больше.\n\n'
            '${weak ? 'На этом телефоне ${_gb(m.all)} ГБ оперативной памяти, а '
                      'нужно от ${part.phone}. Скорее всего, он не потянет: лучше '
                      'выбрать поменьше.' : 'Во время работы нужно около ${_gb(part.free)} ГБ свободной памяти.'}'
            '\n\nСкачивать лучше по Wi-Fi.',
        ok: weak ? 'ВСЁ РАВНО' : 'ВЫБРАТЬ',
      )) {
        return;
      }
    }
  }
  app.keepView(_key, part?.choice ?? 'light');
  chosen?.call();
  if (part != null && context.mounted) await partReady(context, part);
}

/// «Лёгкий / Умный / Разговорный / Яндекс»: one choice for every place that
/// translates.
class SmartChoice extends StatefulWidget {
  final VoidCallback? onChanged;
  const SmartChoice({super.key, this.onChanged});
  @override
  State<SmartChoice> createState() => _SmartChoiceState();
}

class _SmartChoiceState extends State<SmartChoice> {
  bool _looked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_looked || context.services.smartTranslator == null) return;
    _looked = true;
    unawaited(SmartPart.instance.look(context.services));
  }

  // What is chosen shows at once, not when its gigabytes are here.
  Future<void> _pick(SmartPart? part) =>
      chooseTranslator(context, part, chosen: _told);

  void _told() {
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (context.services.smartTranslator == null) return const SizedBox();
    return ListenableBuilder(
      listenable: SmartPart.instance,
      builder: (context, _) {
        final now = smartOn(context) ? smartPart(context) : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              key: const Key('smartChoice'),
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final p in [null, ...SmartPart.offered])
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(switch (p?.choice) {
                      null => 'Лёгкий',
                      'small' => 'Умный',
                      'talk' => 'Разговорный',
                      'yandex' => 'Яндекс',
                      _ => 'Большой',
                    }),
                    selected: now == p,
                    onSelected: (_) {
                      if (now != p) unawaited(_pick(p));
                    },
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(switch (now?.choice) {
                null => 'Быстро, но бывает коряво',
                'small' =>
                  'С китайского и английского на русский и обратно: точнее и '
                      'живее, но дольше',
                'talk' =>
                  'Живой английский: обороты, шутки, сленг. Просит больше '
                      'места и памяти',
                'yandex' =>
                  'Самый точный, но только с английского на русский; '
                      'остальное переведёт лёгкий. Для телефонов от 12 ГБ',
                _ => 'Прежний умный: больше места и памяти',
              }, style: TextStyle(color: NColors.textDim, fontSize: 12)),
            ),
          ],
        );
      },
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
