import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/announcements/announce_sheet.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_paged_query.dart';
import '../../lib/announcements.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatDateTime, formatRelativeTime;
import '../../lib/device_tier.dart';
import '../../lib/haptics.dart';
import '../../models/profile.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Announcements: compose for an audience (admin: anyone; tutor: own batches and students) and see what was
/// sent. In-app notification + push always, email on request.
class AnnouncementsScreen extends HookConsumerWidget {
  const AnnouncementsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final admin = ref.watch(roleProvider) == UserRole.admin;
    final audiences = audiencesFor(admin: admin);

    final audience = useState(admin ? AnnounceAudience.students : AnnounceAudience.batches);
    final picked = useState<Set<String>>(const {});
    final student = useState<AnnounceStudent?>(null);
    final title = useTextEditingController();
    final message = useTextEditingController();
    final type = useValueNotifier('announcement');
    final scroll = useScrollController();

    final batches = useAsyncData<List<AnnounceBatch>>(
      () => loadAnnounceBatches(admin: admin, uid: uid),
      cacheKey: 'announce-batches:${admin ? 'admin' : uid}',
      enabled: uid.isNotEmpty,
      decode: (j) => [for (final e in j as List) (id: (e['id'] ?? '').toString(), name: (e['name'] ?? '').toString())],
      encode: (rows) => [for (final b in rows) {'id': b.id, 'name': b.name}],
    );
    final batchNames = useMemoized(() => {for (final b in batches.data ?? const <AnnounceBatch>[]) b.id: b.name}, [batches.data]);

    final history = usePagedQuery<Announcement>(
      (page) => fetchAnnouncements(before: page.after?.createdAt, limit: page.size),
      cacheKey: 'announcements:$uid',
      enabled: uid.isNotEmpty,
      idOf: (a) => a.id,
      decodeItem: (j) => Announcement.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (a) => a.toJson(),
    );

    final resolved = resolveAudience(audience.value, batchIds: picked.value, batchNames: batchNames, studentId: student.value?.id, studentName: student.value?.name);

    Future<void> fill({required String newTitle, required String newMessage, required String newType}) async {
      final written = title.text.trim().isNotEmpty || message.text.trim().isNotEmpty;
      if (written && (title.text != newTitle || message.text != newMessage)) {
        final ok = await confirm(context, 'This replaces the title and message you have written.', title: 'Replace your text?', confirmLabel: 'Replace');
        if (!ok) return;
      }
      title.text = newTitle;
      message.text = newMessage;
      type.value = newType;
      haptics.selection();
      if (!scroll.hasClients) return;
      // Reduce-motion / lite budget (scale 0): jump, no animation.
      final ms = (240 * motionScale).round();
      ms > 0 ? scroll.animateTo(0, duration: Duration(milliseconds: ms), curve: Curves.easeOut) : scroll.jumpTo(0);
    }

    Future<void> pickStudent() async {
      final chosen = await showAppSheet<AnnounceStudent>(
        context,
        title: 'Choose student',
        scroll: false,
        maxHeightFraction: 0.8,
        builder: (_) => _StudentPicker(admin: admin, uid: uid),
      );
      if (chosen != null) student.value = chosen;
    }

    void toggleBatch(String id) {
      haptics.selection();
      picked.value = picked.value.contains(id) ? ({...picked.value}..remove(id)) : {...picked.value, id};
    }

