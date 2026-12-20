// A small document model shared by the Office and ebook tools. Every reader
// (DOCX, Markdown, HTML, EPUB, PDF text) produces it and every writer (PDF,
// DOCX, EPUB, Markdown, HTML, text) consumes it. Pure Dart, isolate-safe.
import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

class Run {
  Run(this.text, {this.bold = false, this.italic = false, this.underline = false, this.code = false});
  final String text;
  final bool bold, italic, underline, code;

  Run copyWith({String? text}) => Run(text ?? this.text, bold: bold, italic: italic, underline: underline, code: code);
}

sealed class Block {}

class Heading extends Block {
  Heading(this.level, this.runs);
  final int level; // 1..6
  final List<Run> runs;
}

class Para extends Block {
  Para(this.runs, {this.listLevel = -1, this.ordered = false, this.quote = false, this.pre = false});
  final List<Run> runs;
  final int listLevel; // -1 = not a list item
  final bool ordered, quote, pre;
}

class TableBlock extends Block {
  TableBlock(this.rows, {this.header = true});
  final List<List<List<Run>>> rows;
  final bool header;
}

class ImageBlock extends Block {
  ImageBlock(this.bytes, {this.widthPt, this.heightPt, this.alt = ''});
  final Uint8List bytes;
  final double? widthPt, heightPt;
  final String alt;
}

class PageBreak extends Block {}

class Doc {
  Doc(this.title, this.blocks);
  String title;
  final List<Block> blocks;

  int get wordCount => blocks.fold(0, (n, b) => n + RegExp(r'\S+').allMatches(blockText(b)).length);
}

String runsText(List<Run> runs) => runs.map((r) => r.text).join();

String blockText(Block b) => switch (b) {
      Heading(:final runs) => runsText(runs),
      Para(:final runs) => runsText(runs),
      TableBlock(:final rows) => rows.map((r) => r.map(runsText).join('\t')).join('\n'),
      ImageBlock(:final alt) => alt,
      PageBreak() => '',
    };

/// Joins neighbouring runs that look the same, to keep output small.
List<Run> mergeRuns(List<Run> runs) {
  final out = <Run>[];
  for (final r in runs) {
    if (r.text.isEmpty) continue;
    if (out.isNotEmpty) {
      final l = out.last;
      if (l.bold == r.bold && l.italic == r.italic && l.underline == r.underline && l.code == r.code) {
        out[out.length - 1] = l.copyWith(text: l.text + r.text);
        continue;
      }
    }
    out.add(r);
  }
  return out;
}

// ---------------------------------------------------------------- Markdown in

final _inlineRe = RegExp(r'(\*\*|__)(.+?)\1|(\*|_)(?!\s)(.+?)(?<!\s)\3|`([^`]+)`|!\[([^\]]*)\]\([^)]*\)|\[([^\]]+)\]\(([^)\s]+)[^)]*\)');

List<Run> parseInline(String s, {bool bold = false, bool italic = false}) {
  final out = <Run>[];
  var i = 0;
  for (final m in _inlineRe.allMatches(s)) {
    if (m.start > i) out.add(Run(s.substring(i, m.start), bold: bold, italic: italic));
    if (m.group(2) != null) {
      out.addAll(parseInline(m.group(2)!, bold: true, italic: italic));
    } else if (m.group(4) != null) {
      out.addAll(parseInline(m.group(4)!, bold: bold, italic: true));
    } else if (m.group(5) != null) {
      out.add(Run(m.group(5)!, code: true));
    } else if (m.group(6) != null) {
      // Images in Markdown point to files we do not have; keep the alt text.
      if (m.group(6)!.isNotEmpty) out.add(Run('[${m.group(6)}]', bold: bold, italic: true));
    } else if (m.group(7) != null) {
      out.addAll(parseInline(m.group(7)!, bold: bold, italic: italic));
      final url = m.group(8)!;
      if (url != m.group(7)) out.add(Run(' ($url)', bold: bold, italic: italic));
    }
    i = m.end;
  }
  if (i < s.length) out.add(Run(s.substring(i), bold: bold, italic: italic));
  return mergeRuns(out);
}

