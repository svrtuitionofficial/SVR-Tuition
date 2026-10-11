import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../auth/auth_provider.dart';
import '../core/storage.dart';
import '../hooks/use_online.dart';
import '../lib/biometrics.dart';
import '../lib/device_profile.dart';
import '../lib/permissions.dart';
import '../lib/push.dart';
import '../navigation/router.dart' show rootNavigatorKey;
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'prompt_coordinator.dart';

const _kSubscribed = 'svr-push-subscribed';
const _kDismissedAt = 'svr-push-dismissed-at';
const _cooldown24h = Duration(hours: 24);
bool _sessionDismissed = false;

/// Ported PushNotificationProvider soft-ask: 24h + per-session cooldown, silent sync when already granted.
/// Coordinated with [BiometricGate] via [promptCoordinatorProvider] to avoid stacking prompts.
class PushPrompt extends HookConsumerWidget {
  const PushPrompt({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final hasSession = ref.watch(sessionProvider) != null;
    final online = ref.watch(onlineProvider).value ?? true;
    final toast = ref.read(toastProvider);
    final show = useState(false);
    final busy = useState(false);

    useEffect(() {
      var cancelled = false;
      Timer? timer;

      Future<void> schedulePrompt() async {
        if (!hasSession || !online) {
          show.value = false;
          return;
        }
        final status = await getPermissionStatus();
        if (cancelled) return;
        if (status == PushStatus.unsupported || status == PushStatus.denied) return;
        if (status == PushStatus.granted) {
          if (await syncPushRegistration()) await Storage.setJSON(_kSubscribed, true);
          return;
        }
        if (_sessionDismissed) return;
        final dismissedAt = await Storage.getJSON<num>(_kDismissedAt, 0);
        if (cancelled) return;
        if (DateTime.now().millisecondsSinceEpoch - dismissedAt < _cooldown24h.inMilliseconds) return;

        // Coordination: If biometric offer has not been asked yet and is available, give it priority.
        final askedBio = await wasBiometricPromptShown();
        final bioEnabled = await isBiometricLockEnabled();
        final bioInfo = await getBiometricInfo();
        final bioPending = !askedBio && !bioEnabled && bioInfo.available;

        // Delay: 4.5s if biometric onboarding is pending, otherwise 1.5s
        final delayMs = bioPending ? 4500 : 1500;

        timer = Timer(Duration(milliseconds: delayMs), () {
          if (cancelled) return;
          // Check if another prompt or sheet is currently active
          if (ref.read(promptCoordinatorProvider) != ActivePrompt.none) {
            timer = Timer(const Duration(seconds: 3), schedulePrompt);
            return;
          }
          ref.read(promptCoordinatorProvider.notifier).setActive(ActivePrompt.pushPrompt);
          show.value = true;
        });
      }

      schedulePrompt();

      return () {
        cancelled = true;
        timer?.cancel();
        if (show.value) {
          ref.read(promptCoordinatorProvider.notifier).clear();
        }
      };
    }, [hasSession, online]);

    if (!show.value) return const SizedBox.shrink();

    Future<void> decline() async {
      _sessionDismissed = true;
      await Storage.setJSON(_kDismissedAt, DateTime.now().millisecondsSinceEpoch);
      ref.read(promptCoordinatorProvider.notifier).clear();
      show.value = false;
    }

    Future<void> allow() async {
      busy.value = true;
      try {
        // Native prompt (Android 13+ / iOS); if previously blocked, offers "Open Settings" instead of failing silently.
        if (!await ensurePermission(rootNavigatorKey.currentContext ?? context, PermissionKind.notifications)) {
          await decline();
          return;
        }
        final token = await subscribeToPush();
        if (token == null) {
          await decline();
          return;
        }
        final ok = await saveSubscriptionToServer(token);
        if (ok) {
          await Storage.setJSON(_kSubscribed, true);
          toast.success('Notifications enabled!', 'You will receive updates for homework, exams, and attendance.');
        } else {
          toast.error('Failed to enable push notifications.');
        }
        ref.read(promptCoordinatorProvider.notifier).clear();
        show.value = false;
      } catch (e) {
        toast.error('Failed to enable push notifications.', e is Exception ? e.toString() : null);
      } finally {
        busy.value = false;
      }
    }

    return Positioned(
      left: Spacing.lg,
      right: Spacing.lg,
      bottom: MediaQuery.paddingOf(context).bottom + 72,
      // Own layer (Positioned must stay the direct Stack child, so the boundary sits inside it).
      child: RepaintBoundary(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Container(
              padding: const EdgeInsets.all(Spacing.lg),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(Radii.xxl),
                border: Border.all(color: isDark ? (Palette.indigo[700] ?? const Color(0xFF4338CA)) : (Palette.indigo[200] ?? const Color(0xFFC7D2FE))),
                boxShadow: ref.watch(perfProvider.select((p) => p.shadows)) ? Shadows.raised : null,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Row(
                    spacing: Spacing.md,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: Palette.indigo[600], borderRadius: BorderRadius.circular(Radii.lg)),
                        child: const Center(child: Icon(LucideIcons.bellRing, size: 22, color: Palette.white)),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              spacing: 6,
                              children: [
                                Icon(LucideIcons.sparkles, size: 14, color: Palette.indigo[500]),
                                const AppText('Enable Notifications', variant: TextVariant.label),
                              ],
                            ),
                            const AppText('Get instant alerts for homework, test papers, attendance and fee updates.', variant: TextVariant.small, tone: TextTone.muted),
                          ],
                        ),
                      ),
                      AppIconButton(label: 'Close', size: 32, onPressed: decline, icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
                    ],
                  ),
                  Row(
                    spacing: Spacing.md,
                    children: [
                      Expanded(child: AppButton(title: busy.value ? 'Enabling...' : 'Allow', loading: busy.value, onPressed: allow, size: ButtonSize.sm)),
                      AppButton(title: "Don't Allow", variant: ButtonVariant.secondary, onPressed: decline, size: ButtonSize.sm),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
