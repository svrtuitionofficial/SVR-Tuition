import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/env.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart' show getISTDateParts, monthNames;
import '../../lib/device_tier.dart';
import '../../lib/haptics.dart';
import '../../lib/my_batches.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../admin/components/check_row.dart' show CheckMark;
import '../admin/components/paged_select.dart' show selectAll;
import '../ai/remarks_screen.dart' show AiRemarksScreen;
import 'report_cards/report_card_models.dart';
import 'report_cards/report_card_sheets.dart';

export 'report_cards/report_card_models.dart';

/// Monthly report cards for tutors and admins. The server builds and emails the PDFs
/// (`/api/report-cards/{roster,send,pdf}`); this screen picks the month + scope, shows each student's
/// email / WhatsApp status, opens the PDF in-app, and sends one, a selection or everyone by email or WhatsApp.

/// The current IST month and the [count]-1 before it, newest first, so a future month can never be picked.
/// Index 1 (last month) is the default: a report card covers a finished month.
List<ReportMonth> recentReportMonths(DateTime now, {int count = 12}) {
  final p = getISTDateParts(now);
  return [
    for (var i = 0; i < count; i++) (month: (p.month - 1 - i) % 12 + 1, year: p.year + ((p.month - 1 - i) / 12).floor()),
  ];
}

String reportMonthLabel(ReportMonth m) => '${monthNames[m.month - 1]} ${m.year}';
String reportMonthShort(ReportMonth m) => '${monthNames[m.month - 1].substring(0, 3)} ${m.year}';

/// `/api/report-cards/pdf?format=json`: the headline numbers and a 30-day signed PDF link.
class ReportCardSummary {
  final String link, studentName, monthLabel, feeStatus, grade, summary;
  final num? attendancePercent, averagePercent, lateMinutes;
  final int? lateCount;
  const ReportCardSummary({
    required this.link,
    required this.studentName,
    required this.monthLabel,
    required this.feeStatus,
    required this.grade,
    this.summary = '',
    this.attendancePercent,
    this.averagePercent,
    this.lateCount,
    this.lateMinutes,
  });
  factory ReportCardSummary.fromJson(Map<String, dynamic> j) => ReportCardSummary(
        link: fixReportCardLink((j['link'] ?? '').toString(), Env.apiUrl),
        studentName: (j['studentName'] as String?) ?? 'Student',
        monthLabel: (j['monthLabel'] ?? '').toString(),
        feeStatus: (j['feeStatus'] as String?) ?? '-',
        grade: (j['grade'] as String?) ?? '-',
        summary: (j['summary'] ?? '').toString(),
        attendancePercent: j['attendancePercent'] as num?,
        averagePercent: j['averagePercent'] as num?,
        lateCount: (j['lateCount'] as num?)?.toInt(),
        lateMinutes: j['lateMinutes'] as num?,
      );
}

// JS prints 87 as "87"; Dart doubles would print "87.0".
String rcNum(num v) => v == v.truncate() ? v.toInt().toString() : v.toStringAsFixed(1);

/// Prefilled WhatsApp text (web `reportCardWhatsAppMessage`) plus the teacher's optional one-line [note],
/// which lives only in this message.
String reportCardWhatsAppMessage({required String relation, required String contactName, required ReportCardSummary s, String note = '', String noteLabel = "Tutor's note"}) {
  final line = note.replaceAll(RegExp(r'\s+'), ' ').trim();
  final late = s.lateCount ?? 0;
  return [
    '${relation == 'Student' ? 'Hi' : 'Dear'} $contactName,',
    '',
    'Monthly report card of ${s.studentName} for ${s.monthLabel}:',
    '• Attendance: ${s.attendancePercent == null ? '-' : '${rcNum(s.attendancePercent!)}%'}',
    if (late > 0) '• Late arrivals: $late${s.lateMinutes == null ? '' : ' (${rcNum(s.lateMinutes!)} min total)'}',
    '• Average score: ${s.averagePercent == null ? '-' : '${rcNum(s.averagePercent!)}% (Grade ${s.grade})'}',
    '• Fee: ${s.feeStatus}',
    if (line.isNotEmpty) ...['', '$noteLabel: $line'],
    '',
    'Report card (PDF): ${s.link}',
    '',
    '- SVR Tuition',
  ].join('\n');
}