Doc readMarkdown(String text, {String title = 'Document'}) {
  final lines = const LineSplitter().convert(text.replaceAll('\t', '    '));
  final blocks = <Block>[];
  final para = <String>[];
  void flush() {
    if (para.isNotEmpty) {
      blocks.add(Para(parseInline(para.join(' '))));
      para.clear();
    }
  }

  var i = 0;
  String? docTitle;
  while (i < lines.length) {
    final line = lines[i];
    final t = line.trim();
    if (t.isEmpty) {
      flush();
      i++;
      continue;
    }
    if (t.startsWith('```') || t.startsWith('~~~')) {
      flush();
      final fence = t.substring(0, 3);
      final code = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith(fence)) {
        code.add(lines[i]);
        i++;
      }
      i++;
      blocks.add(Para([Run(code.join('\n'), code: true)], pre: true));
      continue;
    }
    final h = RegExp(r'^(#{1,6})\s+(.*?)\s*#*$').firstMatch(t);
    if (h != null) {
      flush();
      final level = h.group(1)!.length;
      docTitle ??= level == 1 ? h.group(2) : null;
      blocks.add(Heading(level, parseInline(h.group(2)!)));
      i++;
      continue;
    }
    // Setext headings: "Title" followed by === or ---.
    if (i + 1 < lines.length && para.isEmpty && RegExp(r'^(=+|-+)\s*$').hasMatch(lines[i + 1].trim()) && lines[i + 1].trim().length >= 3) {
      final level = lines[i + 1].trim().startsWith('=') ? 1 : 2;
      docTitle ??= level == 1 ? t : null;
      blocks.add(Heading(level, parseInline(t)));
      i += 2;
      continue;
    }
    if (RegExp(r'^(\*\s*){3,}$|^(-\s*){3,}$|^(_\s*){3,}$').hasMatch(t)) {
      flush();
      i++;
      continue;
    }
    if (t.startsWith('|') && i + 1 < lines.length && RegExp(r'^\|?\s*:?-{2,}').hasMatch(lines[i + 1].trim())) {
      flush();
      final rows = <List<List<Run>>>[];
      List<String> cells(String l) {
        var s = l.trim();
        if (s.startsWith('|')) s = s.substring(1);
        if (s.endsWith('|')) s = s.substring(0, s.length - 1);
        return s.split(RegExp(r'(?<!\\)\|')).map((c) => c.trim().replaceAll(r'\|', '|')).toList();
      }

      rows.add(cells(t).map((c) => parseInline(c)).toList());
      i += 2;
      while (i < lines.length && lines[i].trim().startsWith('|')) {
        rows.add(cells(lines[i]).map((c) => parseInline(c)).toList());
        i++;
      }
      blocks.add(TableBlock(rows));
      continue;
    }
    final li = RegExp(r'^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$').firstMatch(line);
    if (li != null) {
      flush();
      final level = (li.group(1)!.length ~/ 2).clamp(0, 8);
      final ordered = RegExp(r'\d').hasMatch(li.group(2)!);
      var body = li.group(3)!;
      body = body.replaceFirst(RegExp(r'^\[[ xX]\]\s+'), '');
      blocks.add(Para(parseInline(body), listLevel: level, ordered: ordered));
      i++;
      continue;
    }
    if (t.startsWith('>')) {
      flush();
      final q = <String>[];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        q.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
        i++;
      }
      blocks.add(Para(parseInline(q.join(' ')), quote: true));
      continue;
    }
    para.add(t);
    i++;
  }
  flush();
  return Doc(docTitle ?? title, blocks);
}

Doc readPlainText(String text, {String title = 'Document'}) {
  final blocks = <Block>[];
  for (final chunk in text.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n'))) {
    final t = chunk.trim();
    if (t.isEmpty) continue;
    if (t == '\f') {
      blocks.add(PageBreak());
      continue;
    }
    blocks.add(Para([Run(t)]));
  }
  return Doc(title, blocks);
}

// ---------------------------------------------------------------- HTML in

