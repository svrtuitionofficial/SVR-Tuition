/// Report cards workspace: roster models and the pure status / filter logic (unit tested).
library;

import '../../../lib/whatsapp.dart';

typedef ReportMonth = ({int month, int year});

class RcStudent {
  final String id, name;
  const RcStudent(this.id, this.name);
}

/// One WhatsApp hand-off target: a parent's or the student's phone.
class RcTarget {
  final String studentId, phone, contactName, relation;
  final bool sent;
  const RcTarget({required this.studentId, required this.phone, required this.contactName, required this.relation, required this.sent});
  String get key => '$studentId|$phone';
  bool get valid => toWhatsAppNumber(phone) != null;
}

/// `/api/report-cards/roster`: students in scope, WhatsApp targets, emailed count (+ ids on newer servers).
class RcRoster {
  final List<RcStudent> students;
  final Map<String, List<RcTarget>> targets;
  final int queue, emailed;
  final Set<String> emailedIds;
  final bool tracking;
  const RcRoster(this.students, this.targets, this.queue, this.emailed, this.tracking, [this.emailedIds = const {}]);

  factory RcRoster.fromJson(Map<String, dynamic> j) {
    String str(Object? v) => (v ?? '').toString();
    final students = [
      for (final s in (j['students'] as List?) ?? const [])
        if (s is Map && str(s['id']).isNotEmpty) RcStudent(str(s['id']), str(s['name']).trim().isNotEmpty ? str(s['name']).trim() : 'Student'),
    ];
    final targets = <String, List<RcTarget>>{};
    var queue = 0;
    for (final w in (j['whatsapp'] as List?) ?? const []) {
      if (w is! Map) continue;
      final t = RcTarget(
        studentId: str(w['studentId']),
        phone: str(w['phone']),
        contactName: str(w['contactName']).trim().isNotEmpty ? str(w['contactName']).trim() : (str(w['studentName']).trim().isNotEmpty ? str(w['studentName']).trim() : 'Student'),
        relation: str(w['relation']).isNotEmpty ? str(w['relation']) : 'Parent',
        sent: w['sent'] == true,
      );
      (targets[t.studentId] ??= []).add(t);
      queue++;
    }
    return RcRoster(
      students,
      targets,
      queue,
      (j['emailed'] as num?)?.toInt() ?? 0,
      j['tracking'] != false,
      {for (final id in (j['emailedIds'] as List?) ?? const []) id.toString()},
    );
  }
}

/// Where one student's report card stands this month.
class RcStatus {
  final bool emailed;
  final DateTime? emailedAt;
  final String? emailedTo;
  /// Last email failure (or "no email on file") when the card has not been emailed.
  final String? emailProblem;
  final int waSent, waTotal;
  const RcStatus({this.emailed = false, this.emailedAt, this.emailedTo, this.emailProblem, this.waSent = 0, this.waTotal = 0});

  bool get noContact => waTotal == 0;
  bool get waDone => waTotal > 0 && waSent >= waTotal;
  /// Neither emailed nor sent on WhatsApp to anyone.
  bool get untouched => !emailed && waSent == 0;
}

enum RcFilter { all, pending, emailed, failed, waPending, noContact }

const rcFilterLabels = {
  RcFilter.all: 'All',
  RcFilter.pending: 'Not sent',
  RcFilter.emailed: 'Emailed',
  RcFilter.failed: 'Email failed',
  RcFilter.waPending: 'WhatsApp pending',
  RcFilter.noContact: 'No phone',
};

