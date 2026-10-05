/// Pure logic for admissions, messaging and live classes (no Flutter, no network; unit tested).
/// renderTemplate / placeholder fallbacks mirror the server's src/lib/ops/template.ts: keep them identical.
library;

import 'dart:math';

const opsMigration = '20261006_ops.sql';

// ---------------------------------------------------------------------------------------------------------
// Admissions
// ---------------------------------------------------------------------------------------------------------

const leadStages = ['new', 'contacted', 'demo_scheduled', 'demo_done', 'joined', 'lost'];
const openStages = ['new', 'contacted', 'demo_scheduled', 'demo_done'];
const leadSources = ['walk_in', 'website', 'referral', 'phone', 'social', 'other'];

String stageLabel(String s) => switch (s) {
  'new' => 'New',
  'contacted' => 'Contacted',
  'demo_scheduled' => 'Demo booked',
  'demo_done' => 'Demo done',
  'joined' => 'Joined',
  'lost' => 'Lost',
  _ => s,
};

String sourceLabel(String s) => switch (s) {
  'walk_in' => 'Walk-in',
  'website' => 'Website',
  'referral' => 'Referral',
  'phone' => 'Phone call',
  'social' => 'Social media',
  _ => 'Other',
};

String activityLabel(String kind) => switch (kind) {
  'created' => 'Lead added',
  'call' => 'Called',
  'whatsapp' => 'WhatsApp',
  'note' => 'Note',
  'status' => 'Stage changed',
  'demo' => 'Demo booked',
  'follow_up' => 'Follow-up set',
  'converted' => 'Joined',
  _ => kind,
};

class Lead {
  final String id, name, status, source;
  final String? phone, parentName, parentPhone, email, standard, board, area, referralCode, lostReason, assignedTo, notes, demoBatchId, convertedStudentId;
  final List<String> subjects;
  final DateTime? nextFollowUpAt, demoAt, convertedAt, createdAt, statusChangedAt;

  const Lead({
    required this.id,
    required this.name,
    this.status = 'new',
    this.source = 'walk_in',
    this.phone,
    this.parentName,
    this.parentPhone,
    this.email,
    this.standard,
    this.board,
    this.area,
    this.referralCode,
    this.lostReason,
    this.assignedTo,
    this.notes,
    this.demoBatchId,
    this.convertedStudentId,
    this.subjects = const [],
    this.nextFollowUpAt,
    this.demoAt,
    this.convertedAt,
    this.createdAt,
    this.statusChangedAt,
  });

  static String? _s(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v'.trim();
  static DateTime? _d(Object? v) => v == null ? null : DateTime.tryParse('$v');

  factory Lead.fromJson(Map<String, dynamic> j) => Lead(
    id: '${j['id']}',
    name: _s(j['name']) ?? 'Unnamed',
    status: _s(j['status']) ?? 'new',
    source: _s(j['source']) ?? 'other',
    phone: _s(j['phone']),
    parentName: _s(j['parent_name']),
    parentPhone: _s(j['parent_phone']),
    email: _s(j['email']),
    standard: _s(j['standard']),
    board: _s(j['board']),
    area: _s(j['area']),
    referralCode: _s(j['referral_code']),
    lostReason: _s(j['lost_reason']),
    assignedTo: _s(j['assigned_to']),
    notes: _s(j['notes']),
    demoBatchId: _s(j['demo_batch_id']),
    convertedStudentId: _s(j['converted_student_id']),
    subjects: [for (final s in (j['subjects'] as List?) ?? const []) '$s'],
    nextFollowUpAt: _d(j['next_follow_up_at']),
    demoAt: _d(j['demo_at']),
    convertedAt: _d(j['converted_at']),
    createdAt: _d(j['created_at']),
    statusChangedAt: _d(j['status_changed_at']),
  );

  bool get isOpen => openStages.contains(status);

  /// The number to call / WhatsApp: the parent's, else the student's.
  String? get contactPhone => parentPhone ?? phone;

  /// "Class 9 · CBSE · Maths, Science".
  String get summary => [standard, board, if (subjects.isNotEmpty) subjects.join(', ')].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final digits = q.replaceAll(RegExp(r'\D'), '');
    return name.toLowerCase().contains(q) ||
        (parentName ?? '').toLowerCase().contains(q) ||
        (area ?? '').toLowerCase().contains(q) ||
        (digits.length >= 3 && ('${parentPhone ?? ''} ${phone ?? ''}').contains(digits));
  }
}

