import 'package:expilio_v2/widgets/tactile_wrapper.dart';
import 'package:flutter/material.dart';
import '../constants/app_colors.dart';

class DateRangeWheelResult {
  final DateTime startDate;
  final DateTime endDate;

  const DateRangeWheelResult({
    required this.startDate,
    required this.endDate,
  });
}

Future<DateTime?> showDateWheelPicker(
  BuildContext context, {
  required DateTime initialDate,
  int firstYear = 2000,
  int lastYear = 2100,
  ValueChanged<DateTime>? onDateChanged,
}) {
  return showModalBottomSheet<DateTime>(
    context: context,
    backgroundColor: Colors.transparent,
    elevation: 0,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
        ),
        child: _DateWheelPickerBody(
          initialDate: initialDate,
          firstYear: firstYear,
          lastYear: lastYear,
          onDateChanged: onDateChanged,
        ),
      ),
    ),
  );

}

Future<DateRangeWheelResult?> showDateRangeWheelPicker(
  BuildContext context, {
  required DateTime initialStartDate,
  required DateTime initialEndDate,
  int firstYear = 2000,
  int lastYear = 2100,
  String startLabel = "Date 1",
  String endLabel = "Date 2",
  String confirmLabel = "Apply",
}) {
 return showModalBottomSheet<DateRangeWheelResult>(
    context: context,
    backgroundColor: Colors.transparent,
    elevation: 0,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
        ),
        child: _DateRangeWheelPickerBody(
          initialStartDate: initialStartDate,
          initialEndDate: initialEndDate,
          firstYear: firstYear,
          lastYear: lastYear,
          startLabel: startLabel,
          endLabel: endLabel,
          confirmLabel: confirmLabel,
        ),
      ),
    ),
  );
}

class _DateWheelPickerBody extends StatefulWidget {
  final DateTime initialDate;
  final int firstYear;
  final int lastYear;
  final ValueChanged<DateTime>? onDateChanged;

  const _DateWheelPickerBody({
    required this.initialDate,
    required this.firstYear,
    required this.lastYear,
    this.onDateChanged,
  });

  @override
  State<_DateWheelPickerBody> createState() => _DateWheelPickerBodyState();
}