/// Reads HTML or XHTML. [image] resolves an <img src> to bytes, or null.
Doc readHtml(String source, {String title = 'Document', Uint8List? Function(String src)? image}) {
  final document = html_parser.parse(source);
  final t = document.querySelector('title')?.text.trim();
  final blocks = <Block>[];
  final body = document.body;
  if (body != null) _htmlBlocks(body, blocks, image, 0, false);
  return Doc((t == null || t.isEmpty) ? title : t, blocks);
}

const _blockTags = {'p', 'div', 'section', 'article', 'header', 'footer', 'main', 'aside', 'nav', 'figure', 'figcaption', 'body', 'center', 'dd', 'dt', 'dl', 'hr', 'address'};

void _htmlBlocks(dom.Element el, List<Block> out, Uint8List? Function(String)? image, int listDepth, bool ordered) {
  final inline = <Run>[];
  void flush({bool quote = false}) {
    final runs = mergeRuns(_trimRuns(inline));
    if (runs.isNotEmpty) out.add(Para(runs, quote: quote));
    inline.clear();
  }

  for (final node in el.nodes) {
    if (node is dom.Text) {
      inline.add(Run(_collapse(node.text)));
      continue;
    }
    if (node is! dom.Element) continue;
    final tag = node.localName?.toLowerCase() ?? '';
    switch (tag) {
      case 'script' || 'style' || 'head' || 'noscript' || 'template':
        continue;
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        flush();
        final runs = mergeRuns(_trimRuns(_inlineRuns(node)));
        if (runs.isNotEmpty) out.add(Heading(int.parse(tag.substring(1)), runs));
      case 'ul' || 'ol':
        flush();
        for (final li in node.children.where((c) => c.localName == 'li')) {
          final nested = li.children.where((c) => c.localName == 'ul' || c.localName == 'ol').toList();
          for (final n in nested) {
            n.remove();
          }
          final runs = mergeRuns(_trimRuns(_inlineRuns(li)));
          if (runs.isNotEmpty) out.add(Para(runs, listLevel: listDepth.clamp(0, 8), ordered: tag == 'ol'));
          for (final n in nested) {
            _htmlBlocks(dom.Element.tag('div')..append(n), out, image, listDepth + 1, n.localName == 'ol');
          }
        }
      case 'table':
        flush();
        final rows = <List<List<Run>>>[];
        for (final tr in node.querySelectorAll('tr')) {
          rows.add([for (final c in tr.children.where((c) => c.localName == 'td' || c.localName == 'th')) mergeRuns(_trimRuns(_inlineRuns(c)))]);
        }
        if (rows.isNotEmpty) out.add(TableBlock(rows, header: node.querySelector('th') != null));
      case 'pre':
        flush();
        out.add(Para([Run(node.text.replaceAll(RegExp(r'^\n|\n$'), ''), code: true)], pre: true));
      case 'blockquote':
        flush();
        final before = out.length;
        _htmlBlocks(node, out, image, listDepth, ordered);
        for (var k = before; k < out.length; k++) {
          final b = out[k];
          if (b is Para && !b.pre && b.listLevel < 0) out[k] = Para(b.runs, quote: true);
        }
      case 'img' || 'image':
        flush();
        final src = node.attributes['src'] ?? node.attributes['xlink:href'] ?? node.attributes['href'] ?? '';
        final bytes = image?.call(src);
        if (bytes != null) {
          out.add(ImageBlock(bytes, alt: node.attributes['alt'] ?? ''));
        } else if ((node.attributes['alt'] ?? '').isNotEmpty) {
          inline.add(Run('[${node.attributes['alt']}]', italic: true));
        }
      case 'svg':
        flush();
        for (final im in node.querySelectorAll('image')) {
          final src = im.attributes['xlink:href'] ?? im.attributes['href'] ?? '';
          final bytes = image?.call(src);
          if (bytes != null) out.add(ImageBlock(bytes));
        }
      case 'br':
        inline.add(Run('\n'));
      default:
        if (_blockTags.contains(tag)) {
          flush();
          final hasBlockChild = node.children.any((c) => _blockTags.contains(c.localName) || const {'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'table', 'pre', 'blockquote', 'img', 'svg'}.contains(c.localName));
          if (hasBlockChild) {
            _htmlBlocks(node, out, image, listDepth, ordered);
          } else {
            final runs = mergeRuns(_trimRuns(_inlineRuns(node)));
            if (runs.isNotEmpty) out.add(Para(runs));
          }
        } else {
          // Inline element that may still contain images.
          final imgs = node.querySelectorAll('img');
          if (imgs.isNotEmpty && image != null) {
            flush();
            _htmlBlocks(node, out, image, listDepth, ordered);
          } else {
            inline.addAll(_inlineRuns(node));
          }
        }
    }
  }
  flush();
}

String _collapse(String s) => s.replaceAll(RegExp(r'\s+'), ' ');

List<Run> _trimRuns(List<Run> runs) {
  final r = List<Run>.from(runs);
  while (r.isNotEmpty && r.first.text.trim().isEmpty && r.first.text != '\n') {
    r.removeAt(0);
  }
  while (r.isNotEmpty && r.last.text.trim().isEmpty) {
    r.removeLast();
  }
  if (r.isNotEmpty) {
    r[0] = r[0].copyWith(text: r[0].text.trimLeft());
    r[r.length - 1] = r.last.copyWith(text: r.last.text.trimRight());
  }
  return r;
}

List<Run> _inlineRuns(dom.Node node, {bool bold = false, bool italic = false, bool underline = false, bool code = false}) {
  final out = <Run>[];
  for (final n in node.nodes) {
    if (n is dom.Text) {
      out.add(Run(_collapse(n.text), bold: bold, italic: italic, underline: underline, code: code));
    } else if (n is dom.Element) {
      final tag = n.localName?.toLowerCase() ?? '';
      if (tag == 'br') {
        out.add(Run('\n'));
        continue;
      }
      if (tag == 'script' || tag == 'style') continue;
      final style = (n.attributes['style'] ?? '').toLowerCase();
      out.addAll(_inlineRuns(
        n,
        bold: bold || tag == 'b' || tag == 'strong' || tag == 'th' || style.contains('font-weight:bold') || style.contains('font-weight: bold'),
        italic: italic || tag == 'i' || tag == 'em' || tag == 'cite' || style.contains('italic'),
        underline: underline || tag == 'u' || tag == 'ins',
        code: code || tag == 'code' || tag == 'kbd' || tag == 'tt',
      ));
      if (const {'p', 'div', 'li', 'td', 'th', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6'}.contains(tag)) out.add(Run(' '));
    }
  }
  return out;
}

// ---------------------------------------------------------------- PDF text in

/// Rebuilds paragraphs from the lines of PDF pages: a line much shorter than
/// the page's typical line ends a paragraph; hyphenated line ends are joined.
Doc readPdfText(List<String> pages, {String title = 'Document'}) {
  final blocks = <Block>[];
  for (var p = 0; p < pages.length; p++) {
    final lines = pages[p].replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n').map((l) => l.trimRight()).toList();
    final lengths = lines.where((l) => l.trim().isNotEmpty).map((l) => l.length).toList()..sort();
    final typical = lengths.isEmpty ? 0 : lengths[(lengths.length * 0.8).floor().clamp(0, lengths.length - 1)];
    final buf = StringBuffer();
    void flush() {
      final t = buf.toString().trim();
      if (t.isNotEmpty) blocks.add(Para([Run(t)]));
      buf.clear();
    }

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) {
        flush();
        continue;
      }
      if (buf.isNotEmpty) {
        final s = buf.toString();
        if (s.endsWith('-') && !s.endsWith(' -')) {
          buf
            ..clear()
            ..write(s.substring(0, s.length - 1));
        } else {
          buf.write(' ');
        }
      }
      buf.write(line);
      if (typical > 20 && line.length < typical * 0.6 && RegExp(r'[.!?:;।"”)]$').hasMatch(line)) flush();
    }
    flush();
    if (p < pages.length - 1) blocks.add(PageBreak());
  }
  return Doc(title, blocks);
}

// ---------------------------------------------------------------- simple writers

String toPlainText(Doc d) {
  final b = StringBuffer();
  final counters = <int, int>{};
  for (final block in d.blocks) {
    switch (block) {
      case Heading(:final runs):
        b
          ..writeln(runsText(runs))
          ..writeln();
      case Para(:final runs, :final listLevel, :final ordered):
        if (listLevel >= 0) {
          final n = (counters[listLevel] ?? 0) + 1;
          counters[listLevel] = n;
          counters.removeWhere((k, _) => k > listLevel);
          b.writeln('${'  ' * listLevel}${ordered ? '$n.' : '•'} ${runsText(runs)}');
        } else {
          counters.clear();
          b
            ..writeln(runsText(runs))
            ..writeln();
        }
      case TableBlock(:final rows):
        for (final r in rows) {
          b.writeln(r.map(runsText).join('\t'));
        }
        b.writeln();
      case ImageBlock(:final alt):
        if (alt.isNotEmpty) b.writeln('[$alt]');
      case PageBreak():
        b.writeln();
    }
  }
  return '${b.toString().trimRight()}\n';
}

String _mdRuns(List<Run> runs) => runs.map((r) {
      var t = r.text;
      if (r.code) return '`$t`';
      if (t.trim().isEmpty) return t;
      final lead = t.substring(0, t.length - t.trimLeft().length), trail = t.substring(t.trimRight().length);
      t = t.trim().replaceAllMapped(RegExp(r'([*_`\[\]])'), (m) => '\\${m[1]}');
      if (r.bold && r.italic) {
        t = '***$t***';
      } else if (r.bold) {
        t = '**$t**';
      } else if (r.italic) {
        t = '*$t*';
      }
      return '$lead$t$trail';
    }).join().replaceAll('\n', '  \n');

String toMarkdown(Doc d) {
  final b = StringBuffer();
  var prevList = false;
  final counters = <int, int>{};
  for (final block in d.blocks) {
    final isList = block is Para && block.listLevel >= 0;
    if (prevList && !isList) b.writeln();
    switch (block) {
      case Heading(:final level, :final runs):
        b
          ..writeln('${'#' * level} ${_mdRuns(runs)}')
          ..writeln();
      case Para(:final runs, :final listLevel, :final ordered, :final quote, :final pre):
        if (pre) {
          b
            ..writeln('```')
            ..writeln(runsText(runs))
            ..writeln('```')
            ..writeln();
        } else if (listLevel >= 0) {
          final n = (counters[listLevel] ?? 0) + 1;
          counters[listLevel] = n;
          counters.removeWhere((k, _) => k > listLevel);
          b.writeln('${'  ' * listLevel}${ordered ? '$n.' : '-'} ${_mdRuns(runs)}');
        } else {
          counters.clear();
          b
            ..writeln('${quote ? '> ' : ''}${_mdRuns(runs)}')
            ..writeln();
        }
      case TableBlock(:final rows):
        if (rows.isEmpty) break;
        final width = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
        String row(List<List<Run>> r) => '| ${List.generate(width, (i) => i < r.length ? _mdRuns(r[i]).replaceAll('|', r'\|').replaceAll('  \n', ' ') : '').join(' | ')} |';
        b
          ..writeln(row(rows.first))
          ..writeln('| ${List.filled(width, '---').join(' | ')} |');
        for (final r in rows.skip(1)) {
          b.writeln(row(r));
        }
        b.writeln();
      case ImageBlock(:final alt):
        if (alt.isNotEmpty) {
          b
            ..writeln('*[Image: $alt]*')
            ..writeln();
        }
      case PageBreak():
        b
          ..writeln('---')
          ..writeln();
    }
    prevList = isList;
  }
  return '${b.toString().trimRight()}\n';
}

String _htmlRuns(List<Run> runs) {
  const e = HtmlEscape(HtmlEscapeMode.element);
  return runs.map((r) {
    var t = e.convert(r.text).replaceAll('\n', '<br/>');
    if (r.code) t = '<code>$t</code>';
    if (r.underline) t = '<u>$t</u>';
    if (r.italic) t = '<em>$t</em>';
    if (r.bold) t = '<strong>$t</strong>';
    return t;
  }).join();
}

String _sniffImageMime(Uint8List b) {
  if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8) return 'image/jpeg';
  if (b.length > 4 && b[0] == 0x89 && b[1] == 0x50) return 'image/png';
  if (b.length > 4 && b[0] == 0x47 && b[1] == 0x49) return 'image/gif';
  if (b.length > 12 && b[8] == 0x57 && b[9] == 0x45) return 'image/webp';
  return 'image/png';
}

String imageExtension(Uint8List b) => switch (_sniffImageMime(b)) {
      'image/jpeg' => 'jpg',
      'image/gif' => 'gif',
      'image/webp' => 'webp',
      _ => 'png',
    };

String imageMime(Uint8List b) => _sniffImageMime(b);

/// HTML body content. [imageSrc] decides how images are referenced
/// (data: URIs for a standalone page, file names inside an EPUB).
String toHtmlBody(List<Block> blocks, {String Function(ImageBlock img)? imageSrc}) {
  const e = HtmlEscape(HtmlEscapeMode.element);
  final b = StringBuffer();
  final open = <bool>[]; // stack of list types, true = ordered
  void closeLists(int toDepth) {
    while (open.length > toDepth) {
      b.writeln(open.removeLast() ? '</ol>' : '</ul>');
    }
  }

  for (final block in blocks) {
    if (block is! Para || block.listLevel < 0) closeLists(0);
    switch (block) {
      case Heading(:final level, :final runs):
        b.writeln('<h$level>${_htmlRuns(runs)}</h$level>');
      case Para(:final runs, :final listLevel, :final ordered, :final quote, :final pre):
        if (pre) {
          b.writeln('<pre><code>${e.convert(runsText(runs))}</code></pre>');
        } else if (listLevel >= 0) {
          final depth = listLevel + 1;
          if (open.length > depth) closeLists(depth);
          if (open.length == depth && open.last != ordered) closeLists(depth - 1);
          while (open.length < depth) {
            open.add(ordered);
            b.writeln(ordered ? '<ol>' : '<ul>');
          }
          b.writeln('<li>${_htmlRuns(runs)}</li>');
        } else if (quote) {
          b.writeln('<blockquote><p>${_htmlRuns(runs)}</p></blockquote>');
        } else {
          b.writeln('<p>${_htmlRuns(runs)}</p>');
        }
      case TableBlock(:final rows, :final header):
        b.writeln('<table>');
        for (var i = 0; i < rows.length; i++) {
          final tag = header && i == 0 ? 'th' : 'td';
          b.writeln('<tr>${rows[i].map((c) => '<$tag>${_htmlRuns(c)}</$tag>').join()}</tr>');
        }
        b.writeln('</table>');
      case ImageBlock():
        final src = imageSrc?.call(block) ?? 'data:${_sniffImageMime(block.bytes)};base64,${base64Encode(block.bytes)}';
        b.writeln('<p class="img"><img src="$src" alt="${const HtmlEscape(HtmlEscapeMode.attribute).convert(block.alt)}"/></p>');
      case PageBreak():
        b.writeln('<hr class="page-break"/>');
    }
  }
  closeLists(0);
  return b.toString();
}

const docCss = 'body{font-family:system-ui,-apple-system,"Segoe UI",sans-serif;line-height:1.55;max-width:46em;margin:2em auto;padding:0 1em;color:#0F1D2B}'
    'h1,h2,h3{line-height:1.25}table{border-collapse:collapse;margin:1em 0}th,td{border:1px solid #C9D2D9;padding:4px 8px;text-align:left;vertical-align:top}'
    'th{background:#E2F3F2}blockquote{border-left:3px solid #0B7A82;margin-left:0;padding-left:1em;color:#3A4957}'
    'pre{background:#F6F8F9;padding:.8em;overflow:auto}code{font-family:ui-monospace,Menlo,monospace}img{max-width:100%;height:auto}'
    'p.img{text-align:center}hr.page-break{border:0;border-top:1px dashed #C9D2D9;margin:2em 0}';

String toHtml(Doc d) {
  const e = HtmlEscape(HtmlEscapeMode.element);
  return '<!DOCTYPE html>\n<html><head><meta charset="utf-8"/><meta name="viewport" content="width=device-width,initial-scale=1"/>'
      '<title>${e.convert(d.title)}</title><style>$docCss</style></head><body>\n${toHtmlBody(d.blocks)}</body></html>\n';
}
