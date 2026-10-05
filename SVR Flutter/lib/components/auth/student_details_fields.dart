import 'package:flutter/material.dart';

import '../../auth/roles.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Signup / complete-profile detail fields (everything except full name, email, password). Copy mirrors the web forms.
class StudentDetailsFields extends StatelessWidget {
  final StudentDetails value;
  final ValueChanged<StudentDetails> onChange;
  final bool disabled;
  final String addressLabel;
  const StudentDetailsFields({super.key, required this.value, required this.onChange, this.disabled = false, this.addressLabel = 'Address'});

  @override
  Widget build(BuildContext context) {
    Widget phone(String label, String v, ValueChanged<String> set) => AppInput(
          label: label,
          value: v,
          onChanged: set,
          placeholder: '9876543210',
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          textInputAction: TextInputAction.next,
          enabled: !disabled,
          required: true,
        );
    Widget name(String label, String v, String placeholder, ValueChanged<String> set) => AppInput(
          label: label,
          value: v,
          onChanged: set,
          placeholder: placeholder,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          enabled: !disabled,
          required: true,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        phone('Mobile Number', value.phone, (v) => onChange(value.copyWith(phone: v))),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.md,
          children: [
            Expanded(child: name('Father Name', value.fatherName, "Father's full name", (v) => onChange(value.copyWith(fatherName: v)))),
            Expanded(child: phone('Father Mobile Number', value.fatherPhone, (v) => onChange(value.copyWith(fatherPhone: v)))),
          ],
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.md,
          children: [
            Expanded(child: name('Mother Name', value.motherName, "Mother's full name", (v) => onChange(value.copyWith(motherName: v)))),
            Expanded(child: phone('Mother Mobile Number', value.motherPhone, (v) => onChange(value.copyWith(motherPhone: v)))),
          ],
        ),
        AppInput(
          label: addressLabel,
          value: value.address,
          onChanged: (v) => onChange(value.copyWith(address: v)),
          placeholder: 'Enter full residential address',
          multiline: true,
          minLines: 3,
          autofillHints: const [AutofillHints.fullStreetAddress],
          enabled: !disabled,
          required: true,
        ),
        DateField(
          label: 'Date of Birth',
          value: value.dateOfBirth,
          onChanged: (v) => onChange(value.copyWith(dateOfBirth: v)),
          maximumDate: DateTime.now(),
          disabled: disabled,
          required: true,
        ),
      ],
    );
  }
}
