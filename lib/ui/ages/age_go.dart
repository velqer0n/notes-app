import 'package:flutter/widgets.dart';

import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import 'age_mark.dart';
import 'prove.dart';

/// Before notes leave the notebook as a file: the owner is asked for if so
/// chosen, and what is not seen now is told of.
Future<bool> agesGoOut(BuildContext context, List<String> ids) async {
  if (!await proveIf(context, AskAt.export, 'Выгрузить в файл')) return false;
  if (!context.mounted) return false;
  if (!context.vault.agesHideIn(ids)) return true;
  return confirm(
    context,
    'Выгрузить целиком?',
    message: '$agesInside тоже попадёт в файл.',
    ok: 'ДАЛЬШЕ',
  );
}
