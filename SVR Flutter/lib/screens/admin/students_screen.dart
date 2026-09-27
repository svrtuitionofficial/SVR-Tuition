import 'package:flutter/material.dart';

import '../../models/profile.dart';
import 'components/user_manager.dart';

class AdminStudentsScreen extends StatelessWidget {
  const AdminStudentsScreen({super.key});

  @override
  Widget build(BuildContext context) => const UserManager(role: UserRole.student);
}
