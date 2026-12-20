import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/imaging.dart';
import '../core/io.dart';
import '../core/widgets.dart';
import '../engine/qr_engine.dart';
import '../theme.dart';

// ------------------------------------------------------------------ maker

class QrMakerTool extends StatefulWidget {
  const QrMakerTool({super.key});
  @override
  State<QrMakerTool> createState() => _QrMakerToolState();
}

const _inks = [0xFF172B4D, 0xFF000000, 0xFF0B7A82, 0xFF2563EB, 0xFF7C3AED, 0xFFDB2777, 0xFFD9571F, 0xFF16A34A];
const _papers = [0xFFFFFFFF, 0xFFF2F5F6, 0xFFFFF7ED, 0xFFECFDF5, 0xFFEFF6FF, 0xFF0F1D2B];

class _QrMakerToolState extends State<QrMakerTool> with ToolRunner {
  QrContent type = QrContent.url;
  WifiSecurity security = WifiSecurity.wpa;
  QrLevel level = QrLevel.high;
  DotStyle dots = DotStyle.rounded;
  CornerStyle corners = CornerStyle.square, cornerDots = CornerStyle.square;
  int ink = _inks.first, ink2 = 0xFFD9571F, paper = _papers.first;
  bool gradient = false, transparent = false;
  int pngSize = 1024;
  Uint8List? logoBytes;
  String? logoName;
  ui.Image? logo;
  final fields = <String, TextEditingController>{};

  TextEditingController _c(String key) => fields.putIfAbsent(key, () => TextEditingController()..addListener(() => setState(() {})));

  Map<String, String> get _values => {for (final e in fields.entries) e.key: e.value.text};

  QrStyle get _style => QrStyle(dots: dots, corners: corners, cornerDots: cornerDots, foreground: ink, foreground2: ink2, background: paper, gradient: gradient, transparent: transparent);

  (QrMatrix?, String, String?) _build() {
    try {
      final data = qrPayload(type, _values, security: security);
      if (data.isEmpty) return (null, '', null);
      return (QrMatrix.encode(data, level), data, null);
    } on FormatException catch (e) {
      return (null, '', e.message);
    }
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    logo?.dispose();
    super.dispose();
  }

  Widget _field(String key, String label, {String? hint, int lines = 1, TextInputType? keyboard, bool obscure = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          key: ValueKey('qr-$key'),
          controller: _c(key),
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 3,
          keyboardType: keyboard,
          obscureText: obscure,
          decoration: InputDecoration(labelText: label, hintText: hint),
        ),
      );

  List<Widget> _contentFields() => switch (type) {
        QrContent.url => [_field('url', 'Link', hint: 'example.com/page', keyboard: TextInputType.url)],
        QrContent.text => [_field('text', 'Text', lines: 3)],
        QrContent.wifi => [
            _field('ssid', 'Network name (SSID)'),
            ChoiceRow<WifiSecurity>(label: 'Security', options: {for (final s in WifiSecurity.values) s: s.label}, value: security, onChanged: (v) => setState(() => security = v)),
            if (security != WifiSecurity.open) _field('password', 'Password'),
          ],
        QrContent.contact => [
            _field('name', 'Full name'),
            _field('phone', 'Phone', keyboard: TextInputType.phone),
            _field('email', 'Email', keyboard: TextInputType.emailAddress),
            _field('org', 'Company (optional)'),
            _field('website', 'Website (optional)', keyboard: TextInputType.url),
          ],
        QrContent.email => [
            _field('to', 'Send to', keyboard: TextInputType.emailAddress),
            _field('subject', 'Subject (optional)'),
            _field('body', 'Message (optional)', lines: 2),
          ],
        QrContent.phone => [_field('phone', 'Phone number', keyboard: TextInputType.phone)],
        QrContent.sms => [_field('phone', 'Phone number', keyboard: TextInputType.phone), _field('message', 'Message (optional)', lines: 2)],
        QrContent.location => [
            Row(children: [
              Expanded(child: _field('lat', 'Latitude', hint: '25.5941', keyboard: const TextInputType.numberWithOptions(signed: true, decimal: true))),
              const SizedBox(width: 12),
              Expanded(child: _field('lon', 'Longitude', hint: '85.1376', keyboard: const TextInputType.numberWithOptions(signed: true, decimal: true))),
            ]),
          ],
      };

