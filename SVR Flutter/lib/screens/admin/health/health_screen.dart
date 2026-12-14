import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../core/api.dart';
import '../../../core/env.dart';
import '../../../core/supabase.dart';
import '../../../lib/confirm.dart';
import '../../../lib/haptics.dart';
import '../../../lib/offline_queue.dart';
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../../shared/report_cards/report_card_models.dart' show fixReportCardLink;
import '../components/paged_select.dart' show idChunks, selectAll;
import 'health_scan.dart';

/// Admin › System Health: scans the centre's data for problems, runs safe repairs with one tap ("Auto-fix"),
/// checks the server, and lists every crash / error / problem report sent from the app.

class _Check {
  final String label, detail;
  final bool? ok; // null = unknown / not set up
  final String? hint;
  const _Check(this.label, this.detail, this.ok, [this.hint]);
}

class _ScanResult {
  final List<HealthIssue> issues;
  final List<Map<String, dynamic>> errors;
  final bool errorsReady;
  final List<_Check> checks;
  final DateTime at;
  const _ScanResult(this.issues, this.errors, this.errorsReady, this.checks, this.at);
}

const _missingTable = ['42P01', '42501', 'PGRST205', 'PGRST202', '42883', 'PGRST301'];
bool _isMissing(Object e) {
  final s = e.toString().toLowerCase();
  return _missingTable.any((c) => s.contains(c.toLowerCase())) ||
      s.contains('does not exist') ||
      s.contains('permission denied');
}

Future<List<Map<String, dynamic>>> _safeAll(String table, String cols, {Object? Function(dynamic q)? where}) async {
  try {
    return await selectAll((from, to) {
      dynamic q = supabase.from(table).select(cols);
      if (where != null) q = where(q);
      return q.range(from, to);
    });
  } catch (e) {
    if (_isMissing(e)) return const [];
    rethrow;
  }
}

Future<_ScanResult> _scan() async {
  final now = DateTime.now();
  final monthStart = DateTime(now.year, now.month, 1);
  final prev = DateTime(now.year, now.month - 1, 1);
  final results = await Future.wait<List<Map<String, dynamic>>>([
    _safeAll('profiles', 'id, full_name, email, role, is_active, phone, father_phone, mother_phone, is_suspended, suspension_ends_at'),
    _safeAll('enrollments', 'id, student_id, batch_id, is_active, enrolled_at', where: (q) => q.eq('is_active', true)),
    _safeAll('batches', 'id, name, is_active'),
    _safeAll('batch_tutors', 'id, batch_id, tutor_id'),
    _safeAll('parent_student', 'id, parent_id, student_id'),
    _safeAll('payments', 'id, student_id, status, month, year, amount, created_at', where: (q) => q.eq('status', 'pending')),
    _safeAll('payments', 'id, student_id, status, month, year', where: (q) => q.gte('created_at', DateTime(now.year - 1, 1, 1).toIso8601String())),
    // This month's and last month's sends: report cards for a month go out early the next month.
    _safeAll('report_card_sends', 'student_id, channel, status, error, month, year', where: (q) => q.gte('sent_at', prev.toIso8601String())),
    _safeAll('cron_runs', 'job, period, locked_until, started_at, finished_at, runs'),
  ]);
  var errorsReady = true;
  var errors = const <Map<String, dynamic>>[];
  try {
    errors = await supabase
        .from('app_error_reports')
        .select('id, fingerprint, kind, message, stack, route, context, app_version, platform, device, user_role, occurrences, users_affected, first_seen, last_seen, status')
        .eq('status', 'open')
        .order('last_seen', ascending: false)
        .limit(200);
  } catch (e) {
    if (_isMissing(e)) {
      errorsReady = false;
    } else {
      rethrow;
    }
  }
  final queue = (await getQueuedEntries()).length;
  // Report-card sends: keep only the latest month that has any rows, so last month's failures that were
  // fixed this month don't linger.
  final sends = results[7];
  final latest = sends.fold<int>(0, (m, r) => ((r['year'] as num? ?? 0).toInt() * 12 + (r['month'] as num? ?? 0).toInt()).clamp(m, 1 << 30));
  final latestSends = [for (final r in sends) if ((r['year'] as num? ?? 0).toInt() * 12 + (r['month'] as num? ?? 0).toInt() == latest) r];

  final snap = HealthSnapshot(
    profiles: results[0],
    enrollments: results[1],
    batches: results[2],
    batchTutors: results[3],
    parentLinks: results[4],
    pendingPayments: results[5],
    payments: results[6],
    reportSends: latestSends,
    cronRuns: results[8],
    errors: errors,
    offlineQueue: queue,
  );
  final issues = scanHealth(snap, now);
  final checks = await _systemChecks(snap, errorsReady, monthStart);
  return _ScanResult(issues, errors, errorsReady, checks, now);
}

