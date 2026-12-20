// On-device test: runs every stage 1 engine on the real Android or macOS
// hardware, with the network off, and prints timings.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omni_suite/core/imaging.dart';
import 'package:omni_suite/engine/archive_engine.dart';
import 'package:omni_suite/engine/data_engine.dart';
import 'package:omni_suite/main.dart';
import 'package:omni_suite/tools/ocr_tool.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

final timings = <String, int>{};
final results = <String, String>{};

Future<T> timed<T>(String name, Future<T> Function() f) async {
  final w = Stopwatch()..start();
  final v = await f();
  timings[name] = w.elapsedMilliseconds;
  return v;
}

Future<ui.Image> textImage(String text, {double size = 72, int width = 1400, int height = 360}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
  final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: size))
    ..pushStyle(ui.TextStyle(color: const ui.Color(0xFF000000), fontSize: size))
    ..addText(text);
  final para = pb.build()..layout(ui.ParagraphConstraints(width: width - 80.0));
  canvas.drawParagraph(para, const ui.Offset(40, 60));
  final pic = recorder.endRecording();
  return pic.toImage(width, height);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app opens and a tool page loads', (tester) async {
    final w = Stopwatch()..start();
    await tester.pumpWidget(const OmniSuiteApp());
    await tester.pumpAndSettle();
    timings['first_screen_ms'] = w.elapsedMilliseconds;
    expect(find.text('Omni Suite'), findsWidgets);
    await tester.tap(find.byKey(const Key('tool-data-convert')));
    await tester.pumpAndSettle();
    expect(find.text('Universal Data Converter'), findsWidgets);
    results['ui'] = 'ok';
  });

  testWidgets('data converter on a background core', (tester) async {
    final csv = StringBuffer('id,name,score,city\n');
    for (var i = 0; i < 20000; i++) {
      csv.writeln('$i,Person $i,${(i * 7) % 100}.5,City ${i % 50}');
    }
    final bytes = Uint8List.fromList(utf8.encode(csv.toString()));
    final xlsx = await timed('csv_20k_rows_to_xlsx_ms', () => Isolate.run(() => convertData(ConvertRequest(bytes: bytes, inputExt: 'csv', outputExt: 'xlsx'))));
    final back = await timed('xlsx_to_json_ms', () {
      final x = xlsx.bytes;
      return Isolate.run(() => convertData(ConvertRequest(bytes: x, inputExt: 'xlsx', outputExt: 'json')));
    });
    final rows = jsonDecode(utf8.decode(back.bytes)) as List;
    expect(rows.length, 20000);
    expect(rows[5], {'id': 5, 'name': 'Person 5', 'score': 35.5, 'city': 'City 5'});
    results['data'] = 'ok';
  });

  testWidgets('PDF engine: render, merge, split, rotate, text', (tester) async {
    await pdfrxFlutterInitialize();
    final doc = pw.Document();
    for (final label in ['First page OMNI', 'Second page SUITE']) {
      doc.addPage(pw.Page(build: (_) => pw.Center(child: pw.Text(label, style: const pw.TextStyle(fontSize: 40)))));
    }
    final pdfBytes = await doc.save();
    final src = await PdfDocument.openData(pdfBytes, sourceName: 'test.pdf');
    expect(src.pages.length, 2);

    final page = src.pages.first;
    final w = (page.width * 150 / 72).round(), h = (page.height * 150 / 72).round();
    final png = await timed('pdf_page_render_150dpi_png_ms', () async {
      final r = await page.render(width: w, height: h, fullWidth: w.toDouble(), fullHeight: h.toDouble(), backgroundColor: 0xFFFFFFFF);
      final img = await r!.createImage();
      r.dispose();
      final out = await encodeImage(img, ImgFormat.png);
      img.dispose();
      return out;
    });
    expect(png.length, greaterThan(1000));
    final jpg = await timed('pdf_page_render_150dpi_jpg_ms', () async {
      final r = await page.render(width: w, height: h, fullWidth: w.toDouble(), fullHeight: h.toDouble(), backgroundColor: 0xFFFFFFFF);
      final img = await r!.createImage();
      r.dispose();
      final out = await encodeImage(img, ImgFormat.jpeg, quality: 85);
      img.dispose();
      return out;
    });
    expect(jpg[0], 0xFF);
    expect(jpg[1], 0xD8);

    final merged = await PdfDocument.createNew(sourceName: 'm.pdf');
    merged.pages = [...src.pages, ...src.pages];
    final mergedBytes = await timed('pdf_merge_ms', () => merged.encodePdf());
    await merged.dispose();
    final reopened = await PdfDocument.openData(mergedBytes, sourceName: 'm2.pdf');
    expect(reopened.pages.length, 4);

    final part = await PdfDocument.createNew(sourceName: 'p.pdf');
    part.pages = [reopened.pages[3]];
    final partBytes = await part.encodePdf();
    await part.dispose();
    final single = await PdfDocument.openData(partBytes, sourceName: 'p2.pdf');
    expect(single.pages.length, 1);
    final text = await single.pages.first.loadText();
    expect(text!.fullText, contains('SUITE'));

    reopened.pages = [reopened.pages.first.rotatedBy(PdfPageRotation.clockwise90), ...reopened.pages.skip(1)];
    final rotated = await PdfDocument.openData(await reopened.encodePdf(), sourceName: 'r.pdf');
    expect(rotated.pages.first.rotation, PdfPageRotation.clockwise90);

    for (final d in [src, reopened, single, rotated]) {
      await d.dispose();
    }
    results['pdf'] = 'ok';
  });

  testWidgets('image encoders and decoders', (tester) async {
    final img = await textImage('Omni', width: 1600, height: 1200);
    for (final f in ImgFormat.usable) {
      final bytes = await timed('encode_${f.ext}_1600x1200_ms', () => encodeImage(img, f, quality: 85));
      expect(bytes.length, greaterThan(100), reason: f.label);
      final back = await decodeImage(bytes);
      expect(back.width, 1600, reason: f.label);
      back.dispose();
    }
    final png = await encodeImage(img, ImgFormat.png);
    final small = await timed('resize_to_400_wide_ms', () => decodeImage(png, width: 400, height: 300));
    expect(small.width, 400);
    small.dispose();
    img.dispose();
    results['images'] = ImgFormat.usable.map((f) => f.ext).join(',');
  });

  testWidgets('on-device OCR reads rendered text', (tester) async {
    final img = await textImage('OMNI SUITE 2026 offline');
    final bytes = await encodeImage(img, ImgFormat.png);
    img.dispose();
    final dir = await getTemporaryDirectory();
    await dir.create(recursive: true);
    final path = p.join(dir.path, 'ocr_test.png');
    await File(path).writeAsBytes(bytes, flush: true);
    final text = await timed('ocr_ms', () => recognizeText(path, OcrScript.latin));
    expect(text.toUpperCase(), contains('OMNI'));
    expect(text.toUpperCase(), contains('SUITE'));
    results['ocr'] = text.replaceAll('\n', ' ');
  });

  testWidgets('archives', (tester) async {
    final files = [for (var i = 0; i < 50; i++) NamedBytes('file_$i.txt', Uint8List.fromList(utf8.encode('line\n' * 2000)))];
    final zip = await timed('zip_50_files_ms', () => Isolate.run(() => compressFiles(CompressRequest(files, 'zip', 6))));
    final out = await timed('unzip_50_files_ms', () => Isolate.run(() => extractArchive(ExtractRequest('a.zip', zip))));
    expect(out.length, 50);
    results['archive'] = 'ok';
  });

  tearDownAll(() {
    binding.reportData = {'platform': Platform.operatingSystem, 'os': Platform.operatingSystemVersion, 'results': results, 'timings_ms': timings};
    // ignore: avoid_print
    print('[omni-native-test] ${jsonEncode({'platform': Platform.operatingSystem, 'os': Platform.operatingSystemVersion, 'results': results, 'timings_ms': timings})}');
  });
}
