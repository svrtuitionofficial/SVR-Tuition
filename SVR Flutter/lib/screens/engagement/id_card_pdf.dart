/// A9: student ID cards (CR80, single or 10 per A4 sheet) and certificates (A4 landscape) in the SVR black + gold
/// brand. Builders are pure (safe inside `Isolate.run`, testable without a device); [idCardsPdfBytes] /
/// [certificatesPdfBytes] load assets + photos on the UI isolate and lay out on a background isolate.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../lib/pdf_brand.dart';
import 'rewards_data.dart' show certificateTypes, studentCode, studentQrPayload;

/// CR80 card: 85.6 × 53.98 mm.
const cr80Width = 85.6 * PdfPageFormat.mm;
const cr80Height = 53.98 * PdfPageFormat.mm;
const cardsPerSheet = 10; // 2 columns × 5 rows on A4 portrait
const _gap = 3 * PdfPageFormat.mm;

class IdCardData {
  final String id, name;
  final String? batch, phone, photoUrl;
  final Uint8List? photo;
  const IdCardData({required this.id, required this.name, this.batch, this.phone, this.photoUrl, this.photo});
  IdCardData withPhoto(Uint8List? bytes) => IdCardData(id: id, name: name, batch: batch, phone: phone, photoUrl: photoUrl, photo: bytes);
}

class CertificateData {
  final String number, name, type, title, issuedOn, verifyUrl;
  final String? description;
  const CertificateData({required this.number, required this.name, required this.type, required this.title, required this.issuedOn, required this.verifyUrl, this.description});
}

/// Top-left origin of card [i] on an A4 sheet (points), centred with a 3 mm gutter.
({double x, double y}) sheetSlot(int i) {
  final col = i % 2;
  final row = (i % cardsPerSheet) ~/ 2;
  final left = (PdfPageFormat.a4.width - (2 * cr80Width + _gap)) / 2;
  final top = (PdfPageFormat.a4.height - (5 * cr80Height + 4 * _gap)) / 2;
  return (x: left + col * (cr80Width + _gap), y: top + row * (cr80Height + _gap));
}

String _initials(String name) {
  final p = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (p.isEmpty) return 'S';
  return (p.first[0] + (p.length > 1 ? p.last[0] : '')).toUpperCase();
}

