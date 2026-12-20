import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omni_suite/engine/doc_model.dart';
import 'package:omni_suite/engine/doc_pdf.dart';
import 'package:omni_suite/engine/docx.dart';
import 'package:omni_suite/engine/epub.dart';
import 'package:omni_suite/engine/office_replace.dart';
import 'package:omni_suite/engine/pptx.dart';

const md = '''
# Quarterly Report

Intro with **bold**, *italic* and `code`, plus a [link](https://example.com).

## Numbers

- First point
- Second point
  - Nested point
1. One
2. Two

| Region | Sales |
| --- | --- |
| North | 120 |
| South | 95 |

> A quote worth keeping.

```
print("hi")
```

नमस्ते दुनिया
''';

Uint8List png1x1() => base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

PdfFontBytes fonts() {
  Uint8List f(String n) => File('assets/pdf_fonts/$n').readAsBytesSync();
  return PdfFontBytes(
    regular: f('NotoSans_400Regular.ttf'),
    bold: f('NotoSans_700Bold.ttf'),
    italic: f('NotoSans_400Regular_Italic.ttf'),
    boldItalic: f('NotoSans_700Bold_Italic.ttf'),
    devanagari: f('NotoSansDevanagari_400Regular.ttf'),
    devanagariBold: f('NotoSansDevanagari_700Bold.ttf'),
    mono: File('assets/fonts/FiraCode_400Regular.ttf').readAsBytesSync(),
  );
}

Uint8List zipOf(Map<String, String> files) {
  final a = Archive();
  files.forEach((k, v) {
    final d = utf8.encode(v);
    a.addFile(ArchiveFile(k, d.length, d));
  });
  return ZipEncoder().encodeBytes(a);
}

