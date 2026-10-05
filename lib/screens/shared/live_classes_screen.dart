import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgresChangeEvent;
import 'package:url_launcher/url_launcher.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatRelativeTime;
import '../../lib/files.dart' show openExternal;
import '../../lib/my_batches.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../ops/live_class_detail_screen.dart';
import '../ops/ops_logic.dart';

typedef LiveRow = Map<String, dynamic>;
typedef LiveData = ({List<LiveRow> live, List<LiveRow> upcoming, List<LiveRow> past, Map<String, String> batchNames, Set<String> joined, Map<String, String> links});

const _cols = 'id, batch_id, topic, meeting_url, status, started_at, scheduled_at, ended_at, attendance_marked_at, created_at';

/// Classes of [batchIds]: live now, upcoming, and the last 20 ended.
Future<LiveData> loadLiveData(List<String> batchIds, {String? studentId, bool withLinks = false}) async {
  if (batchIds.isEmpty) return (live: <LiveRow>[], upcoming: <LiveRow>[], past: <LiveRow>[], batchNames: <String, String>{}, joined: <String>{}, links: <String, String>{});
  final open = await supabase.from('live_classes').select(_cols).inFilter('batch_id', batchIds).inFilter('status', ['live', 'active', 'scheduled']).order('scheduled_at').limit(60);
  final past = await supabase.from('live_classes').select(_cols).inFilter('batch_id', batchIds).eq('status', 'ended').order('started_at', ascending: false).limit(20);
  final names = await supabase.from('batches').select('id, name').inFilter('id', batchIds);
  var joined = <String>{};
  if (studentId != null && (open.isNotEmpty || past.isNotEmpty)) {
    final ids = [
      for (final r in [...open, ...past]) '${r['id']}',
    ];
    final rows = await supabase.from('live_class_attendance').select('live_class_id').eq('student_id', studentId).inFilter('live_class_id', ids);
    joined = {for (final r in rows) '${r['live_class_id']}'};
  }
  var links = <String, String>{};
  if (withLinks) {
    final rows = await supabase.from('batch_live_settings').select('batch_id, meeting_url').inFilter('batch_id', batchIds);
    links = {for (final r in rows) '${r['batch_id']}': '${r['meeting_url']}'};
  }
  return (
    live: [
      for (final r in open)
        if (r['status'] != 'scheduled') r,
    ],
    upcoming: [
      for (final r in open)
        if (r['status'] == 'scheduled') r,
    ],
    past: past,
    batchNames: {for (final b in names) '${b['id']}': '${b['name']}'},
    joined: joined,
    links: links,
  );
}

/// Opens a meeting link in its own app (Meet / Zoom / Jitsi), else the browser.
Future<void> openMeeting(BuildContext context, String? url) async {
  final u = cleanMeetingUrl(url);
  if (u == null) return openExternal(url, context: context);
  try {
    if (await launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  if (context.mounted) await openExternal(u, context: context);
}

/// Refetch when a class of the visible batches starts, is scheduled or ends (RLS filters the stream).
void useLiveRealtime(String key, Future<void> Function() refetch) {
  useEffect(() {
    Timer? debounce;
    final channel = supabase
        .channel('live-classes-$key')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'live_classes',
          callback: (_) {
            debounce?.cancel();
            debounce = Timer(const Duration(milliseconds: 400), () => refetch());
          },
        )
        .subscribe();
    return () {
      debounce?.cancel();
      supabase.removeChannel(channel).ignore();
    };
  }, [key]);
}

Map? _one(Object? raw) => raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;

DateTime? _when(LiveRow r) => DateTime.tryParse('${r['started_at'] ?? r['scheduled_at'] ?? r['created_at'] ?? ''}');

/// Live Classes: students join (attendance recorded first); tutors start, schedule and run classes.
class LiveClassesScreen extends HookConsumerWidget {
  const LiveClassesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(roleProvider);
    final staff = role == UserRole.tutor || role == UserRole.admin;
    return Scaffold(appBar: stackAppBar(context, ref, 'Live Classes'), body: staff ? const _TutorView() : const _StudentView());
  }
}

class _StudentView extends HookConsumerWidget {
  const _StudentView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final joining = useState<String?>(null);
    final q = useAsyncData<LiveData>(() async {
      final enr = await studentEnrollmentRows(uid);
      return loadLiveData([for (final e in enr) '${e['batch_id']}'], studentId: uid);
    }, keys: [uid]);
    useLiveRealtime('student-$uid', q.refetch);

