import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../models/profile.dart';
import '../../shell/role_shell.dart';
import 'components/user_manager.dart';

/// Parent accounts, on the same `UserManager` as students and tutors. Without this screen a `role: 'parent'`
/// account could not be created in-app at all, so Link Audit could say "No parent profiles found" with no
/// way forward even though `/api/admin/users` supports the role.
class AdminParentsScreen extends ConsumerWidget {
  /// Search the list opens with (`/admin/parents?q=`).
  final String? initialQuery;
  const AdminParentsScreen({super.key, this.initialQuery});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: stackAppBar(context, ref, 'Parents'),
        body: UserManager(role: UserRole.parent, initialQuery: initialQuery),
      );
}
