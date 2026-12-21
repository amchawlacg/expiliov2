import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../constants/app_colors.dart';

class AppBarChart extends StatefulWidget {
  /// Key: "Mon", "Tue" etc. | Value: Final display amount in the active currency
  final Map<String, double> data;
  final String currencySymbol;
  final Color? barColor;
  final Color? touchedBarColor;
  final double height;
  final Duration animationDuration;

  const AppBarChart({
    super.key,
    required this.data,
    required this.currencySymbol, // 👈 Required: makes currency explicit
    this.barColor,
    this.touchedBarColor,
    this.height = 220,
    this.animationDuration = AppChartDefaults.entryDuration,
  });

  @override
  State<AppBarChart> createState() => _AppBarChartState();
}

class _AppBarChartState extends State<AppBarChart>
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
  void didUpdateWidget(covariant AppBarChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animationDuration != widget.animationDuration) {
      _controller.duration = widget.animationDuration;
    }

    if (!mapEquals(oldWidget.data, widget.data)) {
      touchedIndex = -1;
      _controller.forward(from: 0.0);
    }
  }

  double _niceInterval(double maxVal) {
    if (maxVal <= 0) return 2.5;
    final raw = maxVal / 4;
    double magnitude = 1;
    while (raw / magnitude >= 10) {
      magnitude *= 10;
    }
    final normalized = raw / magnitude;
    if (normalized <= 1) return 1 * magnitude;
    if (normalized <= 2) return 2 * magnitude;
    if (normalized <= 2.5) return 2.5 * magnitude;
    if (normalized <= 5) return 5 * magnitude;
    return 10 * magnitude;
  }

  String _formatAxisValue(double value) {
    if (value == 0) return '${widget.currencySymbol}0';
    if (value >= 1000000) {
      return '${widget.currencySymbol}${(value / 1000000).toStringAsFixed(1)}M';
    }
    if (value >= 1000) {
      final k = value / 1000;
      return '${widget.currencySymbol}${k % 1 == 0 ? k.toInt() : k.toStringAsFixed(1)}k';
    }
    return '${widget.currencySymbol}${value.round()}';
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final baseTextStyle = DefaultTextStyle.of(context).style;

    if (widget.data.isEmpty) return const SizedBox.shrink();

    final keys = widget.data.keys.toList();
    final values = widget.data.values.toList();

    final double maxY = values.reduce((a, b) => a > b ? a : b);
    final double interval = _niceInterval(maxY);
    final double niceMaxY = maxY == 0
        ? 10.0
        : ((maxY * 1.05) / interval).ceil() * interval;

    final List<double> ticks = [
      for (double v = 0; v <= niceMaxY + 0.0001; v += interval) v,
    ];
    final int maxLabelChars = ticks
        .map((v) => _formatAxisValue(v).length)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final double leftReservedSize =
        (maxLabelChars * 7.5 + 10.0).clamp(40.0, 56.0);

    final double barWidth = keys.length <= 2
        ? 44.0
        : (keys.length <= 5 ? 32.0 : (keys.length <= 8 ? 22.0 : 14.0));

    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        final hasActiveHover =
            touchedIndex >= 0 && touchedIndex < keys.length;

        return SizedBox(
          height: widget.height,
          child: BarChart(
            BarChartData(
              maxY: niceMaxY,
              minY: 0,
              barTouchData: BarTouchData(
                enabled: _animation.isCompleted,
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => colors.cardLight,
                  tooltipBorder: BorderSide(color: colors.border, width: 1),
                  tooltipBorderRadius: BorderRadius.circular(8),
                  getTooltipItem: (group, groupIndex, rod, rodIndex) {
                    final index = group.x.toInt();
                    if (index < 0 || index >= keys.length) return null;

                    return BarTooltipItem(
                      '${keys[index]}\n',
                      TextStyle(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
                      children: [
                        TextSpan(
                          text:
                              '${widget.currencySymbol}${values[index].toStringAsFixed(2)}',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    );
                  },
                ),
                touchCallback: (FlTouchEvent event, response) {
                  int nextIndex = -1;
                  if (event.isInterestedForInteractions &&
                      response != null &&
                      response.spot != null) {
                    final targetIdx = response.spot!.touchedBarGroupIndex;
                    if (targetIdx >= 0 && targetIdx < keys.length) {
                      nextIndex = targetIdx;
                    }
                  }
                  if (touchedIndex != nextIndex) {
                    setState(() => touchedIndex = nextIndex);
                  }
                },
              ),
              titlesData: FlTitlesData(
                show: true,
                rightTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                topTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: leftReservedSize,
                    interval: interval,
                    getTitlesWidget: (double value, TitleMeta meta) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 12.0),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            _formatAxisValue(value),
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontWeight: FontWeight.w500,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 28,
                    getTitlesWidget: (double value, TitleMeta meta) {
                      final index = value.toInt();
                      if (index >= 0 &&
                          index < keys.length &&
                          value == index.toDouble()) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 8.0),
                          child: AnimatedDefaultTextStyle(
                            duration: AppChartDefaults.hoverDuration,
                            curve: AppChartDefaults.hoverCurve,
                            style: baseTextStyle.copyWith(
                              color: index == touchedIndex
                                  ? colors.textPrimary
                                  : colors.textSecondary,
                              fontWeight: FontWeight.w600,
                              fontSize: 11,
                            ),
                            child: Text(keys[index]),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ),
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                horizontalInterval: interval,
                getDrawingHorizontalLine: (value) => FlLine(
                  color: colors.border.withOpacity(0.5),
                  strokeWidth: 1,
                ),
              ),
              borderData: FlBorderData(show: false),
              barGroups: List.generate(keys.length, (i) {
                final animatedY = values[i] * _animation.value;
                final barBaseColor =
                    widget.barColor ?? AppColors.chartColorAt(i);
                final isThisHovered = i == touchedIndex;
                final isDimmed = hasActiveHover && !isThisHovered;
                final barDisplayColor = isThisHovered
                    ? (widget.touchedBarColor ?? barBaseColor)
                    : (isDimmed
                        ? barBaseColor.withValues(
                            alpha: AppChartDefaults.inactiveOpacity,
                          )
                        : barBaseColor);

                return BarChartGroupData(
                  x: i,
                  barRods: [
                    BarChartRodData(
                      toY: animatedY,
                      color: barDisplayColor,
                      width: barWidth,
                      borderRadius: BorderRadius.zero,
                    ),
                  ],
                );
              }),
            ),
            duration: _animation.isCompleted
                ? AppChartDefaults.hoverDuration
                : Duration.zero,
            curve: AppChartDefaults.hoverCurve,
          ),
        );
      },
    );
  }
}
