/// System Health: pure detectors over a snapshot of the centre's data (unit tested). Each issue says why it
/// matters, lists the affected rows, and — when the repair is mechanical and reversible — carries a fix the
/// admin can run with one tap ("Auto-fix").
library;

enum HealthSeverity { critical, warning, info }

class HealthItem {
  final String id, label;
  final String? sub;
  const HealthItem(this.id, this.label, [this.sub]);
}

/// A repair the app can run. [safe] fixes are included in "Fix all"; the rest need their own tap.
class HealthFix {
  final String code, label;
  final bool safe;
  /// Row ids the fix touches (enrollment ids, link ids, profile ids… depending on [code]).
  final List<String> ids;
  /// Extra rows for fixes that insert (e.g. parent links): one map per row.
  final List<Map<String, String>> rows;
  const HealthFix({required this.code, required this.label, required this.safe, this.ids = const [], this.rows = const []});
}

class HealthIssue {
  final String code, category, title, description;
  final HealthSeverity severity;
  final List<HealthItem> items;
  final HealthFix? fix;
  /// Where the admin resolves it by hand.
  final String? route;
  final String? routeLabel;
  const HealthIssue({
    required this.code,
    required this.category,
    required this.title,
    required this.description,
    required this.severity,
    this.items = const [],
    this.fix,
    this.route,
    this.routeLabel,
  });
  int get count => items.length;
}

class HealthSnapshot {
  final List<Map<String, dynamic>> profiles, enrollments, batches, batchTutors, parentLinks, pendingPayments, payments, reportSends, errors, cronRuns;
  final int offlineQueue;
  const HealthSnapshot({
    this.profiles = const [],
    this.enrollments = const [],
    this.batches = const [],
    this.batchTutors = const [],
    this.parentLinks = const [],
    this.pendingPayments = const [],
    this.payments = const [],
    this.reportSends = const [],
    this.errors = const [],
    this.cronRuns = const [],
    this.offlineQueue = 0,
  });
}

String _s(Object? v) => (v ?? '').toString().trim();
bool _active(Map<String, dynamic>? r) => r != null && r['is_active'] != false;
DateTime? _date(Object? v) => DateTime.tryParse(_s(v));

/// Last 10 digits of an Indian mobile number, or null when it can't be one.
String? phoneKey10(Object? raw) {
  var d = _s(raw).replaceAll(RegExp(r'\D'), '');
  if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
  if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
  return d.length == 10 && RegExp(r'^[6-9]').hasMatch(d) ? d : null;
}

/// 0–100: every critical issue costs 15, warning 6, info 2 (presence, not row counts).
int healthScore(List<HealthIssue> issues) {
  var score = 100;
  for (final i in issues) {
    score -= switch (i.severity) { HealthSeverity.critical => 15, HealthSeverity.warning => 6, HealthSeverity.info => 2 };
  }
  return score.clamp(0, 100);
}

String healthLabel(int score) => score >= 90 ? 'Excellent' : score >= 75 ? 'Good' : score >= 50 ? 'Needs attention' : 'Critical';

