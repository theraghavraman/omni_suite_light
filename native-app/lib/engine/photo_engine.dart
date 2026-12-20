import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Light and colour adjustments, as in the web app's Photo Editor.
class AdjustmentSpec {
  const AdjustmentSpec(this.id, this.label, this.min, this.max);
  final String id, label;
  final double min, max;
}

const adjustmentSpecs = [
  AdjustmentSpec('exposure', 'Exposure', -100, 100),
  AdjustmentSpec('brightness', 'Brightness', -100, 100),
  AdjustmentSpec('contrast', 'Contrast', -100, 100),
  AdjustmentSpec('highlights', 'Highlights', -100, 100),
  AdjustmentSpec('shadows', 'Shadows', -100, 100),
  AdjustmentSpec('saturation', 'Saturation', -100, 100),
  AdjustmentSpec('vibrance', 'Vibrance', -100, 100),
  AdjustmentSpec('warmth', 'Warmth', -100, 100),
  AdjustmentSpec('tint', 'Tint', -100, 100),
  AdjustmentSpec('fade', 'Fade', 0, 100),
  AdjustmentSpec('sharpen', 'Sharpen', 0, 100),
  AdjustmentSpec('blur', 'Blur', 0, 100),
  AdjustmentSpec('vignette', 'Vignette', 0, 100),
  AdjustmentSpec('grain', 'Grain', 0, 100),
];

enum ColorMode { color, blackWhite, sepia }

class PhotoFilter {
  const PhotoFilter(this.id, this.label, this.values, [this.mode = ColorMode.color]);
  final String id, label;
  final Map<String, double> values;
  final ColorMode mode;
}

const photoFilters = [
  PhotoFilter('none', 'Original', {}),
  PhotoFilter('vivid', 'Vivid', {'contrast': 15, 'saturation': 30, 'vibrance': 25}),
  PhotoFilter('bright', 'Bright', {'exposure': 15, 'shadows': 25, 'highlights': -10}),
  PhotoFilter('warm', 'Warm', {'warmth': 35, 'saturation': 8}),
  PhotoFilter('cool', 'Cool', {'warmth': -35, 'tint': -6}),
  PhotoFilter('faded', 'Faded', {'fade': 45, 'contrast': -15, 'saturation': -15}),
  PhotoFilter('vintage', 'Vintage', {'fade': 35, 'warmth': 22, 'saturation': -25, 'vignette': 30, 'grain': 15}),
  PhotoFilter('dramatic', 'Dramatic', {'contrast': 35, 'shadows': -20, 'highlights': -15, 'saturation': -10, 'vignette': 35}),
  PhotoFilter('bw', 'B & W', {'contrast': 10}, ColorMode.blackWhite),
  PhotoFilter('noir', 'Noir', {'contrast': 45, 'exposure': -5, 'vignette': 45, 'grain': 10}, ColorMode.blackWhite),
  PhotoFilter('sepia', 'Sepia', {'contrast': 5, 'fade': 10}, ColorMode.sepia),
];

/// The adjustment settings of a photo; kept as numbers until saved or another tool is used.
class PhotoAdjust {
  PhotoAdjust({Map<String, double>? values, this.mode = ColorMode.color, this.filter = 'none'})
      : values = {for (final s in adjustmentSpecs) s.id: (values ?? const {})[s.id] ?? 0};

  factory PhotoAdjust.fromFilter(PhotoFilter f) => PhotoAdjust(values: f.values, mode: f.mode, filter: f.id);

  final Map<String, double> values;
  ColorMode mode;
  String filter;

  double operator [](String id) => values[id] ?? 0;
  void operator []=(String id, double v) => values[id] = v;

  bool get isDefault => mode == ColorMode.color && values.values.every((v) => v == 0);
  PhotoAdjust copy() => PhotoAdjust(values: Map.of(values), mode: mode, filter: filter);
}

/// Runs the Photo Editor's work on the GPU: the adjustment shader, blur, geometry and retouching.
class PhotoGpu {
  static ui.FragmentProgram? _program;
  static double _flipY = 0;