    Widget audiencePicker() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        const FieldLabel('Send to', required: true),
        Segmented<AnnounceAudience>(
          value: audience.value,
          scrollable: true,
          options: [for (final a in audiences) SegmentOption(value: a, label: audienceName(a))],
          onChanged: (a) => audience.value = a,
        ),
        if (audience.value == AnnounceAudience.batches)
          if (batches.data == null && batches.error != null)
            ErrorState(error: batches.error, onRetry: batches.refetch)
          else if (batches.data == null)
            const Skeleton(height: 40)
          else if (batches.data!.isEmpty)
            AppText(admin ? 'No active batches yet.' : 'You are not assigned to a batch yet.', variant: TextVariant.caption, tone: TextTone.muted)
          else
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                if (batches.data!.length > 1)
                  AppChip(
                    label: picked.value.length == batches.data!.length ? 'Clear all' : 'Select all',
                    selected: false,
                    outline: true,
                    onTap: () => picked.value = picked.value.length == batches.data!.length ? const {} : {for (final b in batches.data!) b.id},
                  ),
                for (final b in batches.data!) AppChip(label: b.name, selected: picked.value.contains(b.id), onTap: () => toggleBatch(b.id)),
              ],
            ),
        if (audience.value == AnnounceAudience.student)
          FieldTrigger(
            semanticsLabel: 'Choose student',
            onTap: pickStudent,
            child: Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.userRound, size: 18, color: c.mutedForeground),
                Expanded(child: AppText(student.value?.name ?? 'Choose student', tone: student.value != null ? TextTone.defaultTone : TextTone.muted, maxLines: 1)),
                Icon(LucideIcons.chevronDown, size: 18, color: c.mutedForeground),
              ],
            ),
          ),
      ],
    );

    Widget templates() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        const FieldLabel('Start from a template'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: Spacing.sm,
            children: [
              for (final t in announceTemplates)
                AppChip(label: t.label, selected: false, outline: true, onTap: () => fill(newTitle: t.title, newMessage: t.message, newType: t.type)),
            ],
          ),
        ),
      ],
    );

    Widget sent() {
      if (isAnnouncementsTableMissing(history.error)) {
        return EmptyState(
          title: 'History is not switched on yet',
          description: 'Announcements are still delivered. The list of sent announcements appears after the centre database update.',
          icon: Icon(LucideIcons.history, size: 26, color: c.mutedForeground),
        );
      }
      if (history.items.isEmpty) {
        if (history.loading) return const SkeletonList(count: 3);
        if (history.error != null) return ErrorState(error: history.error, onRetry: history.refetch);
        return EmptyState(
          title: 'Nothing sent yet',
          description: 'Announcements you send are listed here.',
          icon: Icon(LucideIcons.megaphone, size: 26, color: c.mutedForeground),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          if (history.fromCache) AppText('Offline — showing saved announcements', variant: TextVariant.small, tone: TextTone.muted),
          for (final a in history.items)
            AnnouncementTile(
              key: ValueKey(a.id),
              item: a,
              showSender: admin,
              mine: a.senderId == uid,
              onTap: () => _showAnnouncement(context, a, showSender: admin, mine: a.senderId == uid, onReuse: () => fill(newTitle: a.title, newMessage: a.message, newType: a.type)),
            ),
          PagedFooter(data: history, auto: false),
        ],
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Announcements'),
      body: AppScreen(
        controller: scroll,
        onRefresh: () => Future.wait([history.refresh(), batches.refresh()]),
        refreshing: history.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  CardHeader(
                    title: 'New announcement',
                    subtitle: 'Arrives as an app notification. Email is optional.',
                    right: Icon(LucideIcons.megaphone, size: 18, color: c.mutedForeground),
                  ),
                  audiencePicker(),
                  templates(),
                  AnnounceForm(
                    recipients: resolved.targets,
                    audienceLabel: resolved.label,
                    titleController: title,
                    messageController: message,
                    typeOverride: type,
                    onSent: (_) {
                      title.clear();
                      message.clear();
                      type.value = 'announcement';
                      history.refresh();
                    },
                  ),
                ],
              ),
            ),
            const SectionHeader(title: 'Sent', margin: EdgeInsets.zero),
            sent(),
          ],
        ),
      ),
    );
  }
}

/// One sent announcement in the history list.
class AnnouncementTile extends ConsumerWidget {
  final Announcement item;
  final bool showSender;
  final bool mine;
  final VoidCallback? onTap;
  const AnnouncementTile({super.key, required this.item, this.showSender = false, this.mine = true, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = item.recipientCount == 1 ? '1 person' : '${item.recipientCount} people';
    final by = !showSender ? null : (mine ? 'You' : (item.senderName ?? '').trim());
    return AppCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.xs,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppText(item.title, variant: TextVariant.label, maxLines: 2)),
              AppText(formatRelativeTime(item.createdAt), variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
          AppText(item.message, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppBadge(label: 'To ${item.audience} · $people', tone: BadgeTone.primary),
              if (item.important) const AppBadge(label: 'Important', tone: BadgeTone.warning),
              if (item.emailed) const AppBadge(label: 'Emailed', tone: BadgeTone.info),
              if (by != null && by.isNotEmpty) AppBadge(label: 'By $by'),
            ],
          ),
        ],
      ),
    );
  }
}

