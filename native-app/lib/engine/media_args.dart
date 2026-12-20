// Builds FFmpeg command lines for the audio and video tools. Pure Dart, so
// the choices are unit-tested; running them lives in core/media.dart.

enum AudioFormat {
  mp3('mp3', 'MP3'),
  m4a('m4a', 'M4A (AAC)'),
  wav('wav', 'WAV'),
  flac('flac', 'FLAC'),
  opus('opus', 'Opus'),
  ogg('ogg', 'OGG Vorbis');

  const AudioFormat(this.ext, this.label);
  final String ext;
  final String label;
  bool get lossless => this == wav || this == flac;
}

enum VideoFormat {
  mp4('mp4', 'MP4 (H.264)'),
  mov('mov', 'MOV (H.264)'),
  mkv('mkv', 'MKV (H.264)'),
  gif('gif', 'GIF animation');

  const VideoFormat(this.ext, this.label);
  final String ext;
  final String label;
}

enum MediaPlatform { android, macos }

class AudioJob {
  AudioJob({
    required this.input,
    required this.output,
    required this.format,
    this.bitrateK = 192,
    this.start,
    this.end,
    this.speed = 1.0,
    this.volume = 1.0,
    this.mono = false,
    this.sampleRate,
  });
  final String input, output;
  final AudioFormat format;
  final int bitrateK;
  final double? start, end; // seconds
  final double speed, volume;
  final bool mono;
  final int? sampleRate;
}

class VideoJob {
  VideoJob({
    required this.input,
    required this.output,
    required this.format,
    required this.platform,
    this.height,
    this.start,
    this.end,
    this.speed = 1.0,
    this.mute = false,
    this.quality = 1,
    this.sourceWidth,
    this.sourceHeight,
    this.fps,
    this.gifFps = 12,
    this.gifWidth = 480,
    this.softwareFallback = false,
  });
  final String input, output;
  final VideoFormat format;
  final MediaPlatform platform;
  final int? height; // target height, null keeps the original
  final double? start, end;
  final double speed;
  final bool mute;
  final int quality; // 0 = smaller, 1 = balanced, 2 = higher
  final int? sourceWidth, sourceHeight;
  final double? fps;
  final int gifFps, gifWidth;
  final bool softwareFallback; // use FFmpeg's built-in MPEG-4 encoder instead of the hardware one
}

