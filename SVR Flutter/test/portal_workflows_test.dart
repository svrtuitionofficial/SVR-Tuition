import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/components/chat/chat_message.dart';
import 'package:svr_tuition/data/repositories/portal_workflows_repository.dart';
import 'package:svr_tuition/domain/models/portal_workflows_models.dart';
import 'package:svr_tuition/lib/calendar_events.dart';
import 'package:svr_tuition/models/tuition_timing.dart';
import 'package:svr_tuition/ui/features/attendance/view_models/multi_day_attendance_view_model.dart';

void main() {
  test('received chat edit keeps delivery state and survives caching', () {
    final original = ChatMessage.fromJson({'id': 'm', 'text': 'Before', 'is_read': true, 'created_at': '2026-12-16T10:00:00Z'});
    final edited = applyMessageUpdate(original, {'text': 'After', 'edited_at': '2026-12-16T10:01:00Z'});
    final restored = ChatMessage.fromJson(edited.toJson());
    expect(restored.text, 'After');
    expect(restored.isRead, true);
    expect(restored.editedAt, '2026-12-16T10:01:00Z');
  });

  test('daily subject survives cache, appears in calendar, and empty description stays null', () {
    final timing = TuitionTiming.fromJson({
      'id': 't',
      'date': '2026-12-16',
      'morning_active': true,
      'morning_start_time': '06:00',
      'morning_subject': 'Maths',
      'morning_notes': 'Fractions',
    });
    expect(TuitionTiming.fromJson(timing.toJson()).morningSubject, 'Maths');
    final events = buildDailyTuitionTimingEvents([timing.toJson()]);
    expect(events.single.description, 'Maths · Fractions');

    final emptyEvents = buildDailyTuitionTimingEvents([
      {'id': 't2', 'date': '2026-12-16', 'morning_active': true, 'morning_start_time': '06:00'},
    ]);
    expect(emptyEvents.single.description, isNull);
  });

  test('QuizReview parses safely with null answers or out-of-range indices', () {
    final review = QuizReview.fromRpcJson({
      'score': 2,
      'max_score': 3,
      'questions': [
        {'prompt': 'Q1', 'options': ['A', 'B'], 'correctIndex': 1, 'points': 2},
        {'prompt': 'Q2', 'options': ['X', 'Y'], 'correctIndex': -1, 'points': 1},
      ],
      'answers': [1],
    });
    expect(review.questions.length, 2);
    expect(review.questions[0].isCorrect, isTrue);
    expect(review.questions[0].earnedPoints, 2);
    expect(review.questions[1].hasValidKey, isFalse);
    expect(review.questions[1].selectedLabel, 'Unanswered');
  });

  test('last seen formatter produces WhatsApp-style labels', () {
    final now = DateTime(2026, 12, 16, 18, 0);
    final today = DateTime(2026, 12, 16, 14, 30).toUtc().toIso8601String();
    final yesterday = DateTime(2026, 12, 15, 9, 15).toUtc().toIso8601String();
    expect(PortalWorkflowsRepository.formatLastSeenLabel(today, now: now), startsWith('Last seen today at '));
    expect(PortalWorkflowsRepository.formatLastSeenLabel(yesterday, now: now), startsWith('Last seen yesterday at '));
    expect(PortalWorkflowsRepository.formatLastSeenLabel(null, now: now), isNull);
  });

  test('MultiDayAttendanceViewModel skips Sundays when enabled and validates range', () {
    final vm = MultiDayAttendanceViewModel();
    addTearDown(vm.dispose);
    // 2026-12-12 (Sat) .. 2026-12-14 (Mon); 2026-12-13 is Sunday
    vm.addRange(DateTime(2026, 12, 12), DateTime(2026, 12, 14));
    expect(vm.selectedDates, ['2026-12-12', '2026-12-14']);
    vm.clearDates();
    vm.setSkipSundays(false);
    vm.addRange(DateTime(2026, 12, 12), DateTime(2026, 12, 14));
    expect(vm.selectedDates, ['2026-12-12', '2026-12-13', '2026-12-14']);
  });
}