  Future<void> _pickLogo() async {
    try {
      final picked = await pickInputs(extensions: const ['png', 'jpg', 'jpeg', 'webp', 'heic'], multiple: false);
      if (picked.isEmpty) return;
      final bytes = await picked.first.bytes();
      final image = await decodeImage(bytes);
      // Keep the logo small so the SVG stays light: at most 512 px, as PNG.
      final k = 512 / (image.width > image.height ? image.width : image.height);
      final small = k < 1 ? await decodeImage(bytes, width: (image.width * k).round(), height: (image.height * k).round()) : image;
      final png = await encodeImage(small, ImgFormat.png);
      setState(() {
        logo?.dispose();
        logo = small;
        logoBytes = png;
        logoName = picked.first.name;
        level = QrLevel.high;
      });
    } catch (e) {
      showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (matrix, data, problem) = _build();
    final wide = MediaQuery.sizeOf(context).width > 860;
    final preview = SectionCard(
      title: 'Preview',
      child: Column(children: [
        AspectRatio(
          aspectRatio: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: OmniColors.line)),
            child: matrix == null
                ? Center(child: Text(problem ?? 'Your QR code will appear here.', textAlign: TextAlign.center, style: const TextStyle(color: OmniColors.ink2)))
                : Padding(padding: const EdgeInsets.all(10), child: CustomPaint(key: const ValueKey('qr-preview'), painter: QrPainter(matrix, _style, logo: logo))),
          ),
        ),
        if (matrix != null) ...[
          const SizedBox(height: 10),
          Text('${matrix.size} × ${matrix.size} modules · ${level.code} error correction (${level.recovery} can be damaged)', style: const TextStyle(color: OmniColors.ink2, fontSize: 13)),
          const SizedBox(height: 4),
          SelectableText(data.length > 160 ? '${data.substring(0, 160)}…' : data, style: const TextStyle(fontFamily: 'FiraCode', fontSize: 12, color: OmniColors.ink2)),
        ],
      ]),
    );
    final form = [
      SectionCard(
        title: 'Content',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ChoiceRow<QrContent>(label: 'Type', options: {for (final t in QrContent.values) t: t.label}, value: type, onChanged: (v) => setState(() => type = v)),
          const SizedBox(height: 8),
          ..._contentFields(),
        ]),
      ),
      SectionCard(
        title: 'Design',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ChoiceRow<DotStyle>(label: 'Dots', options: {for (final s in DotStyle.values) s: s.label}, value: dots, onChanged: (v) => setState(() => dots = v)),
          ChoiceRow<CornerStyle>(label: 'Corner squares', options: {for (final s in CornerStyle.values) s: s.label}, value: corners, onChanged: (v) => setState(() => corners = v)),
          ChoiceRow<CornerStyle>(label: 'Corner dots', options: {for (final s in [CornerStyle.square, CornerStyle.rounded, CornerStyle.dot]) s: s.label}, value: cornerDots, onChanged: (v) => setState(() => cornerDots = v)),
          if (corners != CornerStyle.square || cornerDots != CornerStyle.square)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: MessageBanner.info('Rounded corner squares look softer, but some Android scanners cannot read them. Square corners read everywhere.'),
            ),
          _Swatches(label: 'Colour', colors: _inks, value: ink, onChanged: (v) => setState(() => ink = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Gradient'), value: gradient, onChanged: (v) => setState(() => gradient = v)),
          if (gradient) _Swatches(label: 'Second colour', colors: _inks, value: ink2, onChanged: (v) => setState(() => ink2 = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Transparent background'), value: transparent, onChanged: (v) => setState(() => transparent = v)),
          if (!transparent) _Swatches(label: 'Background', colors: _papers, value: paper, onChanged: (v) => setState(() => paper = v)),
          ChoiceRow<QrLevel>(label: 'Error correction', options: {for (final l in QrLevel.values) l: '${l.code} (${l.recovery})'}, value: level, onChanged: (v) => setState(() => level = v)),
          const SizedBox(height: 4),
          Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(onPressed: _pickLogo, icon: const Icon(Icons.add_photo_alternate_outlined), label: Text(logo == null ? 'Add a logo' : 'Change logo')),
            if (logo != null)
              TextButton(
                  onPressed: () => setState(() {
                        logo?.dispose();
                        logo = null;
                        logoBytes = null;
                        logoName = null;
                      }),
                  child: const Text('Remove logo')),
            if (logoName != null) Text(logoName!, style: const TextStyle(color: OmniColors.ink2)),
          ]),
          if (logo != null && level != QrLevel.high) const Padding(padding: EdgeInsets.only(top: 8), child: MessageBanner.info('A logo covers part of the code; H error correction keeps it readable.')),
        ]),
      ),
      SectionCard(
        title: 'Save',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ChoiceRow<int>(label: 'PNG size', options: const {512: '512 px', 1024: '1024 px', 2048: '2048 px', 4096: '4096 px'}, value: pngSize, onChanged: (v) => setState(() => pngSize = v)),
          RunBar(label: 'Make PNG and SVG', onRun: () => _save(matrix), busy: busy, progress: progress, enabled: matrix != null),
        ]),
      ),
      if (error != null) MessageBanner.error(error!),
      if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
    ];
    return ToolPage(
      title: 'QR Code Maker',
      description: 'Make styled QR codes for links, Wi-Fi, contacts, email, SMS and places. They are made on this device and never expire.',
      children: wide
          ? [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(children: [for (final w in form) ...[w, const SizedBox(height: 16)]])),
                const SizedBox(width: 16),
                SizedBox(width: 340, child: preview),
              ]),
            ]
          : [preview, ...form],
    );
  }

  Future<void> _save(QrMatrix? matrix) => run((out) async {
        if (matrix == null) throw const FormatException('Enter something to put in the QR code.');
        final name = switch (type) { QrContent.wifi => 'wifi-qr', QrContent.contact => 'contact-qr', _ => 'qr-code' };
        final png = await renderQrPng(matrix, _style, pngSize, logo: logo);
        await out.add('$name.png', png);
        final logoUri = logoBytes == null ? null : 'data:image/png;base64,${base64Encode(logoBytes!)}';
        await out.add('$name.svg', utf8.encode(qrSvg(matrix, _style, pixels: pngSize, logoDataUri: logoUri)));
      });
}

