// EPUB reader and EPUB 3 writer (with an EPUB 2 table of contents too, so
// older readers get chapter navigation).
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'doc_model.dart';

String _norm(String path) {
  final parts = <String>[];
  for (final p in path.split('/')) {
    if (p.isEmpty || p == '.') continue;
    if (p == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(p);
    }
  }
  return parts.join('/');
}

String _dir(String path) => path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';

Doc readEpub(Uint8List bytes, {String title = 'Book'}) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? text(String p) {
    final f = zip.findFile(p) ?? zip.files.where((f) => f.name.toLowerCase() == p.toLowerCase()).firstOrNull;
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  final container = text('META-INF/container.xml');
  if (container == null) throw const FormatException('This is not an EPUB book.');
  final opfPath = XmlDocument.parse(container).descendantElements.where((e) => e.name.local == 'rootfile').first.getAttribute('full-path')!;
  final opf = XmlDocument.parse(text(opfPath)!);
  final base = _dir(opfPath);
  final manifest = <String, String>{};
  for (final item in opf.descendantElements.where((e) => e.name.local == 'item')) {
    manifest[item.getAttribute('id') ?? ''] = _norm('$base/${Uri.decodeFull(item.getAttribute('href') ?? '')}');
  }
  final bookTitle = opf.descendantElements.where((e) => e.name.local == 'title').firstOrNull?.innerText.trim();
  final blocks = <Block>[];
  for (final ref in opf.descendantElements.where((e) => e.name.local == 'itemref')) {
    if (ref.getAttribute('linear') == 'no') continue;
    final path = manifest[ref.getAttribute('idref')];
    if (path == null) continue;
    final html = text(path);
    if (html == null) continue;
    final chapterDir = _dir(path);
    final chapter = readHtml(html, image: (src) {
      if (src.isEmpty || src.startsWith('data:') || src.startsWith('http')) return null;
      final f = zip.findFile(_norm('$chapterDir/${Uri.decodeFull(src.split('#').first)}'));
      return f == null ? null : Uint8List.fromList(f.content);
    });
    if (chapter.blocks.isEmpty) continue;
    if (blocks.isNotEmpty) blocks.add(PageBreak());
    blocks.addAll(chapter.blocks);
  }
  return Doc((bookTitle == null || bookTitle.isEmpty) ? title : bookTitle, blocks);
}

class _Chapter {
  _Chapter(this.title);
  String title;
  final List<Block> blocks = [];
}

/// Splits at level 1 headings (or level 2 when there are none), and at page
/// breaks when the document has no headings at all.
List<_Chapter> _chapters(Doc d) {
  final hasH1 = d.blocks.any((b) => b is Heading && b.level == 1);
  final hasH2 = d.blocks.any((b) => b is Heading && b.level == 2);
  final splitLevel = hasH1 ? 1 : (hasH2 ? 2 : 0);
  final out = <_Chapter>[];
  var current = _Chapter(d.title);
  var pageNo = 1;
  for (final b in d.blocks) {
    final isSplitHeading = splitLevel > 0 && b is Heading && b.level <= splitLevel;
    final isSplitBreak = splitLevel == 0 && b is PageBreak;
    if (isSplitHeading || isSplitBreak) {
      if (current.blocks.isNotEmpty) out.add(current);
      pageNo++;
      current = _Chapter(isSplitHeading ? runsText(b.runs).trim() : 'Part $pageNo');
      if (isSplitBreak) continue;
    }
    if (b is PageBreak && splitLevel > 0) continue;
    current.blocks.add(b);
  }
  if (current.blocks.isNotEmpty) out.add(current);
  if (out.isEmpty) out.add(_Chapter(d.title)..blocks.add(Para([Run('')])));
  if (splitLevel == 0 && out.length == 1) out.first.title = d.title;
  return out;
}

Uint8List writeEpub(Doc d, {String language = 'en', String author = ''}) {
  const e = HtmlEscape(HtmlEscapeMode.element);
  final chapters = _chapters(d);
  final images = <ImageBlock, String>{};
  var imgN = 0;
  final archive = Archive();
  void add(String name, String content) {
    final data = utf8.encode(content);
    archive.addFile(ArchiveFile(name, data.length, data));
  }

  archive.addFile(ArchiveFile.noCompress('mimetype', 20, utf8.encode('application/epub+zip')));
  add('META-INF/container.xml', '<?xml version="1.0" encoding="UTF-8"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
      '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>');
  add('OEBPS/style.css', '$docCss\nbody{margin:0 auto}h1{page-break-before:always}');

  final manifest = StringBuffer();
  final spine = StringBuffer();
  final navItems = StringBuffer();
  final ncxPoints = StringBuffer();
  for (var i = 0; i < chapters.length; i++) {
    final c = chapters[i];
    final name = 'chapter${(i + 1).toString().padLeft(3, '0')}.xhtml';
    final body = toHtmlBody(c.blocks, imageSrc: (img) => images.putIfAbsent(img, () => 'images/img${++imgN}.${imageExtension(img.bytes)}'));
    add('OEBPS/$name', '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="$language" xml:lang="$language">'
        '<head><meta charset="utf-8"/><title>${e.convert(c.title)}</title><link rel="stylesheet" type="text/css" href="style.css"/></head><body>\n$body</body></html>\n');
    manifest.writeln('<item id="c${i + 1}" href="$name" media-type="application/xhtml+xml"/>');
    spine.writeln('<itemref idref="c${i + 1}"/>');
    navItems.writeln('<li><a href="$name">${e.convert(c.title)}</a></li>');
    ncxPoints.writeln('<navPoint id="np${i + 1}" playOrder="${i + 1}"><navLabel><text>${e.convert(c.title)}</text></navLabel><content src="$name"/></navPoint>');
  }
  var k = 0;
  for (final entry in images.entries) {
    k++;
    final path = entry.value;
    archive.addFile(ArchiveFile('OEBPS/$path', entry.key.bytes.length, entry.key.bytes));
    manifest.writeln('<item id="img$k" href="$path" media-type="${imageMime(entry.key.bytes)}"/>');
  }
  add('OEBPS/nav.xhtml', '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="$language">'
      '<head><meta charset="utf-8"/><title>Contents</title><link rel="stylesheet" type="text/css" href="style.css"/></head><body>'
      '<nav epub:type="toc" id="toc"><h1>Contents</h1><ol>\n$navItems</ol></nav></body></html>\n');
  final id = 'urn:uuid:${_uuid(d.title, d.blocks.length)}';
  add('OEBPS/toc.ncx', '<?xml version="1.0" encoding="UTF-8"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
      '<head><meta name="dtb:uid" content="$id"/><meta name="dtb:depth" content="1"/></head>'
      '<docTitle><text>${e.convert(d.title)}</text></docTitle><navMap>\n$ncxPoints</navMap></ncx>');
  final modified = DateTime.now().toUtc().toIso8601String().split('.').first;
  add('OEBPS/content.opf', '<?xml version="1.0" encoding="UTF-8"?>\n<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" xml:lang="$language">'
      '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="bookid">$id</dc:identifier>'
      '<dc:title>${e.convert(d.title)}</dc:title><dc:language>$language</dc:language>'
      '${author.isEmpty ? '' : '<dc:creator>${e.convert(author)}</dc:creator>'}'
      '<meta property="dcterms:modified">${modified}Z</meta></metadata>'
      '<manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
      '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="css" href="style.css" media-type="text/css"/>\n'
      '$manifest</manifest><spine toc="ncx">\n$spine</spine></package>\n');
  return ZipEncoder().encodeBytes(archive);
}

String _uuid(String seed, int n) {
  // Stable-looking random UUID (version 4 format) from the time and the title.
  var h = DateTime.now().microsecondsSinceEpoch ^ seed.hashCode ^ (n * 2654435761);
  String hex(int count) {
    final b = StringBuffer();
    for (var i = 0; i < count; i++) {
      h = (h * 6364136223846793005 + 1442695040888963407) & 0x7FFFFFFFFFFFFFFF;
      b.write(((h >> 33) & 0xF).toRadixString(16));
    }
    return b.toString();
  }

  return '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
}