  /// Loads the shader and checks which way up this GPU backend stores rendered images.
  static Future<void> ensureReady() async {
    if (_program != null) return;
    final program = await ui.FragmentProgram.fromAsset('shaders/photo_adjust.frag');
    _program = program;
    // Top pixel red, bottom pixel blue; if the shader reads blue first, flip.
    final probe = _picture(1, 2, (c) {
      c.drawRect(const Rect.fromLTWH(0, 0, 1, 1), Paint()..color = const Color(0xFFFF0000));
      c.drawRect(const Rect.fromLTWH(0, 1, 1, 1), Paint()..color = const Color(0xFF0000FF));
    });
    final out = _shade(probe, PhotoAdjust(), 1, 2);
    final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data != null && data.getUint8(0) < data.getUint8(2)) _flipY = 1;
  }

  static bool get flipsY => _flipY > 0.5;

  static ui.Image _picture(int w, int h, void Function(Canvas c) draw) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
    draw(canvas);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(w, h);
    picture.dispose();
    return image;
  }

  static ui.Image _shade(ui.Image texture, PhotoAdjust a, int w, int h) {
    final shader = _program!.fragmentShader();
    var i = 0;
    shader
      ..setFloat(i++, w.toDouble())
      ..setFloat(i++, h.toDouble());
    for (final id in ['exposure', 'brightness', 'contrast', 'highlights', 'shadows', 'saturation', 'vibrance', 'warmth', 'tint', 'fade', 'sharpen', 'vignette', 'grain']) {
      shader.setFloat(i++, a[id]);
    }
    shader
      ..setFloat(i++, a.mode.index.toDouble())
      ..setFloat(i++, _flipY)
      ..setImageSampler(0, texture);
    final out = _picture(w, h, (c) => c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..shader = shader));
    shader.dispose();
    return out;
  }

  /// Draws [src] at [w]×[h], blurred when [blur] (0..100, as the adjustment) is above 0.
  static ui.Image resample(ui.Image src, int w, int h, {double blur = 0}) {
    return _picture(w, h, (c) {
      final paint = Paint()..filterQuality = FilterQuality.high;
      if (blur > 0) {
        final radius = math.max(1.0, blur / 100 * 0.012 * math.max(w, h));
        paint.imageFilter = ui.ImageFilter.blur(sigmaX: radius * 0.9, sigmaY: radius * 0.9, tileMode: TileMode.clamp);
      }
      c.drawImageRect(src, Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()), Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), paint);
    });
  }

  /// [src] with [a] applied, at its own size or at [width]×[height].
  /// With [force], the shader runs even when nothing is set (used by the on-device test).
  static ui.Image apply(ui.Image src, PhotoAdjust a, {int? width, int? height, bool force = false}) {
    final w = width ?? src.width, h = height ?? src.height;
    if (a.isDefault && !force) {
      return (w == src.width && h == src.height) ? src.clone() : resample(src, w, h);
    }
    final texture = resample(src, w, h, blur: a['blur']);
    final out = _shade(texture, a, w, h);
    texture.dispose();
    return out;
  }

  /// A smaller copy for the screen.
  static ui.Image proxy(ui.Image src, {int maxEdge = 2048}) {
    final k = math.min(1.0, maxEdge / math.max(src.width, src.height));
    if (k >= 1) return src.clone();
    return resample(src, math.max(1, (src.width * k).round()), math.max(1, (src.height * k).round()));
  }

  static ui.Image rotate90(ui.Image src, {required bool clockwise}) {
    final w = src.height, h = src.width;
    return _picture(w, h, (c) {
      c.translate(w / 2, h / 2);
      c.rotate(clockwise ? math.pi / 2 : -math.pi / 2);
      c.translate(-src.width / 2, -src.height / 2);
      c.drawImage(src, Offset.zero, Paint()..filterQuality = FilterQuality.high);
    });
  }

  static ui.Image flip(ui.Image src, {required bool horizontal}) {
    return _picture(src.width, src.height, (c) {
      if (horizontal) {
        c.translate(src.width.toDouble(), 0);
        c.scale(-1, 1);
      } else {
        c.translate(0, src.height.toDouble());
        c.scale(1, -1);
      }
      c.drawImage(src, Offset.zero, Paint());
    });
  }

  /// Draws the straightened picture (turned by [degrees], zoomed so no corners are empty)
  /// and keeps [crop], given as fractions 0..1 of that straightened frame.
  static ui.Image cropStraighten(ui.Image src, Rect crop, double degrees, {int? maxEdge}) {
    final w = src.width.toDouble(), h = src.height.toDouble();
    var cw = math.max(1, (crop.width * w).round());
    var ch = math.max(1, (crop.height * h).round());
    var k = 1.0;
    if (maxEdge != null && math.max(cw, ch) > maxEdge) {
      k = maxEdge / math.max(cw, ch);
      cw = math.max(1, (cw * k).round());
      ch = math.max(1, (ch * k).round());
    }
    final scale = straightenScale(w, h, degrees);
    return _picture(cw, ch, (c) {
      c.scale(k);
      c.translate(-crop.left * w, -crop.top * h);
      c.translate(w / 2, h / 2);
      c.rotate(degrees * math.pi / 180);
      c.scale(scale);
      c.translate(-w / 2, -h / 2);
      c.drawImage(src, Offset.zero, Paint()..filterQuality = FilterQuality.high);
    });
  }

  /// Applies the adjustments into the pixels, for tools that draw on top.
  static ui.Image bake(ui.Image src, PhotoAdjust a) => apply(src, a);

  /// Hides [rect] (in pixels) by blurring, pixelating or blacking it out.
  static ui.Image redact(ui.Image src, Rect rect, RedactMode mode, {double strength = 50}) {
    final r = rect.intersect(Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()));
    if (r.isEmpty) return src.clone();
    final full = Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble());
    switch (mode) {
      case RedactMode.black:
        return _picture(src.width, src.height, (c) {
          c.drawImage(src, Offset.zero, Paint());
          c.drawRect(r, Paint()..color = const Color(0xFF000000));
        });
      case RedactMode.blur:
        final sigma = math.max(4.0, math.min(r.width, r.height) * (0.04 + strength / 100 * 0.16));
        return _picture(src.width, src.height, (c) {
          c.drawImage(src, Offset.zero, Paint());
          c.save();
          c.clipRect(r);
          c.drawImageRect(src, full, full, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp));
          c.restore();
        });
      case RedactMode.pixelate:
        final block = math.max(4.0, math.min(r.width, r.height) * (0.04 + strength / 100 * 0.16));
        final sw = math.max(1, (r.width / block).round()), sh = math.max(1, (r.height / block).round());
        final small = _picture(sw, sh, (c) => c.drawImageRect(src, r, Rect.fromLTWH(0, 0, sw.toDouble(), sh.toDouble()), Paint()..filterQuality = FilterQuality.medium));
        final out = _picture(src.width, src.height, (c) {
          c.drawImage(src, Offset.zero, Paint());
          c.drawImageRect(small, Rect.fromLTWH(0, 0, sw.toDouble(), sh.toDouble()), r, Paint()..filterQuality = FilterQuality.none);
        });
        small.dispose();
        return out;
    }
  }

  /// Draws [marks] (in pixels) on top of [src].
  static ui.Image drawMarks(ui.Image src, List<PhotoMark> marks) {
    return _picture(src.width, src.height, (c) {
      c.drawImage(src, Offset.zero, Paint());
      for (final m in marks) {
        m.paint(c);
      }
    });
  }
}