class FunnelStats {
  final int total;
  final Map<String, int> byStage;

  /// source → (leads, joined)
  final Map<String, ({int leads, int joined})> bySource;
  final double? avgDaysToConvert;
  const FunnelStats({required this.total, required this.byStage, required this.bySource, this.avgDaysToConvert});

  int get joined => byStage['joined'] ?? 0;
  int get open => openStages.fold(0, (a, s) => a + (byStage[s] ?? 0));

  /// Joined / all leads, in percent (0 when there are none).
  double get conversion => total == 0 ? 0 : joined * 100 / total;
}

FunnelStats funnelStats(List<Lead> leads) {
  final byStage = {for (final s in leadStages) s: 0};
  final bySource = <String, ({int leads, int joined})>{};
  var days = 0.0;
  var converted = 0;
  for (final l in leads) {
    byStage[l.status] = (byStage[l.status] ?? 0) + 1;
    final cur = bySource[l.source] ?? (leads: 0, joined: 0);
    bySource[l.source] = (leads: cur.leads + 1, joined: cur.joined + (l.status == 'joined' ? 1 : 0));
    if (l.status == 'joined' && l.convertedAt != null && l.createdAt != null) {
      days += max(0, l.convertedAt!.difference(l.createdAt!).inMinutes) / 1440;
      converted++;
    }
  }
  return FunnelStats(total: leads.length, byStage: byStage, bySource: bySource, avgDaysToConvert: converted == 0 ? null : days / converted);
}

/// Open leads whose follow-up falls before the end of [now]'s IST day, most overdue first.
List<Lead> dueFollowUps(List<Lead> leads, DateTime now) {
  final ist = now.toUtc().add(const Duration(hours: 5, minutes: 30));
  final endOfDay = DateTime.utc(ist.year, ist.month, ist.day + 1).subtract(const Duration(hours: 5, minutes: 30));
  return leads.where((l) => l.isOpen && l.nextFollowUpAt != null && l.nextFollowUpAt!.isBefore(endOfDay)).toList()..sort((a, b) => a.nextFollowUpAt!.compareTo(b.nextFollowUpAt!));
}

/// 10-digit Indian mobile (accepts +91 / 91 / 0 prefixes, spaces, dashes) or null. Same rule as the server.
String? normalizeIndianMobile(String? raw) {
  var d = (raw ?? '').replaceAll(RegExp(r'[\s\-().]'), '');
  if (d.startsWith('+91')) {
    d = d.substring(3);
  } else if (d.length == 12 && d.startsWith('91')) {
    d = d.substring(2);
  } else if (d.length == 11 && d.startsWith('0')) {
    d = d.substring(1);
  }
  return RegExp(r'^[6-9]\d{9}$').hasMatch(d) ? d : null;
}

/// Readable temporary password for a converted student (no 0/O/1/l look-alikes).
String generatePassword([Random? rng]) {
  final r = rng ?? Random.secure();
  const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz';
  const digits = '23456789';
  final word = List.generate(5, (_) => letters[r.nextInt(letters.length)]).join();
  final num = List.generate(4, (_) => digits[r.nextInt(digits.length)]).join();
  return 'Svr@$word$num';
}

/// Public enquiry form link (with a referral code when given).
String enquiryLink(String base, {String? ref}) {
  final b = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
  final code = (ref ?? '').trim();
  return code.isEmpty ? '$b/enquire' : '$b/enquire?ref=${Uri.encodeQueryComponent(code)}';
}

// ---------------------------------------------------------------------------------------------------------
// Messaging
// ---------------------------------------------------------------------------------------------------------

const placeholders = ['student', 'parent', 'batch', 'date', 'amount', 'month', 'tutor'];
const placeholderFallback = {'student': 'your child', 'parent': 'Parent', 'batch': 'class', 'date': 'today', 'amount': 'the fee', 'month': 'this month', 'tutor': 'SVR Tuition'};

final _ph = RegExp(r'\{(\w+)\}');

String renderTemplate(String text, Map<String, Object?> vars) => text.replaceAllMapped(_ph, (m) {
  final k = m[1]!.toLowerCase();
  if (!placeholders.contains(k)) return m[0]!;
  final v = vars[k];
  return v is String && v.trim().isNotEmpty ? v.trim() : placeholderFallback[k]!;
});

