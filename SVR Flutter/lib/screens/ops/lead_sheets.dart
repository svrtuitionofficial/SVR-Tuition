import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/env.dart';
import '../../core/supabase.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show getTodayIST;
import '../../lib/files.dart' show openExternal;
import '../../lib/share.dart' show shareText;
import '../../lib/whatsapp.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ops_logic.dart';

typedef BatchLite = ({String id, String name});

BadgeTone stageTone(String s) => switch (s) {
  'new' => BadgeTone.info,
  'contacted' => BadgeTone.indigo,
  'demo_scheduled' => BadgeTone.violet,
  'demo_done' => BadgeTone.warning,
  'joined' => BadgeTone.success,
  'lost' => BadgeTone.destructive,
  _ => BadgeTone.neutral,
};

/// Active batches for demo / enrolment pickers.
Future<List<BatchLite>> loadActiveBatches() async {
  final rows = await supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(500);
  return [for (final r in rows) (id: '${r['id']}', name: '${r['name'] ?? 'Batch'}')];
}

/// Activity log row; failures are swallowed (the action itself already happened).
Future<void> logLeadActivity(String leadId, String kind, {String? note, String? from, String? to}) async {
  try {
    await supabase.from('lead_activities').insert({'lead_id': leadId, 'kind': kind, 'note': ?note, 'from_status': ?from, 'to_status': ?to, 'created_by': supabase.auth.currentUser?.id});
  } catch (_) {}
}

/// One-tap call: opens the dialer and logs the call.
Future<void> callLead(BuildContext context, WidgetRef ref, Lead lead) async {
  if (Env.isWhatsAppSandboxed) {
    ref.read(toastProvider).info('Staging sandbox', 'Outbound phone calls are blocked in staging.');
    return;
  }
  final phone = lead.contactPhone;
  if (phone == null) {
    ref.read(toastProvider).error('No phone number saved for this lead');
    return;
  }
  final ok = await launchUrl(Uri(scheme: 'tel', path: phone));
  if (!ok) {
    ref.read(toastProvider).error('Could not open the dialer');
    return;
  }
  await logLeadActivity(lead.id, 'call', note: 'Called $phone');
}

/// One-tap WhatsApp with a greeting; logs it.
Future<void> whatsAppLead(BuildContext context, WidgetRef ref, Lead lead) async {
  final phone = lead.contactPhone;
  final greeting = 'Hello${lead.parentName != null ? ' ${lead.parentName}' : ''}, this is SVR Tuition about ${lead.name}\'s admission enquiry.';
  if (phone == null || !await openWhatsApp(phone, greeting)) {
    ref.read(toastProvider).error('Could not open WhatsApp for this number');
    return;
  }
  await logLeadActivity(lead.id, 'whatsapp', note: 'WhatsApp to $phone');
}

