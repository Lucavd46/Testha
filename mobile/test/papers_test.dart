import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart';
import 'package:unlimited/core/device/papers.dart';

/// Vrai moteur PDF, sur cet ordinateur : le même que sur le téléphone.
Uint8List photo({int w = 300, int h = 200, bool png = false}) {
  final i = img.Image(width: w, height: h)..clear(img.ColorRgb8(200, 30, 30));
  i.exif.gpsIfd.setGpsLocation(latitude: 48.5, longitude: 6.5);
  return png ? img.encodePng(i) : img.encodeJpg(i);
}

void main() {
  final papers = PdfiumPapers();
  setUpAll(() {
    final lib = Platform.environment['PDFIUM_PATH'];
    if (lib == null) fail('PDFIUM_PATH manque : bash tool/pdfium_host.sh, puis relancer avec la ligne affichée.');
    Pdfrx.pdfiumModulePath = lib;
    Pdfrx.getCacheDirectory = () => Directory.systemTemp.path;
  });

  test('photo : position retirée, petite, lisible ; fichier abîmé refusé', () async {
    expect(img.decodeJpg(photo())!.exif.gpsIfd.isEmpty, isFalse);
    final p = await papers.prepare(photo(w: 3000, h: 1000), 'image/jpeg');
    final back = img.decodeJpg(p.bytes)!;
    expect((p.mime, p.pages, back.width, back.exif.gpsIfd.isEmpty), ('image/jpeg', 1, 2200, true));
    expect((await papers.prepare(photo(png: true), 'image/png')).mime, 'image/jpeg');
    for (final mime in ['image/png', 'application/pdf']) {
      await expectLater(papers.prepare(Uint8List.fromList('%PDF-1.4 fichier coupé'.codeUnits), mime), throwsA(isA<PaperException>().having((e) => e.trouble, 'trouble', PaperTrouble.unreadable)));
    }
  });

  test('assembler : un seul PDF, pages dans l’ordre, relu à l’identique', () async {
    final a = await papers.prepare(photo(), 'image/jpeg'), b = await papers.prepare(photo(w: 200, h: 300), 'image/jpeg');
    final two = await papers.bind([a, b]);
    final pdf = await papers.prepare(two, 'application/pdf');
    expect(pdf.pages, 2);
    final all = await papers.bind([b, pdf]);
    final pages = await papers.open(all);
    expect([for (var i = 0; i < pages.count; i++) pages.ratio(i) > 1], [false, true, false]);
    final shown = await pages.render(1, 120);
    expect(shown.width, 120);
    expect(shown.height, closeTo(80, 1)); // dimensions en points arrondies
    await pages.close();
  });
}
