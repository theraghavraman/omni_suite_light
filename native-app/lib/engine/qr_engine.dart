import 'dart:math' as math;

import 'package:qr/qr.dart';

/// What a QR code holds, as in the web app's QR designer.
enum QrContent {
  url('Website / link'),
  text('Plain text'),
  wifi('Wi-Fi network'),
  contact('Contact card'),
  email('Email'),
  phone('Phone'),
  sms('SMS'),
  location('Location');

  const QrContent(this.label);
  final String label;
}

enum WifiSecurity {
  wpa('WPA', 'WPA / WPA2 / WPA3'),
  wep('WEP', 'WEP'),
  open('nopass', 'No password');

  const WifiSecurity(this.code, this.label);
  final String code, label;
}

// Wi-Fi QR: backslash, ";", ",", ":" and '"' must be escaped or phones misread the SSID or password.
String _wifiEscape(String v) => v.replaceAllMapped(RegExp(r'([\\;,:"])'), (m) => '\\${m[1]}');
// vCard 3.0 text values escape backslash, ";", "," and new lines.
String _vcardEscape(String v) => v.replaceAllMapped(RegExp(r'([\\;,])'), (m) => '\\${m[1]}').replaceAll(RegExp(r'\r?\n'), r'\n');

/// The text stored in the QR code for [type] and the form [f]. Empty when there is nothing to encode.
String qrPayload(QrContent type, Map<String, String> f, {WifiSecurity security = WifiSecurity.wpa}) {
  String v(String k) => (f[k] ?? '').trim();
  switch (type) {
    case QrContent.url:
      final u = v('url');
      if (u.isEmpty) return '';
      return RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(u) ? u : 'https://$u';
    case QrContent.text:
      return (f['text'] ?? '').trim();
    case QrContent.wifi:
      if (v('ssid').isEmpty) return '';
      final pass = security == WifiSecurity.open ? '' : 'P:${_wifiEscape(f['password'] ?? '')};';
      return 'WIFI:T:${security.code};S:${_wifiEscape(f['ssid'] ?? '')};${pass}H:false;;';
    case QrContent.contact:
      final name = v('name');
      if (name.isEmpty && v('phone').isEmpty && v('email').isEmpty) return '';
      final parts = name.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
      final last = parts.length > 1 ? parts.removeLast() : '';
      final first = parts.join(' ');
      return [
        'BEGIN:VCARD',
        'VERSION:3.0',
        'N:${_vcardEscape(last)};${_vcardEscape(first)};;;',
        'FN:${_vcardEscape(name)}',
        if (v('org').isNotEmpty) 'ORG:${_vcardEscape(v('org'))}',
        if (v('phone').isNotEmpty) 'TEL:${_vcardEscape(v('phone'))}',
        if (v('email').isNotEmpty) 'EMAIL:${_vcardEscape(v('email'))}',
        if (v('website').isNotEmpty) 'URL:${_vcardEscape(v('website'))}',
        'END:VCARD',
      ].join('\n');
    case QrContent.email:
      if (v('to').isEmpty) return '';
      final q = <String>[
        if (v('subject').isNotEmpty) 'subject=${Uri.encodeComponent(v('subject'))}',
        if ((f['body'] ?? '').trim().isNotEmpty) 'body=${Uri.encodeComponent(f['body']!.trim())}',
      ];
      return 'mailto:${v('to')}${q.isEmpty ? '' : '?${q.join('&')}'}';
    case QrContent.phone:
      return v('phone').isEmpty ? '' : 'tel:${v('phone').replaceAll(' ', '')}';
    case QrContent.sms:
      return v('phone').isEmpty ? '' : 'SMSTO:${v('phone').replaceAll(' ', '')}:${f['message'] ?? ''}';
    case QrContent.location:
      final lat = double.tryParse(v('lat')), lon = double.tryParse(v('lon'));
      if (lat == null || lon == null) return '';
      if (lat.abs() > 90 || lon.abs() > 180) throw const FormatException('Latitude goes from -90 to 90 and longitude from -180 to 180.');
      return 'geo:${v('lat')},${v('lon')}';
  }
}

enum QrLevel {
  low('L', '7%', QrErrorCorrectLevel.L),
  medium('M', '15%', QrErrorCorrectLevel.M),
  quartile('Q', '25%', QrErrorCorrectLevel.Q),
  high('H', '30%', QrErrorCorrectLevel.H);

  const QrLevel(this.code, this.recovery, this.level);
  final String code, recovery;
  final int level;
}

enum DotStyle {
  square('Square', 0),
  rounded('Rounded', 0.22),
  dots('Dots', 0.5),
  classy('Classy', 0.12),
  classyRounded('Classy rounded', 0.32),
  extraRounded('Extra rounded', 0.42);

