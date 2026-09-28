// Chat reply / search / typing: the pure helpers plus the reply flow through a real ConversationView
// (peerOnline: null keeps typing — and so Supabase — out of the picture).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/chat/chat_composer.dart';
import 'package:svr_tuition/components/chat/chat_sheets.dart';
import 'package:svr_tuition/components/chat/conversation_view.dart';
import 'package:svr_tuition/lib/chat_typing.dart';

const _peer = ConversationPeer(id: 'p', name: 'Lakshmi', roleLabel: 'Faculty');

ChatMessage _m(String id, String? text, {String sender = 'p', String at = '2026-09-27T10:00:00Z', String? deletedAt}) =>
    ChatMessage(id: id, senderId: sender, receiverId: sender == 'p' ? 'me' : 'p', text: text, createdAt: at, deletedAt: deletedAt);

void main() {
  test('replyToId round-trips and survives copyWith', () {
    final m = ChatMessage.fromJson({'id': 'a', 'sender_id': 'me', 'receiver_id': 'p', 'text': 'hi', 'created_at': '2026-09-27T10:00:00Z', 'reply_to_id': 'b'});
    expect(m.replyToId, 'b');
    expect(ChatMessage.fromJson(m.toJson()).replyToId, 'b');
    expect(m.copyWith(isPending: true).replyToId, 'b');
    expect(ChatMessage.fromJson({'id': 'x'}).replyToId, isNull);
  });

  test('snippet, sender label and typing channel name', () {
    expect(chatSnippet(_m('1', '  line one\n\nline   two ')), 'line one line two');
    expect(chatSenderLabel(_m('1', 'x'), _peer), 'Lakshmi');
    expect(chatSenderLabel(_m('1', 'x', sender: 'me'), _peer), 'You');
    expect(typingChannelName('zz', 'aa'), 'typing:aa:zz');
    expect(typingChannelName('aa', 'zz'), typingChannelName('zz', 'aa'));
  });

  test('search: loaded hits skip deleted, merge dedupes and sorts newest first', () {
    final loaded = [_m('1', 'Homework doubt', at: '2026-09-27T09:00:00Z'), _m('2', null, deletedAt: 'x'), _m('3', 'no match')];
    final local = searchLoadedMessages(loaded, 'HOMEWORK');
    expect(local.map((m) => m.id), ['1']);
    final remote = [_m('1', 'Homework doubt', at: '2026-09-27T09:00:00Z'), _m('9', 'old homework', at: '2026-01-01T00:00:00Z'), _m('8', 'new homework', at: '2026-09-27T11:00:00+00:00')];
    expect(mergeChatSearch(local, remote).map((m) => m.id), ['8', '1', '9']);
  });

  test('highlightMatch marks the match and trims a long lead-in', () {
    const hit = TextStyle(fontWeight: FontWeight.w800);
    final span = highlightMatch('${'x' * 50} find ME here', 'me', hit);
    final parts = span.children!.cast<TextSpan>();
    expect(parts[1].text, 'ME');
    expect(parts[0].text!.startsWith('…'), isTrue);
    expect(highlightMatch('nothing', 'zz', hit).text, 'nothing');
  });

  // Header now carries search + info + refresh; with the reply bar open the whole view must still fit.
  for (final (size, scale) in [(const Size(320, 568), 1.6), (const Size(360, 780), 1.0), (const Size(800, 1280), 1.0), (const Size(1280, 800), 1.0)]) {
    testWidgets('conversation view fits ${size.width.toInt()}x${size.height.toInt()} @${scale}x', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
          home: Scaffold(body: _view((_, _) async {})),
        ),
      ));
      await tester.pump();
      await tester.longPress(find.text('Sir, question 4 please'));
      await tester.pump();
      expect(find.byType(ReplyPreviewBar), findsOneWidget);
      expect(find.text('Original message not loaded'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('long-press → reply bar → send carries reply_to_id, bar clears', (tester) async {
    final sent = <(String, String?)>[];
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: Scaffold(body: _view((t, r) async => sent.add((t, r)))))));
    await tester.pump();
    expect(find.byType(ReplyPreviewBar), findsNothing);

    await tester.longPress(find.text('Sir, question 4 please'));
    await tester.pump();
    expect(find.byType(ReplyPreviewBar), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Here it is');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send message'));
    await tester.pump();
    expect(sent, [('Here it is', 'm1')]);
    expect(find.byType(ReplyPreviewBar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Widget _view(Future<void> Function(String, String?) onSend) => ConversationView(
      myId: 'me',
      peer: const ConversationPeer(id: 'p', name: 'Lakshmi Narayanan Subramaniam', roleLabel: 'Faculty'),
      messages: [
        _m('m1', 'Sir, question 4 please'),
        ChatMessage(id: 'm2', senderId: 'me', receiverId: 'p', text: 'Sure', createdAt: '2026-09-27T10:01:00Z', replyToId: 'gone'),
      ],
      loading: false,
      quickPrompts: const [],
      accent: Colors.indigo,
      emptyCopy: const EmptyCopy(title: 't', subtitle: 's'),
      onSendText: onSend,
      onPickAttachment: () async {},
      onRetry: (_) {},
      onDiscard: (_) {},
      onRefresh: () {},
    );