class EmailRun {
  final int total, sent, skipped, failed, remaining;
  final bool stoppedForLimit;
  final List<String> failures;
  const EmailRun({this.total = 0, this.sent = 0, this.skipped = 0, this.failed = 0, this.remaining = 0, this.stoppedForLimit = false, this.failures = const []});
  int get done => total - remaining;
}

/// Calls [chunk] with the previous cursor until nothing remains (web `runEmailChunks`). Stops early on Gmail's
/// daily limit, when a call makes no progress, or when [cancelled] turns true. A 429 (another sender holds the
/// month's lock) waits `retryAfter` seconds — cancelable each second — then retries the same cursor.
Future<EmailRun> runEmailChunks(
  Future<Map<String, dynamic>> Function(String? cursor) chunk, {
  void Function(EmailRun run)? onProgress,
  void Function(int seconds)? onWait,
  bool Function()? cancelled,
  Future<void> Function(Duration d)? wait,
}) async {
  var run = const EmailRun();
  String? cursor;
  var retries = 0;
  bool stop() => cancelled?.call() ?? false;
  for (;;) {
    final Map<String, dynamic> c;
    try {
      c = await chunk(cursor);
    } on ApiError catch (e) {
      if (e.status != 429 || ++retries > 10) rethrow;
      final b = e.body;
      final secs = ((b is Map ? b['retryAfter'] : null) as num? ?? 30).toInt().clamp(1, 120);
      onWait?.call(secs);
      for (var i = 0; i < secs; i++) {
        if (stop()) return run;
        await (wait ?? Future<void>.delayed)(const Duration(seconds: 1));
      }
      if (stop()) return run;
      continue;
    }
    retries = 0;
    int n(String k) => (c[k] as num?)?.toInt() ?? 0;
    run = EmailRun(
      total: n('total'),
      sent: run.sent + n('sent'),
      skipped: run.skipped + n('skipped'),
      failed: run.failed + n('failed'),
      remaining: n('remaining'),
      stoppedForLimit: c['stoppedForLimit'] == true,
      failures: [
        ...run.failures,
        for (final f in (c['failures'] as List?) ?? const [])
          if (f is Map) '${f['name'] ?? 'Student'}: ${f['reason'] ?? 'failed'}',
      ],
    );
    onProgress?.call(run);
    final raw = c['cursor'] as String?;
    final next = (raw == null || raw.isEmpty) ? null : raw;
    if (run.remaining <= 0 || run.stoppedForLimit || next == cursor || stop()) return run;
    cursor = next;
  }
}

