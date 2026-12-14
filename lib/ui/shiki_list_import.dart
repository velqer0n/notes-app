import 'package:material_ui/material_ui.dart';

import '../data/episodes.dart';
import '../data/models.dart';
import '../data/shikimori.dart';
import '../data/templates.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart' show showSnack;
import 'shikimori_import.dart'
    show shikiBigPictures, shikiFetch, shikiPhoto, shikiStopped;
import 'theme.dart';

const _statusOrder = [
  'watching',
  'rewatching',
  'completed',
  'on_hold',
  'dropped',
  'planned',
];

const _statusNames = {
  'watching': 'Смотрю',
  'rewatching': 'Пересматриваю',
  'completed': 'Просмотрено',
  'on_hold': 'Отложено',
  'dropped': 'Брошено',
  'planned': 'Запланировано',
};

class ShikiListResult {
  bool stopped = false;
  int created = 0;
  int updated = 0;
}

/// Puts someone's Shikimori list into the titles: finds the same title
/// (by its Shikimori id or name) or makes a new one; status, score,
/// how far, rewatches. Nothing already rated or watched is lowered.
Future<ShikiListResult> applyShikiRates(
  Vault vault,
  PlatformServices s,
  List<ShikiRate> rates, {
  bool posters = false,
  void Function(int done, int total)? onStep,
  bool Function()? stop,
}) async {
  final r = ShikiListResult();
  final titles = [
    for (final n in vault.allNotes())
      if (n.data['template'] == 'title') n,
  ];
  shikiStopped = false;
  // Full-size posters where Shikimori has them.
  final big = <String, String>{};
  if (posters) {
    for (final manga in [false, true]) {
      final ids = [
        for (final x in rates)
          if (x.item.ref.manga == manga) x.item.ref.id,
      ];
      if (ids.isEmpty) continue;
      final m = await shikiBigPictures(
        s,
        ids,
        kind: manga ? 'mangas' : 'animes',
      );
      for (final e in m.entries) {
        big[ShikiRef(e.key, manga: manga).key] = e.value;
      }
    }
  }
  for (final (i, rate) in rates.indexed) {
    if (stop?.call() ?? false) {
      r.stopped = true;
      break;
    }
    onStep?.call(i, rates.length);
    final item = rate.item;
    var n = titles.where((t) => t.str('shiki') == item.ref.key).firstOrNull;
    n ??= titles
        .where(
          (t) =>
              t.str('shiki').isEmpty &&
              {
                item.russian.toLowerCase(),
                item.name.toLowerCase(),
              }.contains(t.title.trim().toLowerCase()),
        )
        .firstOrNull;
    final fresh = n == null;
    if (n == null) {
      n = await vault.createNode(
        NodeType.note,
        null,
        title: item.title,
        template: 'title',
      );
      titles.add(n);
      n.data['kind'] = shikiTitleKind(item);
      if (item.year > 0) n.data['year'] = '${item.year}';
    }
    n.data['shiki'] = item.ref.key;
    if (progressOf(n).total == 0 && item.count > 0) {
      setProgressTotal(n, item.count);
    }
    final seen = watchedTotal(n);
    if (rate.progress > seen) {
      // Dates are unknown: kept out of the diary.
      markWatched(n, seen + 1, rate.progress, day: '');
    }
    if (rate.score > 0 && n.rating == 0) n.data['rating'] = rate.score;
    if (fresh || n.str('status').isEmpty || n.str('status') == 'Хочу') {
      n.data['status'] = rate.notty;
    }
    if (fresh && rate.rewatches > 0) {
      n.pastViews = [
        for (var k = 0; k < rate.rewatches; k++)
          Viewing(count: item.count, rating: rate.score),
      ];
    }
    if (posters && n.gallery.isEmpty && item.image != null) {
      final id = await shikiPhoto(
        vault,
        s,
        n,
        big[item.ref.key] ?? item.image!,
        'poster',
      );
      if (id != null) n.data['photoId'] = id;
    }
    await vault.save(n);
    fresh ? r.created++ : r.updated++;
  }
  onStep?.call(rates.length, rates.length);
  return r;
}

