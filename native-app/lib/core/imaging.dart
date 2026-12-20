import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;

/// Output image formats. JPEG, WebP and HEIC are encoded by the operating
/// system's own codecs (Android Bitmap / HeifWriter, macOS ImageIO), PNG by
/// the Flutter engine, and BMP, TIFF and GIF on a background core.
enum ImgFormat {
  jpeg('jpg', 'JPG'),
  png('png', 'PNG'),
  webp('webp', 'WebP'),
  heic('heic', 'HEIC'),
  bmp('bmp', 'BMP'),
  tiff('tiff', 'TIFF'),
  gif('gif', 'GIF');

  const ImgFormat(this.ext, this.label);
  final String ext;
  final String label;

  bool get lossy => this == jpeg || this == webp || this == heic;

  /// macOS has no WebP encoder; Android writes HEIC only on Android 9+.
  bool get available {
    if (this == webp) return Platform.isAndroid;
    return true;
  }

  static List<ImgFormat> get usable => values.where((f) => f.available).toList();
}

const imageInputExtensions = ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif', 'tif', 'tiff', 'tga', 'ico', 'avif'];

/// Decodes any supported image into a GPU-ready [ui.Image], optionally
/// scaled while decoding (the engine scales during decode, which is fast).
Future<ui.Image> decodeImage(Uint8List bytes, {int? width, int? height}) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: width, targetHeight: height, allowUpscaling: true);
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } catch (_) {
    // Formats the engine cannot read (TIFF, TGA, ICO...) go through the image package.
    final raw = await Isolate.run(() {
      final d = img.decodeImage(bytes);
      if (d == null) throw const FormatException('This image format could not be read.');
      final rgba = d.convert(format: img.Format.uint8, numChannels: 4);
      return (rgba.width, rgba.height, Uint8List.fromList(rgba.getBytes(order: img.ChannelOrder.rgba)));
    });
    final full = await _fromPixels(raw.$3, raw.$1, raw.$2);
    if (width == null && height == null) return full;
    final w = width ?? (full.width * height! / full.height).round();
    final h = height ?? (full.height * width! / full.width).round();
    return _scale(full, w, h);
  }
}

Future<ui.Image> _fromPixels(Uint8List rgba, int w, int h) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final desc = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
  final codec = await desc.instantiateCodec();
  final frame = await codec.getNextFrame();
  return frame.image;
}

Future<ui.Image> _scale(ui.Image src, int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawImageRect(
    src,
    ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final pic = recorder.endRecording();
  final out = await pic.toImage(w, h);
  pic.dispose();
  return out;
}

/// Puts the image on a white background (for JPEG and other formats without transparency).
Future<ui.Image> flattenOnWhite(ui.Image src) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
  canvas.drawImage(src, ui.Offset.zero, ui.Paint());
  final pic = recorder.endRecording();
  final out = await pic.toImage(src.width, src.height);
  pic.dispose();
  return out;
}

Future<Uint8List> encodeImage(ui.Image image, ImgFormat format, {int quality = 90}) async {
  if (format == ImgFormat.png) {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }
  if (format.lossy) {
    final flat = format == ImgFormat.jpeg ? await flattenOnWhite(image) : image;
    final png = (await flat.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    if (!identical(flat, image)) flat.dispose();
    final cf = switch (format) {
      ImgFormat.webp => CompressFormat.webp,
      ImgFormat.heic => CompressFormat.heic,
      _ => CompressFormat.jpeg,
    };
    final out = await FlutterImageCompress.compressWithList(
      png,
      minWidth: image.width,
      minHeight: image.height,
      quality: quality,
      format: cf,
      autoCorrectionAngle: false,
    );
    if (out.isEmpty) throw FormatException('${format.label} could not be written on this device.');
    return out;
  }
  final raw = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
  final w = image.width, h = image.height;
  return Isolate.run(() {
    final im = img.Image.fromBytes(width: w, height: h, bytes: raw.buffer, numChannels: 4, order: img.ChannelOrder.rgba);
    return switch (format) {
      ImgFormat.bmp => img.encodeBmp(im),
      ImgFormat.tiff => img.encodeTiff(im),
      ImgFormat.gif => img.encodeGif(im),
      _ => throw StateError('unreachable'),
    };
  });
}