pw.Widget _card(PdfKit k, IdCardData d, String validity) {
  pw.ImageProvider? photo;
  try {
    photo = d.photo == null ? null : pw.MemoryImage(d.photo!);
  } catch (_) {
    photo = null; // unsupported image format: initials instead
  }
  return pw.Container(
    width: cr80Width,
    height: cr80Height,
    decoration: pw.BoxDecoration(color: Brand.white, borderRadius: pw.BorderRadius.circular(8), border: pw.Border.all(color: Brand.line, width: 0.6)),
    child: pw.ClipRRect(
      horizontalRadius: 8,
      verticalRadius: 8,
      child: pw.Column(
        children: [
          pw.Container(
            color: Brand.black,
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: pw.Row(
              children: [
                if (k.logo != null)
                  pw.Container(
                    width: 18,
                    height: 18,
                    margin: const pw.EdgeInsets.only(right: 5),
                    decoration: pw.BoxDecoration(shape: pw.BoxShape.circle, border: pw.Border.all(color: Brand.gold, width: 0.8)),
                    child: pw.ClipOval(child: pw.Image(k.logo!, fit: pw.BoxFit.cover)),
                  ),
                pw.Expanded(child: k.text('SVR TUITION', 9, color: Brand.white, bold: true, letterSpacing: 1)),
                k.text('STUDENT ID', 7, color: Brand.gold, bold: true, letterSpacing: 0.8),
              ],
            ),
          ),
          pw.Container(height: 1.5, color: Brand.gold),
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(8, 6, 8, 5),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Container(
                    width: 46,
                    height: 56,
                    decoration: pw.BoxDecoration(color: Brand.goldSoft, borderRadius: pw.BorderRadius.circular(4), border: pw.Border.all(color: Brand.gold, width: 0.6)),
                    child: photo != null
                        ? pw.ClipRRect(horizontalRadius: 4, verticalRadius: 4, child: pw.Image(photo, fit: pw.BoxFit.cover))
                        : pw.Center(child: k.text(_initials(d.name), 16, color: Brand.charcoal, bold: true)),
                  ),
                  pw.SizedBox(width: 7),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        k.text(d.name, 9.5, bold: true, maxLines: 2),
                        pw.SizedBox(height: 2),
                        k.text(studentCode(d.id), 7, color: Brand.muted, letterSpacing: 0.4),
                        pw.SizedBox(height: 3),
                        if (d.batch != null) k.text(d.batch!, 7, color: Brand.body, maxLines: 2),
                        if (d.phone != null) ...[pw.SizedBox(height: 2), k.text('Emergency: ${d.phone}', 6.5, color: Brand.body, maxLines: 1)],
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 5),
                  pw.Column(
                    children: [
                      pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: studentQrPayload(d.id), width: 52, height: 52, color: Brand.ink),
                      pw.SizedBox(height: 2),
                      k.text('Student QR', 5, color: Brand.muted),
                    ],
                  ),
                ],
              ),
            ),
          ),
          pw.Container(
            color: Brand.goldSoft,
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: pw.Row(
              children: [
                pw.Expanded(child: k.text(validity, 6.5, color: Brand.charcoal, bold: true)),
                k.text('If found, please return to SVR Tuition', 5.5, color: Brand.muted),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// [sheet]: 10 cards per A4 page (with thin cut guides); otherwise one CR80-sized page per card.
Future<Uint8List> buildIdCardsPdf(List<IdCardData> cards, PdfAssets assets, {required bool sheet, required String validity}) {
  final k = PdfKit(assets);
  final doc = pw.Document(title: 'SVR Tuition ID cards', author: 'SVR Tuition', theme: k.theme);
  if (!sheet) {
    for (final d in cards) {
      doc.addPage(pw.Page(pageFormat: const PdfPageFormat(cr80Width, cr80Height), margin: pw.EdgeInsets.zero, theme: k.theme, build: (_) => _card(k, d, validity)));
    }
  } else {
    for (var start = 0; start < cards.length; start += cardsPerSheet) {
      final page = cards.sublist(start, (start + cardsPerSheet).clamp(0, cards.length));
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        theme: k.theme,
        build: (_) => pw.Stack(
          children: [
            for (var i = 0; i < page.length; i++)
              pw.Positioned(left: sheetSlot(i).x, top: sheetSlot(i).y, child: _card(k, page[i], validity)),
            pw.Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: pw.Center(child: k.text('Cut along the card edges · CR80 (85.6 × 54 mm)', 6.5, color: Brand.muted)),
            ),
          ],
        ),
      ));
    }
  }
  if (cards.isEmpty) doc.addPage(pw.Page(build: (_) => pw.Center(child: k.text('No students selected', 14))));
  return doc.save();
}

