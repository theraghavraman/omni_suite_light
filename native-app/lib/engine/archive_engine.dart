// Pure Dart archive engine (ZIP, TAR, GZIP, BZIP2, XZ). Runs in an isolate.
import 'dart:typed_data';

import 'package:archive/archive.dart';

class NamedBytes {
  NamedBytes(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

const compressFormats = <String, String>{
  'zip': 'ZIP',
  'tar.gz': 'TAR.GZ',
  'tar': 'TAR',
};

const extractExtensions = ['zip', 'tar', 'gz', 'tgz', 'bz2', 'tbz', 'tbz2', 'xz', 'txz', 'jar', 'apk', 'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp', 'epub'];

class CompressRequest {
  CompressRequest(this.files, this.format, this.level);
  final List<NamedBytes> files;
  final String format;
  final int level;
}

Uint8List compressFiles(CompressRequest r) {
  final archive = Archive();
  final used = <String>{};
  for (final f in r.files) {
    var name = f.name;
    var n = 2;
    while (!used.add(name)) {
      final dot = f.name.lastIndexOf('.');
      name = dot > 0 ? '${f.name.substring(0, dot)} ($n)${f.name.substring(dot)}' : '${f.name} ($n)';
      n++;
    }
    archive.addFile(ArchiveFile(name, f.bytes.length, f.bytes));
  }
  switch (r.format) {
    case 'zip':
      return Uint8List.fromList(ZipEncoder().encode(archive, level: r.level));
    case 'tar':
      return Uint8List.fromList(TarEncoder().encode(archive));
    case 'tar.gz':
      return Uint8List.fromList(GZipEncoder().encode(TarEncoder().encode(archive), level: r.level));
  }
  throw FormatException('Unknown archive format ${r.format}');
}

class ExtractRequest {
  ExtractRequest(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// Detects the format from the bytes first, then the name.
List<NamedBytes> extractArchive(ExtractRequest r) {
  final b = r.bytes;
  final lower = r.name.toLowerCase();
  bool starts(List<int> sig) => b.length >= sig.length && List.generate(sig.length, (i) => b[i] == sig[i]).every((x) => x);

  if (starts([0x50, 0x4B, 0x03, 0x04]) || starts([0x50, 0x4B, 0x05, 0x06])) {
    return _entries(ZipDecoder().decodeBytes(b));
  }
  Uint8List? inner;
  String innerName = r.name.replaceAll(RegExp(r'\.(gz|tgz|bz2|tbz2?|xz|txz)$', caseSensitive: false), '');
  if (starts([0x1F, 0x8B])) {
    inner = Uint8List.fromList(GZipDecoder().decodeBytes(b));
  } else if (starts([0x42, 0x5A, 0x68])) {
    inner = Uint8List.fromList(BZip2Decoder().decodeBytes(b));
  } else if (starts([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])) {
    inner = Uint8List.fromList(XZDecoder().decodeBytes(b));
  }
  if (lower.endsWith('.tgz') || lower.endsWith('.tbz') || lower.endsWith('.tbz2') || lower.endsWith('.txz')) {
    innerName = '$innerName.tar';
  }
  final data = inner ?? b;
  final tarHint = RegExp(r'\.(tar|tgz|tbz2?|txz)(\.|$)').hasMatch(lower);
  if (_isTar(data) || tarHint) {
    try {
      final entries = _entries(TarDecoder().decodeBytes(data));
      if (entries.isNotEmpty) return entries;
    } catch (_) {
      if (_isTar(data)) rethrow;
    }
  }
  if (inner != null) return [NamedBytes(innerName.isEmpty ? 'extracted' : innerName.split('/').last, inner)];
  throw const FormatException('This file is not a ZIP, TAR, GZIP, BZIP2 or XZ archive.');
}

bool _isTar(Uint8List b) =>
    b.length > 262 && b[257] == 0x75 && b[258] == 0x73 && b[259] == 0x74 && b[260] == 0x61 && b[261] == 0x72;

List<NamedBytes> _entries(Archive a) => [
      for (final f in a.files)
        if (f.isFile && !f.name.startsWith('__MACOSX/') && !f.name.endsWith('.DS_Store'))
          NamedBytes(_safeName(f.name), Uint8List.fromList(f.content as List<int>))
    ];

/// Keeps entry paths inside the output folder (no "../" or absolute paths).
String _safeName(String name) {
  final parts = name.replaceAll('\\', '/').split('/').where((p) => p.isNotEmpty && p != '.' && p != '..').toList();
  return parts.isEmpty ? 'file' : parts.join('/');
}
