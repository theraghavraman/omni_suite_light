import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// A file the person picked. Bytes are read only when a tool needs them.
class InputFile {
  InputFile(this.name, this._read, this.size, {this.path, this.stream});

  final String name;
  final Future<Uint8List> Function() _read;
  final int? size;

  /// A real file path when the platform gives one (macOS; Android copies).
  final String? path;

  String get ext {
    final lower = name.toLowerCase();
    for (final double in ['.tar.gz', '.tar.bz2', '.tar.xz']) {
      if (lower.endsWith(double)) return double.substring(1);
    }
    final e = p.extension(lower);
    return e.isEmpty ? '' : e.substring(1);
  }

  String get stem {
    final e = ext;
    return e.isEmpty ? name : name.substring(0, name.length - e.length - 1);
  }

  Future<Uint8List> bytes() => _read();

  /// Optional streaming reader, used to copy large files without holding them in memory.
  final Stream<List<int>> Function()? stream;

  /// A real file path for engines that read from disk (FFmpeg). When the
  /// picker gave only a content address, the file is copied to a temporary folder.
  Future<String> localPath() async {
    if (path != null && await File(path!).exists()) return path!;
    final base = await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'omni_in', DateTime.now().microsecondsSinceEpoch.toString()));
    await dir.create(recursive: true);
    final target = File(p.join(dir.path, name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')));
    if (stream != null) {
      final sink = target.openWrite();
      await sink.addStream(stream!());
      await sink.close();
    } else {
      await target.writeAsBytes(await bytes(), flush: true);
    }
    return target.path;
  }
}

/// Opens the system file picker. Android's picker does not know many
/// extensions (jsonl, md, yaml...), so there every file is shown and the
/// extension is checked afterwards.
Future<List<InputFile>> pickInputs({List<String>? extensions, bool multiple = true}) async {
  final useCustom = extensions != null && !Platform.isAndroid;
  final List<PlatformFile> picked;
  if (multiple) {
    picked = await FilePicker.pickFiles(
      type: useCustom ? FileType.custom : FileType.any,
      allowedExtensions: useCustom ? extensions : null,
    );
  } else {
    final one = await FilePicker.pickFile(
      type: useCustom ? FileType.custom : FileType.any,
      allowedExtensions: useCustom ? extensions : null,
    );
    picked = one == null ? const [] : [one];
  }
  final files = picked.map((f) => InputFile(f.name, () => f.xFile.readAsBytes(), f.lengthSync(), path: f.path, stream: () => f.readAsByteStream())).toList();
  if (extensions == null) return files;
  final allowed = extensions.map((e) => e.toLowerCase()).toSet();
  final ok = files.where((f) => allowed.contains(f.ext) || allowed.contains(f.ext.split('.').last)).toList();
  if (ok.length < files.length) {
    final skipped = files.where((f) => !ok.contains(f)).map((f) => f.name).join(', ');
    throw UnsupportedFileException('Skipped files this tool cannot read: $skipped');
  }
  return ok;
}

class UnsupportedFileException implements Exception {
  UnsupportedFileException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A finished output, kept in a temporary folder until the person saves it.
class OutputFile {
  OutputFile(this.name, this.file, this.size);
  final String name;
  final File file;
  final int size;
}

/// Collects outputs of one run in its own temporary folder.
class OutputSession {
  OutputSession._(this.dir);
  final Directory dir;
  final List<OutputFile> files = [];

  static Future<OutputSession> start() async {
    final base = await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'omni_out', DateTime.now().microsecondsSinceEpoch.toString()));
    await dir.create(recursive: true);
    return OutputSession._(dir);
  }

  /// A free file path in the output folder, for engines that write files themselves.
  Future<File> reserve(String name) async {
    final safe = name.replaceAll(RegExp(r'[\\:*?"<>|/]'), '_');
    var target = File(p.join(dir.path, safe));
    var n = 2;
    while (await target.exists()) {
      final ext = p.extension(safe);
      target = File(p.join(dir.path, '${p.basenameWithoutExtension(safe)} ($n)$ext'));
      n++;
    }
    return target;
  }

  /// Registers a file an engine wrote into a [reserve]d path.
  Future<OutputFile> adopt(File file) async {
    final out = OutputFile(p.relative(file.path, from: dir.path), file, await file.length());
    files.add(out);
    return out;
  }

  Future<OutputFile> add(String name, List<int> bytes) async {
    var safe = name.replaceAll(RegExp(r'[\\:*?"<>|]'), '_');
    var target = File(p.join(dir.path, safe));
    var n = 2;
    while (await target.exists()) {
      final ext = p.extension(safe);
      target = File(p.join(dir.path, '${p.basenameWithoutExtension(safe)} ($n)$ext'));
      n++;
    }
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes, flush: true);
    final out = OutputFile(p.relative(target.path, from: dir.path), target, bytes.length);
    files.add(out);
    return out;
  }
}

String mimeFor(String name) {
  switch (p.extension(name).toLowerCase()) {
    case '.pdf':
      return 'application/pdf';
    case '.png':
      return 'image/png';
    case '.jpg':
    case '.jpeg':
      return 'image/jpeg';
    case '.webp':
      return 'image/webp';
    case '.heic':
      return 'image/heic';
    case '.gif':
      return 'image/gif';
    case '.bmp':
      return 'image/bmp';
    case '.tif':
    case '.tiff':
      return 'image/tiff';
    case '.zip':
      return 'application/zip';
    case '.json':
      return 'application/json';
    case '.csv':
      return 'text/csv';
    case '.txt':
    case '.md':
    case '.tsv':
    case '.sql':
    case '.yaml':
    case '.jsonl':
      return 'text/plain';
    case '.xml':
      return 'application/xml';
    case '.html':
      return 'text/html';
    case '.xlsx':
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  }
  return 'application/octet-stream';
}

/// Asks where to save one output. Returns false if the person cancelled.
Future<bool> saveOutput(OutputFile f) async {
  final uri = await FilePicker.saveFile(
    fileName: p.basename(f.name),
    bytes: await f.file.readAsBytes(),
    mimeType: mimeFor(f.name),
  );
  return uri != null;
}

/// macOS: pick a folder and write every output into it.
/// Android: open the share sheet, where "Save to Files" or Drive can take them all.
Future<String?> saveAllOutputs(List<OutputFile> files) async {
  if (Platform.isMacOS) {
    final picked = await FilePicker.pickDirectory(dialogTitle: 'Choose a folder for the files');
    if (picked == null) return null;
    final folder = picked.toFilePath();
    for (final f in files) {
      final target = File(p.join(folder, f.name));
      await target.parent.create(recursive: true);
      await f.file.copy(target.path);
    }
    return folder;
  }
  await shareOutputs(files);
  return '';
}

Future<void> shareOutputs(List<OutputFile> files) async {
  await SharePlus.instance.share(ShareParams(
    files: files.map((f) => XFile(f.file.path, mimeType: mimeFor(f.name), name: p.basename(f.name))).toList(),
  ));
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
