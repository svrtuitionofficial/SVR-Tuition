import '../auth/roles.dart' show dateRe, phoneRe;
import '../models/profile.dart';

/// Student details the centre needs. An admin may add a student with some of these blank; the student fills
/// the rest from the profile page and is reminded now and then until nothing is missing.
enum ProfileField {
  fullName('full_name', 'Full Name'),
  phone('phone', 'Mobile Number'),
  fatherName('father_name', 'Father Name'),
  fatherPhone('father_phone', 'Father Mobile Number'),
  motherName('mother_name', 'Mother Name'),
  motherPhone('mother_phone', 'Mother Mobile Number'),
  address('address', 'Residential Address'),
  dateOfBirth('date_of_birth', 'Date of Birth');

  final String column;
  final String label;
  const ProfileField(this.column, this.label);

  bool get isPhone => this == phone || this == fatherPhone || this == motherPhone;
}

String? _valueOf(Profile p, ProfileField f) => switch (f) {
  ProfileField.fullName => p.fullName,
  ProfileField.phone => p.phone,
  ProfileField.fatherName => p.fatherName,
  ProfileField.fatherPhone => p.fatherPhone,
  ProfileField.motherName => p.motherName,
  ProfileField.motherPhone => p.motherPhone,
  ProfileField.address => p.address,
  ProfileField.dateOfBirth => p.dateOfBirth,
};

/// Details still blank on a student's profile, in form order. Other roles have none.
List<ProfileField> missingProfileFields(Profile? p) {
  if (p == null || p.role != UserRole.student) return const [];
  return [
    for (final f in ProfileField.values)
      if ((_valueOf(p, f) ?? '').trim().isEmpty) f,
  ];
}

/// Same rules as the registration form, one field at a time; null when [value] may be saved.
String? validateProfileField(ProfileField f, String value, {DateTime? now}) {
  final v = value.trim();
  if (v.isEmpty) return null; // left for later
  if (f.isPhone) return phoneRe.hasMatch(v.replaceAll(' ', '')) ? null : 'Enter a valid mobile number (10 to 15 digits)';
  switch (f) {
    case ProfileField.address:
      return v.length < 10 ? 'Enter the complete address' : null;
    case ProfileField.dateOfBirth:
      final dob = dateRe.hasMatch(v) ? DateTime.tryParse(v) : null;
      final today = now ?? DateTime.now();
      if (dob == null) return 'Enter a valid date of birth';
      return dob.isAfter(DateTime(today.year, today.month, today.day)) ? 'Date of birth cannot be in the future' : null;
    default:
      return v.length < 2 ? 'Enter the full name' : null;
  }
}

/// Columns to write for what was typed (blank fields are skipped). Phones are stored without spaces.
Map<String, String> profileFieldUpdates(Map<ProfileField, String> typed) => {
  for (final e in typed.entries)
    if (e.value.trim().isNotEmpty) e.key.column: e.key.isPhone ? e.value.replaceAll(' ', '').trim() : e.value.trim(),
};

/// "2 details missing: Father Name, Address"
String missingSummary(List<ProfileField> missing) {
  if (missing.isEmpty) return '';
  final names = missing.take(3).map((f) => f.label).join(', ');
  final more = missing.length > 3 ? ' and ${missing.length - 3} more' : '';
  return '${missing.length} detail${missing.length == 1 ? '' : 's'} missing: $names$more';
}

/// Chance a dashboard visit shows the reminder.
const profileReminderChance = 0.4;

/// At most one reminder a day, and only on some visits ([roll] is a random number in 0..1), so it nudges
/// without nagging.
bool shouldRemindProfile({required DateTime now, DateTime? lastShown, required double roll}) {
  if (lastShown != null && now.difference(lastShown) < const Duration(hours: 20)) return false;
  return roll < profileReminderChance;
}
