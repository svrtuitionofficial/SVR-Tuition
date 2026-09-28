import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/files.dart';
import '../../lib/haptics.dart';
import '../../lib/report_cards_api.dart';
import '../../lib/whatsapp.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

enum _Channel { email, whatsapp }

bool _unavailable(Object? e) => e is ApiError && (e.status == 404 || (e.body is Map && (e.body as Map)['code'] == 'unavailable'));

/// Monthly report cards (`/tutor/report-cards`, `/admin/report-cards`): pick a month and scope, then email every
/// PDF in one go (the server runs in chunks; students already emailed are skipped) or work through a WhatsApp
/// queue one parent at a time. Tapping a student opens their PDF.
class ReportCardsScreen extends HookConsumerWidget {
  const ReportCardsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p?.id)) ?? '';
    final admin = ref.watch(roleProvider) == UserRole.admin;

    final months = useMemoized(() => recentReportMonths(DateTime.now()));
    final month = useState(months[1]);
    final scope = useState(ReportScope.all);
    final pickedBatch = useState<String?>(null);
    final channel = useState(_Channel.email);

    final batches = useAsyncData<List<ReportBatch>>(
      () => reportCardBatches(admin: admin, uid: uid),
      cacheKey: 'report-card-batches:${admin ? 'admin' : 'tutor'}:$uid',
      keys: [admin, uid],
      enabled: uid.isNotEmpty,
      encode: (v) => [for (final b in v) b.toJson()],
      decode: (j) => [for (final e in (j as List?) ?? const []) ReportBatch.fromJson(Map<String, dynamic>.from(e as Map))],
    );
    final batchList = batches.data ?? const <ReportBatch>[];
    final batchId = scope.value == ReportScope.batch ? (batchList.where((b) => b.id == pickedBatch.value).firstOrNull ?? batchList.firstOrNull)?.id : null;
    final scopeReady = scope.value == ReportScope.all || batchId != null;

    final roster = useAsyncData<ReportRoster>(
      () => fetchReportRoster(month.value, scope.value, batchId),
      cacheKey: 'report-card-roster:$uid:${month.value.key}:${scope.value.name}:${batchId ?? ''}',
      keys: [month.value, scope.value, batchId],
      enabled: uid.isNotEmpty && scopeReady,
      encode: (r) => r.toJson(),
      decode: (j) => ReportRoster.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    // Per selection: email run results, WhatsApp hand-offs made this session, fetched message summaries.
    final run = useState<EmailRun?>(null);
    final running = useState(false);
    final sentHere = useState<Set<String>>(const {});
    final busyKey = useState<String?>(null);
    final summaries = useRef(<String, ReportCardSummary>{});
    useEffect(() {
      run.value = null;
      sentHere.value = const {};
      return null;
    }, [month.value, scope.value, batchId]);

    final data = roster.data;
    final queue = useMemoized(
      () => [for (final t in data?.whatsapp ?? const <WhatsAppTarget>[]) t.sent || sentHere.value.contains(t.key) ? t.markSent() : t],
      [data, sentHere.value],
    );
    final queueRows = useWindowed(queue, resetKeys: [data]);
    final studentRows = useWindowed(data?.students ?? const <RosterStudent>[]);

    Future<void> preview(String studentId) async {
      haptics.lightClick();
      try {
        await openFile(reportCardPdfPath(studentId, month.value));
      } catch (e) {
        toast.error('Could not open the report card', errorMessage(e));
      }
    }

    Future<void> sendEmail() async {
      final n = data?.students.length ?? 0;
      final ok = await confirm(
        context,
        'Email the ${month.value.label} report card to $n student${n == 1 ? '' : 's'} and their linked parents? Students already emailed for this month are skipped.',
        title: 'Send report cards',
        confirmLabel: 'Send',
      );
      if (!ok || !context.mounted) return;
      running.value = true;
      run.value = const EmailRun();
      try {
        final r = await sendReportCardsByEmail(
          month.value,
          scope.value,
          batchId,
          onProgress: (r) {
            if (context.mounted) run.value = r;
          },
          cancelled: () => !context.mounted,
        );
        if (!context.mounted) return;
        if (r.stoppedForLimit) {
          toast.info('Gmail daily limit reached', '${r.remaining} left — send again tomorrow to continue.');
        } else if (r.failed > 0) {
          haptics.errorPattern();
          toast.error('${r.failed} report card${r.failed == 1 ? '' : 's'} failed', 'Sent ${r.sent}, skipped ${r.skipped}.');
        } else {
          haptics.successPattern();
          toast.success('Report cards sent', 'Sent ${r.sent}, skipped ${r.skipped}.');
        }
        unawaited(roster.refresh());
      } catch (e) {
        if (!context.mounted) return;
        toast.error(_unavailable(e) ? 'Report cards are not available yet' : 'Could not send report cards', errorMessage(e));
      } finally {
        if (context.mounted) running.value = false;
      }
    }

    Future<void> sendWhatsApp(WhatsAppTarget t) async {
      if (busyKey.value != null) return;
      busyKey.value = t.key;
      try {
        final cacheKey = '${month.value.key}|${t.studentId}';
        final s = summaries.value[cacheKey] ??= await fetchReportCardSummary(t.studentId, month.value);
        if (!await openWhatsApp(t.phone, reportCardWhatsAppMessage(t, s))) {
          toast.error('Could not open WhatsApp', 'Check the number ${t.phone}.');
          return;
        }
        if (!t.sent && context.mounted) {
          sentHere.value = {...sentHere.value, t.key};
          unawaited(markWhatsAppSent(studentId: t.studentId, m: month.value, phone: t.phone, sentBy: uid));
        }
      } catch (e) {
        toast.error('Could not prepare the report card', errorMessage(e));
      } finally {
        if (context.mounted) busyKey.value = null;
      }
    }

    final next = queue.where((t) => !t.sent).firstOrNull;

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Report Cards'),
      body: AppScreen(
        onRefresh: () => Future.wait([batches.refresh(), roster.refresh()]),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppSelect<String>(
              label: 'Month',
              value: month.value.key,
              disabled: running.value,
              options: [for (final m in months) SelectOption(value: m.key, label: m.label)],
              onChanged: (k) => month.value = months.firstWhere((m) => m.key == k),
            ),
            Segmented<ReportScope>(
              value: scope.value,
              options: [
                SegmentOption(value: ReportScope.all, label: admin ? 'All students' : 'All my batches'),
                const SegmentOption(value: ReportScope.batch, label: 'One batch'),
              ],
              onChanged: (s) {
                if (s == scope.value || running.value) return;
                haptics.selection();
                scope.value = s;
              },
            ),
            if (scope.value == ReportScope.batch)
              batchList.isEmpty
                  ? AppText(batches.loading ? 'Loading batches…' : 'No batches to choose from.', variant: TextVariant.caption, tone: TextTone.muted)
                  : AppSelect<String>(
                      label: 'Batch',
                      value: batchId,
                      disabled: running.value,
                      searchable: batchList.length > 8,
                      options: [for (final b in batchList) SelectOption(value: b.id, label: b.name)],
                      onChanged: (v) => pickedBatch.value = v,
                    ),
            Segmented<_Channel>(
              value: channel.value,
              options: const [SegmentOption(value: _Channel.email, label: 'Email'), SegmentOption(value: _Channel.whatsapp, label: 'WhatsApp')],
              onChanged: (ch) {
                if (ch == channel.value) return;
                haptics.selection();
                channel.value = ch;
              },
            ),
            if (scopeReady)
              DataState<ReportRoster>(
                loading: roster.loading,
                error: _unavailable(roster.error) ? null : roster.error,
                data: _unavailable(roster.error) ? const ReportRoster() : data,
                onRetry: roster.refetch,
                loader: const SkeletonList(),
                isEmpty: (r) => r.students.isEmpty,
                empty: _unavailable(roster.error)
                    ? EmptyState(
                        title: 'Report cards are not available yet',
                        description: 'They will appear here after the next server update.',
                        icon: Icon(LucideIcons.fileText, size: 26, color: c.mutedForeground),
                      )
                    : EmptyState(
                        title: 'No students',
                        description: 'Report cards are made for students with an active enrollment.',
                        icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
                      ),
                builder: (r) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: channel.value == _Channel.email
                      ? [
                          ReportEmailPanel(
                            monthLabel: month.value.label,
                            students: r.students.length,
                            emailed: r.emailed,
                            tracking: r.tracking,
                            run: run.value,
                            running: running.value,
                            onSend: running.value ? null : sendEmail,
                          ),
                          SectionHeader(title: 'Preview', subtitle: 'Tap a student to open their ${month.value.label} report card'),
                          for (final s in studentRows.visible)
                            ListRow(key: ValueKey(s.id), title: s.name, left: Icon(LucideIcons.fileText, size: 20, color: c.primary), onTap: () => preview(s.id)),
                          ShowMore(remaining: studentRows.remaining, pageSize: studentRows.pageSize, onTap: studentRows.showMore),
                        ]
                      : [
                          ReportWhatsAppHeader(
                            sent: queue.where((t) => t.sent).length,
                            total: queue.length,
                            tracking: r.tracking,
                            busy: busyKey.value != null,
                            next: next,
                            onSendNext: next == null ? null : () => sendWhatsApp(next),
                          ),
                          for (final t in queueRows.visible)
                            ReportWhatsAppRow(
                              key: ValueKey(t.key),
                              target: t,
                              busy: busyKey.value == t.key,
                              onSend: () => sendWhatsApp(t),
                              onPreview: () => preview(t.studentId),
                            ),
                          ShowMore(remaining: queueRows.remaining, pageSize: queueRows.pageSize, onTap: queueRows.showMore),
                        ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Email card: what will happen, how many are already done, the send button, then the live run.
class ReportEmailPanel extends ConsumerWidget {
  final String monthLabel;
  final int students;
  final int emailed;
  final bool tracking;
  final EmailRun? run;
  final bool running;
  final VoidCallback? onSend;
  const ReportEmailPanel({super.key, required this.monthLabel, required this.students, required this.emailed, this.tracking = true, this.run, this.running = false, this.onSend});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final r = run;
    final left = students - emailed;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          CardHeader(title: 'Email report cards', subtitle: 'PDF to each student and their linked parents · $monthLabel'),
          AppText(
            tracking
                ? '$emailed of $students already emailed for $monthLabel. Already-emailed students are skipped, so sending again only reaches the rest.'
                : 'Send history is not available until the next server update.',
            variant: TextVariant.caption,
            tone: TextTone.muted,
          ),
          AppButton(
            title: running
                ? 'Sending…'
                : !tracking || emailed == 0
                    ? 'Email $students report card${students == 1 ? '' : 's'}'
                    : left > 0
                        ? 'Email the remaining $left'
                        : 'All emailed',
            icon: Icon(LucideIcons.mail, size: 18, color: c.primaryForeground),
            loading: running,
            fullWidth: true,
            onPressed: tracking && emailed > 0 && left <= 0 && !running ? null : onSend,
          ),
          if (r != null) ...[
            Semantics(
              label: 'Progress ${r.done} of ${r.total}',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.full),
                child: LinearProgressIndicator(value: r.total == 0 && running ? null : r.progress, minHeight: 8, backgroundColor: c.muted, color: c.primary),
              ),
            ),
            AppText(running ? 'Processed ${r.done} of ${r.total}…' : 'Processed ${r.done} of ${r.total}', variant: TextVariant.caption, tone: TextTone.muted),
            StatGrid(
              children: [
                StatTile(label: 'Sent', value: r.sent, color: c.success, icon: const Icon(LucideIcons.circleCheck, size: 18)),
                StatTile(label: 'Skipped', value: r.skipped, color: c.mutedForeground, icon: const Icon(LucideIcons.skipForward, size: 18)),
                StatTile(label: 'Failed', value: r.failed, color: c.destructive, icon: const Icon(LucideIcons.circleAlert, size: 18)),
              ],
            ),
            if (r.stoppedForLimit)
              AppText('Gmail\'s daily sending limit was reached with ${r.remaining} left. Send again tomorrow to finish — nobody gets a duplicate.', variant: TextVariant.caption, color: c.warning),
            for (final f in r.failures)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.sm,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.circleAlert, size: 16, color: c.destructive)),
                  Expanded(child: AppText('${f.name}: ${f.reason}', variant: TextVariant.caption)),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

/// WhatsApp queue summary + "Send next". Free: opens WhatsApp with the message prefilled, the user taps send.
class ReportWhatsAppHeader extends ConsumerWidget {
  final int sent;
  final int total;
  final bool tracking;
  final bool busy;
  final WhatsAppTarget? next;
  final VoidCallback? onSendNext;
  const ReportWhatsAppHeader({super.key, required this.sent, required this.total, this.tracking = true, this.busy = false, this.next, this.onSendNext});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final n = next;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          CardHeader(title: 'WhatsApp queue', subtitle: '$sent of $total sent'),
          if (total == 0)
            AppText('No parent or student phone numbers in this scope.', variant: TextVariant.caption, tone: TextTone.muted)
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.full),
              child: LinearProgressIndicator(value: sent / total, minHeight: 8, backgroundColor: c.muted, color: c.success),
            ),
            AppText(
              'Each message has the month\'s attendance, average, fee status and a PDF link valid for 30 days.${tracking ? '' : ' Sends are not saved until the next server update.'}',
              variant: TextVariant.caption,
              tone: TextTone.muted,
            ),
            AppButton(
              title: n == null ? 'All sent' : 'Send next · ${n.contactName}',
              icon: Image.asset('assets/logos/whatsapp.png', width: 18, height: 18, cacheWidth: 54),
              variant: ButtonVariant.success,
              loading: busy,
              fullWidth: true,
              onPressed: onSendNext,
            ),
          ],
        ],
      ),
    );
  }
}

/// One contact in the queue: tap to preview the student's PDF, the button opens WhatsApp.
class ReportWhatsAppRow extends ConsumerWidget {
  final WhatsAppTarget target;
  final bool busy;
  final VoidCallback? onSend;
  final VoidCallback? onPreview;
  const ReportWhatsAppRow({super.key, required this.target, this.busy = false, this.onSend, this.onPreview});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final t = target;
    return ListRow(
      title: '${t.contactName} · ${t.relation}',
      subtitle: t.relation == 'Student' ? t.phone : '${t.studentName} · ${t.phone}',
      badge: t.sent ? const AppBadge(label: 'Sent', tone: BadgeTone.success) : null,
      chevron: false,
      onTap: onPreview,
      right: busy
          ? const SizedBox(width: kTouchTarget, height: kTouchTarget, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
          : AppIconButton(
              icon: Icon(t.sent ? LucideIcons.rotateCcw : LucideIcons.send, size: 18, color: t.sent ? c.mutedForeground : c.success),
              accessibilityLabel: '${t.sent ? 'Send again' : 'Send'} to ${t.contactName} on WhatsApp',
              onPressed: onSend,
            ),
    );
  }
}
