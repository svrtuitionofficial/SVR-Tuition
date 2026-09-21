class AccessLog {
  final String id;
  final String userId;
  final String action;
  final String? ipAddress;
  final String? userAgent;
  final Object? metadata;
  final String? createdAt;
  final Map<String, dynamic> raw;

  const AccessLog({
    required this.id,
    required this.userId,
    required this.action,
    this.ipAddress,
    this.userAgent,
    this.metadata,
    this.createdAt,
    this.raw = const {},
  });

  factory AccessLog.fromJson(Map<String, dynamic> j) => AccessLog(
        id: (j['id'] as String?) ?? '',
        userId: (j['user_id'] as String?) ?? '',
        action: (j['action'] as String?) ?? '',
        ipAddress: j['ip_address'] as String?,
        userAgent: j['user_agent'] as String?,
        metadata: j['metadata'],
        createdAt: j['created_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'user_id': userId,
        'action': action,
        'ip_address': ipAddress,
        'user_agent': userAgent,
        'metadata': metadata,
        'created_at': createdAt,
      };
}
