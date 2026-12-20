// Minimal XLSX (Office Open XML spreadsheet) reader and writer.
// Reads every sheet's cell values, shared strings, inline strings, booleans
// and dates; writes one sheet with typed cells. Pure Dart, isolate-safe.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

class XlsxSheet {
  XlsxSheet(this.name, this.rows);
  final String name;

  /// Rows of cell values: String, int, double, bool or null.
  final List<List<Object?>> rows;
}

List<XlsxSheet> readXlsx(Uint8List bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? text(String path) {
    final f = zip.findFile(path);
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  final workbook = text('xl/workbook.xml');
  if (workbook == null) throw const FormatException('This is not an Excel .xlsx file.');

  // Shared strings.
  final shared = <String>[];
  final ss = text('xl/sharedStrings.xml');
  if (ss != null) {
    for (final si in XmlDocument.parse(ss).findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }

  // Styles: which cell formats are dates.
  final dateStyles = <int>{};
  final st = text('xl/styles.xml');
  if (st != null) {
    final doc = XmlDocument.parse(st);
    final customDate = <int>{};
    for (final f in doc.findAllElements('numFmt')) {
      final id = int.tryParse(f.getAttribute('numFmtId') ?? '');
      final code = (f.getAttribute('formatCode') ?? '').toLowerCase().replaceAll(RegExp(r'"[^"]*"|\[[^\]]*\]'), '');
      if (id != null && RegExp(r'[dy]|mm?[-/:]').hasMatch(code) && !code.contains('0.0')) customDate.add(id);
    }
    final xfs = doc.findAllElements('cellXfs').expand((e) => e.findElements('xf')).toList();
    for (var i = 0; i < xfs.length; i++) {
      final id = int.tryParse(xfs[i].getAttribute('numFmtId') ?? '0') ?? 0;
      if ((id >= 14 && id <= 22) || (id >= 45 && id <= 47) || customDate.contains(id)) dateStyles.add(i);
    }
  }

  // Sheet names and file paths.
  final rels = <String, String>{};
  final relText = text('xl/_rels/workbook.xml.rels');
  if (relText != null) {
    for (final r in XmlDocument.parse(relText).findAllElements('Relationship')) {
      var target = r.getAttribute('Target') ?? '';
      target = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      rels[r.getAttribute('Id') ?? ''] = target.replaceAll('xl/./', 'xl/');
    }
  }
  final sheets = <XlsxSheet>[];
  var index = 0;
  for (final s in XmlDocument.parse(workbook).findAllElements('sheet')) {
    index++;
    final rid = s.attributes.firstWhere((a) => a.name.local == 'id', orElse: () => XmlAttribute(XmlName('id'), '')).value;
    final path = rels[rid] ?? 'xl/worksheets/sheet$index.xml';
    final xmlText = text(path);
    if (xmlText == null) continue;
    sheets.add(XlsxSheet(s.getAttribute('name') ?? 'Sheet$index', _readSheet(xmlText, shared, dateStyles)));
  }
  return sheets;
}

List<List<Object?>> _readSheet(String xmlText, List<String> shared, Set<int> dateStyles) {
  final rows = <List<Object?>>[];
  final doc = XmlDocument.parse(xmlText);
  for (final row in doc.findAllElements('row')) {
    final rIndex = (int.tryParse(row.getAttribute('r') ?? '') ?? rows.length + 1) - 1;
    while (rows.length < rIndex) {
      rows.add([]);
    }
    final cells = <Object?>[];
    for (final c in row.findElements('c')) {
      final ref = c.getAttribute('r');
      final col = ref == null ? cells.length : _colIndex(ref);
      while (cells.length < col) {
        cells.add(null);
      }
      cells.add(_cellValue(c, shared, dateStyles));
    }
    rows.add(cells);
  }
  return rows;
}

int _colIndex(String ref) {
  var n = 0;
  for (final ch in ref.codeUnits) {
    if (ch >= 65 && ch <= 90) {
      n = n * 26 + (ch - 64);
    } else if (ch >= 97 && ch <= 122) {
      n = n * 26 + (ch - 96);
    } else {
      break;
    }
  }
  return n - 1;
}

Object? _cellValue(XmlElement c, List<String> shared, Set<int> dateStyles) {
  final t = c.getAttribute('t') ?? 'n';
  final v = c.getElement('v')?.innerText;
  switch (t) {
    case 's':
      final i = int.tryParse(v ?? '');
      return i != null && i < shared.length ? shared[i] : null;
    case 'inlineStr':
      return c.findAllElements('t').map((e) => e.innerText).join();
    case 'str':
      return v;
    case 'b':
      return v == '1';
    case 'e':
      return v;
  }
  if (v == null || v.isEmpty) return null;
  final style = int.tryParse(c.getAttribute('s') ?? '');
  final num? n = int.tryParse(v) ?? double.tryParse(v);
  if (n == null) return v;
  if (style != null && dateStyles.contains(style)) return _excelDate(n.toDouble());
  if (n is double && n == n.truncateToDouble() && n.abs() < 9e15 && !v.contains('.') && !v.toLowerCase().contains('e')) return n.toInt();
  return n;
}

String _excelDate(double serial) {
  final ms = ((serial - 25569) * 86400000).round();
  final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  final iso = d.toIso8601String();
  return serial == serial.truncateToDouble() ? iso.substring(0, 10) : iso.substring(0, 19);
}

String _colName(int i) {
  var n = i + 1;
  final b = StringBuffer();
  while (n > 0) {
    final r = (n - 1) % 26;
    b.writeCharCode(65 + r);
    n = (n - 1) ~/ 26;
  }
  return b.toString().split('').reversed.join();
}

String _x(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s).replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

/// Writes one sheet. Header row is bold.
Uint8List writeXlsx(List<String> header, List<List<Object?>> rows, {String sheetName = 'Sheet1'}) {
  final sheet = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>');
  void writeRow(int r, List<Object?> cells, {bool bold = false}) {
    sheet.write('<row r="${r + 1}">');
    for (var c = 0; c < cells.length; c++) {
      final v = cells[c];
      if (v == null) continue;
      final ref = '${_colName(c)}${r + 1}';
      final s = bold ? ' s="1"' : '';
      if (v is bool) {
        sheet.write('<c r="$ref" t="b"$s><v>${v ? 1 : 0}</v></c>');
      } else if (v is num && v.isFinite) {
        sheet.write('<c r="$ref"$s><v>$v</v></c>');
      } else {
        final str = v is String ? v : (v is List || v is Map ? jsonEncode(v) : '$v');
        sheet.write('<c r="$ref" t="inlineStr"$s><is><t xml:space="preserve">${_x(str)}</t></is></c>');
      }
    }
    sheet.write('</row>');
  }

  writeRow(0, header, bold: true);
  for (var i = 0; i < rows.length; i++) {
    writeRow(i + 1, rows[i]);
  }
  sheet.write('</sheetData></worksheet>');

  final safeName = _x(sheetName.replaceAll(RegExp(r'[\\/?*\[\]:]'), '_')).padRight(1, 'S');
  final files = <String, String>{
    '[Content_Types].xml': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
        '</Types>',
    '_rels/.rels': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>',
    'xl/workbook.xml': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets><sheet name="${safeName.length > 31 ? safeName.substring(0, 31) : safeName}" sheetId="1" r:id="rId1"/></sheets></workbook>',
    'xl/_rels/workbook.xml.rels': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '</Relationships>',
    'xl/styles.xml': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
        '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
        '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
        '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
        '<cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
        '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>'
        '</styleSheet>',
    'xl/worksheets/sheet1.xml': sheet.toString(),
  };
  final archive = Archive();
  files.forEach((name, content) {
    final data = utf8.encode(content);
    archive.addFile(ArchiveFile(name, data.length, data));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