/// «Импорт списка с Shikimori»: nickname → which lists → import.
Future<void> importShikiList(BuildContext context) async {
  final services = context.services;
  final vault = context.vault;
  final nick = TextEditingController();
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Список с Shikimori'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('shikiNick'),
            controller: nick,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Ник на Shikimori'),
            onSubmitted: (_) => Navigator.pop(c, true),
          ),
          const SizedBox(height: 8),
          Text(
            'Список должен быть открыт в настройках профиля. '
            'В интернет уходит только ник.',
            style: TextStyle(color: NColors.textDim, fontSize: 12.5),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('ОТМЕНА'),
        ),
        FilledButton(
          key: const Key('shikiNickOk'),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('ДАЛЕЕ'),
        ),
      ],
    ),
  );
  if (go != true || nick.text.trim().isEmpty || !context.mounted) return;
  List<ShikiRate> rates;
  try {
    rates = [
      ...parseShikiRates(await shikiFetch(services, shikiRatesUrl(nick.text))),
      ...parseShikiRates(
        await shikiFetch(services, shikiRatesUrl(nick.text, manga: true)),
        manga: true,
      ),
    ];
  } catch (_) {
    if (context.mounted) {
      showSnack(context, 'Не удалось загрузить список — проверьте ник и сеть');
    }
    return;
  }
  if (!context.mounted) return;
  if (rates.isEmpty) {
    showSnack(context, 'Список пуст или закрыт');
    return;
  }
  final counts = <String, int>{};
  for (final r in rates) {
    counts[r.status] = (counts[r.status] ?? 0) + 1;
  }
  final picked = {...counts.keys};
  var posters = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text('Найдено: ${rates.length}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final st in [
                ..._statusOrder.where(counts.containsKey),
                ...counts.keys.where((k) => !_statusOrder.contains(k)),
              ])
                CheckboxListTile(
                  key: Key('shikiRate_$st'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: picked.contains(st),
                  title: Text('${_statusNames[st] ?? st} · ${counts[st]}'),
                  onChanged: (v) =>
                      set(() => v! ? picked.add(st) : picked.remove(st)),
                ),
              CheckboxListTile(
                key: const Key('shikiRatePosters'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: posters,
                title: const Text('Скачать постеры'),
                subtitle: const Text('дольше, по одному'),
                onChanged: (v) => set(() => posters = v!),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('ОТМЕНА'),
          ),
          FilledButton(
            key: const Key('shikiListGo'),
            onPressed: picked.isEmpty ? null : () => Navigator.pop(c, true),
            child: const Text('ИМПОРТ'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final chosen = [
    for (final r in rates)
      if (picked.contains(r.status)) r,
  ];
  final step = ValueNotifier<(int, int)>((0, chosen.length));
  final stop = ValueNotifier(false);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => PopScope(
      canPop: false,
      child: AlertDialog(
        actions: [
          ValueListenableBuilder(
            valueListenable: stop,
            builder: (c, stopping, _) => TextButton(
              key: const Key('shikiListStop'),
              onPressed: stopping ? null : () => stop.value = true,
              child: const Text('ОСТАНОВИТЬ'),
            ),
          ),
        ],
        content: ValueListenableBuilder(
          valueListenable: step,
          builder: (c, v, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Импорт ${v.$1} из ${v.$2}'),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: v.$2 == 0 ? null : v.$1 / v.$2),
            ],
          ),
        ),
      ),
    ),
  );
  // No auto-lock while it works: it may take minutes with posters.
  final res = await services.whileBusy(
    () => applyShikiRates(
      vault,
      services,
      chosen,
      posters: posters,
      onStep: (a, b) => step.value = (a, b),
      stop: () => stop.value,
    ),
  );
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();
  showSnack(
    context,
    '${res.stopped ? 'Остановлено. ' : ''}'
    'Добавлено ${res.created}, обновлено ${res.updated}',
  );
}
