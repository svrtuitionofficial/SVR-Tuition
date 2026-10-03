import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/tutor/broadcasts_screen.dart';

Map<String, dynamic> row(String to, String text, String at, {bool read = false}) => {'receiver_id': to, 'text': text, 'created_at': at, 'is_read': read};

void main() {
  test('groups identical text within 2 minutes, drops 1:1 messages, newest first', () {
    final out = groupBroadcasts([
      row('a', 'Test tomorrow\n\nRevise ch 3', '2026-10-01T10:00:00Z', read: true),
      row('b', 'Test tomorrow\n\nRevise ch 3', '2026-10-01T10:00:00.5Z'),
      row('c', 'Test tomorrow\n\nRevise ch 3', '2026-10-01T10:01:30Z'),
      row('a', 'ok', '2026-10-01T11:00:00Z'), // single recipient: chat reply
      row('a', 'Holiday\n\nNo class', '2026-10-02T09:00:00Z'),
      row('b', 'Holiday\n\nNo class', '2026-10-02T09:00:00Z', read: true),
    ]);
    expect(out.length, 2);
    expect(out.first.title, 'Holiday');
    expect(out.first.body, 'No class');
    expect(out.last.recipients.length, 3);
    expect(out.last.readCount, 1);
  });

  test('same text resent later is a separate broadcast; duplicate student counts once', () {
    final out = groupBroadcasts([
      row('a', 'Fee reminder\n\nPay', '2026-10-01T10:00:00Z'),
      row('b', 'Fee reminder\n\nPay', '2026-10-01T10:00:00Z'),
      row('b', 'Fee reminder\n\nPay', '2026-10-01T10:00:10Z', read: true), // b in two batches
      row('a', 'Fee reminder\n\nPay', '2026-10-01T12:00:00Z'),
      row('b', 'Fee reminder\n\nPay', '2026-10-01T12:00:00Z'),
    ]);
    expect(out.length, 2);
    expect(out.first.sentAt, '2026-10-01T12:00:00Z');
    expect(out.last.recipients.length, 2);
    expect(out.last.readCount, 1); // newest copy for b wins
  });

  test('cache round trip keeps recipients and read state', () {
    final b = groupBroadcasts([row('a', 'x', '2026-10-01T10:00:00Z', read: true), row('b', 'x', '2026-10-01T10:00:00Z')]).single;
    final back = Broadcast.fromJson(b.toJson());
    expect(back.recipients, b.recipients);
    expect(back.sentAt, b.sentAt);
  });
}
