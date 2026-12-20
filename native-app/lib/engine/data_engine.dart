// Pure Dart data conversion engine. It has no Flutter imports, so it runs
// inside a background isolate and in plain `dart test`.
import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';
import 'package:yaml/yaml.dart';

import 'xlsx.dart';

/// Formats the converter can read.
const readableFormats = ['csv', 'tsv', 'json', 'jsonl', 'ndjson', 'yaml', 'yml', 'xml', 'xlsx', 'md', 'txt', 'log'];

/// Formats the converter can write, with a label for the picker.
const writableFormats = <String, String>{
  'csv': 'CSV',
  'tsv': 'TSV',
  'json': 'JSON',
  'jsonl': 'JSON Lines',
  'yaml': 'YAML',
  'xml': 'XML',
  'xlsx': 'Excel (XLSX)',
  'md': 'Markdown table',
  'html': 'HTML table',
  'sql': 'SQL (CREATE + INSERT)',
};

class DataTable {
  DataTable(this.columns, this.rows);
  final List<String> columns;
  final List<Map<String, Object?>> rows;

  int get rowCount => rows.length;
}

class ConvertRequest {
  ConvertRequest({
    required this.bytes,
    required this.inputExt,
    required this.outputExt,
    this.detectTypes = true,
    this.tableName = 'data',
  });
  final Uint8List bytes;
  final String inputExt;
  final String outputExt;
  final bool detectTypes;
  final String tableName;
}

class ConvertResult {
  ConvertResult(this.bytes, this.columns, this.preview, this.rowCount);
  final Uint8List bytes;
  final List<String> columns;
  final List<List<String>> preview;
  final int rowCount;
}

/// Entry point used with `Isolate.run`.
ConvertResult convertData(ConvertRequest r) {
  final table = readTable(r.bytes, r.inputExt, detectTypes: r.detectTypes);
  final out = writeTable(table, r.outputExt, tableName: r.tableName);
  final preview = table.rows
      .take(50)
      .map((row) => table.columns.map((c) => cellText(row[c])).toList())
      .toList();
  return ConvertResult(out, table.columns, preview, table.rowCount);
}

// ---------------------------------------------------------------- reading

DataTable readTable(Uint8List bytes, String ext, {bool detectTypes = true}) {
  ext = ext.toLowerCase();
  if (ext == 'xlsx') return _readXlsx(bytes);
  final text = _decodeText(bytes);
  switch (ext) {
    case 'csv':
      return _fromMatrix(parseDelimited(text, sniffDelimiter(text)), detectTypes);
    case 'tsv':
      return _fromMatrix(parseDelimited(text, '\t'), detectTypes);
    case 'json':
      return _fromRecords(_recordsFromJson(jsonDecode(text)));
    case 'jsonl':
    case 'ndjson':
      return _fromRecords(const LineSplitter()
          .convert(text)
          .where((l) => l.trim().isNotEmpty)
          .map((l) => jsonDecode(l))
          .map((v) => v is Map ? _plainMap(v) : <String, Object?>{'value': v})
          .toList());
    case 'yaml':
    case 'yml':
      return _fromRecords(_recordsFromJson(_plain(loadYaml(text))));
    case 'xml':
      return _fromRecords(_recordsFromXml(text));
    case 'md':
      return _fromMatrix(_parseMarkdownTable(text), detectTypes);
    case 'txt':
    case 'log':
      final lines = const LineSplitter().convert(text).where((l) => l.isNotEmpty).toList();
      return DataTable(['line_number', 'text'], [
        for (var i = 0; i < lines.length; i++) {'line_number': i + 1, 'text': lines[i]}
      ]);
  }
  throw FormatException('Reading .$ext files is not supported yet.');
}

String _decodeText(Uint8List bytes) {
  var b = bytes;
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) b = b.sublist(3);
  return utf8.decode(b, allowMalformed: true);
}

/// Picks the delimiter that splits the first lines most consistently.
String sniffDelimiter(String text) {
  final sample = const LineSplitter().convert(text).take(10).where((l) => l.isNotEmpty).toList();
  if (sample.isEmpty) return ',';
  var best = ',';
  var bestScore = -1;
  for (final d in [',', ';', '\t', '|']) {
    final counts = sample.map((l) => d.allMatches(l).length).toList();
    if (counts.first == 0) continue;
    final consistent = counts.where((c) => c == counts.first).length;
    final score = consistent * 100 + counts.first;
    if (score > bestScore) {
      bestScore = score;
      best = d;
    }
  }
  return best;
}

