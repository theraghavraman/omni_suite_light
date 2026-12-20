import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/background.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdfrx/pdfrx.dart';

import '../core/io.dart';
import '../core/widgets.dart';
import '../engine/data_engine.dart' as data;
import '../engine/doc_model.dart';
import '../engine/doc_pdf.dart';
import '../engine/docx.dart';
import '../engine/epub.dart';
import '../engine/office_replace.dart';
import '../engine/pptx.dart';
import '../theme.dart';

// ------------------------------------------------------------ shared helpers

PdfFontBytes? _fontCache;

Future<PdfFontBytes> loadPdfFonts() async {
  if (_fontCache != null) return _fontCache!;
  Future<Uint8List> f(String path) async => (await rootBundle.load(path)).buffer.asUint8List();
  return _fontCache = PdfFontBytes(
    regular: await f('assets/pdf_fonts/NotoSans_400Regular.ttf'),
    bold: await f('assets/pdf_fonts/NotoSans_700Bold.ttf'),
    italic: await f('assets/pdf_fonts/NotoSans_400Regular_Italic.ttf'),
    boldItalic: await f('assets/pdf_fonts/NotoSans_700Bold_Italic.ttf'),
    devanagari: await f('assets/pdf_fonts/NotoSansDevanagari_400Regular.ttf'),
    devanagariBold: await f('assets/pdf_fonts/NotoSansDevanagari_700Bold.ttf'),
    mono: await f('assets/fonts/FiraCode_400Regular.ttf'),
  );
}

const documentInputs = ['docx', 'md', 'markdown', 'txt', 'text', 'html', 'htm', 'xhtml', 'epub', 'pdf', 'pptx'];

enum DocOutput {
  pdf('pdf', 'PDF'),
  docx('docx', 'Word (DOCX)'),
  epub('epub', 'EPUB ebook'),
  md('md', 'Markdown'),
  html('html', 'Web page (HTML)'),
  txt('txt', 'Plain text');

  const DocOutput(this.ext, this.label);
  final String ext;
  final String label;
}

/// Reads any supported document into the shared model.
Future<Doc> loadDocument(InputFile f) async {
  final bytes = await f.bytes();
  final title = f.stem;
  switch (f.ext) {
    case 'pdf':
      await pdfrxFlutterInitialize();
      final doc = await PdfDocument.openData(bytes, sourceName: f.name);
      try {
        final pages = <String>[];
        for (final page in doc.pages) {
          pages.add((await page.loadText())?.fullText ?? '');
        }
        if (pages.every((p) => p.trim().isEmpty)) {
          throw FormatException('${f.name} has no text layer (it is probably scanned). Use PDF to Images, then Image to Text.');
        }
        return await Isolate.run(() => readPdfText(pages, title: title));
      } finally {
        await doc.dispose();
      }
    case 'docx':
      return Isolate.run(() => readDocx(bytes, title: title));
    case 'epub':
      return Isolate.run(() => readEpub(bytes, title: title));
    case 'pptx':
      return Isolate.run(() => deckToDoc(readPptx(bytes, title: title)));
    case 'html' || 'htm' || 'xhtml':
      return Isolate.run(() => readHtml(utf8.decode(bytes, allowMalformed: true), title: title));
    case 'md' || 'markdown':
      return Isolate.run(() => readMarkdown(utf8.decode(bytes, allowMalformed: true), title: title));
    default:
      return Isolate.run(() => readPlainText(utf8.decode(bytes, allowMalformed: true), title: title));
  }
}

Future<List<int>> writeDocument(Doc d, DocOutput out) async {
  switch (out) {
    case DocOutput.pdf:
      final fonts = await loadPdfFonts();
      return Isolate.run(() => docToPdf(d, fonts));
    case DocOutput.docx:
      return Isolate.run(() => writeDocx(d));
    case DocOutput.epub:
      return Isolate.run(() => writeEpub(d));
    case DocOutput.md:
      return utf8.encode(toMarkdown(d));
    case DocOutput.html:
      return utf8.encode(toHtml(d));
    case DocOutput.txt:
      return utf8.encode(toPlainText(d));
  }
}