class _Swatches extends StatelessWidget {
  const _Swatches({required this.label, required this.colors, required this.value, required this.onChanged});
  final String label;
  final List<int> colors;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final c in colors)
            Semantics(
              button: true,
              selected: c == value,
              label: '#${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
              child: InkWell(
                onTap: () => onChanged(c),
                customBorder: const CircleBorder(),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(color: c == value ? OmniColors.accent : OmniColors.line, width: c == value ? 3 : 1),
                  ),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// Paints a styled QR code to fill its box.
class QrPainter extends CustomPainter {
  QrPainter(this.matrix, this.style, {this.logo});
  final QrMatrix matrix;
  final QrStyle style;
  final ui.Image? logo;

  @override
  void paint(Canvas canvas, Size size) => paintQr(canvas, size.shortestSide, matrix, style, logo: logo);

  @override
  bool shouldRepaint(QrPainter old) => old.matrix != matrix || old.style != style || old.logo != logo;
}

void paintQr(Canvas canvas, double side, QrMatrix m, QrStyle s, {ui.Image? logo}) {
  final units = m.size + s.margin * 2;
  final k = side / units;
  canvas.save();
  canvas.scale(k);
  if (!s.transparent) canvas.drawRect(Rect.fromLTWH(0, 0, units.toDouble(), units.toDouble()), Paint()..color = Color(s.background));
  final paint = Paint()..isAntiAlias = true;
  if (s.gradient) {
    paint.shader = ui.Gradient.linear(Offset.zero, Offset(units.toDouble(), units.toDouble()), [Color(s.foreground), Color(s.foreground2)]);
  } else {
    paint.color = Color(s.foreground);
  }
  final path = Path();
  for (final q in qrShapes(m, s)) {
    if (q.circle) {
      path.addOval(Rect.fromCircle(center: Offset(q.x + 0.5, q.y + 0.5), radius: 0.49));
    } else if (q.radius == 0 && q.inset == 0) {
      // Slightly oversized squares so neighbours join without hairline gaps.
      path.addRect(Rect.fromLTWH(q.x - 0.01, q.y - 0.01, 1.02, 1.02));
    } else {
      final r = q.radius < 0.49 ? q.radius : 0.49;
      path.addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(q.x + q.inset, q.y + q.inset, 1 - 2 * q.inset, 1 - 2 * q.inset), Radius.circular(r)));
    }
  }
  canvas.drawPath(path, paint);
  if (logo != null) {
    final box = m.size * 0.22, xy = (units - box) / 2;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(xy - 0.12, xy - 0.12, box + 0.24, box + 0.24), const Radius.circular(0.7)), Paint()..color = Color(s.transparent ? 0xFFFFFFFF : s.background));
    final lw = logo.width.toDouble(), lh = logo.height.toDouble();
    final fit = box / (lw > lh ? lw : lh);
    final dst = Rect.fromCenter(center: Offset(xy + box / 2, xy + box / 2), width: lw * fit, height: lh * fit);
    canvas.drawImageRect(logo, Rect.fromLTWH(0, 0, lw, lh), dst, Paint()..filterQuality = FilterQuality.high);
  }
  canvas.restore();
}

