import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../constants/app_colors.dart';
import '../constants/currency_constants.dart';
import '../models/shared_transaction.dart';
import 'tactile_wrapper.dart';

class SharedTransactionTile extends StatefulWidget {
  final SharedTransactionModel item;
  final String currentUserId;
  final String currentUserName;
  final String contactName;
  final String baseCurrency;
  final double currencyRate;
  final VoidCallback? onTap;
  final VoidCallback? onInfoTap;

  const SharedTransactionTile({
    super.key,
    required this.item,
    required this.currentUserId,
    required this.currentUserName,
    required this.contactName,
    this.baseCurrency = 'USD',
    this.currencyRate = 1.0,
    this.onTap,
    this.onInfoTap,
  });

  @override
  State<SharedTransactionTile> createState() => _SharedTransactionTileState();
}

class _SharedTransactionTileState extends State<SharedTransactionTile> {
  static const double _totalCardHeight = 150.0;
  static const double _bottomSectionHeight = 50.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final item = widget.item;

    final isCurrentUserPayer =
        item.paidByUserId == widget.currentUserId ||
        item.paidByName.trim().toLowerCase() ==
            widget.currentUserName.trim().toLowerCase();

    final alignment = isCurrentUserPayer
        ? Alignment.centerRight
        : Alignment.centerLeft;

    final formattedDate =
        "${item.date.day} ${_getMonthName(item.date.month)} ${item.date.year}";

    final payerName = isCurrentUserPayer ? "You" : widget.contactName;

    // 1. Resolve active view currency symbol
    final baseSymbol = CurrencyConstants.getSymbol(widget.baseCurrency);

    // 2. Convert base amount to active viewing currency
    final double convertedAmount = widget.currencyRate > 0
        ? item.baseAmount / widget.currencyRate
        : item.baseAmount;

    final formattedBase = convertedAmount.toStringAsFixed(
      convertedAmount.truncateToDouble() == convertedAmount ? 0 : 2,
    );

    // 3. Check if recorded in a different currency
    final bool isDifferentCurrency =
        item.currency.toUpperCase() != widget.baseCurrency.toUpperCase();
    final originalSymbol = CurrencyConstants.getSymbol(item.currency);
    final formattedOriginal = item.totalAmount.toStringAsFixed(
      item.totalAmount.truncateToDouble() == item.totalAmount ? 0 : 2,
    );

    // Dynamic color resolutions based on who paid:
    final Color outerBorderColor = isCurrentUserPayer
        ? colors.hero.withValues(alpha: 0.15)
        : colors.cardLight.withValues(alpha: 0.8);

    final Color outerCardBgColor = isCurrentUserPayer
        ? colors.hero.withValues(alpha: 0)
        : colors.cardLight.withValues(alpha: 0);

    final Color topSectionBgColor = isCurrentUserPayer
        ? colors.hero.withValues(alpha: 0.15)
        : colors.cardLight.withValues(alpha: 0.4);

    final Color bottomSectionBgColor = isCurrentUserPayer
        ? colors.hero.withValues(alpha: 0.30)
        : colors.cardLight;

    final Color primaryTextColor = colors.textPrimary;
    final Color secondaryTextColor = colors.textSecondary;

    return Align(
      alignment: alignment,
      child: Padding(
        padding: EdgeInsets.only(
          left: isCurrentUserPayer ? 48 : 16,
          right: isCurrentUserPayer ? 16 : 48,
          top: 6,
          bottom: 6,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: TactileWrapper(
            enableHaptics: true,
            onTap: widget.onTap,
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: _totalCardHeight,
              padding: const EdgeInsets.all(4),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: isActive
                  ? (isCurrentUserPayer
                      ? colors.hero.withValues(alpha: 0.06)
                      : colors.cardLight.withValues(alpha: 0.25))
                  : outerCardBgColor,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isActive
                    ? (isCurrentUserPayer
                        ? colors.hero.withValues(alpha: 0.35)
                        : colors.cardLight)
                    : outerBorderColor,
                width: 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top section: Static background with Stack for amount and top-right SVG
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: topSectionBgColor,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Stack(
                      children: [
                        // Centered amount text with optional original currency subtitle
                        Align(
                          alignment: Alignment.center,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  "$baseSymbol$formattedBase",
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: primaryTextColor,
                                    fontSize: isDifferentCurrency ? 23 : 26,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (isDifferentCurrency) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    "($originalSymbol$formattedOriginal)",
                                    style: TextStyle(
                                      color: secondaryTextColor.withValues(
                                        alpha: 0.7,
                                      ),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),

                        // Top-right SVG icon
                        Positioned(
                          top: 8,
                          right: 8,
                          child: TactileWrapper(
                            onTap: widget.onInfoTap ?? widget.onTap,
                            builder: (context, isInfoActive) => AnimatedOpacity(
                              opacity: (isActive || isInfoActive) ? 1.0 : 0.45,
                              duration: const Duration(milliseconds: 150),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: isInfoActive
                                      ? colors.cardLight.withValues(alpha: 0.7)
                                      : Colors.transparent,
                                  shape: BoxShape.circle,
                                ),
                                child: SvgPicture.asset(
                                  'assets/icons/components/info.svg',
                                  width: 18,
                                  height: 18,
                                  colorFilter: ColorFilter.mode(
                                    secondaryTextColor,
                                    BlendMode.srcIn,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 6),

                // Bottom section
                Container(
                  height: _bottomSectionHeight,
                  decoration: BoxDecoration(
                    color: bottomSectionBgColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: primaryTextColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Text(
                              "by $payerName",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: secondaryTextColor,
                                fontSize: 11,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.calendar_today,
                                size: 12,
                                color: secondaryTextColor,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                formattedDate,
                                style: TextStyle(
                                  color: secondaryTextColor,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
  String _getMonthName(int month) {
    const months = [
      "Jan",
      "Feb",
      "Mar",
      "Apr",
      "May",
      "Jun",
      "Jul",
      "Aug",
      "Sep",
      "Oct",
      "Nov",
      "Dec",
    ];
    return months[month - 1];
  }
}