Deck _readDeck((Uint8List, String) a) => readPptx(a.$1, title: a.$2);
Future<Uint8List> _deckPdf((Deck, PdfFontBytes) a) => deckToPdf(a.$1, a.$2);
Uint8List _deckDocx(Deck d) => writeDocx(deckToDoc(d));
Future<Uint8List> _tablePdf((Uint8List, String, String, PdfFontBytes, PdfPageFormat) a) {
  final (bytes, ext, stem, fonts, format) = a;
  final t = data.readTable(bytes, ext);
  final rows = <List<List<Run>>>[
    [for (final c in t.columns) [Run(c)]],
    for (final r in t.rows) [for (final c in t.columns) [Run(data.cellText(r[c]))]],
  ];
  return docToPdf(Doc(stem, [Heading(2, [Run(stem)]), TableBlock(rows)]), fonts, format: format);
}

// ------------------------------------------------------------ document converter

class DocumentConvertTool extends StatefulWidget {
  const DocumentConvertTool({
    super.key,
    this.title = 'Document Converter',
    this.description = 'Convert between Word, PDF, EPUB, Markdown, web pages and plain text. Headings, lists, tables and pictures are kept.',
    this.inputs = documentInputs,
    this.hint = 'DOCX, PDF, EPUB, Markdown, HTML, TXT or PPTX',
    this.initialOutput = DocOutput.pdf,
  });
  final String title, description, hint;
  final List<String> inputs;
  final DocOutput initialOutput;

  @override
  State<DocumentConvertTool> createState() => _DocumentConvertToolState();
}

class _DocumentConvertToolState extends State<DocumentConvertTool> with ToolRunner {
  final files = <InputFile>[];
  late DocOutput output = widget.initialOutput;
  String summary = '';

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: widget.title,
      description: widget.description,
      children: [
        FilePickArea(files: files, hint: widget.hint, onPick: () async {
          try {
            final p = await pickInputs(extensions: widget.inputs);
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Convert to',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<DocOutput>(label: 'Format', options: {for (final o in DocOutput.values) o: o.label}, value: output, onChanged: (v) => setState(() => output = v)),
            if (output == DocOutput.pdf || output == DocOutput.docx)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('Hindi text is kept, but some joined Devanagari letters may look separated in PDF output.', style: TextStyle(color: OmniColors.muted, fontSize: 13)),
              ),
            RunBar(label: 'Convert', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took, extra: summary.isEmpty ? null : Text(summary, style: const TextStyle(color: OmniColors.ink2))),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final notes = <String>[];
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          setProgress('Reading ${f.name} (${i + 1} of ${files.length})');
          final doc = await loadDocument(f);
          setProgress('Writing ${output.label} for ${f.name}');
          final bytes = await writeDocument(doc, output);
          await out.add('${f.stem}.${output.ext}', bytes);
          notes.add('${f.name}: ${doc.wordCount} words, ${doc.blocks.whereType<Heading>().length} headings, '
              '${doc.blocks.whereType<TableBlock>().length} tables, ${doc.blocks.whereType<ImageBlock>().length} pictures');
        }
        summary = notes.join('\n');
      });
}

// ------------------------------------------------------------ slides

class SlidesTool extends StatefulWidget {
  const SlidesTool({super.key});
  @override
  State<SlidesTool> createState() => _SlidesToolState();
}

enum SlidesOutput { pdf, outline, docx, notes }

