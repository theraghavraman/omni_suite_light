import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../engine/media_args.dart';
import 'media.dart';

/// What did the encoding, for the results panel and the on-device test.
class VideoEncodeResult {
  const VideoEncodeResult(this.encoder, {this.hardware = true});
  final String encoder;
  final bool hardware;
}

/// The Mac's own video engine (AVFoundation with VideoToolbox), reached through
/// the app's native channel.
class AppleVideo {
  static const _channel = MethodChannel('omni/native');
  static void Function(double fraction)? _onProgress;
  static bool _listening = false;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'videoProgress') _onProgress?.call((call.arguments as num).toDouble());
      return null;
    });
  }

  static Future<bool> canRead(String path) async {
    try {
      return await _channel.invokeMethod<bool>('videoReadable', {'path': path}) ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// Encodes H.264 into an MP4 or MOV file. Returns whether the Mac has a hardware encoder.
  static Future<bool> encode({
    required String input,
    required String output,
    double? start,
    double? end,
    double speed = 1,
    bool mute = false,
    int? height,
    required int bitrate,
    int audioBitrate = 160000,
    void Function(double fraction)? onProgress,
  }) async {
    _listen();
    _onProgress = onProgress;
    try {
      final info = await _channel.invokeMapMethod<String, Object?>('encodeVideo', {
        'input': input,
        'output': output,
        'start': start,
        'end': end,
        'speed': speed,
        'mute': mute,
        'height': height,
        'bitrate': bitrate,
        'audioBitrate': audioBitrate,
      });
      return info?['hardware'] == true;
    } on PlatformException catch (e) {
      throw MediaException(e.message ?? e.code, e.details?.toString() ?? '');
    } finally {
      _onProgress = null;
    }
  }

  static Future<void> cancel() async {
    try {
      await _channel.invokeMethod('cancelVideo');
    } on PlatformException {
      // Nothing is running.
    }
  }
}

/// Converts one video for [job], on the device's video hardware where it can.
///
/// Android: FFmpeg with the phone's MediaCodec H.264 encoder.
/// macOS: AVFoundation with VideoToolbox. Files macOS cannot open (MKV, WebM, AVI...)
/// are first unpacked by FFmpeg into a near-lossless MOV, then encoded by the Mac.
/// If the hardware path fails, FFmpeg's software MPEG-4 encoder is used instead.
Future<VideoEncodeResult> encodeVideo(VideoJob job, {double? duration, void Function(double fraction)? onProgress}) async {
  if (job.format == VideoFormat.gif) {
    await runFfmpeg(videoArgs(job), duration: duration, onProgress: onProgress);
    return const VideoEncodeResult('GIF palette encoder', hardware: false);
  }
  if (job.platform == MediaPlatform.macos) {
    try {
      return await _encodeOnMac(job, duration: duration, onProgress: onProgress);
    } on MediaException {
      // Fall through to the software encoder below.
    }
  } else {
    try {
      await runFfmpeg(videoArgs(job), duration: duration, onProgress: onProgress);
      if (await _hasPicture(job.output)) return const VideoEncodeResult('H.264 on the phone\'s video chip (MediaCodec)');
      hardwareLog = lastFfmpegLog;
    } on MediaException catch (e) {
      // Some phones refuse a size or format in the hardware encoder.
      hardwareLog = e.log;
    }
  }
  final out = File(job.output);
  if (await out.exists()) await out.delete();
  await runFfmpeg(videoArgs(_copy(job, softwareFallback: true)), duration: duration, onProgress: onProgress);
  return const VideoEncodeResult('MPEG-4 software encoder', hardware: false);
}

/// FFmpeg's log from the last hardware attempt that did not give a usable file.
String hardwareLog = '';

/// A video chip can finish without writing any frames; check that the file has a picture.
Future<bool> _hasPicture(String path) async {
  try {
    final info = await probeMedia(path);
    return info.hasVideo && (info.height ?? 0) > 0 && (info.duration ?? 0) > 0;
  } catch (_) {
    return false;
  }
}

Future<VideoEncodeResult> _encodeOnMac(VideoJob job, {double? duration, void Function(double fraction)? onProgress}) async {
  final temp = Directory(p.join((await getTemporaryDirectory()).path, 'omni_video'));
  await temp.create(recursive: true);
  final stamp = DateTime.now().microsecondsSinceEpoch;
  // AVFoundation writes MP4 and MOV. For MKV it writes an MP4 that FFmpeg then repackages without re-encoding.
  final appleOut = job.format == VideoFormat.mkv ? p.join(temp.path, 'out_$stamp.mp4') : job.output;
  final (w, h) = scaledSize(job.sourceWidth ?? 1280, job.sourceHeight ?? 720, job.height);
  final fps = ((job.fps ?? 30) * job.speed).clamp(1, 60).toDouble();
  final bitrate = videoBitrate(w, h, fps, job.quality);
  final audioBitrate = job.quality == 0 ? 96000 : 160000;
  final cleanup = <String>[];
  try {
    bool hardware;
    if (await AppleVideo.canRead(job.input)) {
      hardware = await AppleVideo.encode(
        input: job.input,
        output: appleOut,
        start: job.start,
        end: job.end,
        speed: job.speed,
        mute: job.mute,
        height: job.height,
        bitrate: bitrate,
        audioBitrate: audioBitrate,
        onProgress: onProgress,
      );
    } else {
      // FFmpeg cuts, resizes and changes speed while unpacking; the Mac then encodes H.264.
      final mezzanine = p.join(temp.path, 'mezz_$stamp.mov');
      cleanup.add(mezzanine);
      await runFfmpeg(
        videoArgs(_copy(job, output: mezzanine, format: VideoFormat.mov)),
        duration: duration,
        onProgress: onProgress == null ? null : (f) => onProgress(f * 0.5),
      );
      hardware = await AppleVideo.encode(
        input: mezzanine,
        output: appleOut,
        mute: job.mute,
        bitrate: bitrate,
        audioBitrate: audioBitrate,
        onProgress: onProgress == null ? null : (f) => onProgress(0.5 + f * 0.5),
      );
    }
    if (appleOut != job.output) {
      cleanup.add(appleOut);
      await runFfmpeg(['-hide_banner', '-y', '-i', appleOut, '-map', '0', '-c', 'copy', job.output]);
    }
    return VideoEncodeResult(
      hardware ? 'H.264 on the Mac\'s media engine (VideoToolbox)' : 'H.264 with Apple\'s VideoToolbox (this Mac has no H.264 chip)',
      hardware: hardware,
    );
  } finally {
    for (final path in cleanup) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
  }
}

VideoJob _copy(VideoJob j, {String? output, VideoFormat? format, bool? softwareFallback}) => VideoJob(
      input: j.input,
      output: output ?? j.output,
      format: format ?? j.format,
      platform: j.platform,
      height: j.height,
      start: j.start,
      end: j.end,
      speed: j.speed,
      mute: j.mute,
      quality: j.quality,
      sourceWidth: j.sourceWidth,
      sourceHeight: j.sourceHeight,
      fps: j.fps,
      gifFps: j.gifFps,
      gifWidth: j.gifWidth,
      softwareFallback: softwareFallback ?? j.softwareFallback,
    );
