import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatRupees, monthNames;
import '../../lib/device_tier.dart' show listCacheExtent;
import '../../lib/haptics.dart';
import '../../lib/isolates.dart';
import '../../lib/monitoring.dart';
import '../../lib/pool.dart';
import '../../lib/statement_match.dart';
import '../../models/payment.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// "Match bank statement": the fee account is a personal account (no gateway, no fees), so approvals come
/// from the bank statement itself. Pick the CSV from net banking; credits whose UTR + amount match a pending
/// payment are ticked, possible matches are shown with the reason, and one tap approves the ticked ones.
/// [names]: student id → [display name, other payer names (father / mother)].
Future<void> showStatementReconcileSheet(BuildContext context, {required List<Payment> pending, required Map<String, List<String>> names, required Future<void> Function() onApproved}) =>
    showAppSheet<void>(
      context,
      title: 'Match bank statement',
      subtitle: '${pending.length} payment${pending.length == 1 ? '' : 's'} awaiting approval',
      scroll: false,
      builder: (_) => StatementReconcileSheet(pending: pending, names: names, onApproved: onApproved),
    );

// Top-level so the isolate closure captures only these three values, never a widget or ref.
// Decoding a multi-MB statement is CPU work too: it happens inside the isolate with the parse + match.
Future<ReconcileResult> _reconcile(List<int> bytes, List<Payment> pending, Map<String, List<String>> names) =>
    runHeavy(() => reconcileStatement(utf8.decode(bytes, allowMalformed: true), pending, names), size: bytes.length);

const _maxFileBytes = 10 * 1024 * 1024;