/// One A4 landscape certificate per entry, with signature lines, the number and a verification QR.
Future<Uint8List> buildCertificatesPdf(List<CertificateData> certs, PdfAssets assets) {
  final k = PdfKit(assets);
  final doc = pw.Document(title: 'SVR Tuition certificates', author: 'SVR Tuition', theme: k.theme);
  for (final c in certs) {
    final heading = 'CERTIFICATE OF ${switch (c.type) {
      'completion' => 'COMPLETION',
      'achievement' => 'ACHIEVEMENT',
      'topper' => 'EXCELLENCE',
      _ => 'PARTICIPATION',
    }}';
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(18),
      theme: k.theme,
      build: (_) => pw.Container(
        decoration: pw.BoxDecoration(border: pw.Border.all(color: Brand.black, width: 6)),
        padding: const pw.EdgeInsets.all(6),
        child: pw.Container(
          decoration: pw.BoxDecoration(border: pw.Border.all(color: Brand.gold, width: 1.5)),
          padding: const pw.EdgeInsets.fromLTRB(48, 26, 48, 22),
          child: pw.Column(
            children: [
              if (k.logo != null)
                pw.Container(
                  width: 58,
                  height: 58,
                  decoration: pw.BoxDecoration(shape: pw.BoxShape.circle, border: pw.Border.all(color: Brand.gold, width: 1.5)),
                  child: pw.ClipOval(child: pw.Image(k.logo!, fit: pw.BoxFit.cover)),
                ),
              pw.SizedBox(height: 6),
              k.text('SVR TUITION', 16, bold: true, letterSpacing: 3),
              pw.SizedBox(height: 14),
              k.text(heading, 24, color: Brand.gold, bold: true, letterSpacing: 2, align: pw.TextAlign.center),
              pw.SizedBox(height: 4),
              pw.Container(width: 120, height: 1.2, color: Brand.gold),
              pw.SizedBox(height: 18),
              k.text('This is proudly presented to', 11, color: Brand.muted),
              pw.SizedBox(height: 8),
              k.text(c.name, 28, bold: true, align: pw.TextAlign.center, maxLines: 2),
              pw.SizedBox(height: 10),
              k.text(c.title, 14, color: Brand.body, align: pw.TextAlign.center, maxLines: 2),
              if (c.description != null && c.description!.trim().isNotEmpty) ...[
                pw.SizedBox(height: 6),
                pw.ConstrainedBox(constraints: const pw.BoxConstraints(maxWidth: 520), child: k.text(c.description!, 10.5, color: Brand.muted, align: pw.TextAlign.center, maxLines: 3)),
              ],
              pw.Spacer(),
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Expanded(child: _signature(k, 'Class Tutor')),
                  pw.SizedBox(width: 24),
                  pw.Column(
                    children: [
                      pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: c.verifyUrl, width: 64, height: 64, color: Brand.ink),
                      pw.SizedBox(height: 3),
                      k.text('No. ${c.number}', 8, bold: true),
                      k.text('Issued ${c.issuedOn} · scan to verify', 7, color: Brand.muted),
                    ],
                  ),
                  pw.SizedBox(width: 24),
                  pw.Expanded(child: _signature(k, 'Director')),
                ],
              ),
            ],
          ),
        ),
      ),
    ));
  }
  if (certs.isEmpty) doc.addPage(pw.Page(build: (_) => pw.Center(child: k.text('No certificates', 14))));
  return doc.save();
}

pw.Widget _signature(PdfKit k, String label) => pw.Column(
  children: [
    pw.Container(height: 0.8, color: Brand.ink, margin: const pw.EdgeInsets.symmetric(horizontal: 20)),
    pw.SizedBox(height: 4),
    k.text(label, 9, color: Brand.body),
  ],
);

/// Downloads the profile photos (6 at a time, 8 s each). A failed photo just becomes initials.
Future<List<IdCardData>> withPhotos(List<IdCardData> cards) async {
  final out = List<IdCardData>.of(cards);
  var next = 0;
  Future<void> worker() async {
    while (next < out.length) {
      final i = next++;
      final url = out[i].photoUrl;
      if (url == null || !url.startsWith('http')) continue;
      try {
        final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
        if (res.statusCode == 200 && res.bodyBytes.length < 3 * 1024 * 1024) out[i] = out[i].withPhoto(res.bodyBytes);
      } catch (_) {}
    }
  }

  await Future.wait([for (var w = 0; w < 6; w++) worker()]);
  return out;
}

Future<Uint8List> idCardsPdfBytes(List<IdCardData> cards, {required bool sheet, required String validity}) async {
  final assets = await loadPdfAssets();
  final photos = await withPhotos(cards);
  return Isolate.run(() => buildIdCardsPdf(photos, assets, sheet: sheet, validity: validity));
}

Future<Uint8List> certificatesPdfBytes(List<CertificateData> certs) async {
  final assets = await loadPdfAssets();
  return Isolate.run(() => buildCertificatesPdf(certs, assets));
}

String certificateTypeLabel(String type) => certificateTypes[type] ?? 'Certificate';
