import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/admin_scope.dart';
import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/haptics.dart';
import '../../lib/monitoring.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

bool _missingTable(Object e) => e is PostgrestException && const {'42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204'}.contains(e.code);

class AccessAdmin {
  final String id, name, email;
  /// null = full access (no admin_scopes row).
  final Set<AdminSection>? sections;
  const AccessAdmin({required this.id, required this.name, required this.email, this.sections});

  AccessAdmin withSections(Set<AdminSection>? s) => AccessAdmin(id: id, name: name, email: email, sections: s);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'email': email, 'sections': sections?.map((s) => s.name).toList()};
  factory AccessAdmin.fromJson(Map<String, dynamic> j) =>
      AccessAdmin(id: j['id'] as String, name: j['name'] as String? ?? '', email: j['email'] as String? ?? '', sections: parseAdminSections(j['sections']));
}

/// [missing] = admin_scopes is not deployed (20261003_admin_scopes.sql not applied).
typedef _AccessData = ({List<AccessAdmin> admins, bool missing});

Future<_AccessData> _fetch() async {
  final results = await Future.wait<Object?>([
    supabase.from('profiles').select('id, full_name, email').eq('role', 'admin').eq('is_active', true).order('full_name', ascending: true),
    supabase.from('admin_scopes').select('admin_id, sections').then<Object?>((r) => r, onError: (Object e) => _missingTable(e) ? null : throw e),
  ]);
  final scopes = results[1] as List?;
  final byId = {for (final r in scopes ?? const []) (r as Map)['admin_id'] as String: parseAdminSections(r['sections']) ?? const <AdminSection>{}};
  return (
    admins: [
      for (final p in results[0] as List)
        AccessAdmin(id: p['id'] as String, name: (p['full_name'] as String?)?.trim() ?? '', email: p['email'] as String? ?? '', sections: byId[p['id']]),
    ],
    missing: scopes == null,
  );
}

class AdminAccessScreen extends HookConsumerWidget {
  const AdminAccessScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider);
    // Only a full admin may change scopes (RLS: is_full_admin()); a limited admin sees the list read-only.
    final readOnly = ref.watch(adminScopeProvider) != null;
    final data = useAsyncData<_AccessData>(
      _fetch,
      cacheKey: 'admin-access',
      decode: (j) {
        final m = j as Map;
        return (admins: [for (final a in m['admins'] as List) AccessAdmin.fromJson(Map<String, dynamic>.from(a as Map))], missing: m['missing'] == true);
      },
      encode: (v) => {'admins': [for (final a in v.admins) a.toJson()], 'missing': v.missing},
    );

    Future<bool> save(AccessAdmin admin, Set<AdminSection>? next) async {
      void apply(Set<AdminSection>? s) => data.setData((prev) => prev == null ? null : (admins: [for (final a in prev.admins) a.id == admin.id ? a.withSections(s) : a], missing: prev.missing));
      apply(next); // optimistic
      try {
        if (next == null) {
          await supabase.from('admin_scopes').delete().eq('admin_id', admin.id);
        } else {
          await supabase.from('admin_scopes').upsert({
            'admin_id': admin.id,
            'sections': [for (final s in AdminSection.values) if (next.contains(s)) s.name],
            'updated_by': uid,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
        haptics.successPattern();
        toast.success(next == null ? '${admin.name.isEmpty ? admin.email : admin.name} now has full access' : 'Workspaces updated');
        return true;
      } catch (e, st) {
        apply(admin.sections); // rollback
        haptics.errorPattern();
        if (_missingTable(e)) {
          await data.refetch();
        } else {
          captureException(e, stack: st);
          toast.error(errorMessage(e, 'Could not update access'));
        }
        return false;
      }
    }

    Future<void> open(AccessAdmin admin) => showAppSheet<void>(
          context,
          title: admin.name.isEmpty ? admin.email : admin.name,
          subtitle: 'Choose the workspaces this admin can open',
          builder: (_) => AdminScopeSheet(initial: admin.sections, onSave: (next) => save(admin, next)),
        );

    final d = data.data;
    return Scaffold(
      appBar: AppBar(title: const Text('Admin Access')),
      body: AppScreen(
        onRefresh: data.refresh,
        refreshing: data.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            const AccessNotice(
              icon: LucideIcons.shieldAlert,
              text: 'Workspaces limit what this admin sees in the app. Database permissions still treat them as an admin — give access only to trusted staff.',
            ),
            if (readOnly) const AccessNotice(icon: LucideIcons.lock, text: 'Only a full admin can change workspaces. You can view them here.'),
            if (d == null && data.error == null)
              const SkeletonList(count: 3, lines: 2)
            else if (d == null)
              ErrorState(error: data.error, onRetry: data.refetch)
            else if (d.missing)
              EmptyState(
                icon: const Icon(LucideIcons.databaseZap, size: 26),
                title: 'Workspaces are not enabled yet',
                description: 'Apply the 20261003_admin_scopes.sql migration in Supabase (SQL editor), then tap Check again.',
                action: data.refetch,
                actionLabel: 'Check again',
              )
            else if (d.admins.isEmpty)
              EmptyState(title: 'No active admin accounts', action: data.refetch, actionLabel: 'Refresh')
            else
              for (final a in d.admins)
                AdminAccessRow(
                  key: ValueKey(a.id),
                  admin: a,
                  isYou: a.id == uid,
                  readOnly: readOnly,
                  onTap: readOnly || a.id == uid ? null : () => open(a),
                ),
          ],
        ),
      ),
    );
  }
}