/// Add or edit a lead.
class LeadFormSheet extends HookConsumerWidget {
  final Lead? lead;
  final VoidCallback onSaved;
  const LeadFormSheet({super.key, this.lead, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider);
    final l = lead;
    final name = useState(l?.name ?? '');
    final standard = useState(l?.standard ?? '');
    final board = useState(l?.board ?? '');
    final subjects = useState(l?.subjects.join(', ') ?? '');
    final parentName = useState(l?.parentName ?? '');
    final parentPhone = useState(l?.parentPhone ?? '');
    final phone = useState(l?.phone ?? '');
    final email = useState(l?.email ?? '');
    final area = useState(l?.area ?? '');
    final source = useState(l?.source ?? 'walk_in');
    final referral = useState(l?.referralCode ?? '');
    final notes = useState(l?.notes ?? '');
    final assignedTo = useState<String?>(l?.assignedTo ?? uid);
    final errors = useState<Map<String, String>>({});
    final saving = useState(false);
    final admins = useMemoized(() => supabase.from('profiles').select('id, full_name').eq('role', 'admin').eq('is_active', true).order('full_name').limit(50));
    final adminsSnap = useFuture(admins);

    Future<void> save() async {
      final e = <String, String>{};
      if (name.value.trim().length < 2) e['name'] = 'Enter the student name';
      final pp = parentPhone.value.trim().isEmpty ? null : normalizeIndianMobile(parentPhone.value);
      final sp = phone.value.trim().isEmpty ? null : normalizeIndianMobile(phone.value);
      if (parentPhone.value.trim().isNotEmpty && pp == null) e['parentPhone'] = 'Enter a valid 10-digit mobile number';
      if (phone.value.trim().isNotEmpty && sp == null) e['phone'] = 'Enter a valid 10-digit mobile number';
      if (pp == null && sp == null && e.isEmpty) e['parentPhone'] = 'Add at least one phone number';
      if (email.value.trim().isNotEmpty && !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.value.trim())) e['email'] = 'Enter a valid email';
      errors.value = e;
      if (e.isNotEmpty) return;
      String? t(ValueNotifier<String> v) => v.value.trim().isEmpty ? null : v.value.trim();
      final row = {
        'name': name.value.trim(),
        'standard': t(standard),
        'board': t(board),
        'subjects': [
          for (final s in subjects.value.split(','))
            if (s.trim().isNotEmpty) s.trim(),
        ],
        'parent_name': t(parentName),
        'parent_phone': pp,
        'phone': sp,
        'email': t(email),
        'area': t(area),
        'source': source.value,
        'referral_code': t(referral)?.toUpperCase(),
        'notes': t(notes),
        'assigned_to': assignedTo.value,
      };
      saving.value = true;
      try {
        if (l == null) {
          final created = await supabase.from('leads').insert({...row, 'created_by': uid, 'next_follow_up_at': DateTime.now().toUtc().toIso8601String()}).select('id').single();
          await logLeadActivity('${created['id']}', 'created', note: 'Added by hand (${sourceLabel(source.value)})', to: 'new');
          toast.success('Lead added', '${name.value.trim()} is in New. A follow-up is due today.');
        } else {
          await supabase.from('leads').update(row).eq('id', l.id);
          toast.success('Lead updated');
        }
        onSaved();
        if (context.mounted) Navigator.of(context).pop();
      } catch (err) {
        toast.error('Could not save the lead', errorMessage(err));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final adminOptions = [
      for (final a in adminsSnap.data ?? const <Map<String, dynamic>>[]) SelectOption<String?>(value: '${a['id']}', label: '${a['full_name'] ?? 'Admin'}${a['id'] == uid ? ' (me)' : ''}'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Student name', required: true, value: name.value, onChanged: (v) => name.value = v, error: errors.value['name'], textCapitalization: TextCapitalization.words),
        Wrap(
          spacing: Spacing.md,
          runSpacing: Spacing.md,
          children: [
            SizedBox(
              width: 160,
              child: AppInput(label: 'Class', value: standard.value, onChanged: (v) => standard.value = v, placeholder: 'Class 9'),
            ),
            SizedBox(
              width: 160,
              child: AppInput(label: 'Board', value: board.value, onChanged: (v) => board.value = v, placeholder: 'CBSE'),
            ),
          ],
        ),
        AppInput(label: 'Subjects', value: subjects.value, onChanged: (v) => subjects.value = v, hint: 'Comma separated, e.g. Maths, Science'),
        AppInput(label: 'Parent name', value: parentName.value, onChanged: (v) => parentName.value = v, textCapitalization: TextCapitalization.words),
        AppInput(label: 'Parent mobile', value: parentPhone.value, onChanged: (v) => parentPhone.value = v, error: errors.value['parentPhone'], keyboardType: TextInputType.phone, maxLength: 14),
        AppInput(label: 'Student mobile', value: phone.value, onChanged: (v) => phone.value = v, error: errors.value['phone'], keyboardType: TextInputType.phone, maxLength: 14),
        AppInput(label: 'Email', value: email.value, onChanged: (v) => email.value = v, error: errors.value['email'], keyboardType: TextInputType.emailAddress),
        AppInput(label: 'Area', value: area.value, onChanged: (v) => area.value = v),
        AppSelect<String>(
          label: 'Source',
          value: source.value,
          onChanged: (v) => source.value = v,
          options: [for (final s in leadSources) SelectOption(value: s, label: sourceLabel(s))],
        ),
        AppInput(label: 'Referral code', value: referral.value, onChanged: (v) => referral.value = v, textCapitalization: TextCapitalization.characters),
        if (adminOptions.isNotEmpty) AppSelect<String?>(label: 'Assigned to', value: assignedTo.value, onChanged: (v) => assignedTo.value = v, options: adminOptions),
        AppInput(label: 'Notes', value: notes.value, onChanged: (v) => notes.value = v, multiline: true, maxLength: 2000),
        AppButton(title: l == null ? 'Add lead' : 'Save changes', loading: saving.value, onPressed: save, fullWidth: true),
      ],
    );
  }
}

/// Shareable enquiry link + QR (prints on flyers, goes into WhatsApp status).
class EnquiryLinkSheet extends ConsumerWidget {
  const EnquiryLinkSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = enquiryLink(Env.apiUrl);
    final toast = ref.read(toastProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        const AppText('Parents fill this form on their phone. Every enquiry lands in New here and you get a notification.', variant: TextVariant.caption, tone: TextTone.muted),
        Center(
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(color: Palette.white, borderRadius: BorderRadius.circular(Radii.lg)),
            child: RepaintBoundary(
              child: QrImageView(data: link, size: 180, backgroundColor: Palette.white),
            ),
          ),
        ),
        SelectableText(
          link,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            AppButton(
              title: 'Copy',
              size: ButtonSize.sm,
              variant: ButtonVariant.outline,
              icon: const Icon(LucideIcons.copy, size: 16),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: link));
                toast.success('Link copied');
              },
            ),
            AppButton(
              title: 'Share',
              size: ButtonSize.sm,
              icon: const Icon(LucideIcons.share2, size: 16, color: Palette.white),
              onPressed: () => shareText('Admissions open at SVR Tuition! Enquire here and we will call you back: $link', 'SVR Tuition admission enquiry'),
            ),
            AppButton(
              title: 'Open',
              size: ButtonSize.sm,
              variant: ButtonVariant.ghost,
              icon: const Icon(LucideIcons.externalLink, size: 16),
              onPressed: () => openExternal(link, context: context),
            ),
          ],
        ),
      ],
    );
  }
}

