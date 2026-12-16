import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../auth/auth_provider.dart';
import '../data/repositories/portal_workflows_repository.dart';
import '../auth/mfa_gate.dart';
import '../hooks/use_async_data.dart' show useOnAppResume;
import '../lib/home_widget_sync.dart';
import '../models/profile.dart';

/// Signed-in background chores for every role shell: the student's daily streak check-in, the Android
/// home-screen widget refresh, and (admins) the 2-step verification gate once per session.
class ShellLifecycle extends HookConsumerWidget {
  final UserRole role;
  final Widget child;
  const ShellLifecycle({super.key, required this.role, required this.child});

  static String? _mfaCheckedFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(userIdProvider);

    useEffect(() {
      if (uid == null) return null;
      const repo = PortalWorkflowsRepository();
      void touch() {
        if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
          unawaited(repo.recordHeartbeat().catchError((_) {}));
        }
      }
      touch();
      final timer = Timer.periodic(const Duration(minutes: 1), (_) => touch());
      final lifecycle = AppLifecycleListener(onResume: touch);
      return () { timer.cancel(); lifecycle.dispose(); };
    }, [uid]);

    void chores() {
      unawaited(recordDailyActivity(ref));
      unawaited(syncHomeWidget(ref));
    }

    useEffect(() {
      if (uid == null) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!context.mounted) return;
        chores();
        if (role == UserRole.admin && _mfaCheckedFor != uid) {
          _mfaCheckedFor = uid;
          final ok = await ensureAdminMfa(context);
          if (!ok) {
            _mfaCheckedFor = null;
            await ref.read(authProvider.notifier).signOut();
          }
        }
      });
      return null;
    }, [uid, role]);

    useOnAppResume(() {
      if (uid != null) chores();
    });

    return child;
  }
}
