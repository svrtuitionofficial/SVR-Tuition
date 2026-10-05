/// Branded question paper and answer key PDFs for the AI paper generator (black + gold kit from pdf_brand.dart).
/// Pure layout: runs inside `Isolate.run`.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;

import '../../lib/date_utils.dart';
import '../../lib/pdf_brand.dart';
import 'ai_logic.dart';

class PaperMeta {
  final String subject, classLevel, board, batchName;
  final int minutes;
  const PaperMeta({required this.subject, required this.classLevel, required this.board, required this.minutes, this.batchName = ''});
}

const _optionLetters = ['a', 'b', 'c', 'd', 'e', 'f'];

Future<Uint8List> buildPaperPdf(Paper paper, PaperMeta meta, PdfAssets assets, {required bool answerKey}) {
  final k = PdfKit(assets);
  final doc = pw.Document(title: k.t('${paper.title}${answerKey ? ' - Answer key' : ''}'), author: 'SVR Tuition', creator: 'SVR Tuition');
  final tagline = [meta.classLevel, meta.subject, meta.board, if (meta.batchName.isNotEmpty) meta.batchName].where((s) => s.trim().isNotEmpty).join(' · ');
  final right = ['Time: ${meta.minutes} min', 'Date: ${formatDisplayDateIST(DateTime.now())}'];

  pw.Widget marks(double m) => k.text('[${fmtMarks(m)}]', 9.5, color: Brand.muted, bold: true);

  final body = <pw.Widget>[pw.SizedBox(height: 14)];
  if (!answerKey && paper.instructions.isNotEmpty) {
    body.add(k.body(k.card(
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          k.text('GENERAL INSTRUCTIONS', 7.5, color: Brand.muted, bold: true, letterSpacing: 0.8),
          pw.SizedBox(height: 4),
          for (var i = 0; i < paper.instructions.length; i++) pw.Padding(padding: const pw.EdgeInsets.only(top: 2), child: k.text('${i + 1}. ${paper.instructions[i]}', 9, color: Brand.body)),
        ],
      ),
      fill: Brand.goldSoft,
      border: Brand.goldLight,
    )));
  }

  var n = 0;
  for (var si = 0; si < paper.sections.length; si++) {
    final s = paper.sections[si];
    final secMarks = s.questions.fold<double>(0, (a, q) => a + q.marks);
    body.add(k.body(k.heading('${sectionLetter(si)}. ${s.title}  (${fmtMarks(secMarks)} marks)')));
    for (final q in s.questions) {
      n++;
      final no = n;
      final lines = <pw.Widget>[
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(width: 24, child: k.text('$no.', 10.5, bold: true)),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  k.text(q.q, 10.5),
                  if (q.qTa != null && !answerKey) ...[pw.SizedBox(height: 2), k.text(q.qTa!, 9.5, color: Brand.body)],
                ],
              ),
            ),
            pw.SizedBox(width: 8),
            marks(q.marks),
          ],
        ),
      ];
      if (!answerKey && q.options.isNotEmpty) {
        lines.add(pw.Padding(
          padding: const pw.EdgeInsets.only(left: 24, top: 4),
          child: pw.Wrap(
            spacing: 16,
            runSpacing: 3,
            children: [for (var i = 0; i < q.options.length && i < _optionLetters.length; i++) pw.SizedBox(width: 225, child: k.text('(${_optionLetters[i]}) ${q.options[i]}', 10, color: Brand.body))],
          ),
        ));
      }
      if (answerKey) {
        final ans = q.options.isNotEmpty && q.answerIndex != null && q.answerIndex! < q.options.length ? '(${_optionLetters[q.answerIndex!]}) ${q.options[q.answerIndex!]}' : q.answer;
        lines.add(pw.Padding(
          padding: const pw.EdgeInsets.only(left: 24, top: 4),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              k.text('Answer: $ans', 10, color: Brand.good, bold: true),
              if (q.options.isNotEmpty && q.answer.trim().isNotEmpty && q.answer.trim() != q.options[q.answerIndex ?? 0].trim()) k.text(q.answer, 9.5, color: Brand.body),
              for (final step in q.scheme) pw.Padding(padding: const pw.EdgeInsets.only(top: 2), child: k.text('• $step', 9, color: Brand.body)),
            ],
          ),
        ));
      }
      body.add(k.body(pw.Padding(padding: const pw.EdgeInsets.only(bottom: 9), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: lines))));
    }
  }

  int? firstPage;
  doc.addPage(pw.MultiPage(
    pageTheme: k.pageTheme(),
    header: (ctx) {
      firstPage ??= ctx.pageNumber;
      return ctx.pageNumber == firstPage
          ? k.headerBand(subtitle: answerKey ? 'Answer Key & Marking Scheme' : 'Question Paper', tagline: tagline, rightTitle: 'MAX MARKS ${fmtMarks(paper.total)}', rightLines: right)
          : k.slimBand('${paper.title}${answerKey ? ' · Answer key' : ''}');
    },
    footer: (ctx) => k.footer(ctx, answerKey ? 'Answer key · for teachers only' : paper.title),
    build: (ctx) => [
      k.body(pw.Padding(padding: const pw.EdgeInsets.only(top: 12), child: k.text(paper.title, 14, bold: true))),
      ...body,
    ],
  ));
  return doc.save();
}

/// Assets here, layout + encoding on a background isolate.
Future<Uint8List> paperPdfBytes(Paper paper, PaperMeta meta, {required bool answerKey}) async {
  final assets = await loadPdfAssets();
  return Isolate.run(() => buildPaperPdf(paper, meta, assets, answerKey: answerKey));
}
