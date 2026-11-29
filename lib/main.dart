import 'dart:io' show Platform, Process;
import 'dart:ui' show PointerDeviceKind;
import 'package:expilio_v2/services/auth_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

// Firebase imports
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'firebase_options.dart';

import 'constants/app_colors.dart';
import 'database/database_helper.dart';
import 'screens/auth_screen.dart';
import 'screens/main_screen.dart';
import 'services/preference_service.dart';
import 'services/sync_service.dart';
import 'services/fcm_service.dart';
import 'services/notification_service.dart';
import 'services/subscription_service.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

// App Lock Gate import
import 'widgets/app_lock_gate.dart';

/// -------------------------------------------------------------
/// DEV TESTING HELPER:
/// Completely resets local storage, stops sync listeners, and signs out of Firebase.
/// -------------------------------------------------------------
Future<void> devResetAllAppData() async {
  debugPrint('🧹 [DEV RESET] Starting full app wipe...');

  // Reset macOS hardware permissions via tccutil (macOS only)
  if (!kIsWeb && Platform.isMacOS) {
    try {
      // Wipes the camera permission record for this bundle ID
      final result = await Process.run('tccutil', ['reset', 'Camera', 'com.example.expilioV2']);
      debugPrint('📸 [DEV RESET] macOS camera permission reset: ${result.stdout}');
    } catch (e) {
      debugPrint('⚠️ [DEV RESET] Could not reset macOS permission via tccutil: $e');
    }
  }

  try {
    await SyncService().stopAndReset();
  } catch (e) {
    debugPrint('⚠️ [DEV RESET] Sync service reset error: $e');
  }

  try {
    final googleSignIn = GoogleSignIn();
    if (await googleSignIn.isSignedIn()) {
      await googleSignIn.signOut();
    }
    await FirebaseAuth.instance.signOut();
  } catch (e) {
    debugPrint('⚠️ [DEV RESET] Auth sign-out error: $e');
  }

  try {
    await PreferencesService.saveLastSyncedAt(0);
    await PreferencesService.setInitialHydrationComplete(false);
  } catch (_) {}

  try {
    await DatabaseHelper.instance.deleteEntireDatabase();
  } catch (e) {
    debugPrint('⚠️ [DEV RESET] Database delete error: $e');
  }

  debugPrint('✅ [DEV RESET] Reset complete. Restart or sign in again.');
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await PreferencesService.initTheme();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // -------------------------------------------------------------
  // 💳 REVENUECAT SUBSCRIPTIONS INIT (iOS & Android only)
  // -------------------------------------------------------------
  if (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) {
    try {
      await SubscriptionService.instance.init(
        firebaseUid: FirebaseAuth.instance.currentUser?.uid,
      );
    } catch (e) {
      debugPrint('⚠️ [SUBSCRIPTIONS] RevenueCat init error: $e');
    }
  }

  // -------------------------------------------------------------
  // 🔔 FCM SETUP: Background Handler & Auth State Listener
  // -------------------------------------------------------------
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

  FcmService().initializeForegroundListeners();

  FirebaseAuth.instance.authStateChanges().listen((User? user) {
    if (user != null) {
      FcmService().registerDeviceToken(user.uid);
      if (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) {
        SubscriptionService.instance.logInUser(user.uid);
      }
    }
  });

  if (kIsWeb) {
    databaseFactory = databaseFactoryFfiWeb;
  } else {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
  }

  // -------------------------------------------------------------
  // ⚠️ DEV ONLY: Uncomment to wipe state
  //await devResetAllAppData();
  // -------------------------------------------------------------

  await DatabaseHelper.instance.database;

  // ⚠️ DEV ONLY: Clear stuck queue items once
  // await DatabaseHelper.instance.clearSyncQueue();

  final syncService = SyncService();
  if (!kIsWeb) {
    syncService.initializeAutoSync();
  }

  // -------------------------------------------------------------
  // ⏰ SAFE LOCAL NOTIFICATIONS INIT (Non-fatal, Non-blocking)
  // -------------------------------------------------------------
  try {
    await NotificationService.instance.initialize();
  } catch (e, stack) {
    debugPrint('⚠️ [NOTIFICATIONS] Initialization error caught safely: $e\n$stack');
  }

  // 1. Launch the UI immediately
  runApp(const MyApp());

  // 2. Perform background bootstrap AFTER the app is visible
  final currentUser = FirebaseAuth.instance.currentUser;
  if (currentUser != null) {
    Future.microtask(() async {
      try {
        await syncService.bootstrapUserSessionIfEmpty(currentUser.uid);
        await syncService.processSyncQueue();
      } catch (e) {
        debugPrint('⚠️ [SYNC] Background sync error: $e');
      }
    });
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeNotifier,
      builder: (context, currentMode, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          scrollBehavior: const MaterialScrollBehavior().copyWith(
            dragDevices: {
              PointerDeviceKind.mouse,
              PointerDeviceKind.touch,
              PointerDeviceKind.trackpad,
              PointerDeviceKind.stylus,
              PointerDeviceKind.unknown,
            },
          ),
          themeMode: currentMode,
          theme: ThemeData(
            brightness: Brightness.light,
            scaffoldBackgroundColor: AppColorScheme.light.background,
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            focusColor: Colors.transparent,
            splashFactory: NoSplash.splashFactory,
            extensions: const [AppColorScheme.light],
          ),
          darkTheme: ThemeData(
            brightness: Brightness.dark,
            scaffoldBackgroundColor: AppColorScheme.dark.background,
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            focusColor: Colors.transparent,
            splashFactory: NoSplash.splashFactory,
            extensions: const [AppColorScheme.dark],
          ),
          builder: (context, child) {
            return AppLockGate(
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: ValueListenableBuilder<bool>(
            valueListenable: AuthService.isPostSignInRunning,
            builder: (context, isPostSignIn, _) {
              return ValueListenableBuilder<bool>(
                valueListenable: SyncService.isInitialHydrating,
                builder: (context, isHydrating, _) {
                  return StreamBuilder<User?>(
                    stream: FirebaseAuth.instance.authStateChanges(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Scaffold(
                          body: Center(child: CircularProgressIndicator()),
                        );
                      }

                      if (snapshot.hasData && snapshot.data != null) {
                        if (isPostSignIn || isHydrating) {
                          return const AuthScreen();
                        }
                        return const MainScreen();
                      }

                      return const AuthScreen();
                    },
                  );
                },
              );
            },
          ),
        );
      },
    );
  }
}