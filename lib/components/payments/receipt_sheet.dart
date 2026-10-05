/// Port of RN `components/payments/ReceiptSheet.tsx` (the widget half; pure helpers live in `lib/receipt.dart`).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/date_utils.dart';
import '../../lib/payment_status.dart';
import '../pdf/pdf_viewer_screen.dart';
import '../../lib/receipt.dart';
import '../../lib/share.dart';
import '../../lib/images.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

export '../../lib/receipt.dart' show ReceiptData;

const _mono = TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Menlo', 'Courier']);

Future<void> showReceiptSheet(BuildContext context, ReceiptData receipt) => showAppSheet<void>(
  context,
  title: 'Tuition Fee Receipt',
  subtitle: 'ID: ${receipt.receiptNumber}',
  footer: _ReceiptFooter(receipt: receipt),
  builder: (_) => ReceiptSheet(receipt: receipt),
);

class _ReceiptFooter extends ConsumerWidget {
  final ReceiptData receipt;
  const _ReceiptFooter({required this.receipt});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Row(
      spacing: Spacing.sm,
      children: [
        Expanded(
          child: AppButton(title: 'Close', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop()),
        ),
        Expanded(
          flex: 2,
          child: AppButton(
            title: 'Share text',
            variant: ButtonVariant.outline,
            onPressed: () => shareText(buildReceiptText(receipt), 'Receipt ${receipt.receiptNumber}'),
            icon: Icon(LucideIcons.messageSquareText, size: 15, color: c.foreground),
          ),
        ),
        Expanded(
          flex: 3,
          child: AppButton(
            title: 'Receipt PDF',
            onPressed: () => openReceiptPdf(context, receipt),
            icon: const Icon(LucideIcons.fileText, size: 15, color: Palette.white),
          ),
        ),
      ],
    );
  }
}

/// Opens the branded receipt PDF in the in-app viewer (Share → WhatsApp / Gmail, Print, Save).
Future<void> openReceiptPdf(BuildContext context, ReceiptData receipt) => openPdfViewer(
  context,
  title: 'Fee receipt',
  subtitle: '${receipt.studentName} · ${getBillingPeriod(receipt.month, receipt.year)}',
  fileName: 'SVR-Receipt-${receipt.receiptNumber}',
  load: () => receiptPdfBytes(receipt).timeout(const Duration(seconds: 45)),
  shareText: 'SVR Tuition fee receipt ${receipt.receiptNumber} for ${receipt.studentName} (${getBillingPeriod(receipt.month, receipt.year)}).',
);

