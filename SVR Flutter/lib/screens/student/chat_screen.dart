import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../components/chat/conversation_view.dart';
import '../../components/chat/use_chat_thread.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../lib/device_profile.dart';
import '../../lib/offline_queue.dart';
import '../../lib/file_validation.dart' show PickedFile;
import '../../lib/upload.dart';
import '../../navigation/role_nav.dart';
import '../../lib/chat_presence.dart';
import '../../models/profile.dart';
import '../../ui/ui.dart';

const studentQuickPrompts = [
  "⏰ What is today's tuition timing?",
  '📅 Is there tuition class today?',
  "📚 I have a doubt in today's homework",
  '❓ Could you clarify question #4?',
  '⏰ When is our next test session?',
  '🙏 Thank you so much for your help!',
];

class StudentChatScreen extends HookConsumerWidget {
  final String tutorId;
  final String? tutorName;
  final String? tutorEmail;
  const StudentChatScreen({super.key, required this.tutorId, this.tutorName, this.tutorEmail});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    final me = profile?.id ?? '';
    final toast = ref.read(toastProvider);
    final sending = useState(false);

    // Privacy (WhatsApp rules): blue ticks / online only when both sides allow it.
    final peerPrivacy = useChatPrivacy(tutorId);
    final myReceipts = profile?.showReadReceipts ?? true;
    final myOnline = profile?.showOnlineStatus ?? true;
    // Lite phones listen for the tutor's presence but skip their own heartbeat.
    final broadcast = ref.watch(perfProvider.select((p) => p.presenceBroadcast));
    // Single-peer presence: the thread rebuilds only when this tutor comes online or leaves.
    final tutorOnline = usePeerOnline(me, tutorId, myOnline && broadcast && me.isNotEmpty);
    final peerOnline = myOnline && peerPrivacy.onlineStatus ? tutorOnline : null;

    // Delivered (double grey tick) is stamped safely if column exists
    final markDelivered = useCallback(() {
      supabase
          .from('messages')
          .update({'delivered_at': DateTime.now().toUtc().toIso8601String()})
          .eq('sender_id', tutorId)
          .eq('receiver_id', me)
          .isFilter('delivered_at', null)
          .then((_) {}, onError: (_) {});
    }, [tutorId, me]);

    final markRead = useCallback(() {
      supabase.from('messages').update({'is_read': true}).eq('sender_id', tutorId).eq('receiver_id', me).eq('is_read', false).then((_) {}, onError: (_) {});
    }, [tutorId, me]);

    // Cached thread paints instantly; the newest page merges in behind it. Two blind UPDATEs per load replicate
    // back through the bell + notifications channels, so they only go out when the page holds an
    // undelivered / unread message from the tutor.
    final thread = useChatThread(
      me,
      tutorId,
      onPage: (page) {
        final fromTutor = page.where((m) => m.senderId == tutorId);
        if (fromTutor.any((m) => m.deliveredAt == null || m.deliveredAt!.isEmpty)) markDelivered();
        if (fromTutor.any((m) => !m.isRead)) markRead();
      },
      onError: () => toast.error('Failed to load messages'),
    );

