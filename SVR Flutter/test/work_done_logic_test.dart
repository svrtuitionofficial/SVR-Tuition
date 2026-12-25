import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/work_done.dart';
import 'package:svr_tuition/models/work_done_entry.dart';

void main() {
  test('default privacy hides entry and notes', () {
    expect(defaultWorkDonePrivacy.showToStudent, isFalse);
    expect(defaultWorkDonePrivacy.showNotes, isFalse);
    expect(countVisibleFields(defaultWorkDonePrivacy), 6);
    expect(hasAnyVisibleField(defaultWorkDonePrivacy), isTrue);
  });

  test('validateWorkDoneDraft catches missing scope, subject, reversed time, empty privacy', () {
    expect(
      validateWorkDoneDraft(
        scopeType: 'batch',
        batchId: 'b1',
        studentId: null,
        entryDate: '2026-04-10',
        startTime: '17:00',
        endTime: '18:00',
        subject: 'Science',
        privacy: defaultWorkDonePrivacy,
      ),
      isEmpty,
    );

    final errs = validateWorkDoneDraft(
      scopeType: 'student',
      batchId: null,
      studentId: null,
      entryDate: 'bad',
      startTime: '18:00',
      endTime: '17:00',
      subject: '   ',
      privacy: const WorkDonePrivacyFlags(
        showToStudent: true,
        showSubject: false,
        showTiming: false,
        showTopic: false,
        showPortions: false,
        showPages: false,
        showTutor: false,
        showNotes: false,
      ),
    );
    expect(errs.containsKey('student_id'), isTrue);
    expect(errs.containsKey('entry_date'), isTrue);
    expect(errs.containsKey('subject'), isTrue);
    expect(errs.containsKey('end_time'), isTrue);
    expect(errs.containsKey('privacy'), isTrue);
  });

  test('expandBulkDates matches monthly calendar counts', () {
    expect(expandBulkDates(year: 2026, month: 4, anchorDate: '2026-04-10', bulkMode: WorkDoneBulkMode.single), ['2026-04-10']);
    expect(expandBulkDates(year: 2026, month: 4, anchorDate: '2026-04-10', bulkMode: WorkDoneBulkMode.saturdays), ['2026-04-04', '2026-04-11', '2026-04-18', '2026-04-25']);
    expect(expandBulkDates(year: 2026, month: 4, anchorDate: '2026-04-10', bulkMode: WorkDoneBulkMode.monFri).length, 22);
    expect(expandBulkDates(year: 2026, month: 4, anchorDate: '2026-04-10', bulkMode: WorkDoneBulkMode.allMonth).length, 30);
    expect(expandBulkDates(year: 2026, month: 4, anchorDate: '2026-04-01', bulkMode: WorkDoneBulkMode.weekdays, selectedWeekdays: const [1, 3]).length, 9);
  });

  test('preview and calendar events exclude hidden/null fields', () {
    final hidden = buildSharedWorkDonePreview(
      subject: 'Science',
      startTime: '17:00',
      endTime: '18:00',
      topic: 'Optics',
      portionsCompleted: 'Sec 1',
      pagesCompleted: '45-52',
      notes: 'Private',
      privacy: defaultWorkDonePrivacy,
      tutorName: 'Meena',
    );
    expect(hidden, 'Hidden from students and parents');

    final partial = buildSharedWorkDonePreview(
      subject: 'Science',
      startTime: '17:00',
      endTime: '18:00',
      topic: 'Optics',
      portionsCompleted: 'Sec 1',
      pagesCompleted: '45-52',
      notes: 'Private',
      privacy: const WorkDonePrivacyFlags(
        showToStudent: true,
        showSubject: true,
        showTiming: false,
        showTopic: false,
        showPortions: false,
        showPages: false,
        showTutor: false,
        showNotes: false,
      ),
      tutorName: 'Meena',
    );
    expect(partial, 'Science');

    final events = buildSharedWorkDoneEvents(const [
      SharedWorkDoneEntry(
        id: 'w1',
        scopeType: 'batch',
        batchId: 'b1',
        batchName: 'Class 8',
        entryDate: '2026-04-10',
        startTime: '17:00',
        endTime: '18:00',
        subject: 'Science',
        pagesCompleted: '45-52',
        updatedAt: '2026-04-10T12:00:00Z',
      ),
    ]);
    expect(events.length, 1);
    expect(events.first.title, 'Science');
    expect(events.first.description, 'Class 8 • Pages: 45-52');
    expect(events.first.category, 'Work Done');
  });
}