void main() {
  test('Markdown is read into headings, lists, tables, quotes and code', () {
    final d = readMarkdown(md);
    expect(d.title, 'Quarterly Report');
    expect(d.blocks.whereType<Heading>().map((h) => h.level), [1, 2]);
    final intro = d.blocks[1] as Para;
    expect(intro.runs.where((r) => r.bold).single.text, 'bold');
    expect(intro.runs.where((r) => r.code).single.text, 'code');
    expect(runsText(intro.runs), contains('link (https://example.com)'));
    final lists = d.blocks.whereType<Para>().where((p) => p.listLevel >= 0).toList();
    expect(lists.map((p) => p.listLevel), [0, 0, 1, 0, 0]);
    expect(lists.last.ordered, isTrue);
    final table = d.blocks.whereType<TableBlock>().single;
    expect(table.rows.length, 3);
    expect(d.blocks.whereType<Para>().where((p) => p.quote).length, 1);
    expect(d.blocks.whereType<Para>().where((p) => p.pre).single.runs.single.text, 'print("hi")');
  });

  test('DOCX written and read back keeps the structure', () {
    final d = readMarkdown(md)..blocks.add(ImageBlock(png1x1(), alt: 'dot'));
    final docx = writeDocx(d);
    final back = readDocx(docx);
    expect(back.title, 'Quarterly Report');
    expect(back.blocks.whereType<Heading>().map((h) => runsText(h.runs)), ['Quarterly Report', 'Numbers']);
    final lists = back.blocks.whereType<Para>().where((p) => p.listLevel >= 0).toList();
    expect(lists.length, 5);
    expect(lists[2].listLevel, 1);
    expect(lists[3].ordered, isTrue);
    expect(lists[0].ordered, isFalse);
    final table = back.blocks.whereType<TableBlock>().single;
    expect(runsText(table.rows[1][0]), 'North');
    expect(back.blocks.whereType<ImageBlock>().single.bytes, png1x1());
    expect(back.blocks.whereType<Para>().any((p) => runsText(p.runs).contains('नमस्ते')), isTrue);
    expect((back.blocks[1] as Para).runs.any((r) => r.bold && r.text == 'bold'), isTrue);
  });

  test('EPUB written and read back', () {
    final d = Doc('My Book', [
      Heading(1, [Run('Chapter One')]),
      Para([Run('First chapter text.')]),
      ImageBlock(png1x1(), alt: 'dot'),
      Heading(1, [Run('Chapter Two')]),
      Para([Run('Second chapter text.')]),
    ]);
    final epub = writeEpub(d);
    final zip = ZipDecoder().decodeBytes(epub);
    expect(zip.files.first.name, 'mimetype');
    expect(zip.findFile('OEBPS/nav.xhtml'), isNotNull);
    expect(zip.findFile('OEBPS/chapter002.xhtml'), isNotNull);
    final back = readEpub(epub);
    expect(back.title, 'My Book');
    expect(back.blocks.whereType<Heading>().map((h) => runsText(h.runs)), ['Chapter One', 'Chapter Two']);
    expect(back.blocks.whereType<ImageBlock>().length, 1);
  });

  test('HTML reader handles nested lists, tables and inline styles', () {
    final d = readHtml('<html><head><title>T</title></head><body><h2>Head</h2><p>Hi <b>there</b><br/>line</p>'
        '<ul><li>a<ul><li>b</li></ul></li><li>c</li></ul><table><tr><th>x</th></tr><tr><td>1</td></tr></table></body></html>');
    expect(d.title, 'T');
    final lists = d.blocks.whereType<Para>().where((p) => p.listLevel >= 0).toList();
    expect(lists.map((p) => (runsText(p.runs), p.listLevel)), [('a', 0), ('b', 1), ('c', 0)]);
    expect(d.blocks.whereType<TableBlock>().single.header, isTrue);
  });

  test('PDF text is rebuilt into paragraphs', () {
    final d = readPdfText(['This is a long line of text that keeps going on\nand continues here to the end.\nShort.\n\nNew para-\ngraph here.']);
    expect(d.blocks.map(blockText).toList(), ['This is a long line of text that keeps going on and continues here to the end. Short.', 'New paragraph here.']);
  });

  test('writers produce Markdown, HTML and text', () {
    final d = readMarkdown(md);
    expect(toMarkdown(d), contains('| North | 120 |'));
    expect(toMarkdown(d), contains('  - Nested point'));
    expect(toHtml(d), contains('<ol>'));
    expect(toPlainText(d), contains('• First point'));
  });

  test('document and slides render to PDF', () async {
    final pdf = await docToPdf(readMarkdown(md)..blocks.add(ImageBlock(png1x1())), fonts());
    expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
    final deck = Deck(720, 405, [
      Slide([
        SlideText(const SlideRect(40, 20, 640, 80), [SlideParagraph([SlideRun('Title', size: 36)])], isTitle: true),
        SlideText(const SlideRect(40, 120, 640, 240), [SlideParagraph([SlideRun('Point')], bullet: true)]),
        SlidePicture(const SlideRect(600, 300, 50, 50), png1x1()),
      ])
    ], 'Deck');
    final slides = await deckToPdf(deck, fonts());
    expect(String.fromCharCodes(slides.sublist(0, 5)), '%PDF-');
  });

  test('PPTX slides are read with positions, sizes and notes', () {
    const ns = 'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"';
    final pptx = zipOf({
      'ppt/presentation.xml': '<p:presentation $ns><p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/></p:presentation>',
      'ppt/_rels/presentation.xml.rels': '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId2" Type="x" Target="slides/slide1.xml"/></Relationships>',
      'ppt/slides/slide1.xml': '<p:sld $ns><p:cSld><p:spTree>'
          '<p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="12700" y="25400"/><a:ext cx="127000" cy="254000"/></a:xfrm></p:spPr>'
          '<p:txBody><a:p><a:r><a:rPr sz="4000"/><a:t>Hello deck</a:t></a:r></a:p></p:txBody></p:sp>'
          '<p:sp><p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="12700" cy="12700"/></a:xfrm></p:spPr><p:txBody><a:p><a:pPr lvl="1"/><a:r><a:t>Sub point</a:t></a:r></a:p></p:txBody></p:sp>'
          '</p:spTree></p:cSld></p:sld>',
      'ppt/slides/_rels/slide1.xml.rels': '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rN" Type="x" Target="../notesSlides/notesSlide1.xml"/></Relationships>',
      'ppt/notesSlides/notesSlide1.xml': '<p:notes $ns><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type="body"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Speaker note</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>',
    });
    final deck = readPptx(pptx);
    expect(deck.width, 960);
    expect(deck.height, 540);
    expect(deck.title, 'Hello deck');
    final title = deck.slides.single.items.whereType<SlideText>().first;
    expect(title.rect.x, 1);
    expect(title.rect.h, 20);
    expect(title.paragraphs.single.runs.single.size, 40);
    expect(deck.slides.single.notes, 'Speaker note');
    final outline = deckToDoc(deck);
    expect(runsText((outline.blocks.first as Heading).runs), 'Slide 1: Hello deck');
    expect((outline.blocks[1] as Para).listLevel, 1);
  });

  test('find and replace works across formatting runs in Word files', () {
    final docx = zipOf({
      '[Content_Types].xml': '<Types/>',
      'word/document.xml': '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
          '<w:p><w:r><w:t>Hello Wor</w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>ld, world!</w:t></w:r></w:p></w:body></w:document>',
    });
    final r = replaceInOffice(ReplaceRequest('a.docx', docx, [ReplaceRule('world', 'Earth')], wholeWord: true));
    expect(r.count, 2);
    final xml = utf8.decode(ZipDecoder().decodeBytes(r.bytes).findFile('word/document.xml')!.content);
    expect(xml, contains('Hello Earth'));
    expect(xml, contains(', Earth!'));
    final cased = replaceInOffice(ReplaceRequest('a.docx', docx, [ReplaceRule('world', 'X')], matchCase: true));
    expect(cased.count, 1);
  });

  test('find and replace in Excel shared strings and PowerPoint slides', () {
    final xlsx = zipOf({'xl/sharedStrings.xml': '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>Patna office</t></si><si><r><t>Pat</t></r><r><t>na</t></r></si></sst>'});
    expect(replaceInOffice(ReplaceRequest('b.xlsx', xlsx, [ReplaceRule('Patna', 'Gaya')])).count, 2);
    final pptx = zipOf({'ppt/slides/slide1.xml': '<p:sld xmlns:p="p" xmlns:a="a"><a:p><a:r><a:t>Q1 plan</a:t></a:r></a:p></p:sld>'});
    expect(replaceInOffice(ReplaceRequest('c.pptx', pptx, [ReplaceRule('Q1', 'Q2')])).count, 1);
  });
}
