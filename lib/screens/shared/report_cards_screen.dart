import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show getISTDateParts, monthNames;
import '../../lib/device_tier.dart';
import '../../lib/files.dart';
import '../../lib/haptics.dart';
import '../../lib/my_batches.dart';
import '../../lib/whatsapp.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Monthly report cards for tutors and admins (web `components/shared/report-cards/ReportCardsClient.tsx`).
/// The server builds/emails the PDFs (`/api/report-cards/{roster,send,pdf}`); this screen picks month + scope,
/// drives the chunked email run and hands WhatsApp messages (with the teacher's one-line note) to WhatsApp.

typedef ReportMonth = ({int month, int year});

/// The current IST month and the [count]-1 before it, newest first, so a future month can never be picked.
/// Index 1 (last month) is the default: a report card covers a finished month.
List<ReportMonth> recentReportMonths(DateTime now, {int count = 12}) {
  final p = getISTDateParts(now);
  return [
    for (var i = 0; i < count; i++) (month: (p.month - 1 - i) % 12 + 1, year: p.year + ((p.month - 1 - i) / 12).floor()),
  ];
}

String reportMonthLabel(ReportMonth m) => '${monthNames[m.month - 1]} ${m.year}';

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
        link: (j['link'] ?? '').toString(),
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
String _num(num v) => v == v.truncate() ? v.toInt().toString() : v.toStringAsFixed(1);

