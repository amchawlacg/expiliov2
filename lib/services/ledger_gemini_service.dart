import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:expilio_v2/models/message.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/env_config.dart';
import '../models/shared_transaction.dart';

enum LedgerAiActionType {
  addSharedDraft,
  ledgerQuery,
  none,
}

class LedgerGeminiResult {
  final String message;
  final LedgerAiActionType actionType;
  final SharedTransactionModel? draftSharedTransaction;
  final Map<String, dynamic>? queryIntent;

  LedgerGeminiResult({
    required this.message,
    required this.actionType,
    this.draftSharedTransaction,
    this.queryIntent,
  });
}

/// Simple DTO to pass participant names and their local IDs for client-side resolution
class LedgerParticipant {
  final String id; // contactId or Firebase UID
  final String displayName;
  final bool isCurrentUser;

  const LedgerParticipant({
    required this.id,
    required this.displayName,
    this.isCurrentUser = false,
  });
}

class LedgerGeminiService {
  LedgerGeminiService();

  // ============================================================
  // STAGE 1: LIGHTWEIGHT ROUTER SCHEMA
  // ============================================================

  static final Map<String, dynamic> _routerSchema = {
    'type': 'OBJECT',
    'properties': {
      'action_type': {
        'type': 'STRING',
        'enum': ['ADD_SHARED_DRAFT', 'LEDGER_QUERY', 'NONE'],
      },
      'message': {'type': 'STRING'},
    },
    'required': ['action_type', 'message'],
  };

  // ============================================================
  // STAGE 2A: SHARED DRAFT SCHEMA
  // ============================================================