class _DateWheelPickerBodyState extends State<_DateWheelPickerBody> {
  static const List<String> _months = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
  ];

  late final List<int> _years;
  late int _tempYear;
  late int _tempMonth;
  late int _tempDay;
  late int _currentDaysCount;
  late int _dayBase;

  static const int _yearBase = 12120;
  static const int _monthBase = 12000;

  late final FixedExtentScrollController _yearController;
  late final FixedExtentScrollController _monthController;
  late FixedExtentScrollController _dayController;

  @override
  void initState() {
    super.initState();
    _years = List.generate(
      widget.lastYear - widget.firstYear + 1,
      (i) => widget.firstYear + i,
    );

    final clampedYear = widget.initialDate.year.clamp(
      widget.firstYear,
      widget.lastYear,
    );
    _tempYear = clampedYear;
    _tempMonth = widget.initialDate.month;
    _currentDaysCount = DateUtils.getDaysInMonth(_tempYear, _tempMonth);
    _tempDay = widget.initialDate.day.clamp(1, _currentDaysCount);
    _dayBase = (12000 ~/ _currentDaysCount) * _currentDaysCount;

    final yearIndex = _years.indexOf(_tempYear).clamp(0, _years.length - 1);
    _yearController = FixedExtentScrollController(
      initialItem: _yearBase + yearIndex,
    );
    _monthController = FixedExtentScrollController(
      initialItem: _monthBase + (_tempMonth - 1),
    );
    _dayController = FixedExtentScrollController(
      initialItem: _dayBase + (_tempDay - 1),
    );
  }

  @override
  void dispose() {
    _yearController.dispose();
    _monthController.dispose();
    _dayController.dispose();
    super.dispose();
  }

  void _syncDaysAndEmit() {
    final daysInMonth = DateUtils.getDaysInMonth(_tempYear, _tempMonth);
    if (_tempDay > daysInMonth) {
      _tempDay = daysInMonth;
    }

    if (daysInMonth != _currentDaysCount) {
      _currentDaysCount = daysInMonth;
      _dayBase = (12000 ~/ _currentDaysCount) * _currentDaysCount;
      _dayController.dispose();
      _dayController = FixedExtentScrollController(
        initialItem: _dayBase + (_tempDay - 1),
      );
    }

    final resolved = DateTime(_tempYear, _tempMonth, _tempDay);
    widget.onDateChanged?.call(resolved);
  }

  Widget _buildInfiniteWheel({
    required Key key,
    required FixedExtentScrollController controller,
    required int moduloCount,
    required int currentSelectedValue,
    required String Function(int) labelBuilder,
    required ValueChanged<int> onSelectedItemChanged,
    required dynamic colors,
  }) {
    return ListWheelScrollView.useDelegate(
      key: key,
      controller: controller,
      itemExtent: 42,
      perspective: 0.0001,
      diameterRatio: 30,
      physics: const FixedExtentScrollPhysics(),
      onSelectedItemChanged: onSelectedItemChanged,
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: null,
        builder: (context, index) {
          final itemVal = ((index % moduloCount) + moduloCount) % moduloCount;
          final isSelected = itemVal == currentSelectedValue;

          return Center(
            child: Text(
              labelBuilder(itemVal),
              style: TextStyle(
                fontSize: isSelected ? 18 : 14,
                fontWeight: FontWeight.w500,
                color: colors.textPrimary.withOpacity(isSelected ? 1.0 : 0.35),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(24),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.textSecondary.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                "Select Date",
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 280,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 42,
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: colors.iconCircle.withOpacity(0.4),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: _buildInfiniteWheel(
                            key: const ValueKey('year_wheel'),
                            controller: _yearController,
                            moduloCount: _years.length,
                            currentSelectedValue: _years.indexOf(_tempYear),
                            labelBuilder: (val) => "${_years[val]}",
                            colors: colors,
                            onSelectedItemChanged: (index) {
                              setState(() {
                                final val =
                                    ((index % _years.length) + _years.length) %
                                    _years.length;
                                _tempYear = _years[val];
                              });
                              _syncDaysAndEmit();
                            },
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: _buildInfiniteWheel(
                            key: const ValueKey('month_wheel'),
                            controller: _monthController,
                            moduloCount: 12,
                            currentSelectedValue: _tempMonth - 1,
                            labelBuilder: (val) => _months[val],
                            colors: colors,
                            onSelectedItemChanged: (index) {
                              setState(() {
                                final val = ((index % 12) + 12) % 12;
                                _tempMonth = val + 1;
                              });
                              _syncDaysAndEmit();
                            },
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: _buildInfiniteWheel(
                            key: ValueKey('day_wheel_$_currentDaysCount'),
                            controller: _dayController,
                            moduloCount: _currentDaysCount,
                            currentSelectedValue: _tempDay - 1,
                            labelBuilder: (val) => "${val + 1}",
                            colors: colors,
                            onSelectedItemChanged: (index) {
                              setState(() {
                                final val =
                                    ((index % _currentDaysCount) +
                                        _currentDaysCount) %
                                    _currentDaysCount;
                                _tempDay = val + 1;
                              });
                              _syncDaysAndEmit();
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateRangeWheelPickerBody extends StatefulWidget {
  final DateTime initialStartDate;
  final DateTime initialEndDate;
  final int firstYear;
  final int lastYear;
  final String startLabel;
  final String endLabel;
  final String confirmLabel;

  const _DateRangeWheelPickerBody({
    required this.initialStartDate,
    required this.initialEndDate,
    required this.firstYear,
    required this.lastYear,
    required this.startLabel,
    required this.endLabel,
    required this.confirmLabel,
  });

  @override
  State<_DateRangeWheelPickerBody> createState() =>
      _DateRangeWheelPickerBodyState();
}

class _DateRangeWheelPickerBodyState extends State<_DateRangeWheelPickerBody> {
  static const List<String> _months = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
  ];

  // 0 = Date 1, 1 = Date 2
  int _activeSlot = 0;

  late DateTime _date1;
  late DateTime _date2;

  late final List<int> _years;
  late int _tempYear;
  late int _tempMonth;
  late int _tempDay;
  late int _currentDaysCount;
  late int _dayBase;

  static const int _yearBase = 12120;
  static const int _monthBase = 12000;

  late FixedExtentScrollController _yearController;
  late FixedExtentScrollController _monthController;
  late FixedExtentScrollController _dayController;

  @override
  void initState() {
    super.initState();
    _years = List.generate(
      widget.lastYear - widget.firstYear + 1,
      (i) => widget.firstYear + i,
    );

    _date1 = _clampDate(widget.initialStartDate);
    _date2 = _clampDate(widget.initialEndDate);

    _loadWheelsForDate(_date1, resetControllers: false);
  }

  DateTime _clampDate(DateTime d) {
    final year = d.year.clamp(widget.firstYear, widget.lastYear);
    final month = d.month.clamp(1, 12);
    final maxDay = DateUtils.getDaysInMonth(year, month);
    final day = d.day.clamp(1, maxDay);
    return DateTime(year, month, day);
  }

  String _formatShort(DateTime d) {
    final day = d.day.toString().padLeft(2, '0');
    final month = d.month.toString().padLeft(2, '0');
    return "$day/$month/${d.year}";
  }

  void _loadWheelsForDate(DateTime target, {required bool resetControllers}) {
    _tempYear = target.year.clamp(widget.firstYear, widget.lastYear);
    _tempMonth = target.month.clamp(1, 12);
    _currentDaysCount = DateUtils.getDaysInMonth(_tempYear, _tempMonth);
    _tempDay = target.day.clamp(1, _currentDaysCount);
    _dayBase = (12000 ~/ _currentDaysCount) * _currentDaysCount;

    final yearIndex = _years.indexOf(_tempYear).clamp(0, _years.length - 1);
    final yearItem = _yearBase + yearIndex;
    final monthItem = _monthBase + (_tempMonth - 1);
    final dayItem = _dayBase + (_tempDay - 1);

    if (resetControllers) {
      _yearController.dispose();
      _monthController.dispose();
      _dayController.dispose();
    }

    _yearController = FixedExtentScrollController(initialItem: yearItem);
    _monthController = FixedExtentScrollController(initialItem: monthItem);
    _dayController = FixedExtentScrollController(initialItem: dayItem);
  }

  void _switchSlot(int slot) {
    if (_activeSlot == slot) return;
    setState(() {
      _activeSlot = slot;
      final nextTarget = _activeSlot == 0 ? _date1 : _date2;
      _loadWheelsForDate(nextTarget, resetControllers: true);
    });
  }

  void _syncCurrentSlotDate() {
    final daysInMonth = DateUtils.getDaysInMonth(_tempYear, _tempMonth);
    if (_tempDay > daysInMonth) {
      _tempDay = daysInMonth;
    }

    if (daysInMonth != _currentDaysCount) {
      _currentDaysCount = daysInMonth;
      _dayBase = (12000 ~/ _currentDaysCount) * _currentDaysCount;
      _dayController.dispose();
      _dayController = FixedExtentScrollController(
        initialItem: _dayBase + (_tempDay - 1),
      );
    }

    final updated = DateTime(_tempYear, _tempMonth, _tempDay);
    setState(() {
      if (_activeSlot == 0) {
        _date1 = updated;
        if (_date2.isBefore(_date1)) {
          _date2 = _date1;
        }
      } else {
        _date2 = updated;
        if (_date1.isAfter(_date2)) {
          _date1 = _date2;
        }
      }
    });
  }

  Widget _buildSlotTab({
    required int index,
    required String label,
    required DateTime date,
    required dynamic colors,
  }) {
    final isSelected = _activeSlot == index;
    return Expanded(
      child: TactileWrapper(
        enableHaptics: true,
        onTap: () => _switchSlot(index),
        builder: (context, isActive) => AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? (isActive ? colors.heroLight : colors.hero)
                : colors.cardLight,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected
                  ? colors.hero
                  : colors.cardLight.withValues(alpha: 0.7),
              width: isSelected ? 1.5 : 1.2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isSelected
                      ? colors.textClock
                      : colors.textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _formatShort(date),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: isSelected
                      ? colors.textClock
                      : colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
  
  Widget _buildInfiniteWheel({
    required Key key,
    required FixedExtentScrollController controller,
    required int moduloCount,
    required int currentSelectedValue,
    required String Function(int) labelBuilder,
    required ValueChanged<int> onSelectedItemChanged,
    required dynamic colors,
  }) {
    return ListWheelScrollView.useDelegate(
      key: key,
      controller: controller,
      itemExtent: 42,
      perspective: 0.0001,
      diameterRatio: 30,
      physics: const FixedExtentScrollPhysics(),
      onSelectedItemChanged: onSelectedItemChanged,
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: null,
        builder: (context, index) {
          final itemVal = ((index % moduloCount) + moduloCount) % moduloCount;
          final isSelected = itemVal == currentSelectedValue;

          return Center(
            child: Text(
              labelBuilder(itemVal),
              style: TextStyle(
                fontSize: isSelected ? 18 : 14,
                fontWeight: FontWeight.w500,
                color: colors.textPrimary.withOpacity(isSelected ? 1.0 : 0.35),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _yearController.dispose();
    _monthController.dispose();
    _dayController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(24),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.textSecondary.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                "Select Custom Dates",
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _buildSlotTab(
                    index: 0,
                    label: widget.startLabel,
                    date: _date1,
                    colors: colors,
                  ),
                  const SizedBox(width: 10),
                  _buildSlotTab(
                    index: 1,
                    label: widget.endLabel,
                    date: _date2,
                    colors: colors,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 240,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 42,
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: colors.secondaryLight,//colors.iconCircle.withOpacity(0.4),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: _buildInfiniteWheel(
                            key: ValueKey('range_year_$_activeSlot'),
                            controller: _yearController,
                            moduloCount: _years.length,
                            currentSelectedValue: _years.indexOf(_tempYear),
                            labelBuilder: (val) => "${_years[val]}",
                            colors: colors,
                            onSelectedItemChanged: (index) {
                              setState(() {
                                final val =
                                    ((index % _years.length) + _years.length) %
                                    _years.length;
                                _tempYear = _years[val];
                              });
                              _syncCurrentSlotDate();
                            },
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: _buildInfiniteWheel(
                            key: ValueKey('range_month_$_activeSlot'),
                            controller: _monthController,
                            moduloCount: 12,
                            currentSelectedValue: _tempMonth - 1,
                            labelBuilder: (val) => _months[val],
                            colors: colors,
                            onSelectedItemChanged: (index) {
                              setState(() {
                                final val = ((index % 12) + 12) % 12;
                                _tempMonth = val + 1;
                              });
                              _syncCurrentSlotDate();
                            },
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: _buildInfiniteWheel(
                            key: ValueKey(
                              'range_day_${_activeSlot}_$_currentDaysCount',
                            ),
                            controller: _dayController,
                            moduloCount: _currentDaysCount,
                            currentSelectedValue: _tempDay - 1,
                            labelBuilder: (val) => "${val + 1}",
                            colors: colors,
                            onSelectedItemChanged: (index) {
                              setState(() {
                                final val =
                                    ((index % _currentDaysCount) +
                                        _currentDaysCount) %
                                    _currentDaysCount;
                                _tempDay = val + 1;
                              });
                              _syncCurrentSlotDate();
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Center(
                child: SizedBox(
                  width: 140,
                  height: 38,
                  child: TactileWrapper(
                    enableHaptics: true,
                    onTap: () {
                      Navigator.pop(
                        context,
                        DateRangeWheelResult(
                          startDate: _date1,
                          endDate: _date2,
                        ),
                      );
                    },
                    builder: (context, isActive) => AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      curve: Curves.easeInOut,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isActive ? colors.heroLight : colors.hero,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        widget.confirmLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
  }
}