enum RedactMode {
  blur('Blur'),
  pixelate('Pixelate'),
  black('Black out');

  const RedactMode(this.label);
  final String label;
}

enum DrawKind {
  pen('Pen'),
  marker('Highlighter'),
  arrow('Arrow'),
  box('Box');

  const DrawKind(this.label);
  final String label;
}

/// Something drawn on the photo, in image pixels.
abstract class PhotoMark {
  void paint(Canvas c);
}

class StrokeMark extends PhotoMark {
  StrokeMark(this.kind, this.points, this.color, this.width);
  final DrawKind kind;
  final List<Offset> points;
  final Color color;
  final double width;

  @override
  void paint(Canvas c) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = kind == DrawKind.marker ? color.withValues(alpha: 0.4) : color
      ..strokeWidth = kind == DrawKind.marker ? width * 2.5 : width
      ..style = PaintingStyle.stroke
      ..strokeCap = kind == DrawKind.marker ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    switch (kind) {
      case DrawKind.pen:
      case DrawKind.marker:
        if (points.length == 1) {
          c.drawCircle(points.first, paint.strokeWidth / 2, Paint()..color = paint.color);
          return;
        }
        final path = Path()..moveTo(points.first.dx, points.first.dy);
        for (var i = 1; i < points.length; i++) {
          final mid = Offset.lerp(points[i - 1], points[i], 0.5)!;
          path.quadraticBezierTo(points[i - 1].dx, points[i - 1].dy, mid.dx, mid.dy);
        }
        path.lineTo(points.last.dx, points.last.dy);
        c.drawPath(path, paint);
      case DrawKind.arrow:
        final a = points.first, b = points.last;
        if ((b - a).distance < 1) return;
        c.drawLine(a, b, paint);
        final angle = (b - a).direction;
        final head = math.max(width * 3.5, 14.0);
        final path = Path()
          ..moveTo(b.dx, b.dy)
          ..lineTo(b.dx - head * math.cos(angle - 0.45), b.dy - head * math.sin(angle - 0.45))
          ..lineTo(b.dx - head * math.cos(angle + 0.45), b.dy - head * math.sin(angle + 0.45))
          ..close();
        c.drawPath(path, Paint()..color = color);
      case DrawKind.box:
        c.drawRect(Rect.fromPoints(points.first, points.last), paint);
    }
  }
}

