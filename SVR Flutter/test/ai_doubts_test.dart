import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/ai_doubts.dart';
import 'package:svr_tuition/models/models.dart';

DoubtReply _reply(String id, {String? sender, bool ai = false}) =>
    DoubtReply.fromJson({'id': id, 'doubt_id': 'd1', 'sender_id': sender, 'text': 'x', 'is_ai': ai});

void main() {
  test('AI replies are recognised by is_ai (rows from before the migration are human)', () {
    final replies = [_reply('1', ai: true), _reply('2', sender: 's1'), DoubtReply.fromJson({'id': '3', 'sender_id': 't1', 'text': 'y'})];
    expect(replies.map(isAiReply), [true, false, false]);
    expect(aiReplyCount(replies), 1);
  });

  test('profile lookup skips AI rows (no sender, not a uuid) and duplicates', () {
    final ids = senderIdsToResolve('s1', [_reply('1', ai: true), _reply('2', sender: 's1'), _reply('3', sender: 't1')]);
    expect(ids, ['s1', 't1']);
  });

  test('only the student can ask, while open, under the cap, one call at a time', () {
    bool can({bool student = true, DoubtStatus status = DoubtStatus.open, int ai = 0, bool pending = false}) =>
        canAskAi(isStudent: student, status: status, aiReplies: ai, pending: pending);
    expect(can(), isTrue);
    expect(can(ai: kMaxAiRepliesPerDoubt - 1), isTrue);
    expect(can(ai: kMaxAiRepliesPerDoubt), isFalse);
    expect(can(student: false), isFalse);
    expect(can(status: DoubtStatus.resolved), isFalse);
    expect(can(pending: true), isFalse);
  });

  test('a second call for the same doubt is a no-op while one is in flight', () async {
    aiPendingDoubts.value = {'d1'};
    addTearDown(() => aiPendingDoubts.value = const {});
    expect(await askAiTutor('d1'), isNull);
    expect(aiPendingDoubts.value, {'d1'});
  });
}
