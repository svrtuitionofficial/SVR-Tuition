// Chat bubbles at 320×568 @1.6×, 360×780 and 800×1280: every content shape (short, long, file, deleted,
// failed, empty) must shrink-wrap without overflow now that the bubble lays out without IntrinsicWidth.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/chat/chat_composer.dart';
import 'package:svr_tuition/components/chat/chat_message.dart';
import 'package:svr_tuition/components/chat/message_bubble.dart';

// + 1280×800: tablets and unfolded foldables now rotate to landscape.
const _sizes = [(Size(320, 568), 1.6), (Size(360, 780), 1.0), (Size(800, 1280), 1.0), (Size(1280, 800), 1.0)];
const _peer = ConversationPeer(id: 'p', name: 'Lakshmi Narayanan Subramaniam', roleLabel: 'Faculty');

ChatMessage _msg(String id, {String? text, String? file, bool mine = false, bool failed = false, String? deletedAt, String? replyTo}) => ChatMessage(
      id: id,
      senderId: mine ? 'me' : 'p',
      receiverId: mine ? 'p' : 'me',
      text: text,
      attachmentUrl: file == null ? null : 'https://example.com/$file',
      attachmentName: file,
      createdAt: '2026-09-27T10:05:00Z',
      isFailed: failed,
      deletedAt: deletedAt,
      replyToId: replyTo,
    );

final _messages = [
  _msg('1', text: 'ok'),
  _msg('2', text: 'ok', mine: true),
  _msg('3', text: 'Sir, could you please explain question 4 of the trigonometry worksheet again? I could not follow the substitution step at all.'),
  _msg('4', text: 'Supercalifragilisticexpialidocious-unbroken-token-that-never-wraps-at-a-space', mine: true),
  _msg('5', file: 'Chapter-9-Heights-and-Distances-Revision-Worksheet.pdf', mine: true),
  _msg('6', file: 'answers.docx', text: 'Here is my attempt'),
  _msg('7', deletedAt: '2026-09-27T10:06:00Z'),
  _msg('8', text: 'Did this send?', mine: true, failed: true),
  _msg('9', mine: true),
  // Reply quotes: resolved long text, a file, a deleted original, and one outside the loaded page.
  _msg('10', text: 'ok', mine: true, replyTo: '3'),
  _msg('11', text: 'Got it', replyTo: '5'),
  _msg('12', text: 'Why was that removed?', mine: true, replyTo: '7'),
  _msg('13', text: 'ok', replyTo: 'not-in-page'),
];
final _byId = {for (final m in _messages) m.id: m};

/// The test font draws every glyph 1 em wide (about twice Roboto); load the SDK's Roboto like the other layout tests.
Future<void> _loadRoboto() async {
  final dir = Directory('${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  final loader = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-black.ttf']) {
    final file = File('${dir.path}/$f');
    if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

void main() {
  setUpAll(_loadRoboto);
  for (final (size, scale) in _sizes) {
    testWidgets('chat bubbles fit ${size.width.toInt()}×${size.height.toInt()} @${scale}x', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: app!),
          home: Scaffold(
            // Eager (not a lazy ListView) so every bubble lays out, even below a 568 px fold.
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                for (final m in _messages)
                  MessageBubble(
                    message: m,
                    mine: m.senderId == 'me',
                    peer: _peer,
                    readReceipts: true,
                    authHeaders: null,
                    onOpenProfile: () {},
                    onOpenLightbox: (_) {},
                    onRetry: (_) {},
                    onDiscard: (_) {},
                    onReply: (_) {},
                    replyTo: m.replyToId == null ? null : _byId[m.replyToId],
                  ),
                // Composer with the reply bar open over the longest message.
                ChatComposer(
                  controller: TextEditingController(),
                  peerFirstName: 'Lakshmi',
                  sending: false,
                  onSend: () {},
                  onAttach: () {},
                  replyTo: ValueNotifier((message: _messages[2], sender: _peer.name)),
                ),
              ]),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Original message not loaded'), findsOneWidget);
      expect(find.text('Deleted message'), findsOneWidget);
      expect(find.byType(ReplyPreviewBar), findsOneWidget);
    });
  }
}
