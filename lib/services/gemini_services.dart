import 'dart:convert';
import '../models/transaction.dart';
import '../models/spending_query_models.dart';
import '../models/message.dart';
import 'package:flutter/foundation.dart';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';
import '../constants/env_config.dart';

class GeminiService {
 GeminiService();

  // Reusable schema definition
  static final Map<String, dynamic> _responseSchema = {
    'type': 'OBJECT',
    'properties': {
      'message': {
        'type': 'STRING',
        'description': 'A brief, conversational acknowledgement or reply.',
      },
      'action_type': {
        'type': 'STRING',
        'description': 'Must be one of: QUERY, ADD_DRAFT, CHART, EXPORT, NONE',
      },
      'query_intent': {
        'type': 'OBJECT',
        'nullable': true,
        'properties': {
          'intent_type': {
            'type': 'STRING',
            'description':
                'One of: spending_summary, period_overview, top_categories, top_merchants, list_transactions, unknown',
          },
          'keywords': {
            'type': 'ARRAY',
            'items': {'type': 'STRING'},
            'description': 'Search items/subjects. Exclude action verbs.',
          },
          'start_date': {
            'type': 'STRING',
            'nullable': true,
            'description': 'YYYY-MM-DD',
          },
          'end_date': {
            'type': 'STRING',
            'nullable': true,
            'description': 'YYYY-MM-DD',
          },
          'transaction_type': {
            'type': 'STRING',
            'nullable': true,
            'description': 'expense or income',
          },
          'profile_type': {
            'type': 'STRING',
            'nullable': true,
            'description': 'Personal or Business',
          },
          'payment_method': {'type': 'STRING', 'nullable': true},
          'min_amount': {'type': 'NUMBER', 'nullable': true},
          'max_amount': {'type': 'NUMBER', 'nullable': true},
          'limit': {'type': 'INTEGER', 'nullable': true},
        },
      },
      'chart_intent': {
        'type': 'OBJECT',
        'nullable': true,
        'properties': {
          'chart_type': {
            'type': 'STRING',
            'description': 'pie, bar, or line',
          },
          'group_by': {
            'type': 'STRING',
            'description': 'profile_type, category, or time',
          },
          'start_date': {
            'type': 'STRING',
            'nullable': true,
            'description': 'YYYY-MM-DD',
          },
          'end_date': {
            'type': 'STRING',
            'nullable': true,
            'description': 'YYYY-MM-DD',
          },
        },
      },
      'draft_transaction': {
        'type': 'OBJECT',
        'nullable': true,
        'properties': {
          'amount': {'type': 'NUMBER', 'description': 'Numeric amount only.'},
          'currency': {
            'type': 'STRING',
            'description':
                '3-letter currency code: USD, INR, EUR, GBP, AED, CAD, AUD.',
          },
          'transaction_type': {
            'type': 'STRING',
            'description': 'expense, income, or transfer',
          },
          'profile_type': {
            'type': 'STRING',
            'description': 'Personal or Business',
          },
          'category': {
            'type': 'STRING',
            'nullable': true,
            'description': 'e.g., Food, Travel, Shopping, Bills, Entertainment.',
          },
          'subcategory': {
            'type': 'STRING',
            'nullable': true,
            'description': 'e.g., Restaurant, Coffee, Groceries, Flight, Taxi.',
          },
          'merchant': {
            'type': 'STRING',
            'nullable': true,
            'description': 'Vendor or shop name (e.g. Starbucks, Uber).',
          },
          'payment_method': {
            'type': 'STRING',
            'nullable': true,
            'description': 'Cash, Credit Card, Debit Card, UPI, or Bank.',
          },
          'payment_name': {'type': 'STRING', 'nullable': true},
          'note': {'type': 'STRING', 'nullable': true},
          'date': {
            'type': 'STRING',
            'description': 'Date in YYYY-MM-DD format.',
          },
        },
      },
    },
    'required': ['message', 'action_type'],
  };

String _getSystemInstruction() {
    final now = DateTime.now();
    final today =
        "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";

    return '''
You are Expilio, a personal finance assistant.
Today's Date: $today (${now.year}).

DECISION RULES:
1. "action_type": Must be strictly one of ["QUERY", "ADD_DRAFT", "CHART", "EXPORT", "NONE"].
2. "ADD_DRAFT": Choose when the user records spending, buying, earning, or receiving money (e.g., "I spent \$10 on coffee today at Starbucks").
  - Extract: amount, currency (default "USD" unless specified), merchant ("Starbucks"), category ("Food"), subcategory ("Coffee"), payment_method (if mentioned, else "Cash"), and note.
  - Resolve relative dates ("today", "yesterday", "last Friday") into exact YYYY-MM-DD dates using Today's Date.
  - Set "query_intent" to null.
3. "QUERY": Choose when the user asks questions about their existing transactions, totals, or history (e.g., "How much did I spend on coffee in May?").
  - Extract keywords and date ranges into "query_intent".
  - "intent_type" must be strictly one of: ["spending_summary", "period_overview", "top_categories", "top_merchants", "list_transactions", "unknown"].
  - Set "draft_transaction" to null.
4. "NONE": Choose for casual conversation or non-transaction advice. Set both nested objects to null.
5. "IMAGE / RECEIPT ATTACHED": If an image/document is provided, treat it as a receipt or bill. Extract the total amount, merchant/store name, transaction date, and likely category into "ADD_DRAFT".
6. "CHART": Choose when the user asks to visualize, compare visually, graph, or chart spending (e.g., "Compare personal vs business spending this month", "Show a chart of my expenses").
- "chart_type": "pie" for distributions (e.g. personal vs business), "bar" for categorized comparisons, "line" for trends over time.
- "group_by": "profile_type" when comparing personal vs business, "category" for spending categories, "time" for daily/monthly trends.
- Extract "start_date" and "end_date" based on Today's Date.
- Set "draft_transaction" and "query_intent" to null.
7. "EXPORT": Use when the user asks to export, download, email, or share their transactions as CSV, spreadsheet, or report.
- Populate "query_intent" with date range and any specified filters.
- If the user doesn't explicitly mention "expenses only" or "income only", leave "transaction_type" as null.
- Set "draft_transaction" and "chart_intent" to null.
''';
  }

Future<GeminiChatResult> processMessage(
    String prompt, {
    List<MessageModel> history = const [],
    Uint8List? attachmentBytes,
    String? attachmentMimeType,
  }) async {
    try {
      // 1. Sliding window: keep only the last 6 messages (3 turns of conversation)
      const int contextLimit = 6;
      final recentHistory = history.length > contextLimit
          ? history.sublist(history.length - contextLimit)
          : history;

      // 2. Convert and sanitize history to enforce strict user/model alternation
      final List<Map<String, dynamic>> contents = [];

      String? lastRole;

      for (final msg in recentHistory) {
        if (msg.message.trim().isEmpty ||
            msg.message.toLowerCase().contains("sorry, i ran into an error")) {
          continue;
        }

        final role = (msg.role == 'user') ? 'user' : 'model';

        // Discard consecutive identical roles to guarantee strict alternating turns
        if (role == lastRole) {
          continue;
        }

        contents.add({
          'role': role,
          'parts': [
            {'text': msg.message}
          ],
        });
        lastRole = role;
      }

      // 3. Ensure history does NOT end with a 'user' role before appending prompt
      if (contents.isNotEmpty && contents.last['role'] == 'user') {
        contents.removeLast();
      }

      // 4. Append current user prompt (supports multimodal image input)
      final List<Map<String, dynamic>> userParts = [];

      if (attachmentBytes != null &&
          attachmentMimeType != null &&
          attachmentBytes.isNotEmpty) {
        userParts.add({
          'inlineData': {
            'mimeType': attachmentMimeType,
            'data': base64Encode(attachmentBytes),
          }
        });
      }

      final effectivePrompt = prompt.trim().isNotEmpty
          ? prompt.trim()
          : "Scan this receipt and log the transaction.";
      userParts.add({'text': effectivePrompt});

      contents.add({
        'role': 'user',
        'parts': userParts,
      });

      // 5. Send to Cloudways /ai/query proxy
      final userId = FirebaseAuth.instance.currentUser?.uid ?? '';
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
              {'text': _getSystemInstruction()}
            ]
          },
          'generation_config': {
            'responseMimeType': 'application/json',
            'responseSchema': _responseSchema,
          },
        }),
      );

      if (httpResponse.statusCode != 200) {
        debugPrint(
            "💥 AI PROXY HTTP ${httpResponse.statusCode}: ${httpResponse.body}");
        return GeminiChatResult(
          message: "Sorry, I ran into an error processing that.",
          actionType: AiActionType.none,
        );
      }

      final Map<String, dynamic> outerJson = jsonDecode(httpResponse.body);
      final candidates = outerJson['candidates'] as List<dynamic>?;
      final rawText = candidates != null && candidates.isNotEmpty
          ? (candidates[0]['content']?['parts']?[0]?['text'] as String?)
          : null;

      if (rawText == null || rawText.trim().isEmpty) {
        return GeminiChatResult(
          message: "I couldn't process that. Please try again.",
          actionType: AiActionType.none,
        );
      }

      final Map<String, dynamic> json = jsonDecode(rawText);
      final rawAction = json['action_type'] as String? ?? 'NONE';
      final message = json['message'] as String? ?? '';

      if (rawAction == 'ADD_DRAFT' && json['draft_transaction'] != null) {
        final draftMap = Map<String, dynamic>.from(json['draft_transaction']);
        final now = DateTime.now();

        DateTime parsedDate = now;
        if (draftMap['date'] != null &&
            (draftMap['date'] as String).trim().isNotEmpty) {
          final d = DateTime.tryParse(draftMap['date']);
          if (d != null) parsedDate = d;
        }

        final rawAmount = (draftMap['amount'] as num?)?.toDouble() ?? 0.0;
        final currency = draftMap['currency'] as String? ?? 'USD';

        final draft = TransactionModel(
          userId: 'local_user',
          amount: rawAmount,
          currency: currency,
          exchangeRate: 1.0,
          baseAmount: rawAmount,
          transactionType:
              (draftMap['transaction_type'] as String?)?.toLowerCase() ??
                  'expense',
          profileType: draftMap['profile_type'] as String? ?? 'Personal',
          category: draftMap['category'] as String? ?? 'Food',
          subCategory: draftMap['subcategory'] as String? ?? 'Coffee',
          merchant: draftMap['merchant'] as String?,
          paymentMethod: draftMap['payment_method'] as String? ?? 'Cash',
          paymentName: draftMap['payment_name'] as String?,
          note:
              draftMap['note'] as String? ?? draftMap['subcategory'] as String?,
          date: parsedDate,
          source: 'chat',
          createdAt: now,
          updatedAt: now,
        );

        return GeminiChatResult(
          message: message.isNotEmpty ? message : "Opening transaction form...",
          actionType: AiActionType.addDraft,
          draftTransaction: draft,
        );
      }

      if (rawAction == 'QUERY' && json['query_intent'] != null) {
        final intentMap = Map<String, dynamic>.from(json['query_intent']);
        intentMap['intent'] = intentMap['intent_type'];

        return GeminiChatResult(
          message: message,
          actionType: AiActionType.query,
          queryIntent: SpendingQueryIntent.fromJson(intentMap),
        );
      }

      if (rawAction == 'CHART' && json['chart_intent'] != null) {
        final chartMap = Map<String, dynamic>.from(json['chart_intent']);
        return GeminiChatResult(
          message: message.isNotEmpty ? message : "Here is your breakdown:",
          actionType: AiActionType.chart,
          chartIntent: ChartIntent.fromJson(chartMap),
        );
      }

      if (rawAction == 'EXPORT' && json['query_intent'] != null) {
        final intentMap = Map<String, dynamic>.from(json['query_intent']);
        intentMap['intent'] = intentMap['intent_type'];

        return GeminiChatResult(
          message: message.isNotEmpty ? message : "Preparing your export...",
          actionType: AiActionType.export,
          queryIntent: SpendingQueryIntent.fromJson(intentMap),
        );
      }

      return GeminiChatResult(
        message: message,
        actionType: AiActionType.none,
      );
    } catch (e, stack) {
      debugPrint("💥 REAL GEMINI EXCEPTION: $e");
      debugPrint("💥 STACK: $stack");
      return GeminiChatResult(
        message: "Sorry, I ran into an error processing that.",
        actionType: AiActionType.none,
      );
    }
  }

}