import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/supabase.dart';
import '../../../lib/date_utils.dart';
import '../../../models/profile.dart';
import '../../../shell/role_shell.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../batches_screen.dart' show scheduleLabel;
import 'profile_parts.dart';
import 'student_profile_screen.dart';

typedef _Row = Map<String, dynamic>;

_Row? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : (v is List && v.isNotEmpty && v.first is Map ? Map<String, dynamic>.from(v.first as Map) : null);

/// Lighter profile for a tutor (batches they teach) or a parent (their linked children), with contact and
/// account actions. Students have the full [StudentProfileScreen].
class PersonProfileScreen extends HookConsumerWidget {
  final Profile user;
  final ValueChanged<Profile>? onChanged;
  const PersonProfileScreen({super.key, required this.user, this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = useState(user);
    final toggling = useState(false);
    final u = current.value;
    final tutor = u.role == UserRole.tutor;

    void changed(Profile p) {
      if (!context.mounted) return;
      current.value = p;
      onChanged?.call(p);
    }

    Future<List<_Row>> loadTaught() => supabase.from('batch_tutors').select('id, is_primary, batches(id, name, subject, is_active, schedule)').eq('tutor_id', u.id).limit(50);
    Future<List<_Row>> loadChildren() => supabase
        .from('parent_student')
        .select('id, relationship, is_primary, student:student_id(id, full_name, email, phone, is_active, role, created_at, father_name, father_phone, mother_name, mother_phone, date_of_birth, address)')
        .eq('parent_id', u.id)
        .limit(20);

    final sections = <Widget>[
      ProfileHeader(user: u, roleLabel: tutor ? 'Tutor' : 'Parent', extraBadges: [if (u.createdAt != null) AppBadge(label: 'Joined ${formatDisplayDateIST(u.createdAt, 'MMM y')}')]),
      Wrap(
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [
          ...contactActions(ref, u, whatsAppText: 'Hello ${(u.fullName ?? '').split(' ').first}, this is SVR Tuition.'),
          ...accountActions(context, ref, u, onChanged: changed, toggling: toggling),
        ],
      ),
      if (tutor)
        ProfileSection(
          title: 'Batches taught',
          icon: LucideIcons.layers,
          child: SectionLoader<List<_Row>>(
            fetch: loadTaught,
            builder: (rows, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (rows.isEmpty) const AppText('Not assigned to any batch. Assign mentors from Batches → Edit.', variant: TextVariant.caption, tone: TextTone.muted),
                for (final r in rows)
                  () {
                    final b = _map(r['batches']);
                    final when = scheduleLabel(b?['schedule']);
                    return SectionLine(
                      key: ValueKey(r['id']),
                      title: '${b?['name'] ?? 'Batch'}${b?['is_active'] == false ? ' (inactive)' : ''}',
                      subtitle: [b?['subject'] as String? ?? '', if (when.isNotEmpty) when].where((s) => s.isNotEmpty).join(' · '),
                      leading: r['is_primary'] == true ? const AppBadge(label: 'Primary', tone: BadgeTone.indigo) : null,
                      onTap: b?['id'] == null ? null : () => context.push('/admin/batches/${b!['id']}/enrollments'),
                    );
                  }(),
              ],
            ),
          ),
        )
      else
        ProfileSection(
          title: 'Children',
          icon: LucideIcons.users,
          child: SectionLoader<List<_Row>>(
            fetch: loadChildren,
            builder: (rows, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (rows.isEmpty) const AppText('No children linked. Open a student profile → Family → Link a parent account.', variant: TextVariant.caption, tone: TextTone.muted),
                for (final r in rows)
                  () {
                    final s = _map(r['student']);
                    return SectionLine(
                      key: ValueKey(r['id']),
                      leading: Avatar(name: s?['full_name'] as String?, email: s?['email'] as String?, size: 36),
                      title: '${(s?['full_name'] as String?)?.isNotEmpty == true ? s!['full_name'] : s?['email'] ?? 'Student'}${s?['is_active'] == false ? ' (inactive)' : ''}',
                      subtitle: '${r['relationship'] ?? 'parent'}${r['is_primary'] == true ? ' · primary guardian' : ''}',
                      onTap: s == null ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StudentProfileScreen(user: Profile.fromJson({...s, 'role': 'student'})))),
                    );
                  }(),
              ],
            ),
          ),
        ),
    ];

    return Scaffold(
      appBar: stackAppBar(context, ref, tutor ? 'Tutor profile' : 'Parent profile'),
      body: AppScreen(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: sections)),
    );
  }
}
