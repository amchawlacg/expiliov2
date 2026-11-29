import 'dart:convert';
import 'dart:io';
import 'package:expilio_v2/services/ai_credit_service.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../database/database_helper.dart';
import '../models/message.dart';
import '../models/shared_transaction.dart';
import '../models/attachment.dart';
import 'ledger_gemini_service.dart';
import 'preference_service.dart';

class LedgerChatActionResult {
  final SharedTransactionModel? draftSharedTransaction;
  final Map<String, dynamic>? queryIntent;
  final String? replyText;

  LedgerChatActionResult({
    this.draftSharedTransaction,
    this.queryIntent,
    this.replyText,
  });
}

class LedgerChatService {
  final DatabaseHelper _database = DatabaseHelper.instance;

  final LedgerGeminiService _geminiService = LedgerGeminiService();

  /// Fetch local message history for a specific individual contact or group thread
  Future<List<MessageModel>> getMessages({
    required String contextType, // 'individual' or 'group'
    required String contextId,   // contactId or groupId
  }) async {
    final rawMessages = await _database.getLedgerMessages(
      contextType: contextType,
      contextId: contextId,
    );

    return rawMessages.map((map) {
      final String? metaStr = map['metadata'] as String?;
      Map<String, dynamic>? meta;
      if (metaStr != null && metaStr.isNotEmpty) {
        try {
          meta = jsonDecode(metaStr) as Map<String, dynamic>?;
        } catch (_) {}
      }

      return MessageModel(
        id: map['id'] as int?,
        role: map['role'] as String? ?? 'user',
        message: map['message'] as String? ?? '',
        createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
            DateTime.now(),
        status: meta?['status'] as String? ?? 'sent',
      );
    }).toList();
  }

  /// Send message in the scoped ledger context
  Future<LedgerChatActionResult?> sendMessage(
    String text, {
    required String contextType, // 'individual' or 'group'
    required String contextId,   // contactId or groupId
    AttachmentModel? attachment,
  }) async {
    // 1. Resolve current user identity
    final session = await _database.getActiveUserSession();
    final authUid = FirebaseAuth.instance.currentUser?.uid;
    final currentUserId = authUid ?? session?['id'] as String? ?? 'local_user';
    final currentUserName = FirebaseAuth.instance.currentUser?.displayName ??
        session?['display_name'] as String? ??
        'Me';

    final currentUser = LedgerParticipant(
      id: currentUserId,
      displayName: currentUserName,
      isCurrentUser: true,
    );

    // 2. Resolve participants based on contextType
    final List<LedgerParticipant> otherParticipants = [];
    String? effectiveContactId;
    String? effectiveGroupId;

    if (contextType == 'individual') {
      effectiveContactId = contextId;
      final contact = await _database.getContactById(contextId);
      if (contact != null) {
        otherParticipants.add(
          LedgerParticipant(
            id: contact.id ?? contact.userId,
            displayName: contact.displayName,
          ),
        );
      }
    } else {
      effectiveGroupId = contextId;
      final members = await _database.getGroupMembers(contextId);
      for (final m in members) {
        if (m.userId != currentUserId) {
          otherParticipants.add(
            LedgerParticipant(
              id: m.userId,
              displayName: m.displayName,
            ),
          );
        }
      }
    }

    // 3. Resolve preferred default currency
    final rawCurrency = await PreferencesService.getBaseCurrency();
    final defaultCurrency =
        rawCurrency.split(' ').first.trim().isNotEmpty
            ? rawCurrency.split(' ').first.trim()
            : 'USD';

    // 4. Insert user message to SQLite (strictly local)
    final userMessageId = await _database.insertLedgerMessage(
      contextType: contextType,
      contextId: contextId,
      role: 'user',
      message: text,
      metadata: {'status': 'sent'},
    );

    try {
      // 5. Read attachment bytes if present (e.g. receipt/bill scan)
      Uint8List? attachmentBytes;
      String? mimeType;
      final path = attachment?.localPath;
      if (path != null && path.isNotEmpty) {
        final file = File(path);
        if (await file.exists()) {
          attachmentBytes = await file.readAsBytes();
          mimeType = attachment?.fileType ?? 'image/jpeg';
        }
      }

      // 6. Fetch previous history for AI context
      final pastMessages = await getMessages(
        contextType: contextType,
        contextId: contextId,
      );

      final historyList = pastMessages
    .where((m) =>
        m.id != userMessageId &&
        m.status != 'failed' &&
        !m.message.toLowerCase().contains("sorry, i ran into an error"))
    .toList();

      // 6b. Pre-flight AI credit check (counts text + image/PDF pages automatically)
      final creditService = AiCreditService();
      final attachmentPaths = (path != null && path.isNotEmpty) ? [path] : <String>[];

      final creditCheck = await creditService.checkCanSend(
        hasText: text.trim().isNotEmpty,
        attachmentPaths: attachmentPaths,
      );

      if (!creditCheck.isAllowed) {
        throw InsufficientAiCreditsException(
          message: creditCheck.errorMessage ?? 'Not enough AI credits.',
          requiredCredits: creditCheck.requiredCredits,
          remainingCredits: creditCheck.remainingCredits,
        );
      }

      // 7. Dispatch to LedgerGeminiService
      final aiResult = await _geminiService.processLedgerMessage(
        text,
        currentUser: currentUser,
        otherParticipants: otherParticipants,
        groupId: effectiveGroupId,
        contactId: effectiveContactId,
        defaultCurrency: defaultCurrency,
        history: historyList,
        attachmentBytes: attachmentBytes,
        attachmentMimeType: mimeType,
      );

      if (aiResult.message.toLowerCase().contains("sorry, i ran into an error")) {
        throw Exception("Ledger Gemini processing failed");
      }

      // 7b. Deduct credits locally & queue backend sync after successful response
      await creditService.recordUsage(
        creditsUsed: creditCheck.requiredCredits,
        userId: currentUserId,
      );

      // 8. Prepare metadata to store draft details locally
      Map<String, dynamic> assistantMetadata = {'status': 'sent'};
      if (aiResult.draftSharedTransaction != null) {
        assistantMetadata['draft_shared_transaction'] =
            aiResult.draftSharedTransaction!.toMap();
      }

      // 9. Persist assistant reply locally
      await _database.insertLedgerMessage(
        contextType: contextType,
        contextId: contextId,
        role: 'assistant',
        message: aiResult.message,
        metadata: assistantMetadata,
      );

      return LedgerChatActionResult(
        draftSharedTransaction: aiResult.draftSharedTransaction,
        queryIntent: aiResult.queryIntent,
        replyText: aiResult.message,
      );
    } catch (e, stack) {
      debugPrint("💥 LEDGER CHAT SERVICE ERROR: $e");
      debugPrint("💥 STACK: $stack");

      // Mark user message as failed on error
      final db = await _database.database;
      await db.update(
        'ledger_messages',
        {'metadata': jsonEncode({'status': 'failed'})},
        where: 'id = ?',
        whereArgs: [userMessageId],
      );
      rethrow;
    }
  }

  /// Clear messages for this context only
  Future<void> clearChat({
    required String contextType,
    required String contextId,
  }) async {
    await _database.clearLedgerMessages(
      contextType: contextType,
      contextId: contextId,
    );
  }
}