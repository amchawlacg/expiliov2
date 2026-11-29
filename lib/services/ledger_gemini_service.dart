import 'dart:convert';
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

  // Specialized Ledger Response Schema (JSON Schema Map for /ai/query proxy)
  static final Map<String, dynamic> _ledgerResponseSchema = {
    'type': 'OBJECT',
    'properties': {
      'message': {
        'type': 'STRING',
        'description': 'A concise acknowledgement or answer to the user.',
      },
      'action_type': {
        'type': 'STRING',
        'description':
            'Must be strictly one of: ADD_SHARED_DRAFT, LEDGER_QUERY, NONE',
      },
      'draft_shared_transaction': {
        'type': 'OBJECT',
        'nullable': true,
        'properties': {
          'title': {
            'type': 'STRING',
            'description':
                'Description of the expense or payment (e.g. Dinner, Uber, Groceries).',
          },
          'total_amount': {
            'type': 'NUMBER',
            'description': 'Total numeric cost.',
          },
          'currency': {
            'type': 'STRING',
            'description':
                '3-letter currency code (e.g. USD, INR, EUR, GBP).',
          },
          'paid_by_name': {
            'type': 'STRING',
            'description':
                'The name of the person who paid. Must match Me or one of the participants.',
          },
          'split_type': {
            'type': 'STRING',
            'description': 'EQUAL, EXACT, or PERCENTAGE.',
          },
          'is_settlement': {
            'type': 'BOOLEAN',
            'description':
                'true if this is a debt settlement / direct repayment, false if it is a shared expense.',
          },
          'date': {
            'type': 'STRING',
            'description': 'YYYY-MM-DD format.',
          },
          'shares': {
            'type': 'ARRAY',
            'description': 'List of participant shares.',
            'items': {
              'type': 'OBJECT',
              'properties': {
                'participant_name': {
                  'type': 'STRING',
                  'description':
                      'Exact name from the allowed participants list or "Me".',
                },
                'amount': {
                  'type': 'NUMBER',
                  'description': 'Exact owed amount for this participant.',
                },
              },
              'required': ['participant_name', 'amount'],
            },
          },
        },
        'required': [
          'title',
          'total_amount',
          'paid_by_name',
          'split_type',
          'shares',
        ],
      },
      'query_intent': {
        'type': 'OBJECT',
        'nullable': true,
        'properties': {
          'intent_type': {
            'type': 'STRING',
            'description':
                'balance_check, who_owes_whom, transaction_history, or unknown',
          },
          'target_name': {
            'type': 'STRING',
            'nullable': true,
            'description': 'Name of the specific person asked about, if any.',
          },
        },
      },
    },
    'required': ['message', 'action_type'],
  };

  String _getSystemInstruction({
    required String currentUserName,
    required List<String> participantNames,
    required String defaultCurrency,
  }) {
    final now = DateTime.now();
    final today =
        "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";

    final participantsFormatted = [
      'Me ($currentUserName)',
      ...participantNames.map((name) => '"$name"'),
    ].join(', ');

    return '''
You are Expilio Ledger Assistant, an expert bill-splitting and expense-sharing manager.
Today's Date: $today (${now.year}).
Default Currency: $defaultCurrency.

Known Members in this chat thread:
$participantsFormatted

RULES:
1. "action_type": Must be one of ["ADD_SHARED_DRAFT", "LEDGER_QUERY", "NONE"].
2. "ADD_SHARED_DRAFT":
  - Select when the user logs a shared expense or settlement (e.g., "I paid 60 for dinner with Rahul", "Paid Shubham 30", "Split 100 groceries equally").
  - "paid_by_name": Identify who paid. If user says "I paid", "Paid by me", use "Me". If someone else paid ("Rahul paid"), use their exact name.
  - "is_settlement": true if repaying a debt (e.g. "I paid Rahul 20 to settle up"), false if splitting a new expense.
  - "shares": Calculate each participant's share based on the split type. If "equal" among N members, divide total evenly.
  - Every participant in "shares" must match either "Me" or one of the known member names.
  - Resolve relative dates ("today", "yesterday") to YYYY-MM-DD using Today's Date.
3. "LEDGER_QUERY":
  - Select when the user asks questions about balances, who owes whom, or past split transactions (e.g. "How much do I owe Rahul?", "Who paid for dinner?").
4. "NONE":
  - Use for casual greetings or non-ledger questions. Set draft and query objects to null.
''';
  }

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
  }) async {
    try {
      
      // Add recent history (up to last 6 messages)
      const int contextLimit = 6;
      final recentHistory = history.length > contextLimit
          ? history.sublist(history.length - contextLimit)
          : history;

      final List<Map<String, dynamic>> contents = [];

      String? lastRole;
      for (final item in recentHistory) {
        if (item.message.trim().isEmpty ||
            item.status == 'failed' ||
            item.message.toLowerCase().contains("sorry, i ran into an error")) {
          continue;
        }

        final role = item.role == 'user' ? 'user' : 'model';
        final text = item.message;
        if (role == lastRole) continue;

        contents.add({
          'role': role,
          'parts': [
            {'text': text},
          ],
        });
        lastRole = role;
      }

      if (contents.isNotEmpty && contents.last['role'] == 'user') {
        contents.removeLast();
      }

      // Add user input and optional receipt/bill image
      final List<Map<String, dynamic>> userParts = [];
      if (attachmentBytes != null &&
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
          : "Scan this bill and draft a split.";
      userParts.add({'text': effectivePrompt});
      contents.add({
        'role': 'user',
        'parts': userParts,
      });

      final systemInstructionText = _getSystemInstruction(
        currentUserName: currentUser.displayName,
        participantNames: otherParticipants.map((p) => p.displayName).toList(),
        defaultCurrency: defaultCurrency,
      );

      final userId =
          FirebaseAuth.instance.currentUser?.uid ?? currentUser.id;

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
              {'text': systemInstructionText},
            ],
          },
          'generation_config': {
            'responseMimeType': 'application/json',
            'responseSchema': _ledgerResponseSchema,
          },
        }),
      );

      if (httpResponse.statusCode != 200) {
        debugPrint(
          "💥 LEDGER AI PROXY HTTP ${httpResponse.statusCode}: ${httpResponse.body}",
        );
        return LedgerGeminiResult(
          message: "Sorry, I ran into an error processing that split.",
          actionType: LedgerAiActionType.none,
        );
      }

      final Map<String, dynamic> outerJson = jsonDecode(httpResponse.body);
      final candidates = outerJson['candidates'] as List<dynamic>?;
      final rawText = candidates != null && candidates.isNotEmpty
          ? (candidates[0]['content']?['parts']?[0]?['text'] as String?)
          : null;

      if (rawText == null || rawText.trim().isEmpty) {
        return LedgerGeminiResult(
          message: "I couldn't process that ledger request.",
          actionType: LedgerAiActionType.none,
        );
      }

      final Map<String, dynamic> json = jsonDecode(rawText);
      final rawAction = json['action_type'] as String? ?? 'NONE';
      final message = json['message'] as String? ?? '';

      if (rawAction == 'ADD_SHARED_DRAFT' &&
          json['draft_shared_transaction'] != null) {
        final draftMap =
            Map<String, dynamic>.from(json['draft_shared_transaction']);
        final now = DateTime.now();

        DateTime parsedDate = now;
        if (draftMap['date'] != null &&
            (draftMap['date'] as String).isNotEmpty) {
          final d = DateTime.tryParse(draftMap['date']);
          if (d != null) parsedDate = d;
        }

        final double totalAmount =
            (draftMap['total_amount'] as num?)?.toDouble() ?? 0.0;
        final String currency =
            draftMap['currency'] as String? ?? defaultCurrency;
        final String rawPayerName =
            draftMap['paid_by_name'] as String? ?? 'Me';

        // Resolve Payer ID
        String payerId = currentUser.id;
        String payerDisplayName = currentUser.displayName;

        if (rawPayerName.toLowerCase() != 'me') {
          final matched = otherParticipants.firstWhere(
            (p) =>
                p.displayName.trim().toLowerCase() ==
                rawPayerName.trim().toLowerCase(),
            orElse: () => currentUser,
          );
          payerId = matched.id;
          payerDisplayName = matched.displayName;
        }

        // Map Shares to {userId: amount} map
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
                (p) =>
                    p.displayName.trim().toLowerCase() == name.toLowerCase(),
                orElse: () => currentUser,
              );
              splitDetails[participant.id] = amount;
            }
          }
        }

        final draft = SharedTransactionModel(
          groupId: groupId,
          contactId: contactId,
          title: draftMap['title'] as String? ?? 'Expense',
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

        return LedgerGeminiResult(
          message: message.isNotEmpty ? message : "Drafted split transaction:",
          actionType: LedgerAiActionType.addSharedDraft,
          draftSharedTransaction: draft,
        );
      }

      if (rawAction == 'LEDGER_QUERY' && json['query_intent'] != null) {
        return LedgerGeminiResult(
          message: message,
          actionType: LedgerAiActionType.ledgerQuery,
          queryIntent: Map<String, dynamic>.from(json['query_intent']),
        );
      }

      return LedgerGeminiResult(
        message: message,
        actionType: LedgerAiActionType.none,
      );
    } catch (e, stack) {
      debugPrint("💥 LEDGER GEMINI EXCEPTION: $e");
      debugPrint("💥 STACK: $stack");
      return LedgerGeminiResult(
        message: "Sorry, I ran into an error processing that split.",
        actionType: LedgerAiActionType.none,
      );
    }
  }
}