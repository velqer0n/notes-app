import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart' show BuildContext;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/page_fix.dart' show pictureFormat;
import '../data/pdf_pages.dart' show jpegPage;
import '../data/marks.dart';
import '../data/models.dart';
import '../data/story.dart';
import '../data/relations.dart' show wikiLinkRe;
import '../data/templates.dart';
import '../data/vault.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'export_text.dart';
import 'folder_pack_ui.dart' show askTogether, chosenName, chosenToGoOut;
import 'widgets/item_icon.dart' show templateColor;

/// Fonts with Cyrillic; tests may hand their own.
class PdfFonts {
  final pw.Font regular, bold, italic;
  const PdfFonts(this.regular, this.bold, this.italic);

  static Future<PdfFonts> load() async {
    Future<pw.Font> f(String name) async =>
        pw.Font.ttf(await rootBundle.load('assets/fonts/$name'));
    return PdfFonts(
      await f('Roboto-Regular.ttf'),
      await f('Roboto-Bold.ttf'),
      await f('Roboto-Italic.ttf'),
    );
  }
}

const _dim = PdfColor.fromInt(0xFF777777);
const _line = PdfColor.fromInt(0xFFDDDDDD);

PdfColor _pdfColor(int argb) => PdfColor.fromInt(argb | 0xFF000000);

/// Notes of [folder] for the PDF, in reading order: the folder's own notes
/// first, then each subfolder (locked ones are left out). Pairs of
/// (folder path, note).
List<(String, Node)> pdfContents(Vault v, Node folder) {
  final out = <(String, Node)>[];
  void walk(Node f, String path) {
    final kids = v.children(f.id).where((n) => !n.isTrashed).toList();
    for (final n in kids.where((n) => !n.isFolder)) {
      out.add((path, n));
    }
    for (final sub in kids.where((n) => n.isFolder)) {
      if (v.needsUnlock(sub)) continue;
      walk(
        sub,
        path.isEmpty ? sub.displayTitle : '$path / ${sub.displayTitle}',
      );
    }
  }

  walk(folder, '');
  return out;
}

/// Builds the PDF: one note, or a whole folder with a contents page.
/// Passwords, CVV and PIN never go in.
Future<File> buildPdf(
  Vault v,
  List<(String, Node)> notes,
  File target, {
  required String title,
  required PdfFonts fonts,
  bool cover = false,
}) async {
  final theme = pw.ThemeData.withFont(
    base: fonts.regular,
    bold: fonts.bold,
    italic: fonts.italic,
  );
  final doc = pw.Document(title: title, creator: 'Notty', theme: theme);
  Future<pw.ImageProvider?> image(String? id) async {
    // Left out for its age: not in the paper either.
    if (id == null || v.ages.files.contains(id)) return null;
    try {
      final b = await v.readAttachment(id);
      // Of the others (.avif, .heic) a PDF knows nothing.
      return pw.MemoryImage(
        const {'JPEG', 'PNG'}.contains(pictureFormat(b))
            ? b
            : (await jpegPage(b)).bytes,
      );
    } catch (_) {
      return null;
    }
  }

  final body = <pw.Widget>[];
  if (cover) {
    body.add(
      pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 12),
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: _line, width: 2)),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title, style: pw.TextStyle(fontSize: 30, font: fonts.bold)),
            pw.SizedBox(height: 4),
            pw.Text(
              'Записей: ${notes.length} · '
              '${DateFormat('d MMMM yyyy', 'ru').format(DateTime.now())}',
              style: const pw.TextStyle(color: _dim),
            ),
          ],
        ),
      ),
    );
    body.add(pw.SizedBox(height: 10));
    body.add(
      pw.Text(
        'Содержание',
        style: pw.TextStyle(font: fonts.bold, fontSize: 14),
      ),
    );
    body.add(pw.SizedBox(height: 4));
    String? lastPath;
    for (final (path, n) in notes) {
      if (path != lastPath && path.isNotEmpty) {
        body.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 6, bottom: 2),
            child: pw.Text(
              path,
              style: pw.TextStyle(font: fonts.bold, color: _dim),
            ),
          ),
        );
      }
      lastPath = path;
      body.add(
        pw.Bullet(
          text:
              n.displayTitle +
              (n.template == null ? '' : ' — ${n.template!.name}'),
          style: const pw.TextStyle(fontSize: 10),
        ),
      );
    }
    body.add(pw.NewPage());
  }

  String? lastPath;
  for (final (i, (path, n)) in notes.indexed) {
    if (cover && path != lastPath && path.isNotEmpty) {
      body.add(
        pw.Header(
          level: 0,
          text: path,
          textStyle: pw.TextStyle(font: fonts.bold, fontSize: 18, color: _dim),
        ),
      );
    }
    lastPath = path;
    body.addAll(await _note(v, n, fonts, image));
    if (i < notes.length - 1) {
      body.add(pw.SizedBox(height: 18));
      body.add(pw.Divider(color: _line));
      body.add(pw.SizedBox(height: 6));
    }
  }

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(40, 36, 40, 36),
      footer: (c) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(title, style: const pw.TextStyle(fontSize: 8, color: _dim)),
          pw.Text(
            '${c.pageNumber} / ${c.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _dim),
          ),
        ],
      ),
      build: (_) => body,
    ),
  );
  await target.writeAsBytes(await doc.save());
  return target;
}