void _showAnnouncement(BuildContext context, Announcement a, {required bool showSender, required bool mine, required VoidCallback onReuse}) {
  showAppSheet<void>(
    context,
    title: a.title,
    subtitle: formatDateTime(a.createdAt),
    builder: (ctx) => AnnouncementDetail(
      item: a,
      showSender: showSender,
      mine: mine,
      onReuse: () {
        Navigator.of(ctx).pop();
        onReuse();
      },
    ),
  );
}

/// Full text and delivery facts of one sent announcement.
class AnnouncementDetail extends ConsumerWidget {
  final Announcement item;
  final bool showSender;
  final bool mine;
  final VoidCallback onReuse;
  const AnnouncementDetail({super.key, required this.item, required this.showSender, required this.mine, required this.onReuse});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final people = item.recipientCount == 1 ? '1 person' : '${item.recipientCount} people';
    final sender = (item.senderName ?? '').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Spacing.md,
      children: [
        AppText(item.message),
        KeyValue(label: 'Sent to', value: item.audience),
        KeyValue(label: 'Reached', value: item.includeParents ? '$people (parents included)' : people),
        KeyValue(label: 'Email', value: item.emailed ? 'Also emailed' : 'Not emailed'),
        if (showSender) KeyValue(label: 'Sent by', value: mine ? 'You' : (sender.isEmpty ? 'Staff' : sender)),
        AppButton(title: 'Use this text again', variant: ButtonVariant.outline, fullWidth: true, icon: Icon(LucideIcons.copy, size: 16, color: c.foreground), onPressed: onReuse),
      ],
    );
  }
}

/// Student chooser: server-side search for an admin, the tutor's own students (filtered on the phone) otherwise.
class _StudentPicker extends HookConsumerWidget {
  final bool admin;
  final String uid;
  const _StudentPicker({required this.admin, required this.uid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final search = useTextEditingController();
    final query = useDebouncedText(search);
    final own = useAsyncData<List<AnnounceStudent>>(() => loadTutorStudents(uid), enabled: !admin, refetchOnFocus: false);
    final found = useAsyncData<List<AnnounceStudent>>(() => searchAnnounceStudents(query), keys: [query], enabled: admin, refetchOnFocus: false);
    final source = admin ? found : own;
    final rows = useMemoized(() {
      final all = source.data ?? const <AnnounceStudent>[];
      final q = query.trim().toLowerCase();
      if (admin || q.isEmpty) return all;
      return [for (final s in all) if (s.name.toLowerCase().contains(q) || (s.detail ?? '').contains(q)) s];
    }, [source.data, query, admin]);
    final maxH = (MediaQuery.sizeOf(context).height * 0.5).roundToDouble();

    Widget list() {
      if (source.data == null) {
        return source.error != null ? ErrorState(error: source.error, onRetry: source.refetch) : const SkeletonList(count: 4, lines: 1);
      }
      if (rows.isEmpty) {
        return Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: AppText(query.trim().isEmpty ? 'No students yet' : 'No student matches "${query.trim()}"', tone: TextTone.muted, textAlign: TextAlign.center),
        );
      }
      return ListView.builder(
        shrinkWrap: true,
        addAutomaticKeepAlives: false,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: rows.length,
        itemBuilder: (_, i) {
          final s = rows[i];
          return Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(Radii.md),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(context).pop(s),
              highlightColor: c.muted,
              child: Container(
                constraints: const BoxConstraints(minHeight: kTouchTarget + 4),
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.xs),
                child: Row(
                  spacing: Spacing.md,
                  children: [
                    Avatar(name: s.name, size: 32),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppText(s.name, maxLines: 1),
                          if (s.detail != null) AppText(s.detail!, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(
          controller: search,
          placeholder: 'Search by name or phone',
          autofocus: true,
          left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
        ),
        Flexible(child: ConstrainedBox(constraints: BoxConstraints(maxHeight: maxH), child: list())),
      ],
    );
  }
}
