enum UserRole {
  admin,
  tutor,
  student,
  parent;

  static UserRole? parse(String? s) {
    for (final r in values) {
      if (r.name == s) return r;
    }
    return null;
  }
}

class Profile {
  final String id;
  final String email;
  final String? fullName;
  final UserRole role;
  final bool isActive;
  final String? phone;
  final String? fatherName;
  final String? fatherPhone;
  final String? motherName;
  final String? motherPhone;
  final String? address;
  final String? dateOfBirth;
  final String? avatarUrl;
  final bool isPaymentLocked;
  final String? paymentLockedAt;
  final String? paymentLockReason;
  final bool isSuspended;
  final String? suspendedAt;
  final String? suspendedBy;
  final String? suspensionReason;
  final String? suspensionEndsAt;
  final bool showReadReceipts;
  final bool showOnlineStatus;
  final String? createdAt;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  Profile({
    required this.id,
    required this.email,
    this.fullName,
    required this.role,
    required this.isActive,
    this.phone,
    this.fatherName,
    this.fatherPhone,
    this.motherName,
    this.motherPhone,
    this.address,
    this.dateOfBirth,
    this.avatarUrl,
    this.isPaymentLocked = false,
    this.paymentLockedAt,
    this.paymentLockReason,
    this.isSuspended = false,
    this.suspendedAt,
    this.suspendedBy,
    this.suspensionReason,
    this.suspensionEndsAt,
    this.showReadReceipts = true,
    this.showOnlineStatus = true,
    this.createdAt,
    this.updatedAt,
    this.raw = const {},
  });

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        id: j['id'] as String,
        email: (j['email'] as String?) ?? '',
        fullName: j['full_name'] as String?,
        role: UserRole.parse(j['role'] as String?) ?? UserRole.student,
        isActive: (j['is_active'] as bool?) ?? true,
        phone: j['phone'] as String?,
        fatherName: j['father_name'] as String?,
        fatherPhone: j['father_phone'] as String?,
        motherName: j['mother_name'] as String?,
        motherPhone: j['mother_phone'] as String?,
        address: j['address'] as String?,
        dateOfBirth: j['date_of_birth'] as String?,
        avatarUrl: j['avatar_url'] as String?,
        isPaymentLocked: (j['is_payment_locked'] as bool?) ?? false,
        paymentLockedAt: j['payment_locked_at'] as String?,
        paymentLockReason: j['payment_lock_reason'] as String?,
        isSuspended: (j['is_suspended'] as bool?) ?? false,
        suspendedAt: j['suspended_at'] as String?,
        suspendedBy: j['suspended_by'] as String?,
        suspensionReason: j['suspension_reason'] as String?,
        suspensionEndsAt: j['suspension_ends_at'] as String?,
        showReadReceipts: (j['show_read_receipts'] as bool?) ?? true,
        showOnlineStatus: (j['show_online_status'] as bool?) ?? true,
        createdAt: j['created_at'] as String?,
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'full_name': fullName,
        'role': role.name,
        'is_active': isActive,
        'phone': phone,
        'father_name': fatherName,
        'father_phone': fatherPhone,
        'mother_name': motherName,
        'mother_phone': motherPhone,
        'address': address,
        'date_of_birth': dateOfBirth,
        'avatar_url': avatarUrl,
        'is_payment_locked': isPaymentLocked,
        'payment_locked_at': paymentLockedAt,
        'payment_lock_reason': paymentLockReason,
        'is_suspended': isSuspended,
        'suspended_at': suspendedAt,
        'suspended_by': suspendedBy,
        'suspension_reason': suspensionReason,
        'suspension_ends_at': suspensionEndsAt,
        'show_read_receipts': showReadReceipts,
        'show_online_status': showOnlineStatus,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  String get displayName => (fullName != null && fullName!.trim().isNotEmpty) ? fullName! : email;
}
