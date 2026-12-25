import 'dart:convert';
import 'dart:io';
import 'package:expilio_v2/services/ai_credit_service.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../database/database_helper.dart';
import '../models/message.dart';
import '../models/shared_transaction.dart';
import '../models/attachment.dart';
import '../constants/currency_constants.dart';
import 'ledger_gemini_service.dart';
import 'preference_service.dart';

class LedgerChatMessage {
  final MessageModel message;
  final SharedTransactionModel? draftSharedTransaction;
  final String? draftStatus; // 'not_saved' | 'saved'

  const LedgerChatMessage({
    required this.message,
    this.draftSharedTransaction,
    this.draftStatus,
  });
}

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
        attachmentPath: meta?['attachment_path'] as String?,
        attachmentName: meta?['attachment_name'] as String?,
        attachmentType: meta?['attachment_type'] as String?,
        attachmentThumbnailPath: meta?['attachment_thumbnail_path'] as String?,
      );
    }).toList();
  }

  /// Fetch local ledger messages with optional unsaved draft metadata
  Future<List<LedgerChatMessage>> getLedgerChatMessages({
    required String contextType,
    required String contextId,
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

      SharedTransactionModel? draft;
      final rawDraft = meta?['draft_shared_transaction'];
      if (rawDraft is Map) {
        try {
          draft = SharedTransactionModel.fromMap(
            Map<String, dynamic>.from(rawDraft),
          );
        } catch (_) {}
      }

      final message = MessageModel(
        id: map['id'] as int?,
        role: map['role'] as String? ?? 'user',
        message: map['message'] as String? ?? '',
        createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ??
            DateTime.now(),
        status: meta?['status'] as String? ?? 'sent',
        attachmentPath: meta?['attachment_path'] as String?,
        attachmentName: meta?['attachment_name'] as String?,
        attachmentType: meta?['attachment_type'] as String?,
        attachmentThumbnailPath: meta?['attachment_thumbnail_path'] as String?,
      );

      return LedgerChatMessage(
        message: message,
        draftSharedTransaction: draft,
        draftStatus: meta?['draft_status'] as String?,
      );
    }).toList();
  }

  /// Send message in the scoped ledger context
  Future<LedgerChatActionResult?> sendMessage(
    String text, {
    required String contextType, // 'individual' or 'group'
    required String contextId,   // contactId or groupId
    int? existingFailedMessageId,
    AttachmentModel? attachment,
    List<Uint8List>? attachmentImagePages,
    int? attachmentPageCount,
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
    String? contactUserId;
    String? effectiveGroupId;

    if (contextType == 'individual') {
      effectiveContactId = contextId;
      final contact = await _database.getContactById(contextId);
      if (contact != null) {
        contactUserId = contact.userId;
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

    // 4. Insert or reset user message in SQLite (strictly local)
    final Map<String, dynamic> userMeta = {
      'status': 'sent',
      if (attachment?.localPath != null)
        'attachment_path': attachment!.localPath,
      if (attachment?.fileName != null)
        'attachment_name': attachment!.fileName,
      if (attachment?.fileType != null)
        'attachment_type': attachment!.fileType,
      if (attachment?.localThumbnailPath != null)
        'attachment_thumbnail_path': attachment!.localThumbnailPath,
    };

    late final int userMessageId;
    if (existingFailedMessageId != null) {
      userMessageId = existingFailedMessageId;
      final db = await _database.database;
      await db.update(
        'ledger_messages',
        {'metadata': jsonEncode(userMeta)},
        where: 'id = ?',
        whereArgs: [userMessageId],
      );
    } else {
      userMessageId = await _database.insertLedgerMessage(
        contextType: contextType,
        contextId: contextId,
        role: 'user',
        message: text,
        metadata: userMeta,
      );
    }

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

      final bool hasPreparedPages =
          attachmentImagePages != null && attachmentImagePages.isNotEmpty;

      // 6a. Resolve preset prompts locally (0 credits)
      LedgerGeminiResult? aiResult;
      if (attachmentBytes == null && !hasPreparedPages) {
        aiResult = _resolvePresetPrompt(
          text,
          currentUser: currentUser,
          otherParticipants: otherParticipants,
          groupId: effectiveGroupId,
          contactId: effectiveContactId,
          defaultCurrency: defaultCurrency,
        );
      }

      int creditsToCharge = 0;

      // 6b. Pre-flight AI credit check only when hitting Gemini
      if (aiResult == null) {
        final creditService = AiCreditService();
        final attachmentPaths =
            (path != null && path.isNotEmpty) ? [path] : <String>[];

        final creditCheck = await creditService.checkCanSend(
          hasText: text.trim().isNotEmpty,
          attachmentPaths: attachmentPaths,
          overrideAttachmentUnits: attachmentPageCount,
        );

        if (!creditCheck.isAllowed) {
          throw InsufficientAiCreditsException(
            message: creditCheck.errorMessage ?? 'Not enough AI credits.',
            requiredCredits: creditCheck.requiredCredits,
            remainingCredits: creditCheck.remainingCredits,
          );
        }

        creditsToCharge = creditCheck.requiredCredits;

        // 7. Dispatch to LedgerGeminiService
        aiResult = await _geminiService.processLedgerMessage(
          text,
          currentUser: currentUser,
          otherParticipants: otherParticipants,
          groupId: effectiveGroupId,
          contactId: effectiveContactId,
          defaultCurrency: defaultCurrency,
          history: historyList,
          attachmentBytes: hasPreparedPages ? null : attachmentBytes,
          attachmentMimeType: hasPreparedPages ? null : mimeType,
          attachmentImagePages: attachmentImagePages,
        );
      }

      if (aiResult.message.toLowerCase().contains("sorry, i ran into an error")) {
        throw Exception("Ledger Gemini processing failed");
      }

      // 7b. Deduct credits locally & queue backend sync after successful response
      if (creditsToCharge > 0) {
        await AiCreditService().recordUsage(
          creditsUsed: creditsToCharge,
          userId: currentUserId,
        );
      }

      String assistantReply = aiResult.message;

      // 8. Execute local ledger queries before saving reply
      if (aiResult.actionType == LedgerAiActionType.ledgerQuery &&
          aiResult.queryIntent != null) {
        try {
          assistantReply = await _executeLedgerQuery(
            intent: aiResult.queryIntent!,
            contextType: contextType,
            contextId: contextId,
            currentUser: currentUser,
            otherParticipants: otherParticipants,
            contactUserId: contactUserId,
            defaultCurrency: defaultCurrency,
            introReply: aiResult.message,
          );
        } catch (e, stack) {
          debugPrint('💥 LEDGER QUERY ERROR: $e');
          debugPrint('💥 STACK: $stack');
          assistantReply =
              'I encountered an issue reading the local ledger data.';
        }
      }

      // 9. Persist assistant reply locally
      //    (Skip for ADD_SHARED_DRAFT; recorded via recordDraftOutcome after user saves/cancels)
      if (aiResult.actionType != LedgerAiActionType.addSharedDraft) {
        await _database.insertLedgerMessage(
          contextType: contextType,
          contextId: contextId,
          role: 'assistant',
          message: assistantReply,
          metadata: const {'status': 'sent'},
        );
      }

      return LedgerChatActionResult(
        draftSharedTransaction: aiResult.draftSharedTransaction,
        queryIntent: aiResult.queryIntent,
        replyText: assistantReply,
      );
    } catch (e, stack) {
      debugPrint("💥 LEDGER CHAT SERVICE ERROR: $e");
      debugPrint("💥 STACK: $stack");

      // Mark user message as failed on error
      final db = await _database.database;
      await db.update(
        'ledger_messages',
        {
          'metadata': jsonEncode({
            'status': 'failed',
            if (attachment?.localPath != null)
              'attachment_path': attachment!.localPath,
            if (attachment?.fileName != null)
              'attachment_name': attachment!.fileName,
            if (attachment?.fileType != null)
              'attachment_type': attachment!.fileType,
            if (attachment?.localThumbnailPath != null)
              'attachment_thumbnail_path': attachment!.localThumbnailPath,
          }),
        },
        where: 'id = ?',
        whereArgs: [userMessageId],
      );
      rethrow;
    }
  }

    /// Records the outcome when returning from AddEditSplitExpenseScreen.
  /// - If saved: removes any prior 'not_saved' placeholder so the real tile stands cleanly.
  /// - If not saved: saves/keeps an assistant message with a tappable 'Not saved' badge.
  Future<void> recordDraftOutcome({
    required String contextType,
    required String contextId,
    required bool saved,
    SharedTransactionModel? draft,
    AttachmentModel? attachment,
    int? existingUnsavedMessageId,
  }) async {
    final db = await _database.database;

    if (saved) {
      if (existingUnsavedMessageId != null) {
        await db.delete(
          'ledger_messages',
          where: 'id = ?',
          whereArgs: [existingUnsavedMessageId],
        );
      }
      return;
    }

    if (existingUnsavedMessageId != null) return;

    final Map<String, dynamic> meta = {
      'status': 'sent',
      if (draft != null) 'draft_shared_transaction': draft.toMap(),
      if (draft != null) 'draft_status': 'not_saved',
      if (attachment?.localPath != null)
        'attachment_path': attachment!.localPath,
      if (attachment?.fileName != null)
        'attachment_name': attachment!.fileName,
      if (attachment?.fileType != null)
        'attachment_type': attachment!.fileType,
      if (attachment?.localThumbnailPath != null)
        'attachment_thumbnail_path': attachment!.localThumbnailPath,
    };

    await _database.insertLedgerMessage(
      contextType: contextType,
      contextId: contextId,
      role: 'assistant',
      message: "Your split wasn't saved.",
      metadata: meta,
    );
  }

  Future<String> _executeLedgerQuery({
    required Map<String, dynamic> intent,
    required String contextType,
    required String contextId,
    required LedgerParticipant currentUser,
    required List<LedgerParticipant> otherParticipants,
    required String? contactUserId,
    required String defaultCurrency,
    required String introReply,
  }) async {
    final intentType =
        (intent['intent_type'] as String? ?? 'unknown').toLowerCase();
    final targetName =
        (intent['target_name'] as String?)?.trim().toLowerCase() ?? '';

    final db = await _database.database;
    final defaultSymbol = CurrencyConstants.getSymbol(defaultCurrency);
    final defaultRate = CurrencyConstants.getDefaultExchangeRate(defaultCurrency);
    final currencyRows = await db.query(
      'currencies',
      where: 'code = ?',
      whereArgs: [defaultCurrency],
      limit: 1,
    );
    final symbol = currencyRows.isNotEmpty
        ? (currencyRows.first['symbol'] as String? ?? defaultSymbol)
        : defaultSymbol;
    final rate = currencyRows.isNotEmpty
        ? ((currencyRows.first['rate_to_base'] as num?)?.toDouble() ??
              defaultRate)
        : defaultRate;
    double convertBase(double baseAmt) => rate > 0 ? baseAmt / rate : baseAmt;

    final txs = contextType == 'individual'
        ? await _database.getSharedTransactionsByContact(contextId)
        : await _database.getSharedTransactionsByGroupForUser(
            groupId: contextId,
            currentUserId: currentUser.id,
          );

    final allMembers = <LedgerParticipant>[currentUser, ...otherParticipants];

    LedgerParticipant resolveMember(String idOrName, String fallbackName) {
      final clean = idOrName.trim().toLowerCase();
      final cleanFallback = fallbackName.trim().toLowerCase();
      return allMembers.firstWhere(
        (m) =>
            m.id == idOrName ||
            (contactUserId != null &&
                !m.isCurrentUser &&
                idOrName == contactUserId) ||
            (clean.isNotEmpty && m.displayName.trim().toLowerCase() == clean) ||
            (cleanFallback.isNotEmpty &&
                m.displayName.trim().toLowerCase() == cleanFallback),
        orElse: () => LedgerParticipant(
          id: idOrName,
          displayName: fallbackName.isNotEmpty ? fallbackName : idOrName,
        ),
      );
    }

    // 1. Transaction history
    if (intentType == 'transaction_history') {
      var filtered = txs;
      if (targetName.isNotEmpty &&
          targetName != 'me' &&
          targetName != 'you') {
        final matched = otherParticipants.cast<LedgerParticipant?>().firstWhere(
          (p) => p!.displayName.trim().toLowerCase().contains(targetName),
          orElse: () => null,
        );
        if (matched != null) {
          filtered = txs.where((tx) {
            final payer = resolveMember(tx.paidByUserId, tx.paidByName);
            return payer.id == matched.id;
          }).toList();
        }
      } else if (targetName == 'me' || targetName == 'you') {
        filtered = txs.where((tx) {
          final payer = resolveMember(tx.paidByUserId, tx.paidByName);
          return payer.id == currentUser.id;
        }).toList();
      }

      if (filtered.isEmpty) {
        return 'No matching shared transactions found.';
      }

      const months = [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ];
      final lines = filtered.take(5).map((tx) {
        final amt = convertBase(tx.baseAmount).toStringAsFixed(2);
        final payer = resolveMember(tx.paidByUserId, tx.paidByName);
        final payerLabel =
            payer.id == currentUser.id ? 'You' : payer.displayName;
        final d = '${tx.date.day} ${months[tx.date.month - 1]}';
        return '• ${tx.title} ($d) — $symbol$amt paid by $payerLabel';
      }).join('\n');

      final header = introReply.isNotEmpty
          ? introReply
          : 'Here are the recent shared transactions:';
      final moreNote = filtered.length > 5
          ? '\n\nShowing the 5 most recent of ${filtered.length}.'
          : '';
      return '$header\n\n$lines$moreNote';
    }

    if (intentType != 'balance_check' && intentType != 'who_owes_whom') {
      return introReply.isNotEmpty
          ? introReply
          : 'How can I help with this ledger?';
    }

    // 2. Compute net balances in USD base (matches GroupDetailScreen logic)
    final Map<String, double> balancesMap = {
      for (final m in allMembers) m.id: 0.0,
    };

    for (final tx in txs) {
      final double totalBase = tx.baseAmount;
      final payer = resolveMember(tx.paidByUserId, tx.paidByName);

      if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
        for (final entry in tx.splitDetails!.entries) {
          final double shareBase = tx.totalAmount > 0
              ? (entry.value / tx.totalAmount) * totalBase
              : entry.value;
          final recipient = resolveMember(entry.key, entry.key);
          balancesMap[payer.id] = (balancesMap[payer.id] ?? 0.0) + shareBase;
          balancesMap[recipient.id] =
              (balancesMap[recipient.id] ?? 0.0) - shareBase;
        }
      } else {
        final int memberCount = allMembers.isEmpty ? 1 : allMembers.length;
        final splitShare = totalBase / memberCount;
        balancesMap[payer.id] =
            (balancesMap[payer.id] ?? 0.0) + (totalBase - splitShare);
        for (final m in allMembers) {
          if (m.id != payer.id) {
            balancesMap[m.id] = (balancesMap[m.id] ?? 0.0) - splitShare;
          }
        }
      }
    }

    // 3. Individual 1-to-1 balance reply
    if (contextType == 'individual') {
      final myNet = convertBase(balancesMap[currentUser.id] ?? 0.0);
      final otherName = otherParticipants.isNotEmpty
          ? otherParticipants.first.displayName
          : 'them';
      if (myNet.abs() <= 0.009) {
        return 'You and $otherName are all settled up.';
      }
      if (myNet > 0) {
        return '$otherName owes you $symbol${myNet.toStringAsFixed(2)}.';
      }
      return 'You owe $otherName $symbol${myNet.abs().toStringAsFixed(2)}.';
    }

    // 4. Group balance_check for a specific member
    if (intentType == 'balance_check' &&
        targetName.isNotEmpty &&
        targetName != 'me' &&
        targetName != 'you') {
      final matched = otherParticipants.cast<LedgerParticipant?>().firstWhere(
        (p) => p!.displayName.trim().toLowerCase().contains(targetName),
        orElse: () => null,
      );
      if (matched != null) {
        final b = convertBase(balancesMap[matched.id] ?? 0.0);
        if (b.abs() <= 0.009) {
          return '${matched.displayName} is all settled up in this group.';
        }
        if (b > 0) {
          return '${matched.displayName} gets back $symbol${b.toStringAsFixed(2)} overall.';
        }
        return '${matched.displayName} owes $symbol${b.abs().toStringAsFixed(2)} overall.';
      }
    }

    // 5. Group who_owes_whom settlement breakdown
    if (intentType == 'who_owes_whom') {
      final creditors = <MapEntry<String, double>>[];
      final debtors = <MapEntry<String, double>>[];

      for (final m in allMembers) {
        final b = convertBase(balancesMap[m.id] ?? 0.0);
        final label = m.id == currentUser.id ? 'You' : m.displayName;
        if (b > 0.009) {
          creditors.add(MapEntry(label, b));
        } else if (b < -0.009) {
          debtors.add(MapEntry(label, b.abs()));
        }
      }

      if (creditors.isEmpty || debtors.isEmpty) {
        return 'Everyone is settled up in this group.';
      }

      creditors.sort((a, b) => b.value.compareTo(a.value));
      debtors.sort((a, b) => b.value.compareTo(a.value));

      final transfers = <String>[];
      int ci = 0;
      int di = 0;
      final cRem = creditors.map((e) => e.value).toList();
      final dRem = debtors.map((e) => e.value).toList();

      while (ci < creditors.length && di < debtors.length) {
        final amt = cRem[ci] < dRem[di] ? cRem[ci] : dRem[di];
        if (amt > 0.009) {
          final verb = debtors[di].key == 'You' ? 'owe' : 'owes';
          transfers.add(
            '• ${debtors[di].key} $verb ${creditors[ci].key} $symbol${amt.toStringAsFixed(2)}',
          );
        }
        cRem[ci] -= amt;
        dRem[di] -= amt;
        if (cRem[ci] <= 0.009) ci++;
        if (dRem[di] <= 0.009) di++;
      }

      final header = introReply.isNotEmpty
          ? introReply
          : 'Here is who owes whom in this group:';
      return '$header\n\n${transfers.join('\n')}';
    }

    // 6. General group balance summary
    final myNet = convertBase(balancesMap[currentUser.id] ?? 0.0);
    final myLine = myNet.abs() <= 0.009
        ? "You're all settled up in this group."
        : myNet > 0
            ? 'You get back $symbol${myNet.toStringAsFixed(2)} overall.'
            : 'You owe $symbol${myNet.abs().toStringAsFixed(2)} overall.';

    final breakdown = allMembers.map((m) {
      final b = convertBase(balancesMap[m.id] ?? 0.0);
      final label = m.id == currentUser.id ? '${m.displayName} (You)' : m.displayName;
      if (b.abs() <= 0.009) return '• $label: ${symbol}0.00';
      return '• $label: ${b > 0 ? '+' : '-'}$symbol${b.abs().toStringAsFixed(2)}';
    }).join('\n');

    return '$myLine\n\n$breakdown';
  }

  LedgerGeminiResult? _resolvePresetPrompt(
    String text, {
    required LedgerParticipant currentUser,
    required List<LedgerParticipant> otherParticipants,
    required String? groupId,
    required String? contactId,
    required String defaultCurrency,
  }) {
    final clean = text
        .trim()
        .toLowerCase()
        .replaceAll('’', "'")
        .replaceAll('‘', "'")
        .replaceAll(RegExp(r'[?.!]+$'), '')
        .trim();

    LedgerGeminiResult? buildEqualDraft(double totalAmount, String title) {
      final allMembers = <LedgerParticipant>[currentUser, ...otherParticipants];
      if (allMembers.length < 2) return null;

      final totalCents = (totalAmount * 100).round();
      final baseCents = totalCents ~/ allMembers.length;
      final remainder = totalCents % allMembers.length;
      final splitDetails = <String, double>{};

      for (int i = 0; i < allMembers.length; i++) {
        final cents = baseCents + (i < remainder ? 1 : 0);
        splitDetails[allMembers[i].id] = cents / 100.0;
      }

      final now = DateTime.now();
      return LedgerGeminiResult(
        message: 'Opening a split draft for $title:',
        actionType: LedgerAiActionType.addSharedDraft,
        draftSharedTransaction: SharedTransactionModel(
          groupId: groupId,
          contactId: contactId,
          title: title,
          totalAmount: totalAmount,
          currency: defaultCurrency,
          exchangeRate: 1.0,
          baseAmount: totalAmount,
          paidByUserId: currentUser.id,
          paidByName: currentUser.displayName,
          splitType: 'EQUAL',
          splitDetails: splitDetails,
          isSettlement: false,
          date: now,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    switch (clean) {
      case 'how much do i owe':
      case 'check balances':
        return LedgerGeminiResult(
          message: 'Here is the current balance:',
          actionType: LedgerAiActionType.ledgerQuery,
          queryIntent: const {'intent_type': 'balance_check'},
        );

      case 'who owes whom':
        return LedgerGeminiResult(
          message: 'Here is who owes whom:',
          actionType: LedgerAiActionType.ledgerQuery,
          queryIntent: const {'intent_type': 'who_owes_whom'},
        );

      case 'show recent transactions':
        return LedgerGeminiResult(
          message: 'Here are the recent shared transactions:',
          actionType: LedgerAiActionType.ledgerQuery,
          queryIntent: const {'intent_type': 'transaction_history'},
        );

      case 'split 40 for dinner today':
        return buildEqualDraft(40.0, 'Dinner');

      case 'split 60 for dinner equally':
        return buildEqualDraft(60.0, 'Dinner');

      default:
        return null;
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
