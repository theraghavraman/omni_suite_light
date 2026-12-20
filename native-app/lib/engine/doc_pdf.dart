// Draws documents, slides and tables into PDF with the pdf package.
// Fonts are passed in as bytes so this runs inside a background isolate.
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'doc_model.dart';
import 'pptx.dart';

class PdfFontBytes {
  PdfFontBytes({required this.regular, required this.bold, required this.italic, required this.boldItalic, required this.devanagari, required this.devanagariBold, required this.mono});
  final Uint8List regular, bold, italic, boldItalic, devanagari, devanagariBold, mono;
}

class _Fonts {
  _Fonts(PdfFontBytes b)
      : regular = pw.Font.ttf(b.regular.buffer.asByteData()),
        bold = pw.Font.ttf(b.bold.buffer.asByteData()),
        italic = pw.Font.ttf(b.italic.buffer.asByteData()),
        boldItalic = pw.Font.ttf(b.boldItalic.buffer.asByteData()),
        deva = pw.Font.ttf(b.devanagari.buffer.asByteData()),
        devaBold = pw.Font.ttf(b.devanagariBold.buffer.asByteData()),
        mono = pw.Font.ttf(b.mono.buffer.asByteData());
  final pw.Font regular, bold, italic, boldItalic, deva, devaBold, mono;

  pw.ThemeData get theme => pw.ThemeData.withFont(base: regular, bold: bold, italic: italic, boldItalic: boldItalic, fontFallback: [deva, devaBold]);

  pw.TextStyle style(Run r, double size, {PdfColor color = const PdfColor.fromInt(0xFF0F1D2B)}) {
    final font = r.code ? mono : (r.bold && r.italic ? boldItalic : (r.bold ? bold : (r.italic ? italic : regular)));
    return pw.TextStyle(
      font: font,
      fontSize: r.code ? size * 0.9 : size,
      color: color,
      decoration: r.underline ? pw.TextDecoration.underline : null,
      background: r.code ? const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF6F8F9)) : null,
      fontFallback: [r.bold ? devaBold : deva],
    );
  }
}

const _ink = PdfColor.fromInt(0xFF0F1D2B);
const _accent = PdfColor.fromInt(0xFF0B7A82);
const _line = PdfColor.fromInt(0xFFC9D2D9);
const _soft = PdfColor.fromInt(0xFFE2F3F2);
const _inset = PdfColor.fromInt(0xFFF6F8F9);

pw.Widget _rich(_Fonts f, List<Run> runs, double size, {PdfColor color = _ink, pw.TextAlign align = pw.TextAlign.left}) {
  return pw.RichText(
    textAlign: align,
    text: pw.TextSpan(children: [for (final r in runs) pw.TextSpan(text: r.text, style: f.style(r, size, color: color))]),
  );
}

pw.ImageProvider? _image(Uint8List bytes) {
  try {
    return pw.MemoryImage(bytes);
  } catch (_) {
    return null;
  }
}

Future<Uint8List> docToPdf(Doc d, PdfFontBytes fontBytes, {PdfPageFormat format = PdfPageFormat.a4}) async {
  final f = _Fonts(fontBytes);
  final pdf = pw.Document(title: d.title, creator: 'Omni Suite', theme: f.theme);
  final widgets = <pw.Widget>[];
  final counters = <int, int>{};
  const sizes = {1: 22.0, 2: 17.0, 3: 14.5, 4: 13.0, 5: 12.0, 6: 11.0};
  for (final block in d.blocks) {
    if (block is! Para || block.listLevel < 0) counters.clear();
    switch (block) {
      case Heading(:final level, :final runs):
        widgets.add(pw.Padding(
          padding: pw.EdgeInsets.only(top: level <= 2 ? 14 : 10, bottom: 6),
          child: _rich(f, runs.map((r) => Run(r.text, bold: true, italic: r.italic, underline: r.underline, code: r.code)).toList(), sizes[level]!, color: level == 1 ? _ink : _accent),
        ));
      case Para(:final runs, :final listLevel, :final ordered, :final quote, :final pre):
        if (pre) {
          widgets.add(pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(8),
            margin: const pw.EdgeInsets.only(bottom: 8),
            decoration: const pw.BoxDecoration(color: _inset),
            child: pw.Text(runsText(runs), style: pw.TextStyle(font: f.mono, fontSize: 9, lineSpacing: 2)),
          ));
        } else if (listLevel >= 0) {
          final n = (counters[listLevel] ?? 0) + 1;
          counters[listLevel] = n;
          counters.removeWhere((k, _) => k > listLevel);
          const bullets = ['•', '–', '·'];
          widgets.add(pw.Padding(
            padding: pw.EdgeInsets.only(left: 14.0 + 16 * listLevel, bottom: 3),
            child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.SizedBox(width: 16, child: pw.Text(ordered ? '$n.' : bullets[listLevel % 3], style: pw.TextStyle(font: f.regular, fontSize: 10.5))),
              pw.Expanded(child: _rich(f, runs, 10.5)),
            ]),
          ));
        } else if (quote) {
          widgets.add(pw.Container(
            padding: const pw.EdgeInsets.only(left: 10, top: 2, bottom: 2),
            margin: const pw.EdgeInsets.only(bottom: 8),
            decoration: const pw.BoxDecoration(border: pw.Border(left: pw.BorderSide(color: _accent, width: 2))),
            child: _rich(f, runs.map((r) => Run(r.text, bold: r.bold, italic: true, underline: r.underline, code: r.code)).toList(), 10.5, color: const PdfColor.fromInt(0xFF3A4957)),
          ));
        } else {
          widgets.add(pw.Padding(padding: const pw.EdgeInsets.only(bottom: 7), child: _rich(f, runs, 10.5)));
        }
      case TableBlock(:final rows, :final header):
        if (rows.isEmpty) break;
        final cols = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
        final size = cols > 8 ? 7.0 : (cols > 5 ? 8.5 : 10.0);
        widgets.add(pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 10, top: 2),
          child: pw.Table(
            border: pw.TableBorder.all(color: _line, width: 0.6),
            children: [
              for (var i = 0; i < rows.length; i++)
                pw.TableRow(
                  decoration: header && i == 0 ? const pw.BoxDecoration(color: _soft) : null,
                  repeat: header && i == 0,
                  children: [
                    for (var c = 0; c < cols; c++)
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                        child: _rich(f, c < rows[i].length ? (header && i == 0 ? rows[i][c].map((r) => Run(r.text, bold: true)).toList() : rows[i][c]) : [Run('')], size),
                      ),
                  ],
                ),
            ],
          ),
        ));
      case ImageBlock(:final bytes, :final widthPt, :final heightPt):
        final img = _image(bytes);
        if (img == null) break;
        final maxW = format.availableWidth - 72;
        final maxH = format.availableHeight - 120;
        var w = widthPt ?? maxW, h = heightPt ?? maxH;
        if (w > maxW) {
          h = h * maxW / w;
          w = maxW;
        }
        if (h > maxH) {
          w = w * maxH / h;
          h = maxH;
        }
        widgets.add(pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 6),
          child: pw.Center(child: pw.Image(img, width: widthPt == null ? null : w, height: heightPt == null ? null : h, fit: pw.BoxFit.contain)),
        ));
      case PageBreak():
        widgets.add(pw.NewPage());
    }
  }
  if (widgets.isEmpty) widgets.add(pw.Text(' '));
  pdf.addPage(pw.MultiPage(
    pageFormat: format.copyWith(marginLeft: 56, marginRight: 56, marginTop: 56, marginBottom: 56),
    maxPages: 5000,
    footer: (ctx) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}', style: pw.TextStyle(font: f.regular, fontSize: 8, color: const PdfColor.fromInt(0xFF687685))),
    ),
    build: (_) => widgets,
  ));
  return pdf.save();
}

