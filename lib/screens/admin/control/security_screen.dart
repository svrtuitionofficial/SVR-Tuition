import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../auth/mfa_gate.dart';
import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatDateTime, formatRelativeTime, getTodayIST;
import '../../../lib/files.dart' show downloadAndShare, openExternal;
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

const _migration = '20261006_admin_control.sql';

class BackupRun {
  final String id, trigger, status, startedAt;
  final String? finishedAt, driveFolderUrl, driveFileUrl, error;
  final int? sizeBytes;
  final Map<String, dynamic>? counts;
  const BackupRun({
    required this.id,
    required this.trigger,
    required this.status,
    required this.startedAt,
    this.finishedAt,
    this.driveFolderUrl,
    this.driveFileUrl,
    this.error,
    this.sizeBytes,
    this.counts,
  });

  factory BackupRun.fromJson(Map<String, dynamic> j) => BackupRun(
    id: '${j['id']}',
    trigger: '${j['trigger']}',
    status: '${j['status']}',
    startedAt: '${j['started_at']}',
    finishedAt: j['finished_at'] as String?,
    driveFolderUrl: j['drive_folder_url'] as String?,
    driveFileUrl: j['drive_file_url'] as String?,
    error: j['error'] as String?,
    sizeBytes: (j['size_bytes'] as num?)?.toInt(),
    counts: j['table_counts'] is Map ? Map<String, dynamic>.from(j['table_counts'] as Map) : null,
  );

  int get rows => counts?.values.fold<int>(0, (s, v) => s + ((v as num?)?.toInt() ?? 0)) ?? 0;
}

String formatBytes(int? b) {
  if (b == null) return '';
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
}

typedef SecurityData = ({List<Factor> factors, AuthenticatorAssuranceLevels? aal, bool? requireMfa, List<BackupRun>? backups});

Future<SecurityData> _load() async {
  final factors = await supabase.auth.mfa.listFactors();
  final aal = supabase.auth.mfa.getAuthenticatorAssuranceLevel().currentLevel;
  bool? requireMfa;
  List<BackupRun>? backups;
  try {
    final s = await supabase.from('owner_settings').select('require_admin_mfa').eq('id', 1).maybeSingle();
    requireMfa = s?['require_admin_mfa'] == true;
    backups = [
      for (final r
          in await supabase
              .from('backup_runs')
              .select('id, trigger, status, started_at, finished_at, drive_folder_url, drive_file_url, error, size_bytes, table_counts')
              .order('started_at', ascending: false)
              .limit(5))
        BackupRun.fromJson(r),
    ];
  } catch (e) {
    if (!isMissingSchema(e)) rethrow;
  }
  return (
    factors: [
      for (final f in factors.all)
        if (f.factorType == FactorType.totp && f.status == FactorStatus.verified) f,
    ],
    aal: aal,
    requireMfa: requireMfa,
    backups: backups,
  );
}

/// Admin › Security (owner only): two-step verification for this account, the "require 2FA for admins" policy,
/// and backups (Google Drive "SVR Backups/YYYY-MM-DD", daily at 3 AM + on demand, plus a direct download).
class SecurityScreen extends HookConsumerWidget {
  const SecurityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final data = useAsyncData(_load);
    final busy = useState<String?>(null);

    Future<void> enroll() async {
      final done = await showAppSheet<bool>(
        context,
        title: 'Set up two-step verification',
        builder: (ctx) => TotpEnrollForm(onDone: () => Navigator.of(ctx).pop(true)),
      );
      if (done == true) await data.refetch();
    }

