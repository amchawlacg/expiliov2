import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../constants/app_colors.dart';
import 'tactile_wrapper.dart';

class CustomExchangeRateDialog {
  static Future<String?> show(
    BuildContext context, {
    required String initialRate,
    required String sourceCurrency,
    required String baseCurrency,
  }) {
    final colors = context.colors;
    final controller = TextEditingController(text: initialRate);

    final confirmBaseColor = colors.heroBackground;
    final confirmTextColor = colors.hero;

    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.card,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        title: Text(
          "Custom Exchange Rate",
          style: TextStyle(
            color: colors.textPrimary,
            fontWeight: FontWeight.w500,
            fontSize: 16,
          ),
        ),
        contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        content: SizedBox(
          width: 320,
          child: Row(
            children: [
              Text(
                "1 $sourceCurrency =",
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: controller,
                  autofocus: true,
                  textAlign: TextAlign.center,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(r'^\d*\.?\d*'),
                    ),
                  ],
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: "0.00",
                    hintStyle: TextStyle(
                      color: colors.textSecondary.withValues(alpha: 0.5),
                      fontSize: 14,
                    ),
                    filled: true,
                    fillColor: colors.cardLight,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: colors.hero, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                baseCurrency,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 16, 16),
        actions: [
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // Cancel Pill
              TactileWrapper(
                onTap: () => Navigator.pop(ctx, null),
                builder: (context, isActive) => AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isActive
                        ? colors.cardLight
                        : colors.cardLight.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    "Cancel",
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w400,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 8),

              // Apply Pill
              TactileWrapper(
                enableHaptics: true,
                onTap: () {
                  final trimmed = controller.text.trim();
                  Navigator.pop(ctx, trimmed.isNotEmpty ? trimmed : null);
                },
                builder: (context, isActive) => AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isActive
                        ? confirmBaseColor
                        : confirmBaseColor.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    "Apply",
                    style: TextStyle(
                      color: confirmTextColor,
                      fontWeight: FontWeight.w400,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    )..whenComplete(controller.dispose);
  
  
  }
}