Future<Uint8List> deckToPdf(Deck deck, PdfFontBytes fontBytes) async {
  final f = _Fonts(fontBytes);
  final pdf = pw.Document(title: deck.title, creator: 'Omni Suite', theme: f.theme);
  final format = PdfPageFormat(deck.width, deck.height, marginAll: 0);
  for (final slide in deck.slides) {
    pdf.addPage(pw.Page(
      pageFormat: format,
      build: (_) => pw.Container(
        color: slide.background == null ? PdfColors.white : PdfColor.fromInt(0xFF000000 | slide.background!),
        child: pw.Stack(children: [
          for (final item in slide.items)
            pw.Positioned(
              left: item.rect.x,
              top: item.rect.y,
              child: pw.SizedBox(width: item.rect.w, height: item.rect.h, child: _slideItem(f, item)),
            ),
        ]),
      ),
    ));
  }
  if (deck.slides.isEmpty) pdf.addPage(pw.Page(pageFormat: format, build: (_) => pw.SizedBox()));
  return pdf.save();
}

pw.Widget _slideItem(_Fonts f, SlideItem item) {
  switch (item) {
    case SlidePicture(:final bytes):
      final img = _image(bytes);
      return img == null ? pw.SizedBox() : pw.Image(img, fit: pw.BoxFit.fill);
    case SlideTable(:final rows):
      return pw.Table(
        border: pw.TableBorder.all(color: _line, width: 0.6),
        children: [
          for (final r in rows)
            pw.TableRow(children: [for (final c in r) pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text(c, style: pw.TextStyle(font: f.regular, fontSize: 10)))])
        ],
      );
    case SlideText(:final paragraphs, :final isTitle, :final fill):
      final children = <pw.Widget>[];
      for (final p in paragraphs) {
        final size = p.runs.map((r) => r.size).whereType<double>().fold<double>(0, (a, b) => a > b ? a : b);
        final pSize = size > 0 ? size : (isTitle ? 32.0 : 18.0);
        final align = switch (p.align) { 'ctr' => pw.TextAlign.center, 'r' => pw.TextAlign.right, _ => pw.TextAlign.left };
        final spans = [
          for (final r in p.runs)
            pw.TextSpan(
              text: r.text,
              style: f.style(Run(r.text, bold: r.bold, italic: r.italic), r.size ?? pSize, color: r.color == null ? _ink : PdfColor.fromInt(0xFF000000 | r.color!)),
            )
        ];
        if (p.text.trim().isEmpty) {
          children.add(pw.SizedBox(height: pSize * 0.6));
          continue;
        }
        children.add(pw.Padding(
          padding: pw.EdgeInsets.only(left: p.level * 18.0, bottom: pSize * 0.25),
          child: p.bullet
              ? pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text('•  ', style: pw.TextStyle(font: f.regular, fontSize: pSize)),
                  pw.Expanded(child: pw.RichText(textAlign: align, text: pw.TextSpan(children: spans))),
                ])
              : pw.RichText(textAlign: align, text: pw.TextSpan(children: spans)),
        ));
      }
      return pw.Container(
        color: fill == null ? null : PdfColor.fromInt(0xFF000000 | fill),
        padding: const pw.EdgeInsets.all(6),
        child: pw.FittedBox(
          fit: pw.BoxFit.scaleDown,
          alignment: isTitle ? pw.Alignment.centerLeft : pw.Alignment.topLeft,
          child: pw.SizedBox(width: item.rect.w - 12, child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: children)),
        ),
      );
  }
}
