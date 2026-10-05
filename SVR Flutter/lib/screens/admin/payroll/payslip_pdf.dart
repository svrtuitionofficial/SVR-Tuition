/// Branded tutor payslip (black + gold, lib/lib/pdf_brand.dart). Built on a background isolate; pure layout in
/// [buildPayslipPdf] so it is testable without a device.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show BuildContext;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../components/pdf/pdf_viewer_screen.dart' show openPdfViewer;
import '../../../lib/date_utils.dart' show formatDisplayDate, monthNames;
import '../../../lib/pdf_brand.dart';
import '../../../lib/receipt.dart' show amountInWords;
import 'payroll_data.dart';
import 'payroll_engine.dart';

class PayslipData {
  final String tutorName;
  final int month, year;
  final String runStatus;
  final PayrollLineRow line;
  const PayslipData({required this.tutorName, required this.month, required this.year, required this.runStatus, required this.line});

  String get period => '${monthNames[month - 1]} $year';
  String get fileName => 'payslip-${tutorName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')}-$year-${month.toString().padLeft(2, '0')}.pdf';
}

Future<Uint8List> payslipPdfBytes(PayslipData d) async {
  final assets = await loadPdfAssets();
  return Isolate.run(() => buildPayslipPdf(d, assets));
}

Future<void> openPayslip(BuildContext context, PayslipData d) => openPdfViewer(
      context,
      title: 'Payslip',
      subtitle: '${d.tutorName} · ${d.period}',
      fileName: d.fileName,
      load: () => payslipPdfBytes(d),
      shareText: 'Payslip for ${d.tutorName}, ${d.period}',
    );

String _rateLabel(PdfKit k, PayItem i) => switch (i.type) {
      PayRuleType.perClass => '${k.money(i.rate)} / class',
      PayRuleType.perHour => '${k.money(i.rate)} / hour',
      PayRuleType.perStudent => '${k.money(i.rate)} / student',
      PayRuleType.fixedMonthly => 'Fixed',
    };

