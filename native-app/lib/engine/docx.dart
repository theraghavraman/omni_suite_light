// Word (.docx) reader and writer for the shared document model.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'doc_model.dart';

String? _zipText(Archive zip, String path) {
  final f = zip.findFile(path);
  return f == null ? null : utf8.decode(f.content, allowMalformed: true);
}

Iterable<XmlElement> _kids(XmlElement e, String local) => e.childElements.where((c) => c.name.local == local);
XmlElement? _kid(XmlElement e, String local) => e.childElements.where((c) => c.name.local == local).firstOrNull;
String? _attr(XmlElement? e, String local) => e?.attributes.where((a) => a.name.local == local).firstOrNull?.value;

Map<String, String> _rels(Archive zip, String relsPath, String baseDir) {
  final text = _zipText(zip, relsPath);
  if (text == null) return {};
  final out = <String, String>{};
  for (final r in XmlDocument.parse(text).findAllElements('Relationship')) {
    final target = r.getAttribute('Target') ?? '';
    if (r.getAttribute('TargetMode') == 'External') continue;
    out[r.getAttribute('Id') ?? ''] = target.startsWith('/') ? target.substring(1) : _normalize('$baseDir/$target');
  }
  return out;
}

String _normalize(String path) {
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

Doc readDocx(Uint8List bytes, {String title = 'Document'}) {
  final zip = ZipDecoder().decodeBytes(bytes);
  final docXml = _zipText(zip, 'word/document.xml');
  if (docXml == null) throw const FormatException('This is not a Word .docx file.');
  final rels = _rels(zip, 'word/_rels/document.xml.rels', 'word');

  // Style id -> lower-case style name, so "Heading1" and localized ids both work.
  final styleNames = <String, String>{};
  final stylesXml = _zipText(zip, 'word/styles.xml');
  if (stylesXml != null) {
    for (final s in XmlDocument.parse(stylesXml).findAllElements('style', namespaceUri: '*')) {
      final id = _attr(s, 'styleId');
      final name = _attr(_kid(s, 'name'), 'val');
      if (id != null && name != null) styleNames[id] = name.toLowerCase();
    }
  }

  // numId -> level -> is it numbered (not a bullet)?
  final numbered = <String, Map<int, bool>>{};
  final numberingXml = _zipText(zip, 'word/numbering.xml');
  if (numberingXml != null) {
    final doc = XmlDocument.parse(numberingXml);
    final abstract = <String, Map<int, bool>>{};
    for (final a in doc.findAllElements('abstractNum', namespaceUri: '*')) {
      final levels = <int, bool>{};
      for (final l in _kids(a, 'lvl')) {
        final fmt = _attr(_kid(l, 'numFmt'), 'val') ?? 'bullet';
        levels[int.tryParse(_attr(l, 'ilvl') ?? '0') ?? 0] = fmt != 'bullet' && fmt != 'none';
      }
      abstract[_attr(a, 'abstractNumId') ?? ''] = levels;
    }
    for (final n in doc.findAllElements('num', namespaceUri: '*')) {
      numbered[_attr(n, 'numId') ?? ''] = abstract[_attr(_kid(n, 'abstractNumId'), 'val') ?? ''] ?? {};
    }
  }

  final root = XmlDocument.parse(docXml).rootElement;
  final body = _kid(root, 'body');
  final blocks = <Block>[];
  String? firstTitle;

  Uint8List? media(String? rid) {
    final path = rels[rid];
    if (path == null) return null;
    final f = zip.findFile(path);
    return f == null ? null : Uint8List.fromList(f.content);
  }

  List<Run> runsOf(XmlElement p, List<Block> extra) {
    final runs = <Run>[];
    void walk(XmlElement e) {
      for (final c in e.childElements) {
        switch (c.name.local) {
          case 'r':
            final rPr = _kid(c, 'rPr');
            bool on(String tag) {
              final el = rPr == null ? null : _kid(rPr, tag);
              if (el == null) return false;
              final v = _attr(el, 'val');
              return v == null || (v != '0' && v != 'false' && v != 'none');
            }

            final bold = on('b'), italic = on('i'), underline = on('u');
            final code = (_attr(rPr == null ? null : _kid(rPr, 'rFonts'), 'ascii') ?? '').toLowerCase().contains('mono') ||
                (_attr(rPr == null ? null : _kid(rPr, 'rFonts'), 'ascii') ?? '').toLowerCase().contains('courier');
            for (final part in c.childElements) {
              switch (part.name.local) {
                case 't':
                  runs.add(Run(part.innerText, bold: bold, italic: italic, underline: underline, code: code));
                case 'tab':
                  runs.add(Run('\t'));
                case 'br' || 'cr':
                  if (_attr(part, 'type') == 'page') {
                    extra.add(PageBreak());
                  } else {
                    runs.add(Run('\n'));
                  }
                case 'drawing' || 'pict' || 'object':
                  for (final blip in part.descendantElements.where((d) => d.name.local == 'blip' || d.name.local == 'imagedata')) {
                    final rid = _attr(blip, 'embed') ?? _attr(blip, 'id');
                    final data = media(rid);
                    if (data == null) continue;
                    final extent = part.descendantElements.where((d) => d.name.local == 'extent').firstOrNull;
                    final cx = double.tryParse(_attr(extent, 'cx') ?? ''), cy = double.tryParse(_attr(extent, 'cy') ?? '');
                    final alt = _attr(part.descendantElements.where((d) => d.name.local == 'docPr').firstOrNull, 'descr') ?? '';
                    extra.add(ImageBlock(data, widthPt: cx == null ? null : cx / 12700, heightPt: cy == null ? null : cy / 12700, alt: alt));
                  }
              }
            }
          case 'hyperlink' || 'smartTag' || 'ins' || 'fldSimple' || 'customXml' || 'sdtContent':
            walk(c);
          case 'sdt':
            final content = _kid(c, 'sdtContent');
            if (content != null) walk(content);
        }
      }
    }

    walk(p);
    return mergeRuns(runs);
  }

  void addParagraph(XmlElement p, List<Block> into) {
    final start = into.length;
    final pPr = _kid(p, 'pPr');
    final styleId = _attr(pPr == null ? null : _kid(pPr, 'pStyle'), 'val') ?? '';
    final styleName = styleNames[styleId] ?? styleId.toLowerCase();
    final extra = <Block>[];
    final runs = runsOf(p, extra);
    final outline = int.tryParse(_attr(pPr == null ? null : _kid(pPr, 'outlineLvl'), 'val') ?? '');
    final hm = RegExp(r'^heading\s*([1-9])$').firstMatch(styleName.replaceAll(' ', ' '));
    int? level;
    if (styleName == 'title') {
      level = 1;
    } else if (styleName == 'subtitle') {
      level = 2;
    } else if (hm != null) {
      level = int.parse(hm.group(1)!).clamp(1, 6);
    } else if (outline != null && outline < 6) {
      level = outline + 1;
    }
    final numPr = pPr == null ? null : _kid(pPr, 'numPr');
    if (runsText(runs).trim().isNotEmpty) {
      if (level != null) {
        if (level == 1) firstTitle ??= runsText(runs).trim();
        into.add(Heading(level, runs));
      } else if (numPr != null) {
        final ilvl = int.tryParse(_attr(_kid(numPr, 'ilvl'), 'val') ?? '0') ?? 0;
        final numId = _attr(_kid(numPr, 'numId'), 'val') ?? '';
        if (numId == '0') {
          into.add(Para(runs));
        } else {
          into.add(Para(runs, listLevel: ilvl.clamp(0, 8), ordered: numbered[numId]?[ilvl] ?? false));
        }
      } else {
        final quote = styleName.contains('quote');
        final pre = styleName.contains('code') || styleName.contains('preformatted') || (runs.isNotEmpty && runs.every((r) => r.code));
        into.add(Para(runs, quote: quote, pre: pre));
      }
    }
    into.addAll(extra);
    if (pPr != null && _kid(pPr, 'pageBreakBefore') != null && into.length > start) {
      into.insert(start, PageBreak());
    }
  }

  List<List<Run>> cellRuns(XmlElement tc) {
    final parts = <List<Run>>[];
    for (final p in tc.descendantElements.where((e) => e.name.local == 'p')) {
      parts.add(runsOf(p, []));
    }
    final out = <Run>[];
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) out.add(Run('\n'));
      out.addAll(parts[i]);
    }
    return [mergeRuns(out)];
  }

  void walkBody(XmlElement container) {
    for (final el in container.childElements) {
      switch (el.name.local) {
        case 'p':
          addParagraph(el, blocks);
        case 'tbl':
          final rows = <List<List<Run>>>[];
          for (final tr in _kids(el, 'tr')) {
            rows.add([for (final tc in _kids(tr, 'tc')) cellRuns(tc).first]);
          }
          if (rows.isNotEmpty) blocks.add(TableBlock(rows));
        case 'sdt':
          final content = _kid(el, 'sdtContent');
          if (content != null) walkBody(content);
        case 'customXml':
          walkBody(el);
      }
    }
  }

  if (body != null) walkBody(body);

  final core = _zipText(zip, 'docProps/core.xml');
  String? coreTitle;
  if (core != null) {
    coreTitle = XmlDocument.parse(core).descendantElements.where((e) => e.name.local == 'title').firstOrNull?.innerText.trim();
  }
  return Doc((coreTitle != null && coreTitle.isNotEmpty) ? coreTitle : (firstTitle ?? title), blocks);
}

