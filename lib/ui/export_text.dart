import '../data/marks.dart';
import '../data/lifestyle.dart';
import '../data/recipe.dart';

import 'package:intl/intl.dart';

import '../core/card_utils.dart';
import '../data/models.dart';
import '../data/profile.dart';
import '../data/title_parts.dart';
import '../data/relations.dart';
import '../data/story.dart';
import '../data/templates.dart';
import '../data/vault.dart';
import 'screens/bodies/account_body.dart' show accountFields;

/// The whole note as plain text: every field, section and relation, in the
/// order they appear on screen. Used by "Скрыть лишнее", copy and share.
/// [secrets] = include passwords, CVV, PIN (only when asked explicitly).
String exportText(Node n, {Vault? vault, bool secrets = true}) {
  if (isStory(n)) n = storyForExport(n);
  final b = StringBuffer();
  void line([String s = '']) => b.writeln(s);
  void field(String label, Object? v) {
    final s = v is List ? v.join(', ') : '${v ?? ''}';
    if (s.trim().isNotEmpty) line('$label: ${s.trim()}');
  }

  String titleOf(String? id) => vault?.get(id)?.displayTitle ?? '';

  if (n.title.trim().isNotEmpty) {
    line(n.title.trim());
    line();
  }
  switch (n.type) {
    case NodeType.note:
      final t = n.template;
      if (t?.id == 'card') {
        field('Банк', n.str('bank'));
        if (n.str('number').isNotEmpty) {
          field(
            'Номер',
            secrets
                ? formatCardNumber(n.str('number'))
                : maskCardNumber(n.str('number')),
          );
        }
        field('Срок', n.str('expiry'));
        field('Имя на карте', n.str('holder'));
        if (secrets) {
          field('CVV', n.str('cvv'));
          field('PIN', n.str('pin'));
        }
        field('Телефон', n.str('phone'));
      } else if (t != null) {
        for (final f in t.fields) {
          if (!f.appliesTo(n.str('kind'))) continue;
          final v = n.data[f.key];
          switch (f.kind) {
            case FieldKind.rating:
              if (n.rating > 0) field(f.label, '${n.rating}/10');
            case FieldKind.link:
              field(f.label, titleOf(v as String?));
            case FieldKind.progress:
              final u = progressUnits(n.str('kind'));
              final parts = partsOf(n);
              if (parts.done > 0 || parts.total > 0) {
                field(
                  n.hasParts ? 'Части' : u.parts,
                  '${parts.done} из ${parts.total}',
                );
              }
              final p = progressOf(n);
              if (p.done > 0) {
                field(
                  f.label,
                  p.total > 0 ? '${p.done} из ${p.total}' : p.done,
                );
              }
            case FieldKind.checklist:
              if (v is List && v.isNotEmpty) {
                line('${f.label}:');
                for (final e in v.whereType<Map>()) {
                  line('• ${e['text']}');
                }
              }
            case FieldKind.ingredients:
              final items = ingredientsOf(n);
              if (items.isNotEmpty) {
                final serv = n.str('servings');
                line(
                  serv.isEmpty ? '${f.label}:' : '${f.label} (на $serv порц.):',
                );
                for (final i in items) {
                  line('• ${i.describe()}');
                }
              }
            case FieldKind.cookSteps:
              final steps = stepsOf(n, f.key);
              if (steps.isNotEmpty) {
                line('${f.label}:');
                for (final (i, s) in steps.indexed) {
                  line(
                    '${i + 1}. ${s.text.trim()}${s.hasParams ? ' [${s.params}]' : ''}',
                  );
                }
              }
            case FieldKind.steps:
              if (v is List && v.isNotEmpty) {
                line('${f.label}:');
                for (final (i, s) in v.whereType<String>().indexed) {
                  line('${i + 1}. $s');
                }
              }
            case FieldKind.ranking:
              final entries = rankEntries(n, f.key);
              if (entries.isNotEmpty) {
                line('${f.label}:');
                for (final (i, e) in entries.indexed) {
                  final name = titleOf(e.targetId).isNotEmpty
                      ? titleOf(e.targetId)
                      : e.text;
                  line(
                    '${i + 1}. $name${e.comment.isEmpty ? '' : ' — ${e.comment}'}',
                  );
                }
              }
            case FieldKind.tiers:
              for (final row in tierRows(n)) {
                final names = row.items.map(
                  (e) => titleOf(e.targetId).isNotEmpty
                      ? titleOf(e.targetId)
                      : e.text,
                );
                line('${row.name}: ${names.join(', ')}');
              }
              final pool = tierPool(n);
              if (pool.isNotEmpty) {
                line(
                  'Не распределены: ${pool.map((e) => titleOf(e.targetId).isNotEmpty ? titleOf(e.targetId) : e.text).join(', ')}',
                );
              }
            case FieldKind.date:
              if (parseDay(v) case final d?) field(f.label, showDay(d));
            case FieldKind.times:
              final times = timesOf(n, f.key);
              if (times.isNotEmpty) field(f.label, times.join(', '));
            case FieldKind.exercises:
              final ex = exercisesOf(n, f.key);
              if (ex.isNotEmpty) {
                line('${f.label}:');
                for (final e in ex) {
                  line(
                    '• ${e.name.trim()}${e.summary.isEmpty ? '' : ' — ${e.summary}'}',
                  );
                }
              }
            case FieldKind.log:
              final items = logOf(n, f.key);
              if (items.isNotEmpty) {
                line('${f.label}:');
                for (final e in items) {
                  line(
                    [
                      if (parseDay(e.day) case final d?) showDay(d),
                      e.text,
                      if (e.mileage > 0) '${groupDigits(e.mileage)} км',
                      if (e.cost > 0) '${groupDigits(e.cost)} ₸',
                    ].join(' — '),
                  );
                }
              }
            default:
              if (f.secret && !secrets) {
                if (v is String && v.isNotEmpty) field(f.label, '••••••');
              } else {
                field(f.label, v);
              }
          }
        }
        for (final e in n.profile) {
          field(e.key, e.value);
        }
        if (n.hasParts) {
          line('Части:');
          for (final r in n.partRanges) {
            final p = partProgress(n, r);
            final sc = partScore(n, r);
            line(
              [
                '• ${partLabel(n, r.part)}',
                if (r.part.year.isNotEmpty) r.part.year,
                if (p.total > 0) '${p.done}/${p.total}',
                if (sc > 0)
                  'оценка ${sc.toStringAsFixed(sc == sc.roundToDouble() ? 0 : 1).replaceAll('.', ',')}',
              ].join(' · '),
            );
          }
        }
      } else if (n.rating > 0) {
        field('Оценка', '${n.rating}/10');
      }
      if (n.text.trim().isNotEmpty) {
        if (t != null) line();
        line(n.readText.trim());
      }
    case NodeType.checklist:
      for (final i in n.items) {
        line('${i.done ? '☑' : '☐'} ${i.text}');
      }
    case NodeType.account:
      for (final (k, label) in accountFields) {
        if (k == 'password' && !secrets) continue;
        field(label, n.str(k));
      }
      for (final f in n.extraFields) {
        if (f.secret && !secrets) continue;
        field(f.label, f.value);
      }
      if (n.str('notes').isNotEmpty) {
        line();
        line(n.str('notes'));
      }
      for (final a in n.subAccounts) {
        line();
        line(a.name.isEmpty ? 'Ещё аккаунт' : a.name);
        if (a.label.isNotEmpty) field('Логин', a.login);
        field('Почта', a.email);
        if (secrets) field('Пароль', a.password);
        if (a.note.isNotEmpty) line(a.note);
      }
    case NodeType.person:
      field('Кто', n.str('relation'));
      field('День рождения', n.str('birthday'));
      field('Телефон', n.str('phone'));
      if (n.str('about').isNotEmpty) {
        line();
        line(n.str('about'));
      }
      final entries = n.entries;
      if (entries.isNotEmpty) {
        line();
        for (final e in entries) {
          line('${DateFormat('dd.MM.yyyy').format(e.date)} — ${e.text}');
        }
      }
    case NodeType.folder:
      break;
  }
  if (vault != null) {
    final rels = vault.relationsOf(n);
    if (rels.isNotEmpty) {
      line();
      final groups = <String, List<String>>{};
      for (final r in rels) {
        groups
            .putIfAbsent(r.header, () => [])
            .add(r.other.displayTitle + (r.note.isEmpty ? '' : ' (${r.note})'));
      }
      for (final e in groups.entries) {
        line('${e.key}: ${e.value.join(', ')}');
      }
    }
  }
  for (final s in n.sections) {
    final words = n.wordsOf(s).trim();
    if (words.isEmpty) continue;
    line();
    if (s.title.trim().isNotEmpty) line(s.title.toUpperCase());
    line(words);
  }
  final r = n.reminder;
  if (r != null) {
    line();
    line(
      'Напоминание: ${DateFormat('d MMMM yyyy, HH:mm', 'ru').format(r.at)}'
      '${r.repeat == Repeat.none ? '' : ' (${repeatLabels[r.repeat]!.toLowerCase()})'}',
    );
  }
  if (n.tags.isNotEmpty) {
    line();
    line(n.tags.map((t) => '#$t').join(' '));
  }
  // `[[Name]]` reads as plain "Name" outside the app.
  return b
      .toString()
      .replaceAllMapped(wikiLinkRe, (m) => m.group(1)!)
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