Set<String> usedPlaceholders(Iterable<String> texts) => {
  for (final t in texts)
    for (final m in _ph.allMatches(t))
      if (placeholders.contains(m[1]!.toLowerCase())) m[1]!.toLowerCase(),
};

const channelLabels = {'inapp': 'In-app', 'push': 'Push', 'email': 'Email', 'whatsapp_queue': 'WhatsApp queue'};
const sendToLabels = {'parents': 'Parents', 'students': 'Students', 'both': 'Both'};
const templateCategories = ['attendance', 'fees', 'academic', 'events', 'greetings', 'general'];
const triggerEvents = ['absent', 'fee_due', 'marks_entered', 'birthday', 'homework_missed'];

String categoryLabel(String c) => switch (c) {
  'attendance' => 'Attendance',
  'fees' => 'Fees',
  'academic' => 'Academic',
  'events' => 'Events',
  'greetings' => 'Greetings',
  _ => 'General',
};

String triggerLabel(String e) => switch (e) {
  'absent' => 'Student marked absent',
  'fee_due' => 'Fee due day',
  'marks_entered' => 'Marks entered',
  'birthday' => 'Birthday',
  'homework_missed' => 'Homework not submitted',
  _ => e,
};

String triggerWhen(String e) => switch (e) {
  'absent' => 'Within 15 minutes of the attendance being saved',
  'fee_due' => 'On the chosen day of the month, from 9 am, to students without a paid fee',
  'marks_entered' => 'Within 15 minutes of marks being saved',
  'birthday' => 'On the birthday, from 8 am',
  'homework_missed' => 'The morning after the due date, from 9 am',
  _ => '',
};

/// UTC instant of [date] (yyyy-MM-dd) + [time] (HH:mm) in IST, whatever the phone's own time zone is.
DateTime? istInstant(String? date, String? time) {
  final d = DateTime.tryParse(date ?? '');
  final t = (time ?? '').split(':');
  if (d == null || t.length != 2) return null;
  final h = int.tryParse(t[0]);
  final m = int.tryParse(t[1]);
  if (h == null || m == null || h > 23 || m > 59) return null;
  return DateTime.utc(d.year, d.month, d.day, h, m).subtract(const Duration(hours: 5, minutes: 30));
}

/// "Mon 6 Oct, 5:30 pm" in IST.
String formatIstShort(DateTime t) {
  final i = t.toUtc().add(const Duration(hours: 5, minutes: 30));
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h = i.hour % 12 == 0 ? 12 : i.hour % 12;
  return '${days[i.weekday - 1]} ${i.day} ${months[i.month - 1]}, $h:${i.minute.toString().padLeft(2, '0')} ${i.hour < 12 ? 'am' : 'pm'}';
}

// ---------------------------------------------------------------------------------------------------------
// Live classes
// ---------------------------------------------------------------------------------------------------------

/// Absolute https link with a dotted host (Meet, Zoom, Jitsi…), trimmed; null when unusable.
String? cleanMeetingUrl(String? raw) {
  final s = (raw ?? '').trim();
  if (s.isEmpty || s.length > 500 || RegExp(r'\s').hasMatch(s)) return null;
  final u = Uri.tryParse(s);
  if (u == null || u.scheme != 'https' || !u.host.contains('.')) return null;
  return s;
}

/// Provider name for a meeting link.
String meetingProvider(String? url) {
  final h = Uri.tryParse(url ?? '')?.host ?? '';
  if (h.contains('meet.google')) return 'Google Meet';
  if (h.contains('zoom')) return 'Zoom';
  if (h.contains('jit.si') || h.contains('jitsi')) return 'Jitsi';
  if (h.contains('teams.microsoft') || h.contains('teams.live')) return 'Teams';
  return 'Meeting link';
}

/// First join time per student from live_class_attendance rows.
Map<String, DateTime> firstJoins(List<Map<String, dynamic>> rows) {
  final out = <String, DateTime>{};
  for (final r in rows) {
    final id = '${r['student_id']}';
    final at = DateTime.tryParse('${r['joined_at']}');
    if (at == null) continue;
    final prev = out[id];
    if (prev == null || at.isBefore(prev)) out[id] = at;
  }
  return out;
}

/// save-sheet entries: present for students who joined, absent for the rest (the tutor reviews before saving).
Map<String, String> attendanceFromJoins(Iterable<String> enrolled, Set<String> joined) => {for (final s in enrolled) s: joined.contains(s) ? 'present' : 'absent'};
