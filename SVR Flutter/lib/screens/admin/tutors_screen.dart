import 'package:flutter/material.dart';

import '../../models/profile.dart';
import 'components/user_manager.dart';

class AdminTutorsScreen extends StatelessWidget {
  /// Search the list opens with (`/admin/tutors?q=`).
  final String? initialQuery;
  const AdminTutorsScreen({super.key, this.initialQuery});

  @override
  Widget build(BuildContext context) => UserManager(role: UserRole.tutor, initialQuery: initialQuery);
}
