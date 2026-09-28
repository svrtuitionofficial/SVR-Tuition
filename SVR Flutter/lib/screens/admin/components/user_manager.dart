import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption, PostgrestFilterBuilder;

import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../hooks/use_debounced.dart';
import '../../../hooks/use_paged_query.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart';
import '../../../lib/haptics.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'admin_data.dart';
import 'admin_list.dart';

final _phoneRe = RegExp(r'^\+?[0-9]{10,15}$');
final _dobRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

typedef _Form = Map<String, String>;
const _Form _empty = {'full_name': '', 'email': '', 'password': '', 'phone': '', 'father_name': '', 'father_phone': '', 'mother_name': '', 'mother_phone': '', 'address': '', 'date_of_birth': ''};

typedef _Copy = ({
  String title,
  String subtitle,
  String add,
  String loading,
  String all,
  String empty,
  String addTitle,
  String editTitle,
  String addDesc,
  String editDesc,
  String noun,
  String fetchFail,
});

const _copy = <UserRole, _Copy>{
  UserRole.student: (
    title: 'Students',
    subtitle: 'Manage student accounts and enrollments',
    add: 'Add Student',
    loading: 'Loading students...',
    all: 'All Students',
    empty: 'No students found',
    addTitle: 'Add New Student',
    editTitle: 'Edit Student',
    addDesc: 'Create a new student account',
    editDesc: 'Update student information',
    noun: 'Student',
    fetchFail: 'Failed to fetch students',
  ),
  UserRole.tutor: (
    title: 'Tutors',
    subtitle: 'Manage tutor accounts and assignments',
    add: 'Add Tutor',
    loading: 'Loading tutors...',
    all: 'All Tutors',
    empty: 'No tutors found',
    addTitle: 'Add New Tutor',
    editTitle: 'Edit Tutor',
    addDesc: 'Create a new tutor account',
    editDesc: 'Update tutor information',
    noun: 'Tutor',
    fetchFail: 'Failed to fetch tutors',
  ),
  UserRole.parent: (
    title: 'Parents',
    subtitle: 'Manage parent accounts and guardian links',
    add: 'Add Parent',
    loading: 'Loading parents...',
    all: 'All Parents',
    empty: 'No parents found',
    addTitle: 'Add New Parent',
    editTitle: 'Edit Parent',
    addDesc: 'Create a new parent account',
    editDesc: 'Update parent information',
    noun: 'Parent',
    fetchFail: 'Failed to fetch parents',
  ),
};

({Map<String, String> errors, List<String> summary}) _validate(_Form form, bool editing, UserRole role) {
  final errors = <String, String>{};
  final summary = <String>[];
  String f(String k) => form[k] ?? '';
  if (f('full_name').trim().isEmpty) {
    errors['full_name'] = 'Full name is required';
    summary.add('Full name is required');
  }
  if (!editing) {
    if (f('email').trim().isEmpty) {
      errors['email'] = 'Email is required';
      summary.add('Email is required');
    }
    if (f('password').isEmpty) {
      errors['password'] = 'Password is required';
      summary.add('Password is required');
    } else if (f('password').length < 6) {
      errors['password'] = 'Password must be at least 6 characters';
      summary.add('Password must be at least 6 characters');
    }
  }
  if (f('phone').trim().isNotEmpty && !_phoneRe.hasMatch(f('phone').trim())) {
    errors['phone'] = 'Enter a valid ${role.name} mobile number (10-15 digits)';
    summary.add('${_copy[role]!.noun} mobile number is invalid');
  }
  if (role == UserRole.student) {
    if (f('father_phone').trim().isNotEmpty && !_phoneRe.hasMatch(f('father_phone').trim())) {
      errors['father_phone'] = "Enter a valid father's mobile number (10-15 digits)";
      summary.add("Father's mobile number is invalid");
    }
    if (f('mother_phone').trim().isNotEmpty && !_phoneRe.hasMatch(f('mother_phone').trim())) {
      errors['mother_phone'] = "Enter a valid mother's mobile number (10-15 digits)";
      summary.add("Mother's mobile number is invalid");
    }
    final dob = f('date_of_birth').trim();
    if (dob.isNotEmpty) {
      if (!_dobRe.hasMatch(dob)) {
        errors['date_of_birth'] = 'Enter a valid date of birth';
        summary.add('Date of birth is invalid');
      } else if (dob.compareTo(getTodayIST()) > 0) {
        errors['date_of_birth'] = 'Date of birth cannot be in the future';
        summary.add('Date of birth is invalid');
      }
    }
    if (f('address').trim().isNotEmpty && f('address').trim().length < 10) {
      errors['address'] = 'Address must be at least 10 characters';
      summary.add('Address must be at least 10 characters');
    }
  }
  return (errors: errors, summary: summary);
}