/// Log a call outcome / note, optionally with the next follow-up.
class LogActivitySheet extends HookConsumerWidget {
  final Lead lead;
  final VoidCallback onSaved;
  const LogActivitySheet({super.key, required this.lead, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final kind = useState('note');
    final note = useState('');
    final date = useState<String?>(null);
    final time = useState('17:00');
    final saving = useState(false);

    Future<void> save() async {
      if (note.value.trim().isEmpty && date.value == null) {
        toast.error('Write a note or pick the next follow-up');
        return;
      }
      final next = date.value == null ? null : istInstant(date.value, time.value);
      saving.value = true;
      try {
        if (note.value.trim().isNotEmpty) {
          await supabase.from('lead_activities').insert({'lead_id': lead.id, 'kind': kind.value, 'note': note.value.trim(), 'created_by': supabase.auth.currentUser?.id});
        }
        if (next != null) {
          await supabase.from('leads').update({'next_follow_up_at': next.toIso8601String(), if (lead.status == 'new' && kind.value == 'call') 'status': 'contacted'}).eq('id', lead.id);
          await logLeadActivity(lead.id, 'follow_up', note: 'Next follow-up ${formatIstShort(next)}');
        } else if (lead.status == 'new' && kind.value == 'call') {
          await supabase.from('leads').update({'status': 'contacted'}).eq('id', lead.id);
        }
        toast.success('Saved', next != null ? 'Reminder set for ${formatIstShort(next)}' : null);
        onSaved();
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Could not save', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Segmented<String>(
          value: kind.value,
          onChanged: (v) => kind.value = v,
          options: const [
            SegmentOption(value: 'note', label: 'Note'),
            SegmentOption(value: 'call', label: 'Call'),
            SegmentOption(value: 'whatsapp', label: 'WhatsApp'),
          ],
        ),
        AppInput(label: 'What happened?', value: note.value, onChanged: (v) => note.value = v, multiline: true, maxLength: 1000, placeholder: 'e.g. Parent will visit on Saturday'),
        const AppText('Next follow-up', variant: TextVariant.label),
        Wrap(
          spacing: Spacing.md,
          runSpacing: Spacing.md,
          children: [
            SizedBox(
              width: 170,
              child: DateField(value: date.value, onChanged: (v) => date.value = v, minimumDate: DateTime.now().subtract(const Duration(days: 1)), placeholder: 'No follow-up'),
            ),
            SizedBox(
              width: 130,
              child: DateField(value: time.value, mode: DateFieldMode.time, onChanged: (v) => time.value = v),
            ),
          ],
        ),
        AppButton(title: 'Save', loading: saving.value, onPressed: save, fullWidth: true),
      ],
    );
  }
}

