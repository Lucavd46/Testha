import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

/// Lire et assembler des documents sur le téléphone seulement : aucun service externe, aucune lecture de texte en ligne.
abstract class Papers {
  /// Prépare un fichier choisi : photo redressée, allégée et sans position GPS ; PDF vérifié page par page.
  /// Lève [PaperException] si le fichier ne s'ouvre pas.
  Future<Paper> prepare(Uint8List bytes, String mime);
  Future<PaperPages> open(Uint8List pdf);
  /// Un seul PDF, dans l'ordre donné.
  Future<Uint8List> bind(List<Paper> parts);
}

/// [text] : texte déjà présent dans un PDF, vide pour une photo ou un document scanné.
typedef Paper = ({Uint8List bytes, String mime, int pages, String text});

abstract class PaperPages {
  int get count;
  /// Largeur divisée par hauteur.
  double ratio(int page);
  Future<ui.Image> render(int page, int width);
  Future<void> close();
}

enum PaperTrouble { unreadable, locked }

class PaperException implements Exception {
  final PaperTrouble trouble;
  const PaperException(this.trouble);
  String get message => trouble == PaperTrouble.locked
      ? 'Ce PDF est protégé par un mot de passe : il ne peut pas être affiché ici. Choisissez une copie sans mot de passe, ou une photo.'
      : 'Ce fichier ne s’ouvre pas : il est abîmé ou incomplet. Choisissez-le à nouveau, ou prenez une photo du document.';
}

class PdfiumPapers implements Papers {
  static const _side = 2200;
  static Future<void>? _ready;

  /// Le premier travail confié au moteur part avant ses réglages : un travail vide passe d'abord.
  static Future<void> _engine() => _ready ??= () async {
        Pdfrx.getCacheDirectory ??= () async => (await getTemporaryDirectory()).path;
        await PdfrxEntryFunctions.instance.compute((_) => 0, 0);
        await PdfrxEntryFunctions.instance.init();
      }();

  Future<PdfDocument> _open(Uint8List pdf) async {
    await _engine();
    try {
      final d = await PdfDocument.openData(pdf, sourceName: 'piece-${DateTime.now().microsecondsSinceEpoch}');
      if (d.pages.isEmpty) throw const PaperException(PaperTrouble.unreadable);
      return d;
    } on PaperException {
      rethrow;
    } on PdfPasswordException {
      throw const PaperException(PaperTrouble.locked);
    } catch (_) {
      throw const PaperException(PaperTrouble.unreadable);
    }
  }

  @override
  Future<Paper> prepare(Uint8List bytes, String mime) async {
    if (mime != 'application/pdf') {
      final jpeg = await Isolate.run(() => _clean(bytes));
      if (jpeg == null) throw const PaperException(PaperTrouble.unreadable);
      return (bytes: jpeg, mime: 'image/jpeg', pages: 1, text: '');
    }
    final d = await _open(bytes);
    try {
      final text = StringBuffer();
      for (final p in d.pages) {
        // Une page impossible à afficher se découvre ici, pas au moment d'envoyer.
        final seen = await p.render(fullWidth: 60, fullHeight: 60 * p.height / p.width);
        if (seen == null) throw const PaperException(PaperTrouble.unreadable);
        seen.dispose();
        if (text.length < 20000) text.writeln((await p.loadText())?.fullText ?? '');
      }
      return (bytes: bytes, mime: mime, pages: d.pages.length, text: '$text'.trim());
    } finally {
      await d.dispose();
    }
  }

  /// Les données cachées d'une photo (position, appareil, date) ne suivent pas la copie.
  static Uint8List? _clean(Uint8List bytes) {
    try {
      final raw = img.decodeImage(bytes);
      if (raw == null) return null;
      var i = img.bakeOrientation(raw);
      if (i.width > _side || i.height > _side) i = i.width >= i.height ? img.copyResize(i, width: _side, interpolation: img.Interpolation.average) : img.copyResize(i, height: _side, interpolation: img.Interpolation.average);
      if (i.hasAlpha) i = img.compositeImage(img.Image(width: i.width, height: i.height)..clear(img.ColorRgb8(255, 255, 255)), i);
      i.exif = img.ExifData();
      return img.encodeJpg(i, quality: 85);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PaperPages> open(Uint8List pdf) async => _Pages(await _open(pdf));

  @override
  Future<Uint8List> bind(List<Paper> parts) async {
    await _engine();
    final sources = <PdfDocument>[];
    PdfDocument? out;
    try {
      for (final p in parts) {
        if (p.mime == 'application/pdf') {
          sources.add(await _open(p.bytes));
        } else {
          final size = img.JpegDecoder().startDecode(p.bytes);
          if (size == null) throw const PaperException(PaperTrouble.unreadable);
          // Sur une page A4, debout ou couchée, sans déformer.
          final wide = size.width > size.height;
          final (w, h) = wide ? (842.0, 595.0) : (595.0, 842.0);
          final scale = w / size.width < h / size.height ? w / size.width : h / size.height;
          sources.add(await PdfDocument.createFromJpegData(p.bytes, width: size.width * scale, height: size.height * scale, sourceName: 'photo-${sources.length}'));
        }
      }
      out = await PdfDocument.createNew(sourceName: 'envoi');
      out.pages = [for (final d in sources) ...d.pages];
      return await out.encodePdf();
    } finally {
      await out?.dispose();
      for (final d in sources) {
        await d.dispose();
      }
    }
  }
}

class _Pages implements PaperPages {
  final PdfDocument _d;
  _Pages(this._d);
  @override
  int get count => _d.pages.length;
  @override
  double ratio(int page) => _d.pages[page].width / _d.pages[page].height;
  @override
  Future<ui.Image> render(int page, int width) async {
    final i = await _d.pages[page].render(fullWidth: width.toDouble(), fullHeight: width / ratio(page));
    if (i == null) throw const PaperException(PaperTrouble.unreadable);
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(i.pixels, i.width, i.height, ui.PixelFormat.bgra8888, done.complete);
    final image = await done.future;
    i.dispose();
    return image;
  }

  @override
  Future<void> close() => _d.dispose();
}

final papersProvider = Provider<Papers>((ref) => PdfiumPapers());