/// Profile columns the list, the edit form and the row need (the API route returned `*`).
const _userColumns = 'id, email, full_name, role, is_active, phone, father_name, father_phone, mother_name, mother_phone, address, date_of_birth, avatar_url, created_at';

/// Shared implementation of /admin/students, /admin/tutors and /admin/parents.
///
/// Server-side paging + search straight from `profiles` (admins read every profile under RLS): the first page
/// paints from cache, later pages load as the list scrolls, and a search matches every row in the table, not
/// only the loaded pages. Writes still go through `/api/admin/users` (auth + service role).
class UserManager extends HookConsumerWidget {
  final UserRole role;

  /// Search the list opens with (global search → "See all"). Falls back to the route's `?q=`.
  final String? initialQuery;
  const UserManager({super.key, required this.role, this.initialQuery});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final copy = _copy[role]!;

    // The field owns keystrokes; the query runs only after the typing pause.
    final seed = initialQuery ?? routeQueryParam(context, 'q');
    final searchCtl = useTextEditingController(text: seed ?? '');
    // A new "See all" (even for the same words: `t` changes) replaces whatever was typed before.
    final seedStamp = routeQueryParam(context, 't');
    useEffect(() {
      if (seed != null && searchCtl.text != seed) searchCtl.text = seed;
      return null;
    }, [seed, seedStamp]);
    final query = ilikeTerm(useDebouncedText(searchCtl));
    final togglingId = useState<String?>(null);

    PostgrestFilterBuilder<T> filtered<T>(PostgrestFilterBuilder<T> q) {
      final f = q.eq('role', role.name);
      return query.isEmpty ? f : f.or(profileSearchOr(role.name, query));
    }

    final paged = usePagedQuery<Profile>(
      (page) async {
        final rows = await filtered(supabase.from('profiles').select(_userColumns)).order('created_at', ascending: false).order('id').range(page.from, page.to);
        return rows.map(Profile.fromJson).toList();
      },
      // Only the unfiltered list is worth an offline copy; one cache entry per typed search would pile up.
      cacheKey: query.isEmpty ? 'admin-${role.name}s-paged' : null,
      keys: [role, query],
      idOf: (p) => p.id,
      decodeItem: (j) => Profile.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (p) => p.toJson(),
    );
    final total = useAsyncData<int>(
      () => filtered(supabase.from('profiles').count(CountOption.exact)),
      cacheKey: query.isEmpty ? 'admin-${role.name}s-count' : null,
      keys: [role, query],
    );

    Future<void> reload() => Future.wait([paged.refetch(), total.refetch()]);

    Future<void> openForm(Profile? editing) async {
      await showAppSheet<void>(
        context,
        title: editing != null ? copy.editTitle : copy.addTitle,
        subtitle: editing != null ? copy.editDesc : copy.addDesc,
        scroll: false,
        builder: (_) => _UserFormSheet(role: role, editing: editing, onSaved: reload),
      );
    }

    Future<void> toggleActive(Profile u) async {
      // Deactivating force-signs the user out on their next foreground; not a toggle to hit by accident next to Edit.
      if (u.isActive &&
          !(await confirm(
            context,
            'Deactivate ${u.displayName}? They will be signed out and cannot log in until reactivated.',
            title: 'Deactivate account',
            confirmLabel: 'Deactivate',
            destructive: true,
          ))) {
        return;
      }
      togglingId.value = u.id;
      try {
        await api<Object?>('/api/admin/users', method: 'PATCH', body: {'id': u.id, 'is_active': !u.isActive});
        haptics.successPattern();
        toast.success('${copy.noun} ${!u.isActive ? 'activated' : 'deactivated'}');
        // Patch the one row instead of reloading every loaded page.
        paged.update((items) => [for (final x in items) x.id == u.id ? Profile.fromJson({...x.toJson(), 'is_active': !u.isActive}) : x]);
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to update status'));
      } finally {
        if (context.mounted) togglingId.value = null;
      }
    }

