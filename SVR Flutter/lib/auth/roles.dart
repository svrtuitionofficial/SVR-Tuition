import '../models/profile.dart';

// Ported from src/lib/role-permissions.ts + auth/callback isProfileComplete.
const roles = UserRole.values;

bool isProfileComplete(Profile? profile) {
  if (profile == null) return false;
  if (profile.role != UserRole.student) return true;
  bool has(String? s) => s != null && s.isNotEmpty;
  return has(profile.fullName) && has(profile.phone) && has(profile.fatherName) && has(profile.fatherPhone) && has(profile.motherName) && has(profile.motherPhone) && has(profile.address) && has(profile.dateOfBirth);
}

/// Mirrors the web chat-discipline rules + `enforce_chat_discipline` DB trigger: suspension and payment lock
/// restrict sending chat messages (not sign-in — payment-locked families must still reach Fees). Admins exempt.
String? chatRestriction(Profile? profile) {
  if (profile == null || profile.role == UserRole.admin) return null;
  if (profile.isSuspended) return 'Your account is currently suspended';
  if (profile.isPaymentLocked) return 'Chat access restricted due to pending payments';
  return null;
}

final phoneRe = RegExp(r'^\+?[0-9]{10,15}$');
final dateRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

class StudentDetails {
  final String fullName, phone, fatherName, fatherPhone, motherName, motherPhone, address, dateOfBirth;
  const StudentDetails({
    this.fullName = '',
    this.phone = '',
    this.fatherName = '',
    this.fatherPhone = '',
    this.motherName = '',
    this.motherPhone = '',
    this.address = '',
    this.dateOfBirth = '',
  });

  static const empty = StudentDetails();

  StudentDetails copyWith({String? fullName, String? phone, String? fatherName, String? fatherPhone, String? motherName, String? motherPhone, String? address, String? dateOfBirth}) => StudentDetails(
        fullName: fullName ?? this.fullName,
        phone: phone ?? this.phone,
        fatherName: fatherName ?? this.fatherName,
        fatherPhone: fatherPhone ?? this.fatherPhone,
        motherName: motherName ?? this.motherName,
        motherPhone: motherPhone ?? this.motherPhone,
        address: address ?? this.address,
        dateOfBirth: dateOfBirth ?? this.dateOfBirth,
      );
}

String? validateStudentDetails(StudentDetails f) {
  if (f.fullName.isEmpty || f.phone.isEmpty || f.fatherName.isEmpty || f.fatherPhone.isEmpty || f.motherName.isEmpty || f.motherPhone.isEmpty || f.address.isEmpty || f.dateOfBirth.isEmpty) {
    return 'All fields are required.';
  }
  if (!phoneRe.hasMatch(f.phone)) return 'Please enter a valid mobile number.';
  if (!phoneRe.hasMatch(f.fatherPhone)) return "Please enter a valid father's mobile number.";
  if (!phoneRe.hasMatch(f.motherPhone)) return "Please enter a valid mother's mobile number.";
  if (!dateRe.hasMatch(f.dateOfBirth)) return 'Please enter a valid date of birth.';
  final dob = DateTime.tryParse(f.dateOfBirth);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  if (dob == null || dob.isAfter(today)) return 'Date of birth cannot be in the future.';
  if (f.address.length < 10) return 'Please enter a complete address.';
  return null;
}

/// True when the account's sign-in is Google only (`app_metadata.provider` / `providers` from Supabase Auth).
bool signedInWithGoogle(Map<String, dynamic>? appMetadata) {
  final m = appMetadata ?? const {};
  final providers = [if (m['providers'] is List) ...(m['providers'] as List).map((p) => '$p'), if (m['provider'] != null) '${m['provider']}'];
  return providers.contains('google') && !providers.contains('email');
}
