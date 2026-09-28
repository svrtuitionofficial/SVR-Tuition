import 'package:flutter/material.dart';

import '../../models/profile.dart';
import 'components/user_manager.dart';

class AdminStudentsScreen extends StatelessWidget {
  /// Search the list opens with (`/admin/students?q=`).
  final String? initialQuery;
  const AdminStudentsScreen({super.key, this.initialQuery});

  @override
  Widget build(BuildContext context) => UserManager(role: UserRole.student, initialQuery: initialQuery);
}
