/// Admin "Bank Reconciliation" (route /admin/reconcile): import the centre's bank statement, auto-match the UPI
/// credits to families' submissions (UTR → our reference → amount + date + name), verify all exact matches in one
/// tap, review the suggestions, and assign or ignore credits nobody claimed.
library;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/api.dart' show errorMessage;
import '../../../hooks/use_async_data.dart';
import '../../../lib/bank_statement.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatRupees, formatDisplayDate;
import '../../../lib/fee_engine.dart';
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../ui/ui.dart';
import 'reconcile_data.dart';
import 'reconcile_view.dart';

const _migration = '20261006_fee_automation.sql';

class ReconcileScreen extends HookConsumerWidget {
  const ReconcileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final d = useAsyncData<ReconcileData>(loadReconcile, keys: const []);
    // "Not a match" on a suggestion: kept for this visit so the credit drops to Unmatched.
    final dismissed = useState<Set<String>>(const {});
    final busy = useState<String?>(null); // progress text while a long action runs
    final data = d.data;

    final result = useMemoized(() {
      if (data == null) return ReconcileResult.empty;
      final r = reconcile(data.credits, data.pending, studentsByCode: data.studentsByCode);
      if (dismissed.value.isEmpty) return r;
      final moved = [for (final m in r.suggested) if (dismissed.value.contains(m.credit.id)) CreditMatch(m.credit, MatchKind.unmatched, reason: 'Marked not a match')];
      return ReconcileResult(
        exact: r.exact,
        suggested: [for (final m in r.suggested) if (!dismissed.value.contains(m.credit.id)) m],
        unmatched: [...r.unmatched, ...moved],
        unclaimed: [...r.unclaimed, for (final m in r.suggested) if (dismissed.value.contains(m.credit.id) && m.claim != null) m.claim!],
      );
    }, [data, dismissed.value]);

    Future<void> run(String label, Future<void> Function() action, {String? success}) async {
      if (busy.value != null) return;
      busy.value = label;
      try {
        await action();
        if (success != null) toast.success(success);
      } catch (e) {
        toast.error(errorMessage(e, 'Something went wrong'));
      } finally {
        if (context.mounted) busy.value = null;
        d.refetch();
      }
    }

    Future<void> importFile() async {
      if (busy.value != null) return;
      final picked = await FilePicker.pickFiles(type: FileType.any);
      final f = picked.firstOrNull;
      if (f == null || f.path == null || !context.mounted) return;
      final ext = f.name.split('.').last.toLowerCase();
      if (!const ['csv', 'txt', 'tsv', 'xls', 'htm', 'html'].contains(ext)) {
        toast.error('Choose the CSV statement', 'In your bank app or net banking, download the account statement as CSV (or Excel, then Save as CSV).');
        return;
      }
      busy.value = 'Reading ${f.name}…';
      try {
        final text = await readStatementFile(f.path!);
        var parsed = await parseStatementOffThread(text, f.name);
        if (parsed == null && context.mounted) {
          busy.value = null;
          parsed = await showColumnMappingSheet(context, rows: statementRows(text), fileName: f.name);
        }
        if (parsed == null || !context.mounted) return;
        if (parsed.credits.isEmpty) {
          toast.info('No credits found', '${parsed.debits} debits were skipped. Check that this is the account families pay into.');
          return;
        }
        final total = parsed.credits.fold<int>(0, (s, c) => s + c.amountPaise);
        busy.value = null;
        final ok = await confirm(
          context,
          '${parsed.credits.length} credits (${formatRupees(total)})${parsed.bank == null ? '' : ' from ${parsed.bank}'}. ${parsed.debits} debits are skipped. Lines imported before are ignored automatically.',
          title: 'Import statement?',
          confirmLabel: 'Import',
        );
        if (!ok || !context.mounted) return;
        busy.value = 'Importing ${parsed.credits.length} credits…';
        final res = await saveImport(fileName: f.name, bank: parsed.bank, credits: parsed.credits);
        toast.success('${res.fresh} new credit${res.fresh == 1 ? '' : 's'} imported', res.duplicates > 0 ? '${res.duplicates} were already imported earlier and were skipped.' : 'Matching done. Review the results below.');
      } on FormatException catch (e) {
        toast.error('Could not read this file', e.message);
      } catch (e) {
        if (isMissingSchema(e)) {
          toast.error('Run $_migration first');
        } else {
          toast.error(errorMessage(e, 'Import failed'));
        }
      } finally {
        if (context.mounted) busy.value = null;
        d.refetch();
      }
    }

