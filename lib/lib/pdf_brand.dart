/// SVR Tuition PDF brand kit (receipts, report cards): black + gold header band with the logo, clean white body,
/// rounded cards and a "Computer-generated · page x of y" footer — the same look as the server report card
/// (`src/lib/report-card/pdf.ts`). Built with `package:pdf` widgets: no WebView, no HTML conversion, nothing that
/// can hang. Assets load on the UI isolate ([loadPdfAssets]); documents build inside `Isolate.run` from raw bytes.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'date_utils.dart' show formatIndianNumber;

abstract final class Brand {
  static const black = PdfColor.fromInt(0xff0b0b0f);
  static const charcoal = PdfColor.fromInt(0xff1c1c22);
  static const gold = PdfColor.fromInt(0xffc9a227);
  static const goldLight = PdfColor.fromInt(0xffe8d08a);
  static const goldSoft = PdfColor.fromInt(0xfffbf6e6);
  static const ink = PdfColor.fromInt(0xff111827);
  static const body = PdfColor.fromInt(0xff374151);
  static const muted = PdfColor.fromInt(0xff6b7280);
  static const line = PdfColor.fromInt(0xffe5e7eb);
  static const soft = PdfColor.fromInt(0xfff9fafb);
  static const white = PdfColors.white;
  static const good = PdfColor.fromInt(0xff059669);
  static const info = PdfColor.fromInt(0xff2563eb);
  static const warn = PdfColor.fromInt(0xffd97706);
  static const bad = PdfColor.fromInt(0xffdc2626);
}

/// Logo and fonts as raw bytes, so they can cross into a background isolate.
class PdfAssets {
  final Uint8List? logo;
  final ByteData? regular, bold, tamil;
  const PdfAssets({this.logo, this.regular, this.bold, this.tamil});

  /// Noto Sans loaded: ₹ and accented / non-Latin-1 names render. Otherwise built-in Helvetica (Latin-1 only).
  bool get unicode => regular != null && bold != null;
}

PdfAssets? _assets;

/// Logo from the app bundle + Noto Sans (₹, names) and Noto Sans Tamil as a fallback, downloaded once and kept on
/// disk so later PDFs work offline. Never throws: a missing font falls back to Helvetica with "Rs." spelled out.
Future<PdfAssets> loadPdfAssets() async {
  final cached = _assets;
  if (cached != null && cached.unicode) return cached;
  Uint8List? logo;
  try {
    logo = (await rootBundle.load('assets/svr-logo.jpeg')).buffer.asUint8List();
  } catch (_) {
    logo = null; // a broken asset must never stop the document
  }
  final fonts = await Future.wait([
    _font('NotoSans-Regular', PdfGoogleFonts.notoSansRegular),
    _font('NotoSans-Bold', PdfGoogleFonts.notoSansBold),
    _font('NotoSansTamil-Regular', PdfGoogleFonts.notoSansTamilRegular),
  ]);
  return _assets = PdfAssets(logo: logo, regular: fonts[0], bold: fonts[1], tamil: fonts[2]);
}

Future<ByteData?> _font(String name, Future<pw.Font> Function() download) async {
  File? file;
  try {
    final dir = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}pdf-fonts');
    file = File('${dir.path}${Platform.pathSeparator}$name.ttf');
    if (file.existsSync() && file.lengthSync() > 1000) return ByteData.sublistView(await file.readAsBytes());
    if (!dir.existsSync()) dir.createSync(recursive: true);
  } catch (_) {
    file = null;
  }
  try {
    final f = await download().timeout(const Duration(seconds: 10));
    if (f is! pw.TtfFont) return null;
    try {
      await file?.writeAsBytes(f.data.buffer.asUint8List(f.data.offsetInBytes, f.data.lengthInBytes), flush: true);
    } catch (_) {}
    return f.data;
  } catch (_) {
    return null;
  }
}

