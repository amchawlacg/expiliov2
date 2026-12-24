import 'dart:convert';
import 'package:expilio_v2/services/ai_credit_service.dart';

import '../database/database_helper.dart';
import '../models/message.dart';
import '../models/transaction.dart';
import '../models/spending_query_models.dart';
import 'gemini_services.dart';
import 'spending_query_service.dart';
import 'preference_service.dart';
import 'dart:io';
import 'dart:typed_data';
import '../models/attachment.dart';
import 'package:flutter/foundation.dart';
import 'export_service.dart';

class ChatActionResult {
  final TransactionModel? draftTransaction;
  final List<TransactionModel>? draftTransactions;
  final List<TransactionModel>? matchedTransactions;
  final bool isExport;

  ChatActionResult({
    this.draftTransaction,
    this.draftTransactions,
    this.matchedTransactions,
    this.isExport = false,
  });
}

class ChatService {
  final DatabaseHelper _database = DatabaseHelper.instance;

  final GeminiService _geminiService = GeminiService();

  Future<List<MessageModel>> getMessages() async {
    return await _database.getMessages();
  }

  Future<ChatActionResult?> sendMessage(
    String text, {
    int? existingFailedMessageId,
    AttachmentModel? attachment,
    List<Uint8List>? attachmentImagePages,
    int? attachmentPageCount,
  }) async {
    final now = DateTime.now();
    late final int activeUserMessageId;

    // 1. If retrying a previously failed message, reset its status to 'sent'
    if (existingFailedMessageId != null) {
      activeUserMessageId = existingFailedMessageId;
      final db = await _database.database;
      await db.update(
        'messages',
        {
          'metadata': jsonEncode({
            'transaction_ids': <int>[],
            'status': 'sent',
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
        whereArgs: [activeUserMessageId],
      );
    } else {
      // 2. Otherwise insert fresh message with status 'sent'
      final userMessage = MessageModel(
        role: "user",
        message: text,
        createdAt: now,
        status: 'sent',
        attachmentPath: attachment?.localPath,
        attachmentName: attachment?.fileName,
        attachmentType: attachment?.fileType,
        attachmentThumbnailPath: attachment?.localThumbnailPath,
      );
      activeUserMessageId = await _database.insertMessage(userMessage);
    }

    try {
      Uint8List? attachmentBytes;
      String? mimeType;
      final path = attachment?.localPath;
      if (path != null && path.isNotEmpty) {
        final file = File(path);
        if (await file.exists()) {
          attachmentBytes = await file.readAsBytes();
          final type = attachment?.fileType;
          mimeType = (type != null && type.isNotEmpty) ? type : 'image/jpeg';
        }
      }

      // 3. Fetch history, filtering out other failed messages and current prompt
      final existingMessages = await _database.getMessages();
      final validHistory = existingMessages
          .where((m) => m.status != 'failed' && m.id != activeUserMessageId)
          .toList();

      final bool hasPreparedPages =
          attachmentImagePages != null && attachmentImagePages.isNotEmpty;

      // 4. Check for preset local prompt first (0 credits - purely local)
      GeminiChatResult? aiResult;
      if (attachmentBytes == null && !hasPreparedPages) {
        aiResult = await _resolvePresetPrompt(text);
      }

      int creditsToCharge = 0;

      // 4b. If not a preset prompt, check AI credits BEFORE calling Gemini
      if (aiResult == null) {
        final creditService = AiCreditService();
        final attachmentPaths = (path != null && path.isNotEmpty) ? [path] : <String>[];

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

        aiResult = await _geminiService.processMessage(
          text,
          history: validHistory,
          attachmentBytes: hasPreparedPages ? null : attachmentBytes,
          attachmentMimeType: hasPreparedPages ? null : mimeType,
          attachmentImagePages: attachmentImagePages,
        );
      }

      // Stop and throw if Gemini returned a fallback error message (0 credits charged)
      if (aiResult.message.toLowerCase().contains("sorry, i ran into an error")) {
        throw Exception("Gemini processing failed");
      }

      // 4c. Gemini succeeded -> deduct credits locally & queue backend sync
      if (creditsToCharge > 0) {
        await AiCreditService().recordUsage(creditsUsed: creditsToCharge);
      }

      String assistantReply = aiResult.message;
      TransactionModel? draftToOpen;
      List<TransactionModel>? draftsToReview;
      List<TransactionModel>? matchedTransactions;
      ChatChartData? chartPayload;
      bool shouldExport = false;
      String? exportFilePath;
      String? cardsState;

      try {
        // 5. Handle ADD_DRAFT (Single transaction)
        if (aiResult.actionType == AiActionType.addDraft &&
            aiResult.draftTransaction != null) {
          draftToOpen = aiResult.draftTransaction;
        }
        // 5b. Handle ADD_DRAFT_LIST (Multiple transactions from statement/document)
        else if (aiResult.actionType == AiActionType.addDraftList &&
            aiResult.draftTransactions != null &&
            aiResult.draftTransactions!.isNotEmpty) {
          draftsToReview = aiResult.draftTransactions;
        }
        // 6. Handle QUERY (User asks questions about spending/income)
        else if (aiResult.actionType == AiActionType.query &&
            aiResult.queryIntent != null) {
          final db = await _database.database;
          final spendingService = SpendingQueryService(db);
          final dynamic queryOutput = await spendingService.executeIntent(
            aiResult.queryIntent!,
            includeTransactions: true,
          );

          final String symbol = await PreferencesService.getBaseCurrencySymbol();

          if (queryOutput is SpendingSummary) {
            final intent = aiResult.queryIntent!;
            assistantReply = _formatSpendingSummaryReply(
              intent,
              queryOutput,
              symbol,
            );
            matchedTransactions = queryOutput.transactions;
            if (matchedTransactions.isNotEmpty) {
              cardsState = intent.intent == SpendingIntentType.listTransactions
                  ? 'shown'
                  : 'prompt';
            }
          } else if (queryOutput is CashFlowSummary) {
            assistantReply =
                "$assistantReply\n\nIncome: $symbol${queryOutput.totalIncome.toStringAsFixed(2)}\nExpense: $symbol${queryOutput.totalExpense.toStringAsFixed(2)}\nNet Savings: $symbol${queryOutput.netSavings.toStringAsFixed(2)}";
          } else if (queryOutput is List<CategoryBreakdown>) {
            if (queryOutput.isEmpty) {
              assistantReply =
                  "$assistantReply\n\nNo spending found in that period.";
            } else {
              final lines = queryOutput
                  .map((c) =>
                      "• ${c.category}: $symbol${c.total.toStringAsFixed(2)} (${c.count})")
                  .join("\n");
              assistantReply = "$assistantReply\n\n$lines";
            }
          } else if (queryOutput is List<MerchantBreakdown>) {
            if (queryOutput.isEmpty) {
              assistantReply =
                  "$assistantReply\n\nNo merchant spending recorded for that period.";
            } else {
              final lines = queryOutput
                  .map((m) =>
                      "• ${m.merchant}: $symbol${m.total.toStringAsFixed(2)} (${m.count})")
                  .join("\n");
              assistantReply = "$assistantReply\n\n$lines";
            }
          }
        }
        // 6b. Handle CHART (User asks for visual comparisons or breakdowns)
        else if (aiResult.actionType == AiActionType.chart &&
            aiResult.chartIntent != null) {
          final db = await _database.database;
          final spendingService = SpendingQueryService(db);
          final chartDataMap = await spendingService.executeChartIntent(
            aiResult.chartIntent!,
          );

          final String symbol = await PreferencesService.getBaseCurrencySymbol();
          final double total = chartDataMap.values.fold(0.0, (a, b) => a + b);

          if (chartDataMap.isEmpty) {
            assistantReply =
                "$assistantReply\n\nNo expense records found for that period.";
          } else {
            chartPayload = ChatChartData(
              chartType: aiResult.chartIntent!.chartType,
              data: chartDataMap,
              totalAmount: total,
              currencySymbol: symbol,
            );
          }
        }
        // 6c. Handle EXPORT (User asks to export/download transactions as CSV)
        else if (aiResult.actionType == AiActionType.export &&
            aiResult.queryIntent != null) {
          shouldExport = true;
          final db = await _database.database;
          final spendingService = SpendingQueryService(db);
          final intent = aiResult.queryIntent!;

          final cleanKeywords = intent.keywords.where((k) {
            final lower = k.toLowerCase();
            return lower != 'export' &&
                lower != 'csv' &&
                lower != 'transaction' &&
                lower != 'transactions';
          }).toList();

          final SpendingSummary summary = await spendingService.querySpending(
            keywords: cleanKeywords,
            startDate: intent.startDate,
            endDate: intent.endDate,
            transactionType: intent.transactionType,
            profileType: intent.profileType,
            paymentMethod: intent.paymentMethod,
            minAmount: intent.minAmount,
            maxAmount: intent.maxAmount,
            includeTransactions: true,
          );

          if (summary.transactions.isNotEmpty) {
            matchedTransactions = summary.transactions;
            assistantReply =
                "$assistantReply\n\nFound ${matchedTransactions.length} records to export.";

            final List<String> prefixParts = ['expilio'];
            if (intent.profileType != null && intent.profileType!.isNotEmpty) {
              prefixParts.add(intent.profileType!.toLowerCase());
            }
            if (intent.transactionType != null && intent.transactionType!.isNotEmpty) {
              prefixParts.add(intent.transactionType!.toLowerCase());
            }
            if (cleanKeywords.isNotEmpty) {
              prefixParts.add(cleanKeywords.first.toLowerCase());
            }
            prefixParts.add('export');

            final dynamicPrefix = prefixParts.join('_');

            exportFilePath = await ExportService.generateCsvFile(
              transactions: matchedTransactions,
              customFileNamePrefix: dynamicPrefix,
            );
          } else {
            assistantReply =
                "$assistantReply\n\nNo transactions found matching your criteria to export.";
          }
        }
      } catch (e, stack) {
        debugPrint("💥 INNER QUERY ERROR: $e");
        debugPrint("💥 STACK: $stack");
        assistantReply =
            "Found the information, but encountered an issue retrieving the local data.";
      }

      final List<dynamic> matchedIds = matchedTransactions != null
          ? matchedTransactions
              .map((t) => t.id?.toString())
              .whereType<String>()
              .toList()
          : [];

      // 7. Save assistant message
      final assistantMessage = MessageModel(
        role: "assistant",
        message: assistantReply,
        createdAt: DateTime.now(),
        transactionIds: matchedIds,
        status: 'sent',
        chartData: chartPayload,
        exportFilePath: exportFilePath,
        cardsState: cardsState,
        draftTransactions: draftsToReview,
        draftStatus: draftsToReview != null ? 'pending' : null,
        attachmentPath: draftsToReview != null ? attachment?.localPath : null,
        attachmentName: draftsToReview != null ? attachment?.fileName : null,
        attachmentType: draftsToReview != null ? attachment?.fileType : null,
        attachmentThumbnailPath:
            draftsToReview != null ? attachment?.localThumbnailPath : null,
      );
      // 7. Save assistant message (skip for single addDraft; saved after user confirms/discards)
      if (draftToOpen == null) {
        await _database.insertMessage(assistantMessage);
      }

      // 8. Return results
      return ChatActionResult(
        draftTransaction: draftToOpen,
        draftTransactions: draftsToReview,
        matchedTransactions: matchedTransactions,
        isExport: shouldExport,
      );
    } catch (e) {
      // 9. If anything fails, persist 'failed' status to metadata in SQLite
      final db = await _database.database;
      await db.update(
        'messages',
        {
          'metadata': jsonEncode({
            'transaction_ids': <int>[],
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
        whereArgs: [activeUserMessageId],
      );
      rethrow;
    }
  }

  Future<void> recordDraftOutcome({
    TransactionModel? savedTransaction,
    TransactionModel? originalDraft,
    AttachmentModel? attachment,
  }) async {
    final bool isSaved =
        savedTransaction != null && savedTransaction.id != null;

    final assistantMessage = MessageModel(
      role: "assistant",
      message: isSaved
          ? 'Saved ${savedTransaction.currency} ${savedTransaction.amount.toStringAsFixed(2)} for ${savedTransaction.category ?? "Uncategorized"}.'
          : "Your transaction wasn't saved.",
      createdAt: DateTime.now(),
      transactionIds: isSaved ? [savedTransaction.id.toString()] : const [],
      status: 'sent',
      draftTransactions:
          (!isSaved && originalDraft != null) ? [originalDraft] : null,
      draftStatus: (!isSaved && originalDraft != null) ? 'not_saved' : null,
      attachmentPath: !isSaved ? attachment?.localPath : null,
      attachmentName: !isSaved ? attachment?.fileName : null,
      attachmentType: !isSaved ? attachment?.fileType : null,
      attachmentThumbnailPath:
          !isSaved ? attachment?.localThumbnailPath : null,
    );

    await _database.insertMessage(assistantMessage);
  }

  Future<void> recordStatementOutcome({
    required List<TransactionModel> savedTransactions,
  }) async {
    final ids = savedTransactions
        .map((t) => t.id?.toString())
        .whereType<String>()
        .toList();

    final assistantMessage = MessageModel(
      role: "assistant",
      message: ids.isEmpty
          ? "No transactions were saved from your statement."
          : ids.length == 1
              ? "Saved 1 transaction from your statement."
              : "Saved ${ids.length} transactions from your statement.",
      createdAt: DateTime.now(),
      transactionIds: ids,
      status: 'sent',
      cardsState: ids.isNotEmpty ? 'shown' : null,
    );

    await _database.insertMessage(assistantMessage);
  }

  Future<void> markPendingDraftsNotSaved() async {
    final all = await _database.getMessages();
    final db = await _database.database;
    for (final msg in all) {
      if (msg.id != null && msg.draftStatus == 'pending') {
        final updated = msg.copyWith(draftStatus: 'not_saved');
        await db.update(
          'messages',
          {'metadata': updated.toMap()['metadata']},
          where: 'id = ?',
          whereArgs: [msg.id],
        );
      }
    }
  }

  Future<void> markDraftMessageSaved(
    MessageModel message,
    List<TransactionModel> savedTransactions,
  ) async {
    if (message.id == null) return;
    final ids = savedTransactions
        .map((t) => t.id?.toString())
        .whereType<String>()
        .toList();
    if (ids.isEmpty) return;

    final String replyText = ids.length == 1
        ? 'Saved ${savedTransactions.first.currency} ${savedTransactions.first.amount.toStringAsFixed(2)} for ${savedTransactions.first.category ?? "Uncategorized"}.'
        : 'Saved ${ids.length} transactions from your statement.';

    final updated = message.copyWith(
      message: replyText,
      transactionIds: ids,
      cardsState: 'shown',
      draftStatus: 'saved',
    );

    final db = await _database.database;
    await db.update(
      'messages',
      {
        'message': updated.message,
        'metadata': updated.toMap()['metadata'],
      },
      where: 'id = ?',
      whereArgs: [message.id],
    );
  }

  Future<void> updateMessageCardsState(
    MessageModel message,
    String newState,
  ) async {
    if (message.id == null) return;
    final updated = message.copyWith(cardsState: newState);
    final db = await _database.database;
    await db.update(
      'messages',
      {'metadata': updated.toMap()['metadata']},
      where: 'id = ?',
      whereArgs: [message.id],
    );
  }

  String _formatSpendingSummaryReply(
    SpendingQueryIntent intent,
    SpendingSummary summary,
    String symbol,
  ) {
    final period = _formatPeriodPhrase(intent.startDate, intent.endDate);
    final periodPhrase = period.isNotEmpty ? ' $period' : '';
    final topicPhrase = intent.keywords.isNotEmpty
        ? ' on ${intent.keywords.join(', ')}'
        : '';
    final profilePhrase =
        (intent.profileType != null && intent.profileType!.trim().isNotEmpty)
            ? ' (${intent.profileType!.trim()})'
            : '';

    if (intent.intent == SpendingIntentType.listTransactions) {
      if (summary.transactionCount == 0) {
        return "You don't have any matching transactions$periodPhrase.";
      }
      final count = summary.transactionCount;
      return count == 1
          ? "Here is your 1 transaction$periodPhrase:"
          : "Here are your $count transactions$periodPhrase:";
    }

    final verb = switch (intent.transactionType?.toLowerCase()) {
      'income' => 'earned',
      'transfer' => 'transferred',
      _ => 'spent',
    };

    if (summary.transactionCount == 0) {
      return "You haven't $verb anything$topicPhrase$periodPhrase$profilePhrase.";
    }

    return "You $verb $symbol${summary.totalAmount.toStringAsFixed(2)}$topicPhrase$periodPhrase$profilePhrase.";
  }

  String _formatPeriodPhrase(DateTime? start, DateTime? end) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    bool sameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;

    final now = DateTime.now();

    if (start != null && end != null) {
      if (sameDay(start, end)) {
        if (sameDay(start, now)) return 'today';
        if (sameDay(start, now.subtract(const Duration(days: 1)))) {
          return 'yesterday';
        }
        return 'on ${start.day} ${months[start.month - 1]} ${start.year}';
      }

      final lastDayCurrentMonth = DateTime(now.year, now.month + 1, 0).day;
      if (start.year == now.year &&
          start.month == now.month &&
          start.day == 1 &&
          end.year == now.year &&
          end.month == now.month &&
          (end.day == lastDayCurrentMonth || end.day == now.day)) {
        return 'this month';
      }

      final prevMonth = DateTime(now.year, now.month - 1, 1);
      final lastDayPrevMonth = DateTime(now.year, now.month, 0).day;
      if (start.year == prevMonth.year &&
          start.month == prevMonth.month &&
          start.day == 1 &&
          end.year == prevMonth.year &&
          end.month == prevMonth.month &&
          end.day == lastDayPrevMonth) {
        return 'last month';
      }

      if (start.year == now.year &&
          start.month == 1 &&
          start.day == 1 &&
          end.year == now.year &&
          ((end.month == 12 && end.day == 31) || sameDay(end, now))) {
        return 'this year';
      }

      final lastDayStartMonth = DateTime(start.year, start.month + 1, 0).day;
      if (start.year == end.year &&
          start.month == end.month &&
          start.day == 1 &&
          end.day == lastDayStartMonth) {
        return 'in ${months[start.month - 1]} ${start.year}';
      }

      return 'from ${start.day} ${months[start.month - 1]} to ${end.day} ${months[end.month - 1]} ${end.year}';
    }

    if (start != null) {
      if (start.year == now.year &&
          start.month == now.month &&
          start.day == 1) {
        return 'this month';
      }
      return 'since ${start.day} ${months[start.month - 1]} ${start.year}';
    }
    if (end != null) {
      return 'up to ${end.day} ${months[end.month - 1]} ${end.year}';
    }
    return '';
  }

  Future<GeminiChatResult?> _resolvePresetPrompt(String text) async {
    // Normalize string: lowercase, unify curly quotes, trim trailing spaces
    final clean = text
        .trim()
        .toLowerCase()
        .replaceAll('’', "'")
        .replaceAll('‘', "'");

    final now = DateTime.now();
    final startOfMonth =
        "${now.year}-${now.month.toString().padLeft(2, '0')}-01";
    final lastDay = DateTime(now.year, now.month + 1, 0).day;
    final endOfMonth =
        "${now.year}-${now.month.toString().padLeft(2, '0')}-${lastDay.toString().padLeft(2, '0')}";

    switch (clean) {
      case "what did i spend this month?":
      case "what did i spend this month":
        return GeminiChatResult(
          message: "Here is your spending summary for this month:",
          actionType: AiActionType.query,
          queryIntent: SpendingQueryIntent.fromJson({
            'intent_type': 'spending_summary',
            'intent': 'spending_summary',
            'start_date': startOfMonth,
            'end_date': endOfMonth,
            'transaction_type': 'expense',
            'keywords': <String>[],
          }),
        );

      case "how much did i spend on food?":
      case "how much did i spend on food":
        return GeminiChatResult(
          message: "Here is your total spending on food:",
          actionType: AiActionType.query,
          queryIntent: SpendingQueryIntent.fromJson({
            'intent_type': 'spending_summary',
            'intent': 'spending_summary',
            'start_date': startOfMonth,
            'end_date': endOfMonth,
            'keywords': ['food'],
            'transaction_type': 'expense',
          }),
        );

      case "log 15 on lunch today":
        final String userCurrency =
            await PreferencesService.getBaseCurrency() ?? 'USD';

        return GeminiChatResult(
          message: "Here is a draft for your lunch expense:",
          actionType: AiActionType.addDraft,
          draftTransaction: TransactionModel(
            userId: 'local_user',
            amount: 15.0,
            currency: userCurrency,
            exchangeRate: 1.0,
            baseAmount: 15.0,
            transactionType: 'expense',
            profileType: 'Personal',
            category: 'Food',
            subCategory: 'Lunch',
            merchant: null,
            paymentMethod: 'Cash',
            note: 'Lunch',
            date: now,
            source: 'chat',
            createdAt: now,
            updatedAt: now,
          ),
        );

      case "show recent transactions":
        return GeminiChatResult(
          message: "Here are your recent transactions:",
          actionType: AiActionType.query,
          queryIntent: SpendingQueryIntent.fromJson({
            'intent_type': 'list_transactions',
            'intent': 'list_transactions',
            'limit': 10,
            'keywords': <String>[],
          }),
        );

      case "export this month's transactions":
        return GeminiChatResult(
          message: "Exporting transactions for this month:",
          actionType: AiActionType.export,
          queryIntent: SpendingQueryIntent.fromJson({
            'intent_type': 'spending_summary',
            'intent': 'spending_summary',
            'start_date': startOfMonth,
            'end_date': endOfMonth,
            'keywords': <String>[],
          }),
        );

      case "export all business expenses":
        return GeminiChatResult(
          message: "Exporting all business expenses:",
          actionType: AiActionType.export,
          queryIntent: SpendingQueryIntent.fromJson({
            'intent_type': 'spending_summary',
            'intent': 'spending_summary',
            'profile_type': 'Business',
            'transaction_type': 'expense',
            'keywords': <String>[],
          }),
        );

      case "compare personal vs business spending this month":
        return GeminiChatResult(
          message: "Here is your personal vs business breakdown for this month:",
          actionType: AiActionType.chart,
          chartIntent: ChartIntent.fromJson({
            'chart_type': 'pie',
            'group_by': 'profile_type',
            'start_date': startOfMonth,
            'end_date': endOfMonth,
          }),
        );

      default:
        return null;
    }
  }
}