Future<List<pw.Widget>> _note(
  Vault v,
  Node n,
  PdfFonts fonts,
  Future<pw.ImageProvider?> Function(String?) image,
) async {
  final t = n.template;
  final accent = t == null
      ? const PdfColor.fromInt(0xFFF6D23E)
      : _pdfColor(templateColor(n).toARGB32());
  final out = <pw.Widget>[];
  final sub = [
    if (t != null) t.name,
    if (n.str('kind').isNotEmpty && n.str('kind') != t?.name) n.str('kind'),
    if (n.rating > 0 &&
        !(t?.fields.any((f) => f.kind == FieldKind.rating) ?? false))
      'оценка ${n.shownRating}/10',
  ].join(' · ');
  final header = pw.Container(
    padding: const pw.EdgeInsets.only(left: 10),
    decoration: pw.BoxDecoration(
      border: pw.Border(left: pw.BorderSide(color: accent, width: 4)),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          n.displayTitle,
          style: pw.TextStyle(font: fonts.bold, fontSize: 20),
        ),
        if (sub.isNotEmpty)
          pw.Text(sub, style: const pw.TextStyle(color: _dim, fontSize: 10)),
      ],
    ),
  );

  if (isStory(n)) n = storyForExport(n);
  // Everything but the sections, as the text export has it (secrets off).
  final core = n.clone()..sections = [];
  // Styled words are set below, with their look.
  if (n.marked) core.text = '';
  final lines = _glyphs(exportText(core, vault: v, secrets: false)).split('\n');
  if (lines.isNotEmpty && lines.first.trim() == n.title.trim()) {
    lines.removeAt(0);
  }
  final rows = <pw.TableRow>[];
  final rest = <pw.Widget>[];
  final field = RegExp(r'^([^:\n]{1,40}):\s+(.+)$');
  for (final raw in lines) {
    final l = raw.trimRight();
    if (l.isEmpty) {
      if (rest.isNotEmpty) rest.add(pw.SizedBox(height: 4));
      continue;
    }
    final m = field.firstMatch(l);
    if (m != null && !l.startsWith('•') && rest.isEmpty) {
      rows.add(
        pw.TableRow(
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.only(right: 10, bottom: 3),
              child: pw.Text(
                m.group(1)!,
                style: const pw.TextStyle(color: _dim),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Text(m.group(2)!),
            ),
          ],
        ),
      );
    } else if (l.startsWith('• ')) {
      rest.add(pw.Bullet(text: l.substring(2)));
    } else if (l.endsWith(':') && l.length < 50) {
      rest.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4, bottom: 2),
          child: pw.Text(l, style: pw.TextStyle(font: fonts.bold)),
        ),
      );
    } else if (m != null) {
      rest.add(
        pw.RichText(
          text: pw.TextSpan(
            children: [
              pw.TextSpan(
                text: '${m.group(1)}: ',
                style: const pw.TextStyle(color: _dim),
              ),
              pw.TextSpan(text: m.group(2)),
            ],
          ),
        ),
      );
    } else {
      rest.add(
        pw.Paragraph(text: l, margin: const pw.EdgeInsets.only(bottom: 2)),
      );
    }
  }
  final photo = await image(n.gallery.firstOrNull);
  final table = rows.isEmpty
      ? null
      : pw.Table(
          columnWidths: const {
            0: pw.IntrinsicColumnWidth(),
            1: pw.FlexColumnWidth(),
          },
          children: rows,
        );
  // The title stays on the page with what follows it.
  void first(pw.Widget w) => out.add(
    pw.Inseparable(
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [header, pw.SizedBox(height: 10), w],
      ),
    ),
  );
  if (photo != null) {
    first(
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.ClipRRect(
            horizontalRadius: 6,
            verticalRadius: 6,
            child: pw.Image(photo, width: 140, fit: pw.BoxFit.contain),
          ),
          pw.SizedBox(width: 14),
          pw.Expanded(child: table ?? pw.SizedBox()),
        ],
      ),
    );
  } else if (table != null) {
    first(table);
  } else {
    out.add(header);
  }
  if (rest.isNotEmpty) {
    out.add(pw.SizedBox(height: 8));
    out.addAll(rest);
  }

  List<pw.Widget> say(String t) => n.marked
      ? _styled(t.trim(), fonts)
      : [pw.Paragraph(text: _plain(t.trim()))];
  if (n.marked && n.text.trim().isNotEmpty) {
    out.add(pw.SizedBox(height: 8));
    out.addAll(_styled(n.text.trim(), fonts));
  }
  for (final s in n.sections) {
    final blocks = s.blocks;
    if (s.isEmpty) continue;
    out.add(pw.SizedBox(height: 10));
    // A story of one unnamed part is just the text.
    if (s.title.isNotEmpty || !isStory(n) && !s.isFlow) {
      out.add(
        pw.Text(
          s.title.isEmpty ? 'Раздел' : s.title,
          style: pw.TextStyle(font: fonts.bold, fontSize: 13, color: accent),
        ),
      );
    }
    out.add(pw.SizedBox(height: 4));
    for (final b in blocks) {
      switch (b.kind) {
        case BlockKind.text:
          if (b.text.trim().isNotEmpty) {
            out.addAll(say(b.text));
          }
        case BlockKind.toggle:
          if (b.ref.trim().isNotEmpty) {
            out.add(
              pw.Text(b.ref.trim(), style: pw.TextStyle(font: fonts.bold)),
            );
          }
          if (b.text.trim().isNotEmpty) {
            out.add(
              pw.Padding(
                padding: const pw.EdgeInsets.only(left: 12),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: say(b.text),
                ),
              ),
            );
          }
        case BlockKind.checks:
          for (final (on, t) in checkLines(b.text)) {
            if (t.trim().isEmpty) continue;
            out.add(
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 2),
                child: pw.Text(_plain('${on ? '☑' : '☐'} ${t.trim()}')),
              ),
            );
          }
          out.add(pw.SizedBox(height: 4));
        case BlockKind.table:
          if (b.isBlank) continue;
          final cells = tableRows(b.text);
          out.add(
            pw.Table(
              border: pw.TableBorder.all(color: _line, width: .7),
              children: [
                for (final (i, r) in cells.indexed)
                  pw.TableRow(
                    children: [
                      for (final c in r)
                        pw.Padding(
                          padding: const pw.EdgeInsets.all(4),
                          child: pw.Text(
                            _plain(c),
                            style: i == 0 && b.ref != Block.plainTop
                                ? pw.TextStyle(font: fonts.bold)
                                : null,
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          );
          out.add(pw.SizedBox(height: 6));
        case BlockKind.quote:
          if (b.text.trim().isEmpty) continue;
          out.add(
            pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 6),
              padding: const pw.EdgeInsets.only(left: 10),
              decoration: pw.BoxDecoration(
                border: pw.Border(left: pw.BorderSide(color: accent, width: 3)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  ...say(b.text),
                  if (b.ref.trim().isNotEmpty)
                    pw.Text(
                      '— ${b.ref.trim()}',
                      style: const pw.TextStyle(color: _dim),
                    ),
                ],
              ),
            ),
          );
        case BlockKind.line:
          out.add(pw.Divider(color: _line));
        case BlockKind.media:
          final a = n.attachments.where((a) => a.id == b.ref).firstOrNull;
          if (a == null) continue;
          out.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 4),
              child: pw.Text(
                _glyphs(
                  '[${a.kind == AttachmentKind.video ? 'видео' : 'файл'}: '
                  '${a.name}] ${b.text}',
                ).trim(),
                style: const pw.TextStyle(color: _dim),
              ),
            ),
          );
        case BlockKind.image:
          final img = await image(b.ref);
          if (img == null) continue;
          final align = switch (b.align) {
            'left' => pw.Alignment.centerLeft,
            'right' => pw.Alignment.centerRight,
            _ => pw.Alignment.center,
          };
          out.add(
            pw.Align(
              alignment: align,
              child: pw.Column(
                children: [
                  pw.Image(img, width: 515 * b.width, fit: pw.BoxFit.contain),
                  if (b.text.trim().isNotEmpty)
                    pw.Text(
                      b.text.trim(),
                      style: pw.TextStyle(
                        font: fonts.italic,
                        fontSize: 9,
                        color: _dim,
                      ),
                    ),
                ],
              ),
            ),
          );
          out.add(pw.SizedBox(height: 6));
      }
    }
  }
  return out;
}

