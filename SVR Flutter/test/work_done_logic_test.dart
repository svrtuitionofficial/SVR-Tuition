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

  test('WhatsApp message redacts drafts & unchecked fields and previousWeekMonday handles Sunday', () {
    final msg = formatWorkDoneWhatsAppMessage(const [
      WorkDoneEntry(
        id: '1',
        scopeType: 'batch',
        batchId: 'b1',
        entryDate: '2026-04-10',
        subject: 'Secret Draft',
        showToStudent: false,
        showSubject: true,
        showTiming: true,
        showTopic: true,
        showPortions: true,
        showPages: true,
        showTutor: true,
        showNotes: false,
        createdAt: '',
        updatedAt: '',
      ),
      WorkDoneEntry(
        id: '2',
        scopeType: 'batch',
        batchId: 'b1',
        entryDate: '2026-04-10',
        startTime: '17:00',
        endTime: '18:00',
        subject: 'Science',
        topic: 'Optics',
        pagesCompleted: '45-52',
        notes: 'Private note',
        showToStudent: true,
        showSubject: true,
        showTiming: true,
        showTopic: false,
        showPortions: false,
        showPages: true,
        showTutor: false,
        showNotes: false,
        createdAt: '',
        updatedAt: '',
      ),
    ], 'Class 8', '2026-04-10');

    expect(msg, contains('*Science*'));
    expect(msg, contains('Pages: 45-52'));
    expect(msg, isNot(contains('Secret Draft')));
    expect(msg, isNot(contains('Optics')));
    expect(msg, isNot(contains('Private note')));
    expect(previousWeekMonday('2026-04-15'), '2026-04-06');
    expect(previousWeekMonday('2026-04-12'), '2026-03-30');
    expect(previousDayIso('2026-05-01'), '2026-04-30');
    expect(previousDayIso('2026-04-15'), '2026-04-14');

    final monthly = formatWorkDoneWhatsAppMonthlyMessage(const [
      WorkDoneEntry(
        id: 'm2',
        scopeType: 'batch',
        batchId: 'b1',
        entryDate: '2026-04-02',
        subject: 'Maths',
        notes: 'Secret',
        showToStudent: true,
        showSubject: true,
        showTiming: true,
        showTopic: true,
        showPortions: true,
        showPages: true,
        showTutor: true,
        showNotes: false,
        createdAt: '',
        updatedAt: '',
      ),
      WorkDoneEntry(
        id: 'm1',
        scopeType: 'batch',
        batchId: 'b1',
        entryDate: '2026-04-01',
        subject: 'Science',
        showToStudent: true,
        showSubject: true,
        showTiming: true,
        showTopic: true,
        showPortions: true,
        showPages: true,
        showTutor: true,
        showNotes: false,
        createdAt: '',
        updatedAt: '',
      ),
      WorkDoneEntry(
        id: 'm0',
        scopeType: 'batch',
        batchId: 'b1',
        entryDate: '2026-04-01',
        subject: 'Hidden Draft',
        showToStudent: false,
        showSubject: true,
        showTiming: true,
        showTopic: true,
        showPortions: true,
        showPages: true,
        showTutor: true,
        showNotes: false,
        createdAt: '',
        updatedAt: '',
      ),
    ], 'Class 8', 'April 2026');
    expect(monthly.indexOf('*2026-04-01*'), lessThan(monthly.indexOf('*2026-04-02*')));
    expect(monthly, contains('Science'));
    expect(monthly, contains('Maths'));
    expect(monthly, isNot(contains('Hidden Draft')));
    expect(monthly, isNot(contains('Secret')));
  });
}