/// Roster/send answer 404 or `code: 'unavailable'` until the report-card migration is deployed.
bool reportCardsUnavailable(Object? e) => e is ApiError && (e.status == 404 || (e.body is Map && (e.body as Map)['code'] == 'unavailable'));

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class ReportCardsScreen extends HookConsumerWidget {
  const ReportCardsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    // Role from the profile, not the route: /tutor/report-cards and /admin/report-cards share this widget.
    final admin = ref.watch(roleProvider) == UserRole.admin;
    final months = useMemoized(() => recentReportMonths(DateTime.now()));
    final month = useState(months[1]);
    final scope = useState('all');
    final pickedBatch = useState<String?>(null);
    final filter = useState(RcFilter.all);
    final query = useState('');
    final selecting = useState(false);
    final selected = useMemoized(() => ValueNotifier<Set<String>>(const {}));
    useEffect(() => selected.dispose, [selected]);
    final running = useState(false);
    final stopping = useState(false);
    final run = useState<EmailRun?>(null);
    final waiting = useState<int?>(null);
    // WhatsApp hand-offs made here (optimistic) until the send history reloads.
    final sentHere = useState<Set<String>>(const {});
    final summaries = useMemoized(() => <String, ReportCardSummary>{});

    final batches = useAsyncData<List<Map<String, dynamic>>>(
      () async {
        final List<Map<String, dynamic>> rows;
        if (admin) {
          rows = await supabase.from('batches').select('id, name').eq('is_active', true);
        } else {
          final ids = (await tutorBatchLinkRows(uid)).map((l) => (l['batch_id'] ?? '').toString()).toSet().toList();
          rows = ids.isEmpty ? const [] : await supabase.from('batches').select('id, name').inFilter('id', ids);
        }
        return [for (final r in rows) {'id': (r['id'] ?? '').toString(), 'name': (r['name'] as String?)?.trim().isNotEmpty == true ? r['name'] : 'Batch'}]
          ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
      },
      cacheKey: 'report-card-batches:${admin ? 'admin' : 'tutor'}:$uid',
      keys: [admin, uid],
      decode: (j) => [for (final m in j as List) Map<String, dynamic>.from(m as Map)],
    );
    final batchList = batches.data ?? const <Map<String, dynamic>>[];
    final batchId = scope.value == 'batch' ? ((batchList.where((b) => b['id'] == pickedBatch.value).firstOrNull ?? batchList.firstOrNull)?['id'] as String?) : null;
    final scopeReady = scope.value == 'all' || batchId != null;
    final m = month.value;
    final scopeQuery = 'month=${m.month}&year=${m.year}&scope=${scope.value}${batchId != null ? '&batchId=${Uri.encodeQueryComponent(batchId)}' : ''}';

    final roster = useAsyncData<Map<String, dynamic>>(
      () => api<Map<String, dynamic>>('/api/report-cards/roster?$scopeQuery', timeout: const Duration(seconds: 45)),
      cacheKey: 'report-card-roster:$uid:$scopeQuery',
      keys: [uid, scopeQuery],
      enabled: scopeReady,
      decode: (j) => Map<String, dynamic>.from(j as Map),
    );
    // The month's send history (RLS: admin everything, tutors their students). Tolerates a missing table.
    final sends = useAsyncData<List<Map<String, dynamic>>>(
      () async {
        try {
          return await selectAll((from, to) => supabase
              .from('report_card_sends')
              .select('student_id, channel, status, recipient, error, sent_at')
              .eq('month', m.month)
              .eq('year', m.year)
              .order('sent_at', ascending: false)
              .range(from, to));
        } catch (_) {
          return const <Map<String, dynamic>>[];
        }
      },
      cacheKey: 'report-card-sends:$uid:${m.year}-${m.month}',
      keys: [uid, m.month, m.year],
      decode: (j) => [for (final r in j as List) Map<String, dynamic>.from(r as Map)],
    );

    final r = useMemoized<RcRoster?>(() => switch (roster.data) { final d? => RcRoster.fromJson(d), _ => null }, [roster.data]);
    final statuses = useMemoized(
      () => r == null ? const <String, RcStatus>{} : buildRcStatuses(r, sends.data ?? const [], sentHere: sentHere.value),
      [r, sends.data, sentHere.value],
    );
    final counts = useMemoized(() => r == null ? const <RcFilter, int>{} : rcFilterCounts(r.students, statuses), [r, statuses]);
    final visible = useMemoized(() => r == null ? const <RcStudent>[] : filterRcStudents(r.students, statuses, filter.value, query.value), [r, statuses, filter.value, query.value]);

    useEffect(() {
      run.value = null;
      sentHere.value = const {};
      selected.value = const {};
      selecting.value = false;
      return null;
    }, [scopeQuery]);

    Future<void> reload() async {
      await Future.wait([if (scopeReady) roster.refetch(), sends.refetch()]);
    }

    void markWhatsApp(String key) => sentHere.value = {...sentHere.value, key};

    Future<void> emailStudents({required String scopeName, List<String>? ids, bool force = false, required String title}) async {
      haptics.mediumClick();
      stopping.value = false;
      running.value = true;
      run.value = const EmailRun();
      final body = {
        'month': m.month,
        'year': m.year,
        'scope': scopeName,
        'batchId': ?(scopeName == 'batch' ? batchId : null),
        'studentIds': ?ids,
        'channel': 'email',
        if (force) 'force': true,
      };
      try {
        final res = await runEmailChunks(
          // Each call runs up to ~45 s server side (maxDuration 60): outlast it.
          (cursor) => api<Map<String, dynamic>>('/api/report-cards/send', body: {...body, 'cursor': ?cursor}, timeout: const Duration(seconds: 75)),
          onProgress: (p) {
            if (!context.mounted) return;
            waiting.value = null;
            run.value = p;
          },
          onWait: (s) {
            if (context.mounted) waiting.value = s;
          },
          cancelled: () => !context.mounted || stopping.value,
        );
        if (!context.mounted) return;
        if (stopping.value) {
          toast.info('Sending stopped', 'Sent ${res.sent}, skipped ${res.skipped}. Send again to continue — nobody gets a duplicate.');
        } else if (res.stoppedForLimit) {
          toast.info('Gmail daily limit reached', '${res.remaining} left — send again tomorrow to continue.');
        } else if (res.failed > 0) {
          haptics.errorPattern();
          toast.error('${res.failed} email${res.failed == 1 ? '' : 's'} failed', 'Sent ${res.sent}, skipped ${res.skipped}. Open "Email failed" to see why.');
        } else if (res.sent == 0 && res.skipped > 0) {
          toast.info('Nothing new to send', '${res.skipped} already emailed for ${reportMonthLabel(m)}. Use "Send again" on a student to resend.');
        } else {
          haptics.successPattern();
          toast.success(title, 'Sent ${res.sent}${res.skipped > 0 ? ', skipped ${res.skipped} already emailed' : ''}.');
        }
        unawaited(reload());
      } catch (e) {
        if (!context.mounted) return;
        haptics.errorPattern();
        if (reportCardsUnavailable(e)) {
          toast.error('Report cards are not available yet', 'They will work after the next server update.');
        } else if (e is ApiError && e.status == 503) {
          toast.error('Email is not available right now', e.message);
        } else {
          toast.error('Could not send report cards', errorMessage(e));
        }
      } finally {
        if (context.mounted) {
          running.value = false;
          waiting.value = null;
        }
      }
    }

    Future<void> emailAll(RcRoster d) async {
      final pending = d.students.where((s) => !(statuses[s.id]?.emailed ?? false)).length;
      final go = await showEmailConfirm(
        context,
        count: d.students.length,
        alreadyEmailed: d.students.length - pending,
        monthLabel: reportMonthLabel(m),
        allowResend: false,
      );
      if (go == null || !context.mounted) return;
      await emailStudents(scopeName: scope.value, title: 'Report cards emailed');
    }

    Future<void> emailSelected(List<RcStudent> list) async {
      if (list.isEmpty) return;
      final already = list.where((s) => statuses[s.id]?.emailed ?? false).length;
      final go = await showEmailConfirm(context, count: list.length, alreadyEmailed: already, monthLabel: reportMonthLabel(m), allowResend: list.length <= 100);
      if (go == null || !context.mounted) return;
      await emailStudents(scopeName: 'students', ids: [for (final s in list) s.id], force: go.resend, title: 'Report cards emailed');
    }

    Future<ReportCardSummary> summaryFor(RcStudent s) async {
      final key = '${m.year}-${m.month}|${s.id}';
      final hit = summaries[key];
      if (hit != null) return hit;
      final j = await api<Map<String, dynamic>>(
        '/api/report-cards/pdf?studentId=${Uri.encodeQueryComponent(s.id)}&month=${m.month}&year=${m.year}&format=json',
        timeout: const Duration(seconds: 60),
      );
      return summaries[key] = ReportCardSummary.fromJson(j);
    }

    RcContext ctx(RcRoster d) => RcContext(
          month: m,
          admin: admin,
          uid: uid,
          tracking: d.tracking,
          summaryFor: summaryFor,
          emailOne: (s, {bool force = false}) => emailStudents(scopeName: 'students', ids: [s.id], force: force, title: 'Report card emailed'),
          markWhatsApp: markWhatsApp,
          reload: reload,
        );

    void openStudent(RcStudent s, RcRoster d) {
      haptics.lightClick();
      showAppSheet<void>(
        context,
        title: s.name,
        subtitle: '${reportMonthLabel(m)} report card',
        builder: (_) => StudentReportSheet(student: s, targets: d.targets[s.id] ?? const [], status: statuses[s.id] ?? const RcStatus(), ctx: ctx(d), busy: running.value),
      );
    }

    void toggle(String id) {
      haptics.selection();
      final next = {...selected.value};
      if (!next.remove(id)) next.add(id);
      selected.value = next;
      if (next.isEmpty) selecting.value = false;
    }

    void startSelect([String? id]) {
      haptics.mediumClick();
      selecting.value = true;
      if (id != null) selected.value = {...selected.value, id};
    }

    void stopSelect() {
      selecting.value = false;
      selected.value = const {};
    }

    final green = isDark ? Palette.green[400]! : Palette.green[600]!;
    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final rose = isDark ? Palette.rose[400]! : Palette.rose[600]!;
    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;

    Widget monthStrip() => SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: months.length,
            separatorBuilder: (_, _) => const SizedBox(width: Spacing.sm),
            itemBuilder: (_, i) {
              final x = months[i];
              return AppChip(
                label: i == 0 ? '${reportMonthShort(x)} · so far' : reportMonthShort(x),
                selected: x == m,
                onTap: () {
                  if (running.value || x == m) return;
                  haptics.selection();
                  month.value = x;
                },
              );
            },
          ),
        );

    Widget batchPicker() {
      if (batches.error != null && batches.data == null) return ErrorState(error: batches.error, onRetry: batches.refetch);
      if (batches.loading && batches.data == null) return const Skeleton(height: 48, radius: Radii.lg);
      if (batchList.isEmpty) {
        return AppText(admin ? 'No active batches to choose from.' : 'You are not assigned to any batch yet. Ask an admin to add you to one.', variant: TextVariant.caption, tone: TextTone.muted);
      }
      return AppSelect<String>(
        label: 'Batch',
        value: batchId,
        disabled: running.value,
        searchable: batchList.length > 8,
        options: [for (final b in batchList) SelectOption(value: b['id'] as String, label: b['name'] as String)],
        onChanged: (v) {
          haptics.selection();
          pickedBatch.value = v;
        },
      );
    }

    Widget ring(String label, int done, int total, Color color, IconData icon) {
      final v = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
      return Expanded(
        child: Column(
          spacing: 6,
          children: [
            SizedBox(
              width: 64,
              height: 64,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox.expand(child: CircularProgressIndicator(value: v, strokeWidth: 6, color: color, backgroundColor: c.muted, strokeCap: StrokeCap.round)),
                  Icon(icon, size: 20, color: color),
                ],
              ),
            ),
            FittedBox(fit: BoxFit.scaleDown, child: AppText('$done/$total', variant: TextVariant.heading, style: _tabular, maxLines: 1)),
            AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, textAlign: TextAlign.center),
          ],
        ),
      );
    }

    Widget overview(RcRoster d) {
      final n = d.students.length;
      final emailed = d.students.where((s) => statuses[s.id]?.emailed ?? false).length;
      final waStudents = d.students.where((s) => (statuses[s.id]?.waTotal ?? 0) > 0).length;
      final waDone = d.students.where((s) => statuses[s.id]?.waDone ?? false).length;
      final reached = d.students.where((s) => !(statuses[s.id]?.untouched ?? true)).length;
      final left = n - emailed;
      final p = run.value;
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            CardHeader(title: '${reportMonthLabel(m)} delivery', subtitle: '$n student${n == 1 ? '' : 's'} · PDF to student + linked parents'),
            Row(children: [
              ring('Families reached', reached, n, indigo, LucideIcons.users),
              ring('Emailed', emailed, n, c.primary, LucideIcons.mail),
              ring('WhatsApp done', waDone, waStudents, green, LucideIcons.messageCircle),
            ]),
            if (!running.value)
              Row(spacing: Spacing.sm, children: [
                Expanded(
                  child: AppButton(
                    title: left <= 0 ? 'All emailed' : (emailed == 0 ? 'Email all $n' : 'Email remaining $left'),
                    icon: const Icon(LucideIcons.send, size: 18),
                    disabled: left <= 0,
                    onPressed: () => emailAll(d),
                  ),
                ),
                AppButton(
                  title: 'WhatsApp',
                  variant: ButtonVariant.outline,
                  icon: Icon(LucideIcons.messageCircle, size: 18, color: green),
                  disabled: d.queue == 0,
                  onPressed: () => openWhatsAppQueue(context, students: d.students, targets: d.targets, statuses: statuses, ctx: ctx(d)),
                ),
              ])
            else
              AppButton(
                title: stopping.value ? 'Stopping after this batch…' : 'Cancel sending',
                variant: ButtonVariant.outline,
                fullWidth: true,
                disabled: stopping.value,
                onPressed: () => stopping.value = true,
              ),
            if (p != null) ...[
              Semantics(
                label: 'Report cards processed',
                value: '${p.done} of ${p.total}',
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.sm),
                  child: LinearProgressIndicator(
                    value: p.total == 0 ? (running.value ? null : 1) : (p.done / p.total).clamp(0.0, 1.0),
                    minHeight: 8,
                    backgroundColor: c.muted,
                    color: indigo,
                  ),
                ),
              ),
              AppText(
                waiting.value != null ? 'Another send is in progress · retrying in ${waiting.value}s…' : 'Processed ${p.done} / ${p.total}${running.value ? '…' : ''} · sent ${p.sent} · skipped ${p.skipped} · failed ${p.failed}',
                variant: TextVariant.caption,
                tone: TextTone.muted,
                style: _tabular,
              ),
              if (p.stoppedForLimit)
                AppText("Gmail's daily sending limit was reached with ${p.remaining} left. Send again tomorrow to finish — nobody gets a duplicate.", variant: TextVariant.caption, color: amber),
              for (final f in p.failures.take(4)) AppText(f, variant: TextVariant.caption, color: rose),
              if (p.failures.length > 4) AppText('+${p.failures.length - 4} more failed', variant: TextVariant.caption, tone: TextTone.muted),
            ],
            if (!d.tracking) const AppText('Send history is not saved until the next server update.', variant: TextVariant.small, tone: TextTone.muted),
          ],
        ),
      );
    }

    Widget toolbar(RcRoster d) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Row(spacing: Spacing.sm, children: [
              Expanded(
                child: AppInput(
                  value: query.value,
                  placeholder: 'Search students',
                  minHeight: 44,
                  left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
                  onChanged: (v) => query.value = v,
                  textInputAction: TextInputAction.search,
                ),
              ),
              AppButton(
                title: selecting.value ? 'Done' : 'Select',
                size: ButtonSize.sm,
                variant: selecting.value ? ButtonVariant.primary : ButtonVariant.outline,
                icon: Icon(selecting.value ? LucideIcons.check : LucideIcons.listChecks, size: 16),
                onPressed: () => selecting.value ? stopSelect() : startSelect(),
              ),
            ]),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final f in RcFilter.values)
                    if (f == RcFilter.all || (counts[f] ?? 0) > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: Spacing.sm),
                        child: AppChip(
                          label: '${rcFilterLabels[f]} ${counts[f] ?? 0}',
                          selected: filter.value == f,
                          color: f == RcFilter.failed ? rose : null,
                          onTap: () {
                            haptics.selection();
                            filter.value = f;
                          },
                        ),
                      ),
                ],
              ),
            ),
          ],
        );

    Widget statusPills(RcStatus st) => Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            if (st.emailed)
              AppBadge(label: 'Emailed', tone: BadgeTone.success, icon: Icon(LucideIcons.mailCheck, size: 12, color: green))
            else if (st.emailProblem != null)
              AppBadge(label: 'Email failed', tone: BadgeTone.destructive, icon: Icon(LucideIcons.mailX, size: 12, color: rose))
            else
              const AppBadge(label: 'Not emailed', tone: BadgeTone.neutral),
            if (st.waTotal == 0)
              const AppBadge(label: 'No phone', tone: BadgeTone.warning)
            else if (st.waDone)
              AppBadge(label: 'WhatsApp ✓', tone: BadgeTone.success, icon: Icon(LucideIcons.messageCircle, size: 12, color: green))
            else
              AppBadge(label: 'WhatsApp ${st.waSent}/${st.waTotal}', tone: st.waSent > 0 ? BadgeTone.info : BadgeTone.neutral),
          ],
        );

    Widget studentRow(RcStudent s, RcRoster d) {
      final st = statuses[s.id] ?? const RcStatus();
      return ValueListenableBuilder<Set<String>>(
        valueListenable: selected,
        builder: (_, sel, _) {
          final on = sel.contains(s.id);
          return AppCard(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm + 2),
            borderColor: on ? c.primary : null,
            onTap: () => selecting.value ? toggle(s.id) : openStudent(s, d),
            onLongPress: () => selecting.value ? toggle(s.id) : startSelect(s.id),
            child: Row(
              spacing: Spacing.md,
              children: [
                if (selecting.value) CheckMark(checked: on) else Avatar(name: s.name, size: 40),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      AppText(s.name, variant: TextVariant.label, maxLines: 1),
                      statusPills(st),
                    ],
                  ),
                ),
                if (!selecting.value)
                  AppIconButton(
                    label: 'Open report card of ${s.name}',
                    icon: Icon(LucideIcons.fileText, size: 20, color: indigo),
                    onPressed: () => openReportPdf(context, student: s, ctx: ctx(d)),
                  ),
              ],
            ),
          );
        },
      );
    }

    final header = Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          monthStrip(),
          Segmented<String>(
            value: scope.value,
            options: [SegmentOption(value: 'all', label: admin ? 'All students' : 'All my students'), const SegmentOption(value: 'batch', label: 'One batch')],
            onChanged: (s) {
              if (running.value || s == scope.value) return;
              haptics.selection();
              scope.value = s;
            },
          ),
          if (scope.value == 'batch') batchPicker(),
          if (r != null && r.students.isNotEmpty) ...[
            overview(r),
            toolbar(r),
          ],
        ],
      ),
    );

    final Widget? state = !scopeReady
        ? null
        : roster.loading && r == null
            ? const SkeletonList(count: 5)
            : reportCardsUnavailable(roster.error) && r == null
                ? EmptyState(
                    title: 'Report cards are not available yet',
                    description: 'They will appear here after the next server update.',
                    icon: Icon(LucideIcons.fileText, size: 26, color: c.mutedForeground),
                    action: roster.refetch,
                    actionLabel: 'Try again',
                  )
                : roster.error != null && r == null
                    ? ErrorState(error: roster.error, onRetry: roster.refetch)
                    : r == null || r.students.isEmpty
                        ? EmptyState(
                            title: 'No students',
                            description: scope.value == 'batch'
                                ? 'This batch has no active students. Pick another batch or switch to all students.'
                                : 'Report cards are made for students with an active enrollment. Enroll students in a batch to see them here.',
                            icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
                            action: scope.value == 'batch' ? () => scope.value = 'all' : roster.refetch,
                            actionLabel: scope.value == 'batch' ? (admin ? 'Show all students' : 'Show all my students') : 'Refresh',
                          )
                        : visible.isEmpty
                            ? EmptyState(
                                title: 'Nobody here',
                                description: query.value.trim().isNotEmpty ? 'No student matches "${query.value.trim()}".' : 'No student is in "${rcFilterLabels[filter.value]}".',
                                icon: Icon(LucideIcons.funnel, size: 26, color: c.mutedForeground),
                                action: () {
                                  filter.value = RcFilter.all;
                                  query.value = '';
                                },
                                actionLabel: 'Show everyone',
                              )
                            : null;
    final students = state == null ? visible : const <RcStudent>[];

    Widget? bulkBar() {
      if (!selecting.value || r == null) return null;
      return ValueListenableBuilder<Set<String>>(
        valueListenable: selected,
        builder: (_, sel, _) {
          final list = r.students.where((s) => sel.contains(s.id)).toList();
          final allVisible = visible.isNotEmpty && visible.every((s) => sel.contains(s.id));
          return SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.sm, Spacing.md, Spacing.sm),
              decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: Spacing.sm,
                children: [
                  Row(children: [
                    Expanded(child: AppText('${list.length} selected', variant: TextVariant.label, style: _tabular)),
                    AppButton(
                      title: allVisible ? 'Clear' : 'Select ${visible.length}',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.ghost,
                      onPressed: () {
                        haptics.selection();
                        selected.value = allVisible ? const {} : {...sel, for (final s in visible) s.id};
                      },
                    ),
                  ]),
                  Row(spacing: Spacing.sm, children: [
                    Expanded(
                      child: AppButton(
                        title: 'Email',
                        size: ButtonSize.sm,
                        icon: const Icon(LucideIcons.mail, size: 16),
                        disabled: list.isEmpty || running.value,
                        onPressed: () => emailSelected(list),
                      ),
                    ),
                    Expanded(
                      child: AppButton(
                        title: 'WhatsApp',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.success,
                        icon: const Icon(LucideIcons.messageCircle, size: 16),
                        disabled: list.isEmpty,
                        onPressed: () => openWhatsAppQueue(context, students: list, targets: r.targets, statuses: statuses, ctx: ctx(r)),
                      ),
                    ),
                    Expanded(
                      child: AppButton(
                        title: 'PDFs',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        icon: const Icon(LucideIcons.download, size: 16),
                        disabled: list.isEmpty,
                        onPressed: () => shareReportPdfs(context, ref, students: list, ctx: ctx(r)),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          );
        },
      );
    }

    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return PopScope(
      canPop: !selecting.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selecting.value) stopSelect();
      },
      child: Scaffold(
        appBar: stackAppBar(context, ref, 'Report Cards', actions: [
          AppIconButton(
            label: 'Draft teacher remarks with AI',
            icon: Icon(LucideIcons.sparkles, size: 20, color: c.foreground),
            onPressed: () {
              haptics.lightClick();
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AiRemarksScreen(batchId: batchId, month: m.month, year: m.year)));
            },
          ),
          AppIconButton(
            label: 'Refresh',
            icon: Icon(LucideIcons.refreshCw, size: 20, color: c.foreground),
            onPressed: () {
              haptics.lightClick();
              unawaited(Future.wait([batches.refresh(), if (scopeReady) roster.refresh(), sends.refresh()]));
            },
          ),
        ]),
        bottomNavigationBar: bulkBar(),
        body: AppScreen(
          scroll: false,
          padded: false,
          child: RefreshIndicator(
            onRefresh: () async {
              await Future.wait([batches.refresh(), if (scopeReady) roster.refresh(), sends.refresh()]);
            },
            color: c.primary,
            backgroundColor: c.card,
            child: ListView.builder(
              padding: EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, top: Spacing.lg, bottom: Spacing.xxl + (selecting.value ? 0 : safeBottom)),
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
              addAutomaticKeepAlives: false,
              itemCount: 1 + (state != null ? 1 : students.length),
              itemBuilder: (context, i) {
                if (i == 0) return header;
                if (state != null) return state;
                return Padding(padding: const EdgeInsets.only(bottom: Spacing.sm), child: studentRow(students[i - 1], r!));
              },
            ),
          ),
        ),
      ),
    );
  }
}