// ---------------------------------------------------------------- writer

String _x(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s).replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

String _runXml(Run r) {
  final props = StringBuffer();
  if (r.code) props.write('<w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:cs="Courier New"/>');
  if (r.bold) props.write('<w:b/>');
  if (r.italic) props.write('<w:i/>');
  if (r.underline) props.write('<w:u w:val="single"/>');
  final rPr = props.isEmpty ? '' : '<w:rPr>$props</w:rPr>';
  final b = StringBuffer();
  final lines = r.text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) b.write('<w:r>$rPr<w:br/></w:r>');
    final tabs = lines[i].split('\t');
    for (var j = 0; j < tabs.length; j++) {
      if (j > 0) b.write('<w:r>$rPr<w:tab/></w:r>');
      if (tabs[j].isNotEmpty) b.write('<w:r>$rPr<w:t xml:space="preserve">${_x(tabs[j])}</w:t></w:r>');
    }
  }
  return b.toString();
}

String _runsXml(List<Run> runs) => runs.map(_runXml).join();

class _ImageSize {
  const _ImageSize(this.w, this.h);
  final int w, h;
}

_ImageSize? _imageSize(Uint8List b) {
  try {
    if (b.length > 24 && b[0] == 0x89 && b[1] == 0x50) {
      final d = ByteData.sublistView(b);
      return _ImageSize(d.getUint32(16), d.getUint32(20));
    }
    if (b.length > 4 && b[0] == 0xFF && b[1] == 0xD8) {
      var i = 2;
      while (i + 9 < b.length) {
        if (b[i] != 0xFF) {
          i++;
          continue;
        }
        final marker = b[i + 1];
        final len = (b[i + 2] << 8) | b[i + 3];
        if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
          return _ImageSize((b[i + 7] << 8) | b[i + 8], (b[i + 5] << 8) | b[i + 6]);
        }
        i += 2 + len;
      }
    }
    if (b.length > 10 && b[0] == 0x47 && b[1] == 0x49) {
      return _ImageSize(b[6] | (b[7] << 8), b[8] | (b[9] << 8));
    }
  } catch (_) {}
  return null;
}

