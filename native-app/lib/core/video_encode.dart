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

/// The system's own video engine, reached through the app's native channel:
/// AVFoundation with VideoToolbox on the Mac, Media3 Transformer with MediaCodec on Android.
class NativeVideo {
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

  /// Encodes H.264 into an MP4 (or MOV on the Mac). Returns whether a hardware encoder did it.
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
      lastNativeEncoder = info?['encoder'] as String? ?? '';
      return info?['hardware'] == true;
    } on PlatformException catch (e) {
      throw MediaException(e.message ?? e.code, e.details?.toString() ?? '');
    } on MissingPluginException catch (e) {
      throw MediaException(e.message ?? 'No native video engine', '');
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

/// The codec name the native engine reported last (Android gives one, like c2.qti.avc.encoder).
String lastNativeEncoder = '';

/// Converts one video for [job] on the device's video chip where it can.
///
/// The system's own engine does the H.264 encoding: AVFoundation (VideoToolbox) on the
/// Mac, Media3 Transformer (MediaCodec) on Android. Files that engine cannot open, such as
/// WebM on the Mac or AVI on Android, are first unpacked by FFmpeg into a near-lossless
/// file. If the native path fails, FFmpeg's software MPEG-4 encoder is used instead.
Future<VideoEncodeResult> encodeVideo(VideoJob job, {double? duration, void Function(double fraction)? onProgress}) async {
  if (job.format == VideoFormat.gif) {
    await runFfmpeg(videoArgs(job), duration: duration, onProgress: onProgress);
    return const VideoEncodeResult('GIF palette encoder', hardware: false);
  }
  try {
    return await _encodeNative(job, duration: duration, onProgress: onProgress);
  } on MediaException catch (e) {
    hardwareLog = '${e.reason}\n${e.log}';
  }
  final out = File(job.output);
  if (await out.exists()) await out.delete();
  await runFfmpeg(videoArgs(_copy(job, softwareFallback: true)), duration: duration, onProgress: onProgress);
  return const VideoEncodeResult('MPEG-4 software encoder', hardware: false);
}

/// Why the last native attempt failed, for checks and on-device tests.
String hardwareLog = '';

Future<VideoEncodeResult> _encodeNative(VideoJob job, {double? duration, void Function(double fraction)? onProgress}) async {
  final mac = job.platform == MediaPlatform.macos;
  final temp = Directory(p.join((await getTemporaryDirectory()).path, 'omni_video'));
  await temp.create(recursive: true);
  final stamp = DateTime.now().microsecondsSinceEpoch;
  // The Mac writes MP4 and MOV; Android writes MP4. Other containers are repackaged by FFmpeg without re-encoding.
  final nativeWrites = job.format == VideoFormat.mp4 || (mac && job.format == VideoFormat.mov);
  final nativeOut = nativeWrites ? job.output : p.join(temp.path, 'out_$stamp.mp4');
  final srcW = job.sourceWidth ?? 1280, srcH = job.sourceHeight ?? 720;
  final height = job.height != null && job.height! < srcH ? job.height : null;
  final (w, h) = scaledSize(srcW, srcH, height);
  final fps = ((job.fps ?? 30) * job.speed).clamp(1, 60).toDouble();
  final bitrate = videoBitrate(w, h, fps, job.quality);
  final audioBitrate = job.quality == 0 ? 96000 : 160000;
  final cleanup = <String>[];
  try {
    bool hardware;
    Future<bool> direct() => NativeVideo.encode(
          input: job.input,
          output: nativeOut,
          start: job.start,
          end: job.end,
          speed: job.speed,
          mute: job.mute,
          height: height,
          bitrate: bitrate,
          audioBitrate: audioBitrate,
          onProgress: onProgress,
        );
    Future<bool> viaHandOff() async {
      // FFmpeg cuts, resizes and changes speed while unpacking; the video chip then encodes H.264.
      final handOff = p.join(temp.path, 'handoff_$stamp.${mac ? 'mov' : 'mp4'}');
      cleanup.add(handOff);
      await runFfmpeg(
        videoArgs(_copy(job, output: handOff, format: mac ? VideoFormat.mov : VideoFormat.mp4)),
        duration: duration,
        onProgress: onProgress == null ? null : (f) => onProgress(f * 0.5),
      );
      return NativeVideo.encode(
        input: handOff,
        output: nativeOut,
        mute: job.mute,
        bitrate: bitrate,
        audioBitrate: audioBitrate,
        onProgress: onProgress == null ? null : (f) => onProgress(0.5 + f * 0.5),
      );
    }

    if (await NativeVideo.canRead(job.input)) {
      try {
        hardware = await direct();
      } on MediaException {
        hardware = await viaHandOff();
      }
    } else {
      hardware = await viaHandOff();
    }
    if (nativeOut != job.output) {
      cleanup.add(nativeOut);
      await runFfmpeg(['-hide_banner', '-y', '-i', nativeOut, '-map', '0', '-c', 'copy', job.output]);
    }
    final where = mac ? 'the Mac\'s media engine (VideoToolbox)' : 'the phone\'s video chip (MediaCodec)';
    return VideoEncodeResult(
      hardware ? 'H.264 on $where' : 'H.264 with ${mac ? 'VideoToolbox' : 'MediaCodec'} in software, as this device has no H.264 chip',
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
