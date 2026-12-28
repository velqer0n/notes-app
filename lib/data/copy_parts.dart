import 'manga.dart' show chaptersOf;
import 'models.dart';
import 'vault_store.dart' show blobsOf;

/// What of a note's files may stay out of a copy. The notes themselves,
/// with the texts of stories, are in every copy: putting it back replaces
/// all there is, so a note left out would be a note lost.
enum CopyPart {
  photos('Фото', 'фото'),
  videos('Видео', 'видео'),
  sounds('Звук', 'звука'),
  files('Файлы и книги', 'файлов'),
  chapters('Главы манги и комиксы', 'глав манги');

  const CopyPart(this.label, this.without);
  final String label;

  /// After «без».
  final String without;

  static Set<CopyPart> fromJson(Object? j) => {
    for (final p in values)
      if (j is List && j.contains(p.name)) p,
  };
}

List<String> copyPartsJson(Set<CopyPart> s) => [
  for (final p in CopyPart.values)
    if (s.contains(p)) p.name,
];

/// The part each file of [nodes] and of the media trash belongs to.
Map<String, CopyPart> copyPartsOf(
  Iterable<Node> nodes, [
  Map<String, dynamic> media = const {},
]) => {
  for (final MapEntry(key: id, value: a) in blobsOf(nodes, media).entries)
    id: switch (a.kind) {
      AttachmentKind.image => CopyPart.photos,
      AttachmentKind.video => CopyPart.videos,
      AttachmentKind.audio => CopyPart.sounds,
      _ => CopyPart.files,
    },
  for (final n in nodes)
    for (final c in chaptersOf(n))
      if (c.att.isNotEmpty) c.att: CopyPart.chapters,
};

/// «Всё», «Только записи», «Всё, кроме видео и глав манги».
String copyWords(Set<CopyPart> skip) {
  if (skip.isEmpty) return 'Всё';
  if (skip.length == CopyPart.values.length) {
    return 'Только записи, без вложений';
  }
  final l = [
    for (final p in CopyPart.values)
      if (skip.contains(p)) p.without,
  ];
  final last = l.removeLast();
  return 'Всё, кроме ${l.isEmpty ? last : '${l.join(', ')} и $last'}';
}
