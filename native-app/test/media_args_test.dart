import 'package:flutter_test/flutter_test.dart';
import 'package:omni_suite/engine/media_args.dart';

void main() {
  test('audio: trim, speed, volume, mono and codec', () {
    final a = audioArgs(AudioJob(input: 'in.wav', output: 'out.mp3', format: AudioFormat.mp3, bitrateK: 128, start: 5, end: 65.5, speed: 1.5, volume: 0.8, mono: true));
    expect(a, containsAllInOrder(['-ss', '5', '-to', '65.5', '-i', 'in.wav', '-vn']));
    expect(a, containsAllInOrder(['-af', 'atempo=1.5,volume=0.8', '-ac', '1', '-c:a', 'libmp3lame', '-b:a', '128k', 'out.mp3']));
    final o = audioArgs(AudioJob(input: 'i', output: 'o.opus', format: AudioFormat.opus));
    expect(o, containsAllInOrder(['-ar', '48000', '-c:a', 'libopus']));
    expect(audioArgs(AudioJob(input: 'i', output: 'o.flac', format: AudioFormat.flac)), isNot(contains('-af')));
  });

  test('slow speeds chain atempo filters', () {
    expect(atempoChain(0.25), ['atempo=0.5', 'atempo=0.5']);
    expect(atempoChain(1), isEmpty);
    expect(atempoChain(2), ['atempo=2']);
  });

  test('video args: a near-lossless hand-off to the system video engine', () {
    final android = videoArgs(VideoJob(input: 'i.mov', output: 'o.mp4', format: VideoFormat.mp4, platform: MediaPlatform.android, height: 720, sourceWidth: 1920, sourceHeight: 1080, fps: 30));
    expect(android, containsAllInOrder(['-c:v', 'mpeg4', '-q:v', '2', '-c:a', 'aac', '-b:a', '256k']));
    expect(android, containsAllInOrder(['-vf', 'scale=-2:720,format=yuv420p']));
    expect(android, contains('+faststart'));
    final mac = videoArgs(VideoJob(input: 'i', output: 'o.mov', format: VideoFormat.mov, platform: MediaPlatform.macos, speed: 2, mute: true));
    expect(mac, containsAllInOrder(['-c:v', 'mpeg4', '-q:v', '2']));
    expect(mac, contains('-an'));
    expect(mac.join(' '), contains('setpts=PTS/2'));
    final soft = videoArgs(VideoJob(input: 'i', output: 'o.mkv', format: VideoFormat.mkv, platform: MediaPlatform.android, softwareFallback: true));
    expect(soft, containsAllInOrder(['-c:v', 'mpeg4']));
  });

  test('GIF uses a palette', () {
    final g = videoArgs(VideoJob(input: 'i', output: 'o.gif', format: VideoFormat.gif, platform: MediaPlatform.android, gifFps: 10, gifWidth: 320));
    expect(g.join(' '), contains('fps=10,scale=320:-2'));
    expect(g.join(' '), contains('palettegen'));
  });

  test('bitrate and sizes', () {
    expect(videoBitrate(1280, 720, 30, 1), 2073600);
    expect(scaledSize(1921, 1081, null), (1920, 1080));
    expect(scaledSize(1920, 1080, 480), (852, 480));
  });

  test('time parsing', () {
    expect(parseTime('1:30'), 90);
    expect(parseTime('1:00:05.5'), 3605.5);
    expect(parseTime(''), isNull);
    expect(() => parseTime('a:b'), throwsFormatException);
    expect(formatDuration(3725), '1:02:05');
  });
}
