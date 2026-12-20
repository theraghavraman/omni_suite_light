// PowerPoint (.pptx) reader: slide size, text boxes with their position and
// font sizes, pictures and tables, so slides can be drawn into a PDF.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'doc_model.dart';

class SlideRect {
  const SlideRect(this.x, this.y, this.w, this.h); // points
  final double x, y, w, h;
}

class SlideRun {
  SlideRun(this.text, {this.size, this.bold = false, this.italic = false, this.color});
  final String text;
  final double? size; // points
  final bool bold, italic;
  final int? color; // 0xRRGGBB
}

class SlideParagraph {
  SlideParagraph(this.runs, {this.level = 0, this.bullet = false, this.align = 'l'});
  final List<SlideRun> runs;
  final int level;
  final bool bullet;
  final String align; // l, ctr, r
  String get text => runs.map((r) => r.text).join();
}

sealed class SlideItem {
  SlideItem(this.rect);
  final SlideRect rect;
}

class SlideText extends SlideItem {
  SlideText(super.rect, this.paragraphs, {this.isTitle = false, this.fill});
  final List<SlideParagraph> paragraphs;
  final bool isTitle;
  final int? fill;
}

class SlidePicture extends SlideItem {
  SlidePicture(super.rect, this.bytes);
  final Uint8List bytes;
}

class SlideTable extends SlideItem {
  SlideTable(super.rect, this.rows);
  final List<List<String>> rows;
}

class Slide {
  Slide(this.items, {this.background, this.notes = ''});
  final List<SlideItem> items;
  final int? background;
  final String notes;
}

class Deck {
  Deck(this.width, this.height, this.slides, this.title);
  final double width, height; // points
  final List<Slide> slides;
  final String title;
}

const _emuPerPt = 12700.0;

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

String? _a(XmlElement? e, String local) => e?.attributes.where((a) => a.name.local == local).firstOrNull?.value;
XmlElement? _k(XmlElement? e, String local) => e?.childElements.where((c) => c.name.local == local).firstOrNull;
Iterable<XmlElement> _ks(XmlElement e, String local) => e.childElements.where((c) => c.name.local == local);

Deck readPptx(Uint8List bytes, {String title = 'Slides'}) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? text(String p) {
    final f = zip.findFile(p);
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  Map<String, String> rels(String partPath) {
    final dir = partPath.substring(0, partPath.lastIndexOf('/'));
    final name = partPath.substring(partPath.lastIndexOf('/') + 1);
    final t = text('$dir/_rels/$name.rels');
    if (t == null) return {};
    return {
      for (final r in XmlDocument.parse(t).findAllElements('Relationship'))
        if (r.getAttribute('TargetMode') != 'External') r.getAttribute('Id') ?? '': _norm('$dir/${r.getAttribute('Target')}')
    };
  }

  final presText = text('ppt/presentation.xml');
  if (presText == null) throw const FormatException('This is not a PowerPoint .pptx file.');
  final pres = XmlDocument.parse(presText).rootElement;
  final sz = _k(pres, 'sldSz');
  final width = (double.tryParse(_a(sz, 'cx') ?? '') ?? 9144000) / _emuPerPt;
  final height = (double.tryParse(_a(sz, 'cy') ?? '') ?? 6858000) / _emuPerPt;
  final presRels = rels('ppt/presentation.xml');
  final slidePaths = <String>[];
  for (final id in _k(pres, 'sldIdLst')?.childElements ?? const <XmlElement>[]) {
    final rid = id.attributes.where((a) => a.name.local == 'id' && a.name.prefix != null).firstOrNull?.value;
    final p = presRels[rid];
    if (p != null) slidePaths.add(p);
  }

  // Placeholder positions from layouts and masters, keyed by type or index.
  final placeholderCache = <String, Map<String, SlideRect>>{};
  Map<String, SlideRect> placeholders(String partPath) => placeholderCache.putIfAbsent(partPath, () {
        final out = <String, SlideRect>{};
        final t = text(partPath);
        if (t == null) return out;
        for (final sp in XmlDocument.parse(t).descendantElements.where((e) => e.name.local == 'sp')) {
          final ph = sp.descendantElements.where((e) => e.name.local == 'ph').firstOrNull;
          final r = _rectOf(sp);
          if (ph == null || r == null) continue;
          final type = _a(ph, 'type') ?? 'body';
          out.putIfAbsent('type:$type', () => r);
          final idx = _a(ph, 'idx');
          if (idx != null) out.putIfAbsent('idx:$idx', () => r);
        }
        return out;
      });

  final slides = <Slide>[];
  String? deckTitle;
  for (final path in slidePaths) {
    final xml = text(path);
    if (xml == null) continue;
    final slideRels = rels(path);
    final layout = slideRels.values.where((p) => p.contains('slideLayouts/')).firstOrNull;
    final master = layout == null ? null : rels(layout).values.where((p) => p.contains('slideMasters/')).firstOrNull;
    SlideRect? inherited(XmlElement ph) {
      final type = _a(ph, 'type') ?? 'body';
      final idx = _a(ph, 'idx');
      for (final part in [?layout, ?master]) {
        final map = placeholders(part);
        final r = (idx != null ? map['idx:$idx'] : null) ?? map['type:$type'] ?? (type == 'ctrTitle' ? map['type:title'] : null) ?? (type == 'subTitle' ? map['type:body'] : null);
        if (r != null) return r;
      }
      return null;
    }

    final root = XmlDocument.parse(xml).rootElement;
    final items = <SlideItem>[];
    final cSld = _k(root, 'cSld');
    int? bg = _solidFill(_k(_k(cSld, 'bg'), 'bgPr'));
    final tree = _k(cSld, 'spTree');
    if (tree != null) {
      _walkTree(tree, items, (rid) {
        final p = slideRels[rid];
        final f = p == null ? null : zip.findFile(p);
        return f == null ? null : Uint8List.fromList(f.content);
      }, inherited, width, height, null);
    }
    deckTitle ??= items.whereType<SlideText>().where((t) => t.isTitle).map((t) => t.paragraphs.map((p) => p.text).join(' ').trim()).where((s) => s.isNotEmpty).firstOrNull;

    var notes = '';
    final notesPath = slideRels.values.where((p) => p.contains('notesSlides/')).firstOrNull;
    final notesXml = notesPath == null ? null : text(notesPath);
    if (notesXml != null) {
      final paras = <String>[];
      for (final sp in XmlDocument.parse(notesXml).descendantElements.where((e) => e.name.local == 'sp')) {
        final ph = sp.descendantElements.where((e) => e.name.local == 'ph').firstOrNull;
        if (ph != null && _a(ph, 'type') != 'body') continue;
        for (final p in sp.descendantElements.where((e) => e.name.local == 'p' && e.name.prefix == 'a')) {
          final t = p.descendantElements.where((e) => e.name.local == 't').map((e) => e.innerText).join();
          if (t.trim().isNotEmpty) paras.add(t.trim());
        }
      }
      notes = paras.join('\n');
    }
    slides.add(Slide(items, background: bg, notes: notes));
  }
  return Deck(width, height, slides, deckTitle ?? title);
}

