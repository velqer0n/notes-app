import 'models.dart';

/// Marks of a battle, offered as chips; own ones can be added too.
const fightTagOptions = [
  'Всухую',
  'Групповой',
  'Добивание раненого',
  'Слив',
  'Чит',
  'Неожиданная победа',
  'Реванш',
  'Эпичный',
];

/// One stage of a fight: a power-up, who had the upper hand, when it is.
class FightPhase {
  /// «Банкай Ямамото», «Вторая форма».
  String title;

  /// «серия 26, 12:20».
  String when;

  /// Who led: 1, 2, 0 = even.
  int lead;
  String text;

  /// Photos and videos of the event shown with this stage.
  List<String> media;

  FightPhase({
    this.title = '',
    this.when = '',
    this.lead = 0,
    this.text = '',
    List<String>? media,
  }) : media = media ?? [];

  Map<String, dynamic> toJson() => {
    if (title.isNotEmpty) 'title': title,
    if (when.isNotEmpty) 'when': when,
    if (lead != 0) 'lead': lead,
    if (text.isNotEmpty) 'text': text,
    if (media.isNotEmpty) 'media': media,
  };

  factory FightPhase.fromJson(Map<String, dynamic> j) => FightPhase(
    title: (j['title'] as String?) ?? '',
    when: (j['when'] as String?) ?? '',
    lead: (j['lead'] as num?)?.toInt() ?? 0,
    text: (j['text'] as String?) ?? '',
    media: [...((j['media'] as List?) ?? const []).whereType<String>()],
  );
}

extension NodeFight on Node {
  List<String> get fightTags => [
    ...((data['fightTags'] as List?) ?? const []).whereType<String>(),
  ];

  set fightTags(List<String> v) =>
      v.isEmpty ? data.remove('fightTags') : data['fightTags'] = v;

  /// Why the marks: «Ичиго уже был ранен Гремми».
  String get fightWhy => (data['fightWhy'] as String?) ?? '';
  set fightWhy(String v) =>
      v.trim().isEmpty ? data.remove('fightWhy') : data['fightWhy'] = v.trim();

  List<FightPhase> get phases => ((data['phases'] as List?) ?? const [])
      .whereType<Map>()
      .map((e) => FightPhase.fromJson(e.cast<String, dynamic>()))
      .toList();

  set phases(List<FightPhase> v) => v.isEmpty
      ? data.remove('phases')
      : data['phases'] = [for (final p in v) p.toJson()];
}