    Future<void> remove(Factor f) async {
      if (!await confirm(
        context,
        'Turn off two-step verification for your account? Anyone with your password could then sign in.',
        title: 'Remove authenticator',
        confirmLabel: 'Remove',
        destructive: true,
      )) {
        return;
      }
      if (!context.mounted) return;
      // Supabase only removes a verified factor from an AAL2 session: verify a code first when needed.
      if (supabase.auth.mfa.getAuthenticatorAssuranceLevel().currentLevel != AuthenticatorAssuranceLevels.aal2) {
        final ok = await showAppSheet<bool>(
          context,
          title: 'Confirm with a code',
          builder: (ctx) => MfaCodeForm(onVerified: () => Navigator.of(ctx).pop(true)),
        );
        if (ok != true) return;
      }
      busy.value = 'remove';
      try {
        await supabase.auth.mfa.unenroll(f.id);
        toast.success('Two-step verification turned off');
        await data.refetch();
      } catch (e) {
        toast.error('Could not remove the authenticator', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> setPolicy(bool on) async {
      final d = data.data;
      if (d == null) return;
      if (on && d.factors.isEmpty) {
        toast.info('Set up your own authenticator first', 'Otherwise you would be asked to do it at your next sign-in.');
        return;
      }
      if (!await confirm(
        context,
        on ? 'Every admin will have to set up an authenticator app and enter a code at sign-in.' : 'Admins will no longer be required to use two-step verification.',
        title: on ? 'Require 2FA for admins' : 'Stop requiring 2FA',
        confirmLabel: on ? 'Require' : 'Turn off',
      )) {
        return;
      }
      busy.value = 'policy';
      try {
        await supabase.from('owner_settings').update({'require_admin_mfa': on}).eq('id', 1);
        toast.success(on ? 'Admins must now use 2FA' : '2FA is optional for admins');
        await data.refetch();
      } catch (e) {
        toast.error('Could not change the policy', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> backupNow() async {
      if (busy.value != null) return;
      if (!await confirm(context, 'Back up all key tables to Google Drive (SVR Backups) now? It takes up to a minute.', title: 'Back up now', confirmLabel: 'Back up')) return;
      busy.value = 'backup';
      try {
        final res = await api<Map<String, dynamic>>('/api/admin/backup', method: 'POST', body: const {}, timeout: const Duration(seconds: 75));
        toast.success('Backup saved to Google Drive', '${res['rows'] ?? ''} rows · ${formatBytes((res['sizeBytes'] as num?)?.toInt())}');
        await data.refetch();
      } catch (e) {
        toast.error('Backup failed', e is ApiError && e.status == 404 ? 'Deploy the latest server, then try again.' : errorMessage(e));
        await data.refetch();
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> download() async {
      if (busy.value != null) return;
      busy.value = 'download';
      try {
        await downloadAndShare('/api/admin/backup?download=1&t=${DateTime.now().millisecondsSinceEpoch}', 'svr-backup-${getTodayIST()}.zip', resolveRedirect: false);
        await data.refetch();
      } catch (e) {
        toast.error('Download failed', e is ApiError && e.status == 404 ? 'Deploy the latest server, then try again.' : errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Widget body;
    if (data.data == null) {
      body = Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: data.error != null ? ErrorState(error: data.error, onRetry: data.refetch) : const SkeletonList(count: 3),
      );
    } else {
      body = SecurityView(
        data: data.data!,
        busy: busy.value,
        onRefresh: data.refresh,
        onRetry: data.refetch,
        onEnroll: enroll,
        onRemove: remove,
        onPolicy: setPolicy,
        onBackup: backupNow,
        onDownload: download,
      );
    }
    return Scaffold(appBar: stackAppBar(context, ref, 'Security & backups'), body: body);
  }
}

/// Security body (layout-tested).
class SecurityView extends ConsumerWidget {
  final SecurityData data;
  final String? busy;
  final Future<void> Function() onRefresh;
  final VoidCallback onRetry, onEnroll, onBackup, onDownload;
  final void Function(Factor) onRemove;
  final void Function(bool) onPolicy;
  const SecurityView({
    super.key,
    required this.data,
    required this.busy,
    required this.onRefresh,
    required this.onRetry,
    required this.onEnroll,
    required this.onRemove,
    required this.onPolicy,
    required this.onBackup,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final d = data;
    final last = d.backups?.firstOrNull;
    final lastOk = d.backups?.where((b) => b.status == 'success').firstOrNull;
    return AppScreen(
      onRefresh: onRefresh,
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
                  title: 'Two-step verification',
                  subtitle: d.factors.isEmpty ? 'Off · a password alone opens your account' : 'On · a code from your authenticator is needed at sign-in',
                  right: AppBadge(label: d.factors.isEmpty ? 'Off' : 'On', tone: d.factors.isEmpty ? BadgeTone.warning : BadgeTone.success),
                ),
                if (d.factors.isEmpty)
                  AppButton(title: 'Set up authenticator app', icon: const Icon(LucideIcons.shieldPlus, size: 16), fullWidth: true, onPressed: onEnroll)
                else
                  for (final f in d.factors)
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(LucideIcons.smartphone, size: 18, color: c.mutedForeground),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppText((f.friendlyName ?? '').isEmpty ? 'Authenticator app' : f.friendlyName!, variant: TextVariant.label, maxLines: 1),
                              AppText('Added ${formatRelativeTime(f.createdAt.toIso8601String())}', variant: TextVariant.caption, tone: TextTone.muted),
                            ],
                          ),
                        ),
                        AppButton(title: 'Remove', size: ButtonSize.sm, variant: ButtonVariant.ghost, loading: busy == 'remove', disabled: busy != null, onPressed: () => onRemove(f)),
                      ],
                    ),
                if (d.requireMfa != null) ...[
                  const AppDivider(),
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText('Require 2FA for all admins', variant: TextVariant.label),
                            AppText('Sub-admins must set up an authenticator and enter a code at sign-in.', variant: TextVariant.caption, tone: TextTone.muted),
                          ],
                        ),
                      ),
                      Switch.adaptive(value: d.requireMfa!, onChanged: busy != null ? null : onPolicy),
                    ],
                  ),
                ],
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                CardHeader(
                  title: 'Backups',
                  subtitle: 'Every day at 3:00 AM to Google Drive › SVR Backups (last 14 days kept)',
                  right: last == null
                      ? null
                      : AppBadge(
                          label: last.status == 'success'
                              ? 'OK'
                              : last.status == 'running'
                              ? 'Running'
                              : 'Failed',
                          tone: last.status == 'success'
                              ? BadgeTone.success
                              : last.status == 'running'
                              ? BadgeTone.info
                              : BadgeTone.destructive,
                        ),
                ),
                if (d.backups == null)
                  SetupNeededState(migration: _migration, feature: 'Backups', onRetry: onRetry)
                else ...[
                  AppText(
                    lastOk == null
                        ? 'No successful backup yet.'
                        : 'Last good backup ${formatRelativeTime(lastOk.finishedAt ?? lastOk.startedAt)} · ${lastOk.rows} rows · ${formatBytes(lastOk.sizeBytes)}',
                    variant: TextVariant.caption,
                    tone: lastOk == null ? TextTone.warning : TextTone.muted,
                  ),
                  if (last != null && (last.error ?? '').isNotEmpty)
                    AppText(
                      last.status == 'failed' ? 'Last attempt failed: ${last.error}' : last.error!,
                      variant: TextVariant.caption,
                      tone: last.status == 'failed' ? TextTone.destructive : TextTone.warning,
                      maxLines: 4,
                    ),
                  Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.sm,
                    children: [
                      AppButton(title: 'Back up now', icon: const Icon(LucideIcons.cloudUpload, size: 16), loading: busy == 'backup', disabled: busy != null, onPressed: onBackup),
                      AppButton(
                        title: 'Download export',
                        variant: ButtonVariant.outline,
                        icon: const Icon(LucideIcons.download, size: 16),
                        loading: busy == 'download',
                        disabled: busy != null,
                        onPressed: onDownload,
                      ),
                    ],
                  ),
                  for (final b in d.backups!)
                    ListRow(
                      title:
                          '${b.trigger == 'cron'
                              ? 'Daily'
                              : b.trigger == 'download'
                              ? 'Download'
                              : 'Manual'} · ${formatDateTime(b.startedAt)}',
                      subtitle: b.status == 'success' ? '${b.rows} rows · ${formatBytes(b.sizeBytes)}' : (b.status == 'running' ? 'In progress' : (b.error ?? 'Failed')),
                      left: Icon(
                        b.status == 'success' ? LucideIcons.circleCheck : (b.status == 'running' ? LucideIcons.loaderCircle : LucideIcons.circleX),
                        size: 18,
                        color: b.status == 'success' ? c.success : (b.status == 'running' ? c.primary : c.destructive),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: Spacing.xs),
                      onTap: (b.driveFolderUrl ?? '').isEmpty ? null : () => openExternal(b.driveFolderUrl, context: context),
                    ),
                ],
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                const CardHeader(title: 'Owner controls'),
                ListRow(
                  title: 'Approvals',
                  subtitle: 'Refunds, waivers, deletions and salaries staff asked for',
                  left: const Icon(LucideIcons.stamp, size: 18),
                  onTap: () => context.push('/admin/approvals'),
                ),
                ListRow(title: 'Audit log', subtitle: 'Who changed what, with old and new values', left: const Icon(LucideIcons.scrollText, size: 18), onTap: () => context.push('/admin/audit')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
