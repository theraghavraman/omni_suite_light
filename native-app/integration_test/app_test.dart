// On-device test: runs every stage 1 engine on the real Android or macOS
// hardware, with the network off, and prints timings.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omni_suite/core/imaging.dart';
import 'package:omni_suite/core/io.dart';
import 'package:omni_suite/core/media.dart';
import 'package:omni_suite/core/video_encode.dart';
import 'package:omni_suite/engine/archive_engine.dart';
import 'package:omni_suite/engine/data_engine.dart';
import 'package:omni_suite/engine/doc_model.dart';
import 'package:omni_suite/engine/media_args.dart';
import 'package:omni_suite/engine/photo_engine.dart';
import 'package:omni_suite/engine/qr_engine.dart';
import 'package:omni_suite/main.dart';
import 'package:omni_suite/tools/ocr_tool.dart';
import 'package:omni_suite/tools/office_tools.dart';
import 'package:omni_suite/tools/qr_tools.dart';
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

  testWidgets('Office and ebook engines: Markdown, Word, PDF, EPUB', (tester) async {
    const md = '# Field Report\n\nPlain text with **bold** words.\n\n- one\n- two\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n## Hindi\n\nनमस्ते दुनिया\n';
    InputFile mem(String name, List<int> bytes) => InputFile(name, () async => Uint8List.fromList(bytes), bytes.length);
    final doc = await loadDocument(mem('report.md', utf8.encode(md)));
    expect(doc.title, 'Field Report');
    final pdf = await timed('markdown_to_pdf_ms', () => writeDocument(doc, DocOutput.pdf));
    expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
    final docx = await timed('markdown_to_docx_ms', () => writeDocument(doc, DocOutput.docx));
    final fromDocx = await loadDocument(mem('report.docx', docx));
    expect(fromDocx.blocks.whereType<TableBlock>().length, 1);
    final epub = await timed('docx_to_epub_ms', () => writeDocument(fromDocx, DocOutput.epub));
    final fromEpub = await loadDocument(mem('report.epub', epub));
    expect(fromEpub.blocks.whereType<Heading>().map((h) => runsText(h.runs)), containsAll(['Field Report', 'Hindi']));
    final fromPdf = await timed('pdf_to_doc_ms', () => loadDocument(mem('report.pdf', pdf)));
    expect(fromPdf.blocks.map(blockText).join(' '), contains('bold words'));
    results['office'] = 'ok';
  });

  testWidgets('audio engine converts, cuts and speeds up', (tester) async {
    final dir = await getTemporaryDirectory();
    await dir.create(recursive: true);
    // 3 seconds of a 440 Hz tone, 44.1 kHz mono 16-bit WAV.
    const rate = 44100, secs = 3;
    final pcm = ByteData(rate * secs * 2);
    for (var i = 0; i < rate * secs; i++) {
      pcm.setInt16(i * 2, (math.sin(2 * math.pi * 440 * i / rate) * 12000).round(), Endian.little);
    }
    final header = ByteData(44)
      ..setUint32(0, 0x52494646)
      ..setUint32(4, 36 + pcm.lengthInBytes, Endian.little)
      ..setUint32(8, 0x57415645)
      ..setUint32(12, 0x666d7420)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(36, 0x64617461)
      ..setUint32(40, pcm.lengthInBytes, Endian.little);
    final wav = File(p.join(dir.path, 'tone.wav'));
    await wav.writeAsBytes([...header.buffer.asUint8List(), ...pcm.buffer.asUint8List()], flush: true);
    final made = <String>[];
    for (final f in AudioFormat.values) {
      final out = p.join(dir.path, 'tone_out.${f.ext}');
      await timed('audio_to_${f.ext}_ms', () => runFfmpeg(audioArgs(AudioJob(input: wav.path, output: out, format: f, bitrateK: 128, start: 0.5, end: 2.5, speed: 1.25)), duration: 1.6));
      final info = await probeMedia(out);
      expect(info.hasAudio, isTrue, reason: f.ext);
      expect(info.duration!, closeTo(1.6, 0.25), reason: f.ext);
      made.add(f.ext);
    }
    results['audio'] = made.join(',');
  });

  testWidgets('video engine uses the hardware H.264 encoder and makes GIFs', (tester) async {
    final dir = await getTemporaryDirectory();
    await dir.create(recursive: true);
    final src = p.join(dir.path, 'clip.mkv');
    await runFfmpeg(['-y', '-f', 'lavfi', '-i', 'testsrc=size=640x360:rate=30', '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=44100', '-t', '3', '-c:v', 'mpeg4', '-q:v', '4', '-c:a', 'aac', src]);
    final info = await probeMedia(src);
    expect(info.width, 640);
    final mp4 = p.join(dir.path, 'clip_out.mp4');
    final job = VideoJob(input: src, output: mp4, format: VideoFormat.mp4, platform: currentMediaPlatform, height: 240, sourceWidth: 640, sourceHeight: 360, fps: 30, end: 2);
    late VideoEncodeResult encoded;
    await timed('video_mkv_to_h264_ms', () async => encoded = await encodeVideo(job, duration: 2));
    if (encoded.encoder.startsWith('MPEG-4') && hardwareLog.isNotEmpty) {
      // Show why the system video engine was not used.
      for (final line in hardwareLog.split('\n').where((l) => l.trim().isNotEmpty).take(30)) {
        // ignore: avoid_print
        print('[native-video] $line');
      }
    }
    final out = await probeMedia(mp4);
    expect(out.height, 240);
    expect(out.hasAudio, isTrue);
    expect(out.duration!, closeTo(2, 0.3));
    var summary = 'mkv->mp4: ${encoded.encoder}${lastNativeEncoder.isEmpty ? '' : ' [$lastNativeEncoder]'}, codec ${out.videoCodec}';
    expect(out.videoCodec, 'h264');
    {
      // A file the system engine opens itself goes straight to it: cut, speed and resize in one pass.
      final mov = p.join(dir.path, 'clip_fast.mov');
      final fast = VideoJob(input: mp4, output: mov, format: VideoFormat.mov, platform: currentMediaPlatform, height: 120, sourceWidth: 426, sourceHeight: 240, fps: 30, start: 0.5, speed: 2);
      late VideoEncodeResult direct;
      await timed('video_mp4_to_mov_direct_ms', () async => direct = await encodeVideo(fast, duration: 0.75));
      final movInfo = await probeMedia(mov);
      expect(movInfo.height, 120);
      expect(movInfo.videoCodec, 'h264');
      expect(movInfo.duration!, closeTo(0.75, 0.25));
      final mkv = p.join(dir.path, 'clip_out.mkv');
      await encodeVideo(VideoJob(input: mp4, output: mkv, format: VideoFormat.mkv, platform: currentMediaPlatform, sourceWidth: 426, sourceHeight: 240, fps: 30), duration: 2);
      expect((await probeMedia(mkv)).videoCodec, 'h264');
      summary += '; mp4->mov direct: ${direct.encoder}, codec ${movInfo.videoCodec}; mkv output ok';
    }
    final gif = p.join(dir.path, 'clip.gif');
    await timed('video_to_gif_ms', () => runFfmpeg(videoArgs(VideoJob(input: src, output: gif, format: VideoFormat.gif, platform: currentMediaPlatform, gifWidth: 320, gifFps: 10)), duration: 3));
    expect(File(gif).lengthSync(), greaterThan(1000));
    results['video'] = summary;
  });

  testWidgets('photo editor runs on the GPU: shader, filters, geometry, hiding, drawing', (tester) async {
    await PhotoGpu.ensureReady();
    ui.Image halves(int w, int h) {
      final recorder = ui.PictureRecorder();
      final c = ui.Canvas(recorder);
      c.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h / 2), ui.Paint()..color = const ui.Color(0xFFC82828));
      c.drawRect(ui.Rect.fromLTWH(0, h / 2, w.toDouble(), h / 2), ui.Paint()..color = const ui.Color(0xFF2828C8));
      final pic = recorder.endRecording();
      final img = pic.toImageSync(w, h);
      pic.dispose();
      return img;
    }

    Future<List<int>> px(ui.Image img, int x, int y) async {
      final d = await imagePixels(img);
      final i = (y * img.width + x) * 4;
      return [d[i], d[i + 1], d[i + 2]];
    }

    final src = halves(600, 400);
    // The shader must keep the picture the right way up on this GPU backend.
    final same = PhotoGpu.apply(src, PhotoAdjust(), force: true);
    final top = await px(same, 300, 20), bottom = await px(same, 300, 380);
    expect(top[0], greaterThan(150), reason: 'top should stay red: $top');
    expect(bottom[2], greaterThan(150), reason: 'bottom should stay blue: $bottom');

    final bw = PhotoGpu.apply(src, PhotoAdjust.fromFilter(photoFilters.firstWhere((f) => f.id == 'bw')));
    final g = await px(bw, 300, 20);
    expect((g[0] - g[1]).abs(), lessThan(3));
    expect((g[1] - g[2]).abs(), lessThan(3));
    final brighter = PhotoGpu.apply(src, PhotoAdjust(values: {'exposure': 60}));
    expect((await px(brighter, 300, 20))[0], greaterThan(top[0]));
    for (final f in photoFilters) {
      final out = PhotoGpu.apply(src, PhotoAdjust.fromFilter(f), width: 300, height: 200);
      expect(out.width, 300, reason: f.id);
    }

    final turned = PhotoGpu.rotate90(src, clockwise: true);
    expect([turned.width, turned.height], [400, 600]);
    expect((await px(turned, 380, 300))[0], greaterThan(150), reason: 'after a clockwise turn the red half is on the right');
    final cropped = PhotoGpu.cropStraighten(src, const ui.Rect.fromLTWH(0.25, 0.25, 0.5, 0.5), 8);
    expect([cropped.width, cropped.height], [300, 200]);
    final hidden = PhotoGpu.redact(src, const ui.Rect.fromLTWH(100, 50, 200, 100), RedactMode.black);
    expect(await px(hidden, 200, 100), [0, 0, 0]);
    PhotoGpu.redact(src, const ui.Rect.fromLTWH(100, 50, 200, 100), RedactMode.pixelate);
    PhotoGpu.redact(src, const ui.Rect.fromLTWH(100, 50, 200, 100), RedactMode.blur);
    final marked = PhotoGpu.drawMarks(src, [
      StrokeMark(DrawKind.arrow, const [ui.Offset(50, 50), ui.Offset(300, 200)], const ui.Color(0xFFFFCC00), 8),
      TextMark('Omni', const ui.Offset(300, 300), size: 48, color: const ui.Color(0xFFFFFFFF)),
    ]);
    expect(marked.width, 600);

    // A 12-megapixel photo with the Vintage filter, rendered and saved as JPEG.
    final big = halves(4000, 3000);
    final vintage = PhotoAdjust.fromFilter(photoFilters.firstWhere((f) => f.id == 'vintage'));
    final rendered = await timed('photo_12mp_vintage_gpu_ms', () async {
      final r = PhotoGpu.apply(big, vintage);
      await imagePixels(r); // waits for the GPU to finish
      return r;
    });
    final jpg = await timed('photo_12mp_save_jpg_ms', () => encodeImage(rendered, ImgFormat.jpeg, quality: 90));
    expect(jpg.length, greaterThan(10000));
    results['photo'] = 'ok (shader reads ${PhotoGpu.flipsY ? 'flipped' : 'upright'} render targets)';
  });

  testWidgets('QR codes made here are read back by the device scanner', (tester) async {
    final dir = await getTemporaryDirectory();
    await dir.create(recursive: true);
    final cases = <String, (String, QrStyle)>{
      'square': (qrPayload(QrContent.wifi, {'ssid': 'Omni Home', 'password': 'p@ss;word'}), const QrStyle(dots: DotStyle.square, corners: CornerStyle.square, cornerDots: CornerStyle.square)),
      'wifi': (qrPayload(QrContent.wifi, {'ssid': 'Omni Home', 'password': 'p@ss;word'}), const QrStyle()),
      'url': (qrPayload(QrContent.url, {'url': 'example.com/omni?x=1'}), const QrStyle(dots: DotStyle.dots, gradient: true)),
      'contact': (qrPayload(QrContent.contact, {'name': 'Asha Verma', 'phone': '+91 98765 43210', 'email': 'asha@example.com'}), const QrStyle(dots: DotStyle.classy, corners: CornerStyle.square)),
      // Recorded only: which rounded corner styles each scanner reads.
      'corners_rounded': ('https://example.com/r', const QrStyle(corners: CornerStyle.rounded)),
      'corners_extra': ('https://example.com/e', const QrStyle(corners: CornerStyle.extraRounded, cornerDots: CornerStyle.dot)),
    };
    final read = <String>[];
    for (final e in cases.entries) {
      final (data, style) = e.value;
      final png = await timed('qr_${e.key}_png_ms', () => renderQrPng(QrMatrix.encode(data, QrLevel.high), style, 800));
      final file = File(p.join(dir.path, 'qr_${e.key}.png'));
      await file.writeAsBytes(png);
      final codes = await timed('qr_${e.key}_scan_ms', () => scanCodes(file.path));
      final values = codes.map((c) => c.value.replaceAll('\r\n', '\n')).toList();
      // Every default and dot style must read; rounded corner squares are only recorded,
      // because Android's ML Kit cannot read them.
      if (!e.key.startsWith('corners_')) expect(values, contains(data), reason: e.key);
      read.add('${e.key}:${values.contains(data) ? codes.first.format : 'not read'}');
    }
    results['qr'] = read.join(',');
  });

  tearDownAll(() {
    binding.reportData = {'platform': Platform.operatingSystem, 'os': Platform.operatingSystemVersion, 'results': results, 'timings_ms': timings};
    // ignore: avoid_print
    print('[omni-native-test] ${jsonEncode({'platform': Platform.operatingSystem, 'os': Platform.operatingSystemVersion, 'results': results, 'timings_ms': timings})}');
  });
}
