/// Monthly attendance register as an A4 landscape PDF: student rows, one narrow column per day, totals on the
/// right, the header row repeated on every page.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'register_data.dart';

/// Builds the PDF on a background isolate (60 students × 31 days is ~2,300 laid-out cells).
Future<Uint8List> buildRegisterPdf(AttendanceRegister register, {required String batchName, String? generatedOn}) =>
    Isolate.run(() => registerPdf(register, batchName: batchName, generatedOn: generatedOn));

// Phone keyboards auto-convert "--" and quotes; built-in Helvetica has no glyphs for them outside Latin-1.
const _typographic = {'—': '-', '–': '-', '‘': "'", '’': "'", '“': '"', '”': '"', '…': '...', '·': '-'};
String _latin1(String s) => _typographic.entries.fold(s, (t, e) => t.replaceAll(e.key, e.value));

const _present = PdfColor.fromInt(0xff15803d);
const _late = PdfColor.fromInt(0xffb45309);
const _absent = PdfColor.fromInt(0xffb91c1c);
const _leave = PdfColor.fromInt(0xff7c3aed);

/// Same as [buildRegisterPdf] on the calling isolate (tests).
// ponytail: built-in Helvetica covers Latin-1 only (a Tamil name prints as boxes); embed a TTF if that happens.
Future<Uint8List> registerPdf(AttendanceRegister r, {required String batchName, String? generatedOn}) {
  const mm = PdfPageFormat.mm;
  final format = PdfPageFormat.a4.landscape.copyWith(marginLeft: 8 * mm, marginRight: 8 * mm, marginTop: 9 * mm, marginBottom: 9 * mm);
  // Name + totals are fixed; the day columns share what is left of the 281 mm body.
  const nameW = 118.0, totalW = 27.0;
  final dayW = (format.availableWidth - nameW - totalW * registerTotalHeaders.length) / r.days;

  pw.Widget text(String s, {PdfColor? color, bool bold = false, double size = 7, pw.TextAlign align = pw.TextAlign.center}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 1.5, vertical: 2),
    child: pw.Text(
      s,
      maxLines: 1,
      textAlign: align,
      style: pw.TextStyle(fontSize: size, color: color, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal),
    ),
  );

  PdfColor? tone(String label) => switch (label) {
    'P' => _present,
    'L' => _late,
    'A' => _absent,
    'LV' => _leave,
    _ => null,
  };

  pw.TableRow dayTotals(String label, PdfColor color, int Function(RegisterTotals t) pick) => pw.TableRow(
    decoration: const pw.BoxDecoration(color: PdfColors.grey100),
    children: [
      text(label, bold: true, align: pw.TextAlign.left),
      for (var d = 1; d <= r.days; d++) text(r.classHeld(d) ? '${pick(r.dayTotals[d - 1])}' : '', color: color, size: 6.5),
      for (final _ in registerTotalHeaders) text(''),
    ],
  );

  final pct = r.percent;
  final doc = pw.Document(title: 'Attendance register - ${_latin1(batchName)} - ${r.monthLabel}', author: 'SVR Tuition');
  doc.addPage(
    pw.MultiPage(
      pageFormat: format,
      header: (ctx) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'SVR Tuition - Attendance register',
                    style: pw.TextStyle(fontSize: 9, color: PdfColors.green800, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.Text('${_latin1(batchName)} - ${r.monthLabel}', maxLines: 1, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ),
            pw.Text(
              '${r.students.length} students - ${r.classDays} class days${pct == null ? '' : ' - $pct% attendance'} - page ${ctx.pageNumber}/${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ],
        ),
      ),
      footer: (_) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 4),
        child: pw.Text(
          'P present - L late - A absent - LV approved leave - blank: no class or not marked${generatedOn == null ? '' : ' - generated $generatedOn'}',
          style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
        ),
      ),
      build: (_) => [
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
          defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
          columnWidths: {
            0: const pw.FixedColumnWidth(nameW),
            for (var d = 1; d <= r.days; d++) d: pw.FixedColumnWidth(dayW),
            for (var t = 0; t < registerTotalHeaders.length; t++) r.days + 1 + t: const pw.FixedColumnWidth(totalW),
          },
          children: [
            pw.TableRow(
              repeat: true,
              decoration: const pw.BoxDecoration(color: PdfColors.grey200),
              children: [
                text('Student', bold: true, align: pw.TextAlign.left),
                for (var d = 1; d <= r.days; d++)
                  pw.Column(
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      pw.Text(r.weekdayLetter(d), style: pw.TextStyle(fontSize: 5.5, color: r.isSunday(d) ? _absent : PdfColors.grey700)),
                      pw.Text('$d', style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                for (final h in const ['P', 'L', 'A', 'LV', '%', 'Late min']) text(h, bold: true, size: 6.5),
              ],
            ),
            for (var i = 0; i < r.students.length; i++)
              pw.TableRow(
                children: [
                  text(_latin1(r.students[i].name), align: pw.TextAlign.left),
                  for (var d = 1; d <= r.days; d++)
                    () {
                      final label = r.cellLabel(i, d);
                      return text(label, color: tone(label), bold: true, size: 6.5);
                    }(),
                  text('${r.studentTotals[i].present}', color: _present),
                  text('${r.studentTotals[i].late}', color: _late),
                  text('${r.studentTotals[i].absent}', color: _absent),
                  text('${r.studentTotals[i].leave}', color: _leave),
                  text(r.studentTotals[i].percent == null ? '-' : '${r.studentTotals[i].percent}', bold: true),
                  text('${r.studentTotals[i].lateMinutes}'),
                ],
              ),
            dayTotals('Present (day)', _present, (t) => t.present),
            dayTotals('Late (day)', _late, (t) => t.late),
            dayTotals('Absent (day)', _absent, (t) => t.absent + t.leave),
          ],
        ),
      ],
    ),
  );
  return doc.save();
}
