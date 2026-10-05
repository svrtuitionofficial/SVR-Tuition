import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../lib/date_utils.dart' show formatDisplayDateIST, formatRupees;
import '../../../lib/images.dart';
import '../../../lib/payment_status.dart';
import '../../../lib/upload.dart' show resolveStoredFileUrl;
import '../../../models/payment.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

typedef VerifyFn = Future<bool> Function(Payment p, String newStatus);

/// "Verify payment" sheet: everything the admin needs to match a family's payment with the bank statement
/// (UTR, method, amount paid vs the student's monthly fee, dates) plus the screenshot when one was uploaded.
/// Verify / Reject go through [verify] (the screen asks for a reject reason and notifies the family).
/// [expectedPaise] = the student's monthly fee, to flag a short / extra payment.
Future<void> showProofPreviewSheet(
  BuildContext context, {
  required Payment payment,
  required String studentName,
  int? expectedPaise,
  required VerifyFn verify,
  /// Older callers pass the proof path / amount separately; [payment] already carries both.
  String? url,
  int? amount,
}) => showAppSheet<void>(
  context,
  title: 'Verify payment',
  subtitle: '$studentName · ${feePeriodLabel(payment.month, payment.year)}',
  scroll: false,
  builder: (_) => _ProofSheet(payment: payment, url: url ?? payment.proofUrl ?? '', expectedPaise: expectedPaise, verify: verify),
);

/// Quick reasons a fee proof gets rejected at an Indian tuition desk.
const rejectReasons = [
  'UTR not found in our bank / UPI statement',
  'Amount does not match the fee',
  'Screenshot is unclear or cropped',
  'Duplicate submission for this month',
  'Paid to the wrong UPI ID',
];

/// Asks why a payment is rejected (quick chips + free text). Null = cancelled.
Future<String?> showRejectReasonSheet(BuildContext context, {required String studentName, required String period}) => showAppSheet<String>(
  context,
  title: 'Reject payment',
  subtitle: '$studentName · $period · the family is told why',
  scroll: false,
  builder: (_) => const _RejectReason(),
);

class _RejectReason extends HookConsumerWidget {
  const _RejectReason();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ctl = useTextEditingController();
    final text = useValueListenable(ctl);
    final error = useState<String?>(null);
    void submit() {
      final v = ctl.text.trim();
      if (v.length < 3) {
        error.value = 'Tell the family why (pick a reason or type one)';
        return;
      }
      Navigator.of(context).pop(v.length > 300 ? v.substring(0, 300) : v);
    }

    return SheetForm(
      footer: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop()),
          ),
          Expanded(
            flex: 2,
            child: AppButton(
              title: 'Reject & notify',
              variant: ButtonVariant.destructive,
              onPressed: submit,
              icon: const Icon(LucideIcons.circleX, size: 16, color: Palette.white),
            ),
          ),
        ],
      ),
      children: [
        Wrap(
          spacing: Spacing.xs,
          runSpacing: Spacing.xs,
          children: [
            for (final r in rejectReasons)
              PresetChip(
                label: r,
                selected: text.text.trim() == r,
                onTap: () {
                  ctl.text = r;
                  error.value = null;
                },
                surface: c.surface,
                border: c.border,
                foreground: c.foreground,
              ),
          ],
        ),
        AppInput(
          label: 'Reason *',
          placeholder: 'e.g. UTR 4123… not received yet',
          controller: ctl,
          multiline: true,
          maxLength: 300,
          error: error.value,
          onChanged: (_) => error.value = null,
        ),
      ],
    );
  }
}

class _ProofSheet extends HookConsumerWidget {
  final Payment payment;
  final String url;
  final int? expectedPaise;
  final VerifyFn verify;
  const _ProofSheet({required this.payment, required this.url, required this.expectedPaise, required this.verify});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final p = payment;
    final running = useState<String?>(null);
    // Proofs live in the private payment-proofs bucket (or behind /api/files tokens): mint a viewable URL on open.
    final src = useState<({String? uri, String? error})?>(null);
    final attempt = useState(0);
    useEffect(() {
      src.value = null;
      if (url.isEmpty) return null;
      var active = true;
      resolveStoredFileUrl(url)
          .then((uri) {
            if (active) src.value = (uri: uri, error: null);
          })
          .catchError((Object e) {
            if (active) src.value = (uri: null, error: errorMessage(e, 'Could not load screenshot'));
          });
      return () => active = false;
    }, [url, attempt.value]);

    Future<void> run(String status) async {
      if (running.value != null) return;
      running.value = status;
      final ok = await verify(p, status);
      if (!context.mounted) return;
      running.value = null;
      if (ok) Navigator.of(context).pop();
    }

    final status = normalizePaymentStatus(rawStatus(p));
    final diff = expectedPaise != null && expectedPaise! > 0 ? p.amount - expectedPaise! : 0;
    final hasUtr = nz(p.transactionId);

