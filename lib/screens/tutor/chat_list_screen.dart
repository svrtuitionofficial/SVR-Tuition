import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/auth_provider.dart';
import '../../components/students/student_quick_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/device_tier.dart';
import '../../lib/haptics.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

class _StudentLite {
  final String id;
  final String? fullName;
  final String email;
  final String role;
  const _StudentLite({required this.id, this.fullName, required this.email, required this.role});

  factory _StudentLite.fromJson(Map<String, dynamic> j) =>
      _StudentLite(id: (j['id'] as String?) ?? '', fullName: j['full_name'] as String?, email: (j['email'] as String?) ?? '', role: (j['role'] as String?) ?? '');

  Map<String, dynamic> toJson() => {'id': id, 'full_name': fullName, 'email': email, 'role': role};
}

class TutorChatListScreen extends HookConsumerWidget {
  const TutorChatListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final profile = ref.watch(profileProvider);
    final uid = profile!.id;
    final searchQuery = useState('');

    final data = useAsyncData<List<_StudentLite>>(
      () async {
        final List<Map<String, dynamic>> batchTutors;
        try {
          batchTutors = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid);
        } on PostgrestException {
          return [];
        }
        if (batchTutors.isEmpty) return [];
        final List<Map<String, dynamic>> enrollments;
        try {
          enrollments = await supabase.from('enrollments').select('student_id').inFilter('batch_id', batchTutors.map((bt) => bt['batch_id'] as String).toList()).eq('is_active', true);
        } on PostgrestException {
          return [];
        }
        if (enrollments.isEmpty) return [];
        final profiles = await supabase
            .from('profiles')
            .select('id, full_name, email, role')
            .inFilter('id', enrollments.map((e) => e['student_id'] as String).toSet().toList())
            .eq('is_active', true)
            .order('full_name', ascending: true);
        return profiles.map(_StudentLite.fromJson).toList();
      },
      cacheKey: 'tutor-chat-students:$uid',
      keys: [uid],
      encode: (list) => [for (final s in list) s.toJson()],
      decode: (j) => [for (final s in (j as List)) _StudentLite.fromJson(Map<String, dynamic>.from(s as Map))],
    );

    final filtered = useMemoized(() {
      final q = searchQuery.value.toLowerCase().trim();
      final list = data.data ?? const <_StudentLite>[];
      if (q.isEmpty) return list;
      return list.where((s) => (s.fullName?.toLowerCase().contains(q) ?? false) || s.email.toLowerCase().contains(q)).toList();
    }, [data.data, searchQuery.value]);

    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;

    void openChat(_StudentLite s) => context.push(Uri(path: '/tutor/chat/${s.id}', queryParameters: {if (s.fullName != null) 'name': s.fullName!, 'email': s.email}).toString());

    final header = Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              Flexible(
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : const Color.fromRGBO(217, 119, 6, 0.1), borderRadius: BorderRadius.circular(Radii.md)),
                      child: Center(child: Icon(LucideIcons.messageSquare, size: 18, color: amber)),
                    ),
                    const Flexible(child: AppText('Student Messages & Doubts', variant: TextVariant.title)),
                  ],
                ),
              ),
              // (No "Realtime Active" badge: this list has no realtime subscription behind it.)
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  Icon(LucideIcons.users, size: 16, color: amber),
                  const AppText('Enrolled Students', variant: TextVariant.label),
                ],
              ),
              AppBadge(label: '${filtered.length}'),
            ],
          ),
          AppInput(
            minHeight: 40,
            placeholder: 'Search by student name or email...',
            value: searchQuery.value,
            onChanged: (v) => searchQuery.value = v,
            left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
            right: searchQuery.value.isNotEmpty
                ? AppIconButton(
                    label: 'Clear search',
                    size: 32,
                    onPressed: () => searchQuery.value = '',
                    icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground),
                  )
                : null,
          ),
        ],
      ),
    );

    Widget empty() {
      if (data.loading && data.data == null) return const SkeletonList(count: 5);
      if (data.error != null && data.data == null) return ErrorState(error: data.error, onRetry: data.refetch);
      return EmptyState(
        title: 'No students found',
        description: searchQuery.value.isNotEmpty ? 'Try a different search keyword' : 'No active students enrolled in your assigned batches.',
        icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
      );
    }

    return AppScreen(
      scroll: false,
      padded: false,
      child: RefreshIndicator(
        onRefresh: data.refresh,
        color: c.primary,
        backgroundColor: c.card,
        child: ListView.separated(
          padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
          addAutomaticKeepAlives: false,
          itemCount: 1 + (filtered.isEmpty ? 1 : filtered.length),
          separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 0 : Spacing.sm),
          itemBuilder: (context, i) {
            if (i == 0) return header;
            if (filtered.isEmpty) return empty();
            final item = filtered[i - 1];
            return ListRow(
              key: ValueKey(item.id),
              title: item.fullName ?? 'Student',
              subtitle: item.email,
              left: Avatar(name: item.fullName ?? 'Student', email: item.email, size: 40),
              right: AppIconButton(
                label: 'Overview of ${item.fullName ?? 'student'}',
                size: 36,
                onPressed: () => showStudentQuickSheet(
                  context,
                  student: QuickStudent(id: item.id, fullName: item.fullName, email: item.email),
                  onChat: (s) => openChat(item),
                  onRecordFee: (s) => context.push(Uri(path: '/tutor/fees', queryParameters: {'studentId': s.id}).toString()),
                ),
                icon: Icon(LucideIcons.info, size: 18, color: c.mutedForeground),
              ),
              onTap: () {
                haptics.lightClick();
                openChat(item);
              },
            );
          },
        ),
      ),
    );
  }
}