/// RFC 4180 parser: quoted fields, doubled quotes, newlines inside quotes.
List<List<String>> parseDelimited(String text, String delimiter) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var i = 0;
  final d = delimiter.codeUnitAt(0);
  while (i < text.length) {
    final c = text.codeUnitAt(i);
    if (inQuotes) {
      if (c == 0x22) {
        if (i + 1 < text.length && text.codeUnitAt(i + 1) == 0x22) {
          field.writeCharCode(0x22);
          i += 2;
          continue;
        }
        inQuotes = false;
      } else {
        field.writeCharCode(c);
      }
      i++;
      continue;
    }
    if (c == 0x22 && field.isEmpty) {
      inQuotes = true;
    } else if (c == d) {
      row.add(field.toString());
      field.clear();
    } else if (c == 0x0A || c == 0x0D) {
      row.add(field.toString());
      field.clear();
      if (!(row.length == 1 && row.first.isEmpty)) rows.add(row);
      row = <String>[];
      if (c == 0x0D && i + 1 < text.length && text.codeUnitAt(i + 1) == 0x0A) i++;
    } else {
      field.writeCharCode(c);
    }
    i++;
  }
  if (field.isNotEmpty || row.isNotEmpty) {
    row.add(field.toString());
    rows.add(row);
  }
  return rows;
}

List<List<String>> _parseMarkdownTable(String text) {
  final lines = const LineSplitter()
      .convert(text)
      .map((l) => l.trim())
      .where((l) => l.startsWith('|'))
      .where((l) => !RegExp(r'^\|?\s*:?-{2,}').hasMatch(l))
      .toList();
  return lines.map((l) {
    var s = l;
    if (s.startsWith('|')) s = s.substring(1);
    if (s.endsWith('|') && !s.endsWith(r'\|')) s = s.substring(0, s.length - 1);
    return s.split(RegExp(r'(?<!\\)\|')).map((c) => c.trim().replaceAll(r'\|', '|')).toList();
  }).toList();
}

DataTable _fromMatrix(List<List<String>> matrix, bool detectTypes) {
  if (matrix.isEmpty) return DataTable([], []);
  final header = _uniqueNames(matrix.first);
  final rows = <Map<String, Object?>>[];
  for (final r in matrix.skip(1)) {
    final m = <String, Object?>{};
    for (var i = 0; i < header.length; i++) {
      final raw = i < r.length ? r[i] : '';
      m[header[i]] = detectTypes ? inferValue(raw) : raw;
    }
    rows.add(m);
  }
  return DataTable(header, rows);
}

List<String> _uniqueNames(List<String> names) {
  final seen = <String, int>{};
  final out = <String>[];
  for (var i = 0; i < names.length; i++) {
    var n = names[i].trim();
    if (n.isEmpty) n = 'column_${i + 1}';
    if (seen.containsKey(n)) {
      seen[n] = seen[n]! + 1;
      n = '${n}_${seen[n]}';
    } else {
      seen[n] = 1;
    }
    out.add(n);
  }
  return out;
}

final _intRe = RegExp(r'^-?(0|[1-9]\d{0,17})$');
final _numRe = RegExp(r'^-?(0|[1-9]\d*)?(\.\d+)?([eE][+-]?\d+)?$');

/// Turns '42' into 42, 'true' into true and '' into null; keeps other text.
Object? inferValue(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (_intRe.hasMatch(s)) return int.parse(s);
  if (s.contains(RegExp(r'\d')) && _numRe.hasMatch(s)) {
    final v = double.tryParse(s);
    if (v != null) return v;
  }
  final lower = s.toLowerCase();
  if (lower == 'true') return true;
  if (lower == 'false') return false;
  return raw;
}

List<Map<String, Object?>> _recordsFromJson(Object? v) {
  if (v is List) {
    return v.map((e) => e is Map ? _plainMap(e) : <String, Object?>{'value': e}).toList();
  }
  if (v is Map) {
    // {"items":[...]} -> the first list of objects inside.
    for (final entry in v.entries) {
      final val = entry.value;
      if (val is List && val.isNotEmpty && val.every((e) => e is Map)) {
        return _recordsFromJson(val);
      }
    }
    return [_plainMap(v)];
  }
  return [<String, Object?>{'value': v}];
}