List<HealthIssue> scanHealth(HealthSnapshot d, DateTime now) {
  final issues = <HealthIssue>[];
  final profiles = {for (final p in d.profiles) _s(p['id']): p};
  final batches = {for (final b in d.batches) _s(b['id']): b};
  String name(String id) => _s(profiles[id]?['full_name']).isNotEmpty ? _s(profiles[id]!['full_name']) : (_s(profiles[id]?['email']).isNotEmpty ? _s(profiles[id]!['email']) : 'Unknown');
  String batchName(String id) => _s(batches[id]?['name']).isNotEmpty ? _s(batches[id]!['name']) : 'Unknown batch';
  final students = [for (final p in d.profiles) if (_s(p['role']) == 'student' && _active(p)) p];
  final activeEnrollments = [for (final e in d.enrollments) if (e['is_active'] == true) e];

  // ── Enrollments ───────────────────────────────────────────────────────────────────────────────────────
  final inInactiveBatch = [for (final e in activeEnrollments) if (!_active(batches[_s(e['batch_id'])])) e];
  if (inInactiveBatch.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'enrollment-inactive-batch',
      category: 'Students & batches',
      severity: HealthSeverity.warning,
      title: 'Students still enrolled in closed batches',
      description: 'These enrollments point at batches that are deactivated or deleted. They inflate counts, report cards and fee reminders.',
      items: [for (final e in inInactiveBatch) HealthItem(_s(e['id']), name(_s(e['student_id'])), batchName(_s(e['batch_id'])))],
      fix: HealthFix(code: 'deactivate-enrollments', label: 'End these enrollments', safe: true, ids: [for (final e in inInactiveBatch) _s(e['id'])]),
    ));
  }

  final ofInactiveStudents = [
    for (final e in activeEnrollments)
      if (!inInactiveBatch.contains(e) && (profiles[_s(e['student_id'])] == null || !_active(profiles[_s(e['student_id'])]))) e,
  ];
  if (ofInactiveStudents.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'enrollment-inactive-student',
      category: 'Students & batches',
      severity: HealthSeverity.warning,
      title: 'Deactivated students still hold a seat',
      description: 'Their accounts are off, but the enrollment is active, so the batch looks fuller than it is.',
      items: [for (final e in ofInactiveStudents) HealthItem(_s(e['id']), name(_s(e['student_id'])), batchName(_s(e['batch_id'])))],
      fix: HealthFix(code: 'deactivate-enrollments', label: 'Free these seats', safe: true, ids: [for (final e in ofInactiveStudents) _s(e['id'])]),
    ));
  }

  final seen = <String, Map<String, dynamic>>{};
  final duplicates = <Map<String, dynamic>>[];
  final byAge = [...activeEnrollments]..sort((a, b) => _s(a['enrolled_at']).compareTo(_s(b['enrolled_at'])));
  for (final e in byAge) {
    final k = '${_s(e['student_id'])}|${_s(e['batch_id'])}';
    if (seen.containsKey(k)) {
      duplicates.add(e);
    } else {
      seen[k] = e;
    }
  }
  if (duplicates.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'enrollment-duplicate',
      category: 'Students & batches',
      severity: HealthSeverity.warning,
      title: 'Duplicate enrollments',
      description: 'The same student is enrolled twice in one batch. Attendance and marks can split between the two rows.',
      items: [for (final e in duplicates) HealthItem(_s(e['id']), name(_s(e['student_id'])), batchName(_s(e['batch_id'])))],
      fix: HealthFix(code: 'deactivate-enrollments', label: 'Keep the original, end the copies', safe: true, ids: [for (final e in duplicates) _s(e['id'])]),
    ));
  }

  final enrolledStudents = {for (final e in activeEnrollments) if (_active(batches[_s(e['batch_id'])])) _s(e['student_id'])};
  final unplaced = [for (final s in students) if (!enrolledStudents.contains(_s(s['id']))) s];
  if (unplaced.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'student-no-batch',
      category: 'Students & batches',
      severity: HealthSeverity.info,
      title: 'Active students without a batch',
      description: 'They can sign in but see no classes, homework or tests, and get no report card.',
      items: [for (final s in unplaced) HealthItem(_s(s['id']), name(_s(s['id'])), _s(s['phone']).isEmpty ? null : _s(s['phone']))],
      route: '/admin/students',
      routeLabel: 'Open students',
    ));
  }

  // ── Tutors ───────────────────────────────────────────────────────────────────────────────────────────
  final staleTutorLinks = [for (final l in d.batchTutors) if (!_active(profiles[_s(l['tutor_id'])])) l];
  if (staleTutorLinks.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'tutor-link-inactive',
      category: 'Tutors',
      severity: HealthSeverity.warning,
      title: 'Deactivated tutors still assigned to batches',
      description: 'Their batches look covered on paper, but nobody active is taking attendance or marks there.',
      items: [for (final l in staleTutorLinks) HealthItem(_s(l['id']), name(_s(l['tutor_id'])), batchName(_s(l['batch_id'])))],
      fix: HealthFix(code: 'delete-tutor-links', label: 'Remove these assignments', safe: false, ids: [for (final l in staleTutorLinks) _s(l['id'])]),
      route: '/admin/batches',
      routeLabel: 'Open batches',
    ));
  }
  final covered = {for (final l in d.batchTutors) if (_active(profiles[_s(l['tutor_id'])])) _s(l['batch_id'])};
  final uncovered = [for (final b in d.batches) if (_active(b) && !covered.contains(_s(b['id']))) b];
  if (uncovered.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'batch-no-tutor',
      category: 'Tutors',
      severity: HealthSeverity.warning,
      title: 'Batches without an active tutor',
      description: 'No one can mark attendance, enter marks or answer doubts for these batches.',
      items: [for (final b in uncovered) HealthItem(_s(b['id']), batchName(_s(b['id'])))],
      route: '/admin/batches',
      routeLabel: 'Assign tutors',
    ));
  }

  // ── Parents ──────────────────────────────────────────────────────────────────────────────────────────
  final linked = {for (final l in d.parentLinks) _s(l['student_id'])};
  final parentByPhone = <String, Map<String, dynamic>>{};
  for (final p in d.profiles) {
    if (_s(p['role']) != 'parent' || !_active(p)) continue;
    final k = phoneKey10(p['phone']);
    if (k != null) parentByPhone.putIfAbsent(k, () => p);
  }
  final autoLinks = <Map<String, String>>[];
  final autoItems = <HealthItem>[];
  final orphanStudents = <Map<String, dynamic>>[];
  for (final s in students) {
    final sid = _s(s['id']);
    if (linked.contains(sid)) continue;
    final rows = <Map<String, String>>[];
    for (final (field, relation) in const [('father_phone', 'father'), ('mother_phone', 'mother')]) {
      final parent = parentByPhone[phoneKey10(s[field]) ?? '-'];
      if (parent != null && !rows.any((r) => r['parent_id'] == _s(parent['id']))) {
        rows.add({'parent_id': _s(parent['id']), 'student_id': sid, 'relationship': relation});
      }
    }
    if (rows.isEmpty) {
      orphanStudents.add(s);
    } else {
      autoLinks.addAll(rows);
      autoItems.add(HealthItem(sid, name(sid), rows.map((r) => '${name(r['parent_id']!)} (${r['relationship']})').join(', ')));
    }
  }
  if (autoLinks.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'parent-autolink',
      category: 'Parents',
      severity: HealthSeverity.warning,
      title: 'Parents not linked to their children',
      description: "The parent's phone matches the father's or mother's number on the student profile, but they are not linked — the parent sees nothing and gets no alerts or report cards.",
      items: autoItems,
      fix: HealthFix(code: 'link-parents', label: 'Link them now', safe: true, rows: autoLinks),
    ));
  }
  if (orphanStudents.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'student-no-parent',
      category: 'Parents',
      severity: HealthSeverity.info,
      title: 'Students with no parent account',
      description: 'No family member receives attendance alerts, fee reminders or report cards in the app.',
      items: [
        for (final s in orphanStudents)
          HealthItem(_s(s['id']), name(_s(s['id'])), [_s(s['father_phone']), _s(s['mother_phone'])].where((x) => x.isNotEmpty).join(' · ').ifEmpty('No parent phone on file')),
      ],
      route: '/admin/parents',
      routeLabel: 'Open parents',
    ));
  }

  // ── Profiles ─────────────────────────────────────────────────────────────────────────────────────────
  final phoneFixes = <HealthItem>[];
  final phoneRows = <Map<String, String>>[];
  final badPhones = <HealthItem>[];
  for (final p in d.profiles) {
    if (!_active(p)) continue;
    final pid = _s(p['id']);
    for (final f in const ['phone', 'father_phone', 'mother_phone']) {
      final raw = _s(p[f]);
      if (raw.isEmpty) continue;
      final k = phoneKey10(raw);
      if (k == null) {
        badPhones.add(HealthItem('$pid|$f', name(pid), '${f.replaceAll('_', ' ')}: $raw'));
      } else if (k != raw) {
        phoneFixes.add(HealthItem('$pid|$f', name(pid), '$raw → $k'));
        phoneRows.add({'id': pid, 'field': f, 'value': k});
      }
    }
  }
  if (phoneFixes.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'phone-format',
      category: 'Profiles',
      severity: HealthSeverity.info,
      title: 'Phone numbers in mixed formats',
      description: 'Spaces, +91 or a leading 0 make parent matching and duplicate checks miss. Standardising to 10 digits keeps calls and WhatsApp working.',
      items: phoneFixes,
      fix: HealthFix(code: 'normalise-phones', label: 'Standardise to 10 digits', safe: false, rows: phoneRows),
    ));
  }
  if (badPhones.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'phone-invalid',
      category: 'Profiles',
      severity: HealthSeverity.warning,
      title: 'Invalid phone numbers',
      description: 'These are not valid 10-digit Indian mobile numbers, so calls, WhatsApp and SMS will fail.',
      items: badPhones,
      route: '/admin/students',
      routeLabel: 'Open students',
    ));
  }
  final unnamed = [for (final p in d.profiles) if (_active(p) && _s(p['full_name']).isEmpty) p];
  if (unnamed.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'name-missing',
      category: 'Profiles',
      severity: HealthSeverity.info,
      title: 'Accounts without a name',
      description: 'They show up as an email or "Unknown" in lists, report cards and receipts.',
      items: [for (final p in unnamed) HealthItem(_s(p['id']), _s(p['email']).ifEmpty('No email'), _s(p['role']))],
    ));
  }
  final expired = [
    for (final p in d.profiles)
      if (p['is_suspended'] == true && (_date(p['suspension_ends_at'])?.isBefore(now) ?? false)) p,
  ];
  if (expired.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'suspension-expired',
      category: 'Profiles',
      severity: HealthSeverity.warning,
      title: 'Suspensions that should have ended',
      description: 'The suspension end date has passed but the account is still blocked.',
      items: [for (final p in expired) HealthItem(_s(p['id']), name(_s(p['id'])), 'Ended ${_s(p['suspension_ends_at']).split('T').first}')],
      fix: HealthFix(code: 'lift-suspensions', label: 'Lift these suspensions', safe: true, ids: [for (final p in expired) _s(p['id'])]),
    ));
  }

  // ── Fees ─────────────────────────────────────────────────────────────────────────────────────────────
  final waiting = [
    for (final p in d.pendingPayments)
      if (_s(p['status']).toLowerCase() == 'pending' && (now.difference(_date(p['created_at']) ?? now).inDays >= 3)) p,
  ];
  if (waiting.isNotEmpty) {
    final oldest = waiting.map((p) => now.difference(_date(p['created_at']) ?? now).inDays).reduce((a, b) => a > b ? a : b);
    issues.add(HealthIssue(
      code: 'payment-proof-waiting',
      category: 'Fees',
      severity: oldest >= 7 ? HealthSeverity.critical : HealthSeverity.warning,
      title: 'Payment proofs waiting for verification',
      description: 'Families paid and uploaded proof, but nobody has verified it. Oldest is $oldest days old — they may get overdue reminders for money already paid.',
      items: [
        for (final p in waiting)
          HealthItem(_s(p['id']), name(_s(p['student_id'])), '${now.difference(_date(p['created_at']) ?? now).inDays} days · ₹${((num.tryParse(_s(p['amount'])) ?? 0) / 100).round()}'),
      ],
      route: '/admin/payments',
      routeLabel: 'Verify now',
    ));
  }
  final badMonth = [
    for (final p in d.payments)
      if ((int.tryParse(_s(p['month'])) ?? 0) < 1 || (int.tryParse(_s(p['month'])) ?? 0) > 12 || (int.tryParse(_s(p['year'])) ?? 0) < 2020) p,
  ];
  if (badMonth.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'payment-bad-period',
      category: 'Fees',
      severity: HealthSeverity.warning,
      title: 'Payments without a valid fee month',
      description: 'They are left out of dues, receipts and report cards because the month or year is missing or wrong.',
      items: [for (final p in badMonth) HealthItem(_s(p['id']), name(_s(p['student_id'])), 'month: ${_s(p['month']).ifEmpty('-')} · year: ${_s(p['year']).ifEmpty('-')} · ${_s(p['status'])}')],
      route: '/admin/payments',
      routeLabel: 'Open payments',
    ));
  }

  // ── Report cards ─────────────────────────────────────────────────────────────────────────────────────
  final emailedOk = {for (final r in d.reportSends) if (_s(r['channel']) == 'email' && _s(r['status']) == 'sent') _s(r['student_id'])};
  final failedEmail = <String, Map<String, dynamic>>{};
  final noEmail = <String, Map<String, dynamic>>{};
  for (final r in d.reportSends) {
    final sid = _s(r['student_id']);
    if (_s(r['channel']) != 'email' || emailedOk.contains(sid)) continue;
    if (_s(r['status']) == 'failed') failedEmail.putIfAbsent(sid, () => r);
    if (_s(r['status']) == 'skipped') noEmail.putIfAbsent(sid, () => r);
  }
  if (failedEmail.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'report-email-failed',
      category: 'Report cards',
      severity: HealthSeverity.warning,
      title: 'Report card emails that failed',
      description: "These families didn't receive this month's report card. A retry usually goes through.",
      items: [for (final e in failedEmail.entries) HealthItem(e.key, name(e.key), _s(e.value['error']).ifEmpty('Delivery failed'))],
      fix: HealthFix(code: 'retry-report-emails', label: 'Retry these emails', safe: true, ids: failedEmail.keys.toList()),
      route: '/admin/report-cards',
      routeLabel: 'Open report cards',
    ));
  }
  if (noEmail.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'report-no-email',
      category: 'Report cards',
      severity: HealthSeverity.info,
      title: 'No email address for report cards',
      description: 'Neither the student nor a linked parent has a usable email. Send these on WhatsApp, or add an email.',
      items: [for (final sid in noEmail.keys) HealthItem(sid, name(sid))],
      route: '/admin/report-cards',
      routeLabel: 'Send on WhatsApp',
    ));
  }

  // ── App & system ─────────────────────────────────────────────────────────────────────────────────────
  final openErrors = [for (final e in d.errors) if (_s(e['status']).ifEmpty('open') == 'open') e];
  if (openErrors.isNotEmpty) {
    final recentCrash = openErrors.any((e) => _s(e['kind']) == 'crash' && now.difference(_date(e['last_seen']) ?? DateTime(2000)).inHours < 24);
    final reports = openErrors.where((e) => _s(e['kind']) == 'report').length;
    issues.add(HealthIssue(
      code: 'app-errors',
      category: 'App',
      severity: recentCrash ? HealthSeverity.critical : HealthSeverity.warning,
      title: reports > 0 ? 'App errors and problem reports' : 'App errors reported by users',
      description: 'Crashes and failures captured automatically on phones${reports > 0 ? ', plus $reports problem report${reports == 1 ? '' : 's'} sent by users' : ''}. See the Errors section below.',
      items: [for (final e in openErrors) HealthItem(_s(e['id']), _s(e['message']).split('\n').first, '${_s(e['kind'])} · ×${_s(e['occurrences'])}')],
    ));
  }
  final stuck = [
    for (final c in d.cronRuns)
      if ((_date(c['locked_until'])?.isBefore(now) ?? false) &&
          (_date(c['started_at']) != null) &&
          (_date(c['finished_at']) == null || _date(c['finished_at'])!.isBefore(_date(c['started_at'])!)))
        c,
  ];
  if (stuck.isNotEmpty) {
    issues.add(HealthIssue(
      code: 'cron-stuck',
      category: 'Automation',
      severity: HealthSeverity.warning,
      title: 'Automatic jobs that did not finish',
      description: 'A scheduled job (reminders, report cards, digests) started but never finished. It resumes on its next run; if it keeps failing, check the server logs.',
      items: [for (final c in stuck) HealthItem('${_s(c['job'])}|${_s(c['period'])}', _s(c['job']), 'period ${_s(c['period'])} · started ${_s(c['started_at']).split('.').first.replaceAll('T', ' ')}')],
    ));
  }
  if (d.offlineQueue > 0) {
    issues.add(HealthIssue(
      code: 'offline-queue',
      category: 'This device',
      severity: HealthSeverity.warning,
      title: 'Unsynced changes on this phone',
      description: '${d.offlineQueue} change${d.offlineQueue == 1 ? '' : 's'} made offline have not reached the server yet.',
      items: [HealthItem('queue', '${d.offlineQueue} queued change${d.offlineQueue == 1 ? '' : 's'}')],
      fix: const HealthFix(code: 'flush-offline', label: 'Sync now', safe: true),
    ));
  }

  issues.sort((a, b) => a.severity.index.compareTo(b.severity.index));
  return issues;
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
