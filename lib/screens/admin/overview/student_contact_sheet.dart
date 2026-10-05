import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../auth/admin_scope.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/whatsapp.dart';
import '../../../models/profile.dart';
import '../../../navigation/role_nav.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

/// Admin tab roots switch branch (`go`); every other admin path stacks (`push`).
void openAdminPath(BuildContext context, String path) {
  final isTab = roleTabs[UserRole.admin]!.any((t) => t.path == Uri.parse(path).path);
  isTab ? context.go(path) : context.push(path);
}

/// The Students list filtered to [query] (an email when known: names repeat).
String studentsSearchPath(String query) => '/admin/students?q=${Uri.encodeQueryComponent(query.trim())}';

/// Profile columns [studentContacts] reads.
const studentContactColumns = 'email, phone, father_name, father_phone, mother_name, mother_phone';

typedef StudentContact = ({String label, String phone});

/// Parent numbers first (father, mother), then the student's own; unusable and duplicate numbers dropped.
List<StudentContact> studentContacts(Map<String, dynamic>? p) {
  final out = <StudentContact>[];
  final seen = <String>{};
  for (final (label, nameKey, phoneKey) in const [('Father', 'father_name', 'father_phone'), ('Mother', 'mother_name', 'mother_phone'), ('Student', null, 'phone')]) {
    final phone = p?[phoneKey];
    if (phone is! String) continue;
    final digits = toWhatsAppNumber(phone);
    if (digits == null || !seen.add(digits)) continue;
    final name = nameKey == null ? null : p?[nameKey];
    out.add((label: name is String && name.trim().isNotEmpty ? '$label · ${name.trim()}' : label, phone: phone.trim()));
  }
  return out;
}

Future<bool> callPhone(String phone) async {
  final digits = toWhatsAppNumber(phone);
  if (digits == null) return false;
  try {
    return await launchUrl(Uri(scheme: 'tel', path: '+$digits'));
  } catch (_) {
    return false;
  }
}

/// Call / WhatsApp buttons for one number; failures toast instead of silently doing nothing.
class ContactButtons extends ConsumerWidget {
  final String phone;
  final String message;
  final String who;
  const ContactButtons({super.key, required this.phone, required this.message, required this.who});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final dark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Spacing.xs,
      children: [
        AppIconButton(
          label: 'Call $who',
          size: 40,
          icon: Icon(LucideIcons.phone, size: 18, color: c.primary),
          onPressed: () async {
            if (!await callPhone(phone)) toast.error('Could not start a call', phone);
          },
        ),
        AppIconButton(
          label: 'WhatsApp $who',
          size: 40,
          icon: Icon(LucideIcons.messageCircle, size: 18, color: dark ? Palette.green[400] : Palette.green[600]),
          onPressed: () async {
            if (!await openWhatsApp(phone, message)) toast.error('Could not open WhatsApp', phone);
          },
        ),
      ],
    );
  }
}

/// Bottom sheet for one student: why they are listed, every parent / student number with Call and WhatsApp,
/// and Open student. Numbers are fetched when the sheet opens (never cached to disk).
Future<void> showStudentContactSheet(
  BuildContext context, {
  required String studentId,
  required String name,
  String? subtitle,
  List<String> reasons = const [],
  String reasonsTitle = 'Why this student is flagged',
  required String message,
}) =>
    showAppSheet<void>(
      context,
      title: name,
      subtitle: subtitle,
      builder: (sheet) => StudentContactBody(studentId: studentId, name: name, reasons: reasons, reasonsTitle: reasonsTitle, message: message, host: context),
    );

class StudentContactBody extends HookConsumerWidget {
  final String studentId, name, message, reasonsTitle;
  final List<String> reasons;
  /// Screen context: navigation happens from it once the sheet has closed.
  final BuildContext host;
  const StudentContactBody({super.key, required this.studentId, required this.name, required this.reasons, required this.reasonsTitle, required this.message, required this.host});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final canOpen = adminCanOpen(ref.watch(adminScopeProvider), '/admin/students');
    final q = useAsyncData<Map<String, dynamic>?>(
      () => supabase.from('profiles').select(studentContactColumns).eq('id', studentId).maybeSingle(),
      keys: [studentId],
      refetchOnFocus: false,
    );
    final contacts = useMemoized(() => studentContacts(q.data), [q.data]);
    final email = q.data?['email'];

    void openStudent() {
      // Close every sheet stacked above the screen (this one may sit on the absentees list).
      Navigator.of(context).popUntil((r) => r is! PopupRoute);
      final query = email is String && email.isNotEmpty ? email : name;
      Future.delayed(const Duration(milliseconds: 120), () {
        if (host.mounted) openAdminPath(host, studentsSearchPath(query));
      });
    }

    Widget section(String title) => AppText(title, variant: TextVariant.label, tone: TextTone.muted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (reasons.isNotEmpty) ...[
          section(reasonsTitle),
          for (final r in reasons)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.triangleAlert, size: 16, color: Palette.amber[600])),
                Expanded(child: AppText(r, variant: TextVariant.caption)),
              ],
            ),
        ],
        section('Contact'),
        if (q.loading && q.data == null)
          const Column(spacing: Spacing.sm, children: [Skeleton(widthFactor: 0.8, height: 18), Skeleton(widthFactor: 0.6, height: 18)])
        else if (q.error != null && q.data == null)
          Row(
            spacing: Spacing.sm,
            children: [
              const Expanded(child: AppText('Could not load phone numbers.', variant: TextVariant.caption, tone: TextTone.destructive)),
              AppButton(title: 'Retry', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: q.refetch),
            ],
          )
        else if (contacts.isEmpty)
          const AppText('No phone number on file for this student or their parents. Add one from the Students page.', variant: TextVariant.caption, tone: TextTone.muted)
        else
          for (final ct in contacts)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.xs),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
              child: Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(ct.label, variant: TextVariant.label, maxLines: 1),
                        AppText(ct.phone, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                      ],
                    ),
                  ),
                  ContactButtons(phone: ct.phone, message: message, who: ct.label.split(' · ').first.toLowerCase()),
                ],
              ),
            ),
        if (canOpen)
          AppButton(
            title: 'Open student',
            variant: ButtonVariant.outline,
            fullWidth: true,
            icon: Icon(LucideIcons.userRound, size: 16, color: c.foreground),
            onPressed: openStudent,
          ),
      ],
    );
  }
}
