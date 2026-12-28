/// What a new record gets from the folder it is made in, and what the «+»
/// of the folder makes at once. Records already there are never touched.
library;

import 'models.dart';
import 'smart.dart';
import 'templates.dart';
import 'vault.dart';

class FolderRules {
  /// Key of the «+» menu's option made at once; '' = the menu, even if a
  /// folder above says otherwise; null = as the folder above.
  final String? plus;
  final List<String> tags;

  /// Id of the title new characters, events, techniques… are from.
  final String? title;

  /// «Группа / франшиза» of new titles.
  final String group;
  const FolderRules({
    this.plus,
    this.tags = const [],
    this.title,
    this.group = '',
  });

  bool get isEmpty =>
      plus == null && tags.isEmpty && title == null && group.isEmpty;

  FolderRules copyWith({
    String? Function()? plus,
    List<String>? tags,
    String? Function()? title,
    String? group,
  }) => FolderRules(
    plus: plus == null ? this.plus : plus(),
    tags: tags ?? this.tags,
    title: title == null ? this.title : title(),
    group: group ?? this.group,
  );

  Map<String, dynamic> toJson() => {
    'plus': ?plus,
    if (tags.isNotEmpty) 'tags': tags,
    'title': ?title,
    if (group.isNotEmpty) 'group': group,
  };

  /// The folder's own, without those of the folders above.
  factory FolderRules.of(Node? folder) {
    final j = folder?.data['fresh'];
    if (j is! Map) return const FolderRules();
    return FolderRules(
      plus: j['plus'] as String?,
      tags: [...(j['tags'] as List? ?? const []).whereType<String>()],
      title: j['title'] as String?,
      group: j['group'] as String? ?? '',
    );
  }

  void writeTo(Node folder) =>
      isEmpty ? folder.data.remove('fresh') : folder.data['fresh'] = toJson();
}

/// What holds in folder [id]: tags of all the folders above add up, for the
/// rest the nearest folder decides.
FolderRules rulesIn(Vault v, String? id) {
  String? plus, title;
  var group = '';
  final tags = <String>{};
  for (final f in v.path(id)) {
    final r = FolderRules.of(f);
    plus = r.plus ?? plus;
    if (v.get(r.title) case final t? when !v.isHidden(t)) title = t.id;
    if (r.group.isNotEmpty) group = r.group;
    tags.addAll(r.tags);
  }
  return FolderRules(plus: plus, tags: [...tags], title: title, group: group);
}

/// Gives the just made [n] what its folder says. Only what suits its kind,
/// and never over what is there.
void applyRules(Vault v, Node n) {
  if (n.isFolder || n.isSmart || n.parentId == null) return;
  final r = rulesIn(v, n.parentId);
  if (r.isEmpty) return;
  for (final t in r.tags) {
    if (!n.tags.contains(t)) n.tags.add(t);
  }
  final fields = {
    for (final f
        in templateById(n.data['template'] as String?)?.fields ??
            const <TemplateField>[])
      f.key,
  };
  if (r.title != null && fields.contains('sourceId')) {
    n.data['sourceId'] ??= r.title;
  }
  if (r.group.isNotEmpty &&
      fields.contains('franchise') &&
      n.str('franchise').isEmpty) {
    n.data['franchise'] = r.group;
  }
}