Map<String, Object?> _plainMap(Map m) => {for (final e in m.entries) '${e.key}': _plain(e.value)};

Object? _plain(Object? v) {
  if (v is Map) return _plainMap(v);
  if (v is List) return v.map(_plain).toList();
  return v;
}

List<Map<String, Object?>> _recordsFromXml(String text) {
  final doc = XmlDocument.parse(text);
  final root = doc.rootElement;
  var records = root.childElements.toList();
  // <root><items><item/>...</items></root>: go one level down when there is a single wrapper.
  if (records.length == 1 && records.first.childElements.length > 1) {
    final kids = records.first.childElements.toList();
    if (kids.map((e) => e.name.local).toSet().length == 1) records = kids;
  }
  if (records.isEmpty) return [_xmlToMap(root)];
  return records.map(_xmlToMap).toList();
}

Map<String, Object?> _xmlToMap(XmlElement e) {
  final m = <String, Object?>{};
  for (final a in e.attributes) {
    m['@${a.name.local}'] = inferValue(a.value);
  }
  final kids = e.childElements.toList();
  if (kids.isEmpty) {
    final t = e.innerText.trim();
    if (t.isNotEmpty) m['value'] = inferValue(t);
    return m;
  }
  for (final k in kids) {
    final name = k.name.local;
    final Object? val = (k.childElements.isEmpty && k.attributes.isEmpty) ? inferValue(k.innerText.trim()) : _xmlToMap(k);
    if (m.containsKey(name)) {
      final prev = m[name];
      m[name] = prev is List ? [...prev, val] : [prev, val];
    } else {
      m[name] = val;
    }
  }
  return m;
}

DataTable _fromRecords(List<Map<String, Object?>> records) {
  final flat = records.map((r) => flattenRecord(r)).toList();
  final cols = <String>[];
  final seen = <String>{};
  for (final r in flat) {
    for (final k in r.keys) {
      if (seen.add(k)) cols.add(k);
    }
  }
  return DataTable(cols, flat);
}

/// {"a":{"b":1}} -> {"a.b":1}. Lists of scalars stay as lists; lists of
/// objects are kept as JSON text so no rows are invented.
Map<String, Object?> flattenRecord(Map<String, Object?> r, [String prefix = '']) {
  final out = <String, Object?>{};
  r.forEach((k, v) {
    final key = prefix.isEmpty ? k : '$prefix.$k';
    if (v is Map<String, Object?>) {
      if (v.isEmpty) {
        out[key] = null;
      } else {
        out.addAll(flattenRecord(v, key));
      }
    } else if (v is List && v.any((e) => e is Map || e is List)) {
      out[key] = jsonEncode(v);
    } else {
      out[key] = v;
    }
  });
  return out;
}

DataTable _readXlsx(Uint8List bytes) {
  final sheets = readXlsx(bytes).where((s) => s.rows.any((r) => r.isNotEmpty)).toList();
  if (sheets.isEmpty) return DataTable([], []);
  final multi = sheets.length > 1;
  final cols = <String>[];
  final seen = <String>{};
  final rows = <Map<String, Object?>>[];
  for (final s in sheets) {
    final grid = s.rows.skipWhile((r) => r.every((c) => c == null)).toList();
    if (grid.isEmpty) continue;
    final header = _uniqueNames(grid.first.map(cellText).toList());
    for (final h in header) {
      if (seen.add(h)) cols.add(h);
    }
    for (final r in grid.skip(1)) {
      if (r.every((c) => c == null)) continue;
      final m = <String, Object?>{};
      for (var i = 0; i < header.length; i++) {
        m[header[i]] = i < r.length ? r[i] : null;
      }
      if (multi) m['__sheet'] = s.name;
      rows.add(m);
    }
  }
  if (multi) cols.add('__sheet');
  return DataTable(cols, rows);
}

// ---------------------------------------------------------------- writing

String cellText(Object? v) {
  if (v == null) return '';
  if (v is double && v == v.truncateToDouble() && v.abs() < 1e15) return v.toStringAsFixed(1);
  if (v is List || v is Map) return jsonEncode(v);
  return '$v';
}

