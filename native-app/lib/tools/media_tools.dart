import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/io.dart';
import '../core/media.dart';
import '../core/widgets.dart';
import '../engine/media_args.dart';
import '../theme.dart';

const audioInputs = ['mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg', 'oga', 'opus', 'wma', 'amr', 'aiff', 'aif', 'caf', 'mka', 'ac3', 'm4b'];
const videoInputs = ['mp4', 'mov', 'mkv', 'avi', 'webm', 'm4v', '3gp', 'wmv', 'flv', 'ts', 'mts', 'm2ts', 'mpeg', 'mpg', 'gif'];

/// FFmpeg reads files by path; content addresses are copied first.
Future<String> _pathOf(InputFile f) => f.localPath();

class _TrimFields extends StatelessWidget {
  const _TrimFields({required this.start, required this.end});
  final TextEditingController start, end;

  @override
  Widget build(BuildContext context) {
    final f = [FilteringTextInputFormatter.allow(RegExp(r'[0-9:.]'))];
    return Row(children: [
      Expanded(child: TextField(controller: start, inputFormatters: f, decoration: const InputDecoration(labelText: 'Start (optional)', hintText: 'e.g. 0:30'))),
      const SizedBox(width: 12),
      Expanded(child: TextField(controller: end, inputFormatters: f, decoration: const InputDecoration(labelText: 'End (optional)', hintText: 'e.g. 2:15'))),
    ]);
  }
}

final _speeds = <double, String>{0.5: '0.5×', 0.75: '0.75×', 1.0: '1×', 1.25: '1.25×', 1.5: '1.5×', 2.0: '2×'};

// ------------------------------------------------------------ audio

class AudioConvertTool extends StatefulWidget {
  const AudioConvertTool({super.key, this.extractFromVideo = false});
  final bool extractFromVideo;
  @override
  State<AudioConvertTool> createState() => _AudioConvertToolState();
}

class _AudioConvertToolState extends State<AudioConvertTool> with ToolRunner {
  final files = <InputFile>[];
  final infos = <String, MediaInfo>{};
  AudioFormat format = AudioFormat.mp3;
  int bitrate = 192;
  double speed = 1, volume = 1;
  bool mono = false;
  final start = TextEditingController(), end = TextEditingController();

  Future<void> _pick() async {
    try {
      final picked = await pickInputs(extensions: widget.extractFromVideo ? videoInputs : [...audioInputs, ...videoInputs]);
      setState(() => files.addAll(picked));
      for (final f in picked) {
        try {
          final info = await probeMedia(await _pathOf(f));
          if (mounted) setState(() => infos[f.name] = info);
        } catch (_) {}
      }
    } catch (e) {
      showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      title: widget.extractFromVideo ? 'Extract Audio from Video' : 'Audio Converter',
      description: widget.extractFromVideo
          ? 'Save the sound of a video as MP3, M4A, WAV, FLAC, Opus or OGG.'
          : 'Convert, cut and speed up audio: MP3, M4A, WAV, FLAC, Opus and OGG. Video files work too; their sound is kept.',
      children: [
        FilePickArea(files: files, hint: widget.extractFromVideo ? 'MP4, MOV, MKV, WebM, AVI and more' : 'MP3, M4A, WAV, FLAC, OGG, Opus, AMR or a video', onPick: _pick, onRemove: (i) => setState(() => files.removeAt(i))),
        if (infos.isNotEmpty)
          SectionCard(
            title: 'Files',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final f in files)
                if (infos[f.name] != null) Text('${f.name}: ${infos[f.name]!.describe()}', style: const TextStyle(color: OmniColors.ink2)),
            ]),
          ),
        SectionCard(
          title: 'Options',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow<AudioFormat>(label: 'Format', options: {for (final f in AudioFormat.values) f: f.label}, value: format, onChanged: (v) => setState(() => format = v)),
            if (!format.lossless)
              ChoiceRow<int>(label: 'Quality', options: const {96: '96 kbps', 128: '128 kbps', 192: '192 kbps', 256: '256 kbps', 320: '320 kbps'}, value: bitrate, onChanged: (v) => setState(() => bitrate = v)),
            _TrimFields(start: start, end: end),
            const SizedBox(height: 12),
            ChoiceRow<double>(label: 'Speed', options: _speeds, value: speed, onChanged: (v) => setState(() => speed = v)),
            LabeledSlider(label: 'Volume', value: volume, min: 0, max: 3, divisions: 30, format: (v) => '${(v * 100).round()}%', onChanged: (v) => setState(() => volume = v)),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Mono (one channel)'), value: mono, onChanged: (v) => setState(() => mono = v)),
            RunBar(label: 'Convert', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty) ResultsPanel(outputs: outputs, took: took),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        final s = parseTime(start.text), e = parseTime(end.text);
        if (s != null && e != null && e <= s) throw const FormatException('The end time must be after the start time.');
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          final path = await _pathOf(f);
          final info = infos[f.name] ?? await probeMedia(path);
          if (!info.hasAudio) throw FormatException('${f.name} has no sound to convert.');
          final target = await out.reserve('${f.stem}.${format.ext}');
          final total = ((e ?? info.duration ?? 0) - (s ?? 0)) / speed;
          final args = audioArgs(AudioJob(input: path, output: target.path, format: format, bitrateK: bitrate, start: s, end: e, speed: speed, volume: volume, mono: mono));
          await runFfmpeg(args, duration: total, onProgress: (p) => setProgress('Converting ${f.name} (${i + 1} of ${files.length}): ${(p * 100).round()}%'));
          await out.adopt(target);
        }
      });
}

// ------------------------------------------------------------ video