    Widget line(String label, Widget value) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Row(
        spacing: Spacing.md,
        children: [
          SizedBox(
            width: 104,
            child: AppText(label, variant: TextVariant.small, tone: TextTone.muted),
          ),
          Expanded(
            child: Align(alignment: Alignment.centerRight, child: value),
          ),
        ],
      ),
    );

    final busy = running.value != null;
    return SheetForm(
      busy: busy,
      footer: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: AppButton(title: 'Close', variant: ButtonVariant.outline, onPressed: busy ? null : () => Navigator.of(context).pop()),
          ),
          if (status != 'paid') ...[
            Expanded(
              child: AppButton(
                title: 'Reject',
                variant: ButtonVariant.destructive,
                onPressed: busy ? null : () => run('failed'),
                loading: running.value == 'failed',
              ),
            ),
            Expanded(
              flex: 2,
              child: AppButton(
                title: running.value == 'paid' ? 'Verifying...' : 'Verify & mark paid',
                onPressed: busy ? null : () => run('paid'),
                loading: running.value == 'paid',
                icon: const Icon(LucideIcons.badgeCheck, size: 16, color: Palette.white),
                color: Palette.green[600],
              ),
            ),
          ],
        ],
      ),
      children: [
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: c.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppText(
                          'AMOUNT PAID',
                          variant: TextVariant.caption,
                          tone: TextTone.muted,
                          fontWeight: FontWeight.w700,
                          style: TextStyle(letterSpacing: 0.6),
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: AppText(
                            formatRupees(p.amount, decimals: p.amount % 100 != 0),
                            variant: TextVariant.display,
                            fontWeight: FontWeight.w900,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppBadge(label: formatPaymentStatusLabel(rawStatus(p)), tone: statusTone[status] ?? BadgeTone.neutral),
                ],
              ),
              if (diff != 0)
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.xs),
                  child: AppBadge(
                    label: diff < 0
                        ? '${formatRupees(-diff)} short of the ${formatRupees(expectedPaise)} fee'
                        : '${formatRupees(diff)} more than the ${formatRupees(expectedPaise)} fee',
                    tone: diff < 0 ? BadgeTone.warning : BadgeTone.primary,
                    icon: Icon(LucideIcons.triangleAlert, size: 12, color: Palette.amber[700]),
                  ),
                ),
              const SizedBox(height: Spacing.sm),
              line('Fee month', AppText(feePeriodLabel(p.month, p.year), variant: TextVariant.label, fontWeight: FontWeight.w700, textAlign: TextAlign.right)),
              if (expectedPaise != null && expectedPaise! > 0)
                line('Monthly fee', AppText(formatRupees(expectedPaise), variant: TextVariant.label, textAlign: TextAlign.right)),
              line('Method', AppText(paymentMethodLabel(p.paymentMethod), variant: TextVariant.label, fontWeight: FontWeight.w700, textAlign: TextAlign.right)),
              line(
                'UTR / Txn ID',
                hasUtr
                    ? Tap(
                        onTap: () async {
                          await Clipboard.setData(ClipboardData(text: p.transactionId!));
                          toast.success('UTR copied', 'Search it in your bank or UPI app');
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            Flexible(
                              child: AppText(
                                p.transactionId!,
                                variant: TextVariant.label,
                                fontWeight: FontWeight.w800,
                                maxLines: 2,
                                textAlign: TextAlign.right,
                                style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
                              ),
                            ),
                            Icon(LucideIcons.copy, size: 14, color: c.primary),
                          ],
                        ),
                      )
                    : const AppText('Not given', variant: TextVariant.label, tone: TextTone.muted, textAlign: TextAlign.right),
              ),
              if (nz(p.paidAt)) line('Paid on', AppText(formatDisplayDateIST(p.paidAt), variant: TextVariant.label, textAlign: TextAlign.right)),
              if (nz(p.createdAt))
                line('Submitted', AppText(formatDisplayDateIST(p.createdAt, 'd MMM y, h:mm a'), variant: TextVariant.label, textAlign: TextAlign.right)),
              if (nz(p.referenceId))
                line('Reference', AppText(p.referenceId!, variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.right, maxLines: 2)),
              if (nz(p.description)) line('Note', AppText(decodeHtml(p.description), variant: TextVariant.small, textAlign: TextAlign.right, maxLines: 3)),
            ],
          ),
        ),
        if (url.isEmpty)
          SummaryBox(
            color: c.muted,
            borderColor: c.border,
            children: [
              Row(
                spacing: Spacing.xs,
                children: [
                  Icon(LucideIcons.imageOff, size: 15, color: c.mutedForeground),
                  const Expanded(
                    child: AppText('No screenshot uploaded', variant: TextVariant.label, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              AppText(
                hasUtr
                    ? 'Match the UTR above with your bank / UPI app statement before verifying.'
                    : 'There is no UTR either — confirm with the family before verifying.',
                variant: TextVariant.caption,
                tone: TextTone.muted,
              ),
            ],
          )
        else
          Container(
            padding: const EdgeInsets.all(Spacing.sm),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg)),
            alignment: Alignment.center,
            child: src.value?.uri != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.md),
                    child: CachedNetworkImage(
                      imageUrl: src.value!.uri!,
                      // Signed URL differs on every open; the object path is the stable disk-cache key.
                      cacheKey: url,
                      width: double.infinity,
                      // Keep the preview inside a 320×568 sheet; decode at display size, not the upload's 12 MP.
                      height: MediaQuery.sizeOf(context).height * 0.5 < 380 ? MediaQuery.sizeOf(context).height * 0.5 : 380,
                      memCacheWidth: cacheWidthFor(context, MediaQuery.sizeOf(context).width),
                      fadeInDuration: imageFade(),
                      fit: BoxFit.contain,
                      errorWidget: (_, _, _) => const AppText('Could not load screenshot', variant: TextVariant.small, tone: TextTone.destructive),
                    ),
                  )
                : src.value?.error != null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: Spacing.xs,
                    children: [
                      AppText(src.value!.error!, variant: TextVariant.small, tone: TextTone.destructive, textAlign: TextAlign.center),
                      AppButton(title: 'Retry', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => attempt.value++),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.all(Spacing.lg),
                    child: CircularProgressIndicator(color: c.primary),
                  ),
          ),
      ],
    );
  }
}
