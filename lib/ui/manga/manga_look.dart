import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../theme.dart';

/// Colours the pages are shown in.
enum MangaNight {
  none('Как есть'),
  warm('Тёплый'),
  dim('Темнее'),
  grey('Чёрно-белый'),
  sharp('Контрастнее'),
  invert('Негатив');

  const MangaNight(this.label);
  final String label;

  List<double>? get matrix => switch (this) {
    none => null,
    warm => const [
      .92, 0, 0, 0, 0, //
      0, .80, 0, 0, 0,
      0, 0, .58, 0, 0,
      0, 0, 0, 1, 0,
    ],
    dim => const [
      .55, 0, 0, 0, 0, //
      0, .53, 0, 0, 0,
      0, 0, .50, 0, 0,
      0, 0, 0, 1, 0,
    ],
    grey => const [
      .30, .59, .11, 0, 0, //
      .30, .59, .11, 0, 0,
      .30, .59, .11, 0, 0,
      0, 0, 0, 1, 0,
    ],
    // Pale scans: grey paper goes white, washed ink black.
    sharp => const [
      1.35, 0, 0, 0, -38, //
      0, 1.35, 0, 0, -38,
      0, 0, 1.35, 0, -38,
      0, 0, 0, 1, 0,
    ],
    invert => const [
      -.85, 0, 0, 0, 225, //
      0, -.85, 0, 0, 225,
      0, 0, -.85, 0, 225,
      0, 0, 0, 1, 0,
    ],
  };
}

/// The same for all titles; how one title is turned is kept with it.
class MangaLook {
  final bool crop;

  /// The name of a site in the corner of the pages is not shown.
  final bool clean;
  final MangaNight night;

  /// Null = the phone's own brightness.
  final double? light;

  /// Two pages side by side when the phone lies.
  final bool spread;

  /// Pages go from left to right, as in western comics.
  final bool ltr;

  /// How fast a strip goes by itself, 1–[fastest].
  final int speed;

  /// The time, the battery and the page over it when the bars are hidden.
  final bool clock;

  /// The volume buttons turn the pages.
  final bool keys;

  /// A wide page is shown as two, one half after the other.
  final bool split;

  /// Empty margins of a strip, percent of the screen on each side.
  final int pad;

  /// A touch near the edge of a strip goes to the next picture, not a screen on.
  final bool frames;

  /// For now as in the file: what is changed here waits, not lost.
  final bool plain;

  /// What is to be drawn.
  MangaLook get shown => plain
      ? copyWith(
          crop: false,
          clean: false,
          night: MangaNight.none,
          split: false,
          pad: 0,
        )
      : this;
  bool get changed =>
      crop || clean || split || pad > 0 || night != MangaNight.none;
  static const fastest = 10;

  /// The same in dots a second.
  double get perSecond => 20 * math.pow(1.3, speed - 1).toDouble();
  const MangaLook({
    this.frames = false,
    this.split = false,
    this.pad = 0,
    this.plain = false,
    this.clock = false,
    this.keys = false,
    this.speed = 4,
    this.crop = false,
    this.clean = false,
    this.night = MangaNight.none,
    this.light,
    this.spread = true,
    this.ltr = false,
  });

  factory MangaLook.fromJson(Map<String, dynamic> j) => MangaLook(
    crop: j['crop'] == true,
    clean: j['clean'] == true,
    night:
        MangaNight.values.where((n) => n.name == j['night']).firstOrNull ??
        MangaNight.none,
    light: (j['light'] as num?)?.toDouble().clamp(0.01, 1),
    spread: j['spread'] != false,
    ltr: j['ltr'] == true,
    clock: j['clock'] == true,
    keys: j['keys'] == true,
    frames: j['frames'] == true,
    split: j['split'] == true,
    pad: ((j['pad'] as num?)?.toInt() ?? 0).clamp(0, 30),
    plain: j['plain'] == true,
    speed: ((j['speed'] as num?)?.toInt() ?? 4).clamp(1, fastest),
  );

  Map<String, dynamic> toJson() => {
    if (crop) 'crop': true,
    if (clean) 'clean': true,
    if (night != MangaNight.none) 'night': night.name,
    'light': ?light,
    if (!spread) 'spread': false,
    if (ltr) 'ltr': true,
    if (clock) 'clock': true,
    if (keys) 'keys': true,
    if (frames) 'frames': true,
    if (split) 'split': true,
    if (pad > 0) 'pad': pad,
    if (plain) 'plain': true,
    if (speed != 4) 'speed': speed,
  };

  MangaLook copyWith({
    bool? crop,
    bool? clean,
    MangaNight? night,
    double? light,
    bool ownLight = false,
    bool? spread,
    bool? ltr,
    int? speed,
    bool? clock,
    bool? keys,
    bool? frames,
    bool? split,
    int? pad,
    bool? plain,
  }) => MangaLook(
    split: split ?? this.split,
    pad: pad ?? this.pad,
    plain: plain ?? this.plain,
    clock: clock ?? this.clock,
    keys: keys ?? this.keys,
    frames: frames ?? this.frames,
    speed: speed ?? this.speed,
    crop: crop ?? this.crop,
    clean: clean ?? this.clean,
    night: night ?? this.night,
    light: ownLight ? null : light ?? this.light,
    spread: spread ?? this.spread,
    ltr: ltr ?? this.ltr,
  );
}

/// How [n] is turned: null = as its pages suggest.
bool? stripOf(Node n) => switch (n.data['mangaMode']) {
  'strip' => true,
  'pages' => false,
  _ => null,
};

/// Which way the pages of [n] go: its own way, else the one for all.
bool ltrOf(Node n, MangaLook l) => switch (n.data['mangaWay']) {
  'ltr' => true,
  'rtl' => false,
  _ => l.ltr,
};