    Future<void> openReset(Profile u) => showAppSheet<void>(
      context,
      title: 'Reset Password',
      subtitle: 'Set a new password for ${u.displayName}',
      scroll: false,
      builder: (_) => _ResetPasswordSheet(user: u),
    );

    Future<void> openDelete(Profile u) => showDialog<void>(
      context: context,
      barrierColor: c.overlay,
      builder: (_) => _DeleteDialog(
        user: u,
        onDeleted: () async {
          paged.update((items) => items.where((x) => x.id != u.id).toList());
          await total.refetch();
        },
      ),
    );

    final items = paged.items;
    final count = total.data ?? items.length;
    final header = <Widget>[
      Row(
        spacing: Spacing.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(copy.title, variant: TextVariant.title),
                AppText(copy.subtitle, variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
          ),
          AppButton(
            title: copy.add,
            size: ButtonSize.sm,
            onPressed: () => openForm(null),
            icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
          ),
        ],
      ),
      AppInput(
        placeholder: 'Search by name, email or phone...',
        controller: searchCtl,
        left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
      ),
      if (items.isNotEmpty) AppText('${copy.all} ($count)', variant: TextVariant.heading),
    ];

    final Widget? placeholder = paged.loading && items.isEmpty
        ? const SkeletonList(count: 6, lines: 3)
        : paged.error != null && items.isEmpty
        ? ErrorState(error: paged.error, onRetry: paged.refetch)
        : items.isEmpty
        ? EmptyState(
            title: copy.empty,
            description: query.isEmpty ? null : 'Nothing matches "$query".',
            icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
          )
        : null;

    return AdminListView(
      header: header,
      placeholder: placeholder,
      onRefresh: () => Future.wait([paged.refresh(), total.refetch()]),
      itemCount: items.length,
      footer: PagedFooter(data: paged),
      itemBuilder: (context, i) {
        final u = items[i];
        return AppCard(
          key: ValueKey(u.id),
          child: UserRow(
            user: u,
            role: role,
            isLast: true,
            toggling: togglingId.value == u.id,
            onOpen: role == UserRole.student ? () => context.push('/admin/students/${u.id}') : null,
            onEdit: () => openForm(u),
            onReset: () => openReset(u),
            onToggle: () => toggleActive(u),
            onDelete: role == UserRole.student ? () => openDelete(u) : null,
          ),
        );
      },
    );
  }
}

