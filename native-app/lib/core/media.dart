import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_audio/statistics.dart';

import '../engine/media_args.dart';

MediaPlatform get currentMediaPlatform => Platform.isMacOS ? MediaPlatform.macos : MediaPlatform.android;

class MediaInfo {
  MediaInfo({this.duration, this.width, this.height, this.fps, this.hasVideo = false, this.hasAudio = false, this.videoCodec, this.audioCodec});
  final double? duration;
  final int? width, height;
  final double? fps;
  final bool hasVideo, hasAudio;
  final String? videoCodec, audioCodec;

  String describe() {
    final parts = <String>[
      if (duration != null) formatDuration(duration!),
      if (hasVideo && width != null) '$width × $height',
      if (videoCodec != null) videoCodec!.toUpperCase(),
      if (audioCodec != null) audioCodec!.toUpperCase(),
    ];
    return parts.join(' · ');
  }
}

double? _rate(String? r) {
  if (r == null) return null;
  final p = r.split('/');
  if (p.length == 2) {
    final a = double.tryParse(p[0]), b = double.tryParse(p[1]);
    if (a != null && b != null && b != 0) return a / b;
  }
  return double.tryParse(r);
}

Future<MediaInfo> probeMedia(String path) async {
  final session = await FFprobeKit.getMediaInformation(path);
  final info = session.getMediaInformation();
  if (info == null) throw FormatException('${path.split(Platform.pathSeparator).last} is not an audio or video file this app can read.');
  final streams = info.getStreams();
  final v = streams.where((s) => s.getType() == 'video' && s.getAllProperties()?['disposition']?['attached_pic'] != 1).firstOrNull;
  final a = streams.where((s) => s.getType() == 'audio').firstOrNull;
  return MediaInfo(
    duration: double.tryParse(info.getDuration() ?? ''),
    width: v?.getWidth(),
    height: v?.getHeight(),
    fps: _rate(v?.getAverageFrameRate()) ?? _rate(v?.getRealFrameRate()),
    hasVideo: v != null,
    hasAudio: a != null,
    videoCodec: v?.getCodec(),
    audioCodec: a?.getCodec(),
  );
}

/// The full FFmpeg log of the last run that succeeded, for checks and on-device tests.
String lastFfmpegLog = '';

/// Runs FFmpeg and reports progress as a fraction of [duration] seconds.
Future<void> runFfmpeg(List<String> args, {double? duration, void Function(double fraction)? onProgress}) async {
  final done = Completer<void>();
  await FFmpegKit.executeWithArgumentsAsync(args, (session) async {
    final rc = await session.getReturnCode();
    if (ReturnCode.isSuccess(rc)) {
      lastFfmpegLog = await session.getAllLogsAsString() ?? '';
      done.complete();
    } else if (ReturnCode.isCancel(rc)) {
      done.completeError(const FormatException('Cancelled.'));
    } else {
      final logs = await session.getAllLogsAsString() ?? '';
      final lines = logs.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
      final reason = lines.lastWhere((l) => RegExp(r'error|invalid|not|fail|unable', caseSensitive: false).hasMatch(l), orElse: () => lines.isEmpty ? 'unknown error' : lines.last);
      done.completeError(MediaException(reason, logs));
    }
  }, null, (Statistics s) {
    if (duration != null && duration > 0 && onProgress != null) onProgress((s.getTime() / 1000 / duration).clamp(0, 1));
  });
  return done.future;
}

Future<void> cancelMedia() => FFmpegKit.cancel();

class MediaException implements Exception {
  MediaException(this.reason, this.log);
  final String reason;
  final String log;
  @override
  String toString() => 'The media engine stopped: $reason';
}