class StatementReconcileSheet extends HookConsumerWidget {
  final List<Payment> pending;
  final Map<String, List<String>> names;
  final Future<void> Function() onApproved;
  const StatementReconcileSheet({super.key, required this.pending, required this.names, required this.onApproved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final result = useState<ReconcileResult?>(null);
    final fileName = useState('');
    final reading = useState(false);
    final approving = useState(false);
    final selected = useState<Set<String>>(const {});

    Future<void> pick() async {
      if (reading.value || approving.value) return;
      final List<PlatformFile> files;
      try {
        // xls/xlsx stay pickable so the "export as CSV" message can explain itself (some banks' .xls is plain text).
        files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['csv', 'txt', 'xls', 'xlsx']);
      } catch (e) {
        toast.error(errorMessage(e, 'Could not open the file picker'));
        return;
      }
      final f = files.firstOrNull;
      if (f == null) return;
      reading.value = true;
      try {
        if ((await f.length() ?? 0) > _maxFileBytes) {
          toast.error('That file is too large', 'Download a shorter period (one or two months) and try again.');
          return;
        }
        final bytes = await f.readAsBytes();
        final r = isBinarySpreadsheet(bytes) ? ReconcileResult(unmatched: pending, error: excelNotSupported) : await _reconcile(bytes, pending, names);
        if (!context.mounted) return;
        fileName.value = f.name;
        result.value = r;
        selected.value = {for (final m in r.strong) m.payment.id};
        haptics.selection();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error(errorMessage(e, 'Could not read the statement'));
      } finally {
        if (context.mounted) reading.value = false;
      }
    }

    Future<void> approve() async {
      final r = result.value;
      if (r == null || approving.value) return;
      final picks = [...r.strong, ...r.possible].where((m) => selected.value.contains(m.payment.id)).toList();
      if (picks.isEmpty) return;
      final total = picks.fold<int>(0, (s, m) => s + m.payment.amount);
      final unsure = picks.where((m) => m.strength == MatchStrength.possible).length;
      final msg = 'Mark ${picks.length} payment${picks.length == 1 ? '' : 's'} (${formatRupees(total)}) as paid?'
          '${unsure > 0 ? ' $unsure ${unsure == 1 ? 'is a possible match' : 'are possible matches'}: make sure the money really came from that family.' : ''}';
      if (!await confirm(context, msg, title: 'Approve payments?', confirmLabel: 'Approve')) return;
      approving.value = true;
      final res = await runPool(picks, 4, (m, _) => api<Object?>('/api/payments/record', method: 'PATCH', body: {'paymentId': m.payment.id, 'status': 'paid'}));
      final failed = <String>{
        for (var i = 0; i < picks.length; i++)
          if (res[i] is Rejected) picks[i].payment.id,
      };
      final ok = picks.length - failed.length;
      if (ok > 0) unawaited(onApproved());
      if (!context.mounted) return;
      approving.value = false;
      if (failed.isEmpty) {
        haptics.successPattern();
        toast.success('$ok payment${ok == 1 ? '' : 's'} approved · ${formatRupees(total)}');
        Navigator.of(context).pop();
        return;
      }
      haptics.errorPattern();
      toast.error('$ok approved · ${failed.length} failed', 'The failed ones are still ticked. Try again.');
      // Drop what went through; keep the failed ones ticked for a retry.
      bool keep(StatementMatch m) => !selected.value.contains(m.payment.id) || failed.contains(m.payment.id);
      result.value = ReconcileResult(strong: r.strong.where(keep).toList(), possible: r.possible.where(keep).toList(), unmatched: r.unmatched, creditCount: r.creditCount);
      selected.value = failed;
    }

    final r = result.value;
    final n = selected.value.length;
    final busy = reading.value || approving.value;
    return PopScope(
      canPop: !approving.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: r == null
                ? const SingleChildScrollView(child: _Intro())
                : StatementMatchList(
                    result: r,
                    names: names,
                    selected: selected.value,
                    fileName: fileName.value,
                    onToggle: (id) {
                      if (approving.value) return;
                      haptics.selection();
                      selected.value = selected.value.contains(id) ? ({...selected.value}..remove(id)) : {...selected.value, id};
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: r == null
                ? AppButton(title: 'Choose statement file', onPressed: pick, loading: reading.value, fullWidth: true, icon: const Icon(LucideIcons.fileSpreadsheet, size: 18, color: Palette.white))
                : Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(child: AppButton(title: 'Other file', variant: ButtonVariant.outline, onPressed: busy ? null : pick, loading: reading.value, icon: Icon(LucideIcons.fileSpreadsheet, size: 16, color: c.foreground))),
                      Expanded(
                        child: AppButton(
                          title: 'Approve $n selected',
                          onPressed: busy || n == 0 ? null : approve,
                          loading: approving.value,
                          color: Palette.green[600],
                          icon: const Icon(LucideIcons.badgeCheck, size: 16, color: Palette.white),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _Intro extends ConsumerWidget {
  const _Intro();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    Widget step(String n, String text) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.sm,
          children: [
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.full)),
              child: AppText(n, variant: TextVariant.caption, fontWeight: FontWeight.w700),
            ),
            Expanded(child: AppText(text, variant: TextVariant.small)),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        step('1', 'In your bank app or net banking, download the account statement for the days families paid, as CSV.'),
        step('2', 'Choose that file here. It is read on this phone only, nothing is uploaded.'),
        step('3', 'Payments whose UPI reference (UTR) and amount match a credit are ticked. Possible matches show why; tick them only if you are sure. Then approve.'),
        const AppText('Works with SBI, HDFC, ICICI, Axis, Kotak, Canara, Indian Bank, KVB, IOB, Federal and most CSV exports. Excel files: save as CSV first.', variant: TextVariant.caption, tone: TextTone.muted),
      ],
    );
  }
}

/// Result of a statement match: summary, ticked strong matches, possible matches with reasons, and pending
/// payments not found in the file. Public so it can be pumped in layout tests.
class StatementMatchList extends ConsumerWidget {
  final ReconcileResult result;
  final Map<String, List<String>> names;
  final Set<String> selected;
  final String fileName;
  final ValueChanged<String> onToggle;
  const StatementMatchList({super.key, required this.result, required this.names, required this.selected, required this.fileName, required this.onToggle});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final r = result;
    if (r.error != null) {
      return SingleChildScrollView(
        child: Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50],
            border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!),
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.triangleAlert, size: 18, color: Palette.amber[600]),
              Expanded(child: AppText(r.error!, variant: TextVariant.small, color: isDark ? Palette.amber[400] : Palette.amber[700])),
            ],
          ),
        ),
      );
    }
    // Flat, lazily built list: section titles (String), matches, unmatched payments.
    final items = <Object>[
      if (r.strong.isNotEmpty) 'Matched by UTR (${r.strong.length})',
      ...r.strong,
      if (r.possible.isNotEmpty) 'Possible matches (${r.possible.length})',
      ...r.possible,
      if (r.unmatched.isNotEmpty) 'Not found in this statement (${r.unmatched.length})',
      ...r.unmatched,
    ];
    String name(String studentId) => names[studentId]?.firstOrNull ?? 'Student';
    final summary = Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.xs,
        children: [
          Wrap(
            spacing: Spacing.xs,
            runSpacing: Spacing.xs,
            children: [
              AppBadge(label: '${r.strong.length} matched', tone: BadgeTone.success),
              AppBadge(label: '${r.possible.length} possible', tone: BadgeTone.warning),
              AppBadge(label: '${r.unmatched.length} not found'),
            ],
          ),
          AppText('${r.creditCount} credit${r.creditCount == 1 ? '' : 's'} read${fileName.isNotEmpty ? ' from $fileName' : ''}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
        ],
      ),
    );
    return ListView.builder(
      scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
      addAutomaticKeepAlives: false,
      itemCount: items.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) return summary;
        final it = items[i - 1];
        return switch (it) {
          String t => Padding(padding: const EdgeInsets.only(top: Spacing.md, bottom: Spacing.xs), child: AppText(t, variant: TextVariant.label, fontWeight: FontWeight.w800)),
          StatementMatch m => _MatchRow(match: m, name: name(m.payment.studentId), selected: selected.contains(m.payment.id), onToggle: () => onToggle(m.payment.id)),
          Payment p => Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
              child: Row(
                spacing: Spacing.sm,
                children: [
                  Icon(LucideIcons.circleDashed, size: 18, color: c.mutedForeground),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(name(p.studentId), variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        AppText(_line(p), variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          _ => const SizedBox.shrink(),
        };
      },
    );
  }
}

String _line(Payment p) {
  final period = p.month != null && p.month! >= 1 && p.month! <= 12 ? ' · ${monthNames[p.month! - 1]} ${p.year}' : '';
  final utr = (p.transactionId ?? '').isNotEmpty ? ' · ${p.transactionId}' : '';
  return '${formatRupees(p.amount)}$period$utr';
}

class _MatchRow extends ConsumerWidget {
  final StatementMatch match;
  final String name;
  final bool selected;
  final VoidCallback onToggle;
  const _MatchRow({required this.match, required this.name, required this.selected, required this.onToggle});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final strong = match.strength == MatchStrength.strong;
    final tone = strong ? (isDark ? Palette.green[400]! : Palette.green[700]!) : (isDark ? Palette.amber[400]! : Palette.amber[700]!);
    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(Radii.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(value: selected, onChanged: (_) => onToggle(), activeColor: Palette.green[600], side: BorderSide(color: c.border, width: 1.5)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText(name, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    AppText('${_line(match.payment)} · credited ${DateFormat('d MMM').format(match.credit.date)}', variant: TextVariant.small, tone: TextTone.muted),
                    AppText(match.reasons.join(' · '), variant: TextVariant.small, color: tone, fontWeight: FontWeight.w600),
                    AppText(match.credit.narration, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