    useEffect(() {
      void update(ChatMessage x, Map<String, dynamic> m) => thread.messages = thread.messages.map((y) => y.id == x.id ? applyMessageUpdate(y, m) : y).toList();
      final channel = supabase
          .channel('chat_${me}_$tutorId')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: me),
            callback: (payload) {
              final m = ChatMessage.fromJson(payload.newRecord);
              if (m.senderId != tutorId) return;
              if (!thread.messages.any((x) => x.id == m.id)) thread.messages = [...thread.messages, m];
              markDelivered();
              markRead();
            },
          )
          // Peer stamped delivered/read on my messages → ticks update live.
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'sender_id', value: me),
            callback: (payload) {
              final m = payload.newRecord;
              final id = (m['id'] ?? '').toString();
              thread.messages = thread.messages.map((x) => x.id == id ? applyMessageUpdate(x, m) : x).toList();
            },
          )
          // Tutor/admin edited or deleted one of their own messages.
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: me),
            callback: (payload) {
              final m = payload.newRecord;
              if (m['deleted_at'] == null && m['edited_at'] == null) return;
              final id = (m['id'] ?? '').toString();
              final x = thread.messages.where((y) => y.id == id).firstOrNull;
              if (x != null) update(x, m);
            },
          )
          .subscribe();
      return () => supabase.removeChannel(channel);
    }, [me, tutorId, markDelivered, markRead]);

    // Offline queue: resolve/fail optimistic bubbles
    useEffect(
      () => onQueueEvent((event, entry, result) {
        if (entry.meta.kind != 'chat-message') return;
        final id = entry.meta.clientId;
        if (event == QueueEvent.flushed) {
          final row = result is Map && result['data'] is Map ? ChatMessage.fromJson(Map<String, dynamic>.from(result['data'] as Map)) : null;
          thread.messages = thread.messages.map((m) => m.id == id ? (row ?? m.copyWith(isPending: false)) : m).toList();
        } else {
          thread.messages = thread.messages.map((m) => m.id == id ? m.copyWith(isPending: false, isFailed: true) : m).toList();
        }
      }),
      const [],
    );

    Future<void> send({String? text, String? attachmentUrl, String? attachmentName, String? existingId}) async {
      if ((text ?? '').trim().isEmpty && attachmentUrl == null) return;
      // Suspended / payment-locked: the DB trigger rejects the insert anyway; fail fast instead of queueing.
      final restricted = chatRestriction(profile);
      if (restricted != null) {
        toast.error(restricted);
        return;
      }
      final tempId = existingId ?? 'temp-${DateTime.now().millisecondsSinceEpoch}';
      final optimistic = ChatMessage(
        id: tempId,
        senderId: me,
        receiverId: tutorId,
        text: text,
        attachmentUrl: attachmentUrl,
        attachmentName: attachmentName,
        isRead: false,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        isPending: true,
      );
      thread.messages = existingId != null ? thread.messages.map((m) => m.id == existingId ? optimistic : m).toList() : [...thread.messages, optimistic];
      sending.value = true;
      final body = <String, dynamic>{'receiver_id': tutorId, 'text': ?text, 'attachment_url': ?attachmentUrl, 'attachment_name': ?attachmentName};
      try {
        final snippet = text != null
            ? '“${text.length > 40 ? '${text.substring(0, 40)}…' : text}”'
            : attachmentName != null
            ? 'attachment $attachmentName'
            : 'message';
        try {
          final res = await sendOrQueue<Map<String, dynamic>?>('/api/chat', body, QueueMeta(kind: 'chat-message', clientId: tempId, label: 'Chat Message: To ${tutorName ?? 'Tutor'} · $snippet'));
          if (!context.mounted) return;
          final data = res.result?['data'];
          if (!res.queued && data is Map) {
            final row = ChatMessage.fromJson(Map<String, dynamic>.from(data));
            thread.messages = thread.messages.map((m) => m.id == tempId ? row : m).toList();
          }
        } catch (apiErr) {
          // Fallback exists for an unreachable/missing route only. A 4xx is the server enforcing chat discipline or
          // validation; bypassing it with a direct insert would defeat the rule.
          if (apiErr is ApiError && apiErr.status >= 400 && apiErr.status < 500 && apiErr.status != 404) rethrow;
          Map<String, dynamic> directMsg;
          try {
            directMsg = await supabase
                .from('messages')
                .insert({'sender_id': me, 'receiver_id': tutorId, 'text': text, 'attachment_url': attachmentUrl, 'attachment_name': attachmentName})
                .select()
                .single();
          } catch (_) {
            throw apiErr;
          }
          if (!context.mounted) return;
          final row = ChatMessage.fromJson(directMsg);
          thread.messages = thread.messages.map((m) => m.id == tempId ? row : m).toList();
        }
      } catch (e) {
        if (context.mounted) thread.messages = thread.messages.map((m) => m.id == tempId ? m.copyWith(isPending: false, isFailed: true) : m).toList();
        toast.error(e is ApiError ? e.message : 'Failed to send message');
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    final uploading = useState(false);
    Future<void> sendFile(PickedFile file) async {
      final restricted = chatRestriction(profile);
      if (restricted != null) {
        toast.error(restricted);
        return;
      }
      if ((file.size ?? 0) > 15 * 1024 * 1024) {
        toast.error('File size exceeds 15MB');
        return;
      }
      sending.value = true;
      uploading.value = true;
      try {
        final up = await uploadFile(file, UploadEntityType.chatAttachment, subPath: me);
        if (!context.mounted) return;
        await send(attachmentUrl: up.url, attachmentName: up.fileName.isNotEmpty ? up.fileName : file.name);
      } catch (e) {
        toast.error(e is ApiError ? e.message : 'Failed to upload file');
      } finally {
        if (context.mounted) {
          sending.value = false;
          uploading.value = false;
        }
      }
    }

    Future<void> pickFile() async {
      final restricted = chatRestriction(profile);
      if (restricted != null) {
        toast.error(restricted);
        return;
      }
      final file = await pickAttachment(context, documentExtensions: const ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp']);
      if (file == null) return;
      await sendFile(file);
    }

    return PopScope(
      // Android back mid-upload would orphan the file on the server; hold the screen until it lands.
      canPop: !uploading.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) toast.info('Upload in progress', 'Please wait for the attachment to finish sending.');
      },
      child: Scaffold(
        body: ConversationView(
          // Payment lock / suspension: keep the thread readable but make the composer inert instead of
          // letting the student type a message the send guard (and the DB trigger) will reject.
          canSend: chatRestriction(profile) == null,
          restrictionReason: chatRestriction(profile),
          myId: me,
          peer: ConversationPeer(id: tutorId, name: tutorName ?? 'Academic Tutor', email: tutorEmail, roleLabel: 'Faculty', profileChip: 'Senior Faculty Tutor'),
          messages: thread.messages,
          loading: thread.loading,
          hasMore: thread.hasMore,
          loadingOlder: thread.loadingOlder,
          onLoadOlder: thread.loadOlder,
          sending: sending.value,
          quickPrompts: studentQuickPrompts,
          accent: roleTheme[UserRole.student]!.primary,
          emptyCopy: const EmptyCopy(title: 'Start a conversation', subtitle: 'Ask questions about homework, test prep, or class schedules.'),
          onSendText: (text) => send(text: text),
          onPickAttachment: pickFile,
          onSendVoiceNote: sendFile,
          onRetry: (m) => send(text: m.text, attachmentUrl: m.attachmentUrl, attachmentName: m.attachmentName, existingId: m.id),
          onDiscard: (m) => thread.messages = thread.messages.where((x) => x.id != m.id).toList(),
          onRefresh: thread.reload,
          // Cold-start deep link (`/student/chat/<id>` from a push): nothing to pop, so fall back to the tab.
          onBack: () => context.canPop() ? context.pop() : context.go('/student/chat'),
          peerOnline: peerOnline,
          readReceipts: myReceipts && peerPrivacy.readReceipts,
        ),
      ),
    );
  }
}
