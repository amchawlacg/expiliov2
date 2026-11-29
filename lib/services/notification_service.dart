import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  NotificationService._internal();
  static final NotificationService instance = NotificationService._internal();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static const int dailyReminderNotificationId = 101;
  static const String reminderChannelId = 'daily_reminder_channel';
  static const String reminderChannelName = 'Daily Expense Reminders';
  static const String reminderChannelDesc =
      'Notifications reminding you to log your daily expenses';

  bool _isInitialized = false;

  /// Initializes timezone data, notification channels, and platform settings
  Future<void> initialize() async {
    if (_isInitialized) return;

    // 1. Initialize timezone database
    tz.initializeTimeZones();

    // 2. Android initialization settings
    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    // 3. Apple Darwin platform settings (shared for iOS and macOS)
    const DarwinInitializationSettings darwinSettings =
        DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    final InitializationSettings initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings, // Resolves the "macOS settings must be set" error
    );

    await _notificationsPlugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        debugPrint('🔔 [NOTIFICATION] Tapped payload: ${response.payload}');
      },
    );

    _isInitialized = true;
  }

  /// Explicitly prompts the user for system notification permissions (Android 13+, iOS & macOS)
  Future<bool> requestPermissions() async {
    if (kIsWeb) return false;

    // Android 13+ (API level 33+) check
    if (Platform.isAndroid) {
      final androidImplementation = _notificationsPlugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();

      if (androidImplementation != null) {
        final bool? grantedNotification =
            await androidImplementation.requestNotificationsPermission();

        // Request exact alarm permission if required on Android 12+ (API 31+)
        await androidImplementation.requestExactAlarmsPermission();

        if (grantedNotification != null && !grantedNotification) {
          return false;
        }
      }
    }

    // iOS check
    if (Platform.isIOS) {
      final iosImplementation = _notificationsPlugin
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>();

      if (iosImplementation != null) {
        final bool? granted = await iosImplementation.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        if (granted != null && !granted) {
          return false;
        }
      }
    }

    // macOS check
    if (Platform.isMacOS) {
      final macOsImplementation = _notificationsPlugin
          .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin>();

      if (macOsImplementation != null) {
        final bool? granted = await macOsImplementation.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        if (granted != null && !granted) {
          return false;
        }
      }
    }

    return true;
  }

  /// Schedules a daily repeating reminder at the specified [time]
  Future<void> scheduleDailyReminder({
    required TimeOfDay time,
    String title = "Log Today's Expenses 📝",
    String body = "Don't forget to record your spends and receipts for today!",
  }) async {
    await initialize();

    // Cancel existing reminder before rescheduling to prevent duplicate alerts
    await cancelDailyReminder();

    final tz.TZDateTime scheduledDate = _nextInstanceOfTime(time.hour, time.minute);

    const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      reminderChannelId,
      reminderChannelName,
      channelDescription: reminderChannelDesc,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
    );

    const DarwinNotificationDetails darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    final NotificationDetails notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails, // Ensures delivery on macOS
    );

    try {
      await _notificationsPlugin.zonedSchedule(
        dailyReminderNotificationId,
        title,
        body,
        scheduledDate,
        notificationDetails,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time, // Repeats daily at exact hour:minute
      );
      debugPrint('🔔 [NOTIFICATION] Daily reminder set for ${time.hour}:${time.minute} (Next: $scheduledDate)');
    } catch (e) {
      debugPrint('⚠️ [NOTIFICATION] Failed to schedule reminder: $e');
    }
  }

  /// Cancels the scheduled daily reminder notification
  Future<void> cancelDailyReminder() async {
    await _notificationsPlugin.cancel(dailyReminderNotificationId);
    debugPrint('🔕 [NOTIFICATION] Daily reminder cancelled');
  }

  /// Instant test alert to verify banner delivery on macOS / iOS / Android
  Future<void> showTestNotificationNow() async {
    await initialize();

    const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      reminderChannelId,
      reminderChannelName,
      channelDescription: reminderChannelDesc,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
    );

    const DarwinNotificationDetails darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    final NotificationDetails notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
    );

    await _notificationsPlugin.show(
      999,
      "Expilio Test Reminder 🔔",
      "If you see this banner, notifications are configured correctly!",
      notificationDetails,
    );
  }

  /// Calculates the next occurrence of [hour]:[minute] relative to the device local time
  tz.TZDateTime _nextInstanceOfTime(int hour, int minute) {
    final tz.TZDateTime now = tz.TZDateTime.now(tz.local);
    tz.TZDateTime scheduledDate =
        tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);

    // If the scheduled time for today has already passed, schedule it starting tomorrow
    if (scheduledDate.isBefore(now)) {
      scheduledDate = scheduledDate.add(const Duration(days: 1));
    }
    return scheduledDate;
  }
}