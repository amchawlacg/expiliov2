class ContactModel {
  final String? id;
  final String userId; // Remote Firebase UID
  final String originalName; // Remote display name
  final String customNickname; // Editable local name
  final int? avatarId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? clearedAt; // Nullable cutoff timestamp
  final DateTime? lastSeenAt;

  ContactModel({
    this.id,
    required this.userId,
    required this.originalName,
    required this.customNickname,
    this.avatarId,
    required this.createdAt,
    required this.updatedAt,
    this.clearedAt,
    this.lastSeenAt,
  });

  /// The active display name to show in the UI:
  /// Uses customNickname if provided, otherwise falls back to originalName.
  String get displayName =>
      customNickname.trim().isNotEmpty ? customNickname : originalName;

  ContactModel copyWith({
    String? id,
    String? userId,
    String? originalName,
    String? customNickname,
    int? avatarId,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? clearedAt,
    bool clearClearedAt = false,
    DateTime? lastSeenAt,
    bool clearLastSeenAt = false,
  }) {
    return ContactModel(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      originalName: originalName ?? this.originalName,
      customNickname: customNickname ?? this.customNickname,
      avatarId: avatarId ?? this.avatarId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      clearedAt: clearClearedAt ? null : (clearedAt ?? this.clearedAt),
      lastSeenAt: clearLastSeenAt ? null : (lastSeenAt ?? this.lastSeenAt),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'user_id': userId,
      'original_name': originalName,
      'custom_nickname': customNickname,
      'avatar_id': avatarId,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'cleared_at': clearedAt?.toIso8601String(),
      'last_seen_at': lastSeenAt?.toIso8601String(),
    };
  }

  factory ContactModel.fromMap(Map<String, dynamic> map) {
    DateTime? parseDate(dynamic value) {
      if (value == null) return null;
      if (value is String && value.isNotEmpty) {
        return DateTime.tryParse(value);
      }
      return null;
    }

    return ContactModel(
      id: map['id']?.toString(),
      userId: map['user_id'] as String,
      originalName: map['original_name'] as String,
      customNickname: map['custom_nickname'] as String? ?? '',
      avatarId: map['avatar_id'] as int?,
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
      clearedAt: parseDate(map['cleared_at']),
      lastSeenAt: parseDate(map['last_seen_at']),
    );
  }
}