/// Per-student status from the roster and the month's `report_card_sends` rows (newest first).
/// [sentHere]: WhatsApp keys (`studentId|phone`) handed off on this device but maybe not saved yet.
Map<String, RcStatus> buildRcStatuses(RcRoster roster, List<Map<String, dynamic>> sends, {Set<String> sentHere = const {}}) {
  final emailSent = <String, Map<String, dynamic>>{};
  final emailProblem = <String, String>{};
  final waPhones = <String, Set<String>>{};
  String last10(String p) {
    final d = p.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  for (final r in sends) {
    final sid = (r['student_id'] ?? '').toString();
    final status = (r['status'] ?? '').toString();
    final channel = (r['channel'] ?? '').toString();
    if (sid.isEmpty) continue;
    if (channel == 'email') {
      if (status == 'sent') {
        emailSent.putIfAbsent(sid, () => r);
      } else if (!emailProblem.containsKey(sid)) {
        final err = (r['error'] ?? '').toString().trim();
        emailProblem[sid] = status == 'skipped' ? (err.isEmpty ? 'No email address on file' : err) : (err.isEmpty ? 'Email failed' : err);
      }
    } else if (channel == 'whatsapp' && status == 'sent') {
      (waPhones[sid] ??= {}).add(last10((r['recipient'] ?? '').toString()));
    }
  }

  return {
    for (final s in roster.students)
      s.id: () {
        final targets = roster.targets[s.id] ?? const <RcTarget>[];
        final phones = waPhones[s.id] ?? const <String>{};
        final waSent = targets.where((t) => t.sent || sentHere.contains(t.key) || phones.contains(last10(t.phone))).length;
        final sent = emailSent[s.id];
        final emailed = sent != null || roster.emailedIds.contains(s.id);
        return RcStatus(
          emailed: emailed,
          emailedAt: DateTime.tryParse((sent?['sent_at'] ?? '').toString())?.toLocal(),
          emailedTo: (sent?['recipient'] as String?)?.trim().isNotEmpty == true ? (sent!['recipient'] as String).trim() : null,
          emailProblem: emailed ? null : emailProblem[s.id],
          waSent: waSent,
          waTotal: targets.length,
        );
      }(),
  };
}

bool rcMatches(RcStatus s, RcFilter f) => switch (f) {
      RcFilter.all => true,
      RcFilter.pending => s.untouched,
      RcFilter.emailed => s.emailed,
      RcFilter.failed => !s.emailed && s.emailProblem != null,
      RcFilter.waPending => s.waTotal > 0 && !s.waDone,
      RcFilter.noContact => s.noContact,
    };

/// Students matching [filter] and the search [query] (name, case-insensitive), roster order kept.
List<RcStudent> filterRcStudents(List<RcStudent> students, Map<String, RcStatus> statuses, RcFilter filter, String query) {
  final q = query.trim().toLowerCase();
  return [
    for (final s in students)
      if ((q.isEmpty || s.name.toLowerCase().contains(q)) && rcMatches(statuses[s.id] ?? const RcStatus(), filter)) s,
  ];
}

Map<RcFilter, int> rcFilterCounts(List<RcStudent> students, Map<String, RcStatus> statuses) => {
      for (final f in RcFilter.values) f: students.where((s) => rcMatches(statuses[s.id] ?? const RcStatus(), f)).length,
    };

/// The server builds share links from its configured app URL; a misconfigured server answered
/// `http://localhost:3000/...`, which opens nothing on a phone. Keep the path + token, use the API origin.
String fixReportCardLink(String link, String apiUrl) {
  final uri = Uri.tryParse(link.trim());
  if (uri == null || link.trim().isEmpty) return link;
  final local = uri.host.isEmpty || const {'localhost', '127.0.0.1', '0.0.0.0', '::1', '[::1]'}.contains(uri.host.toLowerCase());
  if (!local) return link.trim();
  final base = Uri.tryParse(apiUrl);
  if (base == null || base.host.isEmpty) return link.trim();
  // Uri.replace(port: null) keeps the old port (:3000); build a fresh Uri instead.
  return Uri(scheme: base.scheme, host: base.host, port: base.hasPort ? base.port : null, path: uri.path, query: uri.hasQuery ? uri.query : null).toString();
}
