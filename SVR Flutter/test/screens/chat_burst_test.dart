// Chat under load: a burst of incoming messages and a storm of read receipts must reuse every bubble whose
// message did not change (same widget instance → Flutter skips its build), at every screen size.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/chat/conversation_view.dart';
import 'package:svr_tuition/components/chat/message_bubble.dart';
import 'package:svr_tuition/components/chat/use_chat_thread.dart';

const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(412, 915), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];

ChatMessage _m(int i, {String sender = 'p'}) => ChatMessage(
      id: 'm$i',
      senderId: sender,
      receiverId: sender == 'p' ? 'me' : 'p',
      text: 'Message number $i',
      createdAt: DateTime.utc(2026, 9, 27, 10).add(Duration(seconds: i)).toIso8601String(),
    );

/// Holds the thread like a chat screen does; the test pushes new lists into it.
class _Host extends StatefulWidget {
  final List<ChatMessage> initial;
  const _Host(this.initial);
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late var messages = widget.initial;
  void set(List<ChatMessage> next) => setState(() => messages = next);

  @override
  Widget build(BuildContext context) => ConversationView(
        myId: 'me',
        peer: const ConversationPeer(id: 'p', name: 'Lakshmi Narayanan Subramaniam', roleLabel: 'Faculty'),
        messages: messages,
        loading: false,
        quickPrompts: const [],
        accent: Colors.indigo,
        emptyCopy: const EmptyCopy(title: 't', subtitle: 's'),
        onSendText: (_, _) async {},
        onPickAttachment: () async {},
        onRetry: (_) {},
        onDiscard: (_) {},
        onRefresh: () {},
      );
}

Future<_HostState> _pump(WidgetTester tester, List<ChatMessage> initial, {Size size = const Size(360, 780), double scale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
      home: Scaffold(body: _Host(initial)),
    ),
  ));
  await tester.pump();
  return tester.state<_HostState>(find.byType(_Host));
}

/// Mounted bubbles by message id.
Map<String, MessageBubble> _bubbles(WidgetTester tester) => {for (final b in tester.widgetList<MessageBubble>(find.byType(MessageBubble))) b.message.id: b};

void main() {
  testWidgets('a burst of incoming messages reuses every bubble already on screen', (tester) async {
    var thread = [for (var i = 0; i < 30; i++) _m(i, sender: i.isEven ? 'p' : 'me')];
    final host = await _pump(tester, thread);
    var before = _bubbles(tester);
    expect(before, isNotEmpty);

    var reused = 0;
    // 5 frames, 3 messages each (realtime delivers a backlog in one go after a reconnect).
    for (var frame = 0; frame < 5; frame++) {
      thread = [...thread, for (var k = 0; k < 3; k++) _m(thread.length + k)];
      host.set(thread);
      await tester.pump();
      final after = _bubbles(tester);
      for (final id in after.keys) {
        if (before[id] case final old?) {
          expect(identical(after[id], old), isTrue, reason: 'bubble $id was rebuilt by frame $frame');
          reused++;
        }
      }
      expect(after.keys, contains(thread.last.id));
      before = after;
    }
    expect(reused, greaterThan(10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a storm of read receipts rebuilds only the messages it touched', (tester) async {
    final thread = [for (var i = 0; i < 12; i++) _m(i, sender: 'me')];
    final host = await _pump(tester, thread, size: const Size(412, 915));
    final before = _bubbles(tester);

    // The peer opened the chat: one UPDATE row per message, for this thread and for another conversation.
    final receipts = {
      for (final i in [8, 9, 10, 11]) 'm$i': {'id': 'm$i', 'is_read': true, 'delivered_at': '2026-09-27T10:05:00Z'},
      'other-thread': {'id': 'other-thread', 'is_read': true},
    };
    final patched = patchMessages(thread, receipts);
    host.set(patched);
    await tester.pump();
    final after = _bubbles(tester);
    for (final id in after.keys) {
      final touched = receipts.containsKey(id);
      expect(identical(after[id], before[id]), !touched, reason: id);
    }
    expect(after['m11']!.message.isRead, isTrue);

    // Receipts for messages that are not in this thread change nothing at all: the same list comes back.
    expect(identical(patchMessages(patched, {'other-thread': {'id': 'other-thread', 'is_read': true}}), patched), isTrue);
    expect(identical(patchMessages(patched, receipts), patched), isTrue); // replayed receipts
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in _sizes) {
    testWidgets('thread with a burst fits ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      final long = ChatMessage(
        id: 'long',
        senderId: 'p',
        receiverId: 'me',
        text: 'Please bring the geometry box tomorrow; we will construct tangents to a circle and I will check the homework from exercise 11.2 before the class starts.',
        createdAt: '2026-09-27T09:00:00Z',
      );
      final host = await _pump(tester, [long, for (var i = 0; i < 6; i++) _m(i)], size: size, scale: scale);
      host.set([...host.messages, for (var i = 6; i < 14; i++) _m(i, sender: i.isEven ? 'p' : 'me')]);
      await tester.pump();
      expect(find.text('Message number 13'), findsOneWidget);
      // Header actions: labelled, and taller than they look.
      for (final label in ['Search conversation', 'Refresh conversation']) {
        expect(tester.getSize(find.bySemanticsLabel(label)).height, greaterThanOrEqualTo(48), reason: label);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
