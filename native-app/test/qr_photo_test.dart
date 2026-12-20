import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omni_suite/engine/photo_engine.dart';
import 'package:omni_suite/engine/qr_engine.dart';

void main() {
  test('QR payloads match the web app', () {
    expect(qrPayload(QrContent.url, {'url': 'example.com'}), 'https://example.com');
    expect(qrPayload(QrContent.url, {'url': 'mailto:a@b.c'}), 'mailto:a@b.c');
    expect(qrPayload(QrContent.wifi, {'ssid': 'Home;Net', 'password': 'a:b"c'}), r'WIFI:T:WPA;S:Home\;Net;P:a\:b\"c;H:false;;');
    expect(qrPayload(QrContent.wifi, {'ssid': 'Cafe'}, security: WifiSecurity.open), 'WIFI:T:nopass;S:Cafe;H:false;;');
    expect(qrPayload(QrContent.contact, {'name': 'Asha Verma', 'phone': '123'}), 'BEGIN:VCARD\nVERSION:3.0\nN:Verma;Asha;;;\nFN:Asha Verma\nTEL:123\nEND:VCARD');
    expect(qrPayload(QrContent.email, {'to': 'a@b.c', 'subject': 'Hi there'}), 'mailto:a@b.c?subject=Hi%20there');
    expect(qrPayload(QrContent.sms, {'phone': '+91 1', 'message': 'ok'}), 'SMSTO:+911:ok');
    expect(qrPayload(QrContent.location, {'lat': '25.59', 'lon': '85.13'}), 'geo:25.59,85.13');
    expect(() => qrPayload(QrContent.location, {'lat': '95', 'lon': '0'}), throwsFormatException);
    expect(qrPayload(QrContent.text, {}), '');
  });

  test('QR matrix and SVG', () {
    final m = QrMatrix.encode('https://example.com', QrLevel.high);
    expect(m.size, greaterThanOrEqualTo(21));
    expect(m.isDark(0, 0), isTrue); // finder corner
    final svg = qrSvg(m, const QrStyle(gradient: true));
    expect(svg, startsWith('<svg'));
    expect(svg, contains('linearGradient'));
    expect(qrShapes(m, const QrStyle(dots: DotStyle.dots)).where((s) => s.circle), isNotEmpty);
    expect(() => QrMatrix.encode('x' * 4000, QrLevel.high), throwsFormatException);
  });

  test('scanned text is described', () {
    final wifi = describeScan(r'WIFI:T:WPA;S:Home\;Net;P:secret;;');
    expect(wifi.kind, 'wifi');
    expect(wifi.fields, contains(('Network', 'Home;Net')));
    expect(wifi.fields, contains(('Password', 'secret')));
    expect(describeScan('https://omni.example/x').link, 'https://omni.example/x');
    final card = describeScan('BEGIN:VCARD\nVERSION:3.0\nFN:Asha Verma\nTEL:123\nEND:VCARD');
    expect(card.fields, contains(('Name', 'Asha Verma')));
    expect(describeScan('geo:1.5,2.5').kind, 'location');
    expect(describeScan('hello').kind, 'text');
  });

  test('photo crop and straighten maths', () {
    expect(straightenScale(400, 300, 0), 1);
    expect(straightenScale(400, 300, 10), greaterThan(1.1));
    final square = aspectCrop(400, 200, 1);
    expect(square.width * 400, closeTo(200, 0.001));
    expect(square.height, closeTo(1, 0.001));
    expect(square.left, closeTo(0.25, 0.001));
    expect(PhotoAdjust().isDefault, isTrue);
    expect(PhotoAdjust.fromFilter(photoFilters.firstWhere((f) => f.id == 'bw')).mode, ColorMode.blackWhite);
    expect(const Rect.fromLTWH(0, 0, 1, 1).width, 1);
  });
}