    Future<void> join(LiveRow r) async {
      final url = r['meeting_url'] as String?;
      if (url == null) return toast.error('The tutor has not added a meeting link');
      joining.value = '${r['id']}';
      try {
        await supabase.from('live_class_attendance').insert({'live_class_id': r['id'], 'student_id': uid});
      } catch (e) {
        if (!context.mounted) return;
        joining.value = null;
        // The class ended a moment ago (RLS only accepts joins to live classes).
        await q.refetch();
        return toast.error('Could not join', isMissingSchema(e) ? 'Live classes need a one-time update.' : 'This class may have just ended.');
      }
      if (!context.mounted) return;
      joining.value = null;
      await openMeeting(context, url);
      await q.refetch();
    }

    final d = q.data;
    if (d == null) {
      return ListView(
        padding: const EdgeInsets.all(Spacing.lg),
        children: [
          q.error != null
              ? (isMissingSchema(q.error) ? SetupNeededState(migration: opsMigration, feature: 'Live classes', onRetry: q.refetch) : ErrorState(error: q.error, onRetry: q.refetch))
              : const SkeletonList(count: 3),
        ],
      );
    }
    return AppScreen(
      onRefresh: q.refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          for (final r in d.live)
            LiveBanner(
              row: r,
              batch: d.batchNames['${r['batch_id']}'] ?? 'Your batch',
              trailing: AppButton(
                title: d.joined.contains('${r['id']}') ? 'Rejoin' : 'Join now',
                loading: joining.value == '${r['id']}',
                color: Palette.amber[500],
                icon: const Icon(LucideIcons.video, size: 18, color: Palette.white),
                onPressed: () => join(r),
                fullWidth: true,
              ),
            ),
          if (d.live.isEmpty && d.upcoming.isEmpty && d.past.isEmpty)
            EmptyState(
              title: 'No live classes yet',
              description: 'When your tutor starts or schedules an online class it shows here, and you get a notification.',
              icon: Icon(LucideIcons.video, size: 26, color: c.mutedForeground),
            ),
          if (d.upcoming.isNotEmpty) ...[const SectionHeader(title: 'Upcoming'), for (final r in d.upcoming) LiveClassRow(row: r, batch: d.batchNames['${r['batch_id']}'], subtitle: _upcomingText(r))],
          if (d.past.isNotEmpty) ...[
            const SectionHeader(title: 'Past classes'),
            for (final r in d.past)
              LiveClassRow(
                row: r,
                batch: d.batchNames['${r['batch_id']}'],
                badge: d.joined.contains('${r['id']}') ? const AppBadge(label: 'Attended', tone: BadgeTone.success) : const AppBadge(label: 'Missed'),
              ),
          ],
        ],
      ),
    );
  }
}

String _upcomingText(LiveRow r) {
  final at = DateTime.tryParse('${r['scheduled_at']}');
  if (at == null) return 'Scheduled';
  return at.isBefore(DateTime.now()) ? 'Starting soon · waiting for the tutor' : formatIstShort(at);
}

class LiveBanner extends ConsumerWidget {
  final LiveRow row;
  final String batch;
  final Widget trailing;
  const LiveBanner({super.key, required this.row, required this.batch, required this.trailing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final started = DateTime.tryParse('${row['started_at']}');
    return Container(
      padding: const EdgeInsets.all(Spacing.lg),
      decoration: BoxDecoration(
        color: const Color(0xff0b0b0a),
        borderRadius: BorderRadius.circular(Radii.xl),
        border: Border.all(color: Palette.amber[500]!.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: const BoxDecoration(color: Color(0xffef4444), shape: BoxShape.circle),
              ),
              const Flexible(
                child: AppText('LIVE NOW', variant: TextVariant.small, color: Color(0xfffbbf24), fontWeight: FontWeight.w800, maxLines: 1),
              ),
            ],
          ),
          AppText('${row['topic'] ?? 'Live class'}', variant: TextVariant.heading, color: Palette.white, maxLines: 2),
          AppText(
            '$batch · ${meetingProvider(row['meeting_url'] as String?)}${started != null ? ' · started ${formatRelativeTime(started.toIso8601String())}' : ''}',
            variant: TextVariant.caption,
            color: const Color(0xffcfc8b6),
            maxLines: 2,
          ),
          trailing,
        ],
      ),
    );
  }
}

class LiveClassRow extends ConsumerWidget {
  final LiveRow row;
  final String? batch;
  final String? subtitle;
  final Widget? badge;
  final VoidCallback? onTap;
  final List<Widget> actions;
  const LiveClassRow({super.key, required this.row, this.batch, this.subtitle, this.badge, this.onTap, this.actions = const []});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = _when(row);
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('${row['topic'] ?? 'Live class'}', variant: TextVariant.label, maxLines: 1),
                    AppText(
                      [batch ?? 'Batch', subtitle ?? (at != null ? formatIstShort(at) : '')].where((s) => s.isNotEmpty).join(' · '),
                      variant: TextVariant.small,
                      tone: TextTone.muted,
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
              ?badge,
            ],
          ),
          if (actions.isNotEmpty) Wrap(alignment: WrapAlignment.end, spacing: Spacing.sm, runSpacing: Spacing.sm, children: actions),
        ],
      ),
    );
  }
}

