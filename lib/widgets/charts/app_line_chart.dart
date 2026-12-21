import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../constants/app_colors.dart';

class AppLineChart extends StatefulWidget {
  /// Key: X label | Value: Pre-converted display amount in active currency
  final Map<String, double> data;
  final String currencySymbol;
  final Color? lineColor;
  final double height;
  final bool showCurvedLine;
  final Duration animationDuration;
  final EdgeInsetsGeometry padding;
  final bool showBottomTitles;
  final bool showLeftTitles;

  const AppLineChart({
    super.key,
    required this.data,
    required this.currencySymbol, // 👈 Required: makes currency explicit and reusable
    this.lineColor,
    this.height = 220,
    this.showCurvedLine = true,
    this.animationDuration = AppChartDefaults.entryDuration,
    this.padding = EdgeInsets.zero,
    this.showBottomTitles = false,
    this.showLeftTitles = false,
  });

  @override
  State<AppLineChart> createState() => _AppLineChartState();
}

class _AppLineChartState extends State<AppLineChart>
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
  void didUpdateWidget(covariant AppLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animationDuration != widget.animationDuration) {
      _controller.duration = widget.animationDuration;
    }

    if (!mapEquals(oldWidget.data, widget.data)) {
      touchedIndex = -1;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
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
  Widget build(BuildContext context) {
    final colors = context.colors;
    final baseTextStyle = DefaultTextStyle.of(context).style;

    if (widget.data.isEmpty) return const SizedBox.shrink();

    final keys = widget.data.keys.toList();
    final values = widget.data.values.toList();
    final activeColor = widget.lineColor ?? colors.hero;
    final double maxY = values.reduce((a, b) => a > b ? a : b);
    final double minY = values.reduce((a, b) => a < b ? a : b);
    final int totalPoints = values.length;

    final double yInterval = _niceInterval(maxY);
    final double chartMinY = minY > 0 ? 0 : minY;
    final double chartMaxY = maxY == 0
        ? 10.0
        : (widget.showLeftTitles
            ? ((maxY * 1.05) / yInterval).ceil() * yInterval
            : maxY);

    final List<double> yTicks = [
      for (double v = chartMinY; v <= chartMaxY + 0.0001; v += yInterval) v,
    ];
    final int maxLabelChars = yTicks
        .map((v) => _formatAxisValue(v).length)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final double leftReservedSize =
        (maxLabelChars * 7.5 + 10.0).clamp(40.0, 56.0);

    final Set<int> visibleXIndices = {};
    if (keys.length <= 5) {
      for (int i = 0; i < keys.length; i++) {
        visibleXIndices.add(i);
      }
    } else {
      const int maxLabels = 5;
      for (int i = 0; i < maxLabels; i++) {
        visibleXIndices.add(
          ((keys.length - 1) * i / (maxLabels - 1)).round(),
        );
      }
    }

    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        List<FlSpot> currentSpots = [];

        if (totalPoints == 1) {
          currentSpots = [FlSpot(0, values[0] * _animation.value)];
        } else {
          final currentXProgress = (totalPoints - 1) * _animation.value;

          for (int i = 0; i < totalPoints; i++) {
            if (i <= currentXProgress) {
              currentSpots.add(FlSpot(i.toDouble(), values[i]));
            } else if (i - 1 < currentXProgress && i > 0) {
              final fraction = currentXProgress - (i - 1);
              final interpolatedY =
                  values[i - 1] + (values[i] - values[i - 1]) * fraction;

              // Clamps intermediate edge to prevent drawing below the starting base value
              final clampedY = values[i] > values[i - 1]
                  ? math.max(values[i - 1], interpolatedY)
                  : math.min(values[i - 1], interpolatedY);

              currentSpots.add(FlSpot(currentXProgress, clampedY));
              break;
            }
          }
        }

        return Padding(
          padding: widget.padding,
          child: SizedBox(
            height: widget.height,
            child: LineChart(
              LineChartData(
                minX: 0,
                maxX: (totalPoints - 1).toDouble() > 0
                    ? (totalPoints - 1).toDouble()
                    : 1.0,
                minY: chartMinY,
                maxY: chartMaxY,
                lineTouchData: LineTouchData(
                  enabled: _animation.isCompleted,
                  getTouchedSpotIndicator:
                      (LineChartBarData barData, List<int> spotIndexes) {
                    return spotIndexes.map((spotIndex) {
                      return TouchedSpotIndicatorData(
                        FlLine(
                          color: colors.border,
                          strokeWidth: 1,
                          dashArray: [4, 4],
                        ),
                        FlDotData(
                          show: true,
                          getDotPainter: (spot, percent, barData, index) =>
                              FlDotCirclePainter(
                            radius: 5.5,
                            color: activeColor,
                            strokeWidth: 2,
                            strokeColor: colors.card,
                          ),
                        ),
                      );
                    }).toList();
                  },
                  touchCallback:
                      (FlTouchEvent event, LineTouchResponse? response) {
                    int nextIndex = -1;
                    if (event.isInterestedForInteractions &&
                        response != null &&
                        response.lineBarSpots != null &&
                        response.lineBarSpots!.isNotEmpty) {
                      final targetIdx = response.lineBarSpots!.first.x.round();
                      if (targetIdx >= 0 && targetIdx < keys.length) {
                        nextIndex = targetIdx;
                      }
                    }
                    if (touchedIndex != nextIndex) {
                      setState(() => touchedIndex = nextIndex);
                    }
                  },
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => colors.cardLight,
                    tooltipBorder: BorderSide(color: colors.border, width: 1),
                    tooltipBorderRadius: BorderRadius.circular(8),
                    getTooltipItems: (touchedSpots) {
                      return touchedSpots.map((spot) {
                        final index = spot.x.round();
                        if (index < 0 || index >= keys.length) return null;
                        return LineTooltipItem(
                          '${keys[index]}\n',
                          TextStyle(
                            color: colors.textSecondary,
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                          children: [
                            TextSpan(
                              text:
                                  '${widget.currencySymbol}${spot.y.toStringAsFixed(2)}',
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        );
                      }).toList();
                    },
                  ),
                ),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: widget.showLeftTitles
                      ? yInterval
                      : (maxY > 0 ? maxY / 3 : 1),
                  getDrawingHorizontalLine: (value) => FlLine(
                    color: colors.border.withOpacity(0.5),
                    strokeWidth: 1,
                  ),
                ),
                titlesData: FlTitlesData(
                  rightTitles:
                      const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles:
                      const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: widget.showLeftTitles,
                      reservedSize:
                          widget.showLeftTitles ? leftReservedSize : 0,
                      interval: yInterval,
                      getTitlesWidget: (value, meta) {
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
                      showTitles: widget.showBottomTitles,
                      reservedSize: widget.showBottomTitles ? 28 : 0,
                      interval: 1,
                      getTitlesWidget: (value, meta) {
                        final index = value.toInt();
                        if (index >= 0 &&
                            index < keys.length &&
                            value == index.toDouble() &&
                            visibleXIndices.contains(index)) {
                          return SideTitleWidget(
                            meta: meta,
                            space: 8,
                            fitInside: SideTitleFitInsideData.fromTitleMeta(
                              meta,
                              distanceFromEdge: 0,
                            ),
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
                borderData: FlBorderData(show: false),
                lineBarsData: [
                  LineChartBarData(
                    spots: currentSpots.isEmpty
                        ? [const FlSpot(0, 0)]
                        : currentSpots,
                    isCurved: widget.showCurvedLine,
                    curveSmoothness: 0.18,
                    preventCurveOverShooting: true,
                    preventCurveOvershootingThreshold: 2.0,
                    color: activeColor,
                    barWidth: 3,
                    isStrokeCapRound: true,
                    dotData: FlDotData(
                      show: values.length <= 10,
                      checkToShowDot: (spot, barData) {
                        return spot.x == spot.x.roundToDouble() &&
                            spot.x <= (totalPoints - 1) * _animation.value;
                      },
                      getDotPainter: (spot, percent, barData, index) =>
                          FlDotCirclePainter(
                        radius: 3.5,
                        color: activeColor,
                        strokeWidth: 2,
                        strokeColor: colors.card,
                      ),
                    ),
                    belowBarData: BarAreaData(
                      show: true,
                      gradient: LinearGradient(
                        colors: [
                          activeColor.withOpacity(0.28),
                          activeColor.withOpacity(0.0),
                        ],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                  ),
                ],
              ),
              duration: Duration.zero,
            ),
          ),
        );
      },
    );
  }
}