  static final Map<String, dynamic> _draftSchema = {
    'type': 'OBJECT',
    'properties': {
      'title': {'type': 'STRING'},
      'note': {'type': 'STRING', 'nullable': true},
      'total_amount': {'type': 'NUMBER'},
      'currency': {'type': 'STRING'},
      'paid_by_name': {'type': 'STRING'},
      'split_type': {
        'type': 'STRING',
        'enum': ['EQUAL', 'EXACT', 'PERCENTAGE'],
      },
      'is_settlement': {'type': 'BOOLEAN'},
      'date': {'type': 'STRING'},
      'shares': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'properties': {
            'participant_name': {'type': 'STRING'},
            'amount': {'type': 'NUMBER'},
          },
          'required': ['participant_name', 'amount'],
        },
      },
    },
    'required': [
      'title',
      'total_amount',
      'currency',
      'paid_by_name',
      'split_type',
      'is_settlement',
      'date',
      'shares',
    ],
  };

  // ============================================================
  // STAGE 2B: LEDGER QUERY INTENT SCHEMA
  // ============================================================

  static final Map<String, dynamic> _querySchema = {
    'type': 'OBJECT',
    'properties': {
      'intent_type': {
        'type': 'STRING',
        'enum': [
          'balance_check',
          'who_owes_whom',
          'transaction_history',
          'unknown',
        ],
      },
      'target_name': {'type': 'STRING', 'nullable': true},
    },
    'required': ['intent_type'],
  };

  // ============================================================
  // DATE & PARTICIPANT HELPERS
  // ============================================================

  String _todayIso() {
    final now = DateTime.now();
    return '${now.year}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  DateTime? _parseFlexibleDate(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.isEmpty) return null;

    final iso = DateTime.tryParse(cleaned);
    if (iso != null) return iso;

    final numMatch = RegExp(
      r'^(\d{1,4})\s*[/\-\.]\s*(\d{1,2})\s*[/\-\.]\s*(\d{1,4})$',
    ).firstMatch(cleaned);
    if (numMatch != null) {
      final a = int.parse(numMatch.group(1)!);
      final b = int.parse(numMatch.group(2)!);
      final c = int.parse(numMatch.group(3)!);

      if (a > 31) return DateTime(a, b, c);
      final year = c < 100 ? 2000 + c : c;
      if (a > 12) return DateTime(year, b, a);
      if (b > 12) return DateTime(year, a, b);
      return DateTime(year, b, a);
    }

    const months = {
      'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
      'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
    };

    final dmy = RegExp(
      r'^(\d{1,2})\s+([A-Za-z]+),?\s+(\d{4})$',
    ).firstMatch(cleaned);
    if (dmy != null) {
      final m = months[dmy.group(2)!.toLowerCase().substring(0, 3)];
      if (m != null) {
        return DateTime(int.parse(dmy.group(3)!), m, int.parse(dmy.group(1)!));
      }
    }

    final mdy = RegExp(
      r'^([A-Za-z]+)\s+(\d{1,2}),?\s+(\d{4})$',
    ).firstMatch(cleaned);
    if (mdy != null) {
      final m = months[mdy.group(1)!.toLowerCase().substring(0, 3)];
      if (m != null) {
        return DateTime(int.parse(mdy.group(3)!), m, int.parse(mdy.group(2)!));
      }
    }

    return null;
  }

  String _formatParticipants({
    required LedgerParticipant currentUser,
    required List<LedgerParticipant> otherParticipants,
  }) {
    return [
      'Me (${currentUser.displayName})',
      ...otherParticipants.map((p) => '"${p.displayName}"'),
    ].join(', ');
  }

  // ============================================================
  // LOW-LEVEL GEMINI HTTP CALL
  // ============================================================

  Future<Map<String, dynamic>?> _callGemini({
    required String userId,
    required List<Map<String, dynamic>> contents,
    required String systemInstruction,
    required Map<String, dynamic> responseSchema,
  }) async {
    final httpResponse = await http.post(
      Uri.parse('${EnvConfig.baseUrl}/ai/query'),
      headers: {
        'Content-Type': 'application/json',
        if (userId.isNotEmpty) 'X-User-Id': userId,
      },
      body: jsonEncode({
        'user_id': userId,
        'model': 'gemini-3.1-flash-lite',
        'contents': contents,
        'system_instruction': {
          'parts': [
            {'text': systemInstruction},
          ],
        },
        'generation_config': {
          'responseMimeType': 'application/json',
          'responseSchema': responseSchema,
        },
      }),
    ).timeout(const Duration(seconds: 120));

    if (httpResponse.statusCode != 200) {
      debugPrint(
        'LEDGER AI PROXY HTTP ${httpResponse.statusCode}: ${httpResponse.body}',
      );
      return null;
    }

    final decodedResponse = jsonDecode(httpResponse.body);
    if (decodedResponse is! Map<String, dynamic>) return null;

    final candidates = decodedResponse['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;

    final firstCandidate = candidates.first;
    if (firstCandidate is! Map) return null;

    final content = firstCandidate['content'];
    if (content is! Map) return null;

    final parts = content['parts'];
    if (parts is! List || parts.isEmpty) return null;

    final firstPart = parts.first;
    if (firstPart is! Map) return null;

    final rawText = firstPart['text'];
    if (rawText is! String || rawText.trim().isEmpty) return null;

    final parsedJson = jsonDecode(rawText);
    if (parsedJson is! Map) return null;

    return Map<String, dynamic>.from(parsedJson);
  }

  // ============================================================
  // CONVERSATION HISTORY SANITIZATION
  // ============================================================

  List<Map<String, dynamic>> _buildSanitizedHistory(
    List<MessageModel> history, {
    int contextLimit = 4,
  }) {
    final recentHistory = history.length > contextLimit
        ? history.sublist(history.length - contextLimit)
        : history;

    final List<Map<String, dynamic>> contents = [];
    String? lastRole;

    for (final msg in recentHistory) {
      if (msg.message.trim().isEmpty ||
          msg.status == 'failed' ||
          msg.message.toLowerCase().contains('sorry, i ran into an error')) {
        continue;
      }

      final role = msg.role == 'user' ? 'user' : 'model';
      if (role == lastRole) continue;

      contents.add({
        'role': role,
        'parts': [
          {'text': msg.message},
        ],
      });
      lastRole = role;
    }

    if (contents.isNotEmpty && contents.last['role'] == 'user') {
      contents.removeLast();
    }

    return contents;
  }

  // ============================================================
  // STAGE 1: ROUTE USER INTENT
  // ============================================================

  Future<Map<String, dynamic>?> _routeIntent(
    String prompt, {
    required String userId,
    required List<MessageModel> history,
    required String participantsFormatted,
  }) async {
    final contents = _buildSanitizedHistory(history, contextLimit: 4);
    contents.add({
      'role': 'user',
      'parts': [
        {'text': prompt},
      ],
    });

    const weekdays = [
      'Monday', 'Tuesday', 'Wednesday', 'Thursday',
      'Friday', 'Saturday', 'Sunday',
    ];
    final todayWeekday = weekdays[DateTime.now().weekday - 1];

    final systemPrompt = '''
Classify the user's message for Expilio Ledger (a shared expense & bill-splitting thread)
and provide a brief conversational reply in "message".

Today: $todayWeekday, ${_todayIso()}.

Known Members: $participantsFormatted

Pick one action_type:
- ADD_SHARED_DRAFT: User logs a shared expense, bill split, or debt settlement.
  In "message", state that you are opening a split draft for review (do not claim it is already saved).
- LEDGER_QUERY: User asks about balances, who owes whom, or past split transactions.
  In "message", write a short intro for already-fetched results (never say you are checking or ask the user to wait).
- NONE: Greetings or general chat unrelated to logging splits or querying balances.
  For factual or direct questions (like the date), answer directly and stop—do not append filler follow-ups like "How can I help you...?" unless the user just sent a greeting.
''';

    return _callGemini(
      userId: userId,
      contents: contents,
      systemInstruction: systemPrompt,
      responseSchema: _routerSchema,
    );
  }

  // ============================================================
  // STAGE 2A: EXTRACT SHARED TRANSACTION DRAFT
  // ============================================================

  Future<SharedTransactionModel?> _extractSharedDraft(
    String prompt, {
    required String userId,
    required LedgerParticipant currentUser,
    required List<LedgerParticipant> otherParticipants,
    required String defaultCurrency,
    String? groupId,
    String? contactId,
    Uint8List? attachmentBytes,
    String? attachmentMimeType,
    List<Uint8List>? attachmentImagePages,
  }) async {
    final List<Map<String, dynamic>> userParts = [];

    if (attachmentImagePages != null && attachmentImagePages.isNotEmpty) {
      for (final pageBytes in attachmentImagePages) {
        userParts.add({
          'inlineData': {
            'mimeType': 'image/jpeg',
            'data': base64Encode(pageBytes),
          },
        });
      }
    } else if (attachmentBytes != null &&
        attachmentMimeType != null &&
        attachmentBytes.isNotEmpty) {
      userParts.add({
        'inlineData': {
          'mimeType': attachmentMimeType,
          'data': base64Encode(attachmentBytes),
        },
      });
    }

    final effectivePrompt = prompt.trim().isNotEmpty
        ? prompt.trim()
        : 'Scan this bill and draft a split.';
    userParts.add({'text': effectivePrompt});

    final participantsFormatted = _formatParticipants(
      currentUser: currentUser,
      otherParticipants: otherParticipants,
    );

    final systemPrompt = '''
Extract a single shared expense or settlement draft.

Today: ${_todayIso()}.
Default currency: $defaultCurrency.
Known Members: $participantsFormatted

Rules:
- For receipts/invoices, use the final Grand Total / Amount Paid as total_amount, the Invoice/Receipt Date (not Due Date) as date, and a concise title (e.g. restaurant/vendor or expense name).
- "note": Optional short memo or key item summary if helpful, else null.
- "paid_by_name": Use "Me" if the current user paid or if unspecified; otherwise use the exact name from Known Members.
- "is_settlement": true if repaying a debt (e.g. "I paid Rahul 20 to settle up"), false if splitting an expense.
- "split_type": "EQUAL", "EXACT", or "PERCENTAGE" (default "EQUAL").
- "shares": Calculate each participant's exact owed amount. If split equally among N members, divide total_amount evenly. Every participant_name must match "Me" or a Known Member.
- Format date as YYYY-MM-DD (resolve relative dates like "today", "yesterday").
- Return currency as a 3-letter ISO code (e.g. USD, INR, EUR).
''';

    final json = await _callGemini(
      userId: userId,
      contents: [
        {'role': 'user', 'parts': userParts},
      ],
      systemInstruction: systemPrompt,
      responseSchema: _draftSchema,
    );

    if (json == null) return null;

    return _mapJsonToSharedTransaction(
      json,
      currentUser: currentUser,
      otherParticipants: otherParticipants,
      defaultCurrency: defaultCurrency,
      groupId: groupId,
      contactId: contactId,
    );
  }

  SharedTransactionModel _mapJsonToSharedTransaction(
    Map<String, dynamic> draftMap, {
    required LedgerParticipant currentUser,
    required List<LedgerParticipant> otherParticipants,
    required String defaultCurrency,
    String? groupId,
    String? contactId,
  }) {
    final now = DateTime.now();

    DateTime parsedDate = now;
    final dateValue = draftMap['date']?.toString().trim();
    if (dateValue != null && dateValue.isNotEmpty) {
      final parsed = _parseFlexibleDate(dateValue);
      if (parsed != null) parsedDate = parsed;
    }

    final double totalAmount =
        (draftMap['total_amount'] as num?)?.toDouble() ?? 0.0;
    final currencyValue = draftMap['currency']?.toString().trim();
    final String currency = (currencyValue != null && currencyValue.isNotEmpty)
        ? currencyValue
        : defaultCurrency;
    final String rawPayerName = draftMap['paid_by_name'] as String? ?? 'Me';

    String payerId = currentUser.id;
    String payerDisplayName = currentUser.displayName;

    if (rawPayerName.trim().toLowerCase() != 'me') {
      final matched = otherParticipants.firstWhere(
        (p) =>
            p.displayName.trim().toLowerCase() ==
            rawPayerName.trim().toLowerCase(),
        orElse: () => currentUser,
      );
      payerId = matched.id;
      payerDisplayName = matched.displayName;
    }

    final Map<String, double> splitDetails = {};
    final rawShares = draftMap['shares'] as List<dynamic>? ?? [];

    for (final share in rawShares) {
      if (share is Map) {
        final name = share['participant_name']?.toString().trim() ?? '';
        final amount = (share['amount'] as num?)?.toDouble() ?? 0.0;

        if (name.toLowerCase() == 'me') {
          splitDetails[currentUser.id] = amount;
        } else {
          final participant = otherParticipants.firstWhere(
            (p) => p.displayName.trim().toLowerCase() == name.toLowerCase(),
            orElse: () => currentUser,
          );
          splitDetails[participant.id] = amount;
        }
      }
    }

    return SharedTransactionModel(
      groupId: groupId,
      contactId: contactId,
      title: draftMap['title'] as String? ?? 'Expense',
      note: draftMap['note'] as String?,
      totalAmount: totalAmount,
      currency: currency,
      exchangeRate: 1.0,
      baseAmount: totalAmount,
      paidByUserId: payerId,
      paidByName: payerDisplayName,
      splitType: draftMap['split_type'] as String? ?? 'EQUAL',
      splitDetails: splitDetails.isNotEmpty ? splitDetails : null,
      isSettlement: draftMap['is_settlement'] as bool? ?? false,
      date: parsedDate,
      createdAt: now,
      updatedAt: now,
    );
  }

  // ============================================================
  // STAGE 2B: EXTRACT LEDGER QUERY INTENT
  // ============================================================

  Future<Map<String, dynamic>?> _extractLedgerQueryIntent(
    String prompt, {
    required String userId,
    required String participantsFormatted,
  }) async {
    final systemPrompt = '''
Extract ledger query parameters.

Known Members: $participantsFormatted

Rules:
- intent_type: balance_check, who_owes_whom, transaction_history, or unknown.
- target_name: Exact name of the specific member asked about, or null if general.
''';

    return _callGemini(
      userId: userId,
      contents: [
        {
          'role': 'user',
          'parts': [
            {'text': prompt},
          ],
        },
      ],
      systemInstruction: systemPrompt,
      responseSchema: _querySchema,
    );
  }

  // ============================================================
  // MAIN MESSAGE PROCESSOR
  // ============================================================

  Future<LedgerGeminiResult> processLedgerMessage(
    String prompt, {
    required LedgerParticipant currentUser,
    required List<LedgerParticipant> otherParticipants,
    String? groupId,
    String? contactId,
    String defaultCurrency = 'USD',
    List<MessageModel> history = const [],
    Uint8List? attachmentBytes,
    String? attachmentMimeType,
    List<Uint8List>? attachmentImagePages,
  }) async {
    try {
      final trimmedPrompt = prompt.trim();
      final userId = FirebaseAuth.instance.currentUser?.uid ?? currentUser.id;

      // --------------------------------------------------------
      // SHORT-CIRCUIT 1:
      // Attachment present -> extract single shared draft directly.
      // --------------------------------------------------------
      final bool hasImagePages =
          attachmentImagePages != null && attachmentImagePages.isNotEmpty;
      final bool hasSingleAttachment =
          attachmentBytes != null &&
          attachmentMimeType != null &&
          attachmentBytes.isNotEmpty;

      if (hasImagePages || hasSingleAttachment) {
        final draft = await _extractSharedDraft(
          trimmedPrompt,
          userId: userId,
          currentUser: currentUser,
          otherParticipants: otherParticipants,
          defaultCurrency: defaultCurrency,
          groupId: groupId,
          contactId: contactId,
          attachmentBytes: attachmentBytes,
          attachmentMimeType: attachmentMimeType,
          attachmentImagePages: attachmentImagePages,
        );

        if (draft == null) {
          return LedgerGeminiResult(
            message: 'Sorry, I ran into an error scanning that bill.',
            actionType: LedgerAiActionType.none,
          );
        }

        return LedgerGeminiResult(
          message: 'Here is the split draft from your bill:',
          actionType: LedgerAiActionType.addSharedDraft,
          draftSharedTransaction: draft,
        );
      }

      // --------------------------------------------------------
      // STAGE 1: ROUTE TEXT INTENT
      // --------------------------------------------------------
      final participantsFormatted = _formatParticipants(
        currentUser: currentUser,
        otherParticipants: otherParticipants,
      );

      final routeJson = await _routeIntent(
        trimmedPrompt,
        userId: userId,
        history: history,
        participantsFormatted: participantsFormatted,
      );

      if (routeJson == null) {
        return LedgerGeminiResult(
          message: 'Sorry, I ran into an error processing that split.',
          actionType: LedgerAiActionType.none,
        );
      }

      final rawAction =
          (routeJson['action_type'] as String? ?? 'NONE').toUpperCase();
      final replyMessage = routeJson['message'] as String? ?? '';

      if (rawAction == 'NONE') {
        return LedgerGeminiResult(
          message: replyMessage.isNotEmpty
              ? replyMessage
              : 'How can I help with this ledger?',
          actionType: LedgerAiActionType.none,
        );
      }

      // --------------------------------------------------------
      // STAGE 2: SPECIALIZED EXTRACTION
      // --------------------------------------------------------
      switch (rawAction) {
        case 'ADD_SHARED_DRAFT':
          final draft = await _extractSharedDraft(
            trimmedPrompt,
            userId: userId,
            currentUser: currentUser,
            otherParticipants: otherParticipants,
            defaultCurrency: defaultCurrency,
            groupId: groupId,
            contactId: contactId,
          );

          if (draft == null) {
            return LedgerGeminiResult(
              message: 'Sorry, I ran into an error creating that split.',
              actionType: LedgerAiActionType.none,
            );
          }

          return LedgerGeminiResult(
            message: replyMessage.isNotEmpty
                ? replyMessage
                : 'Opening split draft...',
            actionType: LedgerAiActionType.addSharedDraft,
            draftSharedTransaction: draft,
          );

        case 'LEDGER_QUERY':
          final queryIntent = await _extractLedgerQueryIntent(
            trimmedPrompt,
            userId: userId,
            participantsFormatted: participantsFormatted,
          );

          if (queryIntent == null) {
            return LedgerGeminiResult(
              message: 'Sorry, I ran into an error checking this ledger.',
              actionType: LedgerAiActionType.none,
            );
          }

          return LedgerGeminiResult(
            message: replyMessage,
            actionType: LedgerAiActionType.ledgerQuery,
            queryIntent: queryIntent,
          );

        default:
          return LedgerGeminiResult(
            message: replyMessage,
            actionType: LedgerAiActionType.none,
          );
      }
    } catch (e, stack) {
      debugPrint('💥 LEDGER GEMINI EXCEPTION: $e');
      debugPrint('💥 STACK: $stack');
      return LedgerGeminiResult(
        message: 'Sorry, I ran into an error processing that split.',
        actionType: LedgerAiActionType.none,
      );
    }
  }
}