/// Signs the embedded font lacks, in words.
String _glyphs(String s) => s
    .replaceAll('☑ ', '[x] ')
    .replaceAll('☐ ', '[  ] ')
    .replaceAll('₸', 'тг')
    .replaceAll('★', '*');

const _highs = [
  PdfColor.fromInt(0xFFFFF59D),
  PdfColor.fromInt(0xFFC5E1A5),
  PdfColor.fromInt(0xFFB3E5FC),
  PdfColor.fromInt(0xFFFFCDD2),
];

/// Text with bold, italics, highlights and headings, a paragraph a line.
List<pw.Widget> _styled(String text, PdfFonts fonts) => [
  for (final line in text.split('\n'))
    if (line.trim().isEmpty)
      pw.SizedBox(height: 6)
    else
      pw.Padding(
        padding: pw.EdgeInsets.only(top: headOf(line) > 0 ? 6 : 0, bottom: 3),
        child: pw.RichText(
          text: pw.TextSpan(
            children: [
              for (final p in piecesOf(line))
                if (!p.sign)
                  pw.TextSpan(
                    text: _plain(line.substring(p.start, p.end)),
                    style: pw.TextStyle(
                      font: p.bold || p.head > 0
                          ? fonts.bold
                          : p.italic
                          ? fonts.italic
                          : fonts.regular,
                      fontSize: switch (p.head) {
                        1 => 17,
                        2 => 14,
                        _ => null,
                      },
                      background: p.high == null
                          ? null
                          : pw.BoxDecoration(color: _highs[p.high!]),
                    ),
                  ),
            ],
          ),
        ),
      ),
];