SlideRect? _rectOf(XmlElement shape) {
  final xfrm = shape.descendantElements.where((e) => e.name.local == 'xfrm').firstOrNull;
  final off = _k(xfrm, 'off'), ext = _k(xfrm, 'ext');
  if (off == null || ext == null) return null;
  double v(XmlElement e, String a) => (double.tryParse(_a(e, a) ?? '') ?? 0) / _emuPerPt;
  return SlideRect(v(off, 'x'), v(off, 'y'), v(ext, 'cx'), v(ext, 'cy'));
}

int? _solidFill(XmlElement? props) {
  final fill = _k(props, 'solidFill');
  final rgb = _a(_k(fill, 'srgbClr'), 'val');
  return rgb == null ? null : int.tryParse(rgb, radix: 16);
}

typedef _Media = Uint8List? Function(String? rid);
typedef _Inherit = SlideRect? Function(XmlElement ph);

/// Group transform: child coordinates are mapped from (chOff, chExt) into (off, ext).
class _GroupMap {
  _GroupMap(this.off, this.ext, this.chOff, this.chExt, this.parent);
  final (double, double) off, ext, chOff, chExt;
  final _GroupMap? parent;
  SlideRect map(SlideRect r) {
    final sx = chExt.$1 == 0 ? 1 : ext.$1 / chExt.$1, sy = chExt.$2 == 0 ? 1 : ext.$2 / chExt.$2;
    final out = SlideRect(off.$1 + (r.x - chOff.$1) * sx, off.$2 + (r.y - chOff.$2) * sy, r.w * sx, r.h * sy);
    return parent?.map(out) ?? out;
  }
}

