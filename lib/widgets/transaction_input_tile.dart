import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../constants/app_colors.dart';

class TransactionInputTile extends StatelessWidget {
  final String? svgAssetPath;
  final IconData? icon;
  final String hintText;
  final TextEditingController controller;
  final bool readOnly;

  const TransactionInputTile({
    super.key,
    this.svgAssetPath,
    this.icon,
    required this.hintText,
    required this.controller,
    this.readOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Center(
              child: svgAssetPath != null
                  ? SvgPicture.asset(
                      svgAssetPath!,
                      width: 20,
                      height: 20,
                      fit: BoxFit.contain,
                      colorFilter: ColorFilter.mode(
                        colors.textPrimary,
                        BlendMode.srcIn,
                      ),
                    )
                  : Icon(
                      icon,
                      size: 20,
                      color: colors.textPrimary,
                    ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: TextField(
              controller: controller,
              readOnly: readOnly,
              showCursor: !readOnly,
              enableInteractiveSelection: !readOnly,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w400,
              ),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: TextStyle(
                  color: colors.textSecondary.withValues(alpha: 0.6),
                  fontSize: 14,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 10,
                  horizontal: 0, // 👈 ADD THIS LINE
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}