/// Text for a PDF: control characters and emoji removed; with only Helvetica (Latin-1) the rupee sign is spelled
/// "Rs.", dashes / quotes / ellipses become ASCII and anything else that cannot render becomes "?".
String pdfText(String s, {required bool unicode}) {
  var t = s
      .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]'), '')
      .replaceAll(RegExp(r'[\u{1F000}-\u{1FFFF}\u{2600}-\u{27BF}\u{FE0F}\u{200D}]', unicode: true), '');
  if (unicode) return t;
  t = t
      .replaceAll('₹', 'Rs.')
      .replaceAll(RegExp('[–—−]'), '-')
      .replaceAll(RegExp('[‘’]'), "'")
      .replaceAll(RegExp('[“”]'), '"')
      .replaceAll('…', '...')
      .replaceAll('•', '·')
      .replaceAll('✓', '')
      .replaceAll('✕', 'x');
  return t.replaceAll(RegExp(r'[^\u0009\u000A\u000D -~ -ÿ]'), '?');
}

/// Everything a document builder needs, created inside the build isolate.
class PdfKit {
  final PdfAssets assets;
  final pw.ThemeData theme;
  final pw.MemoryImage? logo;
  PdfKit._(this.assets, this.theme, this.logo);

  factory PdfKit(PdfAssets a) {
    final theme = a.unicode
        ? pw.ThemeData.withFont(base: pw.Font.ttf(a.regular!), bold: pw.Font.ttf(a.bold!), fontFallback: [if (a.tamil != null) pw.Font.ttf(a.tamil!)])
        : pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold());
    pw.MemoryImage? logo;
    try {
      logo = a.logo == null ? null : pw.MemoryImage(a.logo!);
    } catch (_) {
      logo = null;
    }
    return PdfKit._(a, theme, logo);
  }

  String t(String s) => pdfText(s, unicode: assets.unicode);

  /// ₹1,500 / ₹1,500.50 (Rs. without the Noto font).
  String money(int paise, {bool decimals = false}) {
    final n = formatIndianNumber(paise / 100, minFractionDigits: decimals ? 2 : 0, maxFractionDigits: decimals || paise % 100 != 0 ? 2 : 0);
    return assets.unicode ? '₹$n' : 'Rs. $n';
  }

  static const margin = 36.0;

  pw.TextStyle style(double size, {PdfColor color = Brand.ink, bool bold = false, double? letterSpacing}) =>
      pw.TextStyle(fontSize: size, color: color, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal, letterSpacing: letterSpacing);

  pw.Widget text(String s, double size, {PdfColor color = Brand.ink, bool bold = false, double? letterSpacing, pw.TextAlign? align, int? maxLines}) => pw.Text(
    t(s),
    style: style(size, color: color, bold: bold, letterSpacing: letterSpacing),
    textAlign: align,
    maxLines: maxLines,
    overflow: maxLines == null ? null : pw.TextOverflow.clip,
  );

  /// Full-width black band with the logo, "SVR TUITION", a gold subtitle and right-aligned lines; thin gold rule below.
  pw.Widget headerBand({required String subtitle, String? tagline, required String rightTitle, List<String> rightLines = const []}) => pw.Column(
    children: [
      pw.Container(
        color: Brand.black,
        padding: const pw.EdgeInsets.fromLTRB(margin, 18, margin, 18),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            if (logo != null)
              pw.Container(
                width: 60,
                height: 60,
                margin: const pw.EdgeInsets.only(right: 14),
                decoration: pw.BoxDecoration(
                  shape: pw.BoxShape.circle,
                  border: pw.Border.all(color: Brand.gold, width: 1.5),
                ),
                child: pw.ClipOval(child: pw.Image(logo!, fit: pw.BoxFit.cover)),
              ),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  text('SVR TUITION', 21, color: Brand.white, bold: true, letterSpacing: 1.2),
                  pw.SizedBox(height: 3),
                  text(subtitle, 11.5, color: Brand.gold),
                  if (tagline != null) ...[pw.SizedBox(height: 3), text(tagline, 8.5, color: Brand.goldLight)],
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                text(rightTitle, 12.5, color: Brand.white, bold: true, letterSpacing: 0.8, align: pw.TextAlign.right),
                for (final l in rightLines) ...[pw.SizedBox(height: 3), text(l, 8.5, color: Brand.goldLight, align: pw.TextAlign.right)],
              ],
            ),
          ],
        ),
      ),
      pw.Container(height: 3, color: Brand.gold),
    ],
  );

  /// Slim band for continuation pages so page 2 still reads as the same document.
  pw.Widget slimBand(String right) => pw.Column(
    children: [
      pw.Container(
        color: Brand.black,
        padding: const pw.EdgeInsets.symmetric(horizontal: margin, vertical: 10),
        child: pw.Row(
          children: [
            text('SVR TUITION', 10, color: Brand.gold, bold: true, letterSpacing: 1),
            pw.Spacer(),
            pw.Flexible(
              child: text(right, 9, color: Brand.goldLight, align: pw.TextAlign.right, maxLines: 1),
            ),
          ],
        ),
      ),
      pw.Container(height: 2, color: Brand.gold),
    ],
  );

  pw.Widget footer(pw.Context ctx, String note) => pw.Padding(
    padding: const pw.EdgeInsets.fromLTRB(margin, 6, margin, 18),
    child: pw.Column(
      children: [
        pw.Container(height: 0.6, color: Brand.line),
        pw.SizedBox(height: 6),
        pw.Row(
          children: [
            pw.Expanded(child: text(note, 7.5, color: Brand.muted, maxLines: 2)),
            text('Computer-generated · page ${ctx.pageNumber} of ${ctx.pagesCount}', 7.5, color: Brand.muted),
          ],
        ),
      ],
    ),
  );

  /// Section title: a gold tick, an uppercase label and a hairline to the right edge.
  pw.Widget heading(String label) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 14, bottom: 8),
    child: pw.Row(
      children: [
        pw.Container(width: 3, height: 12, color: Brand.gold),
        pw.SizedBox(width: 6),
        text(label.toUpperCase(), 9.5, bold: true, letterSpacing: 0.8),
        pw.SizedBox(width: 8),
        pw.Expanded(child: pw.Container(height: 0.5, color: Brand.line)),
      ],
    ),
  );

  /// Rounded card.
  pw.Widget card(pw.Widget child, {PdfColor fill = Brand.soft, PdfColor border = Brand.line, pw.EdgeInsets padding = const pw.EdgeInsets.all(10)}) =>
      pw.Container(
        padding: padding,
        decoration: pw.BoxDecoration(
          color: fill,
          borderRadius: pw.BorderRadius.circular(8),
          border: pw.Border.all(color: border, width: 0.8),
        ),
        child: child,
      );

  /// Label above a value, inside a card (receipt detail grid, report-card KPI tiles).
  pw.Widget tile(String label, String value, {String? sub, PdfColor valueColor = Brand.ink, double valueSize = 11.5}) => card(
    pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        text(label.toUpperCase(), 7, color: Brand.muted, bold: true, letterSpacing: 0.6),
        pw.SizedBox(height: 3),
        text(value, valueSize, color: valueColor, bold: true, maxLines: 2),
        if (sub != null && sub.isNotEmpty) ...[pw.SizedBox(height: 2), text(sub, 7.5, color: Brand.muted, maxLines: 2)],
      ],
    ),
  );

  /// Small pill (PAID / PENDING …).
  pw.Widget pill(String label, PdfColor color) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: pw.BoxDecoration(color: color, borderRadius: pw.BorderRadius.circular(10)),
    child: text(label, 8, color: Brand.white, bold: true, letterSpacing: 0.8),
  );

  /// Page theme with no margin (the header band is full bleed); content adds its own side padding.
  pw.PageTheme pageTheme() => pw.PageTheme(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero, theme: theme);

  /// Side padding for body content.
  pw.Widget body(pw.Widget child) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: margin),
    child: child,
  );
}
