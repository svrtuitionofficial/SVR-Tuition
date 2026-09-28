/// Printable class QR posters: A4, one code per page, a ~12 cm QR the tutor's phone reads from across a desk.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'class_qr.dart';

/// One poster. Plain data only (no widgets, no clients), so the list crosses the isolate boundary.
/// [title]: batch name or 'All batches'; [label]: the admin's label when it says something else; [issued]: display date.
typedef ClassQrPoster = ({ClassQr qr, String title, String? label, String issued});

/// Builds the PDF on a background isolate (QR encoding + layout, one page per code).
Future<Uint8List> buildClassQrPdf(List<ClassQrPoster> posters) => Isolate.run(() => classQrPdf(posters));

// Phone keyboards auto-convert "--" and quotes; built-in Helvetica has no glyphs for them outside Latin-1.
const _typographic = {'—': '-', '–': '-', '‘': "'", '’': "'", '“': '"', '”': '"', '…': '...'};
String _latin1(String s) => _typographic.entries.fold(s, (t, e) => t.replaceAll(e.key, e.value));

/// Same as [buildClassQrPdf] on the calling isolate (tests).
// ponytail: built-in Helvetica covers Latin-1 only (a Tamil batch name prints as boxes); embed a TTF if that happens.
Future<Uint8List> classQrPdf(List<ClassQrPoster> posters) {
  const mm = PdfPageFormat.mm;
  final doc = pw.Document(title: 'SVR Tuition attendance QR', author: 'SVR Tuition');
  for (final p in posters) {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 18 * mm, vertical: 16 * mm),
        build: (_) => pw.Column(
          children: [
            pw.Text('SVR Tuition', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: PdfColors.green800)),
            pw.SizedBox(height: 1 * mm),
            pw.Text('Attendance QR', style: pw.TextStyle(fontSize: 32, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8 * mm),
            pw.Text(_latin1(p.title), textAlign: pw.TextAlign.center, maxLines: 2, style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold)),
            if (p.label != null) pw.Text(_latin1(p.label!), textAlign: pw.TextAlign.center, maxLines: 2, style: const pw.TextStyle(fontSize: 14, color: PdfColors.grey700)),
            pw.SizedBox(height: 10 * mm),
            pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(errorCorrectLevel: pw.BarcodeQRCorrectionLevel.high), // survives tape, scuffs, glare
              data: p.qr.payload,
              width: 120 * mm,
              height: 120 * mm,
            ),
            pw.SizedBox(height: 10 * mm),
            pw.Text('Tutor: open SVR app » Attendance » Scan class QR', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 15)),
            pw.Spacer(),
            pw.Text(
              'Code ref ${p.qr.id.substring(0, 8).toUpperCase()} · issued ${p.issued} · a newer printout replaces this one',
              textAlign: pw.TextAlign.center,
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
            ),
          ],
        ),
      ),
    );
  }
  return doc.save();
}
