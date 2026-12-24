import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import '../database/database_helper.dart';
import '../utils/app_logger.dart';
import 'sync_service.dart';

class InsufficientAiCreditsException implements Exception {
  final String message;
  final int requiredCredits;
  final int remainingCredits;

  InsufficientAiCreditsException({
    required this.message,
    required this.requiredCredits,
    required this.remainingCredits,
  });

  @override
  String toString() => message;
}

class AiCreditCheckResult {
  final bool isAllowed;
  final int requiredCredits;
  final int remainingCredits;
  final int usedCredits;
  final int limitCredits;
  final String? errorMessage;

  const AiCreditCheckResult({
    required this.isAllowed,
    required this.requiredCredits,
    required this.remainingCredits,
    required this.usedCredits,
    required this.limitCredits,
    this.errorMessage,
  });
}

class AiCreditService {
  // --- Singleton Implementation ---
  static final AiCreditService _instance = AiCreditService._internal();
  factory AiCreditService() => _instance;
  AiCreditService._internal();
  // ---------------------------------

  static const int costPerTextMessage = 1;
  static const int costPerImageOrPage = 10;

  final DatabaseHelper _database = DatabaseHelper.instance;

  /// Counts the number of pages in a PDF file from its local [filePath] or [bytes].
  /// Returns at least 1 for any valid PDF.
  Future<int> countPdfPages({String? filePath, Uint8List? bytes}) async {
    try {
      Uint8List? pdfBytes = bytes;
      if (pdfBytes == null && filePath != null && filePath.isNotEmpty) {
        final file = File(filePath);
        if (await file.exists()) {
          pdfBytes = await file.readAsBytes();
        }
      }

      if (pdfBytes == null || pdfBytes.isEmpty) return 1;

      // Decode with allowInvalid so binary image streams inside the PDF don't throw
      final content = latin1.decode(pdfBytes, allowInvalid: true);

      // Match `/Type /Page` (excluding `/Type /Pages` catalog nodes)
      final matches = RegExp(r'/Type\s*/Page\b').allMatches(content);
      final count = matches.length;

      return count > 0 ? count : 1;
    } catch (e) {
      appLog('⚠️ [AI_CREDITS] Failed to count PDF pages, defaulting to 1: $e');
      return 1;
    }
  }

  /// Calculates total image + PDF page units from a list of attached file paths.
  /// - Each image counts as 1 unit (10 credits)
  /// - Each PDF counts as N pages (10 credits per page)
  Future<int> countAttachmentUnits(List<String> filePaths) async {
    int totalUnits = 0;

    for (final path in filePaths) {
      if (path.toLowerCase().endsWith('.pdf')) {
        totalUnits += await countPdfPages(filePath: path);
      } else {
        totalUnits += 1;
      }
    }

    return totalUnits;
  }

  /// Calculates the total credit cost for an AI request.
  int calculateCost({
    bool hasText = true,
    int imageOrPageCount = 0,
    bool chargeTextAlongsideAttachments = false,
  }) {
    if (imageOrPageCount > 0) {
      final attachmentCost = imageOrPageCount * costPerImageOrPage;
      return chargeTextAlongsideAttachments && hasText
          ? attachmentCost + costPerTextMessage
          : attachmentCost;
    }

    return hasText ? costPerTextMessage : 0;
  }

  /// Reads the current local SQLite credit balance without hitting the network.
  Future<({int used, int limit, int remaining})> getLocalCreditBalance() async {
    final session = await _database.getActiveUserSession();
    final int used = (session?['ai_credits_used'] as num?)?.toInt() ?? 0;
    final int limit = (session?['ai_credits_limit'] as num?)?.toInt() ?? 10000;
    final int remaining = (limit - used).clamp(0, limit);

    return (used: used, limit: limit, remaining: remaining);
  }

