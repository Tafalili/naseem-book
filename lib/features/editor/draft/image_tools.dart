import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Opens the browser file picker for images.
Future<List<web.File>> pickImages({bool multiple = true}) => pickFiles(
    accept: 'image/jpeg,image/png,image/webp,image/heic,image/heif', multiple: multiple);

/// Opens the browser file picker.
Future<List<web.File>> pickFiles({required String accept, bool multiple = false}) {
  final c = Completer<List<web.File>>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = accept
    ..multiple = multiple;
  void done() {
    if (c.isCompleted) return;
    final files = input.files;
    c.complete([
      if (files != null)
        for (var i = 0; i < files.length; i++) files.item(i)!,
    ]);
  }

  input.onchange = ((web.Event _) => done()).toJS;
  input.addEventListener('cancel', ((web.Event _) => done()).toJS);
  input.click();
  return c.future;
}

class CompressedPhoto {
  const CompressedPhoto(this.full, this.preview, this.width, this.height);
  final web.Blob full;
  final web.Blob preview;
  final int width, height;
}

/// Decodes with the browser (EXIF orientation applied), then re-encodes:
/// full ≤ 3000 px long side and ≤ ~1.5 MB; preview ≤ 1000 px for editing.
Future<CompressedPhoto> compressPhoto(web.File file,
    {int maxSide = 3000, int maxBytes = 1500000, int previewSide = 1000}) async {
  final url = web.URL.createObjectURL(file);
  try {
    final img = web.HTMLImageElement()..src = url;
    await img.decode().toDart;
    final w0 = img.naturalWidth, h0 = img.naturalHeight;

    var side = math.min(maxSide, math.max(w0, h0));
    web.Blob? full;
    var w = 0, h = 0;
    for (var attempt = 0; attempt < 6; attempt++) {
      final k = side / math.max(w0, h0);
      w = (w0 * k).round();
      h = (h0 * k).round();
      final canvas = _draw(img, w, h);
      for (final q in const [.9, .85, .8, .72]) {
        full = await _toJpeg(canvas, q);
        if (full.size <= maxBytes) break;
      }
      if (full!.size <= maxBytes) break;
      side = (side * .85).round();
    }

    final pk = math.min(1.0, previewSide / math.max(w, h));
    final preview = await _toJpeg(_draw(img, (w * pk).round(), (h * pk).round()), .8);
    return CompressedPhoto(full!, preview, w, h);
  } finally {
    web.URL.revokeObjectURL(url);
  }
}

web.HTMLCanvasElement _draw(web.HTMLImageElement img, int w, int h) {
  final canvas = web.HTMLCanvasElement()
    ..width = w
    ..height = h;
  final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
  ctx.imageSmoothingQuality = 'high';
  ctx.drawImage(img, 0, 0, w, h);
  return canvas;
}

Future<web.Blob> _toJpeg(web.HTMLCanvasElement canvas, double quality) {
  final c = Completer<web.Blob>();
  canvas.toBlob(
    ((web.Blob? b) => b == null ? c.completeError(StateError('encode failed')) : c.complete(b))
        .toJS,
    'image/jpeg',
    quality.toJS,
  );
  return c.future;
}

/// Reads a Blob (or File) into memory.
Future<Uint8List> blobBytes(web.Blob b) async =>
    (await b.arrayBuffer().toDart).toDart.asUint8List();

/// Encodes a canvas as JPEG with the browser's encoder.
Future<web.Blob> canvasToJpeg(web.HTMLCanvasElement canvas, double quality) => _toJpeg(canvas, quality);

/// Turns a white (or near-white) background transparent, for a name or
/// sticker designed on a white page. [tolerance] 0..1: higher also clears
/// light grey shadows and paper texture. Soft edges are kept, and the white
/// halo is removed from edge pixels so the letters print clean on any cover.
/// The result is trimmed to the drawing and encoded as PNG.
Future<CompressedPhoto> removeWhiteBackground(Uint8List src,
    {double tolerance = .12, int previewSide = 1000}) async {
  final url = web.URL.createObjectURL(web.Blob([src.toJS].toJS));
  try {
    final img = web.HTMLImageElement()..src = url;
    await img.decode().toDart;
    final w = img.naturalWidth, h = img.naturalHeight;
    final canvas = _draw(img, w, h);
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    final data = ctx.getImageData(0, 0, w, h);
    final px = data.data.toDart;

    // "Ink" = how far a pixel is from white (darkest channel).
    // Below t0: background (transparent). Above t1: fully opaque.
    final t0 = 8 + tolerance * 110, t1 = t0 + 70;
    var minX = w, minY = h, maxX = -1, maxY = -1;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final r = px[i], g = px[i + 1], b = px[i + 2];
        final ink = 255 - math.min(r, math.min(g, b));
        double a = ((ink - t0) / (t1 - t0)).clamp(0.0, 1.0);
        a *= px[i + 3] / 255;
        if (a <= 0) {
          px[i + 3] = 0;
          continue;
        }
        if (a < 1) {
          // Un-mix the white: c = a*fg + (1-a)*255  =>  fg = (c - (1-a)*255) / a
          final k = (1 - a) * 255;
          px[i] = ((r - k) / a).round().clamp(0, 255);
          px[i + 1] = ((g - k) / a).round().clamp(0, 255);
          px[i + 2] = ((b - k) / a).round().clamp(0, 255);
        }
        px[i + 3] = (a * 255).round();
        if (a > .03) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < 0) throw StateError('empty');
    ctx.putImageData(data, 0, 0);

    // Trim to the drawing, with a small margin.
    final m = (math.max(maxX - minX, maxY - minY) * .02).round() + 2;
    final cx = math.max(0, minX - m), cy = math.max(0, minY - m);
    final cw = math.min(w, maxX + m + 1) - cx, ch = math.min(h, maxY + m + 1) - cy;
    var ow = cw, oh = ch;
    late web.HTMLCanvasElement out;
    late web.Blob full;
    // Order photos are limited to 5 MB: shrink the PNG until it fits.
    for (var attempt = 0; attempt < 6; attempt++) {
      out = web.HTMLCanvasElement()
        ..width = ow
        ..height = oh;
      final octx = out.getContext('2d') as web.CanvasRenderingContext2D;
      octx.imageSmoothingQuality = 'high';
      octx.drawImage(canvas, cx.toDouble(), cy.toDouble(), cw.toDouble(), ch.toDouble(), 0, 0,
          ow.toDouble(), oh.toDouble());
      full = await _toPng(out);
      if (full.size <= 4500000) break;
      ow = (ow * .8).round();
      oh = (oh * .8).round();
    }

    final pk = math.min(1.0, previewSide / math.max(ow, oh));
    final pv = web.HTMLCanvasElement()
      ..width = math.max(1, (ow * pk).round())
      ..height = math.max(1, (oh * pk).round());
    final pctx = pv.getContext('2d') as web.CanvasRenderingContext2D;
    pctx.imageSmoothingQuality = 'high';
    pctx.drawImage(out, 0, 0, pv.width.toDouble(), pv.height.toDouble());
    return CompressedPhoto(full, await _toPng(pv), ow, oh);
  } finally {
    web.URL.revokeObjectURL(url);
  }
}

Future<web.Blob> _toPng(web.HTMLCanvasElement canvas) {
  final c = Completer<web.Blob>();
  canvas.toBlob(
    ((web.Blob? b) => b == null ? c.completeError(StateError('encode failed')) : c.complete(b)).toJS,
    'image/png',
  );
  return c.future;
}

/// True when [bytes] start with the PNG signature.
bool isPng(Uint8List bytes) =>
    bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
