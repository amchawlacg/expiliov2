import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:expilio_v2/services/websocket_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../database/database_helper.dart';
import '../models/attachment.dart';
import '../models/group.dart';
import '../models/group_member_model.dart';
import '../models/shared_transaction.dart';
import '../models/sync_queue_item.dart';
import '../models/transaction.dart';
import '../constants/env_config.dart';
import '../utils/app_logger.dart';
import 'attachment_service.dart';
import 'preference_service.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

import 'package:firebase_auth/firebase_auth.dart';
import 'subscription_service.dart';

class SyncService {
  final Set<String> _ensuringProfileUids = <String>{};
  // --- Singleton Implementation ---
  static final SyncService _instance = SyncService._internal();
  factory SyncService() => _instance;
  SyncService._internal();
  // ---------------------------------

  /// Global notifier that fires whenever transactions are downloaded/hydrated
  static final ValueNotifier<int> onDataChanged = ValueNotifier<int>(0);

  /// True while a full initial remote hydration is actively running
  static final ValueNotifier<bool> isInitialHydrating = ValueNotifier<bool>(
    false,
  );

  final DatabaseHelper _database = DatabaseHelper.instance;
  final AttachmentService _attachmentService = AttachmentService();
  final Connectivity _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  bool _isSyncing = false;
  final Map<String, DateTime> _recentlyPushedAt = {};
  // Base URL for your API backend
  final String _baseUrl = EnvConfig.baseUrl;

  void _markRecentlyPushed(String entityType, String entityId) {
    if (entityId.isEmpty) return;
    _recentlyPushedAt['$entityType:$entityId'] = DateTime.now();
  }

  bool _wasRecentlyPushedByThisDevice(String? entity, String? entityId) {
    if (entity == null ||
        entity.isEmpty ||
        entityId == null ||
        entityId.isEmpty) {
      return false;
    }

    final normalizedEntity = switch (entity) {
      'group_members' => 'group_member',
      'groups' => 'group',
      'shared_transactions' => 'shared_transaction',
      'contacts' => 'contact',
      'transactions' => 'transaction',
      'attachments' => 'attachment',
      _ => entity,
    };

    final key = '$normalizedEntity:$entityId';
    final pushedAt = _recentlyPushedAt[key];
    if (pushedAt == null) return false;

    if (DateTime.now().difference(pushedAt) < const Duration(seconds: 10)) {
      return true;
    }
    _recentlyPushedAt.remove(key);
    return false;
  }