Uint8List writeTable(DataTable t, String ext, {String tableName = 'data'}) {
  ext = ext.toLowerCase();
  String text;
  switch (ext) {
    case 'csv':
      text = _delimited(t, ',');
    case 'tsv':
      text = _delimited(t, '\t');
    case 'json':
      text = const JsonEncoder.withIndent('  ').convert(_unflattenAll(t));
    case 'jsonl':
      text = _unflattenAll(t).map(jsonEncode).join('\n');
      if (text.isNotEmpty) text += '\n';
    case 'yaml':
      text = toYaml(_unflattenAll(t));
    case 'xml':
      text = _xml(t, tableName);
    case 'md':
      text = _markdown(t);
    case 'html':
      text = _html(t, tableName);
    case 'sql':
      text = toSql(t, tableName);
    case 'xlsx':
      return _xlsx(t);
    default:
      throw FormatException('Writing .$ext files is not supported.');
  }
  return Uint8List.fromList(utf8.encode(text));
}

String _delimited(DataTable t, String d) {
  String q(String s) => (s.contains(d) || s.contains('"') || s.contains('\n') || s.contains('\r')) ? '"${s.replaceAll('"', '""')}"' : s;
  final b = StringBuffer()..writeln(t.columns.map(q).join(d));
  for (final r in t.rows) {
    b.writeln(t.columns.map((c) => q(cellText(r[c]))).join(d));
  }
  return b.toString();
}

List<Map<String, Object?>> _unflattenAll(DataTable t) => t.rows.map((r) {
      final out = <String, Object?>{};
      for (final c in t.columns) {
        if (!r.containsKey(c)) continue;
        final parts = c.split('.');
        var node = out;
        for (var i = 0; i < parts.length - 1; i++) {
          final next = node[parts[i]];
          if (next is Map<String, Object?>) {
            node = next;
          } else {
            final created = <String, Object?>{};
            node[parts[i]] = created;
            node = created;
          }
        }
        node[parts.last] = r[c];
      }
      return out;
    }).toList();

/// Small YAML emitter for plain JSON-like data.
String toYaml(Object? v, [int indent = 0]) {
  final b = StringBuffer();
  _yaml(b, v, indent, false);
  final s = b.toString();
  return s.endsWith('\n') ? s : '$s\n';
}

void _yaml(StringBuffer b, Object? v, int indent, bool inline) {
  final pad = '  ' * indent;
  if (v is List) {
    if (v.isEmpty) {
      b.writeln(inline ? ' []' : '$pad[]');
      return;
    }
    if (inline) b.writeln();
    for (final e in v) {
      if (e is Map && e.isNotEmpty) {
        b.write('$pad- ');
        var first = true;
        for (final entry in e.entries) {
          if (!first) b.write('$pad  ');
          first = false;
          b.write('${_yamlKey('${entry.key}')}:');
          _yamlValue(b, entry.value, indent + 2);
        }
      } else {
        b.write('$pad-');
        _yamlValue(b, e, indent + 1);
      }
    }
    return;
  }
  if (v is Map) {
    if (v.isEmpty) {
      b.writeln(inline ? ' {}' : '$pad{}');
      return;
    }
    if (inline) b.writeln();
    for (final entry in v.entries) {
      b.write('$pad${_yamlKey('${entry.key}')}:');
      _yamlValue(b, entry.value, indent + 1);
    }
    return;
  }
  b.writeln('$pad${_yamlScalar(v)}');
}

void _yamlValue(StringBuffer b, Object? v, int indent) {
  if ((v is Map && v.isNotEmpty) || (v is List && v.isNotEmpty)) {
    _yaml(b, v, indent, true);
  } else if (v is Map) {
    b.writeln(' {}');
  } else if (v is List) {
    b.writeln(' []');
  } else {
    b.writeln(' ${_yamlScalar(v)}');
  }
}

String _yamlKey(String k) => RegExp(r'^[A-Za-z_][\w.\- ]*$').hasMatch(k) && !k.endsWith(' ') ? k : jsonEncode(k);