void _walkTree(XmlElement tree, List<SlideItem> out, _Media media, _Inherit inherit, double sw, double sh, _GroupMap? group) {
  SlideRect fit(SlideRect r) => group?.map(r) ?? r;
  for (final el in tree.childElements) {
    switch (el.name.local) {
      case 'sp':
        final txBody = _k(el, 'txBody');
        final ph = el.descendantElements.where((e) => e.name.local == 'ph').firstOrNull;
        var rect = _rectOf(el);
        if (rect == null && ph != null) rect = inherit(ph);
        final type = _a(ph, 'type') ?? '';
        final isTitle = type == 'title' || type == 'ctrTitle';
        rect ??= isTitle ? SlideRect(sw * 0.07, sh * 0.05, sw * 0.86, sh * 0.16) : SlideRect(sw * 0.07, sh * 0.25, sw * 0.86, sh * 0.65);
        final fill = _solidFill(_k(el, 'spPr'));
        final paras = txBody == null ? <SlideParagraph>[] : _paragraphs(txBody, isTitle);
        if (paras.any((p) => p.text.trim().isNotEmpty) || fill != null) {
          out.add(SlideText(fit(rect), paras, isTitle: isTitle, fill: fill));
        }
      case 'pic':
        final blip = el.descendantElements.where((e) => e.name.local == 'blip').firstOrNull;
        final data = media(_a(blip, 'embed'));
        final rect = _rectOf(el);
        if (data != null && rect != null) out.add(SlidePicture(fit(rect), data));
      case 'graphicFrame':
        final tbl = el.descendantElements.where((e) => e.name.local == 'tbl').firstOrNull;
        final rect = _rectOf(el);
        if (tbl != null && rect != null) {
          final rows = [
            for (final tr in _ks(tbl, 'tr'))
              [for (final tc in _ks(tr, 'tc')) tc.descendantElements.where((e) => e.name.local == 't').map((e) => e.innerText).join()]
          ];
          out.add(SlideTable(fit(rect), rows));
        }
      case 'grpSp':
        final xfrm = _k(_k(el, 'grpSpPr'), 'xfrm');
        double v(XmlElement? e, String a) => (double.tryParse(_a(e, a) ?? '') ?? 0) / _emuPerPt;
        final map = xfrm == null
            ? group
            : _GroupMap((v(_k(xfrm, 'off'), 'x'), v(_k(xfrm, 'off'), 'y')), (v(_k(xfrm, 'ext'), 'cx'), v(_k(xfrm, 'ext'), 'cy')),
                (v(_k(xfrm, 'chOff'), 'x'), v(_k(xfrm, 'chOff'), 'y')), (v(_k(xfrm, 'chExt'), 'cx'), v(_k(xfrm, 'chExt'), 'cy')), group);
        _walkTree(el, out, media, inherit, sw, sh, map);
    }
  }
}

List<SlideParagraph> _paragraphs(XmlElement txBody, bool isTitle) {
  final out = <SlideParagraph>[];
  for (final p in _ks(txBody, 'p')) {
    final pPr = _k(p, 'pPr');
    final level = int.tryParse(_a(pPr, 'lvl') ?? '0') ?? 0;
    final buNone = _k(pPr, 'buNone') != null;
    final buChar = _k(pPr, 'buChar') != null || _k(pPr, 'buAutoNum') != null;
    final runs = <SlideRun>[];
    final endSize = double.tryParse(_a(_k(p, 'endParaRPr'), 'sz') ?? '');
    for (final r in p.childElements) {
      if (r.name.local == 'br') {
        runs.add(SlideRun('\n'));
        continue;
      }
      if (r.name.local != 'r' && r.name.local != 'fld') continue;
      final rPr = _k(r, 'rPr');
      final sz = double.tryParse(_a(rPr, 'sz') ?? '') ?? endSize;
      final color = _solidFill(rPr);
      runs.add(SlideRun(
        _k(r, 't')?.innerText ?? '',
        size: sz == null ? null : sz / 100,
        bold: _a(rPr, 'b') == '1' || isTitle,
        italic: _a(rPr, 'i') == '1',
        color: color,
      ));
    }
    out.add(SlideParagraph(runs, level: level, bullet: !isTitle && !buNone && (buChar || runs.isNotEmpty), align: _a(pPr, 'algn') ?? 'l'));
  }
  return out;
}

/// Outline of the slides as a document (titles as headings, text as bullets).
Doc deckToDoc(Deck deck) {
  final blocks = <Block>[];
  for (var i = 0; i < deck.slides.length; i++) {
    final s = deck.slides[i];
    final title = s.items.whereType<SlideText>().where((t) => t.isTitle).map((t) => t.paragraphs.map((p) => p.text).join(' ').trim()).where((t) => t.isNotEmpty).firstOrNull;
    blocks.add(Heading(2, [Run('Slide ${i + 1}${title == null ? '' : ': $title'}')]));
    for (final item in s.items) {
      switch (item) {
        case SlideText(:final paragraphs, :final isTitle):
          if (isTitle) continue;
          for (final p in paragraphs) {
            if (p.text.trim().isEmpty) continue;
            blocks.add(Para([Run(p.text.trim())], listLevel: p.level.clamp(0, 8)));
          }
        case SlideTable(:final rows):
          blocks.add(TableBlock([for (final r in rows) [for (final c in r) [Run(c)]]]));
        case SlidePicture(:final bytes):
          blocks.add(ImageBlock(bytes));
      }
    }
    if (s.notes.isNotEmpty) blocks.add(Para([Run('Notes: ', bold: true), Run(s.notes)], quote: true));
  }
  return Doc(deck.title, blocks);
}