String _num(double v) {
  final s = v.toStringAsFixed(3);
  return s.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// atempo accepts 0.5..100 per filter; chain it for slower speeds.
List<String> atempoChain(double speed) {
  final out = <String>[];
  var s = speed;
  while (s < 0.5) {
    out.add('atempo=0.5');
    s /= 0.5;
  }
  while (s > 100) {
    out.add('atempo=100');
    s /= 100;
  }
  if ((s - 1).abs() > 1e-6) out.add('atempo=${_num(s)}');
  return out;
}

List<String> _trim(double? start, double? end) => [
      if (start != null && start > 0) ...['-ss', _num(start)],
      if (end != null) ...['-to', _num(end)],
    ];

List<String> audioArgs(AudioJob j) {
  final filters = <String>[
    ...atempoChain(j.speed),
    if ((j.volume - 1).abs() > 1e-6) 'volume=${_num(j.volume)}',
  ];
  final codec = switch (j.format) {
    AudioFormat.mp3 => ['-c:a', 'libmp3lame', '-b:a', '${j.bitrateK}k'],
    AudioFormat.m4a => ['-c:a', 'aac', '-b:a', '${j.bitrateK}k', '-movflags', '+faststart'],
    AudioFormat.wav => ['-c:a', 'pcm_s16le'],
    AudioFormat.flac => ['-c:a', 'flac', '-compression_level', '5'],
    AudioFormat.opus => ['-c:a', 'libopus', '-b:a', '${j.bitrateK.clamp(16, 256)}k'],
    AudioFormat.ogg => ['-c:a', 'libvorbis', '-q:a', '${_vorbisQuality(j.bitrateK)}'],
  };
  return [
    '-hide_banner', '-y',
    ..._trim(j.start, j.end),
    '-i', j.input,
    '-vn', '-sn', '-dn',
    '-map_metadata', '0',
    if (filters.isNotEmpty) ...['-af', filters.join(',')],
    if (j.mono) ...['-ac', '1'],
    if (j.sampleRate != null) ...['-ar', '${j.sampleRate}'] else if (j.format == AudioFormat.opus) ...['-ar', '48000'],
    ...codec,
    j.output,
  ];
}

int _vorbisQuality(int kbps) => kbps <= 96 ? 2 : (kbps <= 128 ? 4 : (kbps <= 192 ? 6 : 8));

/// Bitrate for the hardware encoders, from the picture size and quality.
int videoBitrate(int width, int height, double fps, int quality) {
  const bitsPerPixel = [0.045, 0.075, 0.11];
  final bps = width * height * fps.clamp(15, 60) * bitsPerPixel[quality.clamp(0, 2)];
  return bps.clamp(250000, 40000000).round();
}

(int, int) scaledSize(int w, int h, int? targetHeight) {
  if (targetHeight == null || targetHeight >= h) return (w.isEven ? w : w - 1, h.isEven ? h : h - 1);
  var nw = (w * targetHeight / h).round();
  if (nw.isOdd) nw--;
  return (nw, targetHeight.isEven ? targetHeight : targetHeight - 1);
}

List<String> videoArgs(VideoJob j) {
  final speed = j.speed;
  if (j.format == VideoFormat.gif) {
    final setpts = (speed - 1).abs() > 1e-6 ? 'setpts=PTS/${_num(speed)},' : '';
    return [
      '-hide_banner', '-y',
      ..._trim(j.start, j.end),
      '-i', j.input,
      '-an', '-sn',
      '-filter_complex',
      '[0:v]${setpts}fps=${j.gifFps},scale=${j.gifWidth}:-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4',
      '-loop', '0',
      j.output,
    ];
  }
  final vf = <String>[
    if ((speed - 1).abs() > 1e-6) 'setpts=PTS/${_num(speed)}',
    if (j.height != null) 'scale=-2:${j.height}' else 'scale=trunc(iw/2)*2:trunc(ih/2)*2',
    'format=yuv420p',
  ];
  final w = j.sourceWidth ?? 1280, h = j.sourceHeight ?? 720;
  final (ow, oh) = scaledSize(w, h, j.height);
  final fps = (j.fps ?? 30) * speed;
  final bitrate = videoBitrate(ow, oh, fps, j.quality);
  final List<String> encoder;
  if (j.softwareFallback) {
    encoder = ['-c:v', 'mpeg4', '-q:v', '${[6, 4, 2][j.quality.clamp(0, 2)]}'];
  } else if (j.platform == MediaPlatform.macos) {
    // On the Mac, FFmpeg only unpacks files macOS cannot open into a near-lossless MOV;
    // AVFoundation then encodes H.264 on the Mac's media engine (see core/video_encode.dart).
    encoder = ['-c:v', 'mpeg4', '-q:v', '2'];
  } else {
    // MediaCodec: the phone's hardware video encoder.
    encoder = ['-c:v', 'h264_mediacodec', '-b:v', '$bitrate', '-g', '${(fps * 2).round()}'];
  }
  final macMezzanine = j.platform == MediaPlatform.macos && !j.softwareFallback;
  final audio = j.mute
      ? ['-an']
      : [
          if ((speed - 1).abs() > 1e-6) ...['-af', atempoChain(speed).join(',')],
          if (macMezzanine) ...['-c:a', 'pcm_s16le'] else ...['-c:a', 'aac', '-b:a', j.quality == 0 ? '96k' : '160k'],
        ];
  return [
    '-hide_banner', '-y',
    ..._trim(j.start, j.end),
    '-i', j.input,
    '-map', '0:v:0', if (!j.mute) ...['-map', '0:a:0?'],
    '-sn', '-dn',
    '-vf', vf.join(','),
    ...encoder,
    ...audio,
    if (j.format == VideoFormat.mp4 || j.format == VideoFormat.mov) ...['-movflags', '+faststart'],
    j.output,
  ];
}

/// Reads "HH:MM:SS.ms", "MM:SS" or seconds. Empty text gives null.
double? parseTime(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final parts = t.split(':');
  if (parts.length > 3) throw FormatException('"$t" is not a time like 1:30 or 90.');
  var seconds = 0.0;
  for (final p in parts) {
    final v = double.tryParse(p.trim());
    if (v == null || v < 0) throw FormatException('"$t" is not a time like 1:30 or 90.');
    seconds = seconds * 60 + v;
  }
  return seconds;
}

String formatDuration(double seconds) {
  final s = seconds.round();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}' : '$m:${sec.toString().padLeft(2, '0')}';
}
