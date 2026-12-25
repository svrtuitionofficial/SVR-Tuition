String? _asStr(Object? v) => v is String ? v : v?.toString();
String _strOr(Object? v, String fallback) => v is String ? v : (v?.toString() ?? fallback);
bool _asBool(Object? v) => v == true || v == 'true' || v == 1;

/// Staff-side full row from `public.work_done_entries`.
class WorkDoneEntry {
  final String id;
  final String scopeType; // 'batch' | 'student'
  final String? batchId;
  final String? studentId;
  final String? chapterId;
  final String entryDate; // YYYY-MM-DD
  final String? startTime; // HH:MM
  final String? endTime; // HH:MM
  final String subject;
  final String? topic;
  final String? portionsCompleted;
  final String? pagesCompleted;
  final String? notes;
  final String? tutorId;
  final String? tutorNameSnapshot;
  final bool showToStudent;
  final bool showSubject;
  final bool showTiming;
  final bool showTopic;
  final bool showPortions;
  final bool showPages;
  final bool showTutor;
  final bool showNotes;
  final String? createdBy;
  final String? updatedBy;
  final String createdAt;
  final String updatedAt;

  const WorkDoneEntry({
    required this.id,
    required this.scopeType,
    this.batchId,
    this.studentId,
    this.chapterId,
    required this.entryDate,
    this.startTime,
    this.endTime,
    required this.subject,
    this.topic,
    this.portionsCompleted,
    this.pagesCompleted,
    this.notes,
    this.tutorId,
    this.tutorNameSnapshot,
    required this.showToStudent,
    required this.showSubject,
    required this.showTiming,
    required this.showTopic,
    required this.showPortions,
    required this.showPages,
    required this.showTutor,
    required this.showNotes,
    this.createdBy,
    this.updatedBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory WorkDoneEntry.fromJson(Map<String, dynamic> j) => WorkDoneEntry(
        id: _strOr(j['id'], ''),
        scopeType: _strOr(j['scope_type'], 'batch'),
        batchId: _asStr(j['batch_id']),
        studentId: _asStr(j['student_id']),
        chapterId: _asStr(j['chapter_id']),
        entryDate: _strOr(j['entry_date'], ''),
        startTime: _asStr(j['start_time']),
        endTime: _asStr(j['end_time']),
        subject: _strOr(j['subject'], ''),
        topic: _asStr(j['topic']),
        portionsCompleted: _asStr(j['portions_completed']),
        pagesCompleted: _asStr(j['pages_completed']),
        notes: _asStr(j['notes']),
        tutorId: _asStr(j['tutor_id']),
        tutorNameSnapshot: _asStr(j['tutor_name_snapshot']),
        showToStudent: _asBool(j['show_to_student']),
        showSubject: j['show_subject'] == null ? true : _asBool(j['show_subject']),
        showTiming: j['show_timing'] == null ? true : _asBool(j['show_timing']),
        showTopic: j['show_topic'] == null ? true : _asBool(j['show_topic']),
        showPortions: j['show_portions'] == null ? true : _asBool(j['show_portions']),
        showPages: j['show_pages'] == null ? true : _asBool(j['show_pages']),
        showTutor: j['show_tutor'] == null ? true : _asBool(j['show_tutor']),
        showNotes: _asBool(j['show_notes']),
        createdBy: _asStr(j['created_by']),
        updatedBy: _asStr(j['updated_by']),
        createdAt: _strOr(j['created_at'], ''),
        updatedAt: _strOr(j['updated_at'], ''),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'scope_type': scopeType,
        'batch_id': batchId,
        'student_id': studentId,
        'chapter_id': chapterId,
        'entry_date': entryDate,
        'start_time': startTime,
        'end_time': endTime,
        'subject': subject,
        'topic': topic,
        'portions_completed': portionsCompleted,
        'pages_completed': pagesCompleted,
        'notes': notes,
        'tutor_id': tutorId,
        'tutor_name_snapshot': tutorNameSnapshot,
        'show_to_student': showToStudent,
        'show_subject': showSubject,
        'show_timing': showTiming,
        'show_topic': showTopic,
        'show_portions': showPortions,
        'show_pages': showPages,
        'show_tutor': showTutor,
        'show_notes': showNotes,
        'created_by': createdBy,
        'updated_by': updatedBy,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  WorkDoneEntry copyWith({
    bool? showToStudent,
    bool? showSubject,
    bool? showTiming,
    bool? showTopic,
    bool? showPortions,
    bool? showPages,
    bool? showTutor,
    bool? showNotes,
  }) =>
      WorkDoneEntry(
        id: id,
        scopeType: scopeType,
        batchId: batchId,
        studentId: studentId,
        chapterId: chapterId,
        entryDate: entryDate,
        startTime: startTime,
        endTime: endTime,
        subject: subject,
        topic: topic,
        portionsCompleted: portionsCompleted,
        pagesCompleted: pagesCompleted,
        notes: notes,
        tutorId: tutorId,
        tutorNameSnapshot: tutorNameSnapshot,
        showToStudent: showToStudent ?? this.showToStudent,
        showSubject: showSubject ?? this.showSubject,
        showTiming: showTiming ?? this.showTiming,
        showTopic: showTopic ?? this.showTopic,
        showPortions: showPortions ?? this.showPortions,
        showPages: showPages ?? this.showPages,
        showTutor: showTutor ?? this.showTutor,
        showNotes: showNotes ?? this.showNotes,
        createdBy: createdBy,
        updatedBy: updatedBy,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
}

/// Student/Parent redacted projection row returned by `public.get_shared_work_done`.
class SharedWorkDoneEntry {
  final String id;
  final String scopeType;
  final String? batchId;
  final String? batchName;
  final String? studentId;
  final String entryDate;
  final String? startTime;
  final String? endTime;
  final String? subject;
  final String? topic;
  final String? portionsCompleted;
  final String? pagesCompleted;
  final String? notes;
  final String? tutorName;
  final String updatedAt;

  const SharedWorkDoneEntry({
    required this.id,
    required this.scopeType,
    this.batchId,
    this.batchName,
    this.studentId,
    required this.entryDate,
    this.startTime,
    this.endTime,
    this.subject,
    this.topic,
    this.portionsCompleted,
    this.pagesCompleted,
    this.notes,
    this.tutorName,
    required this.updatedAt,
  });

  factory SharedWorkDoneEntry.fromJson(Map<String, dynamic> j) => SharedWorkDoneEntry(
        id: _strOr(j['id'], ''),
        scopeType: _strOr(j['scope_type'], 'batch'),
        batchId: _asStr(j['batch_id']),
        batchName: _asStr(j['batch_name']),
        studentId: _asStr(j['student_id']),
        entryDate: _strOr(j['entry_date'], ''),
        startTime: _asStr(j['start_time']),
        endTime: _asStr(j['end_time']),
        subject: _asStr(j['subject']),
        topic: _asStr(j['topic']),
        portionsCompleted: _asStr(j['portions_completed']),
        pagesCompleted: _asStr(j['pages_completed']),
        notes: _asStr(j['notes']),
        tutorName: _asStr(j['tutor_name']),
        updatedAt: _strOr(j['updated_at'], ''),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'scope_type': scopeType,
        'batch_id': batchId,
        'batch_name': batchName,
        'student_id': studentId,
        'entry_date': entryDate,
        'start_time': startTime,
        'end_time': endTime,
        'subject': subject,
        'topic': topic,
        'portions_completed': portionsCompleted,
        'pages_completed': pagesCompleted,
        'notes': notes,
        'tutor_name': tutorName,
        'updated_at': updatedAt,
      };
}