/// Prefilled WhatsApp text (web `reportCardWhatsAppMessage`) plus the teacher's optional one-line [note],
/// which lives only in this message.
String reportCardWhatsAppMessage({required String relation, required String contactName, required ReportCardSummary s, String note = '', String noteLabel = "Tutor's note"}) {
  final line = note.replaceAll(RegExp(r'\s+'), ' ').trim();
  final late = s.lateCount ?? 0;
  return [
    '${relation == 'Student' ? 'Hi' : 'Dear'} $contactName,',
    '',
    'Monthly report card of ${s.studentName} for ${s.monthLabel}:',
    '• Attendance: ${s.attendancePercent == null ? '-' : '${_num(s.attendancePercent!)}%'}',
    if (late > 0) '• Late arrivals: $late${s.lateMinutes == null ? '' : ' (${_num(s.lateMinutes!)} min total)'}',
    '• Average score: ${s.averagePercent == null ? '-' : '${_num(s.averagePercent!)}% (Grade ${s.grade})'}',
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
bool _unavailable(Object? e) => e is ApiError && (e.status == 404 || (e.body is Map && (e.body as Map)['code'] == 'unavailable'));

class _Student {
  final String id, name;
  const _Student(this.id, this.name);
}

class _Target {
  final String studentId, phone, contactName, relation;
  final bool sent;
  const _Target({required this.studentId, required this.phone, required this.contactName, required this.relation, required this.sent});
  String get key => '$studentId|$phone';
}

class _Roster {
  final List<_Student> students;
  final Map<String, List<_Target>> targets;
  final int queue, emailed;
  final bool tracking;
  const _Roster(this.students, this.targets, this.queue, this.emailed, this.tracking);

  factory _Roster.fromJson(Map<String, dynamic> j) {
    final students = [
      for (final s in (j['students'] as List?) ?? const [])
        if (s is Map) _Student((s['id'] ?? '').toString(), (s['name'] as String?)?.trim().isNotEmpty == true ? s['name'] as String : 'Student'),
    ];
    final targets = <String, List<_Target>>{};
    var queue = 0;
    for (final w in (j['whatsapp'] as List?) ?? const []) {
      if (w is! Map) continue;
      final t = _Target(
        studentId: (w['studentId'] ?? '').toString(),
        phone: (w['phone'] ?? '').toString(),
        contactName: (w['contactName'] as String?)?.trim().isNotEmpty == true ? w['contactName'] as String : ((w['studentName'] as String?) ?? 'Student'),
        relation: (w['relation'] as String?)?.isNotEmpty == true ? w['relation'] as String : 'Parent',
        sent: w['sent'] == true,
      );
      (targets[t.studentId] ??= []).add(t);
      queue++;
    }
    return _Roster(students, targets, queue, (j['emailed'] as num?)?.toInt() ?? 0, j['tracking'] != false);
  }
}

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
    final running = useState(false);
    final stopping = useState(false);
    final run = useState<EmailRun?>(null);
    final waiting = useState<int?>(null);
    // WhatsApp hand-offs made here (optimistic); rows listen to it so one send does not rebuild the list.
    final sentHere = useMemoized(() => ValueNotifier<Set<String>>(const {}));
    useEffect(() => sentHere.dispose, [sentHere]);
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
      () => api<Map<String, dynamic>>('/api/report-cards/roster?$scopeQuery'),
      cacheKey: 'report-card-roster:$uid:$scopeQuery',
      keys: [uid, scopeQuery],
      enabled: scopeReady,
      decode: (j) => Map<String, dynamic>.from(j as Map),
    );
    final r = useMemoized(() => roster.data == null ? null : _Roster.fromJson(roster.data!), [roster.data]);

    useEffect(() {
      run.value = null;
      sentHere.value = const {};
      return null;
    }, [scopeQuery]);

    Future<void> emailAll(_Roster d) async {
      final n = d.students.length;
      final ok = await confirm(
        context,
        'Email the ${reportMonthLabel(m)} report card to $n student${n == 1 ? '' : 's'} and their linked parents? Students already emailed for this month are skipped.',
        title: 'Send report cards',
        confirmLabel: 'Send',
      );
      if (!ok || !context.mounted) return;
      haptics.mediumClick();
      stopping.value = false;
      running.value = true;
      run.value = const EmailRun();
      final body = {'month': m.month, 'year': m.year, 'scope': scope.value, 'batchId': ?batchId, 'channel': 'email'};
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
          toast.error('${res.failed} report card${res.failed == 1 ? '' : 's'} failed', 'Sent ${res.sent}, skipped ${res.skipped}.');
        } else {
          haptics.successPattern();
          toast.success('Report cards sent', 'Sent ${res.sent}, skipped ${res.skipped}.');
        }
        unawaited(roster.refetch());
      } catch (e) {
        if (!context.mounted) return;
        haptics.errorPattern();
        if (_unavailable(e)) {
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

    void openSheet(_Student s, _Roster d) {
      haptics.lightClick();
      showAppSheet<void>(
        context,
        title: s.name,
        subtitle: '${reportMonthLabel(m)} report card',
        builder: (_) => _ReportSheet(student: s, month: m, targets: d.targets[s.id] ?? const [], sentHere: sentHere, cache: summaries, tracking: d.tracking, uid: uid, admin: admin),
      );
    }

    final green = isDark ? Palette.green[400]! : Palette.green[600]!;
    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;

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

    Widget stats(_Roster d) => StatGrid(
          children: [
            StatTile(label: 'Students', value: d.students.length, icon: Icon(LucideIcons.users, size: 18, color: indigo), color: indigo),
            StatTile(label: 'Emailed this month', value: d.tracking ? d.emailed : '—', icon: Icon(LucideIcons.mail, size: 18, color: c.primary), sub: d.tracking ? null : 'Not tracked yet'),
            ValueListenableBuilder<Set<String>>(
              valueListenable: sentHere,
              builder: (_, here, _) {
                var sent = 0;
                for (final list in d.targets.values) {
                  sent += list.where((t) => t.sent || here.contains(t.key)).length;
                }
                return StatTile(label: 'WhatsApp sent', value: '$sent/${d.queue}', icon: Icon(LucideIcons.messageCircle, size: 18, color: green), color: green);
              },
            ),
          ],
        );

    Widget count(String label, int v, Color color) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(Spacing.sm),
            decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
            child: Column(children: [
              AppText('$v', variant: TextVariant.heading, color: color, style: _tabular, maxLines: 1),
              AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
            ]),
          ),
        );

    Widget emailCard(_Roster d) {
      final n = d.students.length;
      final left = n - d.emailed;
      final allDone = d.tracking && d.emailed > 0 && left <= 0;
      final label = !d.tracking || d.emailed == 0 ? 'Email $n report card${n == 1 ? '' : 's'}' : left > 0 ? 'Email the remaining $left' : 'All emailed';
      final p = run.value;
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            CardHeader(title: 'Email report cards', subtitle: 'PDF to each student and their linked parents · ${reportMonthLabel(m)}'),
            AppText(
              d.tracking
                  ? '${d.emailed} of $n already emailed for ${reportMonthLabel(m)}. Already-emailed students are skipped, so sending again only reaches the rest.'
                  : 'Send history is not available until the next server update.',
              variant: TextVariant.caption,
              tone: TextTone.muted,
            ),
            if (!running.value)
              AppButton(title: label, icon: const Icon(LucideIcons.mail, size: 18), fullWidth: true, disabled: allDone, onPressed: () => emailAll(d))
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
                waiting.value != null ? 'Another send is in progress · retrying in ${waiting.value}s…' : 'Sent ${p.done} / ${p.total}${running.value ? '…' : ''}',
                variant: TextVariant.caption,
                tone: TextTone.muted,
                style: _tabular,
              ),
              Row(spacing: Spacing.sm, children: [
                count('Sent', p.sent, green),
                count('Skipped', p.skipped, c.mutedForeground),
                count('Failed', p.failed, isDark ? Palette.rose[400]! : Palette.rose[600]!),
              ]),
              if (p.stoppedForLimit)
                AppText("Gmail's daily sending limit was reached with ${p.remaining} left. Send again tomorrow to finish — nobody gets a duplicate.", variant: TextVariant.caption, color: isDark ? Palette.amber[400] : Palette.amber[700]),
              for (final f in p.failures.take(5)) AppText(f, variant: TextVariant.caption, color: isDark ? Palette.rose[400] : Palette.rose[600]),
              if (p.failures.length > 5) AppText('+${p.failures.length - 5} more failed', variant: TextVariant.caption, tone: TextTone.muted),
            ],
          ],
        ),
      );
    }

    Widget studentRow(_Student s, _Roster d) {
      final targets = d.targets[s.id] ?? const <_Target>[];
      return ValueListenableBuilder<Set<String>>(
        valueListenable: sentHere,
        builder: (_, here, _) {
          final sent = targets.where((t) => t.sent || here.contains(t.key)).length;
          return ListRow(
            title: s.name,
            subtitle: targets.isEmpty ? 'No WhatsApp number on file' : targets.map((t) => t.relation).join(' · '),
            badge: targets.isEmpty || sent == 0
                ? null
                : sent == targets.length
                    ? AppBadge(label: 'WhatsApp sent', tone: BadgeTone.success, icon: Icon(LucideIcons.circleCheck, size: 12, color: green))
                    : AppBadge(label: '$sent/${targets.length} sent', tone: BadgeTone.info),
            right: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIconButton(label: 'Preview report card of ${s.name}', icon: Icon(LucideIcons.fileText, size: 18, color: indigo), onPressed: () => openSheet(s, d)),
                if (targets.isNotEmpty) AppIconButton(label: 'Send report card of ${s.name} on WhatsApp', icon: Icon(LucideIcons.send, size: 18, color: green), onPressed: () => openSheet(s, d)),
              ],
            ),
            chevron: false,
            onTap: () => openSheet(s, d),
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
          AppSelect<ReportMonth>(
            label: 'Month',
            value: m,
            disabled: running.value,
            options: [for (final x in months) SelectOption(value: x, label: reportMonthLabel(x))],
            onChanged: (x) {
              haptics.selection();
              month.value = x;
            },
          ),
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
            stats(r),
            emailCard(r),
            SectionHeader(title: 'Students', subtitle: 'Preview a report card, or send it on WhatsApp with your note', margin: EdgeInsets.zero),
          ],
        ],
      ),
    );

    final Widget? state = !scopeReady
        ? null
        : roster.loading && r == null
            ? const SkeletonList(count: 5)
            : _unavailable(roster.error) && r == null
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
                        : null;
    final students = state == null ? (r?.students ?? const <_Student>[]) : const <_Student>[];

    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Report Cards'),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: RefreshIndicator(
          onRefresh: () async {
            await Future.wait([batches.refresh(), if (scopeReady) roster.refresh()]);
          },
          color: c.primary,
          backgroundColor: c.card,
          child: ListView.builder(
            padding: EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, top: Spacing.lg, bottom: Spacing.xxl + safeBottom),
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
    );
  }
}