class VideoConvertTool extends StatefulWidget {
  const VideoConvertTool({super.key, this.gif = false});
  final bool gif;
  @override
  State<VideoConvertTool> createState() => _VideoConvertToolState();
}

class _VideoConvertToolState extends State<VideoConvertTool> with ToolRunner {
  final files = <InputFile>[];
  final infos = <String, MediaInfo>{};
  late VideoFormat format = widget.gif ? VideoFormat.gif : VideoFormat.mp4;
  int? height;
  int quality = 1;
  double speed = 1;
  bool mute = false;
  int gifWidth = 480, gifFps = 12;
  final start = TextEditingController(), end = TextEditingController();
  final notes = <String>[];

  Future<void> _pick() async {
    try {
      final picked = await pickInputs(extensions: videoInputs);
      setState(() => files.addAll(picked));
      for (final f in picked) {
        try {
          final info = await probeMedia(await _pathOf(f));
          if (mounted) setState(() => infos[f.name] = info);
        } catch (_) {}
      }
    } catch (e) {
      showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isGif = format == VideoFormat.gif;
    return ToolPage(
      title: widget.gif ? 'Video to GIF' : 'Video Converter',
      description: widget.gif
          ? 'Turn a clip into an animated GIF with a colour palette made for that clip.'
          : 'Convert, shrink, cut and speed up videos. Encoding runs on your device\'s video chip, so it is fast and light on the battery.',
      children: [
        FilePickArea(files: files, hint: 'MP4, MOV, MKV, WebM, AVI, 3GP and more', onPick: _pick, onRemove: (i) => setState(() => files.removeAt(i))),
        if (infos.isNotEmpty)
          SectionCard(
            title: 'Files',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final f in files)
                if (infos[f.name] != null) Text('${f.name}: ${infos[f.name]!.describe()}', style: const TextStyle(color: OmniColors.ink2)),
            ]),
          ),
        SectionCard(
          title: 'Options',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (!widget.gif) ChoiceRow<VideoFormat>(label: 'Format', options: {for (final f in VideoFormat.values) f: f.label}, value: format, onChanged: (v) => setState(() => format = v)),
            if (!isGif) ...[
              ChoiceRow<int?>(label: 'Size', options: const {null: 'Original', 1080: '1080p', 720: '720p', 480: '480p', 360: '360p'}, value: height, onChanged: (v) => setState(() => height = v)),
              ChoiceRow<int>(label: 'Quality', options: const {0: 'Smaller file', 1: 'Balanced', 2: 'Higher quality'}, value: quality, onChanged: (v) => setState(() => quality = v)),
            ] else ...[
              ChoiceRow<int>(label: 'Width', options: const {320: '320 px', 480: '480 px', 640: '640 px', 800: '800 px'}, value: gifWidth, onChanged: (v) => setState(() => gifWidth = v)),
              ChoiceRow<int>(label: 'Frames per second', options: const {8: '8', 12: '12', 15: '15', 20: '20'}, value: gifFps, onChanged: (v) => setState(() => gifFps = v)),
            ],
            _TrimFields(start: start, end: end),
            const SizedBox(height: 12),
            ChoiceRow<double>(label: 'Speed', options: _speeds, value: speed, onChanged: (v) => setState(() => speed = v)),
            if (!isGif) SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Remove sound'), value: mute, onChanged: (v) => setState(() => mute = v)),
            RunBar(label: 'Convert', onRun: _go, busy: busy, progress: progress, enabled: files.isNotEmpty),
          ]),
        ),
        if (error != null) MessageBanner.error(error!),
        if (outputs.isNotEmpty)
          ResultsPanel(outputs: outputs, took: took, extra: notes.isEmpty ? null : Text(notes.join('\n'), style: const TextStyle(color: OmniColors.ink2))),
      ],
    );
  }

  Future<void> _go() => run((out) async {
        notes.clear();
        final s = parseTime(start.text), e = parseTime(end.text);
        if (s != null && e != null && e <= s) throw const FormatException('The end time must be after the start time.');
        for (var i = 0; i < files.length; i++) {
          final f = files[i];
          final path = await _pathOf(f);
          final info = infos[f.name] ?? await probeMedia(path);
          if (!info.hasVideo) throw FormatException('${f.name} has no video picture. Use the Audio Converter for sound files.');
          final total = ((e ?? info.duration ?? 0) - (s ?? 0)) / speed;
          VideoJob job(String output, {bool software = false}) => VideoJob(
                input: path,
                output: output,
                format: format,
                platform: currentMediaPlatform,
                height: height,
                start: s,
                end: e,
                speed: speed,
                mute: mute || !info.hasAudio,
                quality: quality,
                sourceWidth: info.width,
                sourceHeight: info.height,
                fps: info.fps,
                gifFps: gifFps,
                gifWidth: gifWidth,
                softwareFallback: software,
              );
          final target = await out.reserve('${f.stem}${height == null || format == VideoFormat.gif ? '' : '_${height}p'}.${format.ext}');
          void progressText(double p) => setProgress('Converting ${f.name} (${i + 1} of ${files.length}): ${(p * 100).round()}%');
          try {
            await runFfmpeg(videoArgs(job(target.path)), duration: total, onProgress: progressText);
          } on MediaException {
            if (format == VideoFormat.gif) rethrow;
            // Some devices refuse a size or format in the hardware encoder; fall back to the software one.
            if (await target.exists()) await target.delete();
            await runFfmpeg(videoArgs(job(target.path, software: true)), duration: total, onProgress: progressText);
            notes.add('${f.name}: the video chip could not take this file, so the software encoder (MPEG-4) was used.');
          }
          await out.adopt(target);
        }
      });
}
