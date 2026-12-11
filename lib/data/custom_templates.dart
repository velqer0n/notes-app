import 'models.dart';
import 'templates.dart';

/// Field kinds an own template may use, with their names.
const customFieldKinds = <FieldKind, String>{
  FieldKind.text: 'Строка',
  FieldKind.longText: 'Текст',
  FieldKind.number: 'Число',
  FieldKind.rating: 'Оценка',
  FieldKind.choice: 'Один из вариантов',
  FieldKind.tags: 'Метки',
  FieldKind.checklist: 'Список с галочками',
  FieldKind.date: 'Дата',
  FieldKind.link: 'Ссылка на заметку',
};

const customPrefix = 'u_';

extension CustomTemplate on NoteTemplate {
  bool get isCustom => id.startsWith(customPrefix);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'emblem': ?emblem,
    'color': ?color,
    'fields': [
      for (final f in fields)
        {
          'key': f.key,
          'label': f.label,
          'kind': f.kind.name,
          if (f.options.isNotEmpty) 'options': f.options,
        },
    ],
    if (defaultSections.isNotEmpty) 'sections': defaultSections,
  };
}

NoteTemplate? customTemplateFromJson(Object? j) {
  if (j is! Map) return null;
  final id = j['id'];
  final name = j['name'];
  if (id is! String || !id.startsWith(customPrefix) || name is! String) {
    return null;
  }
  return NoteTemplate(
    id: id,
    name: name,
    titleHint: name,
    contentHint: 'Заметки',
    emblem: j['emblem'] as String?,
    color: (j['color'] as num?)?.toInt(),
    defaultSections: ((j['sections'] as List?) ?? const [])
        .whereType<String>()
        .toList(),
    fields: [
      for (final f in ((j['fields'] as List?) ?? const []).whereType<Map>())
        if (f['key'] is String && f['label'] is String)
          TemplateField(
            f['key'] as String,
            f['label'] as String,
            FieldKind.values.firstWhere(
              (k) => k.name == f['kind'] && customFieldKinds.containsKey(k),
              orElse: () => FieldKind.text,
            ),
            options: ((f['options'] as List?) ?? const [])
                .whereType<String>()
                .toList(),
            linkTemplate: '',
          ),
    ],
  );
}

/// A key not used by [fields] yet ("f1", "f2"…); kept when a field is
/// renamed so the notes keep their values.
String nextFieldKey(Iterable<TemplateField> fields) {
  final used = {for (final f in fields) f.key};
  var i = 1;
  while (used.contains('f$i')) {
    i++;
  }
  return 'f$i';
}

String newTemplateId() => '$customPrefix${newId()}';

/// How many notes use template [id].
int templateUsage(Iterable<Node> nodes, String id) =>
    nodes.where((n) => !n.isTrashed && n.data['template'] == id).length;