/// Pixel size of a PNG, JPEG or GIF, read from its header.
(int, int)? imagePixelSize(Uint8List b) {
  final s = _imageSize(b);
  return s == null ? null : (s.w, s.h);
}

Uint8List writeDocx(Doc d) {
  final media = <String, Uint8List>{};
  final body = StringBuffer();
  var imageId = 0;
  for (final block in d.blocks) {
    switch (block) {
      case Heading(:final level, :final runs):
        body.write('<w:p><w:pPr><w:pStyle w:val="Heading$level"/></w:pPr>${_runsXml(runs)}</w:p>');
      case Para(:final runs, :final listLevel, :final ordered, :final quote, :final pre):
        if (pre) {
          for (final line in runsText(runs).split('\n')) {
            body.write('<w:p><w:pPr><w:pStyle w:val="Code"/></w:pPr>${_runXml(Run(line))}</w:p>');
          }
        } else if (listLevel >= 0) {
          body.write('<w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="$listLevel"/><w:numId w:val="${ordered ? 2 : 1}"/></w:numPr></w:pPr>${_runsXml(runs)}</w:p>');
        } else {
          body.write('<w:p>${quote ? '<w:pPr><w:pStyle w:val="Quote"/></w:pPr>' : ''}${_runsXml(runs)}</w:p>');
        }
      case TableBlock(:final rows, :final header):
        if (rows.isEmpty) break;
        final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
        body.write('<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="5000" w:type="pct"/>'
            '<w:tblBorders><w:top w:val="single" w:sz="4" w:color="C9D2D9"/><w:left w:val="single" w:sz="4" w:color="C9D2D9"/>'
            '<w:bottom w:val="single" w:sz="4" w:color="C9D2D9"/><w:right w:val="single" w:sz="4" w:color="C9D2D9"/>'
            '<w:insideH w:val="single" w:sz="4" w:color="C9D2D9"/><w:insideV w:val="single" w:sz="4" w:color="C9D2D9"/></w:tblBorders></w:tblPr><w:tblGrid>');
        for (var c = 0; c < cols; c++) {
          body.write('<w:gridCol/>');
        }
        body.write('</w:tblGrid>');
        for (var r = 0; r < rows.length; r++) {
          body.write('<w:tr>');
          for (var c = 0; c < cols; c++) {
            final cell = c < rows[r].length ? rows[r][c] : <Run>[];
            final runs = header && r == 0 ? cell.map((x) => Run(x.text, bold: true, italic: x.italic, underline: x.underline, code: x.code)).toList() : cell;
            body.write('<w:tc><w:tcPr><w:tcW w:w="0" w:type="auto"/></w:tcPr><w:p>${_runsXml(runs)}</w:p></w:tc>');
          }
          body.write('</w:tr>');
        }
        body.write('</w:tbl><w:p/>');
      case ImageBlock(:final bytes, :final widthPt, :final heightPt, :final alt):
        imageId++;
        final ext = imageExtension(bytes);
        final name = 'image$imageId.$ext';
        media[name] = bytes;
        final px = _imageSize(bytes);
        var w = widthPt ?? (px == null ? 300.0 : px.w * 0.75);
        var h = heightPt ?? (px == null ? 200.0 : px.h * 0.75);
        const maxW = 451.0; // A4 width minus 1 inch margins, in points
        if (w > maxW) {
          h = h * maxW / w;
          w = maxW;
        }
        final cx = (w * 12700).round(), cy = (h * 12700).round();
        body.write('<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
            '<wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$imageId" name="Picture $imageId" descr="${_x(alt)}"/>'
            '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
            '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="$imageId" name="$name"/><pic:cNvPicPr/></pic:nvPicPr>'
            '<pic:blipFill><a:blip r:embed="rIdImg$imageId"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
            '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
            '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>');
      case PageBreak():
        body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
    }
  }

  const ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"';
  final document = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document $ns><w:body>$body'
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>'
      '</w:body></w:document>';

  String heading(int n, int halfPts) => '<w:style w:type="paragraph" w:styleId="Heading$n"><w:name w:val="heading $n"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>'
      '<w:pPr><w:keepNext/><w:spacing w:before="${n <= 2 ? 360 : 240}" w:after="120"/><w:outlineLvl w:val="${n - 1}"/></w:pPr>'
      '<w:rPr><w:b/><w:color w:val="${n == 1 ? '0F1D2B' : '0B7A82'}"/><w:sz w:val="$halfPts"/></w:rPr></w:style>';
  final styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="Calibri" w:cs="Mangal"/><w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-US"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>'
      '${heading(1, 40)}${heading(2, 32)}${heading(3, 28)}${heading(4, 24)}${heading(5, 22)}${heading(6, 22)}'
      '<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="60"/><w:contextualSpacing/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:pPr><w:ind w:left="720"/></w:pPr><w:rPr><w:i/><w:color w:val="3A4957"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="0"/><w:shd w:val="clear" w:color="auto" w:fill="F6F8F9"/></w:pPr>'
      '<w:rPr><w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:cs="Courier New"/><w:sz w:val="19"/></w:rPr></w:style>'
      '<w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:tblPr><w:tblCellMar><w:left w:w="108" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>'
      '</w:styles>';

  String lvls(bool ordered) {
    final b = StringBuffer();
    const bullets = ['•', 'o', '▪'];
    for (var i = 0; i < 9; i++) {
      final fmt = ordered ? (i % 3 == 0 ? 'decimal' : (i % 3 == 1 ? 'lowerLetter' : 'lowerRoman')) : 'bullet';
      final text = ordered ? '%${i + 1}.' : bullets[i % 3];
      b.write('<w:lvl w:ilvl="$i"><w:start w:val="1"/><w:numFmt w:val="$fmt"/><w:lvlText w:val="$text"/><w:lvlJc w:val="left"/>'
          '<w:pPr><w:ind w:left="${720 * (i + 1)}" w:hanging="360"/></w:pPr></w:lvl>');
    }
    return b.toString();
  }

  final numbering = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>${lvls(false)}</w:abstractNum>'
      '<w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="hybridMultilevel"/>${lvls(true)}</w:abstractNum>'
      '<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num><w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num></w:numbering>';

  final imageRels = StringBuffer();
  final contentDefaults = <String>{};
  var i = 0;
  for (final name in media.keys) {
    i++;
    imageRels.write('<Relationship Id="rIdImg$i" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/$name"/>');
    contentDefaults.add(name.split('.').last);
  }
  final mimeFor = {'png': 'image/png', 'jpg': 'image/jpeg', 'gif': 'image/gif', 'webp': 'image/webp'};

  final files = <String, List<int>>{
    '[Content_Types].xml': utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '${contentDefaults.map((e) => '<Default Extension="$e" ContentType="${mimeFor[e]}"/>').join()}'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
        '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
        '</Types>'),
    '_rels/.rels': utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
        '</Relationships>'),
    'docProps/core.xml': utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:title>${_x(d.title)}</dc:title><dc:creator>Omni Suite</dc:creator></cp:coreProperties>'),
    'word/_rels/document.xml.rels': utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '<Relationship Id="rIdNumbering" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>'
        '$imageRels</Relationships>'),
    'word/document.xml': utf8.encode(document),
    'word/styles.xml': utf8.encode(styles),
    'word/numbering.xml': utf8.encode(numbering),
    for (final e in media.entries) 'word/media/${e.key}': e.value,
  };
  final archive = Archive();
  files.forEach((name, data) => archive.addFile(ArchiveFile(name, data.length, data)));
  return ZipEncoder().encodeBytes(archive);
}
