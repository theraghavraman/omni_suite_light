import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omni_suite/engine/archive_engine.dart';
import 'package:omni_suite/engine/data_engine.dart';
import 'package:omni_suite/engine/ranges.dart';

Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));
String s(Uint8List b) => utf8.decode(b);

void main() {
  group('delimited text', () {
    test('quoted fields, doubled quotes and newlines inside quotes', () {
      final rows = parseDelimited('a,b\n"x, y","he said ""hi"""\n"line1\nline2",3\n', ',');
      expect(rows, [
        ['a', 'b'],
        ['x, y', 'he said "hi"'],
        ['line1\nline2', '3'],
      ]);
    });
    test('semicolon files are detected', () {
      expect(sniffDelimiter('a;b;c\n1;2;3\n'), ';');
      expect(sniffDelimiter('a\tb\n1\t2\n'), '\t');
    });
    test('types are inferred but leading zeros stay text', () {
      expect(inferValue('42'), 42);
      expect(inferValue('-3.5'), -3.5);
      expect(inferValue('true'), true);
      expect(inferValue(''), null);
      expect(inferValue('007'), '007');
      expect(inferValue('1e3'), 1000.0);
      expect(inferValue('abc'), 'abc');
    });
  });

  group('conversions', () {
    test('CSV to JSON keeps numbers and nests dotted columns', () {
      final r = convertData(ConvertRequest(bytes: b('id,name,addr.city\n1,Asha,Patna\n2,Ravi,Delhi\n'), inputExt: 'csv', outputExt: 'json'));
      final out = jsonDecode(s(r.bytes)) as List;
      expect(out.first, {'id': 1, 'name': 'Asha', 'addr': {'city': 'Patna'}});
      expect(r.rowCount, 2);
      expect(r.columns, ['id', 'name', 'addr.city']);
    });
    test('nested JSON flattens to CSV', () {
      final r = convertData(ConvertRequest(bytes: b('{"items":[{"a":{"b":1},"c":[1,2]},{"a":{"b":2}}]}'), inputExt: 'json', outputExt: 'csv'));
      expect(s(r.bytes), 'a.b,c\n1,"[1,2]"\n2,\n');
    });
    test('JSON round trips through YAML', () {
      final yaml = convertData(ConvertRequest(bytes: b('[{"name":"x: y","n":1,"ok":true,"tags":["a","b"]}]'), inputExt: 'json', outputExt: 'yaml'));
      final back = convertData(ConvertRequest(bytes: yaml.bytes, inputExt: 'yaml', outputExt: 'json'));
      expect(jsonDecode(s(back.bytes)), [
        {'name': 'x: y', 'n': 1, 'ok': true, 'tags': ['a', 'b']}
      ]);
    });
    test('XML records with attributes', () {
      final r = convertData(ConvertRequest(bytes: b('<people><person id="1"><name>Asha</name></person><person id="2"><name>Ravi</name></person></people>'), inputExt: 'xml', outputExt: 'jsonl'));
      expect(s(r.bytes), '{"@id":1,"name":"Asha"}\n{"@id":2,"name":"Ravi"}\n');
    });
    test('XLSX write then read keeps values', () {
      final x = convertData(ConvertRequest(bytes: b('a,b,c\n1,2.5,hi\n'), inputExt: 'csv', outputExt: 'xlsx'));
      final back = convertData(ConvertRequest(bytes: x.bytes, inputExt: 'xlsx', outputExt: 'json'));
      expect(jsonDecode(s(back.bytes)), [
        {'a': 1, 'b': 2.5, 'c': 'hi'}
      ]);
    });
    test('SQL infers column types and escapes quotes', () {
      final r = convertData(ConvertRequest(bytes: b("id,name,score\n1,O'Neil,9.5\n"), inputExt: 'csv', outputExt: 'sql', tableName: 'people'));
      final sql = s(r.bytes);
      expect(sql, contains('"id" BIGINT'));
      expect(sql, contains('"score" DOUBLE PRECISION'));
      expect(sql, contains("'O''Neil'"));
    });
    test('Markdown table round trip', () {
      final md = convertData(ConvertRequest(bytes: b('a,b\nx|y,2\n'), inputExt: 'csv', outputExt: 'md'));
      expect(s(md.bytes), contains(r'x\|y'));
      final back = convertData(ConvertRequest(bytes: md.bytes, inputExt: 'md', outputExt: 'csv'));
      expect(s(back.bytes), 'a,b\nx|y,2\n');
    });
    test('duplicate and empty headers get unique names', () {
      final r = convertData(ConvertRequest(bytes: b('a,a,\n1,2,3\n'), inputExt: 'csv', outputExt: 'csv'));
      expect(r.columns, ['a', 'a_2', 'column_3']);
    });
  });

  group('archives', () {
    test('zip round trip and safe names', () {
      final zip = compressFiles(CompressRequest([NamedBytes('a.txt', b('hello')), NamedBytes('a.txt', b('again'))], 'zip', 6));
      final out = extractArchive(ExtractRequest('x.zip', zip));
      expect(out.map((e) => e.name), ['a.txt', 'a (2).txt']);
      expect(s(out[1].bytes), 'again');
    });
    test('tar.gz round trip', () {
      final tgz = compressFiles(CompressRequest([NamedBytes('notes.md', b('# hi'))], 'tar.gz', 6));
      final out = extractArchive(ExtractRequest('x.tar.gz', tgz));
      expect(out.single.name, 'notes.md');
      expect(s(out.single.bytes), '# hi');
    });
    test('rejects files that are not archives', () {
      expect(() => extractArchive(ExtractRequest('x.zip', b('not an archive at all'))), throwsFormatException);
    });
  });

  group('page ranges', () {
    test('groups, open ends and end keyword', () {
      expect(parsePageGroups('1-3, 5, 8-', 9), [
        [1, 2, 3],
        [5],
        [8, 9]
      ]);
      expect(parsePageGroups('', 3), [
        [1, 2, 3]
      ]);
      expect(parsePageGroups('end-1', 3), [
        [3, 2, 1]
      ]);
      expect(parsePageList('2,1-3', 3), [2, 1, 3]);
    });
    test('out of range pages explain the page count', () {
      expect(() => parsePageGroups('4', 3), throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('3 pages'))));
      expect(() => parsePageGroups('a-b', 3), throwsFormatException);
    });
  });
}
