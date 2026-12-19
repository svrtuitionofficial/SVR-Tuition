import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../components/chat/conversation_view.dart';
import '../../components/chat/use_chat_thread.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../lib/chat_presence.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../lib/offline_queue.dart';
import '../../lib/file_validation.dart' show PickedFile;
import '../../lib/upload.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

const _tutorQuickPrompts = [
  '👍 Well done, keep up the great effort!',
  "📚 Please review the assigned notes before tomorrow's class.",
  '📝 Checked your homework submission — good work!',
  '⏰ Please submit your pending homework as soon as possible.',
  "❓ Let's discuss this doubt in detail during our next session.",
];

String _createTempMessageId() => const Uuid().v4();

String _nowIso() => DateTime.now().toUtc().toIso8601String();

class TutorChatScreen extends HookConsumerWidget {
  final String studentId;
  final String? studentName;
  final String? studentEmail;
  const TutorChatScreen({super.key, required this.studentId, this.studentName, this.studentEmail});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final profile = ref.watch(profileProvider)!;
    final me = profile.id;
    final toast = ref.read(toastProvider);
    final uploading = useState(false);
    final name = studentName ?? 'Student';
    final firstName = studentName?.split(' ').first ?? 'the student';

    // Privacy (WhatsApp rules): blue ticks / online only when both sides allow it.
    final peerPrivacy = useChatPrivacy(studentId);
    final myReceipts = profile.showReadReceipts;
    final myOnline = profile.showOnlineStatus;
    // Lite budget: still receive presence, but skip broadcasting our own heartbeat.
    // Single-peer presence: the thread rebuilds only when this student comes online or leaves.
    final studentOnline = usePeerOnline(me, studentId, myOnline && ref.watch(perfProvider.select((p) => p.presenceBroadcast)));
    final peerOnline = myOnline && peerPrivacy.onlineStatus ? studentOnline : null;

    final markDelivered = useCallback(() {
      supabase.from('messages').update({'delivered_at': _nowIso()}).eq('sender_id', studentId).eq('receiver_id', me).isFilter('delivered_at', null).then((_) {}, onError: (_) {});
    }, [me, studentId]);

    final markMessagesAsRead = useCallback(() {
      supabase.from('messages').update({'is_read': true}).eq('sender_id', studentId).eq('receiver_id', me).eq('is_read', false).then((_) {}, onError: (_) {});
    }, [me, studentId]);

    // Cached thread paints instantly; older history pages in on scroll. Delivery/read stamps only go out when
    // the fetched page actually holds something from the student to stamp.
    final thread = useChatThread(
      me,
      studentId,
      onPage: (page) {
        final fromStudent = page.where((m) => m.senderId == studentId);
        if (fromStudent.any((m) => m.deliveredAt == null || m.deliveredAt!.isEmpty)) markDelivered();
        if (fromStudent.any((m) => !m.isRead)) markMessagesAsRead();
      },
      onError: () => toast.error('Failed to load messages'),
    );
    final setMessages = thread.update;

