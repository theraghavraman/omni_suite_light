import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../core/imaging.dart';
import '../core/io.dart';
import '../core/widgets.dart';
import '../engine/ranges.dart';

// PDFs are opened and drawn by PDFium, a native C++ engine, on its own thread.

Future<PdfDocument> _open(InputFile f) async {
  await pdfrxFlutterInitialize();
  try {
    return await PdfDocument.openData(await f.bytes(), sourceName: f.name);
  } catch (e) {
    throw FormatException('${f.name} could not be opened as a PDF. It may be damaged or password protected.');
  }
}

Future<List<InputFile>> _pickPdfs({bool multiple = true}) => pickInputs(extensions: const ['pdf'], multiple: multiple);

// ------------------------------------------------------------ PDF to images

class PdfToImagesTool extends StatefulWidget {
  const PdfToImagesTool({super.key});
  @override
  State<PdfToImagesTool> createState() => _PdfToImagesToolState();
}

class _PdfToImagesToolState extends State<PdfToImagesTool> with ToolRunner {
  final files = <InputFile>[];
  ImgFormat format = ImgFormat.png;
  int dpi = 150;
  int quality = 90;
  final pages = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final formats = {for (final f in ImgFormat.usable.where((f) => f != ImgFormat.gif && f != ImgFormat.bmp)) f: f.label};
    return ToolPage(
      title: 'PDF to Images',
      description: 'Turn PDF pages into JPG, PNG, WebP, HEIC or TIFF images at the resolution you choose.',
      children: [
        FilePickArea(files: files, hint: 'One or more PDF files', onPick: () async {
          try {
            final p = await _pickPdfs();
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Options',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<ImgFormat>(label: 'Image format', options: formats, value: format, onChanged: (v) => setState(() => format = v)),
            ChoiceRow<int>(label: 'Resolution', options: const {72: '72 DPI (screen)', 150: '150 DPI', 220: '220 DPI', 300: '300 DPI (print)'}, value: dpi, onChanged: (v) => setState(() => dpi = v)),
            if (format.lossy) LabeledSlider(label: 'Quality', value: quality.toDouble(), min: 40, max: 100, divisions: 60, onChanged: (v) => setState(() => quality = v.round())),
            TextField(controller: pages, decoration: const InputDecoration(labelText: 'Pages (leave empty for all)', hintText: 'For example 1-3, 7, 10-')),
            const SizedBox(height: 14),
            RunBar(label: 'Convert pages', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        for (final f in files) {
          final doc = await _open(f);
          try {
            final list = parsePageList(pages.text, doc.pages.length);
            final digits = math.max(3, doc.pages.length.toString().length);
            for (var i = 0; i < list.length; i++) {
              setProgress('${f.name}: page ${list[i]} (${i + 1} of ${list.length})');
              final page = doc.pages[list[i] - 1];
              final scale = dpi / 72.0;
              var w = (page.width * scale).round(), h = (page.height * scale).round();
              const maxSide = 12000;
              if (math.max(w, h) > maxSide) {
                final k = maxSide / math.max(w, h);
                w = (w * k).round();
                h = (h * k).round();
              }
              final rendered = await page.render(width: w, height: h, fullWidth: w.toDouble(), fullHeight: h.toDouble(), backgroundColor: 0xFFFFFFFF);
              if (rendered == null) throw FormatException('Page ${list[i]} of ${f.name} could not be drawn.');
              final image = await rendered.createImage();
              rendered.dispose();
              final bytes = await encodeImage(image, format, quality: quality);
              image.dispose();
              await out.add('${f.stem}_p${list[i].toString().padLeft(digits, '0')}.${format.ext}', bytes);
            }
          } finally {
            await doc.dispose();
          }
        }
      });
}

// ------------------------------------------------------------ merge

class MergePdfTool extends StatefulWidget {
  const MergePdfTool({super.key});
  @override
  State<MergePdfTool> createState() => _MergePdfToolState();
}

class _MergePdfToolState extends State<MergePdfTool> with ToolRunner {
  final files = <InputFile>[];
  final name = TextEditingController(text: 'merged');

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Merge PDFs',
      description: 'Join several PDFs into one. Drag the handles to set the order.',
      children: [
        FilePickArea(
          files: files,
          hint: 'Two or more PDF files',
          reorderable: true,
          onReorder: (a, b) => setState(() => files.insert(b, files.removeAt(a))),
          onPick: () async {
            try {
              final p = await _pickPdfs();
              setState(() => files.addAll(p));
            } catch (e) {
              showError(e);
            }
          },
          onRemove: (i) => setState(() => files.removeAt(i)),
        ),
        SectionCard(
          title: 'Output',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'File name', suffixText: '.pdf')),
            const SizedBox(height: 14),
            RunBar(label: 'Merge', onRun: _go, busy: busy, progress: progress, enabled: files.length >= 2),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        await pdfrxFlutterInitialize();
        final docs = <PdfDocument>[];
        try {
          for (final f in files) {
            setProgress('Opening ${f.name}');
            docs.add(await _open(f));
          }
          setProgress('Joining ${docs.fold<int>(0, (a, d) => a + d.pages.length)} pages');
          final merged = await PdfDocument.createNew(sourceName: 'merged.pdf');
          try {
            merged.pages = [for (final d in docs) ...d.pages];
            final bytes = await merged.encodePdf();
            final base = name.text.trim().isEmpty ? 'merged' : name.text.trim();
            await out.add('$base.pdf', bytes);
          } finally {
            await merged.dispose();
          }
        } finally {
          for (final d in docs) {
            await d.dispose();
          }
        }
      });
}

// ------------------------------------------------------------ split / extract

enum SplitMode { everyPage, ranges, extract }

class SplitPdfTool extends StatefulWidget {
  const SplitPdfTool({super.key});
  @override
  State<SplitPdfTool> createState() => _SplitPdfToolState();
}

class _SplitPdfToolState extends State<SplitPdfTool> with ToolRunner {
  final files = <InputFile>[];
  SplitMode mode = SplitMode.everyPage;
  final ranges = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Split & Extract Pages',
      description: 'Split a PDF into single pages or page ranges, or pull chosen pages into a new PDF.',
      children: [
        FilePickArea(
          files: files,
          multiple: false,
          hint: 'One PDF file',
          onPick: () async {
            try {
              final p = await _pickPdfs(multiple: false);
              setState(() => files
                ..clear()
                ..addAll(p));
            } catch (e) {
              showError(e);
            }
          },
          onRemove: (i) => setState(() => files.removeAt(i)),
        ),
        SectionCard(
          title: 'How to split',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<SplitMode>(
              label: 'Mode',
              options: const {SplitMode.everyPage: 'Every page on its own', SplitMode.ranges: 'One PDF per range', SplitMode.extract: 'Chosen pages into one PDF'},
              value: mode,
              onChanged: (v) => setState(() => mode = v),
            ),
            if (mode != SplitMode.everyPage)
              TextField(controller: ranges, decoration: const InputDecoration(labelText: 'Pages', hintText: 'For example 1-3, 5, 8-')),
            const SizedBox(height: 14),
            RunBar(label: 'Split', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final f = files.single;
        final doc = await _open(f);
        try {
          final n = doc.pages.length;
          if (mode != SplitMode.everyPage && ranges.text.trim().isEmpty) throw const FormatException('Type the pages to use, for example 1-3, 5.');
          final List<List<int>> groups = switch (mode) {
            SplitMode.everyPage => [for (var p = 1; p <= n; p++) [p]],
            SplitMode.ranges => parsePageGroups(ranges.text, n),
            SplitMode.extract => [parsePageList(ranges.text, n)],
          };
          final digits = math.max(3, n.toString().length);
          for (var i = 0; i < groups.length; i++) {
            final g = groups[i];
            setProgress('Writing part ${i + 1} of ${groups.length}');
            final part = await PdfDocument.createNew(sourceName: 'part.pdf');
            try {
              part.pages = [for (final p in g) doc.pages[p - 1]];
              final bytes = await part.encodePdf();
              String pad(int p) => p.toString().padLeft(digits, '0');
              final label = switch (mode) {
                SplitMode.everyPage => 'p${pad(g.first)}',
                SplitMode.ranges => g.length == 1 ? 'p${pad(g.first)}' : 'p${pad(g.first)}-${pad(g.last)}',
                SplitMode.extract => 'extract',
              };
              await out.add('${f.stem}_$label.pdf', bytes);
            } finally {
              await part.dispose();
            }
          }
        } finally {
          await doc.dispose();
        }
      });
}

// ------------------------------------------------------------ rotate

class RotatePdfTool extends StatefulWidget {
  const RotatePdfTool({super.key});
  @override
  State<RotatePdfTool> createState() => _RotatePdfToolState();
}

class _RotatePdfToolState extends State<RotatePdfTool> with ToolRunner {
  final files = <InputFile>[];
  PdfPageRotation by = PdfPageRotation.clockwise90;
  final pages = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Rotate PDF Pages',
      description: 'Turn all pages, or only the pages you name, by a quarter or half turn.',
      children: [
        FilePickArea(files: files, hint: 'One or more PDF files', onPick: () async {
          try {
            final p = await _pickPdfs();
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Rotation',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<PdfPageRotation>(
              label: 'Turn by',
              options: const {PdfPageRotation.clockwise90: '90° right', PdfPageRotation.clockwise180: '180°', PdfPageRotation.clockwise270: '90° left'},
              value: by,
              onChanged: (v) => setState(() => by = v),
            ),
            TextField(controller: pages, decoration: const InputDecoration(labelText: 'Pages (leave empty for all)', hintText: 'For example 2, 4-6')),
            const SizedBox(height: 14),
            RunBar(label: 'Rotate', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        for (final f in files) {
          setProgress('Rotating ${f.name}');
          final doc = await _open(f);
          try {
            final chosen = parsePageList(pages.text, doc.pages.length).toSet();
            doc.pages = [for (final p in doc.pages) chosen.contains(p.pageNumber) ? p.rotatedBy(by) : p];
            await out.add('${f.stem}_rotated.pdf', await doc.encodePdf());
          } finally {
            await doc.dispose();
          }
        }
      });
}

// ------------------------------------------------------------ text

class PdfToTextTool extends StatefulWidget {
  const PdfToTextTool({super.key});
  @override
  State<PdfToTextTool> createState() => _PdfToTextToolState();
}

class _PdfToTextToolState extends State<PdfToTextTool> with ToolRunner {
  final files = <InputFile>[];
  String text = '';

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'PDF to Text',
      description: 'Pull the text out of PDFs that contain real text. For scanned pages, turn them into images and use Image to Text.',
      children: [
        FilePickArea(files: files, hint: 'One or more PDF files', onPick: () async {
          try {
            final p = await _pickPdfs();
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(child: RunBar(label: 'Extract text', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty)),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took, extra: TextResult(text: text.length > 20000 ? '${text.substring(0, 20000)}\n…' : text)),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final all = StringBuffer();
        for (final f in files) {
          final doc = await _open(f);
          try {
            final b = StringBuffer();
            for (final page in doc.pages) {
              setProgress('${f.name}: page ${page.pageNumber} of ${doc.pages.length}');
              final t = await page.loadText();
              if (doc.pages.length > 1) b.writeln('--- Page ${page.pageNumber} ---');
              b.writeln(t?.fullText.trim() ?? '');
              b.writeln();
            }
            await out.add('${f.stem}.txt', utf8.encode(b.toString()));
            if (all.isEmpty) all.write(b);
          } finally {
            await doc.dispose();
          }
        }
        text = all.toString().trim();
      });
}

// ------------------------------------------------------------ images to PDF

enum PageSizeChoice { a4, letter, fit }

class ImagesToPdfTool extends StatefulWidget {
  const ImagesToPdfTool({super.key});
  @override
  State<ImagesToPdfTool> createState() => _ImagesToPdfToolState();
}

class _ImagesToPdfToolState extends State<ImagesToPdfTool> with ToolRunner {
  final files = <InputFile>[];
  PageSizeChoice size = PageSizeChoice.a4;
  bool margin = true;
  final name = TextEditingController(text: 'images');

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Images to PDF',
      description: 'Put photos and images into one PDF, one image per page. Drag the handles to set the order.',
      children: [
        FilePickArea(
          files: files,
          hint: 'JPG, PNG, WebP, HEIC, GIF, BMP or TIFF',
          reorderable: true,
          onReorder: (a, b) => setState(() => files.insert(b, files.removeAt(a))),
          onPick: () async {
            try {
              final p = await pickInputs(extensions: imageInputExtensions);
              setState(() => files.addAll(p));
            } catch (e) {
              showError(e);
            }
          },
          onRemove: (i) => setState(() => files.removeAt(i)),
        ),
        SectionCard(
          title: 'Page setup',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<PageSizeChoice>(
              label: 'Page size',
              options: const {PageSizeChoice.a4: 'A4', PageSizeChoice.letter: 'US Letter', PageSizeChoice.fit: 'Same as each image'},
              value: size,
              onChanged: (v) => setState(() => size = v),
            ),
            if (size != PageSizeChoice.fit)
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('White margin around images'), value: margin, onChanged: (v) => setState(() => margin = v)),
            TextField(controller: name, decoration: const InputDecoration(labelText: 'File name', suffixText: '.pdf')),
            const SizedBox(height: 14),
            RunBar(label: 'Create PDF', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final doc = pw.Document(title: name.text.trim(), creator: 'Omni Suite');
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          setProgress('Adding ${f.name} (${i + 1} of ${files.length})');
          var bytes = await f.bytes();
          final isJpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
          final isPng = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50;
          final decoded = await decodeImage(bytes);
          final iw = decoded.width.toDouble(), ih = decoded.height.toDouble();
          if (!isJpeg && !isPng) bytes = await encodeImage(decoded, ImgFormat.png);
          decoded.dispose();
          final image = pw.MemoryImage(bytes);
          final pdf.PdfPageFormat format;
          if (size == PageSizeChoice.fit) {
            format = pdf.PdfPageFormat(iw * 72 / 96, ih * 72 / 96);
          } else {
            final base = size == PageSizeChoice.a4 ? pdf.PdfPageFormat.a4 : pdf.PdfPageFormat.letter;
            final portrait = ih >= iw;
            format = (portrait ? base.portrait : base.landscape).copyWith(
              marginLeft: margin ? 28 : 0,
              marginRight: margin ? 28 : 0,
              marginTop: margin ? 28 : 0,
              marginBottom: margin ? 28 : 0,
            );
          }
          doc.addPage(pw.Page(
            pageFormat: size == PageSizeChoice.fit ? format.copyWith(marginLeft: 0, marginRight: 0, marginTop: 0, marginBottom: 0) : format,
            build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
          ));
        }
        setProgress('Writing the PDF');
        final base = name.text.trim().isEmpty ? 'images' : name.text.trim();
        await out.add('$base.pdf', await doc.save());
      });
}

