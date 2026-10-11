import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../auth/auth_provider.dart';
import '../core/storage.dart';
import '../hooks/use_online.dart';
import '../lib/biometrics.dart';
import '../lib/permissions.dart';
import '../lib/push.dart';
import '../navigation/router.dart' show rootNavigatorKey;
import '../ui/toast.dart';
import 'prompt_coordinator.dart';

const _kSubscribed = 'svr-push-subscribed';
const _kDismissedAt = 'svr-push-dismissed-at';
const _cooldown24h = Duration(hours: 24);
bool _sessionDismissed = false;

/// Triggers the native Android / iOS system permission dialog directly without
/// rendering any floating in-app banner over the dashboard.
/// Coordinated with [BiometricGate] via [promptCoordinatorProvider].
class PushPrompt extends HookConsumerWidget {
  const PushPrompt({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasSession = ref.watch(sessionProvider) != null;
    final online = ref.watch(onlineProvider).value ?? true;
    final toast = ref.read(toastProvider);

    useEffect(() {
      var cancelled = false;
      Timer? timer;

      Future<void> schedulePrompt() async {
        if (!hasSession || !online) return;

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

        // Coordination: If biometric offer is pending, give it priority.
        final askedBio = await wasBiometricPromptShown();
        final bioEnabled = await isBiometricLockEnabled();
        final bioInfo = await getBiometricInfo();
        final bioPending = !askedBio && !bioEnabled && bioInfo.available;

        final delayMs = bioPending ? 4500 : 1500;

        timer = Timer(Duration(milliseconds: delayMs), () async {
          if (cancelled) return;
          if (ref.read(promptCoordinatorProvider) != ActivePrompt.none) {
            timer = Timer(const Duration(seconds: 3), schedulePrompt);
            return;
          }

          // Trigger native OS dialog directly:
          _sessionDismissed = true;
          await Storage.setJSON(_kDismissedAt, DateTime.now().millisecondsSinceEpoch);

          final ctx = rootNavigatorKey.currentContext ?? context;
          if (!ctx.mounted) return;

          try {
            final granted = await ensurePermission(ctx, PermissionKind.notifications);
            if (granted) {
              final token = await subscribeToPush();
              if (token != null) {
                final ok = await saveSubscriptionToServer(token);
                if (ok) {
                  await Storage.setJSON(_kSubscribed, true);
                  toast.success('Notifications enabled!', 'You will receive updates for homework, exams, and attendance.');
                }
              }
            }
          } catch (_) {}
        });
      }

      schedulePrompt();

      return () {
        cancelled = true;
        timer?.cancel();
      };
    }, [hasSession, online]);

    return const SizedBox.shrink();
  }
}
