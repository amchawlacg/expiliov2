class GroupMemberModel {
  final int? id; // SQLite AUTOINCREMENT primary key
  final String groupId;
  final String userId; // Firebase UID
  final String displayName;
  final DateTime joinedAt;
  final DateTime? clearedAt; // Nullable cutoff timestamp
  final DateTime? lastSeenAt;

  GroupMemberModel({
    this.id,
    required this.groupId,
    required this.userId,
    required this.displayName,
    required this.joinedAt,
    this.clearedAt,
    this.lastSeenAt,
  });

  GroupMemberModel copyWith({
    int? id,
    String? groupId,
    String? userId,
    String? displayName,
    DateTime? joinedAt,
    DateTime? clearedAt,
    bool clearClearedAt = false,
    DateTime? lastSeenAt,
    bool clearLastSeenAt = false,
  }) {
    return GroupMemberModel(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      userId: userId ?? this.userId,
      displayName: displayName ?? this.displayName,
      joinedAt: joinedAt ?? this.joinedAt,
      clearedAt: clearClearedAt ? null : (clearedAt ?? this.clearedAt),
      lastSeenAt: clearLastSeenAt ? null : (lastSeenAt ?? this.lastSeenAt),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'group_id': groupId,
      'user_id': userId,
      'display_name': displayName,
      'joined_at': joinedAt.toIso8601String(),
      'cleared_at': clearedAt?.toIso8601String(),
      'last_seen_at': lastSeenAt?.toIso8601String(),
    };
  }

  factory GroupMemberModel.fromMap(Map<String, dynamic> map) {
    int? parseId(dynamic value) {
      if (value == null) return null;
      if (value is int) return value;
      if (value is String) return int.tryParse(value);
      return null;
    }

    DateTime? parseDate(dynamic value) {
      if (value == null) return null;
      if (value is String && value.isNotEmpty) {
        return DateTime.tryParse(value);
      }
      return null;
    }

    return GroupMemberModel(
      id: parseId(map['id']),
      groupId: map['group_id'] as String,
      userId: map['user_id'] as String,
      displayName: map['display_name'] as String,
      joinedAt: DateTime.parse(map['joined_at'] as String),
      clearedAt: parseDate(map['cleared_at']),
      lastSeenAt: parseDate(map['last_seen_at']),
    );
  }
}