/// The sheet of settings; [onLook] and [onTitle] act at once.
Future<void> showMangaLook(
  BuildContext context, {
  required Node node,
  required bool strip,
  required MangaLook look,
  required ValueChanged<MangaLook> onLook,
  required VoidCallback onTitle,
}) {
  // Out here: a kept setting builds the whole app anew, this sheet with it,
  // and what was moved would jump back to where it stood at the opening.
  var l = look;
  var isStrip = strip;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierColor: Colors.transparent,
    builder: (c) {
      return SafeArea(
        child: StatefulBuilder(
          builder: (c, set) {
            void put(MangaLook v) {
              set(() => l = v);
              onLook(v);
            }

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('Как листать «${node.displayTitle}»'),
                  SegmentedButton<int>(
                    key: const Key('mangaMode'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Лентой')),
                      ButtonSegment(value: 1, label: Text('Справа налево')),
                      ButtonSegment(value: 2, label: Text('Слева направо')),
                    ],
                    selected: {
                      isStrip
                          ? 0
                          : ltrOf(node, l)
                          ? 2
                          : 1,
                    },
                    onSelectionChanged: (s) {
                      set(() => isStrip = s.first == 0);
                      node.data['mangaMode'] = isStrip ? 'strip' : 'pages';
                      if (!isStrip) {
                        // Chosen once, for every title without its own way.
                        final ltr = s.first == 2;
                        if (node.data.containsKey('mangaWay')) {
                          set(() {
                            node.data['mangaWay'] = ltr ? 'ltr' : 'rtl';
                          });
                        } else {
                          put(l.copyWith(ltr: ltr));
                        }
                      }
                      onTitle();
                    },
                  ),
                  const SizedBox(height: 14),
                  if (l.changed)
                    SwitchListTile(
                      key: const Key('mangaPlain'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Показать оригинал'),
                      subtitle: const Text(
                        'страницы как в файле; настройки ниже запомнятся',
                      ),
                      value: l.plain,
                      onChanged: (v) => put(l.copyWith(plain: v)),
                    ),
                  _label('Цвет страниц'),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final n in MangaNight.values)
                        ChoiceChip(
                          key: Key('mangaNight_${n.name}'),
                          label: Text(n.label),
                          selected: l.night == n,
                          onSelected: (_) =>
                              put(l.copyWith(night: n, plain: false)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(Icons.brightness_6, color: NColors.textDim),
                      Expanded(
                        child: Slider(
                          key: const Key('mangaLight'),
                          value: l.light ?? 0.5,
                          min: 0.01,
                          onChanged: (v) => put(l.copyWith(light: v)),
                        ),
                      ),
                      TextButton(
                        onPressed: l.light == null
                            ? null
                            : () => put(l.copyWith(ownLight: true)),
                        child: const Text('Как у телефона'),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    key: const Key('mangaClock'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Страница, часы и заряд внизу'),
                    value: l.clock,
                    onChanged: (v) => put(l.copyWith(clock: v)),
                  ),
                  SwitchListTile(
                    key: const Key('mangaKeys'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Листать кнопками громкости'),
                    value: l.keys,
                    onChanged: (v) => put(l.copyWith(keys: v)),
                  ),
                  SwitchListTile(
                    key: const Key('mangaClean'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Скрывать подпись сайта внизу'),
                    subtitle: const Text(
                      'рисунок под ней остаётся; где без следа не выходит, '
                      'страница как была. Файл не меняется',
                    ),
                    value: l.clean,
                    onChanged: (v) => put(l.copyWith(clean: v, plain: false)),
                  ),
                  if (isStrip)
                    SwitchListTile(
                      key: const Key('mangaFrames'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Листать по кадрам'),
                      subtitle: const Text(
                        'касание внизу или вверху экрана ставит кадр посередине',
                      ),
                      value: l.frames,
                      onChanged: (v) => put(l.copyWith(frames: v)),
                    ),
                  if (isStrip)
                    Row(
                      children: [
                        const Expanded(child: Text('Поля по бокам')),
                        IconButton(
                          key: const Key('mangaPadLess'),
                          icon: const Icon(Icons.remove),
                          onPressed: l.pad == 0
                              ? null
                              : () => put(
                                  l.copyWith(pad: l.pad - 5, plain: false),
                                ),
                        ),
                        SizedBox(
                          width: 48,
                          child: Text('${l.pad}%', textAlign: TextAlign.center),
                        ),
                        IconButton(
                          key: const Key('mangaPadMore'),
                          icon: const Icon(Icons.add),
                          onPressed: l.pad >= 30
                              ? null
                              : () => put(
                                  l.copyWith(pad: l.pad + 5, plain: false),
                                ),
                        ),
                      ],
                    ),
                  if (!isStrip) ...[
                    SwitchListTile(
                      key: const Key('mangaSplit'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Делить широкие страницы'),
                      subtitle: const Text(
                        'разворот по половинам, когда телефон стоит',
                      ),
                      value: l.split,
                      onChanged: (v) => put(l.copyWith(split: v, plain: false)),
                    ),
                    SwitchListTile(
                      key: const Key('mangaCrop'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Обрезать пустые поля'),
                      value: l.crop,
                      onChanged: (v) => put(l.copyWith(crop: v, plain: false)),
                    ),
                    SwitchListTile(
                      key: const Key('mangaSpread'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Разворот из двух страниц'),
                      subtitle: const Text('когда телефон лежит боком'),
                      value: l.spread,
                      onChanged: (v) => put(l.copyWith(spread: v)),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      );
    },
  );
}

Widget _label(String s) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: Text(s, style: TextStyle(color: NColors.textDim, fontSize: 13)),
);