    Future<void> verifyAllExact() async {
      final list = result.exact;
      if (list.isEmpty) return;
      final total = list.fold<int>(0, (s, m) => s + m.claim!.amountPaise);
      final ok = await confirm(context, 'Mark ${list.length} payment${list.length == 1 ? '' : 's'} (${formatRupees(total)}) as paid. Each family gets a notification and their receipt.', title: 'Verify all exact matches?', confirmLabel: 'Verify all');
      if (!ok || !context.mounted) return;
      var done = 0;
      final failed = <String>[];
      await run('Verifying 0 of ${list.length}…', () async {
        for (final m in list) {
          try {
            await verifyClaim(m.claim!, m.credit);
            done++;
          } catch (e) {
            failed.add('${m.claim!.names}: ${errorMessage(e, 'failed')}');
          }
          if (context.mounted) busy.value = 'Verifying $done of ${list.length}…';
        }
        if (failed.isNotEmpty) throw Exception('Verified $done of ${list.length}. Not verified: ${failed.take(3).join('; ')}');
        toast.success('Verified $done payment${done == 1 ? '' : 's'}', 'Families have been notified and can download their receipts.');
      });
    }

    Future<void> verifyOne(CreditMatch m, {bool useBankAmount = false}) async {
      final c = m.claim!;
      final ok = await confirm(
        context,
        useBankAmount
            ? 'Mark ${c.names} (${c.periods}) paid at the bank amount ${formatRupees(m.credit.remainingPaise)} instead of ${formatRupees(c.amountPaise)}.'
            : 'Mark ${c.names} (${c.periods}) paid: ${formatRupees(c.amountPaise)}. The family is notified.',
        title: 'Verify payment?',
        confirmLabel: 'Verify',
      );
      if (!ok || !context.mounted) return;
      await run('Verifying…', () => verifyClaim(c, m.credit, bankAmountPaise: useBankAmount ? m.credit.remainingPaise : null), success: 'Verified. ${c.names} has been notified.');
    }

    Future<void> createFromReference(CreditMatch m) async {
      final sid = m.studentId!;
      final name = data?.nameOf(sid) ?? 'Student';
      final parts = splitEvenly(m.credit.remainingPaise, m.months.length);
      final ok = await confirm(
        context,
        'Record ${formatRupees(m.credit.remainingPaise)} for $name: ${[for (final (i, mo) in m.months.indexed) '${ymLabel(ymOf(mo.year, mo.month))} ${formatRupees(parts[i])}'].join(', ')}. The family is notified.',
        title: 'Create & verify?',
        confirmLabel: 'Create & verify',
      );
      if (!ok || !context.mounted) return;
      await run('Recording…', () async {
        for (final (i, mo) in m.months.indexed) {
          await createAndVerify(m.credit, studentId: sid, month: mo.month, year: mo.year, amountPaise: parts[i]);
        }
      }, success: 'Recorded and verified for $name.');
    }

    Future<void> assign(BankCredit credit) async {
      final students = data?.students ?? const [];
      final picked = await showAssignSheet(context, credit: credit, students: students);
      if (picked == null || !context.mounted) return;
      await run('Recording…', () => createAndVerify(credit, studentId: picked.studentId, month: picked.month, year: picked.year, amountPaise: picked.amountPaise).then((_) {}),
          success: 'Recorded for ${data?.nameOf(picked.studentId)}. ${picked.amountPaise < credit.remainingPaise ? 'The rest of this credit is still open.' : ''}');
    }

    Future<void> ignore(BankCredit credit) async {
      final ok = await confirm(context, '${formatRupees(credit.remainingPaise)} on ${formatDisplayDate(credit.date)} is not a fee payment (own transfer, refund, other income). It leaves this list.', title: 'Not a fee?', confirmLabel: 'Ignore credit');
      if (!ok || !context.mounted) return;
      await run('Saving…', () => ignoreLine(credit, 'Not a fee'), success: 'Credit ignored');
    }

    Future<void> reject(Claim c) async {
      final ok = await confirm(
        context,
        '${c.names} (${c.periods}, ${formatRupees(c.amountPaise)}${c.utr == null ? '' : ', UTR ${c.utr}'}) was not found in the imported statements. Reject it? The family is told to check the UTR or pay again.',
        title: 'Reject submission?',
        confirmLabel: 'Reject',
        destructive: true,
      );
      if (!ok || !context.mounted) return;
      await run('Rejecting…', () => rejectClaim(c, 'Payment not found in the bank statement. Please check the UTR or pay again.'), success: 'Rejected. ${c.names} has been notified.');
    }

    final missing = d.error != null && isMissingSchema(d.error);
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Bank Reconciliation'),
      body: AppScreen(
        onRefresh: d.refresh,
        refreshing: d.refreshing,
        child: missing
            ? SetupNeededState(migration: _migration, feature: 'Bank reconciliation', onRetry: d.refetch)
            : data == null
                ? (d.error != null ? ErrorState(error: d.error, onRetry: d.refetch) : const SkeletonList(count: 4, lines: 2))
                : ReconcileBody(
                    data: data,
                    result: result,
                    busy: busy.value,
                    onImport: importFile,
                    onVerifyAll: verifyAllExact,
                    onVerify: verifyOne,
                    onCreateFromReference: createFromReference,
                    onNotMatch: (m) => dismissed.value = {...dismissed.value, m.credit.id},
                    onAssign: assign,
                    onIgnore: ignore,
                    onReject: reject,
                  ),
      ),
    );
  }
}
