import 'package:expilio_v2/screens/profile/help_feedback_screen.dart';
import 'package:expilio_v2/screens/profile/privacy_policy_screen.dart';
import 'package:expilio_v2/screens/profile/terms_conditions_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../constants/app_colors.dart';
import '../../database/database_helper.dart';
import '../../services/auth_service.dart';
import '../../services/sync_service.dart';
import '../../services/attachment_service.dart';
import '../auth_screen.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'dart:math' as math;
import '../../services/preference_service.dart';
import '../../widgets/app_alert_dialog.dart';
import '../../constants/currency_constants.dart';
// Import at top:
import '../../services/export_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../constants/avatar_constants.dart';
import 'dart:async';
import 'package:local_auth/local_auth.dart';
import '../../services/notification_service.dart';
import '../connect_user_screen.dart';
import '../invoice_gallery_screen.dart';
import '../subscription_screen.dart';

import '../../services/subscription_service.dart';
import '../../widgets/tactile_wrapper.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final AuthService _authService = AuthService();
  // Identity & Account (Loaded dynamically)
  String userFullName = "User";
  String userEmail = "";
  String userPhone = "";
  String accountId = "---";
  String planTier = "Free";
  String? photoUrl;
  int? userAvatarId;
  bool _isPickerOpen = false;
  // Preferences & App Experience
  String baseCurrency = CurrencyConstants.supportedCurrencies.first;
  String selectedTheme = "System Default";
  bool isBiometricEnabled = true;
  bool isDailyReminderEnabled = false;
  TimeOfDay reminderTime = const TimeOfDay(hour: 21, minute: 0);
  // Sync & Storage
  double storageUsedMB = 42.5;
  double storageLimitMB = 500.0;
  int aiCreditsUsed = 56; // <-- ADD THIS
  int aiCreditsLimit = 10000; // <-- ADD THIS
  String lastSyncedText = "Just now";
  bool isSyncing = false;
  bool _isDeleting = false;
  bool syncWifiOnly = true;
  bool _isInitialLoadDone = false;
  TimePickerEntryMode _timeEntryMode = TimePickerEntryMode.dial;

  @override
  void initState() {
    super.initState();
    _loadUserProfile();
    AttachmentService.onAttachmentsChanged.addListener(_onAttachmentsChanged);
    SyncService.onDataChanged.addListener(_onDataChanged);
    SubscriptionService.instance.activePlanNotifier.addListener(
      _onPlanChanged,
    ); // <-- ADD THIS
  }

  @override
  void dispose() {
    AttachmentService.onAttachmentsChanged.removeListener(
      _onAttachmentsChanged,
    );
    SyncService.onDataChanged.removeListener(_onDataChanged);
    SubscriptionService.instance.activePlanNotifier.removeListener(
      _onPlanChanged,
    ); // <-- ADD THIS
    super.dispose();
  }

  void _onPlanChanged() {
    if (mounted) {
      _loadUserProfile();
    }
  }

  void _onAttachmentsChanged() {
    // Reload profile/storage when attachments are added, deleted, or cleared
    _loadUserProfile();
  }

  void _onDataChanged() {
    // Reload profile, storage, and AI credits when background sync or AI usage updates SQLite
    if (mounted) {
      _loadUserProfile();
    }
  }

  void _selectField(TextEditingController controller) {
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
  }

  String _formatSyncTime(DateTime dt) {
    final now = DateTime.now();
    final isToday =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    // Format hour & minute (12-hour format)
    final hourOfPeriod = dt.hour == 0
        ? 12
        : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final minute = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    final timeString = '$hourOfPeriod:$minute $period';
    if (isToday) {
      return timeString; // e.g. "5:15 PM"
    } else {
      // e.g. "Oct 2, 5:15 PM"
      const months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      return '${months[dt.month - 1]} ${dt.day}, $timeString';
    }
  }

  String _formatCurrencyLabel(String code) {
    final symbol = CurrencyConstants.getSymbol(code);
    return symbol.isNotEmpty ? '$code ($symbol)' : code;
  }

  Future<void> _loadUserProfile() async {
    // 1. Load saved preferences from SharedPreferences
    final savedTheme = await PreferencesService.getTheme();
    final savedSyncWifi = await PreferencesService.getSyncWifiOnly();
    final savedReminderEnabled =
        await PreferencesService.getDailyReminderEnabled();
    final savedReminderTime = await PreferencesService.getReminderTime();

    // 2. Load saved sync timestamp & format it
    final savedSyncTimestamp = await PreferencesService.getLastSyncedAt();
    final formattedSync = savedSyncTimestamp != null
        ? _formatSyncTime(
            DateTime.fromMillisecondsSinceEpoch(savedSyncTimestamp),
          )
        : "Never";

    // 3. Recalculate actual attachment storage directly from SQLite (works online & offline)
    final computedStorageMB = await AttachmentService()
        .recalculateAndPersistStorageUsed();

    // 4. Try local SQLite session first (instant & offline)
    final localSession = await DatabaseHelper.instance.getActiveUserSession();

    // 5. Check live Firebase Auth as fallback/enhancement
    final firebaseUser = FirebaseAuth.instance.currentUser;
    final savedCurrency = await PreferencesService.getBaseCurrency();
    final cleanCurrency = savedCurrency.isNotEmpty
        ? savedCurrency.split(' ').first.trim()
        : CurrencyConstants.supportedCurrencies.first;
    final savedBiometrics = await PreferencesService.getBiometricEnabled();

    if (!mounted) return;

    setState(() {
      baseCurrency = cleanCurrency;
      isBiometricEnabled = savedBiometrics;
      selectedTheme = savedTheme;
      syncWifiOnly = savedSyncWifi;
      isDailyReminderEnabled = savedReminderEnabled;
      reminderTime = savedReminderTime;
      lastSyncedText = formattedSync;
      userEmail = localSession?['email'] ?? firebaseUser?.email ?? "No Email";
      userFullName =
          localSession?['display_name'] ??
          firebaseUser?.displayName ??
          (userEmail.contains('@') ? userEmail.split('@').first : "User");
      photoUrl = localSession?['photo_url'] ?? firebaseUser?.photoURL;
      userAvatarId = (localSession?['avatar_id'] as int?) ?? 1;
      planTier =
          (localSession?['plan'] as String?) ??
          SubscriptionService.instance.activePlanNotifier.value;

      storageUsedMB = computedStorageMB;
      if (localSession != null) {
        storageLimitMB =
            (localSession['storage_limit_mb'] as num?)?.toDouble() ?? 500.0;
        aiCreditsUsed = (localSession['ai_credits_used'] as num?)?.toInt() ?? 0;
        aiCreditsLimit =
            (localSession['ai_credits_limit'] as num?)?.toInt() ?? 10000;
      } else {
        storageLimitMB = 500.0;
        aiCreditsUsed = 0;
        aiCreditsLimit = 10000;
      }

      final rawUid = localSession?['id'] ?? firebaseUser?.uid ?? "";
      accountId = rawUid.isNotEmpty
          ? (rawUid.length > 8
                ? "EXP-${rawUid.substring(0, 8).toUpperCase()}"
                : "EXP-$rawUid")
          : "EXP-LOCAL";

      _isInitialLoadDone = true;
    });
  }

  Future<void> _handleSignOut() async {
    final confirm = await AppAlertDialog.show(
      context,
      title: "Sign Out",
      message:
          "Are you sure you want to sign out? Your offline data will remain on this device.",
      confirmText: "Sign Out",
      cancelText: "Cancel",
      isDestructive: true,
    );
    if (confirm != true) return;
    // 1. Pop any modal dialogs or sub-screens if needed so you're on the root route
    Navigator.of(context).popUntil((route) => route.isFirst);
    // 2. Sign out - StreamBuilder will automatically swap MainScreen for AuthScreen
    await _authService.signOut();
  }

