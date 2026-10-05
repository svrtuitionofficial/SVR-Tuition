import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/retry.dart';
import '../../../hooks/use_async_data.dart';
import '../../../hooks/use_debounced.dart';
import '../../../lib/confirm.dart';
import '../../../lib/haptics.dart';
import '../../../lib/whatsapp.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../components/user_manager.dart';

// Shared pieces of the admin person profiles (student / tutor / parent): header, contact actions, lazily
// loaded sections, and the account actions that reuse UserManager's sheets.

String? nonEmpty(String? v) => v != null && v.trim().isNotEmpty ? v.trim() : null;

Future<void> _launch(WidgetRef ref, Uri uri, String fail) async {
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  ref.read(toastProvider).error(fail);
}

Future<void> callPhone(WidgetRef ref, String phone) => _launch(ref, Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[\s\-()]'), '')), 'Could not start a call to $phone');

Future<void> emailTo(WidgetRef ref, String email) => _launch(ref, Uri(scheme: 'mailto', path: email), 'No email app found for $email');

Future<void> whatsAppTo(WidgetRef ref, String phone, String text) async {
  if (!await openWhatsApp(phone, text)) ref.read(toastProvider).error('Could not open WhatsApp', '$phone is not a valid mobile number, or WhatsApp is not installed.');
}

/// Avatar, name, contact lines and status badges.
class ProfileHeader extends ConsumerWidget {
  final Profile user;
  final String roleLabel;
  final List<Widget> extraBadges;
  const ProfileHeader({super.key, required this.user, required this.roleLabel, this.extraBadges = const []});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final phone = nonEmpty(user.phone);
    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.md,
        children: [
          Avatar(name: user.fullName, email: user.email, url: user.avatarUrl, size: 64),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                AppText(user.displayName, variant: TextVariant.title, maxLines: 2),
                Row(spacing: 4, children: [Icon(LucideIcons.mail, size: 13, color: c.mutedForeground), Flexible(child: AppText(user.email, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2))]),
                Row(spacing: 4, children: [Icon(LucideIcons.phone, size: 13, color: c.mutedForeground), Flexible(child: AppText(phone ?? 'No phone on file', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1))]),
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.xs),
                  child: Wrap(
                    spacing: Spacing.xs,
                    runSpacing: Spacing.xs,
                    children: [
                      AppBadge(label: roleLabel, tone: BadgeTone.indigo),
                      AppBadge(label: user.isActive ? 'Active' : 'Deactivated', tone: user.isActive ? BadgeTone.success : BadgeTone.destructive),
                      ...extraBadges,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One quick action pill (Call, WhatsApp, Email, Edit...).
class QuickAction extends ConsumerWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool destructive;
  final bool loading;
  const QuickAction({super.key, required this.label, required this.icon, required this.onPressed, this.destructive = false, this.loading = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppButton(
      title: label,
      size: ButtonSize.sm,
      variant: destructive ? ButtonVariant.destructive : ButtonVariant.outline,
      loading: loading,
      onPressed: onPressed,
      icon: Icon(icon, size: 15, color: destructive ? Palette.white : c.foreground),
    );
  }
}

/// Call / WhatsApp / Email for one person, plus [extra] actions; nothing for a missing number.
List<Widget> contactActions(WidgetRef ref, Profile user, {String whatsAppText = 'Hello'}) {
  final phone = nonEmpty(user.phone);
  return [
    if (phone != null) QuickAction(label: 'Call', icon: LucideIcons.phone, onPressed: () => callPhone(ref, phone)),
    if (phone != null) QuickAction(label: 'WhatsApp', icon: LucideIcons.messageCircle, onPressed: () => whatsAppTo(ref, phone, whatsAppText)),
    if (nonEmpty(user.email) != null) QuickAction(label: 'Email', icon: LucideIcons.mail, onPressed: () => emailTo(ref, user.email)),
  ];
}

/// Edit / Reset password / Deactivate (or Activate) for [user], reusing the people-list sheets. Every change is
/// reported through [onChanged] so the list behind this screen patches its row too.
List<Widget> accountActions(BuildContext context, WidgetRef ref, Profile user, {required void Function(Profile) onChanged, required ValueNotifier<bool> toggling}) {
  final toast = ref.read(toastProvider);
  Future<void> toggle() async {
    if (user.isActive &&
        !await confirm(context, 'Deactivate ${user.displayName}? They will be signed out and cannot log in until reactivated.', title: 'Deactivate account', confirmLabel: 'Deactivate', destructive: true)) {
      return;
    }
    toggling.value = true;
    try {
      await patchUserActive(user.id, !user.isActive);
      haptics.lightClick();
      onChanged(withActive(user, !user.isActive));
      toast.success(user.isActive ? 'Account deactivated' : 'Account activated', user.isActive ? '${user.displayName} is signed out and cannot log in' : '${user.displayName} can sign in again');
    } catch (e) {
      toast.error('Failed to update status', errorMessage(e, 'Unknown error'));
    } finally {
      if (context.mounted) toggling.value = false;
    }
  }

  return [
    QuickAction(label: 'Edit', icon: LucideIcons.pencil, onPressed: () => showUserForm(context, role: user.role, editing: user, onSaved: (p) async => p == null ? null : onChanged(p))),
    QuickAction(label: 'Reset password', icon: LucideIcons.key, onPressed: () => showResetPassword(context, user)),
    QuickAction(
      label: user.isActive ? 'Deactivate' : 'Activate',
      icon: user.isActive ? LucideIcons.userX : LucideIcons.userCheck,
      destructive: user.isActive,
      loading: toggling.value,
      onPressed: toggle,
    ),
  ];
}

/// Card with a title row (icon + title + optional trailing action) and a body.
class ProfileSection extends ConsumerWidget {
  final String title;
  final IconData icon;
  final Widget? action;
  final Widget child;
  const ProfileSection({super.key, required this.title, required this.icon, this.action, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return RepaintBoundary(
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Spacing.sm,
                  children: [
                    Icon(icon, size: 18, color: c.primary),
                    AppText(title, variant: TextVariant.heading, maxLines: 1),
                  ],
                ),
                ?action,
              ],
            ),
            child,
          ],
        ),
      ),
    );
  }
}