  /// Pre-flight check run BEFORE making any network call to Gemini.
  /// Pass [attachmentPaths] directly and this method will count images & PDF pages automatically.
  Future<AiCreditCheckResult> checkCanSend({
    bool hasText = true,
    List<String> attachmentPaths = const [],
    int? overrideAttachmentUnits,
  }) async {
    final totalUnits =
        overrideAttachmentUnits ?? await countAttachmentUnits(attachmentPaths);
    final requiredCredits = calculateCost(
      hasText: hasText,
      imageOrPageCount: totalUnits,
    );

    final balance = await getLocalCreditBalance();

    if (requiredCredits <= 0) {
      return AiCreditCheckResult(
        isAllowed: true,
        requiredCredits: 0,
        remainingCredits: balance.remaining,
        usedCredits: balance.used,
        limitCredits: balance.limit,
      );
    }

    if ((balance.used + requiredCredits) > balance.limit) {
      return AiCreditCheckResult(
        isAllowed: false,
        requiredCredits: requiredCredits,
        remainingCredits: balance.remaining,
        usedCredits: balance.used,
        limitCredits: balance.limit,
        errorMessage: balance.remaining == 0
            ? "You've used all ${balance.limit} AI credits on your current plan."
            : "This action needs $requiredCredits AI credits, but you only have ${balance.remaining} left.",
      );
    }

    return AiCreditCheckResult(
      isAllowed: true,
      requiredCredits: requiredCredits,
      remainingCredits: balance.remaining,
      usedCredits: balance.used,
      limitCredits: balance.limit,
    );
  }

  /// Deducts [creditsUsed] locally in SQLite after a successful Gemini API call
  /// and enqueues a lightweight sync action so MySQL stays updated for reinstalls.
  Future<void> recordUsage({
    required int creditsUsed,
    String? userId,
  }) async {
    if (creditsUsed <= 0) return;

    final session = await _database.getActiveUserSession();
    final resolvedUid =
        userId ??
        FirebaseAuth.instance.currentUser?.uid ??
        session?['id']?.toString();

    if (resolvedUid == null || resolvedUid.isEmpty) {
      appLog('⚠️ [AI_CREDITS] Skipped local save: no active user ID found.');
      return;
    }

    final int currentUsed = (session?['ai_credits_used'] as num?)?.toInt() ?? 0;
    final int limit = (session?['ai_credits_limit'] as num?)?.toInt() ?? 10000;
    final int newUsed = currentUsed + creditsUsed;

    // 1. Update local SQLite immediately
    await _database.updateUserAiCredits(
      uid: resolvedUid,
      aiCreditsUsed: newUsed,
      aiCreditsLimit: limit,
    );

    // 2. Notify ProfileScreen UI immediately
    SyncService.onDataChanged.value++;

    // 3. Queue sync to PHP/MySQL backend (coalesces automatically in sync_queue)
    await _database.enqueueSyncAction(
      entityType: 'ai_credits',
      entityId: resolvedUid,
      action: 'UPDATE',
      payload: {
        'user_id': resolvedUid,
        'ai_credits_used': newUsed,
        'updated_at': DateTime.now().toIso8601String(),
      },
    );

    appLog(
      '✅ [AI_CREDITS] Recorded +$creditsUsed credits -> $newUsed / $limit',
    );
  }

  /// Persists the updated credit counts returned from the server
  /// and notifies open UI screens via [SyncService.onDataChanged].
  Future<void> syncCreditsFromResponse(
    Map<String, dynamic> apiResponse, {
    String? userId,
  }) async {
    final rawUsed = apiResponse['ai_credits_used'];
    final rawLimit = apiResponse['ai_credits_limit'];

    if (rawUsed == null && rawLimit == null) return;

    final int? parsedUsed = rawUsed is int
        ? rawUsed
        : int.tryParse(rawUsed?.toString() ?? '');
    final int? parsedLimit = rawLimit is int
        ? rawLimit
        : int.tryParse(rawLimit?.toString() ?? '');

    if (parsedUsed == null) return;

    final session = await _database.getActiveUserSession();
    final resolvedUid =
        userId ??
        FirebaseAuth.instance.currentUser?.uid ??
        session?['id']?.toString();

    if (resolvedUid == null || resolvedUid.isEmpty) {
      appLog('⚠️ [AI_CREDITS] Skipped local save: no active user ID found.');
      return;
    }

    await _database.updateUserAiCredits(
      uid: resolvedUid,
      aiCreditsUsed: parsedUsed,
      aiCreditsLimit: parsedLimit,
    );

    SyncService.onDataChanged.value++;

    appLog(
      '✅ [AI_CREDITS] Synced balance: $parsedUsed / ${parsedLimit ?? session?['ai_credits_limit'] ?? 10000}',
    );
  }
}