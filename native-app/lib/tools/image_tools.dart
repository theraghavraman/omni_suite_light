import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/imaging.dart';
import '../core/io.dart';
import '../core/widgets.dart';
import '../theme.dart';

Future<List<InputFile>> _pickImages() => pickInputs(extensions: imageInputExtensions);

// ------------------------------------------------------------ batch convert

class ImageConvertTool extends StatefulWidget {
  const ImageConvertTool({super.key});
  @override
  State<ImageConvertTool> createState() => _ImageConvertToolState();
}

class _ImageConvertToolState extends State<ImageConvertTool> with ToolRunner {
  final files = <InputFile>[];
  ImgFormat format = ImgFormat.jpeg;
  int quality = 88;

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: 'Batch Image Converter',
      description: 'Convert many images at once between JPG, PNG, WebP, HEIC, BMP, TIFF and GIF. '
          'JPG, WebP and HEIC are written by your device\'s own image encoders.',
      children: [
        FilePickArea(files: files, hint: 'JPG, PNG, WebP, HEIC, GIF, BMP, TIFF, TGA or ICO', onPick: () async {
          try {
            final p = await _pickImages();
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'Convert to',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<ImgFormat>(label: 'Format', options: {for (final f in ImgFormat.usable) f: f.label}, value: format, onChanged: (v) => setState(() => format = v)),
            if (format.lossy)
              LabeledSlider(label: 'Quality', value: quality.toDouble(), min: 30, max: 100, divisions: 70, onChanged: (v) => setState(() => quality = v.round())),
            const SizedBox(height: 8),
            RunBar(label: 'Convert', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final failed = <String>[];
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          setProgress('Converting ${f.name} (${i + 1} of ${files.length})');
          try {
            final image = await decodeImage(await f.bytes());
            final bytes = await encodeImage(image, format, quality: quality);
            image.dispose();
            await out.add('${f.stem}.${format.ext}', bytes);
          } catch (e) {
            failed.add('${f.name}: ${friendlyError(e)}');
          }
        }
        if (failed.isNotEmpty && out.files.isEmpty) throw FormatException(failed.join('\n'));
        if (failed.isNotEmpty) error = 'Some images were skipped:\n${failed.join('\n')}';
      });
}

// ------------------------------------------------------------ resize

enum ResizeMode { percent, width, height, box }

class ImageResizeTool extends StatefulWidget {
  const ImageResizeTool({super.key});
  @override
  State<ImageResizeTool> createState() => _ImageResizeToolState();
}

class _ImageResizeToolState extends State<ImageResizeTool> with ToolRunner {
  final files = <InputFile>[];
  ResizeMode mode = ResizeMode.percent;
  double percent = 50;
  final widthCtl = TextEditingController(text: '1280');
  final heightCtl = TextEditingController(text: '720');
  ImgFormat? format; // null keeps each image's own format where possible
  int quality = 90;

  @override
  Widget build(BuildContext context) {
    final formats = <ImgFormat?, String>{null: 'Same as original', for (final f in ImgFormat.usable) f: f.label};
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return ToolPage(
      title: 'Image Resize',
      description: 'Make images smaller or larger by percentage, by width, by height, or to fit inside a box. The shape of the image is kept.',
      children: [
        FilePickArea(files: files, hint: 'One or more images', onPick: () async {
          try {
            final p = await _pickImages();
            setState(() => files.addAll(p));
          } catch (e) {
            showError(e);
          }
        }, onRemove: (i) => setState(() => files.removeAt(i))),
        SectionCard(
          title: 'New size',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<ResizeMode>(
              label: 'Resize by',
              options: const {ResizeMode.percent: 'Percentage', ResizeMode.width: 'Width', ResizeMode.height: 'Height', ResizeMode.box: 'Fit inside box'},
              value: mode,
              onChanged: (v) => setState(() => mode = v),
            ),
            if (mode == ResizeMode.percent)
              LabeledSlider(label: 'Scale', value: percent, min: 5, max: 400, divisions: 79, format: (v) => '${v.round()}%', onChanged: (v) => setState(() => percent = v)),
            if (mode != ResizeMode.percent)
              Row(children: [
                if (mode != ResizeMode.height)
                  Expanded(child: TextField(controller: widthCtl, keyboardType: TextInputType.number, inputFormatters: digits, decoration: const InputDecoration(labelText: 'Width', suffixText: 'px'))),
                if (mode == ResizeMode.box) const SizedBox(width: 12),
                if (mode != ResizeMode.width)
                  Expanded(child: TextField(controller: heightCtl, keyboardType: TextInputType.number, inputFormatters: digits, decoration: const InputDecoration(labelText: 'Height', suffixText: 'px'))),
              ]),
            const SizedBox(height: 14),
            ChoiceRow<ImgFormat?>(label: 'Save as', options: formats, value: format, onChanged: (v) => setState(() => format = v)),
            if (format == null || format!.lossy)
              LabeledSlider(label: 'Quality', value: quality.toDouble(), min: 30, max: 100, divisions: 70, onChanged: (v) => setState(() => quality = v.round())),
            RunBar(label: 'Resize', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  ImgFormat _formatFor(InputFile f) {
    if (format != null) return format!;
    return switch (f.ext) {
      'png' => ImgFormat.png,
      'webp' => ImgFormat.webp.available ? ImgFormat.webp : ImgFormat.png,
      'heic' || 'heif' => ImgFormat.heic,
      'gif' => ImgFormat.gif,
      'bmp' => ImgFormat.bmp,
      'tif' || 'tiff' => ImgFormat.tiff,
      _ => ImgFormat.jpeg,
    };
  }

  Future<void> _go() => run((out) async {
        final w = int.tryParse(widthCtl.text) ?? 0, h = int.tryParse(heightCtl.text) ?? 0;
        if ((mode == ResizeMode.width || mode == ResizeMode.box) && w <= 0) throw const FormatException('Type a width in pixels.');
        if ((mode == ResizeMode.height || mode == ResizeMode.box) && h <= 0) throw const FormatException('Type a height in pixels.');
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          setProgress('Resizing ${f.name} (${i + 1} of ${files.length})');
          final bytes = await f.bytes();
          // Read the original size first, then let the engine scale while decoding.
          final probe = await decodeImage(bytes);
          final ow = probe.width, oh = probe.height;
          probe.dispose();
          final (tw, th) = switch (mode) {
            ResizeMode.percent => ((ow * percent / 100).round(), (oh * percent / 100).round()),
            ResizeMode.width => (w, (oh * w / ow).round()),
            ResizeMode.height => ((ow * h / oh).round(), h),
            ResizeMode.box => () {
                final k = [w / ow, h / oh].reduce((a, b) => a < b ? a : b);
                return ((ow * k).round(), (oh * k).round());
              }(),
          };
          if (tw < 1 || th < 1 || tw > 30000 || th > 30000) throw FormatException('${f.name} would be $tw × $th pixels, which is too small or too large.');
          final image = await decodeImage(bytes, width: tw, height: th);
          final fmt = _formatFor(f);
          final encoded = await encodeImage(image, fmt, quality: quality);
          image.dispose();
          await out.add('${f.stem}_${tw}x$th.${fmt.ext}', encoded);
        }
      });
}

/// Small note shown under tools that use the operating system's encoders.
class NativeNote extends StatelessWidget {
  const NativeNote({super.key});
  @override
  Widget build(BuildContext context) => const Text('Runs on this device. Nothing is uploaded.', style: TextStyle(color: OmniColors.muted, fontSize: 13));
}