class TextMark extends PhotoMark {
  TextMark(this.text, this.center, {required this.size, required this.color, this.background, this.bold = true, this.shadow = true});
  final String text;
  final Offset center;
  final double size;
  final Color color;
  final Color? background;
  final bool bold, shadow;

  @override
  void paint(Canvas c) {
    if (text.trim().isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Figtree',
          fontSize: size,
          height: 1.15,
          color: color,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          shadows: shadow && background == null ? [Shadow(color: const Color(0x99000000), blurRadius: size * 0.12, offset: Offset(0, size * 0.04))] : null,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();
    final topLeft = center - Offset(tp.width / 2, tp.height / 2);
    if (background != null) {
      final pad = size * 0.3;
      c.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(topLeft.dx - pad, topLeft.dy - pad * 0.6, tp.width + pad * 2, tp.height + pad * 1.2), Radius.circular(size * 0.2)),
        Paint()..color = background!,
      );
    }
    tp.paint(c, topLeft);
    tp.dispose();
  }
}

/// How much a picture turned by [degrees] must be zoomed so it still fills its frame.
double straightenScale(double w, double h, double degrees) {
  final a = (degrees * math.pi / 180).abs();
  final cos = math.cos(a), sin = math.sin(a);
  return math.max((w * cos + h * sin) / w, (w * sin + h * cos) / h);
}

/// The biggest crop of a given aspect ratio (width / height) that fits in a w×h frame, centred.
Rect aspectCrop(double w, double h, double ratio) {
  var cw = w, ch = w / ratio;
  if (ch > h) {
    ch = h;
    cw = h * ratio;
  }
  return Rect.fromLTWH((w - cw) / 2 / w, (h - ch) / 2 / h, cw / w, ch / h);
}

/// Reads a GPU image back as straight RGBA bytes (for tests and checks).
Future<Uint8List> imagePixels(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  return data!.buffer.asUint8List();
}