Future<List<_Check>> _systemChecks(HealthSnapshot snap, bool errorsReady, DateTime monthStart) async {
  final checks = <_Check>[];
  // 1. Server reachable + latency.
  final sw = Stopwatch()..start();
  try {
    await api<Object?>('/api/notifications/unread', timeout: const Duration(seconds: 20));
    final ms = sw.elapsedMilliseconds;
    checks.add(_Check('Server', 'Reachable · ${ms}ms', ms < 4000, ms >= 4000 ? 'The server is slow right now; heavy screens may take longer.' : null));
  } catch (e) {
    checks.add(_Check('Server', 'Not reachable', false, errorMessage(e)));
  }
  // 2. Shared report-card links (the server once handed out localhost links).
  final enrolled = snap.enrollments.map((e) => (e['student_id'] ?? '').toString()).where((s) => s.isNotEmpty).firstOrNull;
  if (enrolled != null) {
    try {
      final prev = DateTime(monthStart.year, monthStart.month - 1, 1);
      final j = await api<Map<String, dynamic>>('/api/report-cards/pdf?studentId=$enrolled&month=${prev.month}&year=${prev.year}&format=json', timeout: const Duration(seconds: 45));
      final link = (j['link'] ?? '').toString();
      final host = Uri.tryParse(link)?.host ?? '';
      final local = host.isEmpty || host == 'localhost' || host == '127.0.0.1';
      checks.add(_Check(
        'Report card links',
        local ? 'Server sends localhost links — fixed automatically in the app' : 'OK · $host',
        local ? null : true,
        local ? 'In Vercel → Settings → Environment Variables set NEXT_PUBLIC_APP_URL to ${Env.apiUrl} and redeploy, so emailed/WhatsApp links from the server are correct too. App links already use ${Uri.tryParse(fixReportCardLink(link, Env.apiUrl))?.host ?? Env.apiUrl}.' : null,
      ));
    } catch (e) {
      checks.add(_Check('Report card links', 'Could not check', false, errorMessage(e)));
    }
  }
  // 3. Error reporting set up?
  checks.add(errorsReady
      ? const _Check('Error reporting', 'On · crashes from every phone arrive here', true)
      : const _Check('Error reporting', 'Not set up yet', false, 'Run supabase/migrations/20261005_app_health.sql in the Supabase SQL editor. Until then, errors wait on each phone and are sent later.'));
  // 4. App version vs latest release.
  try {
    final info = await PackageInfo.fromPlatform();
    final rel = await supabase.from('app_release').select('latest_version, latest_build, platform').eq('platform', 'android').maybeSingle();
    final latestBuild = (rel?['latest_build'] as num?)?.toInt();
    final mine = int.tryParse(info.buildNumber) ?? 0;
    checks.add(_Check(
      'App version',
      'This phone ${info.version} (${info.buildNumber})${rel == null ? '' : ' · latest ${rel['latest_version']} (${rel['latest_build']})'}',
      latestBuild == null ? true : mine >= latestBuild,
      latestBuild != null && mine < latestBuild ? 'Update the app from the Play Store.' : (latestBuild != null && mine > latestBuild ? 'This build is newer than app_release — update the table after publishing so older phones get the update prompt.' : null),
    ));
  } catch (_) {}
  // 5. Offline queue.
  checks.add(_Check('This phone', snap.offlineQueue == 0 ? 'All changes synced' : '${snap.offlineQueue} change(s) waiting to sync', snap.offlineQueue == 0));
  return checks;
}

