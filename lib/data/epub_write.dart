/// Parts of a story as an .epub: opens in any reader, pictures and all.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';
import 'page_fix.dart' show pictureFormat;
import 'page_zip.dart';
import 'pdf_pages.dart' show jpegPage;

String _x(String s) =>
    const HtmlEscape(HtmlEscapeMode.attribute)
        .convert(s.replaceAll(RegExp('[\x00-\x08\x0B\x0C\x0E-\x1F]'), ''))
        .replaceAll('>', '&gt;');

/// [parts]: as they go to a file (see storyForExport). [picture] gives the
/// bytes of one, null when it is gone.
Future<void> writeEpub(
  File out, {
  required String title,
  required String id,
  required List<Section> parts,
  required Future<Uint8List?> Function(String ref) picture,
  void Function(int done)? onPart,
}) async {
  final z = await ZipOut.create(out);
  Future<void> put(String name, String text) =>
      z.addBytes(name, utf8.encode(text));
  var whole = false;
  try {
    // First and not packed: by it a reader knows the file.
    await put('mimetype', 'application/epub+zip');
    await put(
      'META-INF/container.xml',
      '<?xml version="1.0"?><container version="1.0" '
          'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
          '<rootfiles><rootfile full-path="OEBPS/book.opf" '
          'media-type="application/oebps-package+xml"/></rootfiles>'
          '</container>',
    );
    final pictures = <String, String?>{};
    final items = StringBuffer();
    for (final (i, s) in parts.indexed) {
      final b = StringBuffer();
      for (final x in s.blocks) {
        if (x.kind == BlockKind.image) {
          if (!pictures.containsKey(x.ref)) {
            var bytes = await picture(x.ref);
            // Readers of books open only the common kinds.
            if (bytes != null &&
                const {
                  'AVIF', 'HEIC', 'TIFF', 'BMP', //
                }.contains(pictureFormat(bytes))) {
              try {
                bytes = (await jpegPage(bytes)).bytes;
              } catch (_) {
                bytes = null;
              }
            }
            final kind = bytes == null
                ? ''
                : pictureFormat(bytes).toLowerCase();
            String? name;
            if (kind.isNotEmpty) {
              name = 'p${pictures.length}.${kind == 'jpeg' ? 'jpg' : kind}';
              await z.addBytes('OEBPS/$name', bytes!);
              items.write(
                '<item id="${name.split('.').first}" href="$name" '
                'media-type="image/$kind"/>',
              );
            }
            pictures[x.ref] = name;
          }
          if (pictures[x.ref] case final name?) {
            b.write('<div><img src="$name" alt=""/></div>');
          }
          continue;
        }
        for (final l in x.text.split('\n')) {
          if (l.trim().isNotEmpty) b.write('<p>${_x(l.trim())}</p>');
        }
      }
      final head = [
        for (final (k, t) in s.title.split('\n').indexed)
          if (t.trim().isNotEmpty)
            k == 0 ? '<h2>${_x(t)}</h2>' : '<h3>${_x(t)}</h3>',
      ].join();
      await put(
        'OEBPS/c$i.xhtml',
        '<?xml version="1.0" encoding="utf-8"?><!DOCTYPE html>'
            '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
            '<title>${_x(s.title.split('\n').last)}</title>'
            '<style>img{max-width:100%}p{margin:0 0 .6em}</style></head>'
            '<body>$head$b</body></html>',
      );
      onPart?.call(i + 1);
    }
    String name(int i) {
      final t = parts[i].title.split('\n').last.trim();
      return _x(t.isEmpty ? title : t);
    }

    final all = [for (var i = 0; i < parts.length; i++) i];
    await put(
      'OEBPS/nav.xhtml',
      '<?xml version="1.0" encoding="utf-8"?><!DOCTYPE html>'
          '<html xmlns="http://www.w3.org/1999/xhtml" '
          'xmlns:epub="http://www.idpf.org/2007/ops"><head>'
          '<title>Оглавление</title></head><body><nav epub:type="toc"><ol>'
          '${[for (final i in all) '<li><a href="c$i.xhtml">${name(i)}</a></li>'].join()}'
          '</ol></nav></body></html>',
    );
    // Older readers know only this one.
    await put(
      'OEBPS/toc.ncx',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" '
          'version="2005-1"><head><meta name="dtb:uid" content="${_x(id)}"/>'
          '</head><docTitle><text>${_x(title)}</text></docTitle><navMap>'
          '${[for (final i in all) '<navPoint id="n$i" playOrder="${i + 1}"><navLabel><text>${name(i)}</text></navLabel><content src="c$i.xhtml"/></navPoint>'].join()}'
          '</navMap></ncx>',
    );
    final now = DateTime.now().toUtc().toIso8601String().split('.').first;
    await put(
      'OEBPS/book.opf',
      '<?xml version="1.0" encoding="utf-8"?>'
          '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" '
          'unique-identifier="id"><metadata '
          'xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:identifier id="id">${_x(id)}</dc:identifier>'
          '<dc:title>${_x(title)}</dc:title><dc:language>ru</dc:language>'
          '<meta property="dcterms:modified">${now}Z</meta></metadata>'
          '<manifest><item id="nav" href="nav.xhtml" properties="nav" '
          'media-type="application/xhtml+xml"/><item id="ncx" href="toc.ncx" '
          'media-type="application/x-dtbncx+xml"/>'
          '${[for (final i in all) '<item id="c$i" href="c$i.xhtml" media-type="application/xhtml+xml"/>'].join()}'
          '$items</manifest><spine toc="ncx">'
          '${[for (final i in all) '<itemref idref="c$i"/>'].join()}'
          '</spine></package>',
    );
    whole = true;
  } finally {
    await z.close(whole: whole);
  }
}
