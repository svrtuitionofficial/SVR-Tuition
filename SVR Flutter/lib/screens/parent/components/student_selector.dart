import 'package:flutter/widgets.dart';

import '../../../models/profile.dart';
import '../../../ui/select.dart';

String _nameOf(Profile s) => (s.fullName != null && s.fullName!.isNotEmpty) ? s.fullName! : s.email;

/// Web: native <select> of full_name shown only when more than one linked student.
class StudentSelector extends StatelessWidget {
  final List<Profile> students;
  final String? value;
  final ValueChanged<String> onChange;
  /// When set, prepends an "all children" option with this label (value `'all'`).
  final String? allLabel;
  const StudentSelector({super.key, required this.students, required this.value, required this.onChange, this.allLabel});

  @override
  Widget build(BuildContext context) {
    if (students.length <= 1) return const SizedBox.shrink();
    final options = [
      if (allLabel != null) SelectOption<String>(value: 'all', label: allLabel!),
      for (final s in students) SelectOption<String>(value: s.id, label: _nameOf(s)),
    ];
    if (options.length <= 3) {
      return Segmented<String>(
        value: value ?? options[0].value,
        options: [for (final o in options) SegmentOption<String>(value: o.value, label: o.label)],
        onChanged: onChange,
      );
    }
    return AppSelect<String>(label: 'Select student', value: value, options: options, onChanged: onChange, searchable: options.length > 8);
  }
}
