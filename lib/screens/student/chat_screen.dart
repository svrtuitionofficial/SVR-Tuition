import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../components/chat/conversation_view.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../lib/device_profile.dart';
import '../../lib/monitoring.dart';
import '../../lib/offline_queue.dart';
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
    final me = profile!.id;
    final toast = ref.read(toastProvider);
    final messages = useState<List<ChatMessage>>(const []);
    final loading = useState(true);
    final sending = useState(false);

    // Privacy (WhatsApp rules): blue ticks / online only when both sides allow it.
    final peerPrivacy = useChatPrivacy(tutorId);
    final myReceipts = profile.showReadReceipts;
    final myOnline = profile.showOnlineStatus;
    // Lite phones listen for the tutor's presence but skip their own heartbeat.
    final broadcast = ref.watch(perfProvider.select((p) => p.presenceBroadcast));
    final online = usePresence(me, myOnline && broadcast);
    final peerOnline = myOnline && peerPrivacy.onlineStatus ? online.contains(tutorId) : null;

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

    final load = useCallback(() async {
      List<Map<String, dynamic>> data;
      try {
        data = await supabase
            .from('messages')
            // '*' so deleted_at (tutor "delete for everyone") is picked up when present without failing where it is absent.
            .select('*')
            .or('and(sender_id.eq.$me,receiver_id.eq.$tutorId),and(sender_id.eq.$tutorId,receiver_id.eq.$me)')
            // ponytail: newest 200 only; add "load older" paging if students need deeper history.
            .order('created_at', ascending: false)
            .limit(200);
      } catch (e) {
        captureException(e);
        toast.error('Failed to load messages');
        if (context.mounted) loading.value = false;
        return;
      }
      if (!context.mounted) return;
      messages.value = [...data.reversed.map(ChatMessage.fromJson), ...messages.value.where((m) => m.isPending || m.isFailed)];
      loading.value = false;
      markDelivered();
      markRead();
    }, [me, tutorId, markDelivered, markRead]);

    useEffect(() {
      load();
      return null;
    }, [load]);

    useEffect(() {
      void update(ChatMessage x, Map<String, dynamic> m) => messages.value = messages.value.map((y) => y.id == x.id ? applyMessageUpdate(y, m) : y).toList();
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
              if (!messages.value.any((x) => x.id == m.id)) messages.value = [...messages.value, m];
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
              messages.value = messages.value.map((x) => x.id == id ? applyMessageUpdate(x, m) : x).toList();
            },
          )
          // Tutor deleted one of their own messages for everyone.
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: me),
            callback: (payload) {
              final m = payload.newRecord;
              if (m['deleted_at'] == null) return;
              final id = (m['id'] ?? '').toString();
              final x = messages.value.where((y) => y.id == id).firstOrNull;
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
          messages.value = messages.value.map((m) => m.id == id ? (row ?? m.copyWith(isPending: false)) : m).toList();
        } else {
          messages.value = messages.value.map((m) => m.id == id ? m.copyWith(isPending: false, isFailed: true) : m).toList();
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
      messages.value = existingId != null ? messages.value.map((m) => m.id == existingId ? optimistic : m).toList() : [...messages.value, optimistic];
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
            messages.value = messages.value.map((m) => m.id == tempId ? row : m).toList();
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
          messages.value = messages.value.map((m) => m.id == tempId ? row : m).toList();
        }
      } catch (e) {
        if (context.mounted) messages.value = messages.value.map((m) => m.id == tempId ? m.copyWith(isPending: false, isFailed: true) : m).toList();
        toast.error(e is ApiError ? e.message : 'Failed to send message');
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    final uploading = useState(false);
    Future<void> pickFile() async {
      final restricted = chatRestriction(profile);
      if (restricted != null) {
        toast.error(restricted);
        return;
      }
      final file = await pickAttachment(context, documentExtensions: const ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp']);
      if (file == null) return;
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
          messages: messages.value,
          loading: loading.value,
          sending: sending.value,
          quickPrompts: studentQuickPrompts,
          accent: roleTheme[UserRole.student]!.primary,
          emptyCopy: const EmptyCopy(title: 'Start a conversation', subtitle: 'Ask questions about homework, test prep, or class schedules.'),
          onSendText: (text) => send(text: text),
          onPickAttachment: pickFile,
          onRetry: (m) => send(text: m.text, attachmentUrl: m.attachmentUrl, attachmentName: m.attachmentName, existingId: m.id),
          onDiscard: (m) => messages.value = messages.value.where((x) => x.id != m.id).toList(),
          onRefresh: () => load(),
          // Cold-start deep link (`/student/chat/<id>` from a push): nothing to pop, so fall back to the tab.
          onBack: () => context.canPop() ? context.pop() : context.go('/student/chat'),
          peerOnline: peerOnline,
          readReceipts: myReceipts && peerPrivacy.readReceipts,
        ),
      ),
    );
  }
}