  const DotStyle(this.label, this.radius);
  final String label;
  final double radius;
  bool get inset => this == classy || this == classyRounded;
}

enum CornerStyle {
  square('Square', 0),
  rounded('Rounded', 0.22),
  dot('Dot', 0.5),
  extraRounded('Extra rounded', 0.42);

  const CornerStyle(this.label, this.radius);
  final String label;
  final double radius;
}

/// A QR code's grid of dark modules.
class QrMatrix {
  QrMatrix._(this.size, this._dark);
  final int size;
  final List<bool> _dark;

  bool isDark(int row, int col) => _dark[row * size + col];

  factory QrMatrix.encode(String text, QrLevel level) {
    if (text.isEmpty) throw const FormatException('Enter something to put in the QR code.');
    final QrImage image;
    try {
      image = QrImage(QrCode.fromData(data: text, errorCorrectLevel: level.level));
    } on InputTooLongException {
      throw FormatException('That is too much for one QR code at ${level.code} error correction. Shorten it or choose a lower level.');
    }
    final n = image.moduleCount;
    return QrMatrix._(n, [for (var r = 0; r < n; r++) for (var c = 0; c < n; c++) image.isDark(r, c)]);
  }

  /// Part of one of the three big corner squares.
  bool isFinder(int r, int c) => (r < 7 && c < 7) || (r < 7 && c >= size - 7) || (r >= size - 7 && c < 7);
}

/// One drawn module: a square, rounded square or circle in module units.
class QrShape {
  const QrShape(this.x, this.y, this.inset, this.radius);
  final double x, y, inset, radius;
  bool get circle => radius >= 0.49;
}

/// The design of a QR code.
class QrStyle {
  const QrStyle({
    this.dots = DotStyle.rounded,
    // Square corner squares read on every scanner; Android's ML Kit misses rounded ones.
    this.corners = CornerStyle.square,
    this.cornerDots = CornerStyle.square,
    this.foreground = 0xFF172B4D,
    this.foreground2 = 0xFFD9571F,
    this.background = 0xFFFFFFFF,
    this.gradient = false,
    this.transparent = false,
    this.margin = 4,
  });
  final DotStyle dots;
  final CornerStyle corners, cornerDots;
  final int foreground, foreground2, background;
  final bool gradient, transparent;
  final int margin;
}

/// The shapes for every dark module, in module units including the quiet margin.
List<QrShape> qrShapes(QrMatrix m, QrStyle s) {
  final out = <QrShape>[];
  final n = m.size;
  for (var r = 0; r < n; r++) {
    for (var c = 0; c < n; c++) {
      if (!m.isDark(r, c)) continue;
      final x = (c + s.margin).toDouble(), y = (r + s.margin).toDouble();
      if (m.isFinder(r, c)) {
        final fr = r < 7 ? 0 : n - 7, fc = c < 7 ? 0 : n - 7;
        final lr = r - fr, lc = c - fc;
        final outer = lr == 0 || lr == 6 || lc == 0 || lc == 6;
        final centre = lr >= 2 && lr <= 4 && lc >= 2 && lc <= 4;
        out.add(QrShape(x, y, 0, outer ? s.corners.radius : (centre ? s.cornerDots.radius : 0)));
      } else {
        out.add(QrShape(x, y, s.dots.inset ? 0.06 : 0, s.dots.radius));
      }
    }
  }
  return out;
}

String _hex(int argb) => '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
String _n(double v) => v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