/// Best effort, like the web: the roster flags this number as messaged next time. A missing table/RLS policy
/// only means the flag stays on this device for now.
Future<void> _recordWhatsAppSend(String studentId, ReportMonth m, String phone, String uid) async {
  try {
    await supabase.from('report_card_sends').insert({'student_id': studentId, 'month': m.month, 'year': m.year, 'channel': 'whatsapp', 'status': 'sent', 'recipient': phone, 'sent_by': uid});
  } catch (_) {}
}

/// Preview + WhatsApp hand-off for one student: the month's numbers, the PDF, the teacher's note and one send
/// button per parent/student phone.
class _ReportSheet extends HookConsumerWidget {
  final _Student student;
  final ReportMonth month;
  final List<_Target> targets;
  final ValueNotifier<Set<String>> sentHere;
  final Map<String, ReportCardSummary> cache;
  final bool tracking, admin;
  final String uid;
  const _ReportSheet({required this.student, required this.month, required this.targets, required this.sentHere, required this.cache, required this.tracking, required this.uid, required this.admin});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final attempt = useState(0);
    final key = '${month.year}-${month.month}|${student.id}';
    final future = useMemoized(() async {
      final hit = cache[key];
      if (hit != null) return hit;
      final j = await api<Map<String, dynamic>>(
        '/api/report-cards/pdf?studentId=${Uri.encodeQueryComponent(student.id)}&month=${month.month}&year=${month.year}&format=json',
        timeout: const Duration(seconds: 60),
      );
      return cache[key] = ReportCardSummary.fromJson(j);
    }, [attempt.value]);
    final snap = useFuture(future, initialData: cache[key]);
    final note = useState('');
    final busy = useState<String?>(null);
    final green = isDark ? Palette.green[400]! : Palette.green[600]!;
    final s = snap.data;