String _plain(String s) =>
    _glyphs(s.replaceAllMapped(wikiLinkRe, (m) => m.group(1)!));

/// "PDF" of several notes and folders: one file or one for each. Returns
/// whether it was done.
Future<bool> sharePdfOfSeveral(
  BuildContext context,
  Iterable<String> ids, {
  Node? from,
}) async {
  final vault = context.vault;
  final services = context.services;
  final tops = await chosenToGoOut(context, ids);
  if (tops == null || !context.mounted) return false;
  if (tops.length == 1) {
    await sharePdf(context, tops.single);
    return true;
  }
  final together = await askTogether(context, tops.length, 'Сохранить в PDF');
  if (together == null || !context.mounted) return false;
  Toasts.instance.show('Делаю PDF…');
  try {
    final dir = await services.tempDir();
    final fonts = await PdfFonts.load();
    List<(String, Node)> of(Node n) => !n.isFolder
        ? [('', n)]
        : [
            for (final (path, x) in pdfContents(vault, n))
              (path.isEmpty ? n.displayTitle : '${n.displayTitle} / $path', x),
          ];
    if (together) {
      final title = chosenName(from, tops.length);
      // Notes on their own first: a heading of a folder goes on till the
      // next one.
      final notes = [
        for (final n in tops)
          if (!n.isFolder) ('', n),
        for (final n in tops)
          if (n.isFolder) ...of(n),
      ];
      if (notes.isEmpty) {
        Toasts.instance.show('В папках нет записей');
        return false;
      }
      await services.shareFile(
        await buildPdf(
          vault,
          notes,
          File('${dir.path}/${_fileName(title)}'),
          title: title,
          fonts: fonts,
          cover: true,
        ),
        text: title,
      );
      return true;
    }
    final names = <String>{};
    final out = <File>[];
    for (final n in tops) {
      final notes = n.isFolder ? pdfContents(vault, n) : [('', n)];
      if (notes.isEmpty) continue;
      var name = _fileName(n.displayTitle);
      for (var i = 2; !names.add(name.toLowerCase()); i++) {
        name = _fileName('${n.displayTitle} $i');
      }
      out.add(
        await buildPdf(
          vault,
          notes,
          File('${dir.path}/$name'),
          title: n.displayTitle,
          fonts: fonts,
          cover: n.isFolder,
        ),
      );
    }
    if (out.isEmpty) {
      Toasts.instance.show('В папках нет записей');
      return false;
    }
    await services.shareFiles(out);
    return true;
  } catch (e) {
    Toasts.instance.show('Не удалось сделать PDF: $e');
    return false;
  }
}

String _fileName(String title) {
  final clean = title
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), '_');
  return '${clean.isEmpty ? 'notty' : clean}.pdf';
}

/// "PDF": makes the file and opens the share sheet (save, send, print).
Future<void> sharePdf(BuildContext context, Node node) async {
  final vault = context.vault;
  final services = context.services;
  try {
    if (node.isFolder && !await ensureFolderOpen(context, vault, node)) return;
    final dir = await services.tempDir();
    final fonts = await PdfFonts.load();
    final isFolder = node.isFolder;
    final notes = isFolder ? pdfContents(vault, node) : [('', node)];
    if (notes.isEmpty) {
      if (context.mounted) showSnack(context, 'В папке нет записей');
      return;
    }
    final f = await buildPdf(
      vault,
      notes,
      File('${dir.path}/${_fileName(node.displayTitle)}'),
      title: node.displayTitle,
      fonts: fonts,
      cover: isFolder,
    );
    await services.shareFile(f, text: node.displayTitle);
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не удалось сделать PDF: $e');
  }
}