/// Runs one fix; returns how many rows changed.
Future<int> _runFix(HealthFix fix, {required DateTime now}) async {
  switch (fix.code) {
    case 'deactivate-enrollments':
      for (final chunk in idChunks(fix.ids)) {
        await supabase.from('enrollments').update({'is_active': false}).inFilter('id', chunk);
      }
      return fix.ids.length;
    case 'delete-tutor-links':
      for (final chunk in idChunks(fix.ids)) {
        await supabase.from('batch_tutors').delete().inFilter('id', chunk);
      }
      return fix.ids.length;
    case 'link-parents':
      var n = 0;
      for (var i = 0; i < fix.rows.length; i += 100) {
        final part = fix.rows.sublist(i, i + 100 > fix.rows.length ? fix.rows.length : i + 100);
        await supabase.from('parent_student').insert([
          for (final r in part) {'parent_id': r['parent_id'], 'student_id': r['student_id'], 'relationship': r['relationship'], 'can_receive_notifications': true},
        ]);
        n += part.length;
      }
      return n;
    case 'normalise-phones':
      final byProfile = <String, Map<String, String>>{};
      for (final r in fix.rows) {
        (byProfile[r['id']!] ??= {})[r['field']!] = r['value']!;
      }
      for (final e in byProfile.entries) {
        await supabase.from('profiles').update(e.value).eq('id', e.key);
      }
      return fix.rows.length;
    case 'lift-suspensions':
      for (final chunk in idChunks(fix.ids)) {
        await supabase.from('profiles').update({'is_suspended': false, 'suspended_at': null, 'suspended_by': null, 'suspension_reason': null, 'suspension_ends_at': null}).inFilter('id', chunk);
      }
      return fix.ids.length;
    case 'retry-report-emails':
      final latest = DateTime(now.year, now.month - 1, 1);
      // Failures are from the latest month that has sends; this month first, then last month.
      var sent = 0;
      for (final m in [DateTime(now.year, now.month, 1), latest]) {
        try {
          final r = await api<Map<String, dynamic>>(
            '/api/report-cards/send',
            body: {'month': m.month, 'year': m.year, 'scope': 'students', 'studentIds': fix.ids, 'channel': 'email'},
            timeout: const Duration(seconds: 75),
          );
          sent += (r['sent'] as num?)?.toInt() ?? 0;
          if (sent > 0) break;
        } catch (_) {}
      }
      return sent;
    case 'flush-offline':
      final r = await flushOfflineQueue();
      return r.sent;
  }
  return 0;
}

class AdminHealthScreen extends HookConsumerWidget {
  const AdminHealthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final attempt = useState(0);
    final future = useMemoized(_scan, [attempt.value]);
    final snap = useFuture(future, preserveState: true);
    final fixing = useState<String?>(null);
    final fixLog = useState<List<String>>(const []);
    final resolved = useState<Set<String>>(const {});
    final data = snap.data;
    final loading = snap.connectionState == ConnectionState.waiting;

    final red = isDark ? Palette.rose[400]! : Palette.rose[600]!;
    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;
    final green = isDark ? Palette.green[400]! : Palette.green[600]!;
    final blue = isDark ? Palette.blue[400]! : Palette.blue[600]!;
    Color sevColor(HealthSeverity s) => switch (s) { HealthSeverity.critical => red, HealthSeverity.warning => amber, HealthSeverity.info => blue };

    void rescan() {
      haptics.lightClick();
      attempt.value++;
    }

    Future<void> runFixes(List<HealthIssue> list, {bool confirmFirst = true}) async {
      final fixes = [for (final i in list) if (i.fix != null) i];
      if (fixes.isEmpty || fixing.value != null) return;
      if (confirmFirst) {
        final ok = await confirm(
          context,
          fixes.length == 1
              ? '${fixes.first.fix!.label}?\n\n${fixes.first.title} — ${fixes.first.count} item${fixes.first.count == 1 ? '' : 's'}.'
              : 'Run ${fixes.length} safe repairs?\n\n${fixes.map((i) => '• ${i.fix!.label} (${i.count})').join('\n')}',
          title: fixes.length == 1 ? 'Fix issue' : 'Auto-fix',
          confirmLabel: 'Fix now',
        );
        if (!ok || !context.mounted) return;
      }
      haptics.mediumClick();
      final log = <String>[];
      var failed = 0;
      for (final i in fixes) {
        fixing.value = i.code;
        try {
          final n = await _runFix(i.fix!, now: DateTime.now());
          log.add('✓ ${i.fix!.label}: $n updated');
        } catch (e) {
          failed++;
          log.add('✗ ${i.fix!.label}: ${errorMessage(e)}');
        }
        if (!context.mounted) return;
      }
      fixing.value = null;
      fixLog.value = log;
      if (failed == 0) {
        haptics.successPattern();
        toast.success(fixes.length == 1 ? 'Fixed' : '${fixes.length} issues fixed', 'Scanning again to confirm.');
      } else {
        haptics.errorPattern();
        toast.error('$failed repair${failed == 1 ? '' : 's'} failed', 'See the log on this screen.');
      }
      attempt.value++;
    }