/// The QR code as a PNG, [pixels] square, drawn on the GPU.
Future<Uint8List> renderQrPng(QrMatrix m, QrStyle s, int pixels, {ui.Image? logo}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  paintQr(canvas, pixels.toDouble(), m, s, logo: logo);
  final picture = recorder.endRecording();
  final image = await picture.toImage(pixels, pixels);
  picture.dispose();
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

// ------------------------------------------------------------------ scanner

class ScannedCode {
  const ScannedCode(this.value, this.format);
  final String value, format;
}

const _nativeChannel = MethodChannel('omni/native');

/// Finds QR codes and barcodes in an image file on the device's own vision engine:
/// Apple Vision on the Mac, Google ML Kit (bundled model) on Android.
Future<List<ScannedCode>> scanCodes(String imagePath) async {
  if (Platform.isMacOS) {
    final found = await _nativeChannel.invokeListMethod<Map<Object?, Object?>>('barcodes', {'path': imagePath}) ?? const [];
    return [
      for (final f in found)
        if ((f['value'] as String?)?.isNotEmpty ?? false) ScannedCode(f['value'] as String, _prettyFormat(f['format'] as String? ?? '')),
    ];
  }
  final scanner = BarcodeScanner();
  try {
    final codes = await scanner.processImage(InputImage.fromFilePath(imagePath));
    return [
      for (final c in codes)
        if ((c.rawValue ?? '').isNotEmpty) ScannedCode(c.rawValue!, _prettyFormat(c.format.name)),
    ];
  } finally {
    await scanner.close();
  }
}

String _prettyFormat(String f) {
  final s = f.replaceAll('VNBarcodeSymbology', '').replaceAll('Symbology', '');
  final key = s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  return const {
        'qr': 'QR code',
        'qrcode': 'QR code',
        'microqr': 'Micro QR',
        'aztec': 'Aztec',
        'datamatrix': 'Data Matrix',
        'pdf417': 'PDF417',
        'ean13': 'EAN-13',
        'ean8': 'EAN-8',
        'upca': 'UPC-A',
        'upce': 'UPC-E',
        'code128': 'Code 128',
        'code39': 'Code 39',
        'code93': 'Code 93',
        'codabar': 'Codabar',
        'itf': 'ITF',
        'itf14': 'ITF-14',
      }[key] ??
      s;
}

class QrScanTool extends StatefulWidget {
  const QrScanTool({super.key});
  @override
  State<QrScanTool> createState() => _QrScanToolState();
}

class _QrScanToolState extends State<QrScanTool> with ToolRunner {
  final files = <InputFile>[];
  final results = <String, List<ScannedCode>>{};

  Future<void> _takePhoto() async {
    try {
      final shot = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2400, maxHeight: 2400);
      if (shot == null) return;
      final file = File(shot.path);
      setState(() {
        files.add(InputFile(shot.name, file.readAsBytes, file.lengthSync(), path: shot.path));
        results.clear();
      });
      await _scan();
    } catch (e) {
      showError(e);
    }
  }

  Future<void> _scan() => run((_) async {
        results.clear();
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          setProgress('Reading ${f.name} (${i + 1} of ${files.length})');
          results[f.name] = await scanCodes(await f.localPath());
        }
      });

  @override
  Widget build(BuildContext context) {
    final total = results.values.fold<int>(0, (n, l) => n + l.length);
    return ToolPage(
      title: 'QR & Barcode Scanner',
      description: Platform.isMacOS
          ? 'Read QR codes and barcodes in photos and screenshots with Apple Vision, on this Mac.'
          : 'Read QR codes and barcodes in photos and screenshots with Google ML Kit, on this phone. Nothing is uploaded.',
      children: [
        FilePickArea(
          files: files,
          hint: 'Photos or screenshots with a QR code or barcode',
          onPick: () async {
            try {
              final p = await pickInputs(extensions: imageInputExtensions);
              setState(() {
                files.addAll(p);
                results.clear();
              });
            } catch (e) {
              showError(e);
            }
          },
          onRemove: (i) => setState(() {
            files.removeAt(i);
            results.clear();
          }),
        ),
        SectionCard(
          child: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (Platform.isAndroid) OutlinedButton.icon(onPressed: busy ? null : _takePhoto, icon: const Icon(Icons.photo_camera_outlined), label: const Text('Take a photo')),
            RunBar(label: 'Read codes', onRun: _scan, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (results.isNotEmpty && total == 0) const MessageBanner.info('No QR code or barcode was found. Try a sharper photo with the whole code in view.'),
        for (final e in results.entries)
          for (final code in e.value) _ScanCard(source: e.key, code: code),
      ],
    );
  }
}

class _ScanCard extends StatelessWidget {
  const _ScanCard({required this.source, required this.code});
  final String source;
  final ScannedCode code;

  @override
  Widget build(BuildContext context) {
    final info = describeScan(code.value);
    return SectionCard(
      title: '${info.title} · ${code.format}',
      trailing: IconButton(
        tooltip: 'Copy',
        icon: const Icon(Icons.copy_rounded),
        onPressed: () {
          Clipboard.setData(ClipboardData(text: code.value));
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
        },
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('From $source', style: const TextStyle(color: OmniColors.ink2, fontSize: 13)),
        const SizedBox(height: 8),
        for (final (label, value) in info.fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 96, child: Text(label, style: const TextStyle(color: OmniColors.ink2))),
              Expanded(child: SelectableText(value, style: const TextStyle(fontWeight: FontWeight.w600))),
            ]),
          ),
        const SizedBox(height: 6),
        SelectableText(code.value, key: const ValueKey('scan-raw'), style: const TextStyle(fontFamily: 'FiraCode', fontSize: 13)),
      ]),
    );
  }
}