class _SlidesToolState extends State<SlidesTool> with ToolRunner {
  final files = <InputFile>[];
  SlidesOutput output = SlidesOutput.pdf;

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Slides to PDF & Outline',
      description: 'Turn PowerPoint slides into a PDF with one page per slide, or pull out the text as an outline. Text, pictures, tables and speaker notes are read; animations and charts are not.',
      children: [
        FilePickArea(files: files, hint: 'PowerPoint PPTX files', onPick: () async {
          try {
            final p = await pickInputs(extensions: const ['pptx', 'pptm', 'ppsx']);
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Output',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<SlidesOutput>(
              label: 'Make',
              options: const {SlidesOutput.pdf: 'PDF of the slides', SlidesOutput.outline: 'Outline (Markdown)', SlidesOutput.docx: 'Outline (Word)', SlidesOutput.notes: 'Text with speaker notes'},
              value: output,
              onChanged: (v) => setState(() => output = v),
            ),
            RunBar(label: 'Convert', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final fonts = await loadPdfFonts();
        for (final f in files) {
          setProgress('Reading ${f.name}');
          final bytes = await f.bytes();
          final stem = f.stem;
          final deck = await inBackground(_readDeck, (bytes, stem));
          setProgress('Writing ${deck.slides.length} slides from ${f.name}');
          switch (output) {
            case SlidesOutput.pdf:
              await out.add('${f.stem}.pdf', await inBackground(_deckPdf, (deck, fonts)));
            case SlidesOutput.outline:
              await out.add('${f.stem}.md', utf8.encode(toMarkdown(deckToDoc(deck))));
            case SlidesOutput.docx:
              await out.add('${f.stem}.docx', await inBackground(_deckDocx, deck));
            case SlidesOutput.notes:
              await out.add('${f.stem}.txt', utf8.encode(toPlainText(deckToDoc(deck))));
          }
        }
      });
}

// ------------------------------------------------------------ spreadsheet to PDF

class SpreadsheetPdfTool extends StatefulWidget {
  const SpreadsheetPdfTool({super.key});
  @override
  State<SpreadsheetPdfTool> createState() => _SpreadsheetPdfToolState();
}

class _SpreadsheetPdfToolState extends State<SpreadsheetPdfTool> with ToolRunner {
  final files = <InputFile>[];
  bool landscape = true;

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Spreadsheet to PDF',
      description: 'Print Excel sheets, CSV and JSON tables into a tidy PDF table. The header row repeats on every page.',
      children: [
        FilePickArea(files: files, hint: 'XLSX, CSV, TSV, JSON or YAML', onPick: () async {
          try {
            final p = await pickInputs(extensions: const ['xlsx', 'csv', 'tsv', 'json', 'jsonl', 'yaml', 'yml', 'xml']);
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Page',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<bool>(label: 'Orientation', options: const {true: 'Landscape', false: 'Portrait'}, value: landscape, onChanged: (v) => setState(() => landscape = v)),
            RunBar(label: 'Create PDF', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final fonts = await loadPdfFonts();
        final format = landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
        for (final f in files) {
          setProgress('Reading ${f.name}');
          final bytes = await f.bytes();
          final ext = f.ext, stem = f.stem;
          final pdfBytes = await inBackground(_tablePdf, (bytes, ext, stem, fonts, format));
          await out.add('${f.stem}.pdf', pdfBytes);
        }
      });
}

// ------------------------------------------------------------ find and replace

class FindReplaceTool extends StatefulWidget {
  const FindReplaceTool({super.key});
  @override
  State<FindReplaceTool> createState() => _FindReplaceToolState();
}

class _FindReplaceToolState extends State<FindReplaceTool> with ToolRunner {
  final files = <InputFile>[];
  final rules = <(TextEditingController, TextEditingController)>[(TextEditingController(), TextEditingController())];
  bool matchCase = false, wholeWord = false;
  String summary = '';

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Find & Replace in Office Files',
      description: 'Replace words in Word, PowerPoint and Excel files without opening them. Formatting stays as it was. Add several pairs to replace many things in one go.',
      children: [
        FilePickArea(files: files, hint: 'DOCX, PPTX or XLSX files', onPick: () async {
          try {
            final p = await pickInputs(extensions: replaceExtensions);
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Replace',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < rules.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  Expanded(child: TextField(controller: rules[i].$1, decoration: const InputDecoration(labelText: 'Find'))),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward_rounded, color: OmniColors.muted)),
                  Expanded(child: TextField(controller: rules[i].$2, decoration: const InputDecoration(labelText: 'Replace with'))),
                  if (rules.length > 1) IconButton(onPressed: () => setState(() => rules.removeAt(i)), icon: const Icon(Icons.close_rounded)),
                ]),
              ),
            TextButton.icon(onPressed: () => setState(() => rules.add((TextEditingController(), TextEditingController()))), icon: const Icon(Icons.add_rounded), label: const Text('Add another pair')),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Match upper and lower case'), value: matchCase, onChanged: (v) => setState(() => matchCase = v)),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Whole words only'), value: wholeWord, onChanged: (v) => setState(() => wholeWord = v)),
            const SizedBox(height: 6),
            RunBar(label: 'Replace', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took, extra: Text(summary, style: const TextStyle(color: OmniColors.ink2))),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final pairs = rules.map((r) => ReplaceRule(r.$1.text, r.$2.text)).where((r) => r.find.isNotEmpty).toList();
        if (pairs.isEmpty) throw const FormatException('Type the text to find.');
        final lines = <String>[];
        for (final f in files) {
          setProgress('Replacing in ${f.name}');
          final req = ReplaceRequest(f.name, await f.bytes(), pairs, matchCase: matchCase, wholeWord: wholeWord);
          final result = await inBackground(replaceInOffice, req);
          await out.add('${f.stem}_edited.${f.ext}', result.bytes);
          lines.add('${f.name}: ${result.count} replacement${result.count == 1 ? '' : 's'}');
        }
        summary = lines.join('\n');
      });
}