    Future<void> setErrorStatus(List<String> ids, String status) async {
      try {
        for (final chunk in idChunks(ids)) {
          await supabase.from('app_error_reports').update({'status': status, 'resolved_at': DateTime.now().toUtc().toIso8601String(), 'resolved_by': supabase.auth.currentUser?.id}).inFilter('id', chunk);
        }
        resolved.value = {...resolved.value, ...ids};
        haptics.successPattern();
        toast.success(status == 'resolved' ? 'Marked as fixed' : 'Ignored', ids.length == 1 ? null : '${ids.length} errors');
      } catch (e) {
        toast.error('Could not update', errorMessage(e));
      }
    }

    void showItems(HealthIssue issue) {
      showAppSheet<void>(
        context,
        title: issue.title,
        subtitle: '${issue.count} item${issue.count == 1 ? '' : 's'} · ${issue.category}',
        builder: (_) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.xs,
          children: [
            AppText(issue.description, variant: TextVariant.caption, tone: TextTone.muted),
            const SizedBox(height: Spacing.sm),
            for (final it in issue.items.take(300)) ListRow(title: it.label, subtitle: it.sub, chevron: false),
            if (issue.items.length > 300) AppText('+${issue.items.length - 300} more', variant: TextVariant.caption, tone: TextTone.muted),
          ],
        ),
      );
    }

    void showError(Map<String, dynamic> e) {
      final details = [
        'Kind: ${e['kind']}',
        'Message: ${e['message']}',
        if ((e['route'] ?? '').toString().isNotEmpty) 'Screen: ${e['route']}',
        'Seen: ${e['occurrences']}× by ${e['users_affected']} user(s) · last ${e['last_seen']}',
        'App: ${e['app_version'] ?? '-'} · ${e['platform'] ?? '-'} ${e['device'] ?? ''}',
        'Role: ${e['user_role'] ?? '-'}',
        if ((e['context'] is Map) && (e['context'] as Map).isNotEmpty) 'Context: ${e['context']}',
        if ((e['stack'] ?? '').toString().isNotEmpty) '\n${e['stack']}',
      ].join('\n');
      showAppSheet<void>(
        context,
        title: e['kind'] == 'report' ? 'Problem report' : 'App error',
        subtitle: 'Fingerprint ${e['fingerprint']}',
        builder: (sheetCtx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
              child: SelectableText(details, style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: c.foreground, height: 1.4)),
            ),
            Row(spacing: Spacing.sm, children: [
              Expanded(
                child: AppButton(
                  title: 'Mark fixed',
                  variant: ButtonVariant.success,
                  icon: const Icon(LucideIcons.check, size: 18),
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    setErrorStatus([e['id'].toString()], 'resolved');
                  },
                ),
              ),
              Expanded(
                child: AppButton(
                  title: 'Ignore',
                  variant: ButtonVariant.outline,
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    setErrorStatus([e['id'].toString()], 'ignored');
                  },
                ),
              ),
            ]),
            AppButton(
              title: 'Copy details for the developer',
              variant: ButtonVariant.ghost,
              icon: const Icon(LucideIcons.copy, size: 18),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: details));
                toast.success('Copied');
              },
            ),
          ],
        ),
      );
    }

    // ── Sections ────────────────────────────────────────────────────────────────────────────────────────
    Widget hero(_ScanResult d) {
      final score = healthScore(d.issues);
      final color = score >= 90 ? green : score >= 75 ? blue : score >= 50 ? amber : red;
      final safe = [for (final i in d.issues) if (i.fix?.safe == true) i];
      final critical = d.issues.where((i) => i.severity == HealthSeverity.critical).length;
      final warnings = d.issues.where((i) => i.severity == HealthSeverity.warning).length;
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            Row(spacing: Spacing.lg, children: [
              SizedBox(
                width: 92,
                height: 92,
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox.expand(child: CircularProgressIndicator(value: score / 100, strokeWidth: 9, color: color, backgroundColor: c.muted, strokeCap: StrokeCap.round)),
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    AppText('$score', variant: TextVariant.title, color: color),
                    const AppText('/ 100', variant: TextVariant.small, tone: TextTone.muted),
                  ]),
                ]),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                  AppText(healthLabel(score), variant: TextVariant.heading, color: color),
                  AppText(
                    d.issues.isEmpty ? 'No problems found. Everything checks out.' : '${d.issues.length} thing${d.issues.length == 1 ? '' : 's'} to look at · $critical critical · $warnings warning${warnings == 1 ? '' : 's'}',
                    variant: TextVariant.caption,
                    tone: TextTone.muted,
                  ),
                  AppText('Scanned ${DateFormat('d MMM, h:mm a').format(d.at)}', variant: TextVariant.small, tone: TextTone.muted),
                ]),
              ),
            ]),
            Row(spacing: Spacing.sm, children: [
              Expanded(
                child: AppButton(
                  title: safe.isEmpty ? 'Nothing to auto-fix' : 'Auto-fix ${safe.length} issue${safe.length == 1 ? '' : 's'}',
                  icon: const Icon(LucideIcons.wandSparkles, size: 18),
                  disabled: safe.isEmpty,
                  loading: fixing.value != null,
                  onPressed: () => runFixes(safe),
                ),
              ),
              AppButton(title: 'Scan', variant: ButtonVariant.outline, icon: const Icon(LucideIcons.refreshCw, size: 18), disabled: loading || fixing.value != null, onPressed: rescan),
            ]),
            if (fixLog.value.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(Spacing.md),
                decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                  const AppText('Last repair', variant: TextVariant.label),
                  for (final l in fixLog.value) AppText(l, variant: TextVariant.small, color: l.startsWith('✗') ? red : null),
                ]),
              ),
          ],
        ),
      );
    }

    Widget checksCard(_ScanResult d) => AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: [
            const CardHeader(title: 'System checks', subtitle: 'Live checks run during this scan'),
            for (final ch in d.checks)
              Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.md, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    ch.ok == true ? LucideIcons.circleCheck : (ch.ok == false ? LucideIcons.circleX : LucideIcons.circleAlert),
                    size: 20,
                    color: ch.ok == true ? green : (ch.ok == false ? red : amber),
                  ),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                    AppText(ch.label, variant: TextVariant.label),
                    AppText(ch.detail, variant: TextVariant.caption, tone: TextTone.muted),
                    if (ch.hint != null) AppText(ch.hint!, variant: TextVariant.small, color: ch.ok == false ? red : amber),
                  ]),
                ),
              ]),
          ]),
        );

    Widget issueCard(HealthIssue i) {
      final color = sevColor(i.severity);
      final busy = fixing.value == i.code;
      return AppCard(
        padding: EdgeInsets.zero,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Spacing.md + 4, Spacing.md, Spacing.md, Spacing.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.sm, children: [
                  Expanded(child: AppText(i.title, variant: TextVariant.label)),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Radii.full)),
                    child: AppText('${i.count}', variant: TextVariant.small, color: color),
                  ),
                ]),
                AppText('${i.category} · ${i.description}', variant: TextVariant.caption, tone: TextTone.muted),
                if (i.items.isNotEmpty)
                  AppText(
                    i.items.take(3).map((x) => x.label).join(', ') + (i.items.length > 3 ? ' +${i.items.length - 3} more' : ''),
                    variant: TextVariant.small,
                    maxLines: 2,
                  ),
                Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: [
                  if (i.fix != null)
                    AppButton(
                      title: i.fix!.label,
                      size: ButtonSize.sm,
                      icon: const Icon(LucideIcons.wrench, size: 16),
                      loading: busy,
                      disabled: fixing.value != null && !busy,
                      onPressed: () => runFixes([i]),
                    ),
                  if (i.items.isNotEmpty) AppButton(title: 'View all', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => showItems(i)),
                  if (i.route != null)
                    AppButton(
                      title: i.routeLabel ?? 'Open',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.ghost,
                      rightIcon: const Icon(LucideIcons.arrowRight, size: 16),
                      onPressed: () => context.push(i.route!),
                    ),
                ]),
              ]),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 4,
              child: Container(
                decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.horizontal(left: Radius.circular(Radii.lg))),
              ),
            ),
          ],
        ),
      );
    }

    Widget errorsCard(_ScanResult d) {
      final list = [for (final e in d.errors) if (!resolved.value.contains(e['id'].toString())) e];
      return AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [
          CardHeader(
            title: 'Errors & problem reports',
            subtitle: d.errorsReady ? 'Sent automatically from every phone · newest first' : 'Not set up — see System checks',
            right: list.isEmpty
                ? null
                : AppButton(
                    title: 'All fixed',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.ghost,
                    onPressed: () async {
                      final ok = await confirm(context, 'Mark all ${list.length} errors as fixed? They come back if they happen again.', title: 'Mark all fixed', confirmLabel: 'Mark fixed');
                      if (ok) await setErrorStatus([for (final e in list) e['id'].toString()], 'resolved');
                    },
                  ),
          ),
          if (list.isEmpty)
            AppText(d.errorsReady ? 'No open errors. 🎉' : 'Errors are stored on each phone until the database is updated.', variant: TextVariant.caption, tone: TextTone.muted)
          else
            for (final e in list.take(50))
              ListRow(
                left: Icon(
                  e['kind'] == 'crash' ? LucideIcons.bug : e['kind'] == 'report' ? LucideIcons.messageSquareWarning : e['kind'] == 'api' ? LucideIcons.serverCrash : LucideIcons.triangleAlert,
                  size: 20,
                  color: e['kind'] == 'crash' ? red : e['kind'] == 'report' ? blue : amber,
                ),
                title: (e['message'] ?? '').toString().split('\n').first,
                subtitle: [
                  '${e['kind']}',
                  '×${e['occurrences']}',
                  if ((e['users_affected'] as num? ?? 0) > 1) '${e['users_affected']} users',
                  if ((e['route'] ?? '').toString().isNotEmpty) '${e['route']}',
                  _ago(DateTime.tryParse((e['last_seen'] ?? '').toString())),
                ].join(' · '),
                onTap: () => showError(e),
              ),
        ]),
      );
    }

    final Widget body;
    if (data == null && snap.hasError) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: ErrorState(title: 'Scan failed', error: snap.error, onRetry: rescan));
    } else if (data == null) {
      body = ListView(padding: const EdgeInsets.all(Spacing.lg), children: const [
        AppText('Scanning students, batches, fees, report cards and the server…', variant: TextVariant.caption, tone: TextTone.muted),
        SizedBox(height: Spacing.md),
        SkeletonCard(lines: 4),
        SizedBox(height: Spacing.md),
        SkeletonList(count: 4),
      ]);
    } else {
      final grouped = <HealthSeverity, List<HealthIssue>>{};
      for (final i in data.issues) {
        (grouped[i.severity] ??= []).add(i);
      }
      body = RefreshIndicator(
        onRefresh: () async {
          attempt.value++;
          await future.catchError((_) => data);
        },
        child: ListView(
          padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (loading) const Padding(padding: EdgeInsets.only(bottom: Spacing.sm), child: LinearProgressIndicator(minHeight: 2)),
            hero(data),
            const SizedBox(height: Spacing.lg),
            for (final sev in HealthSeverity.values)
              if (grouped[sev] != null) ...[
                SectionHeader(
                  title: switch (sev) { HealthSeverity.critical => 'Critical', HealthSeverity.warning => 'Needs attention', HealthSeverity.info => 'Good to tidy up' },
                  subtitle: '${grouped[sev]!.length} issue${grouped[sev]!.length == 1 ? '' : 's'}',
                ),
                for (final i in grouped[sev]!) Padding(padding: const EdgeInsets.only(bottom: Spacing.sm), child: issueCard(i)),
                const SizedBox(height: Spacing.sm),
              ],
            if (data.issues.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.lg),
                child: EmptyState(title: 'All clear', description: 'Students, batches, parents, fees and report cards look consistent.', icon: Icon(LucideIcons.shieldCheck, size: 26, color: green)),
              ),
            checksCard(data),
            const SizedBox(height: Spacing.lg),
            errorsCard(data),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'System Health', actions: [
        AppIconButton(label: 'Scan again', icon: Icon(LucideIcons.refreshCw, size: 20, color: c.foreground), onPressed: loading ? null : rescan),
      ]),
      body: body,
    );
  }
}

String _ago(DateTime? t) {
  if (t == null) return '';
  final d = DateTime.now().difference(t.toLocal());
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  return '${d.inDays}d ago';
}
