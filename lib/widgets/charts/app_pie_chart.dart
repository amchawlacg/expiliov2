import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../constants/app_colors.dart';

class AppPieChart extends StatefulWidget {
  /// Map of category labels to pre-converted display values in the active currency
  final Map<String, double> data;

  /// Total sum in the active currency (pre-converted)
  final double totalAmount;

  final String centerLabel;
  final String currencySymbol;
  final List<Color>? customColors;
  final Map<String, Color>? colorMap;
  final Duration animationDuration;
  final bool showCategoryList;
  final EdgeInsetsGeometry padding;

  const AppPieChart({
    super.key,
    required this.data,
    required this.totalAmount,
    required this.currencySymbol, // 👈 Required: makes currency explicit and reusable
    this.centerLabel = "Total",
    this.customColors,
    this.colorMap,
    this.animationDuration = AppChartDefaults.entryDuration,
    this.showCategoryList = true,
    this.padding = EdgeInsets.zero,
  });

  @override
  State<AppPieChart> createState() => _AppPieChartState();
}

class _AppPieChartState extends State<AppPieChart>
    with SingleTickerProviderStateMixin {
  int touchedIndex = -1;
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.animationDuration,
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: AppChartDefaults.entryCurve,
    );
    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant AppPieChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animationDuration != widget.animationDuration) {
      _controller.duration = widget.animationDuration;
    }

    final dataChanged = !mapEquals(oldWidget.data, widget.data);
    final totalChanged = oldWidget.totalAmount != widget.totalAmount;

    if (dataChanged || totalChanged) {
      touchedIndex = -1;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color _getSliceColor(String key, int index, List<Color> palette) {
    if (widget.colorMap != null && widget.colorMap!.containsKey(key)) {
      return widget.colorMap![key]!;
    }
    return palette[index % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    if (widget.data.isEmpty || widget.totalAmount <= 0) {
      return const SizedBox.shrink();
    }

    final palette = widget.customColors ?? AppColors.chartPalette;

    final entries = widget.data.entries.toList();

    // Dynamically match container height to the exact circle diameter
    const double centerRadius = 55.0;
    const double sliceRadius = 36.0;
    const double chartDiameter = (centerRadius + sliceRadius) * 2; // 182px

    return Padding(
      padding: widget.padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Pie Chart Area with Sweep Animation
          AnimatedBuilder(
            animation: _animation,
            builder: (context, child) {
              final currentAnimatedTotal = widget.totalAmount * _animation.value;
              double accumulated = 0.0;
              double drawnAmountSoFar = 0.0;

              final List<PieChartSectionData> sections = [];
              final hasActiveHover =
                  touchedIndex >= 0 && touchedIndex < entries.length;

              for (int i = 0; i < entries.length; i++) {
                final targetValue = entries[i].value;
                final sectionStart = accumulated;
                final sectionEnd = accumulated + targetValue;
                accumulated += targetValue;

                double animatedValue = 0.0;
                if (currentAnimatedTotal >= sectionEnd) {
                  animatedValue = targetValue;
                } else if (currentAnimatedTotal > sectionStart) {
                  animatedValue = currentAnimatedTotal - sectionStart;
                }

                if (animatedValue > 0) {
                  drawnAmountSoFar += animatedValue;

                  final fontSize = 10.0;
                  const radius = sliceRadius;
                  final percentage = (targetValue / widget.totalAmount) * 100;
                  final sliceColor = _getSliceColor(entries[i].key, i, palette);

                  final isFullyExtended = (animatedValue / targetValue) > 0.85;
                  final isDimmed = hasActiveHover && i != touchedIndex;
                  final displayColor = isDimmed
                      ? sliceColor.withValues(
                          alpha: AppChartDefaults.inactiveOpacity,
                        )
                      : sliceColor;

                  sections.add(
                    PieChartSectionData(
                      color: displayColor,
                      value: animatedValue,
                      title: (percentage >= 5 && isFullyExtended)
                          ? "${percentage.toStringAsFixed(0)}%"
                          : "",
                      radius: radius,
                      titleStyle: TextStyle(
                        fontSize: fontSize,
                        fontWeight: FontWeight.bold,
                        color: isDimmed
                            ? Colors.white.withValues(
                                alpha: AppChartDefaults.inactiveOpacity,
                              )
                            : Colors.white,
                      ),
                    ),
                  );
                }
              }

              // Fill remainder to hold scale and sweep sequence
              final remainingAmount = widget.totalAmount - drawnAmountSoFar;
              if (remainingAmount > 0.0001) {
                sections.add(
                  PieChartSectionData(
                    value: remainingAmount,
                    color: Colors.transparent,
                    radius: 36.0,
                    showTitle: false,
                  ),
                );
              }

              // Calculate hovered metadata for the donut hole
              final isSliceHovered =
                  touchedIndex >= 0 && touchedIndex < entries.length;
              final hoveredEntry = isSliceHovered ? entries[touchedIndex] : null;

              final topCenterText = hoveredEntry != null
                  ? "${hoveredEntry.key} (${((hoveredEntry.value / widget.totalAmount) * 100).toStringAsFixed(0)}%)"
                  : widget.centerLabel;

              final centerAmountText = hoveredEntry != null
                  ? "${widget.currencySymbol}${hoveredEntry.value.toStringAsFixed(0)}"
                  : "${widget.currencySymbol}${(widget.totalAmount * _animation.value).toStringAsFixed(0)}";

              return SizedBox(
                height: chartDiameter,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        pieTouchData: PieTouchData(
                          enabled: _animation.isCompleted,
                          touchCallback: (FlTouchEvent event, pieTouchResponse) {
                            int nextIndex = -1;
                            if (event.isInterestedForInteractions &&
                                pieTouchResponse != null &&
                                pieTouchResponse.touchedSection != null) {
                              final targetIdx = pieTouchResponse
                                  .touchedSection!.touchedSectionIndex;
                              if (targetIdx >= 0 && targetIdx < entries.length) {
                                nextIndex = targetIdx;
                              }
                            }
                            if (touchedIndex != nextIndex) {
                              setState(() => touchedIndex = nextIndex);
                            }
                          },
                        ),
                        borderData: FlBorderData(show: false),
                        sectionsSpace: 3,
                        centerSpaceRadius: centerRadius,
                        startDegreeOffset: -90,
                        sections: sections,
                      ),
                      swapAnimationDuration: _animation.isCompleted
                          ? AppChartDefaults.hoverDuration
                          : Duration.zero,
                      swapAnimationCurve: AppChartDefaults.hoverCurve,
                    ),
                    SizedBox(
                      width: 82,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            topCenterText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: colors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              centerAmountText,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

          // Bottom Category Rows with Color Indicator Boxes
          if (widget.showCategoryList) ...[
            const SizedBox(height: 16),
            Divider(
              height: 1,
              thickness: 1,
              color: colors.divider?.withValues(alpha: 0.5) ?? Colors.grey.shade200,
            ),
            const SizedBox(height: 16),
            ListView.separated(
              itemCount: entries.length,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final sliceColor = _getSliceColor(entry.key, index, palette);
                final percentage = widget.totalAmount > 0
                    ? (entry.value / widget.totalAmount * 100).toStringAsFixed(0)
                    : "0";

                final isThisHovered = index == touchedIndex;
                final hasActiveHover =
                    touchedIndex >= 0 && touchedIndex < entries.length;
                final itemOpacity = hasActiveHover
                    ? (isThisHovered ? 1.0 : AppChartDefaults.inactiveOpacity)
                    : 1.0;

                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  opaque: true,
                  onEnter: (_) {
                    if (!_animation.isCompleted) return;
                    if (touchedIndex != index) {
                      setState(() => touchedIndex = index);
                    }
                  },
                  onExit: (_) {
                    if (!_animation.isCompleted) return;
                    if (touchedIndex == index) {
                      setState(() => touchedIndex = -1);
                    }
                  },
                  child: AnimatedOpacity(
                    duration: AppChartDefaults.hoverDuration,
                    curve: AppChartDefaults.hoverCurve,
                    opacity: itemOpacity,
                    child: Row(
                      children: [
                        // Rectangular Color Indicator Box
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: sliceColor,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(width: 12),

                        // Category Name & Percentage
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  entry.key,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w400,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                "$percentage%",
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Amount
                        Text(
                          "${widget.currencySymbol}${entry.value.toStringAsFixed(2)}",
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}