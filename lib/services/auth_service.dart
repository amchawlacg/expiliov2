import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../database/database_helper.dart';
import 'attachment_service.dart';
import 'fcm_service.dart';
import 'preference_service.dart';
import 'sync_service.dart';
import 'subscription_service.dart';

class AuthService {
  static final ValueNotifier<bool> isPostSignInRunning = ValueNotifier<bool>(
    false,
  );

  final FirebaseAuth _auth = FirebaseAuth.instance;

  final SyncService _syncService;
  /*final AttachmentService _attachmentService;

  AuthService({SyncService? syncService, AttachmentService? attachmentService})
    : _syncService = syncService ?? SyncService(),
      _attachmentService = attachmentService ?? AttachmentService();  */
  
  AuthService({SyncService? syncService}) : _syncService = syncService?? SyncService();

  Stream<User?> get authStateChanges => _auth.authStateChanges();
  User? get currentUser => _auth.currentUser;

  Future<void> _handlePostSignIn(User user) async {
    // 1. Re-arm network listeners
    _syncService.resumeSync();

    // 2. Parse first & last name from Firebase displayName
    final displayName = user.displayName?.trim() ?? '';
    String firstName = 'User';
    String lastName = '';

    if (displayName.isNotEmpty) {
      final parts = displayName.split(RegExp(r'\s+'));
      firstName = parts.first;
      if (parts.length > 1) {
        lastName = parts.sublist(1).join(' ');
      }
    }

    // Pick a default avatar number (1 through 6)
    final int avatarNumber = Random().nextInt(6) + 1;

    // 3. Save local session to SQLite FIRST (offline-first safety)
    await DatabaseHelper.instance.saveUserSession(
      uid: user.uid,
      email: user.email,
      displayName: displayName.isNotEmpty ? displayName : firstName,
      photoUrl: user.photoURL,
    );

    // 4. Sync profile to Cloudways backend (upsert in user_profiles table)
    /*await _upsertUserProfile(
      uid: user.uid,
      email: user.email ?? '',
      firstName: firstName,
      lastName: lastName,
      avatarNumber: avatarNumber,
    );*/
    // 4. Fetch existing profile or create a new row in user_profiles on sign-in
    await _syncService.ensureUserProfileOnSignIn(
      userId: user.uid,
      email: user.email,
      displayName: displayName.isNotEmpty ? displayName : firstName,
      avatarId: avatarNumber,
    );

    // 5. Link RevenueCat customer ID to Firebase UID
    try {
      await SubscriptionService.instance.logInUser(user.uid);
    } catch (e) {
      debugPrint('⚠️ [AUTH] RevenueCat logInUser skipped: $e');
    }

    // 6. Register FCM device token with backend
    await FcmService().registerDeviceToken(user.uid);

    // 7. Fetch and hydrate all remote data
    await _syncService.pullRemoteData(user.uid);

    debugPrint(
      '[AUTH] Profile synced, session saved, and initial sync ready for: ${user.email}',
    );

    // 8. Notify listeners
    SyncService.onDataChanged.value++;
  }

  // --- Google Sign-In ---
  Future<UserCredential?> signInWithGoogle() async {
    final GoogleSignIn googleSignIn = GoogleSignIn(
      scopes: ['email', 'profile'],
    );
    final GoogleSignInAccount? googleUser = await googleSignIn.signIn();

    if (googleUser == null) {
      debugPrint('[AUTH] Google Sign-In canceled by user.');
      return null;
    }

    final GoogleSignInAuthentication googleAuth =
        await googleUser.authentication;

    final OAuthCredential credential = GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );

    isPostSignInRunning.value = true;
    try {
      // 1. Sign in to Firebase Auth
      final UserCredential userCredential = await _auth.signInWithCredential(
        credential,
      );
      final user = userCredential.user;

      // 2. Run post-sign-in routine (Session + Backend + FCM + Hydration)
      if (user != null) {
        await _handlePostSignIn(user);
      }

      return userCredential;
    } finally {
      isPostSignInRunning.value = false;
    }
  }

  // --- Apple Sign-In ---
  Future<UserCredential?> signInWithApple() async {
    final rawNonce = _generateNonce();
    final nonce = sha256.convert(utf8.encode(rawNonce)).toString();

    final appleCredential = await SignInWithApple.getAppleIDCredential(
      scopes: [
        AppleIDAuthorizationScopes.email,
        AppleIDAuthorizationScopes.fullName,
      ],
      nonce: nonce,
    );

    final OAuthCredential credential = OAuthProvider(
      'apple.com',
    ).credential(idToken: appleCredential.identityToken, rawNonce: rawNonce);

    isPostSignInRunning.value = true;
    try {
      final UserCredential userCredential = await _auth.signInWithCredential(
        credential,
      );
      User? user = userCredential.user;

      // Apple only provides givenName/familyName on the first sign-in
      if (user != null &&
          (appleCredential.givenName != null ||
              appleCredential.familyName != null)) {
        final appleName = [
          appleCredential.givenName,
          appleCredential.familyName,
        ].where((s) => s != null && s.trim().isNotEmpty).join(' ');

        if (appleName.isNotEmpty) {
          await user.updateDisplayName(appleName);
          await user.reload();
          user = _auth.currentUser;
        }
      }

      if (user != null) {
        await _handlePostSignIn(user);
      }

      return userCredential;
    } finally {
      isPostSignInRunning.value = false;
    }
  }

  // --- Sign Out ---
  Future<void> signOut() async {
    try {
      // 1. Invalidate FCM token locally so old notifications don't route here
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (e) {
        debugPrint('[AUTH] Error deleting FCM token: $e');
      }

      // 2. Cancel listeners and lock active background sync loops
      await _syncService.stopAndReset();

      // 3. Wipe cached data & session to keep local state clean for next login
      await DatabaseHelper.instance.clearAllUserData();
      await DatabaseHelper.instance.clearUserSession();
      await PreferencesService.setInitialHydrationComplete(false);

      // 4. Clear auth providers safely
      await SubscriptionService.instance.logOutUser();
      try {
        await GoogleSignIn().signOut();
      } catch (e) {
        debugPrint('[AUTH] GoogleSignIn signOut skipped: $e');
      }
      await _auth.signOut();

      debugPrint(
        '[AUTH] User successfully signed out and local cache cleared.',
      );
    } catch (e) {
      debugPrint('[AUTH] Error during sign-out: $e');
      rethrow;
    }
  }

  String _generateNonce([int length = 32]) {
    const charset =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final random = Random.secure();
    return List.generate(
      length,
      (_) => charset[random.nextInt(charset.length)],
    ).join();
  }

/*  Future<void> _upsertUserProfile({
    required String uid,
    required String email,
    required String firstName,
    required String lastName,
    required int avatarNumber,
  }) async {
    try {
      final url = Uri.parse('${EnvConfig.baseUrl}/user/profile');
      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'id': uid,
          'email': email,
          'first_name': firstName,
          'last_name': lastName,
          'avatar_number': avatarNumber,
        }),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        debugPrint('✅ [AUTH] User profile synced with backend.');
      } else {
        debugPrint(
          '⚠️ [AUTH] Failed to sync user profile: ${response.statusCode} ${response.body}',
        );
      }
    } catch (e) {
      debugPrint('❌ [AUTH] Error syncing profile: $e');
    }
  }
*/

}