/// One student / tutor in the list. Its own widget (and repaint layer) so a toggle on one row does not
/// re-lay out every other row.
class UserRow extends ConsumerWidget {
  final Profile user;
  final UserRole role;
  final bool isLast;
  final bool toggling;
  final VoidCallback onEdit;
  final VoidCallback onReset;
  final VoidCallback onToggle;
  final VoidCallback? onDelete;
  /// Opens the full profile (Student 360). Null = the name block is not tappable.
  final VoidCallback? onOpen;
  const UserRow({super.key, required this.user, required this.role, required this.isLast, required this.toggling, required this.onEdit, required this.onReset, required this.onToggle, this.onDelete, this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final u = user;
    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: Spacing.md),
        decoration: isLast
            ? null
            : BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)),
                ),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: Semantics(
                    button: onOpen != null,
                    label: onOpen != null ? 'Open ${u.displayName}' : null,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onOpen,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Spacing.sm,
                        children: [
                          Avatar(name: u.fullName, email: u.email, url: u.avatarUrl, size: 40),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppText((u.fullName?.isNotEmpty ?? false) ? u.fullName! : '-', variant: TextVariant.subheading, maxLines: 1),
                                AppText(u.email, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                                AppText('Phone: ${(u.phone?.isNotEmpty ?? false) ? u.phone : '-'}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                AppBadge(label: u.isActive ? 'Active' : 'Inactive', tone: u.isActive ? BadgeTone.success : BadgeTone.destructive),
              ],
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                if (onOpen != null)
                  AppIconButton(
                    label: 'Open student profile',
                    size: 44,
                    onPressed: onOpen,
                    icon: Icon(LucideIcons.idCard, size: 18, color: c.primary),
                  ),
                AppIconButton(
                  label: 'Edit ${role.name}',
                  size: 44,
                  onPressed: onEdit,
                  icon: Icon(LucideIcons.pencil, size: 18, color: c.foreground),
                ),
                AppIconButton(
                  label: 'Reset password',
                  size: 44,
                  onPressed: onReset,
                  icon: Icon(LucideIcons.key, size: 18, color: Palette.amber[500]),
                ),
                AppIconButton(
                  label: u.isActive ? 'Deactivate ${role.name}' : 'Activate ${role.name}',
                  size: 44,
                  onPressed: toggling ? null : onToggle,
                  icon: u.isActive ? Icon(LucideIcons.userX, size: 18, color: Palette.red[500]) : Icon(LucideIcons.userCheck, size: 18, color: Palette.green[500]),
                ),
                if (onDelete != null)
                  AppIconButton(
                    label: 'Delete student',
                    size: 44,
                    onPressed: onDelete,
                    icon: Icon(LucideIcons.trash2, size: 18, color: Palette.red[600]),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Dialog A: Add / Edit. Owns its form state so the sheet re-renders independently of the list.
class _UserFormSheet extends HookConsumerWidget {
  final UserRole role;
  final Profile? editing;
  final Future<void> Function() onSaved;
  const _UserFormSheet({required this.role, required this.editing, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final copy = _copy[role]!;
    final u = editing;
    final form = useState<_Form>(
      u == null
          ? _empty
          : {
              'full_name': u.fullName ?? '',
              'email': u.email,
              'password': '',
              'phone': u.phone ?? '',
              'father_name': u.fatherName ?? '',
              'father_phone': u.fatherPhone ?? '',
              'mother_name': u.motherName ?? '',
              'mother_phone': u.motherPhone ?? '',
              'address': u.address ?? '',
              'date_of_birth': u.dateOfBirth ?? '',
            },
    );
    final errors = useState<Map<String, String>>(const {});
    final summary = useState<List<String>>(const []);
    final saving = useState(false);

    void Function(String) set(String k) => (v) {
      form.value = {...form.value, k: v};
      errors.value = {...errors.value}..remove(k);
    };
    String f(String k) => form.value[k] ?? '';

    Future<void> submit() async {
      final v = _validate(form.value, editing != null, role);
      errors.value = v.errors;
      summary.value = v.summary;
      if (v.summary.isNotEmpty) return;
      saving.value = true;
      try {
        String t(String k) => f(k).trim();
        if (editing != null) {
          final body = role == UserRole.student
              ? {
                  'id': editing!.id,
                  'full_name': t('full_name'),
                  'phone': t('phone'),
                  'father_name': t('father_name'),
                  'father_phone': t('father_phone'),
                  'mother_name': t('mother_name'),
                  'mother_phone': t('mother_phone'),
                  'address': t('address'),
                  'date_of_birth': t('date_of_birth'),
                }
              : {'id': editing!.id, 'full_name': t('full_name'), 'phone': t('phone')};
          await api<Object?>('/api/admin/users', method: 'PATCH', body: body);
          toast.success('${copy.noun} updated successfully');
        } else {
          final body = role == UserRole.student
              ? {
                  'email': t('email'),
                  'password': f('password'),
                  'full_name': t('full_name'),
                  'phone': t('phone'),
                  'father_name': t('father_name'),
                  'father_phone': t('father_phone'),
                  'mother_name': t('mother_name'),
                  'mother_phone': t('mother_phone'),
                  'address': t('address'),
                  'date_of_birth': t('date_of_birth'),
                  'role': role.name,
                }
              : {'email': t('email'), 'password': f('password'), 'full_name': t('full_name'), 'phone': t('phone'), 'role': role.name};
          await api<Object?>('/api/admin/users', method: 'POST', body: body);
          toast.success('${copy.noun} created successfully');
        }
        if (context.mounted) Navigator.of(context).pop();
        await onSaved();
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to save ${role.name}'));
      } finally {
        saving.value = false;
      }
    }

    return PopScope(
      canPop: !saving.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  if (summary.value.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(Spacing.md),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(244, 63, 94, 0.12) : Palette.red[50],
                        border: Border.all(color: isDark ? const Color.fromRGBO(244, 63, 94, 0.4) : Palette.red[100]!),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          const AppText('Please fix the following errors:', variant: TextVariant.label, tone: TextTone.destructive),
                          for (final s in summary.value) AppText('• $s', variant: TextVariant.small, tone: TextTone.destructive),
                        ],
                      ),
                    ),
                  AppInput(label: 'Full Name', required: true, value: f('full_name'), onChanged: set('full_name'), error: errors.value['full_name'], textCapitalization: TextCapitalization.words),
                  AppInput(
                    label: 'Email',
                    required: editing == null,
                    value: f('email'),
                    onChanged: set('email'),
                    error: errors.value['email'],
                    enabled: editing == null,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  if (editing == null)
                    AppInput(label: 'Password', required: true, value: f('password'), onChanged: set('password'), error: errors.value['password'], hint: 'Minimum 6 characters', obscure: true),
                  AppInput(label: 'Phone', value: f('phone'), onChanged: set('phone'), error: errors.value['phone'], hint: 'Optional contact number', keyboardType: TextInputType.phone),
                  if (role == UserRole.student) ...[
                    AppInput(label: "Father's Name", value: f('father_name'), onChanged: set('father_name'), textCapitalization: TextCapitalization.words),
                    AppInput(label: "Father's Phone", value: f('father_phone'), onChanged: set('father_phone'), error: errors.value['father_phone'], keyboardType: TextInputType.phone),
                    AppInput(label: "Mother's Name", value: f('mother_name'), onChanged: set('mother_name'), textCapitalization: TextCapitalization.words),
                    AppInput(label: "Mother's Phone", value: f('mother_phone'), onChanged: set('mother_phone'), error: errors.value['mother_phone'], keyboardType: TextInputType.phone),
                    DateField(label: 'Date of Birth', value: f('date_of_birth'), onChanged: set('date_of_birth'), error: errors.value['date_of_birth'], maximumDate: DateTime.now()),
                    AppInput(label: 'Address', value: f('address'), onChanged: set('address'), error: errors.value['address'], multiline: true),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value),
                ),
                Expanded(
                  child: AppButton(
                    title: saving.value
                        ? 'Saving...'
                        : editing != null
                        ? 'Update'
                        : 'Create',
                    onPressed: submit,
                    loading: saving.value,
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

/// Dialog B: Reset password.
class _ResetPasswordSheet extends HookConsumerWidget {
  final Profile user;
  const _ResetPasswordSheet({required this.user});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final newPassword = useState('');
    final resetting = useState(false);

    Future<void> resetPassword() async {
      if (newPassword.value.length < 6) {
        toast.error('Password must be at least 6 characters');
        return;
      }
      resetting.value = true;
      try {
        await api<Object?>('/api/admin/users/reset-password', method: 'POST', body: {'userId': user.id, 'newPassword': newPassword.value});
        toast.success('Password reset successfully');
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to reset password'));
      } finally {
        resetting.value = false;
      }
    }

    return PopScope(
      canPop: !resetting.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppInput(
            label: 'New Password',
            required: true,
            value: newPassword.value,
            onChanged: (v) => newPassword.value = v,
            hint: 'Minimum 6 characters',
            placeholder: 'Min. 6 characters',
            obscure: true,
            autofocus: true,
            onSubmitted: resetPassword,
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: resetting.value),
                ),
                Expanded(
                  child: AppButton(title: resetting.value ? 'Resetting...' : 'Update Password', onPressed: resetPassword, loading: resetting.value, color: Palette.amber[600]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Dialog C: Delete (students only).
class _DeleteDialog extends HookConsumerWidget {
  final Profile user;
  final Future<void> Function() onDeleted;
  const _DeleteDialog({required this.user, required this.onDeleted});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final deleting = useState(false);

    Future<void> remove() async {
      deleting.value = true;
      try {
        await api<Object?>('/api/admin/users?id=${Uri.encodeComponent(user.id)}', method: 'DELETE');
        toast.success('Student deleted successfully');
        if (context.mounted) Navigator.of(context).pop();
        await onDeleted();
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to delete student'));
      } finally {
        deleting.value = false;
      }
    }

    return PopScope(
      canPop: !deleting.value,
      child: ConfirmDialog(
        title: 'Confirm Deletion',
        message: 'Are you sure you want to permanently delete ${user.displayName}? This action cannot be undone.',
        confirmLabel: deleting.value ? 'Deleting...' : 'Delete Permanently',
        destructive: true,
        loading: deleting.value,
        onConfirm: remove,
        onCancel: () => Navigator.of(context).pop(),
        child: const Padding(
          padding: EdgeInsets.only(top: Spacing.md),
          child: AppText('All data associated with this student, including their authentication account, will be permanently removed.', variant: TextVariant.small, tone: TextTone.muted),
        ),
      ),
    );
  }
}
