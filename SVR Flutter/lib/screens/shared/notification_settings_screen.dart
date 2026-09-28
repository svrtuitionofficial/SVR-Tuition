import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/retry.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart' show useOnAppResume;
import '../../lib/date_utils.dart' show formatTimeRange;
import '../../lib/haptics.dart';
import '../../lib/notification_prefs.dart';
import '../../lib/push.dart';
import '../../models/profile.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Mute push categories and set quiet hours. Saved to `profiles.notification_prefs` (the server skips muted
/// pushes; in-app notifications are still created) and mirrored locally for the foreground banner check.
class NotificationSettingsScreen extends HookConsumerWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    final toast = ref.read(toastProvider);
    final auth = ref.read(authProvider.notifier);
    // Server copy wins (another device may have changed it); the local copy paints before the column exists.
    final server = profile?.raw['notification_prefs'];
    final prefs = useState(server is Map ? NotificationPrefs.fromJson(server) : NotificationPrefs.loadLocal());

    useEffect(() {
      if (server is Map) NotificationPrefs.fromJson(server).saveLocal();
      return null;
    }, const []);

    // Quick toggles are written one after another, newest last: two overlapping requests could land out of
    // order on a slow connection and leave the server with the older choice.
    final writes = useRef<Future<void>>(Future.value());
    final saved = useRef(prefs.value);
    Future<void> save(NotificationPrefs next) {
      final p = profile;
      if (p == null) return Future.value();
      prefs.value = next;
      haptics.selection();
      return writes.value = writes.value.then((_) async {
        try {
          await supabase.from('profiles').update({'notification_prefs': next.toJson(), 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', p.id);
          await next.saveLocal();
          saved.value = next;
          auth.setProfile(Profile.fromJson({...p.raw, 'notification_prefs': next.toJson()}));
        } catch (e) {
          if (!context.mounted) return;
          // Roll back to what the server last accepted, unless a newer toggle is already on its way.
          if (identical(prefs.value, next)) prefs.value = saved.value;
          toast.error('Could not save notification settings', errorMessage(e));
        }
      });
    }

    // Device permission: the category switches do nothing while pushes are blocked on this phone.
    final status = useState<PushStatus?>(null);
    final enabling = useState(false);
    void checkPermission() {
      getPermissionStatus().then((s) {
        if (context.mounted) status.value = s;
      }).catchError((_) {});
    }

    useEffect(() {
      checkPermission();
      return null;
    }, const []);
    // Back from the phone's settings: the "Push is off" card goes away as soon as notifications are allowed.
    useOnAppResume(checkPermission);

    Future<void> enablePush() async {
      enabling.value = true;
      try {
        final token = await subscribeToPush();
        final ok = token != null && await saveSubscriptionToServer(token);
        if (!context.mounted) return;
        status.value = await getPermissionStatus();
        ok ? toast.success('Push notifications turned on') : toast.error('Could not turn on push', 'Allow notifications for SVR Tuition in your phone settings.');
      } finally {
        if (context.mounted) enabling.value = false;
      }
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Notification Settings'),
      body: AppScreen(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            if (status.value == PushStatus.denied || status.value == PushStatus.undetermined) _PushOffCard(denied: status.value == PushStatus.denied, loading: enabling.value, onEnable: enablePush),
            NotificationSettingsView(prefs: prefs.value, onChanged: save),
          ],
        ),
      ),
    );
  }
}

const _categories = [
  (NotificationCategory.chat, LucideIcons.messageSquare, 'Chat messages', 'New messages from tutors, students and batch groups.'),
  (NotificationCategory.academic, LucideIcons.bookOpen, 'Classes & academics', 'Homework, tests, quizzes, attendance and late arrivals, marks and weekly summaries.'),
  (NotificationCategory.fees, LucideIcons.indianRupee, 'Fees & payments', 'Fee reminders, payment confirmations and receipts.'),
  (NotificationCategory.announcements, LucideIcons.megaphone, 'Announcements', 'Centre news, holidays and everything else.'),
];

Color _tint(NotificationCategory c) => switch (c) {
      NotificationCategory.chat => Palette.rose[600]!,
      NotificationCategory.academic => Palette.blue[600]!,
      NotificationCategory.fees => Palette.emerald[600]!,
      NotificationCategory.announcements => Palette.indigo[600]!,
    };

/// Stateless body: the screen owns saving, tests pump this directly.
class NotificationSettingsView extends ConsumerWidget {
  final NotificationPrefs prefs;
  final ValueChanged<NotificationPrefs> onChanged;
  const NotificationSettingsView({super.key, required this.prefs, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    Widget toggle({required IconData icon, required Color tint, required String title, required String subtitle, required bool value, required ValueChanged<bool> onToggle}) => Row(
          spacing: Spacing.md,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
              child: Icon(icon, size: 20, color: tint),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  AppText(title, variant: TextVariant.label),
                  AppText(subtitle, variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
            Semantics(label: title, child: Switch.adaptive(value: value, onChanged: onToggle, activeTrackColor: c.primary)),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.lg,
            children: [
              const CardHeader(title: 'Push notifications', subtitle: 'Muted categories still appear in your notifications inbox.'),
              for (final (cat, icon, title, desc) in _categories)
                toggle(
                  icon: icon,
                  tint: _tint(cat),
                  title: title,
                  subtitle: desc,
                  value: !prefs.muted.contains(cat),
                  onToggle: (on) => onChanged(prefs.copyWith(muted: on ? ({...prefs.muted}..remove(cat)) : {...prefs.muted, cat})),
                ),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.lg,
            children: [
              toggle(
                icon: LucideIcons.moon,
                tint: Palette.violet[600]!,
                title: 'Quiet hours',
                subtitle: prefs.quietEnabled
                    ? '${formatTimeRange(prefs.quietStart, prefs.quietEnd)} IST. Security alerts still come through.'
                    : 'Pause pushes overnight. Security alerts still come through.',
                value: prefs.quietEnabled,
                onToggle: (on) => onChanged(prefs.copyWith(quietEnabled: on)),
              ),
              if (prefs.quietEnabled)
                Row(
                  spacing: Spacing.md,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: DateField(label: 'From', mode: DateFieldMode.time, value: prefs.quietStart, onChanged: (v) => onChanged(prefs.copyWith(quietStart: v)))),
                    Expanded(child: DateField(label: 'To', mode: DateFieldMode.time, value: prefs.quietEnd, onChanged: (v) => onChanged(prefs.copyWith(quietEnd: v)))),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PushOffCard extends ConsumerWidget {
  final bool denied;
  final bool loading;
  final VoidCallback onEnable;
  const _PushOffCard({required this.denied, required this.loading, required this.onEnable});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: Palette.amber[500]!.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Radii.md)),
                child: Icon(LucideIcons.bellOff, size: 20, color: Palette.amber[600]),
              ),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText('Push is off on this phone', variant: TextVariant.label),
                    AppText('You will still see everything in the notifications inbox.', variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
              ),
            ],
          ),
          denied
              ? AppText('Allow notifications for SVR Tuition in your phone settings, then come back here.', variant: TextVariant.small, color: c.mutedForeground)
              : AppButton(title: 'Turn on push notifications', loading: loading, onPressed: onEnable, icon: const Icon(LucideIcons.bellRing, size: 16, color: Palette.white)),
        ],
      ),
    );
  }
}
