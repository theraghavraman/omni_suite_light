// Find & replace inside Word, PowerPoint and Excel files. Text is matched per
// paragraph, so a word split across formatting runs is still found; the
// replacement takes the formatting of the run where the match starts.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

class ReplaceRule {
  ReplaceRule(this.find, this.replace);
  final String find;
  final String replace;
}

class ReplaceRequest {
  ReplaceRequest(this.name, this.bytes, this.rules, {this.matchCase = false, this.wholeWord = false});
  final String name;
  final Uint8List bytes;
  final List<ReplaceRule> rules;
  final bool matchCase, wholeWord;
}

class ReplaceResult {
  ReplaceResult(this.bytes, this.count);
  final Uint8List bytes;
  final int count;
}

const replaceExtensions = ['docx', 'docm', 'pptx', 'pptm', 'xlsx', 'xlsm'];

ReplaceResult replaceInOffice(ReplaceRequest r) {
  final zip = ZipDecoder().decodeBytes(r.bytes);
  final ext = r.name.toLowerCase().split('.').last;
  bool isTextPart(String n) {
    if (!n.endsWith('.xml')) return false;
    if (ext.startsWith('doc')) return RegExp(r'^word/(document|header\d*|footer\d*|footnotes|endnotes|comments)\.xml$').hasMatch(n);
    if (ext.startsWith('ppt')) return RegExp(r'^ppt/(slides/slide\d+|notesSlides/notesSlide\d+)\.xml$').hasMatch(n);
    return n == 'xl/sharedStrings.xml' || RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(n);
  }

  final (paraTag, textTag) = ext.startsWith('doc') ? ('p', 't') : (ext.startsWith('ppt') ? ('p', 't') : ('si', 't'));
  final patterns = r.rules.where((x) => x.find.isNotEmpty).map((x) {
    var p = RegExp.escape(x.find);
    if (r.wholeWord) p = '(?<![\\p{L}\\p{N}_])$p(?![\\p{L}\\p{N}_])';
    return (RegExp(p, caseSensitive: r.matchCase, unicode: true), x.replace);
  }).toList();
  if (patterns.isEmpty) throw const FormatException('Type the text to find.');

  var total = 0;
  final out = Archive();
  for (final f in zip.files) {
    if (!f.isFile) continue;
    List<int> data = f.content;
    if (isTextPart(f.name)) {
      final doc = XmlDocument.parse(utf8.decode(data, allowMalformed: true));
      var changed = 0;
      // Paragraph-like elements; for sheets, inline strings (<is>) as well.
      final containers = doc.descendantElements.where((e) => e.name.local == paraTag || (e.name.local == 'is' && f.name.contains('worksheets'))).toList();
      for (final p in containers) {
        // Skip paragraphs nested in another matched container (handled by the inner one).
        final texts = p.descendantElements.where((e) => e.name.local == textTag && _owner(e, paraTag) == p).toList();
        if (texts.isEmpty) continue;
        for (final (re, rep) in patterns) {
          changed += _replaceAcross(texts, re, rep);
        }
      }
      if (changed > 0) {
        total += changed;
        data = utf8.encode(doc.toXmlString());
      }
    }
    final copy = ArchiveFile(f.name, data.length, data);
    if (f.name == 'mimetype') copy.compression = CompressionType.none;
    out.addFile(copy);
  }
  return ReplaceResult(ZipEncoder().encodeBytes(out), total);
}

XmlElement? _owner(XmlElement e, String paraTag) {
  var n = e.parentElement;
  while (n != null) {
    if (n.name.local == paraTag || n.name.local == 'is') return n;
    n = n.parentElement;
  }
  return null;
}

int _replaceAcross(List<XmlElement> texts, RegExp re, String replacement) {
  final full = texts.map((t) => t.innerText).join();
  final matches = re.allMatches(full).toList();
  if (matches.isEmpty) return 0;
  // Work from the end so earlier offsets stay valid.
  final values = texts.map((t) => t.innerText).toList();
  for (final m in matches.reversed) {
    var offset = 0;
    int? si, ei;
    var sOff = 0, eOff = 0;
    for (var i = 0; i < values.length; i++) {
      final len = values[i].length;
      if (si == null && m.start < offset + len) {
        si = i;
        sOff = m.start - offset;
      }
      if (m.end <= offset + len) {
        ei = i;
        eOff = m.end - offset;
        break;
      }
      offset += len;
    }
    si ??= values.length - 1;
    ei ??= values.length - 1;
    if (si == ei) {
      values[si] = values[si].substring(0, sOff) + replacement + values[si].substring(eOff);
    } else {
      values[si] = values[si].substring(0, sOff) + replacement;
      for (var k = si + 1; k < ei; k++) {
        values[k] = '';
      }
      values[ei] = values[ei].substring(eOff);
    }
  }
  for (var i = 0; i < texts.length; i++) {
    if (texts[i].innerText == values[i]) continue;
    texts[i].innerText = values[i];
    if (texts[i].name.prefix == 'w') texts[i].setAttribute('xml:space', 'preserve');
  }
  return matches.length;
}