/// A section body that fetches its own (bounded) data independently of the others, with a skeleton, an inline
/// error + retry, and a reload handle for the section's own writes. One slow table never blanks the profile.
class SectionLoader<T> extends HookConsumerWidget {
  final Future<T> Function() fetch;
  final List<Object?> keys;
  final Widget Function(T data, Future<void> Function() reload) builder;
  final int skeletonLines;
  const SectionLoader({super.key, required this.fetch, required this.builder, this.keys = const [], this.skeletonLines = 3});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = useAsyncData<T>(fetch, keys: keys, refetchOnFocus: false);
    final v = data.data;
    if (v == null) {
      if (data.error != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.xs,
          children: [
            AppText(errorMessage(data.error, 'Could not load this section'), variant: TextVariant.small, tone: TextTone.destructive),
            AppButton(title: 'Retry', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: data.refetch),
          ],
        );
      }
      return Column(spacing: Spacing.sm, children: [for (var i = 0; i < skeletonLines; i++) const Skeleton(height: 18)]);
    }
    return builder(v, data.refetch);
  }
}

/// A plain line inside a section: title / subtitle on the left, [trailing] on the right, optional tap.
class SectionLine extends ConsumerWidget {
  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  const SectionLine({super.key, required this.title, this.subtitle, this.leading, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final body = Container(
      constraints: const BoxConstraints(minHeight: kTouchTarget),
      padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
      child: Row(
        spacing: Spacing.sm,
        children: [
          ?leading,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(title, variant: TextVariant.label, maxLines: 2),
                if (subtitle != null) AppText(subtitle!, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
              ],
            ),
          ),
          ?trailing,
          if (onTap != null) Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
        ],
      ),
    );
    return onTap == null ? body : InkWell(onTap: onTap, child: body);
  }
}

/// Small icon-only contact button for a line (call / WhatsApp a parent).
Widget lineIcon(WidgetRef ref, IconData icon, String label, VoidCallback onPressed, {Color? color}) =>
    AppIconButton(label: label, size: 40, onPressed: onPressed, icon: Icon(icon, size: 17, color: color ?? ref.watch(colorsProvider).primary));

/// Searchable picker over [options]; pops the picked id.
class PickerSheet extends HookConsumerWidget {
  final List<({String id, String title, String? subtitle})> options;
  final String emptyText;
  const PickerSheet({super.key, required this.options, this.emptyText = 'Nothing to pick'});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ctl = useTextEditingController();
    final q = useDebouncedText(ctl).trim().toLowerCase();
    final list = useMemoized(
      () => q.isEmpty ? options : options.where((o) => o.title.toLowerCase().contains(q) || (o.subtitle ?? '').toLowerCase().contains(q)).toList(),
      [options, q],
    );
    if (options.isEmpty) return EmptyState(title: emptyText);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        AppInput(placeholder: 'Search...', controller: ctl, left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground)),
        Flexible(
          child: list.isEmpty
              ? const Padding(padding: EdgeInsets.all(Spacing.lg), child: AppText('No matches', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center))
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: list.length,
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.only(bottom: Spacing.xs),
                    child: ListRow(key: ValueKey(list[i].id), title: list[i].title, subtitle: list[i].subtitle, onTap: () => Navigator.of(context).pop(list[i].id)),
                  ),
                ),
        ),
      ],
    );
  }
}