class _TutorView extends HookConsumerWidget {
  const _TutorView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final admin = ref.watch(roleProvider) == UserRole.admin;
    final busy = useState<String?>(null);
    final q = useAsyncData<({LiveData data, List<({String id, String name})> batches})>(() async {
      final List<({String id, String name})> batches;
      if (admin) {
        final rows = await supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(300);
        batches = [for (final r in rows) (id: '${r['id']}', name: '${r['name']}')];
      } else {
        final links = await supabase.from('batch_tutors').select('batches:batch_id(id, name, is_active)').eq('tutor_id', uid);
        batches = [
          for (final l in links)
            if (_one(l['batches']) case final Map b when b['is_active'] == true) (id: '${b['id']}', name: '${b['name']}'),
        ]..sort((a, b) => a.name.compareTo(b.name));
      }
      return (data: await loadLiveData([for (final b in batches) b.id], withLinks: true), batches: batches);
    }, keys: [uid, admin]);
    useLiveRealtime('tutor-$uid', q.refetch);

    void openClass(LiveRow r) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LiveClassDetailScreen(classId: '${r['id']}'))).then((_) => q.refetch());

    Future<void> start() async {
      final d = q.data;
      if (d == null || d.batches.isEmpty) return;
      final started = await showAppSheet<LiveRow>(
        context,
        title: 'Live class',
        builder: (_) => StartLiveSheet(batches: d.batches, links: d.data.links),
      );
      if (started == null) return;
      await q.refetch();
      if (started['status'] != 'scheduled' && context.mounted) await openMeeting(context, started['meeting_url'] as String?);
    }

    Future<void> startScheduled(LiveRow r) async {
      busy.value = '${r['id']}';
      try {
        final res = await api<Map<String, dynamic>>('/api/live/start', body: {'classId': r['id']});
        toast.success('Class is live', '${res['notified'] ?? 0} students notified');
        await q.refetch();
        if (context.mounted) await openMeeting(context, r['meeting_url'] as String?);
      } catch (e) {
        toast.error('Could not start', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> cancelScheduled(LiveRow r) async {
      if (!await confirm(context, 'Cancel "${r['topic'] ?? 'Live class'}"? Students are not notified automatically.', title: 'Cancel class', confirmLabel: 'Cancel class', destructive: true)) return;
      try {
        await supabase.from('live_classes').update({'status': 'cancelled'}).eq('id', r['id']);
        toast.success('Class cancelled');
        await q.refetch();
      } catch (e) {
        toast.error('Could not cancel', errorMessage(e));
      }
    }

    final d = q.data;
    if (d == null) {
      return ListView(
        padding: const EdgeInsets.all(Spacing.lg),
        children: [
          q.error != null
              ? (isMissingSchema(q.error) ? SetupNeededState(migration: opsMigration, feature: 'Live classes', onRetry: q.refetch) : ErrorState(error: q.error, onRetry: q.refetch))
              : const SkeletonList(count: 3),
        ],
      );
    }
    final data = d.data;
    return AppScreen(
      onRefresh: q.refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          if (d.batches.isEmpty)
            const EmptyState(title: 'No batches assigned', description: 'Ask an admin to link you to a batch to run live classes.')
          else
            AppButton(
              title: 'Start or schedule a live class',
              size: ButtonSize.lg,
              icon: const Icon(LucideIcons.video, size: 18, color: Palette.white),
              onPressed: start,
              fullWidth: true,
            ),
          for (final r in data.live)
            LiveBanner(
              row: r,
              batch: data.batchNames['${r['batch_id']}'] ?? 'Batch',
              trailing: Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  AppButton(title: 'Open meeting', size: ButtonSize.sm, color: Palette.amber[500], onPressed: () => openMeeting(context, r['meeting_url'] as String?)),
                  AppButton(title: 'Joins & end class', size: ButtonSize.sm, variant: ButtonVariant.secondary, onPressed: () => openClass(r)),
                ],
              ),
            ),
          if (data.upcoming.isNotEmpty) ...[
            const SectionHeader(title: 'Scheduled'),
            for (final r in data.upcoming)
              LiveClassRow(
                row: r,
                batch: data.batchNames['${r['batch_id']}'],
                subtitle: _upcomingText(r),
                actions: [
                  AppButton(title: 'Cancel', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => cancelScheduled(r)),
                  AppButton(title: 'Start now', size: ButtonSize.sm, loading: busy.value == '${r['id']}', onPressed: () => startScheduled(r)),
                ],
              ),
          ],
          if (data.past.isNotEmpty) ...[
            const SectionHeader(title: 'Past classes', subtitle: 'Tap for who joined, attendance and whiteboard photos'),
            for (final r in data.past)
              LiveClassRow(
                row: r,
                batch: data.batchNames['${r['batch_id']}'],
                onTap: () => openClass(r),
                badge: r['attendance_marked_at'] != null ? const AppBadge(label: 'Attendance saved', tone: BadgeTone.success) : null,
              ),
          ],
          if (d.batches.isNotEmpty && data.live.isEmpty && data.upcoming.isEmpty && data.past.isEmpty)
            EmptyState(
              title: 'No live classes yet',
              description: 'Start a class with your Google Meet, Zoom or Jitsi link. Students get a "tap to join" notification and you see who joined.',
              icon: Icon(LucideIcons.video, size: 26, color: c.mutedForeground),
            ),
        ],
      ),
    );
  }
}