  /// Call this on app startup (e.g. in main.dart) to listen for network restored events
  void initializeAutoSync() {
    _connectivitySubscription?.cancel();

    _connectivitySubscription = _connectivity.onConnectivityChanged.listen((
      List<ConnectivityResult> results,
    ) async {
      final hasConnection = results.any(
        (result) => result != ConnectivityResult.none,
      );
      if (!hasConnection) return;

      // Check if Wi-Fi only restriction is active
      final syncWifiOnly = await PreferencesService.getSyncWifiOnly();
      final isWifi = results.contains(ConnectivityResult.wifi);

      if (syncWifiOnly && !isWifi) {
        appLog(
          '⏸️ [SYNC] Auto-sync skipped: Wi-Fi only enabled but connected via mobile/other.',
        );
        return;
      }

      await processSyncQueue();
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null && uid.isNotEmpty) {
        await pullRemoteData(uid);
      }
    });
  }

  /// Clean up connectivity listener when app or service is disposed
  void dispose() {
    _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
  }

  /// Processes pending items in the queue.
  /// Returns a Map with status and message for caller feedback (e.g., ProfileScreen UI).
  Future<Map<String, dynamic>> processSyncQueue({bool force = false}) async {
    /*appLog( //test123
      '🔍 [SYNC] processSyncQueue called (force: $force, _isSyncing: $_isSyncing)',
    );*/

    // Prevent multiple concurrent sync runs
    if (_isSyncing) {
      //appLog('⏸️ [SYNC] Skipped: Sync already in progress.'); test123
      return {'success': false, 'message': 'Sync already in progress.'};
    }

    // Network & Connectivity Check
    final connectivityResults = await _connectivity.checkConnectivity();
    final hasConnection = connectivityResults.any(
      (r) => r != ConnectivityResult.none,
    );

    /*appLog( //test123
      '🔍 [SYNC] Connectivity check: $connectivityResults (hasConnection: $hasConnection)',
    );*/

    if (!hasConnection) {
      appLog('❌ [SYNC] Skipped: No internet connection available.');
      return {'success': false, 'message': 'No internet connection available.'};
    }

    _isSyncing = true;

    try {
      final List<SyncQueueItem> pendingItems = await _database
          .getPendingSyncItems();

      //appLog('📋 [SYNC] Pending items in sync_queue: ${pendingItems.length}'); test123

      if (pendingItems.isEmpty) {
        /*appLog( //test123
          'ℹ️ [SYNC] sync_queue table is completely empty. Nothing to push.',
        );*/
        await PreferencesService.saveLastSyncedAt(
          DateTime.now().millisecondsSinceEpoch,
        );
        return {
          'success': true,
          'message': 'Everything is already up to date.',
        };
      }

      int syncedCount = 0;
      int skippedAttachmentsCount = 0;

      // Cache Wi-Fi status once for this batch
      final isWifi = connectivityResults.contains(ConnectivityResult.wifi);
      final syncWifiOnly = await PreferencesService.getSyncWifiOnly();

      for (final item in pendingItems) {
        appLog(
          '🔄 [SYNC] Processing item -> ID: ${item.id}, Type: ${item.entityType}, Action: ${item.action}, EntityID: ${item.entityId}',
        );

        // If sync lock was released externally or cancelled, halt execution
        if (!_isSyncing) {
          appLog('⚠️ [SYNC] Sync lock was aborted externally.');
          break;
        }

        // Postpone CREATE attachments if Wi-Fi only mode is active on cellular (unless forced)
        if (!force &&
            item.entityType == 'attachment' &&
            item.action != 'DELETE' &&
            syncWifiOnly &&
            !isWifi) {
          appLog(
            '⏸️ [SYNC] Postponing attachment ${item.id} until Wi-Fi connects.',
          );
          skippedAttachmentsCount++;
          continue; // Leave in database queue and proceed to next item
        }

        try {
          final bool success = await _dispatchSyncItem(item);

          if (success && item.id != null) {
            if (!_isSyncing) break;
            await _database.deleteSyncQueueItem(item.id!);
            syncedCount++;
            appLog(
              '✅ [SYNC] Successfully synced and cleared queue item ${item.id}',
            );
          } else {
            // If an attachment was skipped or failed internally, do not kill the whole queue
            if (item.entityType == 'attachment') {
              appLog(
                '⚠️ [SYNC] Attachment item ${item.id} skipped or postponed.',
              );
              skippedAttachmentsCount++;
              continue;
            }

            appLog(
              '❌ [SYNC] Server rejected item ${item.entityType} (ID: ${item.id})',
            );
            return {
              'success': false,
              'message':
                  'Sync paused: server rejected item ${item.entityType}.',
            };
          }
        } catch (e, stack) {
          appLog('❌ [SYNC] Exception during queue item ${item.id}: $e\n$stack');
          return {
            'success': false,
            'message': 'Sync failed: network or server error.',
          };
        }
      }

      await PreferencesService.saveLastSyncedAt(
        DateTime.now().millisecondsSinceEpoch,
      );

      appLog(
        '🎉 [SYNC] Finished processing. Total synced: $syncedCount, Postponed attachments: $skippedAttachmentsCount',
      );

      // Recalculate storage directly from local SQLite attachments table
      try {
        await _attachmentService.recalculateAndPersistStorageUsed();
      } catch (e) {
        appLog('⚠️ [SYNC] Failed to recalculate storage after sync: $e');
      }

      final message = skippedAttachmentsCount > 0
          ? 'Synced $syncedCount item(s). $skippedAttachmentsCount attachment(s) waiting for Wi-Fi.'
          : 'Synced $syncedCount item(s) successfully.';

      return {'success': true, 'message': message};
    } catch (e, stack) {
      appLog('💥 [SYNC] Unexpected error reading sync queue: $e\n$stack');
      return {
        'success': false,
        'message': 'An unexpected sync error occurred.',
      };
    } finally {
      _isSyncing = false;
    }
  }

  /// Routes sync operations based on entity_type
  Future<bool> _dispatchSyncItem(SyncQueueItem item) async {
    switch (item.entityType) {
      case 'attachment':
        return await _processAttachmentSync(item);

      case 'shared_transaction':
        _markRecentlyPushed('shared_transaction', item.entityId);
        return await _processSharedTransactionSync(item);

      case 'transaction':
        _markRecentlyPushed('transaction', item.entityId);
        return await _processTransactionSync(item);

      case 'group':
        // Routed safely to the group sync handler
        _markRecentlyPushed('group', item.entityId);
        return await _processGroupSync(item);

      case 'contact':
        _markRecentlyPushed('contact', item.entityId);
        return await _processContactSync(item);

      case 'group_member':
        _markRecentlyPushed('group_member', item.entityId);
        return await _processGroupMemberSync(item);

      case 'user_profile': // <-- ADD THIS
        return await _processUserProfileSync(item);

      case 'ai_credits':
        return await _processAiCreditsSync(item);

      default:
        appLog(
          '⚠️ [SYNC] Unhandled entity type "${item.entityType}". Bypassing to avoid blocking queue.',
        );
        return true;
    }
  }

  /// Handles outgoing Shared Transactions (Create, Update, Delete)
  Future<bool> _processSharedTransactionSync(SyncQueueItem item) async {
    final headers = {'Content-Type': 'application/json'};

    switch (item.action) {
      case 'CREATE':
      case 'UPDATE':
        final bodyData = item.payload is String
            ? item.payload as String
            : jsonEncode(item.payload);

        appLog('🟡 [SYNC] Pushing shared transaction: ${item.action}');
        final response = await http.post(
          Uri.parse('$_baseUrl/shared-transactions'),
          headers: headers,
          body: bodyData,
        );
        appLog('🔵 [SYNC] Shared TX response code: ${response.statusCode}');
        appLog('🔴 [SYNC] Shared TX response body: ${response.body}');
        return response.statusCode == 200 || response.statusCode == 201;

      case 'DELETE':
        appLog('🟡 [SYNC] Deleting shared transaction ID: ${item.entityId}');
        final response = await http.delete(
          Uri.parse('$_baseUrl/shared-transactions/${item.entityId}'),
          headers: headers,
        );
        appLog(
          '🔵 [SYNC] Shared TX DELETE response code: ${response.statusCode}',
        );
        appLog('🔴 [SYNC] Shared TX DELETE response body: ${response.body}');
        return response.statusCode == 200 ||
            response.statusCode == 204 ||
            response.statusCode == 404;

      default:
        return false;
    }
  }

  /// Handles outgoing Group Members (Create, Update, Delete)
  Future<bool> _processGroupMemberSync(SyncQueueItem item) async {
    final headers = {'Content-Type': 'application/json'};

    switch (item.action) {
      case 'CREATE':
      case 'UPDATE':
        final bodyData = item.payload is String
            ? item.payload as String
            : jsonEncode(item.payload);

        appLog('🟡 [SYNC] Pushing group member: ${item.action}');
        final response = await http.post(
          Uri.parse('$_baseUrl/group-members'),
          headers: headers,
          body: bodyData,
        );
        appLog('🔵 [SYNC] Group member response code: ${response.statusCode}');
        appLog('🔴 [SYNC] Group member response body: ${response.body}');
        return response.statusCode == 200 || response.statusCode == 201;

      case 'DELETE':
        appLog('🟡 [SYNC] Deleting group member ID: ${item.entityId}');
        final response = await http.delete(
          Uri.parse('$_baseUrl/group-members/${item.entityId}'),
          headers: headers,
        );
        appLog(
          '🔵 [SYNC] Group member DELETE response code: ${response.statusCode}',
        );
        appLog('🔴 [SYNC] Group member DELETE response body: ${response.body}');
        return response.statusCode == 200 ||
            response.statusCode == 204 ||
            response.statusCode == 404;

      default:
        return false;
    }
  }

  /// Handles outgoing Contact updates (e.g. cleared_at cutoff) and deletions
  Future<bool> _processContactSync(SyncQueueItem item) async {
    final Map<String, dynamic> payloadMap = item.payload is String
        ? jsonDecode(item.payload as String)
        : (item.payload is Map
              ? Map<String, dynamic>.from(item.payload as Map)
              : <String, dynamic>{});

    String? currentUserId = FirebaseAuth.instance.currentUser?.uid;
    if (currentUserId == null || currentUserId.isEmpty) {
      final session = await _database.getActiveUserSession();
      currentUserId = session?['id']?.toString();
    }

    if (currentUserId == null || currentUserId.isEmpty) {
      appLog('⚠️ [SYNC] Skipping contact sync: no active user_id available.');
      return false;
    }

    final String contactUserId =
        (payloadMap['user_id'] ?? payloadMap['id'] ?? item.entityId).toString();

    if (item.action == 'DELETE') {
      if (contactUserId.isEmpty) return true;
      final uri = Uri.parse(
        '$_baseUrl/contacts/${Uri.encodeComponent(contactUserId)}?user_id=${Uri.encodeComponent(currentUserId)}',
      );
      appLog('🟡 [SYNC] Deleting contact link for: $contactUserId');
      final response = await http.delete(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'X-User-Id': currentUserId,
        },
      );
      appLog('🔵 [SYNC] Contact DELETE response code: ${response.statusCode}');
      return response.statusCode == 200 ||
          response.statusCode == 204 ||
          response.statusCode == 404;
    }

    if (item.action != 'UPDATE' && item.action != 'CREATE') {
      return true;
    }

    final bodyData = jsonEncode({
      'user_id': currentUserId,
      'contact_user_id': contactUserId,
      'cleared_at': payloadMap['cleared_at'],
      'last_seen_at': payloadMap['last_seen_at'],
    });

    appLog('🟡 [SYNC] Pushing contact update: $bodyData');
    final response = await http.post(
      Uri.parse('$_baseUrl/contacts'),
      headers: {'Content-Type': 'application/json', 'X-User-Id': currentUserId},
      body: bodyData,
    );
    appLog('🔵 [SYNC] Contact response code: ${response.statusCode}');
    appLog('🔴 [SYNC] Contact response body: ${response.body}');

    return response.statusCode == 200 || response.statusCode == 201;
  }

  /// Dispatches profile updates (name, avatar_id) to your REST backend
  Future<bool> _processUserProfileSync(SyncQueueItem item) async {
    final headers = {'Content-Type': 'application/json'};

    final bodyData = item.payload is String
        ? item.payload as String
        : jsonEncode(item.payload);

    debugPrint('🟡 [PROFILE-SYNC] Pushing user profile update: $bodyData');

    final response = await http.post(
      Uri.parse('$_baseUrl/users/profile'),
      headers: headers,
      body: bodyData,
    );

    debugPrint(
      '🔵 [PROFILE-SYNC] POST /users/profile code: ${response.statusCode}, body: ${response.body}',
    );

    return response.statusCode == 200 || response.statusCode == 201;
  }

  /// Dispatches updated AI credit usage to your REST backend
  Future<bool> _processAiCreditsSync(SyncQueueItem item) async {
    final headers = {'Content-Type': 'application/json'};

    final Map<String, dynamic> payloadMap = item.payload is String
        ? jsonDecode(item.payload as String)
        : Map<String, dynamic>.from(item.payload as Map);

    final String bodyData = jsonEncode(payloadMap);

    appLog('🟡 [SYNC] Pushing AI credits update: $bodyData');

    final response = await http.post(
      Uri.parse('$_baseUrl/users/ai-credits'),
      headers: headers,
      body: bodyData,
    );

    appLog('🔵 [SYNC] AI credits response code: ${response.statusCode}');

    if (response.statusCode == 403) {
      appLog('🚫 [SYNC] AI credit limit exceeded on server.');
      final String? userId =
          payloadMap['user_id']?.toString() ??
          FirebaseAuth.instance.currentUser?.uid;
      if (userId != null && userId.isNotEmpty) {
        unawaited(pullRemoteUserProfile(userId));
      }
      return true;
    }

    return response.statusCode == 200 || response.statusCode == 201;
  }

  Future<void> syncUserProfileOnline({
    required String displayName,
    int? avatarId,
    String? email,
    bool runQueueImmediately = true,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    final userId = user?.uid;

    if (user != null && displayName.isNotEmpty) {
      try {
        await user.updateDisplayName(displayName);
        appLog('✅ [SYNC] Firebase Auth displayName updated to "$displayName"');
      } catch (e) {
        appLog('⚠️ [SYNC] Failed to update Firebase Auth displayName: $e');
      }
    }

    if (userId == null) return;

    final resolvedEmail = (email ?? user?.email ?? '').trim();

    await _database.enqueueSyncAction(
      entityType: 'user_profile',
      entityId: userId,
      action: 'UPDATE',
      payload: {
        'user_id': userId,
        if (resolvedEmail.isNotEmpty) 'email': resolvedEmail,
        'display_name': displayName,
        'avatar_id': avatarId,
        'updated_at': DateTime.now().toIso8601String(),
      },
    );

    if (runQueueImmediately) {
      unawaited(processSyncQueue());
    }
  }

  /// Handles outgoing Groups (Create, Update, Delete)
  Future<bool> _processGroupSync(SyncQueueItem item) async {
    final headers = {'Content-Type': 'application/json'};

    switch (item.action) {
      case 'CREATE':
      case 'UPDATE':
        final bodyData = item.payload is String
            ? item.payload as String
            : jsonEncode(item.payload);

        appLog('🟡 [SYNC] Pushing group: ${item.action}');
        final response = await http.post(
          Uri.parse('$_baseUrl/groups'),
          headers: headers,
          body: bodyData,
        );
        appLog('🔵 [SYNC] Group response code: ${response.statusCode}');
        appLog('🔴 [SYNC] Group response body: ${response.body}');
        return response.statusCode == 200 || response.statusCode == 201;

      case 'DELETE':
        appLog('🟡 [SYNC] Deleting group ID: ${item.entityId}');
        final response = await http.delete(
          Uri.parse('$_baseUrl/groups/${item.entityId}'),
          headers: headers,
        );
        appLog('🔵 [SYNC] Group DELETE response code: ${response.statusCode}');
        appLog('🔴 [SYNC] Group DELETE response body: ${response.body}');
        return response.statusCode == 200 ||
            response.statusCode == 204 ||
            response.statusCode == 404;

      case 'EXIT':
        final bodyData = item.payload is String
            ? item.payload as String
            : jsonEncode(item.payload);

        appLog('🟡 [SYNC] Exiting group ID: ${item.entityId}');
        final response = await http.post(
          Uri.parse('$_baseUrl/groups/${item.entityId}/exit'),
          headers: headers,
          body: bodyData,
        );
        appLog('🔵 [SYNC] Group EXIT response code: ${response.statusCode}');
        return response.statusCode == 200 ||
            response.statusCode == 204 ||
            response.statusCode == 404;

      default:
        return false;
    }
  }

  Future<bool> _processTransactionSync(SyncQueueItem item) async {
    final headers = {'Content-Type': 'application/json'};

    switch (item.action) {
      case 'CREATE':
      case 'UPDATE':
        final bodyData = item.payload is String
            ? item.payload as String
            : jsonEncode(item.payload);

        appLog('🟡 [SYNC] Pushing transaction: ${item.action}');
        final response = await http.post(
          Uri.parse('$_baseUrl/transactions'),
          headers: headers,
          body: bodyData,
        );
        appLog('🔵 [SYNC] Transaction response code: ${response.statusCode}');
        return response.statusCode == 200 || response.statusCode == 201;

      case 'DELETE':
        appLog('🟡 [SYNC] Deleting transaction ID: ${item.entityId}');
        final response = await http.delete(
          Uri.parse('$_baseUrl/transactions/${item.entityId}'),
          headers: headers,
        );
        appLog(
          '🔵 [SYNC] Transaction DELETE response code: ${response.statusCode}',
        );
        return response.statusCode == 200 ||
            response.statusCode == 204 ||
            response.statusCode == 404;

      default:
        return false;
    }
  }

  Future<bool> _processAttachmentSync(SyncQueueItem item) async {
    if (item.action == 'DELETE') {
      appLog('🟡 [SYNC] Deleting attachment with ID: ${item.entityId}');
      final response = await http.delete(
        Uri.parse('$_baseUrl/attachments/${item.entityId}'),
        headers: {'Content-Type': 'application/json'},
      );
      final isSuccess =
          response.statusCode == 200 ||
          response.statusCode == 204 ||
          response.statusCode == 404;
      appLog('🔵 [SYNC] Attachment DELETE status code: ${response.statusCode}');
      return isSuccess;
    }

    // Check Wi-Fi restriction for heavy file uploads
    final syncWifiOnly = await PreferencesService.getSyncWifiOnly();
    if (syncWifiOnly) {
      final connectivityResults = await _connectivity.checkConnectivity();
      final isWifi = connectivityResults.contains(ConnectivityResult.wifi);
      if (!isWifi) {
        appLog(
          '⏸️ [SYNC] Skipping attachment upload (${item.id}): Wi-Fi only mode active.',
        );
        return false;
      }
    }

    if (item.payload == null) return false;

    appLog('🟡 [SYNC] Starting attachment sync for item ID: ${item.id}');

    final Map<String, dynamic> payloadMap = item.payload is String
        ? jsonDecode(item.payload as String)
        : Map<String, dynamic>.from(item.payload as Map);

    final AttachmentModel attachment = AttachmentModel.fromMap(payloadMap);

    if (item.action == 'CREATE') {
      int computedFileSize = 0;
      File? localFile;

      if (attachment.localPath != null && attachment.localPath!.isNotEmpty) {
        localFile = File(attachment.localPath!);
        if (!localFile.existsSync()) {
          appLog(
            '❌ [SYNC] Local file does not exist at path: ${attachment.localPath}',
          );
          return false;
        }
        computedFileSize = await localFile.length();
      }

      final currentUserId = FirebaseAuth.instance.currentUser?.uid;
      final String resolvedUserId =
          payloadMap['user_id'] ?? currentUserId ?? 'usr_test';

      appLog('🟡 [SYNC] Requesting presigned URL for: ${attachment.fileName}');
      final presignedResponse = await http.post(
        Uri.parse('$_baseUrl/attachments/presigned-url'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'user_id': resolvedUserId,
          'file_size': computedFileSize,
          'file_name': attachment.fileName,
          'transaction_id': attachment.transactionId,
        }),
      );

      if (presignedResponse.statusCode == 403) {
        appLog('🚫 [SYNC] Cloud storage quota exceeded on server.');
        if (resolvedUserId.isNotEmpty && resolvedUserId != 'usr_test') {
          unawaited(pullRemoteUserProfile(resolvedUserId));
        }
        return false;
      }

      if (presignedResponse.statusCode != 200) {
        appLog('❌ [SYNC] Failed to get presigned URL');
        return false;
      }

      final presignedData = jsonDecode(presignedResponse.body);
      final String fullUploadUrl = presignedData['full_upload_url'];
      final String? thumbUploadUrl = presignedData['thumb_upload_url'];
      final String cloudUrl = presignedData['cloud_url'];
      final String cloudThumbnailUrl =
          presignedData['cloud_thumbnail_url'] ?? '';

      final bool isPdf =
          attachment.fileName.toLowerCase().endsWith('.pdf') ||
          attachment.fileType == 'application/pdf';
      final String fileContentType = isPdf ? 'application/pdf' : 'image/jpeg';

      if (localFile != null) {
        final Uint8List fullBytes = await localFile.readAsBytes();
        final uploadRes = await http.put(
          Uri.parse(fullUploadUrl),
          headers: {'Content-Type': fileContentType},
          body: fullBytes,
        );

        if (uploadRes.statusCode != 200) {
          appLog('❌ [SYNC] Full file R2 upload failed');
          return false;
        }
      }

      if (thumbUploadUrl != null &&
          thumbUploadUrl.isNotEmpty &&
          attachment.localThumbnailPath != null &&
          attachment.localThumbnailPath!.isNotEmpty) {
        final File thumbFile = File(attachment.localThumbnailPath!);
        if (thumbFile.existsSync()) {
          final Uint8List thumbBytes = await thumbFile.readAsBytes();
          await http.put(
            Uri.parse(thumbUploadUrl),
            headers: {'Content-Type': 'image/png'},
            body: thumbBytes,
          );
        }
      }

      final bool hasThumb =
          attachment.localThumbnailPath != null &&
          attachment.localThumbnailPath!.isNotEmpty &&
          File(attachment.localThumbnailPath!).existsSync();

      final confirmResponse = await http.post(
        Uri.parse('$_baseUrl/attachments/confirm'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'id': attachment.id,
          'user_id': resolvedUserId,
          'transaction_id': attachment.transactionId,
          'file_name': attachment.fileName,
          'file_size': computedFileSize,
          'cloud_url': cloudUrl,
          'cloud_thumbnail_url': hasThumb ? cloudThumbnailUrl : null,
          'file_type': isPdf
              ? 'application/pdf'
              : (attachment.fileType ?? 'image/jpeg'),
        }),
      );

      if (confirmResponse.statusCode == 200 ||
          confirmResponse.statusCode == 201) {
        appLog('✅ [SYNC] Attachment sync complete and confirmed!');
        return true;
      } else {
        return false;
      }
    }

    return false;
  }

  Future<void> clearQueue() async {
    final db = await _database.database;
    await db.delete('sync_queue');
    appLog('🧹 [SYNC] Sync queue table cleared completely.');
  }

  Future<void> clearQueueItem(int queueItemId) async {
    await _database.deleteSyncQueueItem(queueItemId);
    appLog('🧹 [SYNC] Removed item $queueItemId from sync queue.');
  }

  Future<void> stopAndReset() async {
    await _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    _isSyncing = false;
    _isPulling = false;
    _isRunningTargetedPull = false;
    _lastTargetedPullAt = null;
    _lastLedgerFingerprints.clear();
    _lastLedgerCheckAt = null;
    await Future.delayed(const Duration(milliseconds: 100));
  }

  /// Deletes remote SQL rows, R2 attachment files, and resets local subscription state
  Future<void> deleteAccountData(String userId) async {
    if (userId.isEmpty) return;

    appLog('🗑️ [SYNC] Deleting remote account data & R2 files for: $userId');

    final response = await http
        .delete(
          Uri.parse('$_baseUrl/user/account/$userId'),
          headers: {'Content-Type': 'application/json'},
        )
        .timeout(const Duration(seconds: 20));

    appLog('🔵 [SYNC] Delete account response code: ${response.statusCode}');
    appLog('🔴 [SYNC] Delete account response body: ${response.body}');

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Failed to delete remote account data (${response.statusCode})',
      );
    }

    // Reset in-memory subscription notifier so active plan UI clears immediately
    SubscriptionService.instance.activePlanNotifier.value = 'Free';
  }

  void resumeSync() {
    _isSyncing = false;
    if (!kIsWeb) {
      initializeAutoSync();
    }
  }

  bool _isPulling = false;
  bool _isRunningTargetedPull = false;
  DateTime? _lastTargetedPullAt;

  /// Pulls personal transactions, attachments, contacts, groups, and shared transactions
  Future<bool> pullRemoteData(String userId, {bool force = false}) async {
    if (_isPulling) return false;
    _isPulling = true;

    try {
      if (!force) {
        final isHydrated =
            await PreferencesService.isInitialHydrationComplete();
        if (isHydrated) {
          debugPrint(
            '⏭️ [SYNC] Skipping full remote pull (initial hydration already complete).',
          );
          return true;
        }
      }

      isInitialHydrating.value = true;

      bool txOk = false;
      List<AttachmentModel> attachments = [];

      // 1. Personal transactions & attachments (isolated)
      try {
        final cacheBuster = DateTime.now().millisecondsSinceEpoch;
        final uri = Uri.parse(
          '$_baseUrl/transactions?user_id=$userId&_cb=$cacheBuster',
        );

        final response = await http
            .get(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'Cache-Control': 'no-cache, no-store, must-revalidate',
                'Pragma': 'no-cache',
                'Expires': '0',
                'X-User-Id': userId,
              },
            )
            .timeout(const Duration(seconds: 15));

        if (response.statusCode == 200) {
          final dynamic decoded = jsonDecode(response.body);
          final List<dynamic> rawList = decoded is List
              ? decoded
              : (decoded is Map && decoded['transactions'] is List)
              ? decoded['transactions'] as List<dynamic>
              : (decoded is Map && decoded['data'] is List)
              ? decoded['data'] as List<dynamic>
              : [];

          debugPrint(
            '📥 [SYNC] Fetched ${rawList.length} raw transaction rows from server for $userId',
          );
          final List<TransactionModel> transactions = [];
          final Map<String, Set<int>> remoteAttachmentIdsByTx = {};

          for (var item in rawList) {
            final Map<String, dynamic> map = Map<String, dynamic>.from(item);
            final String txId = (map['id'] ?? '').toString();
            final List<AttachmentModel> itemAttachments = [];

            if (txId.isNotEmpty) {
              remoteAttachmentIdsByTx.putIfAbsent(txId, () => <int>{});
            }

            if (map['attachments'] != null && map['attachments'] is List) {
              for (var aMap in (map['attachments'] as List)) {
                final att = AttachmentModel.fromMap(
                  Map<String, dynamic>.from(aMap),
                );
                itemAttachments.add(att);
                attachments.add(att);
                if (txId.isNotEmpty && att.id != null) {
                  remoteAttachmentIdsByTx[txId]!.add(att.id!);
                }
              }
            }

            transactions.add(
              TransactionModel.fromMap(map, attachments: itemAttachments),
            );
          }

          await _reconcileDeletedRemoteAttachments(remoteAttachmentIdsByTx);

          await _database.hydrateDatabaseFromRemote(
            transactions: transactions,
            attachments: attachments,
          );

          await _attachmentService.recalculateAndPersistStorageUsed();
          txOk = true;
          debugPrint(
            '✅ [SYNC] Successfully restored ${transactions.length} transactions and ${attachments.length} attachments.',
          );
        } else {
          debugPrint(
            '❌ [SYNC] Failed to fetch remote transactions. Code: ${response.statusCode} Body: ${response.body}',
          );
        }
      } catch (e, stack) {
        debugPrint('❌ [SYNC] Transactions hydration error: $e\n$stack');
      }

      // 2. Contacts & Groups in parallel (must finish before shared_transactions for FK safety)
      bool contactsOk = false;
      bool groupsOk = false;
      try {
        final results = await Future.wait<bool>([
          pullRemoteContacts(userId),
          pullRemoteGroups(userId),
        ]);
        contactsOk = results[0];
        groupsOk = results[1];
      } catch (e, stack) {
        debugPrint(
          '❌ [SYNC] Parallel contacts/groups hydration error: $e\n$stack',
        );
      }

      // 3. Shared ledger transactions (isolated)
      bool sharedOk = false;
      try {
        sharedOk = await pullRemoteSharedTransactions(userId);
      } catch (e, stack) {
        debugPrint('❌ [SYNC] Shared transactions hydration error: $e\n$stack');
      }

      // 4. User profile, plan & quotas (isolated)
      try {
        await pullRemoteUserProfile(userId, notifyListeners: false);
      } catch (e, stack) {
        debugPrint('❌ [SYNC] User profile hydration error: $e\n$stack');
      }

      // Notify all screens to refresh data immediately
      onDataChanged.value++;

      // 5. Download missing thumbnails after hydration (isolated)
      if (!kIsWeb && attachments.isNotEmpty) {
        try {
          await _downloadMissingThumbnails(attachments);
        } catch (e, stack) {
          debugPrint('❌ [SYNC] Thumbnail download error: $e\n$stack');
        }
      }

      final allCoreSynced = txOk && contactsOk && groupsOk && sharedOk;
      if (allCoreSynced) {
        await PreferencesService.saveLastSyncedAt(
          DateTime.now().millisecondsSinceEpoch,
        );
        await PreferencesService.setInitialHydrationComplete(true);
      } else {
        debugPrint(
          '⚠️ [SYNC] Partial hydration (tx: $txOk, contacts: $contactsOk, groups: $groupsOk, shared: $sharedOk) — will retry remaining tables on next launch.',
        );
      }

      return allCoreSynced;
    } catch (e, stack) {
      debugPrint('❌ [SYNC] Error during pullRemoteData: $e\n$stack');
      return false;
    } finally {
      isInitialHydrating.value = false;
      _isPulling = false;
    }
  }

  bool _isDownloadingThumbnails = false;

  Future<void> _downloadMissingThumbnails(
    List<AttachmentModel> attachments,
  ) async {
    if (_isDownloadingThumbnails) return;
    _isDownloadingThumbnails = true;

    try {
      final db = await _database.database;
      final List<AttachmentModel> toDownload = [];

      for (final att in attachments) {
        String? existingPath = att.localThumbnailPath;
        if ((existingPath == null || existingPath.isEmpty) && att.id != null) {
          final rows = await db.query(
            'attachments',
            columns: ['local_thumbnail_path'],
            where: 'id = ?',
            whereArgs: [att.id],
            limit: 1,
          );
          if (rows.isNotEmpty) {
            existingPath = rows.first['local_thumbnail_path'] as String?;
          }
        }

        final hasLocalThumb =
            existingPath != null &&
            existingPath.isNotEmpty &&
            File(existingPath).existsSync();

        if (!hasLocalThumb &&
            ((att.cloudThumbnailUrl != null &&
                    att.cloudThumbnailUrl!.isNotEmpty) ||
                (att.cloudUrl != null && att.cloudUrl!.isNotEmpty))) {
          toDownload.add(att);
        }
      }

      // Download in concurrent batches of 5 for faster initial hydration
      const int batchSize = 5;
      for (int i = 0; i < toDownload.length; i += batchSize) {
        final batch = toDownload.skip(i).take(batchSize);
        await Future.wait(
          batch.map((att) async {
            try {
              appLog('📥 [SYNC] Downloading thumbnail for: ${att.fileName}');
              final savedPath = await _attachmentService.downloadThumbnailFile(
                att,
              );
              appLog('✅ [SYNC] Thumbnail saved locally at: $savedPath');
            } catch (e) {
              appLog(
                '❌ [SYNC] Failed thumbnail download for ${att.fileName}: $e',
              );
            }
          }),
        );
      }

      onDataChanged.value++;
    } finally {
      _isDownloadingThumbnails = false;
    }
  }

  Future<void> _reconcileDeletedRemoteAttachments(
    Map<String, Set<int>> remoteAttachmentIdsByTx,
  ) async {
    if (remoteAttachmentIdsByTx.isEmpty) return;

    final db = await _database.database;
    for (final entry in remoteAttachmentIdsByTx.entries) {
      final String txId = entry.key;
      final Set<int> activeRemoteIds = entry.value;

      final localRows = await db.query(
        'attachments',
        columns: ['id', 'local_path', 'local_thumbnail_path', 'is_synced'],
        where: 'transaction_id = ? AND is_synced = 1',
        whereArgs: [txId],
      );

      for (final row in localRows) {
        final int? localId = row['id'] as int?;
        if (localId == null || activeRemoteIds.contains(localId)) continue;

        if (!kIsWeb) {
          for (final col in ['local_path', 'local_thumbnail_path']) {
            final String? filePath = row[col] as String?;
            if (filePath != null && filePath.isNotEmpty) {
              try {
                final f = File(filePath);
                if (f.existsSync()) {
                  f.deleteSync();
                }
              } catch (_) {}
            }
          }
        }

        await db.delete('attachments', where: 'id = ?', whereArgs: [localId]);
      }
    }
  }

  /// Background thumbnail refresh after initial load on mobile
  void scheduleBackgroundThumbnailSync() {
    if (kIsWeb) return;
    unawaited(() async {
      try {
        final db = await _database.database;
        final rows = await db.query(
          'attachments',
          where:
              'is_deleted = 0 AND (local_thumbnail_path IS NULL OR local_thumbnail_path = \'\')',
        );
        if (rows.isEmpty) return;
        final missing = rows.map((r) => AttachmentModel.fromMap(r)).toList();
        await _downloadMissingThumbnails(missing);
      } catch (e) {
        appLog('⚠️ [SYNC] Background thumbnail refresh error: $e');
      }
    }());
  }

  Future<bool> pullRemoteContacts(String userId) async {
    try {
      final cacheBuster = DateTime.now().millisecondsSinceEpoch;
      final uri = Uri.parse(
        '$_baseUrl/contacts?user_id=$userId&_cb=$cacheBuster',
      );

      final response = await http
          .get(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Cache-Control': 'no-cache, no-store, must-revalidate',
              'Pragma': 'no-cache',
              'Expires': '0',
              'X-User-Id': userId,
            },
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        appLog(
          '❌ [SYNC] Failed to fetch remote contacts. Code: ${response.statusCode}',
        );
        return false;
      }

      final List<dynamic> rawList = jsonDecode(response.body);
      final List<Map<String, dynamic>> remoteContacts = rawList
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();

      await _database.hydrateContactsFromRemote(remoteContacts);
      appLog(
        '✅ [SYNC] Successfully hydrated ${remoteContacts.length} contacts.',
      );

      return true;
    } on TimeoutException {
      appLog('⏱️ [SYNC] pullRemoteContacts timed out after 15 seconds.');
      return false;
    } catch (e) {
      appLog('❌ [SYNC] Error during pullRemoteContacts: $e');
      return false;
    }
  }

  Future<bool> pullRemoteGroups(String userId) async {
    try {
      final cacheBuster = DateTime.now().millisecondsSinceEpoch;
      final uri = Uri.parse(
        '$_baseUrl/groups?user_id=${Uri.encodeComponent(userId)}&_cb=$cacheBuster',
      );

      final response = await http
          .get(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Cache-Control': 'no-cache, no-store, must-revalidate',
              'Pragma': 'no-cache',
              'Expires': '0',
              'X-User-Id': userId,
            },
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        appLog(
          '❌ [SYNC] Failed to fetch remote groups. Code: ${response.statusCode}',
        );
        return false;
      }

      final dynamic decoded = jsonDecode(response.body);
      final List<dynamic> rawList = decoded is List
          ? decoded
          : (decoded is Map && decoded['groups'] is List)
          ? decoded['groups'] as List<dynamic>
          : (decoded is Map && decoded['data'] is List)
          ? decoded['data'] as List<dynamic>
          : [];

      final List<GroupModel> remoteGroups = rawList.map((item) {
        final map = Map<String, dynamic>.from(item as Map);
        final rawMembers = map['members'] is List
            ? (map['members'] as List)
            : const [];
        final members = rawMembers
            .map(
              (m) =>
                  GroupMemberModel.fromMap(Map<String, dynamic>.from(m as Map)),
            )
            .toList();
        return GroupModel.fromMap(map, members: members);
      }).toList();

      await _database.hydrateGroupsFromRemote(remoteGroups);
      appLog(
        '✅ [SYNC] Successfully hydrated ${remoteGroups.length} remote groups.',
      );
      return true;
    } on TimeoutException {
      appLog('⏱️ [SYNC] pullRemoteGroups timed out after 15 seconds.');
      return false;
    } catch (e, stack) {
      appLog('❌ [SYNC] Error during pullRemoteGroups: $e\n$stack');
      return false;
    }
  }

  Future<void> _runTargetedPull(String userId, String? syncType) async {
    final now = DateTime.now();
    if (_isRunningTargetedPull) return;
    if (_lastTargetedPullAt != null &&
        now.difference(_lastTargetedPullAt!) < const Duration(seconds: 2)) {
      return;
    }

    _isRunningTargetedPull = true;
    _lastTargetedPullAt = now;

    try {
      switch (syncType) {
        case 'groups':
        case 'group_members':
          appLog(
            '🎯 [SYNC] Targeted pull -> groups only (syncType: $syncType)',
          );
          await pullRemoteGroups(userId);
          break;
        case 'shared_transactions':
          appLog('🎯 [SYNC] Targeted pull -> shared_transactions only');
          await pullRemoteSharedTransactions(userId);
          break;
        case 'transactions':
          await pullRemoteData(userId, force: true);
          return;
        case 'attachments':
          await pullRemoteData(userId, force: true);
          return;
        case 'contacts':
          await pullRemoteContacts(userId);
          break;
        case 'profile':
          await pullRemoteUserProfile(userId, notifyListeners: false);
          break;
        default:
          await pullRemoteGroups(userId);
          await pullRemoteContacts(userId);
          await pullRemoteSharedTransactions(userId);
          break;
      }

      onDataChanged.value++;
    } finally {
      _isRunningTargetedPull = false;
    }
  }

  /// Handles incoming FCM silent data messages (`action: SYNC_DATA`)
  Future<void> handleSilentSyncMessage(Map<String, dynamic> data) async {
    final action = data['action']?.toString();
    if (action != 'SYNC_DATA') return;

    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null || userId.isEmpty) return;

    final syncType = data['sync_type']?.toString();
    appLog(
      '📩 [SYNC] Received FCM SYNC_DATA (sync_type: ${syncType ?? 'all'})',
    );

    await _runTargetedPull(userId, syncType);
  }

  /// Handles incoming WebSocket `ledger_event` messages
  Future<void> handleLedgerEvent(Map<String, dynamic> message) async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null || userId.isEmpty) return;

    final entity = message['entity']?.toString();
    final eventName = message['event']?.toString() ?? 'unknown';
    final dataMap = message['data'] is Map ? message['data'] as Map : null;
    final recordId =
        (message['entity_id'] ??
                message['id'] ??
                dataMap?['id'] ??
                dataMap?['group_id'] ??
                '')
            .toString();

    appLog('⚡ [WS-SYNC] Received $eventName (entity: ${entity ?? 'all'})');

    if (_wasRecentlyPushedByThisDevice(entity, recordId)) {
      appLog('⏭️ [WS-SYNC] Skipping pull for self-pushed $entity:$recordId');
      return;
    }

    await _runTargetedPull(userId, entity);
  }

  final Map<String, String> _lastLedgerFingerprints = {};
  DateTime? _lastLedgerCheckAt;

  /// Checks lightweight /ledger-check fingerprint and pulls only changed ledger tables
  Future<void> catchUpSyncIfNeeded(String userId) async {
    if (userId.isEmpty) return;

    final isHydrated = await PreferencesService.isInitialHydrationComplete();
    if (!isHydrated) {
      await pullRemoteData(userId);
      return;
    }

    if (_isPulling || _isRunningTargetedPull) return;

    if (WebSocketService.instance.isConnected) {
      appLog('⏭️ [SYNC] Skipping /ledger-check (WebSocket connected).');
      return;
    }

    final now = DateTime.now();
    if (_lastLedgerCheckAt != null &&
        now.difference(_lastLedgerCheckAt!) < const Duration(seconds: 5)) {
      return;
    }
    _lastLedgerCheckAt = now;

    try {
      final cacheBuster = now.millisecondsSinceEpoch;
      final uri = Uri.parse(
        '$_baseUrl/ledger-check?user_id=${Uri.encodeComponent(userId)}&_cb=$cacheBuster',
      );

      final response = await http
          .get(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Cache-Control': 'no-cache, no-store, must-revalidate',
              'Pragma': 'no-cache',
              'Expires': '0',
              'X-User-Id': userId,
            },
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        appLog(
          '⚠️ [SYNC] /ledger-check returned ${response.statusCode}; skipping catch-up pull.',
        );
        return;
      }

      final Map<String, dynamic> remote = Map<String, dynamic>.from(
        jsonDecode(response.body) as Map,
      );

      final String contactsFp = (remote['contacts'] ?? '').toString();
      final String groupsFp = (remote['groups'] ?? '').toString();
      final String sharedFp = (remote['shared_transactions'] ?? '').toString();

      final bool contactsChanged =
          contactsFp.isNotEmpty &&
          _lastLedgerFingerprints['contacts'] != contactsFp;
      final bool groupsChanged =
          groupsFp.isNotEmpty && _lastLedgerFingerprints['groups'] != groupsFp;
      final bool sharedChanged =
          sharedFp.isNotEmpty &&
          _lastLedgerFingerprints['shared_transactions'] != sharedFp;

      if (!contactsChanged && !groupsChanged && !sharedChanged) {
        appLog('⚡ [SYNC] /ledger-check: no ledger changes detected.');
        return;
      }

      appLog(
        '🔄 [SYNC] /ledger-check detected changes (contacts: $contactsChanged, groups: $groupsChanged, shared: $sharedChanged)',
      );

      bool anyUpdated = false;

      if (contactsChanged) {
        final ok = await pullRemoteContacts(userId);
        if (ok) {
          _lastLedgerFingerprints['contacts'] = contactsFp;
          anyUpdated = true;
        }
      }

      if (groupsChanged) {
        final ok = await pullRemoteGroups(userId);
        if (ok) {
          _lastLedgerFingerprints['groups'] = groupsFp;
          anyUpdated = true;
        }
      }

      if (sharedChanged) {
        final ok = await pullRemoteSharedTransactions(userId);
        if (ok) {
          _lastLedgerFingerprints['shared_transactions'] = sharedFp;
          anyUpdated = true;
        }
      }

      if (anyUpdated) {
        onDataChanged.value++;
      }
    } catch (e) {
      appLog('⚠️ [SYNC] /ledger-check error: $e');
    }
  }

  /// Pulls all shared transactions involving the current user (1-to-1 or group splits)
  Future<bool> pullRemoteSharedTransactions(String userId) async {
    try {
      final cacheBuster = DateTime.now().millisecondsSinceEpoch;
      final uri = Uri.parse(
        '$_baseUrl/shared-transactions?user_id=$userId&_cb=$cacheBuster',
      );

      final response = await http
          .get(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Cache-Control': 'no-cache, no-store, must-revalidate',
              'Pragma': 'no-cache',
              'Expires': '0',
              'X-User-Id': userId,
            },
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        appLog(
          '❌ [SYNC] Failed to fetch remote shared transactions. Code: ${response.statusCode}',
        );
        return false;
      }

      final List<dynamic> rawList = jsonDecode(response.body);
      final List<SharedTransactionModel> remoteSharedTxs = rawList
          .map(
            (item) => SharedTransactionModel.fromMap(
              Map<String, dynamic>.from(item as Map),
            ),
          )
          .toList();

      if (remoteSharedTxs.isNotEmpty) {
        await _database.hydrateSharedTransactionsFromRemote(remoteSharedTxs);
        appLog(
          '✅ [SYNC] Restored ${remoteSharedTxs.length} shared transactions.',
        );
      }

      return true;
    } on TimeoutException {
      appLog(
        '⏱️ [SYNC] pullRemoteSharedTransactions timed out after 15 seconds.',
      );
      return false;
    } catch (e) {
      appLog('❌ [SYNC] Error during pullRemoteSharedTransactions: $e');
      return false;
    }
  }

  Future<void> pullRemoteUserProfile(
    String userId, {
    bool notifyListeners = true,
  }) async {
    try {
      final res = await http.get(
        Uri.parse('$_baseUrl/users/profile?user_id=$userId'),
        headers: {'Content-Type': 'application/json'},
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data != null && data is Map<String, dynamic>) {
          final db = await DatabaseHelper.instance.database;
          final now = DateTime.now().toIso8601String();

          final String displayName =
              (data['display_name'] as String?)?.isNotEmpty == true
              ? data['display_name']
              : '${data['first_name'] ?? ''} ${data['last_name'] ?? ''}'.trim();

          final int? avatarId = data['avatar_id'] is int
              ? data['avatar_id'] as int
              : int.tryParse(data['avatar_id']?.toString() ?? '');

          final String remotePlan =
              (data['plan'] as String?)?.isNotEmpty == true
              ? data['plan']
              : 'Free';

          final double? remoteStorageUsed = data['storage_used_mb'] != null
              ? double.tryParse(data['storage_used_mb'].toString())
              : null;

          final double? remoteStorageLimit = data['storage_limit_mb'] != null
              ? double.tryParse(data['storage_limit_mb'].toString())
              : null;

          final int? remoteAiCreditsUsed = data['ai_credits_used'] != null
              ? int.tryParse(data['ai_credits_used'].toString())
              : null;

          final int? remoteAiCreditsLimit = data['ai_credits_limit'] != null
              ? int.tryParse(data['ai_credits_limit'].toString())
              : null;

          await db.rawInsert(
            '''
            INSERT INTO users (
              id, email, display_name, avatar_id, plan, is_logged_in,
              storage_used_mb, storage_limit_mb,
              ai_credits_used, ai_credits_limit, updated_at
            )
            VALUES (?, ?, ?, ?, ?, 1, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
              display_name = excluded.display_name,
              avatar_id = excluded.avatar_id,
              plan = COALESCE(excluded.plan, users.plan),
              is_logged_in = 1,
              storage_limit_mb = COALESCE(excluded.storage_limit_mb, users.storage_limit_mb),
              ai_credits_used = COALESCE(excluded.ai_credits_used, users.ai_credits_used),
              ai_credits_limit = COALESCE(excluded.ai_credits_limit, users.ai_credits_limit),
              updated_at = excluded.updated_at
          ''',
            [
              userId,
              data['email'] ?? '',
              displayName.isNotEmpty ? displayName : 'User',
              avatarId ?? 1,
              remotePlan,
              remoteStorageUsed ?? 0.0,
              remoteStorageLimit ?? 100.0,
              remoteAiCreditsUsed ?? 0,
              remoteAiCreditsLimit ?? 200,
              now,
            ],
          );

          SubscriptionService.instance.activePlanNotifier.value = remotePlan;
          if (notifyListeners) {
            onDataChanged.value++;
          }

          debugPrint(
            "✅ [SYNC] Downloaded user profile locally: $displayName (plan: $remotePlan, storage: ${remoteStorageUsed ?? 0.0}MB / ${remoteStorageLimit ?? 100.0}MB)",
          );
        }
      } else if (res.statusCode == 404) {
        final user = FirebaseAuth.instance.currentUser;
        await ensureUserProfileOnSignIn(
          userId: userId,
          email: user?.email,
          displayName: user?.displayName,
        );
      }
    } catch (e) {
      debugPrint("⚠️ [SYNC] Failed to pull remote profile: $e");
    }
  }

  Future<void> bootstrapUserSessionIfEmpty(String userId) async {
    final db = await DatabaseHelper.instance.database;

    // Direct SQLite query without needing Sqflite class
    final existingUsers = await db.query(
      'users',
      where: 'is_logged_in = ?',
      whereArgs: [1],
      limit: 1,
    );

    //If local record exists, do NOT fetch over the network test123
    if (existingUsers.isNotEmpty) {
      /*debugPrint(
        "⚡ [SYNC] Local user session already exists in SQLite. Skipping network pull.",
      );*/
      return;
    }

    // Only pull from remote on fresh installs or when the table is empty test123
    /* debugPrint(
      "🌐 [SYNC] Local users table is empty. Fetching from remote backend...",
    );*/
    await pullRemoteUserProfile(userId);
  }

  Future<void> ensureUserProfileOnSignIn({
    required String userId,
    String? email,
    String? displayName,
    int avatarId = 1,
  }) async {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty) return;

    if (_ensuringProfileUids.contains(cleanUid)) {
      debugPrint('⏭️ [PROFILE-SYNC] Already ensuring profile for: $cleanUid');
      return;
    }

    _ensuringProfileUids.add(cleanUid);
    debugPrint(
      '🚀 [PROFILE-SYNC] ensureUserProfileOnSignIn called for: $cleanUid',
    );

    try {
      final uri = Uri.parse(
        '$_baseUrl/user/profile?user_id=${Uri.encodeComponent(cleanUid)}',
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 15));
      debugPrint(
        '🔍 [PROFILE-SYNC] GET /user/profile code: ${res.statusCode}, body: ${res.body}',
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        await DatabaseHelper.instance.updateActiveUserProfile(
          displayName:
              (data['display_name'] as String?) ?? displayName ?? 'User',
          avatarId: (data['avatar_id'] as int?) ?? avatarId,
          userId: cleanUid,
        );
        return;
      }

      if (res.statusCode == 404) {
        await syncUserProfileOnline(
          displayName: displayName ?? 'User',
          avatarId: avatarId,
          email: email,
          runQueueImmediately: false,
        );
        final queueResult = await processSyncQueue();
        debugPrint('📦 [PROFILE-SYNC] processSyncQueue result: $queueResult');
      }
    } catch (e, stack) {
      debugPrint(
        '❌ [PROFILE-SYNC] ensureUserProfileOnSignIn error: $e\n$stack',
      );
    } finally {
      _ensuringProfileUids.remove(cleanUid);
    }
  }
}