class AccessNotice extends ConsumerWidget {
  final IconData icon;
  final String text;
  const AccessNotice({super.key, required this.icon, required this.text});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final fg = isDark ? Palette.amber[300]! : Palette.amber[800]!;
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50],
        border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.4) : Palette.amber[200]!),
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Icon(icon, size: 18, color: fg),
          Expanded(child: AppText(text, variant: TextVariant.small, color: fg)),
        ],
      ),
    );
  }
}

/// One admin account: name/email and either "Full access" or a chip per workspace.
class AdminAccessRow extends ConsumerWidget {
  final AccessAdmin admin;
  final bool isYou, readOnly;
  final VoidCallback? onTap;
  const AdminAccessRow({super.key, required this.admin, this.isYou = false, this.readOnly = false, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = admin.sections;
    final title = admin.name.isEmpty ? admin.email : admin.name;
    return RepaintBoundary(
      child: Semantics(
        button: onTap != null,
        label: '$title, ${s == null ? 'full access' : s.isEmpty ? 'no workspaces' : s.map((x) => adminSectionLabels[x]).join(', ')}',
        child: AppCard(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              Row(
                spacing: Spacing.md,
                children: [
                  Avatar(name: admin.name, email: admin.email, size: 40),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(title, variant: TextVariant.subheading, maxLines: 1, overflow: TextOverflow.ellipsis),
                        if (admin.name.isNotEmpty) AppText(admin.email, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  if (isYou) const Flexible(child: AppBadge(label: 'You', tone: BadgeTone.primary)),
                  if (onTap != null) Icon(LucideIcons.chevronRight, size: 18, color: c.mutedForeground),
                ],
              ),
              Wrap(
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: s == null
                    ? const [AppBadge(label: 'Full access', tone: BadgeTone.success, icon: Icon(LucideIcons.shieldCheck, size: 12))]
                    : s.isEmpty
                    ? const [AppBadge(label: 'No workspaces', tone: BadgeTone.warning)]
                    : [for (final x in AdminSection.values) if (s.contains(x)) AppBadge(label: adminSectionLabels[x]!, tone: BadgeTone.indigo)],
              ),
              if (isYou && !readOnly) const AppText("You can't change your own access. Another full admin can.", variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full access switch (= no admin_scopes row) or one switch per workspace. At least one workspace when limited.
class AdminScopeSheet extends HookConsumerWidget {
  final Set<AdminSection>? initial;
  final Future<bool> Function(Set<AdminSection>? next) onSave;
  const AdminScopeSheet({super.key, required this.initial, required this.onSave});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final full = useState(initial == null);
    final picked = useState<Set<AdminSection>>(initial ?? AdminSection.values.toSet());
    final saving = useState(false);
    final invalid = !full.value && picked.value.isEmpty;

    Widget toggle(String label, bool value, ValueChanged<bool>? onChanged, {String? hint}) => MergeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kTouchTarget),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(label, variant: TextVariant.label, tone: onChanged == null ? TextTone.muted : TextTone.defaultTone),
                      if (hint != null) AppText(hint, variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                ),
                Switch.adaptive(value: value, onChanged: onChanged, activeTrackColor: c.primary),
              ],
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.xs,
      children: [
        toggle('Full access', full.value, saving.value ? null : (v) => full.value = v, hint: 'Every admin area, including Admin Access'),
        Divider(color: c.border, height: Spacing.lg),
        for (final s in AdminSection.values)
          toggle(
            adminSectionLabels[s]!,
            full.value || picked.value.contains(s),
            full.value || saving.value ? null : (v) => picked.value = v ? {...picked.value, s} : ({...picked.value}..remove(s)),
          ),
        if (invalid) const AppText('Pick at least one workspace, or turn on Full access.', variant: TextVariant.small, tone: TextTone.destructive),
        const SizedBox(height: Spacing.sm),
        AppButton(
          title: 'Save',
          fullWidth: true,
          loading: saving.value,
          disabled: invalid,
          onPressed: () async {
            saving.value = true;
            final ok = await onSave(full.value ? null : picked.value);
            if (!context.mounted) return;
            saving.value = false;
            if (ok) Navigator.of(context).pop();
          },
        ),
      ],
    );
  }
}
