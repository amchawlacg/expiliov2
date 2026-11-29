import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:expilio_v2/constants/env_config.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../firebase_options.dart';
import '../utils/app_logger.dart';
import 'sync_service.dart';

/// Top-level background message handler.
/// Must be outside any class and marked with @pragma('vm:entry-point').
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  }
  appLog('📩 [FCM-BG] Background message received: ${message.data}');

  if (message.data['action'] == 'SYNC_DATA') {
    final syncType = message.data['sync_type'];
    final currentUserId = FirebaseAuth.instance.currentUser?.uid;

    if (currentUserId != null) {
      if (syncType == 'contacts') {
        appLog('🔄 [FCM-BG] Triggering background contacts pull...');
        await SyncService().pullRemoteContacts(currentUserId);
      } else if (syncType == 'shared_transactions') {
        appLog('🔄 [FCM-BG] Triggering background shared transactions pull...');
        await SyncService().pullRemoteSharedTransactions(currentUserId);
        SyncService.onDataChanged.value++;
      } else if (syncType == 'transactions') {
        appLog('🔄 [FCM-BG] Triggering background transactions pull...');
        await SyncService().pullRemoteData(currentUserId);
      } else if (syncType == 'profile') {
        appLog('🔄 [FCM-BG] Triggering background profile & quota pull...');
        await SyncService().pullRemoteUserProfile(currentUserId);
      }
    }
  }
}

class FcmService {
  // --- Singleton Pattern ---
  static final FcmService _instance = FcmService._internal();
  factory FcmService() => _instance;
  FcmService._internal();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final String _baseUrl = EnvConfig.baseUrl;

  bool _foregroundListenerInitialized = false;
  StreamSubscription<String>? _tokenRefreshSub;

  /// Register FCM device token with Cloudways backend MySQL
  Future<void> registerDeviceToken(String userId) async {
    try {
      // 1. Request notification permissions (vital for iOS and Android 13+)
      final NotificationSettings settings = await _messaging.requestPermission(
        alert: false, // We use silent pushes, but system permission is needed for FCM delivery
        badge: false,
        sound: false,
        provisional: true,
      );

      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        appLog('⚠️ [FCM] Notification permissions denied by user.');
        return;
      }

      String? token;

      // Check APNS token availability on Apple platforms (iOS / macOS)
      if (!kIsWeb && (Platform.isIOS || Platform.isMacOS)) {
        final apnsToken = await _messaging.getAPNSToken();
        if (apnsToken == null) {
          appLog('⚠️ [FCM] APNS token not available on macOS/iOS without certificates.');
          
          if (kDebugMode) {
            // Use a mock token for local testing on MacBook Air so backend registration can be verified
            token = 'debug_macos_token_${userId.substring(0, 8)}';
            //appLog('🛠️ [FCM] Using debug mock token for testing: $token'); test123
          } else {
            return;
          }
        }
      }

      // If token wasn't assigned via debug fallback, fetch from Firebase
      token ??= await _messaging.getToken();

      if (token == null) {
        appLog('❌ [FCM] Failed to obtain FCM device token.');
        return;
      }

      //appLog('🔑 [FCM] Retrieved Device Token: $token'); test123

      // 3. Determine device OS
      String deviceType = 'web';
      if (!kIsWeb) {
        if (Platform.isAndroid) deviceType = 'android';
        if (Platform.isIOS) deviceType = 'ios';
        if (Platform.isMacOS) deviceType = 'macos';
      }

      // 4. Send token to Cloudways MySQL endpoint
      final response = await http.post(
        Uri.parse('$_baseUrl/user/fcm-token'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'user_id': userId,
          'fcm_token': token,
          'device_type': deviceType,
        }),
      );

      if (response.statusCode == 200) {
        appLog('✅ [FCM] Device token registered successfully with backend.');
      } else {
        appLog('❌ [FCM] Backend rejected token: ${response.statusCode} ${response.body}');
      }

      // 5. Listen for token refresh events (cancel any prior user's listener first)
      await _tokenRefreshSub?.cancel();
      _tokenRefreshSub = _messaging.onTokenRefresh.listen((newToken) {
        appLog('🔄 [FCM] Token refreshed by Firebase. Re-registering...');
        _sendTokenToBackend(userId, newToken, deviceType);
      });
    } catch (e) {
      appLog('❌ [FCM] Error in registerDeviceToken: $e');
    }
  }

  /// Internal helper to update a refreshed token
  Future<void> _sendTokenToBackend(String userId, String token, String deviceType) async {
    try {
      await http.post(
        Uri.parse('$_baseUrl/user/fcm-token'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'user_id': userId,
          'fcm_token': token,
          'device_type': deviceType,
        }),
      );
    } catch (e) {
      appLog('❌ [FCM] Error updating refreshed token: $e');
    }
  }

  /// Sets up foreground push listener when the app is actively on screen
  void initializeForegroundListeners() {
    if (_foregroundListenerInitialized) return;
    _foregroundListenerInitialized = true;

    FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
      appLog('📩 [FCM-FG] Foreground message received: ${message.data}');

      if (message.data['action'] == 'SYNC_DATA') {
        final syncType = message.data['sync_type'];
        final currentUserId = FirebaseAuth.instance.currentUser?.uid;

        if (currentUserId == null) return;

        switch (syncType) {
          case 'contacts':
            appLog('🔄 [FCM-FG] Pulling updated remote contacts...');
            await SyncService().pullRemoteContacts(currentUserId);
            break;

          case 'shared_transactions':
            appLog('🔄 [FCM-FG] Pulling updated remote shared transactions...');
            await SyncService().pullRemoteSharedTransactions(currentUserId);
            SyncService.onDataChanged.value++;
            break;

          case 'transactions':
            appLog('🔄 [FCM-FG] Pulling updated remote transactions...');
            await SyncService().pullRemoteData(currentUserId);
            break;

          case 'profile':
            appLog('🔄 [FCM-FG] Pulling updated user profile & quotas...');
            await SyncService().pullRemoteUserProfile(currentUserId);
            break;

          default:
            appLog('🔄 [FCM-FG] Pulling all remote data (default)...');
            await SyncService().pullRemoteContacts(currentUserId);
            await SyncService().pullRemoteSharedTransactions(currentUserId);
            await SyncService().pullRemoteData(currentUserId);
        }
      }
    });
  }
}