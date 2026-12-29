import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../theme.dart';

/// Under it pictures are shown whatever their age: «Не уверен», where they
/// are sorted out.
class ShowAnyAge extends InheritedWidget {
  const ShowAnyAge({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShowAnyAge>() != null;

  @override
  bool updateShouldNotify(ShowAnyAge old) => false;
}

/// Whether the file [id] is not to be shown here.
bool ageOut(BuildContext context, String id) =>
    context.vault.ages.files.contains(id) && !ShowAnyAge.of(context);

/// [list] without what is left out for its age.
List<Attachment> agesIn(Vault v, List<Attachment> list) {
  final off = v.ages.files;
  if (off.isEmpty) return list;
  return [
    for (final a in list)
      if (!off.contains(a.id)) a,
  ];
}

/// What stands in place of such a picture: a plain field, the same one a
/// note without a picture could have. It does not say that something is kept
/// back.
class AgeCover extends StatelessWidget {
  const AgeCover({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: NColors.panel,
    child: Center(
      child: Icon(Icons.image_outlined, color: NColors.textDim, size: 22),
    ),
  );
}