class ReceiptSheet extends ConsumerWidget {
  final ReceiptData receipt;
  const ReceiptSheet({super.key, required this.receipt});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);

    final isPaid = const ['paid', 'completed', 'success', 'confirmed'].contains(receipt.paymentStatus.toLowerCase());
    final statusLabel = formatPaymentStatusLabel(receipt.paymentStatus).toUpperCase();
    final isOnline = receipt.paymentMethod != null && receipt.paymentMethod!.isNotEmpty && receipt.paymentMethod!.toLowerCase() != 'cash';
    final amountRupees = formatIndianNumber((receipt.amountPaise / 100).round());
    final billingPeriod = getBillingPeriod(receipt.month, receipt.year);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    Future<void> copyTxn(String val) async {
      await Clipboard.setData(ClipboardData(text: val));
      toast.success('Transaction ID copied');
    }

    Future<void> copyReceiptNo(String val) async {
      await Clipboard.setData(ClipboardData(text: val));
      toast.success('Receipt voucher copied');
    }

    final accent = isPaid ? Palette.emerald : Palette.amber;
    final captionColor = accent[700]!;

    Widget metaTile(List<Widget> children) => Container(
      padding: const EdgeInsets.all(Spacing.sm),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: c.cardBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: children),
    );

    Widget metaLabel(String s) => AppText(
      s.toUpperCase(),
      variant: TextVariant.caption,
      tone: TextTone.muted,
      fontSize: 10,
      fontWeight: FontWeight.w700,
      style: const TextStyle(letterSpacing: 0.6),
    );

    final tiles = [
      metaTile([
        metaLabel('Student Name'),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: AppText(receipt.studentName, variant: TextVariant.label, fontWeight: FontWeight.w800),
        ),
        if (receipt.studentEmail != null && receipt.studentEmail!.isNotEmpty)
          AppText(receipt.studentEmail!, variant: TextVariant.caption, tone: TextTone.muted, fontSize: 11),
      ]),
      metaTile([
        metaLabel('Payment Date & Time'),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: AppText(formatReceiptDate(receipt.paidAt ?? receipt.createdAt), variant: TextVariant.label, fontWeight: FontWeight.w800),
        ),
        const AppText('Timestamp', variant: TextVariant.caption, tone: TextTone.muted, fontSize: 11),
      ]),
      metaTile([
        metaLabel('Payment Method'),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: AppText(paymentMethodLabel(receipt.paymentMethod), variant: TextVariant.label, fontWeight: FontWeight.w800),
        ),
        if (isOnline) const AppText('Direct UPI / NetBanking', variant: TextVariant.caption, tone: TextTone.muted, fontSize: 11),
      ]),
      metaTile([
        metaLabel('Transaction / UTR'),
        if (isOnline && receipt.transactionId != null && receipt.transactionId!.isNotEmpty) ...[
          Tap(
            onTap: () => copyTxn(receipt.transactionId!),
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                spacing: 4,
                children: [
                  Expanded(
                    child: AppText(receipt.transactionId!, variant: TextVariant.caption, fontWeight: FontWeight.w700, fontSize: 12, style: _mono, maxLines: 1),
                  ),
                  Icon(LucideIcons.copy, size: 13, color: c.primary),
                ],
              ),
            ),
          ),
          const AppText('Tap to copy UTR', variant: TextVariant.caption, tone: TextTone.muted, fontSize: 11),
        ] else
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: AppText('Cash / Offline Receipt', variant: TextVariant.label, fontWeight: FontWeight.w700),
          ),
      ]),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // Institutional Header Banner with SVR Logo
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: isDark ? const Color(0xff0f172a) : const Color(0xff1e293b), borderRadius: BorderRadius.circular(Radii.xl)),
          child: Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 48,
                height: 48,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: Palette.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xff38bdf8), width: 2),
                ),
                child: Image.asset('assets/svr-logo.jpeg', fit: BoxFit.cover, cacheWidth: cacheWidthFor(context, 48)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      spacing: 6,
                      children: [
                        const Flexible(
                          child: AppText(
                            'SVR TUITION',
                            variant: TextVariant.heading,
                            color: Palette.white,
                            fontWeight: FontWeight.w900,
                            style: TextStyle(letterSpacing: 0.8),
                            maxLines: 1,
                          ),
                        ),
                        AppBadge(
                          label: statusLabel,
                          tone: isPaid ? BadgeTone.success : BadgeTone.warning,
                          icon: Icon(isPaid ? LucideIcons.shieldCheck : LucideIcons.clock, size: 11, color: isPaid ? Palette.emerald[300] : Palette.amber[300]),
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: AppText('Tuition & Academic Mentorship', variant: TextVariant.caption, color: Color(0xff94a3b8), fontSize: 11),
                    ),
                    Tap(
                      onTap: () => copyReceiptNo(receipt.receiptNumber),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            AppText(
                              'ID: ${receipt.receiptNumber}',
                              variant: TextVariant.caption,
                              color: const Color(0xff38bdf8),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              style: _mono,
                            ),
                            const Icon(LucideIcons.copy, size: 11, color: Color(0xff38bdf8)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Minimal Highlighted Clearance & Amount Header
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: isPaid
                ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.1) : const Color(0xfff0fdf4))
                : (isDark ? const Color.fromRGBO(245, 158, 11, 0.1) : const Color(0xfffffbeb)),
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(
              color: isPaid
                  ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.25) : Palette.emerald[200]!)
                  : (isDark ? const Color.fromRGBO(245, 158, 11, 0.25) : Palette.amber[200]!),
            ),
          ),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(
                      'FEE PERIOD',
                      variant: TextVariant.caption,
                      color: captionColor,
                      fontWeight: FontWeight.w700,
                      style: const TextStyle(letterSpacing: 0.8),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: AppText(
                        billingPeriod,
                        variant: TextVariant.heading,
                        color: isDark ? accent[300] : accent[800],
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  AppText(
                    'AMOUNT PAID',
                    variant: TextVariant.caption,
                    color: captionColor,
                    fontWeight: FontWeight.w700,
                    style: const TextStyle(letterSpacing: 0.8),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: AppText(
                      '₹$amountRupees',
                      variant: TextVariant.display,
                      color: isDark ? accent[300] : accent[700],
                      fontWeight: FontWeight.w900,
                      fontSize: 24,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Structured 4-Point Metadata Grid (flexBasis 48%)
        LayoutBuilder(
          builder: (context, box) {
            final w = (box.maxWidth - Spacing.sm) / 2;
            return Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [for (final t in tiles) SizedBox(width: w, child: t)],
            );
          },
        ),

        // Itemized Statement Table
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: c.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: isDark ? c.muted : const Color(0xfff8fafc),
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.xs),
                child: const Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: AppText('FEE PARTICULARS', variant: TextVariant.caption, fontWeight: FontWeight.w700, style: TextStyle(letterSpacing: 0.5)),
                    ),
                    Expanded(
                      child: AppText(
                        'MONTH',
                        variant: TextVariant.caption,
                        fontWeight: FontWeight.w700,
                        textAlign: TextAlign.center,
                        style: TextStyle(letterSpacing: 0.5),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: AppText(
                        'AMOUNT',
                        variant: TextVariant.caption,
                        fontWeight: FontWeight.w700,
                        textAlign: TextAlign.right,
                        style: TextStyle(letterSpacing: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
                child: Row(
                  children: [
                    const Expanded(
                      flex: 3,
                      child: AppText('Tuition & Academic Mentoring', variant: TextVariant.small, fontWeight: FontWeight.w700),
                    ),
                    Expanded(
                      child: AppText(
                        receipt.month != null && receipt.month! >= 1 && receipt.month! <= 12 ? monthNames[receipt.month! - 1].substring(0, 3) : 'Term',
                        variant: TextVariant.small,
                        fontWeight: FontWeight.w700,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: AppText('₹$amountRupees', variant: TextVariant.small, fontWeight: FontWeight.w800, textAlign: TextAlign.right),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
                decoration: BoxDecoration(
                  color: isDark ? const Color.fromRGBO(0, 0, 0, 0.15) : const Color(0xfff8fafc),
                  border: Border(
                    top: BorderSide(width: hairline, color: c.cardBorder),
                  ),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      flex: 3,
                      child: AppText('Amount Paid', variant: TextVariant.small, fontWeight: FontWeight.w800),
                    ),
                    Expanded(
                      flex: 3,
                      child: AppText(
                        '₹$amountRupees',
                        variant: TextVariant.heading,
                        fontWeight: FontWeight.w900,
                        color: Palette.emerald[600],
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