/// Start now or schedule: batch, topic, meeting link (prefilled from the batch default).
class StartLiveSheet extends HookConsumerWidget {
  final List<({String id, String name})> batches;
  final Map<String, String> links;
  const StartLiveSheet({super.key, required this.batches, required this.links});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final batchId = useState(batches.first.id);
    final topic = useState('');
    final link = useTextEditingController(text: links[batches.first.id] ?? '');
    useListenable(link);
    final saveDefault = useState(links[batches.first.id] == null);
    final later = useState(false);
    final date = useState<String?>(null);
    final time = useState('17:00');
    final saving = useState(false);
    final linkError = useState<String?>(null);

    void pickBatch(String id) {
      batchId.value = id;
      final saved = links[id];
      if (saved != null) link.text = saved;
      saveDefault.value = saved == null;
    }

    Future<void> submit() async {
      final url = cleanMeetingUrl(link.text);
      linkError.value = url == null ? 'Paste the full https:// meeting link' : null;
      if (url == null) return;
      DateTime? at;
      if (later.value) {
        at = istInstant(date.value, time.value);
        if (at == null || at.isBefore(DateTime.now().add(const Duration(minutes: 2)))) return toast.error('Pick a time in the future');
      }
      saving.value = true;
      try {
        final res = await api<Map<String, dynamic>>(
          '/api/live/start',
          body: {
            'batchId': batchId.value,
            'topic': topic.value.trim(),
            'meetingUrl': url,
            'saveDefault': saveDefault.value || links[batchId.value] != url,
            if (at != null) 'scheduledAt': at.toIso8601String(),
          },
        );
        final n = res['notified'] ?? 0;
        toast.success(
          at == null ? 'Class is live' : 'Class scheduled for ${formatIstShort(at)}',
          '$n student${n == 1 ? '' : 's'} notified${at != null ? '; they are reminded 10 minutes before' : ''}',
        );
        if (context.mounted) Navigator.of(context).pop(Map<String, dynamic>.from(res['liveClass'] as Map));
      } catch (e) {
        toast.error(at == null ? 'Could not start the class' : 'Could not schedule', isMissingSchema(e) ? 'Live classes need the one-time update ($opsMigration).' : errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<String>(
          label: 'Batch',
          value: batchId.value,
          searchable: batches.length > 8,
          onChanged: pickBatch,
          options: [for (final b in batches) SelectOption(value: b.id, label: b.name)],
        ),
        AppInput(label: 'Topic', value: topic.value, onChanged: (v) => topic.value = v, maxLength: 120, placeholder: 'e.g. Quadratic equations'),
        AppInput(label: 'Meeting link', controller: link, error: linkError.value, keyboardType: TextInputType.url, hint: 'Google Meet, Zoom or Jitsi (https://…)'),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: saveDefault.value,
          onChanged: (v) => saveDefault.value = v ?? false,
          title: const AppText('Use this link by default for this batch', variant: TextVariant.caption),
        ),
        Segmented<bool>(
          value: later.value,
          onChanged: (v) => later.value = v,
          options: const [
            SegmentOption(value: false, label: 'Start now'),
            SegmentOption(value: true, label: 'Schedule'),
          ],
        ),
        if (later.value)
          Wrap(
            spacing: Spacing.md,
            runSpacing: Spacing.md,
            children: [
              SizedBox(
                width: 170,
                child: DateField(label: 'Date', value: date.value, onChanged: (v) => date.value = v, minimumDate: DateTime.now().subtract(const Duration(days: 1))),
              ),
              SizedBox(
                width: 130,
                child: DateField(label: 'Time (IST)', value: time.value, mode: DateFieldMode.time, onChanged: (v) => time.value = v),
              ),
            ],
          ),
        AppButton(title: later.value ? 'Schedule & notify' : 'Go live & notify students', loading: saving.value, onPressed: submit, fullWidth: true),
      ],
    );
  }
}
