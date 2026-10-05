/// Where a family's UPI fee payment is: Paid (by them) → Verifying (until the bank statement confirms it) → Verified
/// (receipt ready), or Rejected. Used by the payment sheet's success view and the fee screens' "Your payments" card.
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/date_utils.dart';
import '../../lib/fee_engine.dart' show extractUtr;
import '../../lib/payment_status.dart';
import '../../lib/tuition_dues.dart' show PaymentJson, isExemptPaymentRecord;
import '../../theme/theme.dart';
import '../../ui/ui.dart';

enum FeeStage { verifying, verified, rejected }

/// Three-step progress line. Labels shrink to one line each so it fits 320 dp at 1.6× text.
class FeeStatusSteps extends ConsumerWidget {
  final FeeStage stage;
  const FeeStatusSteps({super.key, required this.stage});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ok = Palette.emerald[600]!;
    final wait = Palette.amber[600]!;
    final bad = c.destructive;
    final steps = <(String, IconData, Color?)>[
      ('Paid', LucideIcons.circleCheck, ok),
      switch (stage) {
        FeeStage.verifying => ('Verifying', LucideIcons.clock, wait),
        _ => ('Checked', LucideIcons.circleCheck, ok),
      },
      switch (stage) {
        FeeStage.verifying => ('Verified', LucideIcons.badgeCheck, null),
        FeeStage.verified => ('Verified', LucideIcons.badgeCheck, ok),
        FeeStage.rejected => ('Rejected', LucideIcons.circleX, bad),
      },
    ];
    return Semantics(
      label: 'Payment status: ${steps.where((s) => s.$3 != null).map((s) => s.$1).last}',
      excludeSemantics: true,
      child: Row(
        children: [
          for (final (i, (label, icon, color)) in steps.indexed) ...[
            if (i > 0) Expanded(child: Container(height: 2, margin: const EdgeInsets.only(bottom: 16), color: color ?? c.border)),
            Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Icon(icon, size: 18, color: color ?? c.mutedForeground.withValues(alpha: 0.5)),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 76),
                  child: AppText(label, variant: TextVariant.caption, fontSize: 11, fontWeight: FontWeight.w700, color: color ?? c.mutedForeground, maxLines: 1, textAlign: TextAlign.center),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One UPI transfer as the family sees it (several month rows share a UTR / bundle reference).
class FeeSubmission {
  final List<PaymentJson> rows;
  final FeeStage stage;
  const FeeSubmission(this.rows, this.stage);

  int get amountPaise => rows.fold(0, (s, p) => s + ((p['amount'] as num?)?.toInt() ?? 0));
  String? get utr => extractUtr(rows.first['transaction_id'] as String?);
  String get periods {
    final ms = [
      for (final p in rows)
        if (p['month'] is num && (p['month'] as num) >= 1 && (p['month'] as num) <= 12) (m: (p['month'] as num).toInt(), y: (p['year'] as num?)?.toInt() ?? 0),
    ]..sort((a, b) => (a.y * 12 + a.m) - (b.y * 12 + b.m));
    if (ms.isEmpty) return '${rows.first['description'] ?? 'Tuition fee'}';
    final sameYear = ms.every((x) => x.y == ms.first.y);
    return sameYear ? '${ms.map((x) => monthNames[x.m - 1].substring(0, 3)).join(', ')} ${ms.first.y}' : ms.map((x) => '${monthNames[x.m - 1].substring(0, 3)} ${x.y}').join(', ');
  }
}

DateTime? _at(Object? v) => v is String ? DateTime.tryParse(v) : null;

/// Recent submissions worth showing: everything still being verified, plus what was verified / rejected in the last
/// 30 days. Rows of one transfer are grouped. Newest first, at most [max].
List<FeeSubmission> recentSubmissions(List<PaymentJson> payments, {DateTime? now, int max = 5}) {
  final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 30));
  final groups = <String, List<PaymentJson>>{};
  final stages = <String, FeeStage>{};
  for (final p in payments) {
    if (isExemptPaymentRecord(p)) continue;
    final st = normalizePaymentStatus(p['status']);
    final hasTxn = '${p['transaction_id'] ?? ''}'.isNotEmpty || '${p['proof_url'] ?? ''}'.isNotEmpty;
    final changed = _at(p['verified_at']) ?? _at(p['updated_at']) ?? _at(p['created_at']);
    final FeeStage stage;
    if (st == 'pending' && hasTxn) {
      stage = FeeStage.verifying;
    } else if (st == 'paid' && hasTxn && changed != null && changed.isAfter(cutoff)) {
      stage = FeeStage.verified;
    } else if (st == 'failed' && changed != null && changed.isAfter(cutoff)) {
      stage = FeeStage.rejected;
    } else {
      continue;
    }
    final utr = extractUtr(p['transaction_id'] as String?);
    final bundle = '${p['bundle_ref'] ?? ''}';
    final key = '${stage.name}|${utr ?? (bundle.isNotEmpty ? bundle : p['id'])}';
    (groups[key] ??= []).add(p);
    stages[key] = stage;
  }
  final out = [for (final e in groups.entries) FeeSubmission(e.value, stages[e.key]!)];
  String newest(FeeSubmission s) => s.rows.map((p) => '${p['updated_at'] ?? p['created_at'] ?? ''}').fold('', (a, b) => a.compareTo(b) > 0 ? a : b);
  out.sort((a, b) {
    if (a.stage != b.stage && (a.stage == FeeStage.verifying || b.stage == FeeStage.verifying)) return a.stage == FeeStage.verifying ? -1 : 1;
    return newest(b).compareTo(newest(a));
  });
  return out.take(max).toList();
}

/// "Your payments" card: each recent submission with its Paid → Verifying → Verified line and the receipt button.
class FeeSubmissionsCard extends ConsumerWidget {
  final List<FeeSubmission> submissions;
  final void Function(PaymentJson row) onReceipt;
  const FeeSubmissionsCard({super.key, required this.submissions, required this.onReceipt});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CardHeader(title: 'Your payments', subtitle: 'Verified automatically from the bank statement'),
          for (final (i, s) in submissions.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: Spacing.md),
              decoration: i > 0 ? BoxDecoration(border: Border(top: BorderSide(width: hairline, color: c.border))) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  Row(
                    spacing: Spacing.sm,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText(s.periods, variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 2),
                            if (s.utr != null) AppText('UTR ${s.utr}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                          ],
                        ),
                      ),
                      AppText(formatRupees(s.amountPaise), variant: TextVariant.subheading, fontWeight: FontWeight.w800),
                    ],
                  ),
                  FeeStatusSteps(stage: s.stage),
                  if (s.stage == FeeStage.verifying)
                    const AppText('Waiting for the bank statement check. Nothing more to do.', variant: TextVariant.caption, tone: TextTone.muted)
                  else if (s.stage == FeeStage.rejected)
                    AppText('Not found in the bank statement. Check the UTR or pay again below.', variant: TextVariant.caption, color: c.destructive)
                  else
                    Wrap(
                      spacing: Spacing.sm,
                      runSpacing: Spacing.xs,
                      children: [
                        for (final row in s.rows)
                          AppButton(
                            title: s.rows.length == 1 ? 'Download receipt' : '${_shortPeriod(row)} receipt',
                            size: ButtonSize.sm,
                            variant: ButtonVariant.outline,
                            borderRadius: BorderRadius.circular(Radii.full),
                            icon: Icon(LucideIcons.receipt, size: 14, color: c.foreground),
                            onPressed: () => onReceipt(row),
                          ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _shortPeriod(PaymentJson p) {
  final m = (p['month'] as num?)?.toInt();
  return m != null && m >= 1 && m <= 12 ? monthNames[m - 1].substring(0, 3) : 'Fee';
}