/// A crisp SVG of the QR code, [pixels] wide. [logoDataUri] is placed in the middle on a plain tile.
String qrSvg(QrMatrix m, QrStyle s, {int pixels = 1024, String? logoDataUri}) {
  final size = m.size + s.margin * 2;
  final b = StringBuffer()
    ..write('<svg xmlns="http://www.w3.org/2000/svg" width="$pixels" height="$pixels" viewBox="0 0 $size $size" shape-rendering="geometricPrecision">');
  if (s.gradient) {
    b.write('<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0%" stop-color="${_hex(s.foreground)}"/><stop offset="100%" stop-color="${_hex(s.foreground2)}"/></linearGradient></defs>');
  }
  if (!s.transparent) b.write('<rect width="$size" height="$size" fill="${_hex(s.background)}"/>');
  b.write('<g fill="${s.gradient ? 'url(#g)' : _hex(s.foreground)}">');
  for (final q in qrShapes(m, s)) {
    if (q.circle) {
      b.write('<circle cx="${_n(q.x + 0.5)}" cy="${_n(q.y + 0.5)}" r="0.49"/>');
    } else if (q.radius == 0 && q.inset == 0) {
      b.write('<rect x="${_n(q.x)}" y="${_n(q.y)}" width="1.02" height="1.02"/>');
    } else {
      final rad = math.min(q.radius, 0.49);
      b.write('<rect x="${_n(q.x + q.inset)}" y="${_n(q.y + q.inset)}" width="${_n(1 - 2 * q.inset)}" height="${_n(1 - 2 * q.inset)}" rx="${_n(rad)}"/>');
    }
  }
  b.write('</g>');
  if (logoDataUri != null) {
    final box = m.size * 0.22, xy = (size - box) / 2;
    b.write('<rect x="${_n(xy - 0.12)}" y="${_n(xy - 0.12)}" width="${_n(box + 0.24)}" height="${_n(box + 0.24)}" rx="0.7" fill="${s.transparent ? '#FFFFFF' : _hex(s.background)}"/>');
    b.write('<image href="$logoDataUri" x="${_n(xy)}" y="${_n(xy)}" width="${_n(box)}" height="${_n(box)}" preserveAspectRatio="xMidYMid meet"/>');
  }
  b.write('</svg>');
  return b.toString();
}

/// What a scanned code holds, for showing it with the right labels.
class ScanInfo {
  const ScanInfo(this.kind, this.title, this.fields, {this.link});
  final String kind, title;
  final List<(String, String)> fields;
  final String? link;
}

Map<String, String> _parseWifi(String t) {
  final out = <String, String>{};
  var key = '', buf = '', inKey = true;
  for (var i = 5; i < t.length; i++) {
    final ch = t[i];
    if (ch == '\\' && i + 1 < t.length) {
      buf += t[++i];
      continue;
    }
    if (inKey && ch == ':') {
      key = buf.toUpperCase();
      buf = '';
      inKey = false;
    } else if (ch == ';') {
      if (key.isNotEmpty) out[key] = buf;
      key = '';
      buf = '';
      inKey = true;
    } else {
      buf += ch;
    }
  }
  return out;
}

String _unescapeVcard(String v) => v.replaceAll(r'\n', '\n').replaceAllMapped(RegExp(r'\\([\\;,])'), (m) => m[1]!);

/// Reads the meaning of a scanned code, as the web app's scanner does.
ScanInfo describeScan(String raw) {
  final t = raw.trim();
  if (RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(t)) {
    final host = Uri.tryParse(t)?.host ?? t;
    return ScanInfo('url', 'Website link', [('Site', host)], link: t);
  }
  if (t.toUpperCase().startsWith('WIFI:')) {
    final w = _parseWifi(t);
    final sec = w['T'];
    return ScanInfo('wifi', 'Wi-Fi network', [
      ('Network', w['S'] ?? '—'),
      ('Security', sec == null || sec.isEmpty || sec == 'nopass' ? 'None' : sec),
      if ((w['P'] ?? '').isNotEmpty) ('Password', w['P']!),
      if (w['H'] == 'true') ('Hidden', 'Yes'),
    ]);
  }
  if (t.toUpperCase().startsWith('BEGIN:VCARD')) {
    final fields = <(String, String)>[];
    for (final line in t.split(RegExp(r'\r?\n'))) {
      final i = line.indexOf(':');
      if (i < 0) continue;
      final key = line.substring(0, i).split(';').first.toUpperCase();
      final value = _unescapeVcard(line.substring(i + 1));
      final label = {'FN': 'Name', 'ORG': 'Company', 'TEL': 'Phone', 'EMAIL': 'Email', 'URL': 'Website', 'ADR': 'Address', 'TITLE': 'Job title'}[key];
      if (label != null && value.trim().isNotEmpty) fields.add((label, value.replaceAll(';', ' ').trim()));
    }
    return ScanInfo('contact', 'Contact card', fields);
  }
  if (t.toLowerCase().startsWith('mailto:')) {
    final u = Uri.tryParse(t);
    return ScanInfo('email', 'Email', [
      ('To', u?.path ?? t.substring(7)),
      if ((u?.queryParameters['subject'] ?? '').isNotEmpty) ('Subject', u!.queryParameters['subject']!),
      if ((u?.queryParameters['body'] ?? '').isNotEmpty) ('Message', u!.queryParameters['body']!),
    ]);
  }
  if (t.toLowerCase().startsWith('tel:')) return ScanInfo('phone', 'Phone number', [('Number', t.substring(4))]);
  final sms = RegExp(r'^smsto:([^:]*):?(.*)$', caseSensitive: false, dotAll: true).firstMatch(t);
  if (sms != null) return ScanInfo('sms', 'SMS', [('To', sms[1]!), if (sms[2]!.isNotEmpty) ('Message', sms[2]!)]);
  final geo = RegExp(r'^geo:(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)', caseSensitive: false).firstMatch(t);
  if (geo != null) return ScanInfo('location', 'Location', [('Latitude', geo[1]!), ('Longitude', geo[2]!)]);
  return ScanInfo('text', 'Text', const []);
}