String _yamlScalar(Object? v) {
  if (v == null) return 'null';
  if (v is num || v is bool) return '$v';
  final s = '$v';
  final plainOk = RegExp(r'^[A-Za-z_/][\w ./\-()]*$').hasMatch(s) &&
      !s.endsWith(' ') &&
      !const {'true', 'false', 'null', 'yes', 'no', 'on', 'off', '~'}.contains(s.toLowerCase());
  return plainOk ? s : jsonEncode(s);
}

String _xmlName(String s) {
  var n = s.replaceAll(RegExp(r'[^A-Za-z0-9_.\-]'), '_');
  if (n.isEmpty || RegExp(r'^[0-9.\-]').hasMatch(n) || n.toLowerCase().startsWith('xml')) n = '_$n';
  return n;
}

String _xml(DataTable t, String tableName) {
  final builder = XmlBuilder()..processing('xml', 'version="1.0" encoding="UTF-8"');
  builder.element(_xmlName('${tableName}_rows'), nest: () {
    for (final r in t.rows) {
      builder.element(_xmlName(tableName), nest: () {
        for (final c in t.columns) {
          final v = r[c];
          if (c.startsWith('@')) continue;
          builder.element(_xmlName(c), nest: cellText(v));
        }
      });
    }
  });
  return '${builder.buildDocument().toXmlString(pretty: true, indent: '  ')}\n';
}

String _markdown(DataTable t) {
  String esc(String s) => s.replaceAll('|', r'\|').replaceAll('\n', ' ');
  final b = StringBuffer()
    ..writeln('| ${t.columns.map(esc).join(' | ')} |')
    ..writeln('| ${t.columns.map((_) => '---').join(' | ')} |');
  for (final r in t.rows) {
    b.writeln('| ${t.columns.map((c) => esc(cellText(r[c]))).join(' | ')} |');
  }
  return b.toString();
}

String _html(DataTable t, String title) {
  const e = HtmlEscape();
  final b = StringBuffer()
    ..writeln('<!DOCTYPE html><html><head><meta charset="utf-8"><title>${e.convert(title)}</title>')
    ..writeln('<style>body{font-family:system-ui,sans-serif;margin:24px}table{border-collapse:collapse}'
        'th,td{border:1px solid #C9D2D9;padding:6px 10px;text-align:left}th{background:#E2F3F2}</style></head><body>')
    ..writeln('<table><thead><tr>${t.columns.map((c) => '<th>${e.convert(c)}</th>').join()}</tr></thead><tbody>');
  for (final r in t.rows) {
    b.writeln('<tr>${t.columns.map((c) => '<td>${e.convert(cellText(r[c]))}</td>').join()}</tr>');
  }
  b.writeln('</tbody></table></body></html>');
  return b.toString();
}

String _sqlIdent(String s) => '"${s.replaceAll('"', '""')}"';

String toSql(DataTable t, String tableName) {
  String typeOf(String c) {
    var sawInt = false, sawReal = false, sawBool = false, sawText = false;
    for (final r in t.rows) {
      final v = r[c];
      if (v == null) continue;
      if (v is bool) {
        sawBool = true;
      } else if (v is int) {
        sawInt = true;
      } else if (v is double) {
        sawReal = true;
      } else {
        sawText = true;
      }
    }
    if (sawText || (sawBool && (sawInt || sawReal))) return 'TEXT';
    if (sawBool) return 'BOOLEAN';
    if (sawReal) return 'DOUBLE PRECISION';
    if (sawInt) return 'BIGINT';
    return 'TEXT';
  }

  String lit(Object? v) {
    if (v == null) return 'NULL';
    if (v is bool) return v ? 'TRUE' : 'FALSE';
    if (v is num) return '$v';
    return "'${cellText(v).replaceAll("'", "''")}'";
  }

  final b = StringBuffer()
    ..writeln('CREATE TABLE ${_sqlIdent(tableName)} (')
    ..writeln(t.columns.map((c) => '  ${_sqlIdent(c)} ${typeOf(c)}').join(',\n'))
    ..writeln(');');
  final cols = t.columns.map(_sqlIdent).join(', ');
  for (final r in t.rows) {
    b.writeln('INSERT INTO ${_sqlIdent(tableName)} ($cols) VALUES (${t.columns.map((c) => lit(r[c])).join(', ')});');
  }
  return b.toString();
}

Uint8List _xlsx(DataTable t) => writeXlsx(t.columns, [for (final r in t.rows) [for (final c in t.columns) r[c]]]);
