class ChatSetting {
  final String id;
  final String settingKey;
  final Object? settingValue;
  final String? updatedBy;
  final String? updatedAt;
  final Map<String, dynamic> raw;

  const ChatSetting({
    required this.id,
    required this.settingKey,
    this.settingValue,
    this.updatedBy,
    this.updatedAt,
    this.raw = const {},
  });

  factory ChatSetting.fromJson(Map<String, dynamic> j) => ChatSetting(
        id: (j['id'] as String?) ?? '',
        settingKey: (j['setting_key'] as String?) ?? '',
        settingValue: j['setting_value'],
        updatedBy: j['updated_by'] as String?,
        updatedAt: j['updated_at'] as String?,
        raw: j,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'setting_key': settingKey,
        'setting_value': settingValue,
        'updated_by': updatedBy,
        'updated_at': updatedAt,
      };
}