Future<void> _handleDeleteAccount() async {
    if (_isDeleting) return;

    final bool hasPaidPlan = planTier.toLowerCase() != 'free';
    final confirm = await AppAlertDialog.show(
      context,
      title: "Delete Account & Data?",
      message: hasPaidPlan
          ? "This will permanently delete your account, local records, and synced backups. Note: Deleting your account does not cancel an active App Store or Google Play subscription—manage it in your store settings to stop future renewals."
          : "This will permanently delete your account, local records, and synced backups. This action cannot be undone.",
      confirmText: "Delete Account",
      cancelText: "Cancel",
      isDestructive: true,
    );
    if (confirm != true) return;

    setState(() => _isDeleting = true);

    try {
      final user = FirebaseAuth.instance.currentUser;

      // 1. Stop background sync so it doesn't push/pull while deleting
      await SyncService().stopAndReset();

      if (user != null) {
        // 2. Delete remote SQL records + R2 bucket files while still authenticated
        await SyncService().deleteAccountData(user.uid);

        // 3. Reset RevenueCat user session
        await SubscriptionService.instance.logOutUser();

        // 4. Delete Firebase Auth user
        await user.delete();
      }

      // 5. Clear cached attachment image/PDF files from device storage
      await AttachmentService().clearAllLocalFiles();

      // 6. Delete the entire local SQLite database file
      await DatabaseHelper.instance.deleteEntireDatabase();

      // 7. Clear all preferences / stored settings
      await PreferencesService.clearAll();

      // 8. Navigate to login / auth screen
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthScreen()),
        (route) => false,
      );
    } on FirebaseAuthException catch (e) {
      debugPrint(
        '❌ [DELETE-UI] FirebaseAuthException code: ${e.code}, message: ${e.message}',
      );
      if (e.code == 'user-not-found') {
        await AttachmentService().clearAllLocalFiles();
        await DatabaseHelper.instance.deleteEntireDatabase();
        await PreferencesService.clearAll();

        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AuthScreen()),
          (route) => false,
        );
        return;
      }

      if (!mounted) return;
      setState(() => _isDeleting = false);
      if (e.code == 'requires-recent-login') {
        context.showSnackBar(
          "For security, please sign out and sign back in before deleting your account.",
          type: SnackBarType.error,
        );
      } else {
        context.showSnackBar(
          e.message ?? "Failed to delete account.",
          type: SnackBarType.error,
        );
      }
    } catch (e, stack) {
      debugPrint('❌ [DELETE-UI] Unexpected error: $e\n$stack');
      if (!mounted) return;
      setState(() => _isDeleting = false);
      context.showSnackBar(
        "An error occurred while deleting your account.",
        type: SnackBarType.error,
      );
    }
  }

  Future<void> _selectReminderTime(BuildContext context) async {
    final colors = context.colors;
    int hour = reminderTime.hourOfPeriod == 0 ? 12 : reminderTime.hourOfPeriod;
    int minute = reminderTime.minute;
    DayPeriod period = reminderTime.period;
    bool isDialMode = true;
    bool selectingHour = true;
    final TextEditingController hourController = TextEditingController(
      text: hour.toString().padLeft(2, '0'),
    );
    final TextEditingController minuteController = TextEditingController(
      text: minute.toString().padLeft(2, '0'),
    );
    final picked = await showDialog<TimeOfDay>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            return Dialog(
              backgroundColor: colors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 24,
              ),
              child: Container(
                width: 320,
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Select time",
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Digits & AM/PM Row
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Hour Display / Input
                        GestureDetector(
                          onTap: () => setModal(() => selectingHour = true),
                          child: Container(
                            width: 68,
                            height: 64,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selectingHour
                                  ? colors.hero
                                  : colors.cardLight,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: selectingHour
                                    ? colors.hero
                                    : colors.hero.withValues(alpha: 0),
                                width: 1.5,
                              ),
                            ),
                            child: isDialMode
                                ? Text(
                                    hour.toString().padLeft(2, '0'),
                                    style: TextStyle(
                                      color: selectingHour
                                          ? colors.textClock
                                          : colors.textSecondary,
                                      fontSize: 32,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  )
                                : TextField(
                                    controller: hourController,
                                    keyboardType: TextInputType.number,
                                    textAlign: TextAlign.center,
                                    cursorColor: selectingHour
                                        ? colors.textClock
                                        : colors.hero,
                                    onTap: () {
                                      setModal(() => selectingHour = true);
                                      _selectField(
                                        hourController,
                                      ); // Auto-selects so you don't need backspace
                                    },
                                    style: TextStyle(
                                      color: selectingHour
                                          ? colors.textClock
                                          : colors.textSecondary,
                                      fontSize: 32,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    decoration: const InputDecoration(
                                      border: InputBorder.none,
                                      isDense: true,
                                    ),
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      _ClampingRangeFormatter(min: 1, max: 12),
                                    ],
                                    onChanged: (val) {
                                      final p = int.tryParse(val);
                                      if (p != null && p >= 1 && p <= 12) {
                                        hour = p;
                                      }
                                    },
                                  ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            ":",
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        // Minute Display / Input
                        GestureDetector(
                          onTap: () => setModal(() => selectingHour = false),
                          child: Container(
                            width: 68,
                            height: 64,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: !selectingHour
                                  ? colors.hero
                                  : colors.cardLight,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: !selectingHour
                                    ? colors.hero
                                    : colors.hero.withValues(alpha: 0),
                                width: 1.5,
                              ),
                            ),
                            child: isDialMode
                                ? Text(
                                    minute.toString().padLeft(2, '0'),
                                    style: TextStyle(
                                      color: !selectingHour
                                          ? colors.textClock
                                          : colors.textSecondary,
                                      fontSize: 32,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  )
                                : TextField(
                                    controller: minuteController,
                                    keyboardType: TextInputType.number,
                                    textAlign: TextAlign.center,
                                    cursorColor: !selectingHour
                                        ? colors.textClock
                                        : colors.hero,
                                    onTap: () {
                                      setModal(() => selectingHour = false);
                                      _selectField(
                                        minuteController,
                                      ); // Auto-selects so you don't need backspace
                                    },
                                    style: TextStyle(
                                      color: !selectingHour
                                          ? colors.textClock
                                          : colors.textSecondary,
                                      fontSize: 32,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    decoration: const InputDecoration(
                                      border: InputBorder.none,
                                      isDense: true,
                                    ),
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      _ClampingRangeFormatter(min: 0, max: 59),
                                    ],
                                    onChanged: (val) {
                                      final p = int.tryParse(val);
                                      if (p != null && p >= 0 && p <= 59) {
                                        minute = p;
                                      }
                                    },
                                  ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        // AM / PM Column
                        Column(
                          children: [
                            GestureDetector(
                              onTap: () =>
                                  setModal(() => period = DayPeriod.am),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: period == DayPeriod.am
                                      ? colors.hero
                                      : colors.cardLight,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  "AM",
                                  style: TextStyle(
                                    color: period == DayPeriod.am
                                        ? colors.textClock
                                        : colors.textSecondary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            GestureDetector(
                              onTap: () =>
                                  setModal(() => period = DayPeriod.pm),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: period == DayPeriod.pm
                                      ? colors.hero
                                      : colors.cardLight,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  "PM",
                                  style: TextStyle(
                                    color: period == DayPeriod.pm
                                        ? colors.textClock
                                        : colors.textSecondary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    // Dial View (interactive circular clock face)
                    if (isDialMode) ...[
                      Center(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            const double dialSize = 220;
                            final double center = dialSize / 2;
                            final double radius = center - 24;
                            final int currentValue = selectingHour
                                ? hour
                                : minute;
                            final double currentAngle = selectingHour
                                ? (hour % 12) * (2 * math.pi / 12) -
                                      (math.pi / 2)
                                : minute * (2 * math.pi / 60) - (math.pi / 2);
                            void updateFromPosition(Offset localPos) {
                              final dx = localPos.dx - center;
                              final dy = localPos.dy - center;
                              double angle = math.atan2(dy, dx) + (math.pi / 2);
                              if (angle < 0) angle += 2 * math.pi;
                              if (selectingHour) {
                                int h = (angle / (2 * math.pi / 12)).round();
                                if (h == 0) h = 12;
                                setModal(() {
                                  hour = h;
                                  hourController.text = h.toString().padLeft(
                                    2,
                                    '0',
                                  );
                                });
                              } else {
                                int m = (angle / (2 * math.pi / 60)).round();
                                if (m == 60) m = 0;
                                setModal(() {
                                  minute = m;
                                  minuteController.text = m.toString().padLeft(
                                    2,
                                    '0',
                                  );
                                });
                              }
                            }

                            return GestureDetector(
                              onPanUpdate: (d) =>
                                  updateFromPosition(d.localPosition),
                              onTapDown: (d) =>
                                  updateFromPosition(d.localPosition),
                              child: Container(
                                width: dialSize,
                                height: dialSize,
                                decoration: BoxDecoration(
                                  color: colors.cardLight,
                                  shape: BoxShape.circle,
                                ),
                                child: Stack(
                                  children: [
                                    // Pointer Hand & Selected Circle Indicator
                                    CustomPaint(
                                      size: const Size(dialSize, dialSize),
                                      painter: _ClockHandPainter(
                                        center: Offset(center, center),
                                        angle: currentAngle,
                                        radius: radius,
                                        handColor: colors.hero,
                                      ),
                                    ),
                                    // Dial Numbers
                                    ...List.generate(12, (index) {
                                      final int numVal = selectingHour
                                          ? (index == 0 ? 12 : index)
                                          : index * 5;
                                      final double itemAngle =
                                          (index * (2 * math.pi / 12)) -
                                          (math.pi / 2);
                                      final double x =
                                          center +
                                          radius * math.cos(itemAngle) -
                                          14;
                                      final double y =
                                          center +
                                          radius * math.sin(itemAngle) -
                                          14;
                                      final bool isSelected = selectingHour
                                          ? (hour % 12 == (numVal % 12))
                                          : (minute ~/ 5 == index);
                                      return Positioned(
                                        left: x,
                                        top: y,
                                        child: SizedBox(
                                          width: 28,
                                          height: 28,
                                          child: Center(
                                            child: Text(
                                              selectingHour
                                                  ? "$numVal"
                                                  : numVal.toString().padLeft(
                                                      2,
                                                      '0',
                                                    ),
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                                color: isSelected
                                                    ? colors.hero
                                                    : colors.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    // Action Row: Custom SVG button on left, Cancel / OK on right
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Toggle Icon Button
                        TactileWrapper(
                          onTap: () {
                            setModal(() {
                              isDialMode = !isDialMode;
                              hourController.text = hour.toString().padLeft(
                                2,
                                '0',
                              );
                              minuteController.text = minute.toString().padLeft(
                                2,
                                '0',
                              );
                            });
                          },
                          builder: (context, isActive) => AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? colors.cardLight
                                  : colors.cardLight.withValues(alpha: 0),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: SvgPicture.asset(
                              isDialMode
                                  ? 'assets/icons/components/keyboard.svg'
                                  : 'assets/icons/components/clock.svg',
                              width: 20,
                              height: 20,
                              colorFilter: ColorFilter.mode(
                                colors.textPrimary,
                                BlendMode.srcIn,
                              ),
                            ),
                          ),
                        ),
                        // Cancel & OK Buttons
                        Row(
                          children: [
                            // Cancel Button
                            TactileWrapper(
                              onTap: () => Navigator.pop(dialogCtx),
                              builder: (context, isActive) => AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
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
                                    fontWeight: FontWeight.w500,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            // OK Button
                            TactileWrapper(
                              onTap: () {
                                int finalHour = hour % 12;
                                if (period == DayPeriod.pm) {
                                  finalHour += 12;
                                }
                                Navigator.pop(
                                  dialogCtx,
                                  TimeOfDay(hour: finalHour, minute: minute),
                                );
                              },
                              builder: (context, isActive) => AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: isActive
                                      ? colors.heroBackground
                                      : colors.heroBackground.withValues(
                                          alpha: 0,
                                        ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  "OK",
                                  style: TextStyle(
                                    color: colors.hero,
                                    fontWeight: FontWeight.w500,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (picked != null && picked != reminderTime) {
      setState(() => reminderTime = picked);
      await PreferencesService.saveReminderTime(picked.hour, picked.minute);

      // If reminders are currently toggled ON, reschedule with the new time
      if (isDailyReminderEnabled) {
        await NotificationService.instance.scheduleDailyReminder(time: picked);
      }

      if (!mounted) return;
      context.showSnackBar(
        "Reminder set for ${picked.format(context)}",
        type: SnackBarType.success,
      );
    }
  }

  Future<void> _triggerManualSync() async {
    if (isSyncing) return;
    setState(() => isSyncing = true);
    try {
      final result = await SyncService().processSyncQueue(force: true);
      if (!mounted) return;
      final bool isSuccess = result['success'] == true;
      if (isSuccess) {
        final now = DateTime.now();
        setState(() {
          lastSyncedText = _formatSyncTime(now);
        });
        await _loadUserProfile();
      }
      if (!mounted) return;
      context.showSnackBar(
        result['message'] as String? ?? "Sync process finished.",
        type: isSuccess ? SnackBarType.success : SnackBarType.info,
      );
    } catch (_) {
      if (mounted) {
        context.showSnackBar(
          "Failed to complete sync.",
          type: SnackBarType.error,
        );
      }
    } finally {
      if (mounted) setState(() => isSyncing = false);
    }
  }

  void _openSelectionSheet({
    required String title,
    required List<String> options,
    required String currentValue,
    required ValueChanged<String> onSelected,
  }) {
    final colors = context.colors;
    showModalBottomSheet(
      context: context,
      isScrollControlled:
          true, // 👈 1. Allows bottom sheet to expand up to its height constraint
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              color: colors.card,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.textSecondary.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  title,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                // 👈 2. Makes list scrollable and caps height to 45% of the screen
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.45,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    physics: const ClampingScrollPhysics(),
                    itemCount: options.length,
                    itemBuilder: (context, index) {
                      final option = options[index];
                      final isSelected = currentValue == option;
                      return InkWell(
                        onTap: () {
                          onSelected(option);
                          Navigator.pop(ctx);
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 10,
                            horizontal: 4,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                option,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: colors.textPrimary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              if (isSelected)
                                Icon(
                                  Icons.check,
                                  color: colors.textPrimary,
                                  size: 18,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return PopScope(
      canPop: !_isDeleting,
      child: Scaffold(
        backgroundColor: colors.background,
        body: SafeArea(
          child: Stack(
            children: [
              AbsorbPointer(
                absorbing: _isDeleting,
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.only(top: 15, bottom: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Main Body Content
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildProfileCard(),
                            const SizedBox(height: 20),
                            // Card 1: Preferences
                            _buildSectionHeader("Preferences"),
                            _buildCardContainer([
                              _buildSettingTile(
                                keyId: "connect_user",
                                svgAsset: "assets/icons/components/show_qr.svg",
                                title: "Connect User & Share Code",
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: () async {
                                  final connected = await Navigator.of(
                                    context,
                                  ).push<bool>(
                                    MaterialPageRoute(
                                      builder: (_) => const ConnectUserScreen(),
                                    ),
                                  );
                                  if (connected == true) {
                                    SyncService.onDataChanged.value++;
                                  }
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "subscription",
                                svgAsset: "assets/profile/crown.svg",
                                title: "Subscription & Plan",
                                trailingText: planTier,
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: () async {
                                  final updatedPlan = await Navigator.of(
                                    context,
                                  ).push<String>(
                                    MaterialPageRoute(
                                      builder: (_) => SubscriptionScreen(
                                        currentPlan: planTier,
                                      ),
                                    ),
                                  );
                                  if (updatedPlan != null && mounted) {
                                    setState(() => planTier = updatedPlan);
                                  }
                                  _loadUserProfile();
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "currency",
                                svgAsset: "assets/profile/currency.svg",
                                title: "Base Currency",
                                trailingText: _formatCurrencyLabel(baseCurrency),
                                onTap: () {
                                  _openSelectionSheet(
                                    title: "Select Base Currency",
                                    options: CurrencyConstants
                                        .supportedCurrencies
                                        .map((code) => _formatCurrencyLabel(code))
                                        .toList(),
                                    currentValue: _formatCurrencyLabel(
                                      baseCurrency,
                                    ),
                                    onSelected: (val) async {
                                      final code = val.split(' ').first.trim();
                                      setState(() => baseCurrency = code);
                                      await PreferencesService.setBaseCurrency(
                                        code,
                                      );
                                      // 🔔 Notify all screens (Insights, Transactions, etc.) to reload currency
                                      SyncService.onDataChanged
                                          .notifyListeners();
                                    },
                                  );
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "theme",
                                svgAsset: "assets/profile/theme.svg",
                                title: "App Theme",
                                trailingText: selectedTheme,
                                onTap: () {
                                  _openSelectionSheet(
                                    title: "Select App Theme",
                                    options: [
                                      "System Default",
                                      "Light",
                                      "Dark",
                                    ],
                                    currentValue: selectedTheme,
                                    onSelected: (val) async {
                                      setState(() => selectedTheme = val);
                                      // 1. Persist to device storage
                                      await PreferencesService.saveTheme(val);
                                      // 2. Broadcast change to appThemeNotifier so the whole app updates
                                      switch (val) {
                                        case 'Light':
                                          appThemeNotifier.value =
                                              ThemeMode.light;
                                          break;
                                        case 'Dark':
                                          appThemeNotifier.value =
                                              ThemeMode.dark;
                                          break;
                                        default:
                                          appThemeNotifier.value =
                                              ThemeMode.system;
                                          break;
                                      }
                                    },
                                  );
                                },
                              ),
                            ]),
                            const SizedBox(height: 20),
                            // Card 2: Cloud Sync & Storage
                            _buildSectionHeader("Sync & Storage"),
                            _buildCardContainer([
                              _buildStorageProgressTile(),
                              _buildDivider(),
                              _buildAiCreditsProgressTile(),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "invoice_gallery",
                                svgAsset: "assets/icons/bottom/invoice.svg",
                                title: "Invoice & Receipt Gallery",
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const InvoiceGalleryScreen(),
                                    ),
                                  );
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "cloud_sync",
                                svgAsset: "assets/profile/sync.svg",
                                title: "Cloud Database Sync",
                                trailingText: lastSyncedText,
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: isSyncing ? null : _triggerManualSync,
                              ),
                              _buildDivider(),
                              _buildSwitchTile(
                                svgAsset: "assets/profile/wifi.svg",
                                title: "Sync Attachments Over Wi-Fi Only",
                                subtitle: "Receipts & PDFs pause on cellular data",
                                value: syncWifiOnly,
                                onChanged: (val) async {
                                  setState(() => syncWifiOnly = val);
                                  await PreferencesService.setSyncWifiOnly(
                                    val,
                                  );
                                  if (!val) {
                                    unawaited(SyncService().processSyncQueue());
                                  }
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "clear_cache",
                                svgAsset: "assets/profile/cache.svg",
                                title: "Clear Local Image Cache",
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: () async {
                                  final confirm = await AppAlertDialog.show(
                                    context,
                                    title: "Clear Image Cache",
                                    message:
                                        "This will delete locally cached thumbnails and preview images. Backed-up files will automatically reload from the cloud when needed.",
                                    confirmText: "Clear Cache",
                                    cancelText: "Cancel",
                                    isDestructive: true,
                                  );
                                  if (confirm != true) return;

                                  await AttachmentService()
                                      .clearImageCacheOnly();
                                  if (!mounted) return;
                                  context.showSnackBar(
                                    "Local image cache and temporary files cleared.",
                                    type: SnackBarType.success,
                                  );
                                },
                              ),
                            ]),
                            const SizedBox(height: 20),
                            // Card 3: Security & Data Management
                            _buildSectionHeader("Security & Data"),
                            _buildCardContainer([
                              _buildSwitchTile(
                                svgAsset: "assets/profile/fingerprint.svg",
                                title: "App Lock",
                                subtitle:
                                    "Protect app with biometrics or screen lock",
                                value: isBiometricEnabled,
                                onChanged: (val) => _handleAppLockToggle(val),
                              ),
                              _buildDivider(),
                              _buildSwitchTile(
                                svgAsset: "assets/profile/notification.svg",
                                title: "Daily Expense Reminder",
                                subtitle: isDailyReminderEnabled
                                    ? "Remind at ${reminderTime.format(context)} (Tap to edit)"
                                    : null,
                                onSubtitleTap: isDailyReminderEnabled
                                    ? () => _selectReminderTime(context)
                                    : null,
                                value: isDailyReminderEnabled,
                                onChanged: (val) async {
                                  if (val) {
                                    // 1. Request notifications and exact alarm permissions
                                    final bool granted =
                                        await NotificationService.instance
                                            .requestPermissions();

                                    if (!granted) {
                                      if (!mounted) return;
                                      setState(
                                        () => isDailyReminderEnabled = false,
                                      );
                                      await PreferencesService
                                          .setDailyReminderEnabled(false);
                                      context.showSnackBar(
                                        "Enable notifications or allow them before turning this on.",
                                        type: SnackBarType.error,
                                      );
                                      return;
                                    }

                                    // 2. Schedule recurring reminder
                                    await NotificationService.instance
                                        .scheduleDailyReminder(
                                          time: reminderTime,
                                        );

                                    setState(
                                      () => isDailyReminderEnabled = true,
                                    );
                                    await PreferencesService
                                        .setDailyReminderEnabled(true);

                                    if (mounted) {
                                      context.showSnackBar(
                                        "Daily reminder scheduled for ${reminderTime.format(context)}.",
                                        type: SnackBarType.success,
                                      );
                                    }
                                  } else {
                                    // 3. Cancel scheduled reminder
                                    await NotificationService.instance
                                        .cancelDailyReminder();

                                    setState(
                                      () => isDailyReminderEnabled = false,
                                    );
                                    await PreferencesService
                                        .setDailyReminderEnabled(false);

                                    if (mounted) {
                                      context.showSnackBar(
                                        "Daily reminder turned off.",
                                        type: SnackBarType.info,
                                      );
                                    }
                                  }
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "export_csv",
                                svgAsset: "assets/profile/export.svg",
                                title: "Export to CSV (Spreadsheet)",
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: _handleExportCsv,
                              ),
                              _buildDivider(),
                              // Dedicated Danger Tile
                              _buildDangerSettingTile(
                                keyId: "delete_account",
                                svgAsset: "assets/icons/components/trash.svg",
                                title: "Delete Account & Data",
                                onTap: _handleDeleteAccount,
                              ),
                            ]),
                            const SizedBox(height: 20),
                            // Card 4: Support & Legal
                            _buildSectionHeader("Support & About"),
                            _buildCardContainer([
                              _buildSettingTile(
                                keyId: "feedback",
                                svgAsset: "assets/profile/help.svg",
                                title: "Help & Feedback",
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => HelpFeedbackScreen(
                                        accountId: accountId,
                                        planTier: planTier,
                                      ),
                                    ),
                                  );
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "privacy",
                                svgAsset: "assets/profile/privacy.svg",
                                title: "Privacy Policy",
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => const PrivacyPolicyScreen(),
                                    ),
                                  );
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "terms",
                                svgAsset: "assets/profile/terms.svg",
                                title: "Terms & Conditions",
                                trailingIcon: Icons.chevron_right_rounded,
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const TermsConditionsScreen(),
                                    ),
                                  );
                                },
                              ),
                              _buildDivider(),
                              _buildSettingTile(
                                keyId: "version",
                                svgAsset: "assets/profile/version.svg",
                                title: "App Version",
                                trailingText: "v1.0.4 (24)",
                                onTap: null,
                              ),
                            ]),
                            const SizedBox(height: 28),
                            _buildDestructiveActions(),
                            const SizedBox(height: 24),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_isDeleting) _buildDeletingOverlay(),
            ],
          ),
        ),
      ),
    );
  }
  // --- Components & Builders ---
  // Reusable SVG button matching your back button style
  Widget _buildModeIconButton({
    required String assetPath,
    required VoidCallback onTap,
    required bool isHovered,
    required ValueChanged<bool> onHoverChanged,
    required BuildContext context,
  }) {
    final colors = context.colors;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHoverChanged(true),
      onExit: (_) => onHoverChanged(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: isHovered
                ? colors.cardLight
                : colors.cardLight.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(999),
          ),
          child: SvgPicture.asset(
            assetPath,
            width: 20,
            height: 20,
            colorFilter: ColorFilter.mode(colors.textPrimary, BlendMode.srcIn),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileCard() {
    final colors = context.colors;
    return Stack(
      children: [
        // 1. User Info & Expandable Selector
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              // Constrain ONLY the top row so text doesn't collide with the close button
              padding: const EdgeInsets.only(right: 40),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Avatar with Edit Badge Toggle
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _isPickerOpen = !_isPickerOpen);
                    },
                    child: Stack(
                      children: [
                        Container(
                          width: 58,
                          height: 58,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: colors.cardLight,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _isPickerOpen
                                  ? colors.hero
                                  : colors.cardLight.withValues(alpha: 0.8),
                              width: _isPickerOpen ? 2.5 : 1.5,
                            ),
                          ),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: AppAvatar(
                              avatarIndex:
                                  (userAvatarId != null && userAvatarId! > 0)
                                  ? userAvatarId
                                  : 1,
                              fallbackName: userFullName,
                              size: 44,
                              isGroup: false,
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: Container(
                            width: 20,
                            height: 20,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: colors.hero,
                              shape: BoxShape.circle,
                            ),
                            child: _isPickerOpen
                                ? const Icon(
                                    Icons.close_rounded,
                                    size: 11,
                                    color: Colors.white,
                                  )
                                : SvgPicture.asset(
                                    'assets/icons/components/edit.svg',
                                    width: 11,
                                    height: 11,
                                    colorFilter: const ColorFilter.mode(
                                      Colors.white,
                                      BlendMode.srcIn,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  // Name & Email Column
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _showEditNameDialog,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        userFullName,
                                        style: TextStyle(
                                          color: colors.textPrimary,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    SvgPicture.asset(
                                      'assets/icons/components/edit.svg',
                                      width: 14,
                                      height: 14,
                                      colorFilter: ColorFilter.mode(
                                        colors.textSecondary.withValues(
                                          alpha: 0.7,
                                        ),
                                        BlendMode.srcIn,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          userEmail,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (userPhone.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            userPhone,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Expanding Carousel Slider now gets full symmetrical width matching EditContactScreen
            AnimatedSize(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeInOut,
              child: _isPickerOpen
                  ? _buildInlineAvatarSelector()
                  : const SizedBox.shrink(),
            ),
          ],
        ),
        // 2. Close Button (Top-Right)
        Positioned(
          top: 0,
          right: 0,
          child: TactileWrapper(
            onTap: () => Navigator.pop(context),
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isActive
                    ? colors.cardLight
                    : colors.cardLight.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(999),
              ),
              child: SvgPicture.asset(
                'assets/icons/components/close.svg',
                width: 20,
                height: 20,
                colorFilter: ColorFilter.mode(
                  colors.textPrimary,
                  BlendMode.srcIn,
                ),
              ),
            ),
          ),
        ),
     
      ],
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          color: context.colors.textSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  Widget _buildCardContainer(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(children: children),
    );
  }

  Widget _buildDivider() {
    return Divider(
      height: 1,
      thickness: 1,
      color: context.colors.cardLight.withValues(alpha: 0.6),
      indent: 16,
      endIndent: 16,
    );
  }

  Widget _buildDangerSettingTile({
    required String keyId,
    required String svgAsset,
    required String title,
    required VoidCallback onTap,
  }) {
    final colors = context.colors;

    return TactileWrapper(
      enableHaptics: true,
      onTap: onTap,
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: isActive
              ? colors.redLight
              : colors.redLight.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            SvgPicture.asset(
              svgAsset,
              width: 20,
              height: 20,
              colorFilter: ColorFilter.mode(colors.red, BlendMode.srcIn),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: colors.red,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: colors.red),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingTile({
    required String keyId,
    required String svgAsset,
    required String title,
    String? trailingText,
    IconData? trailingIcon,
    VoidCallback? onTap,
  }) {
    final colors = context.colors;

    return TactileWrapper(
      onTap: onTap,
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: isActive
              ? colors.cardLight.withValues(alpha: 0.5)
              : colors.cardLight.withValues(alpha: 0.0),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            SvgPicture.asset(
              svgAsset,
              width: 20,
              height: 20,
              colorFilter: ColorFilter.mode(
                colors.textPrimary,
                BlendMode.srcIn,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (trailingText != null) ...[
              Text(
                trailingText,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 4),
            ],
            if (trailingIcon != null)
              Icon(trailingIcon, size: 18, color: colors.textSecondary),
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchTile({
    required String svgAsset,
    required String title,
    String? subtitle,
    VoidCallback? onSubtitleTap,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final colors = context.colors;
    final animationDuration = _isInitialLoadDone
        ? const Duration(milliseconds: 180)
        : Duration.zero;
    final switchColor = _isInitialLoadDone && value
        ? colors.hero
        : (!value ? colors.cardLight : colors.hero);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          SvgPicture.asset(
            svgAsset,
            width: 20,
            height: 20,
            colorFilter: ColorFilter.mode(colors.textPrimary, BlendMode.srcIn),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  GestureDetector(
                    onTap: onSubtitleTap,
                    behavior: HitTestBehavior.opaque,
                    child: Text(
                      subtitle,
                      style: TextStyle(
                        color: onSubtitleTap != null
                            ? colors.hero
                            : colors.textSecondary,
                        fontSize: 11,
                        fontWeight: onSubtitleTap != null
                            ? FontWeight.w400
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(!value),
              child: AnimatedContainer(
                duration: animationDuration,
                curve: Curves.easeInOut,
                width: 40,
                height: 24,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: switchColor,
                ),
                child: AnimatedAlign(
                  duration: animationDuration,
                  curve: Curves.easeInOut,
                  alignment: value
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: value ? colors.card : colors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStorageProgressTile() {
    final colors = context.colors;
    final bool isOverLimit = storageUsedMB > storageLimitMB;
    final progress = (storageUsedMB / storageLimitMB).clamp(0.0, 1.0);
    final activeColor = isOverLimit ? colors.red : colors.hero;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  SvgPicture.asset(
                    'assets/profile/attachment.svg',
                    width: 20,
                    height: 20,
                    colorFilter: ColorFilter.mode(
                      colors.textPrimary,
                      BlendMode.srcIn,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    "Cloud Attachments",
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              Text(
                "${storageUsedMB.toStringAsFixed(1)} MB / ${storageLimitMB.toStringAsFixed(0)} MB",
                style: TextStyle(
                  color: isOverLimit ? colors.red : colors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: colors.cardLight,
              valueColor: AlwaysStoppedAnimation<Color>(activeColor),
            ),
          ),
          if (isOverLimit) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: colors.redLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: colors.red,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "Storage limit exceeded. New cloud backups are paused—upgrade or free up space within 30 days to prevent automatic removal of oldest files.",
                      style: TextStyle(
                        color: colors.red,
                        fontSize: 11.5,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAiCreditsProgressTile() {
    final colors = context.colors;
    final progress = (aiCreditsUsed / aiCreditsLimit).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  SvgPicture.asset(
                    'assets/profile/coin.svg',
                    width: 20,
                    height: 20,
                    colorFilter: ColorFilter.mode(
                      colors.textPrimary,
                      BlendMode.srcIn,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    "AI Credits",
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              Text(
                "$aiCreditsUsed / $aiCreditsLimit",
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: colors.cardLight,
              valueColor: AlwaysStoppedAnimation<Color>(colors.hero),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncStatusTile() {
    final colors = context.colors;

    return TactileWrapper(
      enableHaptics: true,
      onTap: isSyncing ? null : _triggerManualSync,
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: isActive
              ? colors.cardLight.withValues(alpha: 0.5)
              : colors.cardLight.withValues(alpha: 0.0),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(Icons.sync_rounded, size: 20, color: colors.textPrimary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                "Cloud Database Sync",
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (isSyncing)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.hero),
                ),
              )
            else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    lastSyncedText,
                    style: TextStyle(
                      color: colors.hero,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.hero.withValues(alpha: 0.8),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDestructiveActions() {
    final colors = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Sign Out Button (fit to content width)
          TactileWrapper(
            enableHaptics: true,
            onTap: _handleSignOut,
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                color: isActive
                    ? colors.redLight
                    : colors.redLight.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.logout_rounded, size: 18, color: colors.red),
                  const SizedBox(width: 8),
                  Text(
                    "Sign Out",
                    style: TextStyle(
                      color: colors.red,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),

          /*const SizedBox(height: 8),
          // Delete Account & Wipe Data Button (fit to content width with hover)
          TactileWrapper(
            enableHaptics: true,
            onTap: _handleDeleteAccount,
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: isActive
                    ? colors.cardLight
                    : colors.cardLight.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                "Delete Account & Wipe Data",
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          */
        ],
      ),
    );
  }

  // Inside _ProfileScreenState:
  Future<void> _handleExportCsv() async {
    context.showSnackBar(
      "Preparing transaction export...",
      type: SnackBarType.info,
    );
    final transactions = await DatabaseHelper.instance.getTransactions();
    if (!mounted) return;
    if (transactions.isEmpty) {
      context.showSnackBar(
        "No transactions found to export.",
        type: SnackBarType.info,
      );
      return;
    }
    try {
      await ExportService.exportTransactionsToCsv(
        transactions: transactions,
        context: context,
      );
    } catch (e) {
      if (mounted) {
        context.showSnackBar(
          "Failed to generate export.",
          type: SnackBarType.error,
        );
      }
    }
  }

  Widget _buildInlineAvatarSelector() {
    final colors = context.colors;
    const double tileDiameter = 52.0;
    const double itemSpacing = 10.0;
    const double iconDisplaySize = 38.0;
    const double horizontalPadding = 20.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        const double itemStride = tileDiameter + itemSpacing;

        // Ensure 1-based selected ID (default to avatar 1 if null or 0)
        final currentAvatarId = (userAvatarId == null || userAvatarId! < 1)
            ? 1
            : userAvatarId!;

        // Total content width including padding and gaps
        final double totalContentWidth =
            (2 * horizontalPadding) +
            (AvatarConstants.totalIndividualAvatars * itemStride) -
            itemSpacing;

        // Maximum allowable scroll extent
        final double maxScrollExtent =
            (totalContentWidth - constraints.maxWidth).clamp(
              0.0,
              double.infinity,
            );

        // Target offset to center the active avatar
        final int scrollSlot = currentAvatarId - 1;
        final double targetOffset =
            horizontalPadding +
            (scrollSlot * itemStride) +
            (tileDiameter / 2) -
            (constraints.maxWidth / 2);

        // Clamp strictly between 0.0 (leftmost) and maxScrollExtent (rightmost)
        final double initialOffset = targetOffset.clamp(0.0, maxScrollExtent);

        final scrollController = ScrollController(
          initialScrollOffset: initialOffset,
        );

        return Container(
          margin: const EdgeInsets.only(top: 14, bottom: 4),
          height: 60,
          child: ListView.separated(
            controller: scrollController,
            scrollDirection: Axis.horizontal,
            physics: const ClampingScrollPhysics(), // Clamps boundary bouncing
            padding: const EdgeInsets.symmetric(horizontal: horizontalPadding),
            itemCount: AvatarConstants.totalIndividualAvatars,
            separatorBuilder: (_, __) => const SizedBox(width: itemSpacing),
            itemBuilder: (context, index) {
              final int avatarId = index + 1;
              final bool isSelected = userAvatarId == avatarId;

              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    userAvatarId = avatarId;
                    _isPickerOpen = false;
                  });
                  _saveProfileChanges(
                    newName: userFullName,
                    newAvatarId: avatarId,
                  );
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: tileDiameter,
                  height: tileDiameter,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.cardLight,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected
                          ? colors.hero
                          : colors.cardLight.withValues(alpha: 0.8),
                      width: isSelected ? 2.5 : 1.0,
                    ),
                  ),
                  child: SizedBox(
                    width: iconDisplaySize,
                    height: iconDisplaySize,
                    child: AppAvatar(
                      avatarIndex: avatarId,
                      fallbackName: userFullName,
                      size: iconDisplaySize,
                      isGroup: false,
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildDeletingOverlay() {
    final colors = context.colors;
    return Positioned.fill(
      child: ColoredBox(
        color: colors.background,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 44.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    minHeight: 6,
                    backgroundColor: colors.hero.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(colors.hero),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Deleting account & data...',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _saveProfileChanges({
    required String newName,
    int? newAvatarId,
  }) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty) return;
    final resolvedAvatarId = newAvatarId ?? userAvatarId;
    // 1. Optimistic UI update
    setState(() {
      userFullName = cleanName;
      if (newAvatarId != null) userAvatarId = newAvatarId;
    });
    try {
      // 2. Commit locally to SQLite first
      await DatabaseHelper.instance.updateActiveUserProfile(
        displayName: cleanName,
        avatarId: resolvedAvatarId,
        userId: FirebaseAuth.instance.currentUser?.uid,
      );
      // 3. Immediately notify local UI listeners
      SyncService.onDataChanged.value++;
      // 4. Show instant success feedback (no waiting for remote server)
      if (mounted) {
        context.showSnackBar(
          "Profile updated successfully",
          type: SnackBarType.success,
        );
      }
      // 5. Fire-and-forget remote sync in the background
      SyncService()
          .syncUserProfileOnline(
            displayName: cleanName,
            avatarId: resolvedAvatarId,
          )
          .catchError((e) {
            debugPrint("⚠️ [SYNC] Background remote sync queue error: $e");
          });
    } catch (e) {
      debugPrint("Error updating profile locally: $e");
      if (mounted) {
        context.showSnackBar(
          "Failed to update profile.",
          type: SnackBarType.error,
        );
      }
    }
  }

  void _showEditNameDialog() {
  final colors = context.colors;
  final controller = TextEditingController(text: userFullName);

  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: colors.card,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      title: Text(
        "Edit Display Name",
        style: TextStyle(
          color: colors.textPrimary,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
      ),
      contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
      content: SizedBox(
        width: 320,
        child: TextField(
          controller: controller,
          textCapitalization: TextCapitalization.words,
          autofocus: true,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
          decoration: InputDecoration(
            isDense: true,
            hintText: "Your name",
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
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 16, 16),
      actions: [
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // Cancel Button (cardLight pill)
            TactileWrapper(
              onTap: () => Navigator.pop(ctx),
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
                    fontWeight: FontWeight.w500,
                    fontSize: 14,
                  ),
                ),
              ),
            ),

            const SizedBox(width: 8),

            // Save Button (heroShadow pill)
            TactileWrapper(
              enableHaptics: true,
              onTap: () {
                final newName = controller.text.trim();
                if (newName.isNotEmpty) {
                  Navigator.pop(ctx);
                  _saveProfileChanges(
                    newName: newName,
                    newAvatarId: userAvatarId,
                  );
                }
              },
              builder: (context, isActive) => AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isActive
                      ? colors.heroBackground
                      : colors.heroBackground.withValues(alpha: 0),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  "Save",
                  style: TextStyle(
                    color: colors.hero,
                    fontWeight: FontWeight.w500,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );


}

  void _showAvatarPickerSheet() {
    final colors = context.colors;
    showModalBottomSheet(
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
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              color: colors.card,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.textSecondary.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  "Choose Your Avatar",
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 16),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.45,
                  ),
                  child: GridView.builder(
                    shrinkWrap: true,
                    physics: const BouncingScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 14,
                        ),
                    itemCount: AvatarConstants.totalIndividualAvatars,
                    itemBuilder: (context, index) {
                      final isSelected = userAvatarId == index;
                      return GestureDetector(
                        onTap: () {
                          Navigator.pop(ctx);
                          _saveProfileChanges(
                            newName: userFullName,
                            newAvatarId: index,
                          );
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected
                                  ? colors.hero
                                  : colors.cardLight.withValues(alpha: 0.8),
                              width: isSelected ? 2.5 : 1.0,
                            ),
                          ),
                          padding: const EdgeInsets.all(4),
                          child: AppAvatar(
                            avatarIndex: index,
                            fallbackName: userFullName,
                            size: 48,
                            isGroup: false,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleAppLockToggle(bool enable) async {
    final auth = LocalAuthentication();

    // Case 1: User is toggling it OFF
    if (!enable) {
      try {
        final authenticated = await auth.authenticate(
          localizedReason: 'Authenticate to turn off App Lock',
          options: const AuthenticationOptions(
            biometricOnly: false,
            stickyAuth: true,
          ),
        );
        if (!authenticated) return;
      } catch (_) {
        return;
      }

      setState(() => isBiometricEnabled = false);
      await PreferencesService.setBiometricEnabled(false);
      return;
    }

    // Case 2: User is toggling it ON - verify device has a lock configured
    final bool canCheckBiometrics = await auth.canCheckBiometrics;
    final bool isDeviceSupported = await auth.isDeviceSupported();

    // If device has no biometrics and no PIN/pattern/password lock enrolled
    if (!canCheckBiometrics && !isDeviceSupported) {
      if (!mounted) return;
      await AppAlertDialog.show(
        context,
        title: "Device Lock Required",
        message:
            "To enable App Lock, your phone must have a screen lock set up (PIN, pattern, password, or biometrics).\n\nPlease configure one in your phone's Settings first.",
        confirmText: "Understood",
      );
      return;
    }

    // Case 3: Test authentication before persisting
    try {
      final didAuthenticate = await auth.authenticate(
        localizedReason: 'Confirm identity to enable App Lock',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );

      if (didAuthenticate) {
        setState(() => isBiometricEnabled = true);
        await PreferencesService.setBiometricEnabled(true);
        if (mounted) {
          context.showSnackBar(
            "App Lock enabled successfully.",
            type: SnackBarType.success,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        context.showSnackBar(
          "Could not verify screen lock settings.",
          type: SnackBarType.error,
        );
      }
    }
  }
}

class _ClockHandPainter extends CustomPainter {
  final Offset center;
  final double angle;
  final double radius;
  final Color handColor;
  _ClockHandPainter({
    required this.center,
    required this.angle,
    required this.radius,
    required this.handColor,
  });
  @override
  void paint(Canvas canvas, Size size) {
    final Paint fillPaint = Paint()
      ..color = handColor
      ..style = PaintingStyle.fill;

    final Paint linePaint = Paint()
      ..color = handColor
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // 1. Center pivot dot
    canvas.drawCircle(center, 4, fillPaint);

    // 2. Stop the arm tip just short of the numbers
    final double pointerLength = 10.0; // Arrowhead length
    final double arrowHalfWidth = 4.5; // Arrowhead half-width at the base
    final double gapFromNumber = 18.0; // Distance short of the number's center

    final double tipRadius = radius - gapFromNumber;
    final double baseRadius = tipRadius - pointerLength;

    final Offset tipPoint = Offset(
      center.dx + tipRadius * math.cos(angle),
      center.dy + tipRadius * math.sin(angle),
    );

    final Offset basePoint = Offset(
      center.dx + baseRadius * math.cos(angle),
      center.dy + baseRadius * math.sin(angle),
    );

    // 3. Draw line from center to base of arrow
    canvas.drawLine(center, basePoint, linePaint);

    // 4. Draw pointer arrowhead pointing outward
    final double normalAngle = angle + (math.pi / 2);
    final Path arrowPath = Path()
      ..moveTo(tipPoint.dx, tipPoint.dy)
      ..lineTo(
        basePoint.dx + arrowHalfWidth * math.cos(normalAngle),
        basePoint.dy + arrowHalfWidth * math.sin(normalAngle),
      )
      ..lineTo(
        basePoint.dx - arrowHalfWidth * math.cos(normalAngle),
        basePoint.dy - arrowHalfWidth * math.sin(normalAngle),
      )
      ..close();

    canvas.drawPath(arrowPath, fillPaint);
  }

  @override
  bool shouldRepaint(covariant _ClockHandPainter oldDelegate) {
    return oldDelegate.angle != angle ||
        oldDelegate.handColor != handColor ||
        oldDelegate.radius != radius;
  }
}

class _ClampingRangeFormatter extends TextInputFormatter {
  final int min;
  final int max;
  _ClampingRangeFormatter({required this.min, required this.max});
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return newValue;
    }

    // Keep only digits
    final cleanText = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (cleanText.isEmpty) {
      return const TextEditingValue(text: '');
    }

    final int? parsed = int.tryParse(cleanText);
    if (parsed == null) return oldValue;

    // If typed value exceeds max, clamp it to max
    String clampedText = cleanText;
    if (parsed > max) {
      clampedText = max.toString();
    }

    // Enforce 2 digits max
    if (clampedText.length > 2) {
      clampedText = clampedText.substring(clampedText.length - 2);
    }

    return TextEditingValue(
      text: clampedText,
      selection: TextSelection.collapsed(offset: clampedText.length),
    );
  }
}