    useEffect(() {
      final channel = supabase
          .channel('tutor_messages:$me:$studentId')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: me),
            callback: (payload) {
              final newMsg = ChatMessage.fromJson(payload.newRecord);
              if (newMsg.senderId != studentId) return;
              setMessages((prev) => prev.any((m) => m.id == newMsg.id) ? prev : [...prev, newMsg]);
              markDelivered();
              markMessagesAsRead();
            },
          )
          // Student stamped delivered/read on my messages → ticks update live.
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'sender_id', value: me),
            callback: (payload) {
              final m = payload.newRecord;
              final id = (m['id'] ?? '').toString();
              setMessages((prev) => prev.map((x) => x.id == id ? applyMessageUpdate(x, m) : x).toList());
            },
          )
          // Student edited or deleted one of their messages → update live.
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'receiver_id', value: me),
            callback: (payload) {
              final m = payload.newRecord;
              if (m['deleted_at'] == null && m['edited_at'] == null) return;
              final id = (m['id'] ?? '').toString();
              setMessages((prev) => prev.map((x) => x.id == id ? applyMessageUpdate(x, m) : x).toList());
            },
          )
          .subscribe();
      return () {
        supabase.removeChannel(channel);
      };
    }, [me, studentId, markDelivered, markMessagesAsRead]);

    // Offline queue: resolve/fail optimistic bubbles once the queued POST replays.
    useEffect(() {
      return onQueueEvent((event, entry, result) {
        if (entry.meta.kind != 'chat-message') return;
        final id = entry.meta.clientId;
        final rowJson = event == QueueEvent.flushed && result is Map ? result['data'] : null;
        final row = rowJson is Map ? ChatMessage.fromJson(Map<String, dynamic>.from(rowJson)) : null;
        setMessages((prev) => prev.map((m) => m.id == id ? (row ?? m.copyWith(isPending: false, isFailed: event != QueueEvent.flushed)) : m).toList());
      });
    }, const []);

    Future<bool> post(Map<String, dynamic> payload, String tempId) async {
      final text = payload['text'] is String ? payload['text'] as String : '';
      final snippet = text.isNotEmpty
          ? '“${text.length > 40 ? '${text.substring(0, 40)}…' : text}”'
          : payload['attachment_name'] is String
              ? 'attachment ${payload['attachment_name']}'
              : 'message';
      final r = await sendOrQueue<Map<String, dynamic>?>('/api/chat', payload, QueueMeta(kind: 'chat-message', clientId: tempId, label: 'Chat Message: To $name · $snippet'));
      if (r.queued) {
        setMessages((prev) => prev.map((m) => m.id == tempId ? m.copyWith(isPending: true, isFailed: false) : m).toList());
        toast.info('You are offline. Message queued for sync.');
        return false;
      }
      final rowJson = r.result?['data'];
      final row = rowJson is Map ? ChatMessage.fromJson(Map<String, dynamic>.from(rowJson)) : null;
      setMessages((prev) => prev.map((m) => m.id == tempId ? (row ?? m.copyWith(isPending: false, isFailed: false)) : m).toList());
      return true;
    }

    // Suspended / payment-locked accounts: the DB trigger rejects the insert anyway; fail fast instead of queueing.
    bool blocked() {
      final reason = chatRestriction(profile);
      if (reason != null) toast.error(reason);
      return reason != null;
    }

    Future<void> sendMessage(String raw) async {
      final text = raw.trim();
      if (text.isEmpty || blocked()) return;
      haptics.lightClick();
      final tempId = _createTempMessageId();
      setMessages((prev) => [
            ...prev,
            ChatMessage(id: tempId, senderId: me, receiverId: studentId, text: text, attachmentUrl: null, attachmentName: null, isRead: false, createdAt: _nowIso(), isPending: true),
          ]);
      try {
        if (await post({'receiver_id': studentId, 'text': text}, tempId)) haptics.successPattern();
      } catch (e) {
        haptics.errorPattern();
        setMessages((prev) => prev.map((m) => m.id == tempId ? m.copyWith(isFailed: true, isPending: false) : m).toList());
        toast.error(errorMessage(e, 'Failed to send message'));
      }
    }

    Future<void> retryMessage(ChatMessage message) async {
      if (message.senderId != me || ((message.text == null || message.text!.isEmpty) && (message.attachmentUrl == null || message.attachmentUrl!.isEmpty)) || blocked()) return;
      haptics.lightClick();
      try {
        final payload = message.text != null && message.text!.isNotEmpty
            ? {'receiver_id': message.receiverId, 'text': message.text}
            : {'receiver_id': message.receiverId, 'attachment_url': message.attachmentUrl, 'attachment_name': message.attachmentName};
        if (await post(payload, message.id)) {
          setMessages((prev) => prev.map((m) => m.id == message.id ? m.copyWith(isPending: false, isFailed: false) : m).toList());
          haptics.successPattern();
        }
      } catch (e) {
        haptics.errorPattern();
        toast.error(errorMessage(e, 'Failed to send message'));
      }
    }

    // Delete for everyone: soft delete (content cleared, deleted_at stamped) so the student sees "This message was deleted".
    // RLS "Users can update own messages" already lets a participant update either side of the conversation.
    Future<void> deleteForEveryone(ChatMessage message) async {
      final deletedAt = _nowIso();
      final patch = {'deleted_at': deletedAt, 'text': null, 'attachment_url': null, 'attachment_name': null};
      setMessages((prev) => prev.map((m) => m.id == message.id ? applyMessageUpdate(m, patch) : m).toList());
      try {
        await supabase.from('messages').update(patch).eq('id', message.id);
      } catch (e) {
        setMessages((prev) => prev.map((m) => m.id == message.id ? message : m).toList());
        haptics.errorPattern();
        final msg = errorMessage(e);
        toast.error('Could not delete message', RegExp('deleted_at').hasMatch(msg) ? 'Apply the chat edit/delete database migration (20260909_chat_edit_delete_forward.sql).' : msg);
        return;
      }
      haptics.successPattern();
    }

    void discardFailedMessage(ChatMessage message) {
      haptics.lightClick();
      setMessages((prev) => prev.where((m) => m.id != message.id).toList());
    }

    Future<void> sendFile(PickedFile file) async {
      if (blocked()) return;
      uploading.value = true;
      haptics.lightClick();
      final tempId = _createTempMessageId();
      try {
        final up = await uploadFile(file, UploadEntityType.chatAttachment, subPath: me);
        setMessages((prev) => [
              ...prev,
              ChatMessage(id: tempId, senderId: me, receiverId: studentId, text: null, attachmentUrl: up.url, attachmentName: file.name, isRead: false, createdAt: _nowIso(), isPending: true),
            ]);
        if (await post({'receiver_id': studentId, 'attachment_url': up.url, 'attachment_name': file.name}, tempId)) {
          haptics.successPattern();
          toast.success('File sent successfully!');
        }
      } catch (_) {
        haptics.errorPattern();
        setMessages((prev) => prev.where((m) => m.id != tempId).toList());
        toast.error('Failed to upload file');
      } finally {
        uploading.value = false;
      }
    }

    Future<void> handleAttachment() async {
      if (blocked()) return;
      final file = await pickAttachment(context, documentExtensions: const ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp']);
      if (file == null) return;
      await sendFile(file);
    }

    return Scaffold(
      backgroundColor: c.background,
      body: ConversationView(
        myId: me,
        peer: ConversationPeer(id: studentId, name: name, email: studentEmail, roleLabel: 'Student'),
        peerOnline: peerOnline,
        readReceipts: myReceipts && peerPrivacy.readReceipts,
        messages: thread.messages,
        loading: thread.loading,
        hasMore: thread.hasMore,
        loadingOlder: thread.loadingOlder,
        onLoadOlder: thread.loadOlder,
        quickPrompts: _tutorQuickPrompts,
        accent: Palette.amber[600]!,
        emptyCopy: EmptyCopy(title: 'Start a conversation', subtitle: 'Send a message or study resource to $firstName.'),
        onSendText: sendMessage,
        onPickAttachment: handleAttachment,
        onSendVoiceNote: sendFile,
        onRetry: retryMessage,
        onDiscard: discardFailedMessage,
        onDeleteForEveryone: deleteForEveryone,
        onRefresh: thread.reload,
        sending: uploading.value,
        // Cold-start deep link (push tap): nothing to pop, fall back to the chat list.
        onBack: () => context.canPop() ? context.pop() : context.go('/tutor/chat'),
      ),
    );
  }
}