/// Book a demo class: batch + date/time; the server moves the stage and notifies the batch tutors.
class DemoSheet extends HookConsumerWidget {
  final Lead lead;
  final VoidCallback onSaved;
  const DemoSheet({super.key, required this.lead, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final batches = useFuture(useMemoized(loadActiveBatches));
    final batchId = useState<String?>(lead.demoBatchId);
    final date = useState<String?>(getTodayIST());
    final time = useState('17:00');
    final note = useState('');
    final saving = useState(false);

    Future<void> save() async {
      final at = istInstant(date.value, time.value);
      if (batchId.value == null || at == null) {
        toast.error('Choose the batch, date and time');
        return;
      }
      saving.value = true;
      try {
        final res = await api<Map<String, dynamic>>(
          '/api/admissions/leads/${lead.id}/demo',
          body: {'batchId': batchId.value, 'demoAt': at.toIso8601String(), if (note.value.trim().isNotEmpty) 'note': note.value.trim()},
        );
        final n = (res['tutorsNotified'] as num?)?.toInt() ?? 0;
        toast.success('Demo booked for ${res['when'] ?? formatIstShort(at)}', n == 0 ? 'This batch has no tutor assigned to notify.' : '$n tutor${n == 1 ? '' : 's'} notified.');
        onSaved();
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Could not book the demo', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    if (batches.hasError) return ErrorState(error: batches.error);
    if (!batches.hasData) return const SkeletonList(count: 2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<String?>(
          label: 'Batch',
          required: true,
          searchable: true,
          value: batchId.value,
          onChanged: (v) => batchId.value = v,
          options: [for (final b in (batches.data ?? const [])) SelectOption(value: b.id, label: b.name)],
          placeholder: 'Choose batch',
        ),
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
        AppInput(label: 'Note for the tutor', value: note.value, onChanged: (v) => note.value = v, maxLength: 300, placeholder: 'e.g. Weak in algebra'),
        AppButton(title: 'Book demo & notify tutor', loading: saving.value, onPressed: save, fullWidth: true),
      ],
    );
  }
}

/// Mark a lead lost with the reason (kept for the funnel).
class LostSheet extends HookConsumerWidget {
  final Lead lead;
  final VoidCallback onSaved;
  const LostSheet({super.key, required this.lead, required this.onSaved});

  static const reasons = ['Fees too high', 'Timing does not suit', 'Joined another tuition', 'Too far', 'Not interested', 'No response'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final reason = useState(reasons.first);
    final other = useState('');
    final saving = useState(false);

    Future<void> save() async {
      final r = other.value.trim().isNotEmpty ? other.value.trim() : reason.value;
      saving.value = true;
      try {
        await supabase.from('leads').update({'status': 'lost', 'lost_reason': r, 'next_follow_up_at': null}).eq('id', lead.id);
        await logLeadActivity(lead.id, 'status', note: r, from: lead.status, to: 'lost');
        toast.success('Marked as lost', r);
        onSaved();
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Could not update the lead', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [for (final r in reasons) AppChip(label: r, selected: reason.value == r && other.value.trim().isEmpty, onTap: () => reason.value = r)],
        ),
        AppInput(label: 'Other reason', value: other.value, onChanged: (v) => other.value = v, maxLength: 300),
        AppButton(title: 'Mark lost', variant: ButtonVariant.destructive, loading: saving.value, onPressed: save, fullWidth: true),
      ],
    );
  }
}

/// Creates the student account through POST /api/admin/users (prefilled from the lead), optionally enrols them,
/// marks the lead joined and credits a referral (engagement module's RPC, when deployed).
class ConvertSheet extends HookConsumerWidget {
  final Lead lead;
  final VoidCallback onSaved;
  const ConvertSheet({super.key, required this.lead, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final batches = useFuture(useMemoized(loadActiveBatches));
    final name = useState(lead.name);
    final email = useState(lead.email ?? '');
    final password = useState(useMemoized(generatePassword));
    final phone = useState(lead.phone ?? '');
    final parentName = useState(lead.parentName ?? '');
    final parentPhone = useState(lead.parentPhone ?? '');
    final batchId = useState<String?>(lead.demoBatchId);
    final errors = useState<Map<String, String>>({});
    final saving = useState(false);
    final done = useState<({String id, String email, String password, String? batch, String? warning})?>(null);

    Future<void> convert() async {
      final e = <String, String>{};
      if (name.value.trim().length < 2) e['name'] = 'Enter the student name';
      if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.value.trim())) e['email'] = 'A sign-in email is required';
      if (password.value.length < 6) e['password'] = 'At least 6 characters';
      final sp = phone.value.trim().isEmpty ? '' : normalizeIndianMobile(phone.value);
      final pp = parentPhone.value.trim().isEmpty ? '' : normalizeIndianMobile(parentPhone.value);
      if (sp == null) e['phone'] = 'Enter a valid 10-digit mobile number';
      if (pp == null) e['parentPhone'] = 'Enter a valid 10-digit mobile number';
      errors.value = e;
      if (e.isNotEmpty) return;
      final question = 'Create a student account for ${name.value.trim()}${batchId.value != null ? ' and enrol in the batch' : ''}?';
      if (!context.mounted || !await confirm(context, question, title: 'Convert to student', confirmLabel: 'Create')) return;
      saving.value = true;
      try {
        final res = await api<Map<String, dynamic>>(
          '/api/admin/users',
          body: {'email': email.value.trim(), 'password': password.value, 'full_name': name.value.trim(), 'phone': sp, 'father_name': parentName.value.trim(), 'father_phone': pp, 'role': 'student'},
          timeout: const Duration(seconds: 75),
        );
        final id = (res['user'] as Map?)?['id'] as String?;
        if (id == null) throw Exception('The server did not return the new account');
        String? warning;
        String? batchName;
        if (batchId.value != null) {
          batchName = batches.data?.where((b) => b.id == batchId.value).firstOrNull?.name;
          try {
            await supabase.from('enrollments').insert({'student_id': id, 'batch_id': batchId.value, 'is_active': true});
          } catch (err) {
            warning = 'Account created, but enrolling failed: ${errorMessage(err)}';
          }
        }
        await supabase.from('leads').update({'status': 'joined', 'converted_student_id': id, 'email': email.value.trim(), 'next_follow_up_at': null}).eq('id', lead.id);
        await logLeadActivity(lead.id, 'converted', note: 'Student account created${batchName != null ? ' · enrolled in $batchName' : ''}', from: lead.status, to: 'joined');
        if (lead.referralCode != null) {
          // Referral rewards live in the engagement module; skipped quietly when it is not deployed.
          try {
            await supabase.rpc('apply_referral', params: {'code': lead.referralCode, 'new_student_id': id});
          } catch (_) {}
        }
        onSaved();
        done.value = (id: id, email: email.value.trim(), password: password.value, batch: batchName, warning: warning);
      } catch (err) {
        toast.error('Could not create the account', errorMessage(err));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final d = done.value;
    if (d != null) {
      final msg = 'Welcome to SVR Tuition! ${name.value.trim()}\'s login for the SVR Tuition app:\nEmail: ${d.email}\nPassword: ${d.password}\nPlease change the password after the first sign-in.';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.xs,
              children: [
                AppText('${name.value.trim()} has joined', variant: TextVariant.heading),
                if (d.batch != null) AppText('Enrolled in ${d.batch}', tone: TextTone.muted),
                SelectableText('Email: ${d.email}\nPassword: ${d.password}'),
              ],
            ),
          ),
          if (d.warning != null) AppText(d.warning!, tone: TextTone.destructive, variant: TextVariant.caption),
          if (normalizeIndianMobile(parentPhone.value) != null)
            AppButton(
              title: 'Send login on WhatsApp',
              icon: const Icon(LucideIcons.messageCircle, size: 16, color: Palette.white),
              onPressed: () => openWhatsApp(parentPhone.value, msg),
              fullWidth: true,
            ),
          AppButton(
            title: 'Copy login details',
            variant: ButtonVariant.outline,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: msg));
              toast.success('Copied');
            },
            fullWidth: true,
          ),
          AppButton(title: 'Done', variant: ButtonVariant.ghost, onPressed: () => Navigator.of(context).pop(), fullWidth: true),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Student name', required: true, value: name.value, onChanged: (v) => name.value = v, error: errors.value['name']),
        AppInput(label: 'Sign-in email', required: true, value: email.value, onChanged: (v) => email.value = v, error: errors.value['email'], keyboardType: TextInputType.emailAddress),
        AppInput(
          label: 'Temporary password',
          required: true,
          value: password.value,
          onChanged: (v) => password.value = v,
          error: errors.value['password'],
          hint: 'Share it with the family; they can change it later',
        ),
        AppInput(label: 'Student mobile', value: phone.value, onChanged: (v) => phone.value = v, error: errors.value['phone'], keyboardType: TextInputType.phone),
        AppInput(label: 'Parent name', value: parentName.value, onChanged: (v) => parentName.value = v),
        AppInput(label: 'Parent mobile', value: parentPhone.value, onChanged: (v) => parentPhone.value = v, error: errors.value['parentPhone'], keyboardType: TextInputType.phone),
        if (batches.hasData)
          AppSelect<String?>(
            label: 'Enrol in batch',
            searchable: true,
            value: batchId.value,
            onChanged: (v) => batchId.value = v,
            options: [
              const SelectOption<String?>(value: null, label: 'Do not enrol now'),
              for (final b in (batches.data ?? const [])) SelectOption(value: b.id, label: b.name),
            ],
          ),
        if (lead.referralCode != null) AppText('Referral code ${lead.referralCode} will be credited.', variant: TextVariant.caption, tone: TextTone.muted),
        AppButton(title: 'Create student account', loading: saving.value, onPressed: convert, fullWidth: true),
      ],
    );
  }
}
