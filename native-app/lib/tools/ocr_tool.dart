import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/imaging.dart';
import '../core/io.dart';
import '../core/widgets.dart';

/// Text recognition runs on the device's own AI hardware:
/// Android uses Google ML Kit with models built into the app,
/// macOS uses Apple's Vision framework (Neural Engine on Apple silicon).
enum OcrScript {
  latin('Latin (English and most European languages)'),
  devanagari('Devanagari (Hindi, Marathi, Nepali)');

  const OcrScript(this.label);
  final String label;
}

const _macChannel = MethodChannel('omni/native');

Future<String> recognizeText(String imagePath, OcrScript script) async {
  if (Platform.isMacOS) {
    final langs = script == OcrScript.devanagari ? ['hi-IN', 'en-US'] : ['en-US'];
    final text = await _macChannel.invokeMethod<String>('ocr', {'path': imagePath, 'languages': langs});
    return text ?? '';
  }
  final recognizer = TextRecognizer(script: script == OcrScript.devanagari ? TextRecognitionScript.devanagiri : TextRecognitionScript.latin);
  try {
    final result = await recognizer.processImage(InputImage.fromFilePath(imagePath));
    return result.blocks.map((b) => b.text).join('\n\n');
  } finally {
    await recognizer.close();
  }
}

class OcrTool extends StatefulWidget {
  const OcrTool({super.key});
  @override
  State<OcrTool> createState() => _OcrToolState();
}

class _OcrToolState extends State<OcrTool> with ToolRunner {
  final files = <InputFile>[];
  OcrScript script = OcrScript.latin;
  String text = '';

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Image to Text (OCR)',
      description: 'Read printed text from photos, screenshots and scans. Recognition runs on your device\'s AI hardware, offline.',
      children: [
        FilePickArea(files: files, hint: 'JPG, PNG, WebP, HEIC, BMP or TIFF', onPick: () async {
          try {
            final p = await pickInputs(extensions: imageInputExtensions);
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Language',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<OcrScript>(label: 'Script', options: {for (final s in OcrScript.values) s: s.label}, value: script, onChanged: (v) => setState(() => script = v)),
            RunBar(label: 'Read text', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took, extra: TextResult(text: text)),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final tmp = await getTemporaryDirectory();
        await tmp.create(recursive: true);
        final all = StringBuffer();
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          setProgress('Reading ${f.name} (${i + 1} of ${files.length})');
          var bytes = await f.bytes();
          // Formats the recognizers may not read directly are turned into PNG first.
          var ext = f.ext;
          if (!const ['jpg', 'jpeg', 'png', 'heic', 'heif', 'bmp', 'webp', 'tif', 'tiff'].contains(ext) ||
              (Platform.isAndroid && const ['heic', 'heif', 'tif', 'tiff'].contains(ext))) {
            final image = await decodeImage(bytes);
            bytes = await encodeImage(image, ImgFormat.png);
            image.dispose();
            ext = 'png';
          }
          final path = p.join(tmp.path, 'ocr_${DateTime.now().microsecondsSinceEpoch}.$ext');
          await File(path).writeAsBytes(bytes, flush: true);
          try {
            final t = (await recognizeText(path, script)).trim();
            await out.add('${f.stem}.txt', utf8.encode('$t\n'));
            if (files.length > 1) all.writeln('--- ${f.name} ---');
            all.writeln(t);
            all.writeln();
          } finally {
            await File(path).delete().catchError((_) => File(path));
          }
        }
        text = all.toString().trim();
      });
}