    if (s == null && snap.hasError) {
      return ErrorState(error: _unavailable(snap.error) ? 'Report cards are not available yet.' : snap.error, onRetry: () => attempt.value++);
    }
    if (s == null) return const SkeletonCard(lines: 5);

    Future<void> send(_Target t) async {
      if (busy.value != null) return;
      final was = t.sent || sentHere.value.contains(t.key);
      busy.value = t.key;
      if (!was) sentHere.value = {...sentHere.value, t.key};
      final ok = await openWhatsApp(
        t.phone,
        reportCardWhatsAppMessage(relation: t.relation, contactName: t.contactName, s: s, note: note.value, noteLabel: admin ? 'Note' : "Tutor's note"),
      );
      if (context.mounted) busy.value = null;
      if (!ok) {
        if (!was) sentHere.value = {...sentHere.value}..remove(t.key);
        haptics.errorPattern();
        toast.error('Could not open WhatsApp', 'Check the number ${t.phone}.');
        return;
      }
      haptics.successPattern();
      if (!was && tracking) unawaited(_recordWhatsAppSend(t.studentId, month, t.phone, uid));
    }

    Widget figure(String label, String value) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText(value, variant: TextVariant.heading, style: _tabular, maxLines: 1)),
              AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
            ],
          ),
        );
    final late = s.lateCount ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // Rows, not a fixed-aspect grid: figures grow with text scale instead of overflowing.
        Row(spacing: Spacing.sm, children: [
          Expanded(child: figure(late > 0 ? 'Attendance · $late late' : 'Attendance', s.attendancePercent == null ? '—' : '${_num(s.attendancePercent!)}%')),
          Expanded(child: figure('Average', s.averagePercent == null ? '—' : '${_num(s.averagePercent!)}%')),
        ]),
        Row(spacing: Spacing.sm, children: [
          Expanded(child: figure('Grade', s.grade)),
          Expanded(child: figure('Fee', s.feeStatus)),
        ]),
        if (s.summary.trim().isNotEmpty) AppText(s.summary.trim(), variant: TextVariant.body),
        AppButton(
          title: 'Open PDF',
          icon: const Icon(LucideIcons.fileText, size: 18),
          variant: ButtonVariant.outline,
          fullWidth: true,
          onPressed: s.link.isEmpty ? null : () => openExternal(s.link, context: context),
        ),
        AppInput(
          label: 'Your note (optional)',
          placeholder: 'One line for the family, e.g. Great progress in algebra!',
          value: note.value,
          onChanged: (v) => note.value = v,
          maxLength: 140,
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.sentences,
          hint: 'Added to the WhatsApp message only.',
        ),
        if (targets.isEmpty)
          const AppText('No parent or student phone number on file for WhatsApp.', variant: TextVariant.caption, tone: TextTone.muted)
        else
          for (final t in targets)
            ValueListenableBuilder<Set<String>>(
              valueListenable: sentHere,
              builder: (_, here, _) {
                final sent = t.sent || here.contains(t.key);
                final valid = toWhatsAppNumber(t.phone) != null;
                return ListRow(
                  title: '${t.contactName} · ${t.relation}',
                  subtitle: valid ? t.phone : '${t.phone} · invalid number',
                  badge: sent ? AppBadge(label: 'Sent', tone: BadgeTone.success, icon: Icon(LucideIcons.circleCheck, size: 12, color: green)) : null,
                  right: busy.value == t.key
                      ? const SizedBox(width: kTouchTarget, height: kTouchTarget, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
                      : AppIconButton(
                          label: '${sent ? 'Send again' : 'Send'} to ${t.contactName} on WhatsApp',
                          icon: Icon(sent ? LucideIcons.rotateCcw : LucideIcons.send, size: 18, color: valid ? green : c.mutedForeground),
                          onPressed: valid && busy.value == null ? () => send(t) : null,
                        ),
                  chevron: false,
                );
              },
            ),
        if (!tracking) const AppText('Sends are not saved until the next server update.', variant: TextVariant.small, tone: TextTone.muted),
      ],
    );
  }
}
