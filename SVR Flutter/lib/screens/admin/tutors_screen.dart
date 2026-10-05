import 'package:flutter/material.dart';

import '../../models/profile.dart';
import 'components/user_manager.dart';

class AdminTutorsScreen extends StatelessWidget {
  const AdminTutorsScreen({super.key});

  @override
  Widget build(BuildContext context) => const UserManager(role: UserRole.tutor);
}
