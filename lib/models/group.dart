import 'package:expilio_v2/models/group_member_model.dart';

class GroupModel {
  final String? id; // UUID
  final String title;
  final int badgeEmojiIndex; // Index of the selected icon/image
  final String createdBy; // User Firebase UID
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<GroupMemberModel> members;

  GroupModel({
    this.id,
    required this.title,
    this.badgeEmojiIndex = 0,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    this.members = const [],
  });

  GroupModel copyWith({
    String? id,
    String? title,
    int? badgeEmojiIndex,
    String? createdBy,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<GroupMemberModel>? members,
  }) {
    return GroupModel(
      id: id ?? this.id,
      title: title ?? this.title,
      badgeEmojiIndex: badgeEmojiIndex ?? this.badgeEmojiIndex,
      createdBy: createdBy ?? this.createdBy,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      members: members ?? this.members,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'title': title,
      'badge_emoji': badgeEmojiIndex,
      'created_by': createdBy,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  factory GroupModel.fromMap(
    Map<String, dynamic> map, {
    List<GroupMemberModel> members = const [],
  }) {
    // Gracefully parse int from SQLite integer, remote JSON int, or String representation
    int parseBadgeEmoji(dynamic value) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      if (value is String) return int.tryParse(value) ?? 0;
      return 0;
    }

    return GroupModel(
      id: map['id']?.toString(),
      title: map['title'] as String,
      badgeEmojiIndex: parseBadgeEmoji(map['badge_emoji']),
      createdBy: map['created_by'] as String,
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
      members: members,
    );
  }
}