Future<Uint8List> buildPayslipPdf(PayslipData d, PdfAssets assets) {
  final k = PdfKit(assets);
  final l = d.line;
  final paid = l.paid;
  final statusLabel = paid ? 'PAID' : (d.runStatus == 'draft' ? 'DRAFT' : 'APPROVED');
  final statusColor = paid ? Brand.good : (d.runStatus == 'draft' ? Brand.warn : Brand.info);
  final doc = pw.Document(title: k.t('Payslip ${d.tutorName} ${d.period}'), author: 'SVR Tuition', creator: 'SVR Tuition');

  pw.Widget cell(String s, {bool head = false, bool bold = false, pw.TextAlign align = pw.TextAlign.left, PdfColor? color}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: k.text(s, head ? 8 : 9.5, color: color ?? (head ? Brand.gold : Brand.ink), bold: head || bold, letterSpacing: head ? 0.6 : null, align: align),
      );

  pw.Widget table(List<String> heads, List<List<String>> rows, Map<int, pw.TableColumnWidth> widths, {List<String>? total, Set<int> right = const {}}) => pw.Container(
        decoration: pw.BoxDecoration(borderRadius: pw.BorderRadius.circular(8), border: pw.Border.all(color: Brand.line, width: 0.8)),
        child: pw.ClipRRect(
          horizontalRadius: 8,
          verticalRadius: 8,
          child: pw.Table(
            columnWidths: widths,
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: Brand.black),
                children: [for (var c = 0; c < heads.length; c++) cell(heads[c], head: true, align: right.contains(c) ? pw.TextAlign.right : pw.TextAlign.left)],
              ),
              for (var r = 0; r < rows.length; r++)
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: r.isOdd ? Brand.soft : Brand.white),
                  children: [for (var c = 0; c < rows[r].length; c++) cell(rows[r][c], align: right.contains(c) ? pw.TextAlign.right : pw.TextAlign.left)],
                ),
              if (total != null)
                pw.TableRow(
                  decoration: const pw.BoxDecoration(color: Brand.goldSoft, border: pw.Border(top: pw.BorderSide(color: Brand.gold, width: 1))),
                  children: [for (var c = 0; c < total.length; c++) cell(total[c], bold: true, align: right.contains(c) ? pw.TextAlign.right : pw.TextAlign.left)],
                ),
            ],
          ),
        ),
      );

  pw.Widget pair(pw.Widget a, pw.Widget b) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 8),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [pw.Expanded(child: a), pw.SizedBox(width: 8), pw.Expanded(child: b)]),
      );

  int? firstPage;
  doc.addPage(
    pw.MultiPage(
      pageTheme: k.pageTheme(),
      header: (ctx) {
        firstPage ??= ctx.pageNumber;
        return ctx.pageNumber == firstPage
            ? k.headerBand(subtitle: 'Tutor Payslip', tagline: 'Tuition & Academic Mentorship', rightTitle: 'PAYSLIP', rightLines: [d.period, 'Issued ${formatDisplayDate(DateTime.now())}'])
            : k.slimBand('Payslip · ${d.tutorName} · ${d.period}');
      },
      footer: (ctx) => k.footer(ctx, 'SVR Tuition · Payslip ${d.period} · for the tutor\'s records'),
      build: (ctx) => [
        pw.SizedBox(height: 18),
        k.body(
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  k.text('PAID TO', 7.5, color: Brand.muted, bold: true, letterSpacing: 0.8),
                  pw.SizedBox(height: 3),
                  k.text(d.tutorName, 16, bold: true, maxLines: 2),
                ]),
              ),
              k.pill(statusLabel, statusColor),
            ],
          ),
        ),
        pw.SizedBox(height: 12),
        k.body(
          k.card(
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              k.text('NET PAY', 7.5, color: Brand.muted, bold: true, letterSpacing: 0.8),
              pw.SizedBox(height: 4),
              k.text(k.money(l.net, decimals: true), 26, bold: true, color: l.net < 0 ? Brand.bad : Brand.ink),
              if (l.net > 0) ...[pw.SizedBox(height: 4), k.text(amountInWords(l.net), 9, color: Brand.body)],
            ]),
            fill: Brand.goldSoft,
            border: Brand.goldLight,
            padding: const pw.EdgeInsets.all(14),
          ),
        ),
        k.body(k.heading('Summary')),
        k.body(pw.Column(children: [
          pair(k.tile('Classes taken', '${l.classes}'), k.tile('Teaching hours', hoursLabel(l.minutes))),
          pair(k.tile('Gross pay', k.money(l.base, decimals: true)), k.tile('Adjustments', '${l.adjustmentsTotal >= 0 ? '+' : '−'}${k.money(l.adjustmentsTotal.abs(), decimals: true)}')),
        ])),
        k.body(k.heading('Earnings')),
        k.body(
          l.items.isEmpty
              ? k.text('No earnings this month.', 9.5, color: Brand.muted)
              : table(
                  ['BATCH', 'BASIS', 'RATE', 'QTY', 'AMOUNT'],
                  [for (final i in l.items) [i.batchName, payRuleLabels[i.type]!, _rateLabel(k, i), i.qtyLabel, k.money(i.amount, decimals: true)]],
                  const {0: pw.FlexColumnWidth(2.4), 1: pw.FlexColumnWidth(1.8), 2: pw.FlexColumnWidth(1.8), 3: pw.FlexColumnWidth(1.4), 4: pw.FlexColumnWidth(1.6)},
                  total: ['Gross pay', '', '', '', k.money(l.base, decimals: true)],
                  right: const {4},
                ),
        ),
        if (l.adjustments.isNotEmpty) ...[
          k.body(k.heading('Adjustments')),
          k.body(table(
            ['TYPE', 'REASON', 'AMOUNT'],
            [
              for (final a in l.adjustments) [adjustmentLabels[a.kind]!, a.reason.isEmpty ? '-' : a.reason, '${a.signed >= 0 ? '+' : '−'}${k.money(a.amount, decimals: true)}'],
            ],
            const {0: pw.FlexColumnWidth(1.6), 1: pw.FlexColumnWidth(4), 2: pw.FlexColumnWidth(1.6)},
            total: ['Net pay', '', k.money(l.net, decimals: true)],
            right: const {2},
          )),
        ],
        k.body(k.heading('Payment')),
        k.body(pair(
          k.tile('Paid on', paid && l.paidOn != null ? formatDisplayDate(l.paidOn) : 'Not paid yet'),
          k.tile('Method', paid ? (paymentMethods[l.method] ?? (l.method ?? '-')) : '-', sub: (l.reference ?? '').isNotEmpty ? 'Ref ${l.reference}' : null),
        )),
      ],
    ),
  );
  return doc.save();
}
