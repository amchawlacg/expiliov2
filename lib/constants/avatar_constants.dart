import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

class AvatarConstants {
  // Define total available assets per category
  static const int totalIndividualAvatars = 60;
  static const int totalGroupAvatars = 26;

  // Stored 1-based (1 to 60) -> maps to avatar_1.png ... avatar_60.png
  static String getIndividualAvatarPath(int index) {
    final safeIndex = (index > 0 && index <= totalIndividualAvatars) ? index : 1;
    return 'assets/avatars/individual/avatar_$safeIndex.png';
  }

  // Stored 0-based (0 to 25) -> maps to group_1.png ... group_26.png
  static String getGroupAvatarPath(int index) {
    final safeIndex = (index >= 0 && index < totalGroupAvatars) ? index + 1 : 1;
    return 'assets/avatars/group/group_$safeIndex.png';
  }
}

class AppAvatar extends StatelessWidget {
  final int? avatarIndex;
  final String fallbackName;
  final double size;
  final bool isGroup;

  const AppAvatar({
    super.key,
    this.avatarIndex,
    required this.fallbackName,
    this.size = 38,
    this.isGroup = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hasValidIndex = avatarIndex != null && avatarIndex! >= 0;

    if (hasValidIndex) {
      final path = isGroup
          ? AvatarConstants.getGroupAvatarPath(avatarIndex!)
          : AvatarConstants.getIndividualAvatarPath(avatarIndex!);

      // Calculate pixel cache size based on screen density to keep scrolling smooth
      final pixelRatio = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 2.0;
      final cacheSize = (size * pixelRatio).round();

      return ClipOval(
        child: Image.asset(
          path,
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: cacheSize,
          errorBuilder: (_, __, ___) => _buildFallback(colors),
        ),
      );
    }

    return _buildFallback(colors);
  }

  Widget _buildFallback(dynamic colors) {
    final letter = fallbackName.trim().isNotEmpty
        ? fallbackName.trim()[0].toUpperCase()
        : '?';

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.cardLight,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          color: colors.textPrimary,
          fontSize: size * 0.38,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}