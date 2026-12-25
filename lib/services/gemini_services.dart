import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';

import '../models/transaction.dart';
import '../models/spending_query_models.dart';
import '../models/message.dart';
import '../constants/env_config.dart';
import '../constants/expense_categories.dart';
import 'preference_service.dart';

class GeminiService {
  GeminiService();

  // ============================================================
  // STAGE 1: LIGHTWEIGHT ROUTER SCHEMA
  // ============================================================

  static final Map<String, dynamic> _routerSchema = {
    'type': 'OBJECT',
    'properties': {
      'action_type': {
        'type': 'STRING',
        'enum': ['QUERY', 'ADD_DRAFT', 'CHART', 'EXPORT', 'NONE'],
      },
      'message': {'type': 'STRING'},
    },
    'required': ['action_type', 'message'],
  };

  // ============================================================
  // STAGE 2A: DRAFT TRANSACTION SCHEMA
  // ============================================================

  static final Map<String, dynamic> _draftSchema = {
    'type': 'OBJECT',
    'properties': {
      'amount': {'type': 'NUMBER'},
      'currency': {'type': 'STRING'},
      'transaction_type': {
        'type': 'STRING',
        'enum': ['expense', 'income', 'transfer'],
      },
      'profile_type': {
        'type': 'STRING',
        'enum': ['Personal', 'Business'],
      },
      'category_pair': {
        'type': 'STRING',
        'enum': DefaultCategories.defaults
            .expand(
              (c) => (c.subcategories.isEmpty ? ['Other'] : c.subcategories)
                  .map((sub) => '${c.name} > $sub'),
            )
            .toSet()
            .toList(),
      },
      'merchant': {'type': 'STRING', 'nullable': true},
      'payment_method': {'type': 'STRING', 'nullable': true},
      'payment_name': {'type': 'STRING', 'nullable': true},
      'note': {'type': 'STRING', 'nullable': true},
      'date': {'type': 'STRING'},
    },
    'required': [
      'amount',
      'currency',
      'transaction_type',
      'profile_type',
      'category_pair',
      'date',
    ],
  };

  static final Map<String, dynamic> _attachmentDraftsSchema = {
    'type': 'OBJECT',
    'properties': {
      'transactions': {
        'type': 'ARRAY',
        'items': _draftSchema,
      },
    },
    'required': ['transactions'],
  };

  // ============================================================
  // STAGE 2B: CHART INTENT SCHEMA
  // ============================================================

  static final Map<String, dynamic> _chartSchema = {
    'type': 'OBJECT',
    'properties': {
      'chart_type': {
        'type': 'STRING',
        'enum': ['pie', 'bar', 'line'],
      },
      'group_by': {
        'type': 'STRING',
        'enum': [
          'profile_type',
          'category',
          'subcategory',
          'merchant',
          'payment_method',
          'time',
        ],
      },
      'category': {'type': 'STRING', 'nullable': true},
      'payment_method': {'type': 'STRING', 'nullable': true},
      'keywords': {
        'type': 'ARRAY',
        'items': {'type': 'STRING'},
      },
      'profile_type': {'type': 'STRING', 'nullable': true},
      'transaction_type': {'type': 'STRING', 'nullable': true},
      'start_date': {'type': 'STRING', 'nullable': true},
      'end_date': {'type': 'STRING', 'nullable': true},
    },
    'required': ['chart_type', 'group_by', 'keywords'],
  };

  // ============================================================
  // STAGE 2C: QUERY / EXPORT INTENT SCHEMA
  // ============================================================

  static final Map<String, dynamic> _querySchema = {
    'type': 'OBJECT',
    'properties': {
      'intent_type': {
        'type': 'STRING',
        'enum': [
          'spending_summary',
          'period_overview',
          'top_categories',
          'top_merchants',
          'list_transactions',
          'unknown',
        ],
      },
      'keywords': {
        'type': 'ARRAY',
        'items': {'type': 'STRING'},
      },
      'start_date': {'type': 'STRING', 'nullable': true},
      'end_date': {'type': 'STRING', 'nullable': true},
      'transaction_type': {'type': 'STRING', 'nullable': true},
      'profile_type': {'type': 'STRING', 'nullable': true},
      'payment_method': {'type': 'STRING', 'nullable': true},
      'min_amount': {'type': 'NUMBER', 'nullable': true},
      'max_amount': {'type': 'NUMBER', 'nullable': true},
      'limit': {'type': 'INTEGER', 'nullable': true},
    },
    'required': ['intent_type', 'keywords'],
  };

  // ============================================================
  // DATE AND CURRENCY HELPERS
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

    // 1. Standard ISO (YYYY-MM-DD or full ISO-8601)
    final iso = DateTime.tryParse(cleaned);
    if (iso != null) return iso;

    // 2. Numeric: DD/MM/YYYY, MM/DD/YYYY, or YYYY/MM/DD (handles spaces like "01 / 02 / 2020")
    final numMatch = RegExp(
      r'^(\d{1,4})\s*[/\-\.]\s*(\d{1,2})\s*[/\-\.]\s*(\d{1,4})$',
    ).firstMatch(cleaned);
    if (numMatch != null) {
      final a = int.parse(numMatch.group(1)!);
      final b = int.parse(numMatch.group(2)!);
      final c = int.parse(numMatch.group(3)!);

      if (a > 31) return DateTime(a, b, c); // YYYY-MM-DD
      final year = c < 100 ? 2000 + c : c;
      if (a > 12) return DateTime(year, b, a); // DD/MM/YYYY
      if (b > 12) return DateTime(year, a, b); // MM/DD/YYYY
      return DateTime(year, b, a); // Default ambiguous to DD/MM/YYYY
    }

    // 3. Named months: "02 June, 2030" or "June 02, 2030"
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

  Future<String> _resolveDefaultCurrency() async {
    final rawCurrency = await PreferencesService.getBaseCurrency();

    final trimmed = rawCurrency.split(' ').first.trim();

    return trimmed.isNotEmpty ? trimmed : 'USD';
  }

  // ============================================================
  // LOW-LEVEL GEMINI HTTP CALL
  // ============================================================

  /// Calls the VPS /ai/query proxy.
  ///
  /// Returns a decoded JSON map or null if the request fails.
  Future<Map<String, dynamic>?> _callGemini({
    required List<Map<String, dynamic>> contents,
    required String systemInstruction,
    required Map<String, dynamic> responseSchema,
  }) async {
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
        'AI PROXY HTTP ${httpResponse.statusCode}: '
        '${httpResponse.body}',
      );
      return null;
    }

    final decodedResponse = jsonDecode(httpResponse.body);

    if (decodedResponse is! Map<String, dynamic>) {
      debugPrint('Invalid Gemini proxy response format.');
      return null;
    }

    final candidates = decodedResponse['candidates'];

    if (candidates is! List || candidates.isEmpty) {
      debugPrint('Gemini returned no candidates.');
      return null;
    }

    final firstCandidate = candidates.first;

    if (firstCandidate is! Map) {
      return null;
    }

    final content = firstCandidate['content'];

    if (content is! Map) {
      return null;
    }

    final parts = content['parts'];

    if (parts is! List || parts.isEmpty) {
      return null;
    }

    final firstPart = parts.first;

    if (firstPart is! Map) {
      return null;
    }

    final rawText = firstPart['text'];

    if (rawText is! String || rawText.trim().isEmpty) {
      return null;
    }

    final parsedJson = jsonDecode(rawText);

    if (parsedJson is! Map) {
      debugPrint('Gemini response is not a JSON object.');
      return null;
    }

    return Map<String, dynamic>.from(parsedJson);
  }

  // ============================================================
  // CONVERSATION HISTORY SANITIZATION
  // ============================================================

  /// Returns recent conversation history in Gemini contents format.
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
          msg.message.toLowerCase().contains('sorry, i ran into an error')) {
        continue;
      }

      final role = msg.role == 'user' ? 'user' : 'model';

      // Avoid consecutive messages with the same role.
      if (role == lastRole) {
        continue;
      }

      contents.add({
        'role': role,
        'parts': [
          {'text': msg.message},
        ],
      });

      lastRole = role;
    }

    // Remove the final user message if necessary.
    // The current prompt will be added separately.
    if (contents.isNotEmpty && contents.last['role'] == 'user') {
      contents.removeLast();
    }

    return contents;
  }

  // ============================================================
  // STAGE 1: ROUTE USER INTENT
  // ============================================================

  Future<Map<String, dynamic>?> _routeIntent(
    String prompt,
    List<MessageModel> history,
  ) async {
    final List<Map<String, dynamic>> contents = _buildSanitizedHistory(
      history,
      contextLimit: 4,
    );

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
Classify the user's message for Expilio (a personal finance app)
and provide a brief conversational reply in "message".

Today: $todayWeekday, ${_todayIso()}.

Pick one action_type:

- EXPORT: User asks to export/download CSV, spreadsheet,
  or file report of transactions.
  In "message", write a short intro for a completed export (e.g., "Here is your CSV export:"). Never say you are preparing it or ask the user to wait.

- CHART: User asks for a chart, graph, plot, trend,
  or visual comparison (pie, bar, line).
  In "message", write a short intro for a completed chart (e.g., "Here is your spending breakdown:"). Never say you are generating it or ask the user to wait.

- ADD_DRAFT: User logs a new expense, income, or transfer.
  In "message", state that you are opening a transaction draft for review (do not claim it is already logged or saved).

- QUERY: User asks text questions about past transactions,
  totals, top categories, or merchants.
  In "message", write a short intro for already-fetched results (e.g., "Here is your summary:"). Never say you are calculating, checking, or ask the user to wait.

- NONE: General chat, greetings, or finance advice
  unrelated to user records.
  For factual or direct questions (like the date), answer directly and stop—do not append filler follow-ups like "How can I help you...?" unless the user just sent a greeting.
''';

    return _callGemini(
      contents: contents,
      systemInstruction: systemPrompt,
      responseSchema: _routerSchema,
    );
  }

  // ============================================================
  // STAGE 2A: EXTRACT TRANSACTION DRAFT
  // ============================================================

  /// Supports text, images and PDF attachments.
  Future<TransactionModel?> _extractDraftTransaction(
    String prompt, {
    required String defaultCurrency,
    Uint8List? attachmentBytes,
    String? attachmentMimeType,
  }) async {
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
        : 'Scan this receipt and extract the transaction.';

    userParts.add({'text': effectivePrompt});

    final systemPrompt =
        '''
Extract transaction details.

Today: ${_todayIso()}.
Default currency: $defaultCurrency.

Rules:
- Default transaction_type to "expense" for receipts and invoices unless the user explicitly says it is income, payment received, or a refund.
- For invoices/receipts, use the final Grand Total / Amount Paid as amount, the Invoice/Receipt Date (not Due Date) as date, and the seller/vendor ("From") as merchant.
- Format all dates as YYYY-MM-DD (resolve relative dates like "today", "yesterday", "last Friday").
- Return currency as a 3-letter ISO code (e.g. USD, INR, EUR).
- Default profile_type to "Personal" unless business/work is mentioned or clearly a business invoice.
- Default payment_method to "Cash" if not specified.
- Pick the best matching "category_pair" from the schema enum.
- For transfers, pick a "Transfer > ..." pair (or "Other > Other" if unsure).
''';

    final json = await _callGemini(
      contents: [
        {'role': 'user', 'parts': userParts},
      ],
      systemInstruction: systemPrompt,
      responseSchema: _draftSchema,
    );

    if (json == null) {
      return null;
    }

    return _mapJsonToTransaction(json, defaultCurrency: defaultCurrency);
  }

  /// Extracts one or more transactions from an image, unlocked PDF, or
  /// locally-rendered PDF page images (for password-protected statements).
  Future<List<TransactionModel>?> _extractDraftTransactionsFromAttachment(
    String prompt, {
    required String defaultCurrency,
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
        : 'Scan this document and extract all transactions.';

    userParts.add({'text': effectivePrompt});

    final systemPrompt =
        '''
Extract transaction(s) from the attached receipt, invoice, or bank/credit card statement.

Today: ${_todayIso()}.
Default currency: $defaultCurrency.

Rules:
- If this is a single receipt or invoice, return a 1-item "transactions" array using the final Grand Total / Amount Paid as amount, the Invoice/Receipt Date (not Due Date) as date, and the seller/vendor ("From") as merchant.
- If this is a credit card or bank statement with multiple line items, return each individual purchase/charge as its own object in "transactions".
- SKIP non-transaction summary rows: Opening Balance, Closing Balance, Total Amount Due, Minimum Amount Due, Reward Points, Credit Limit, and Credit Card Bill Payments (e.g. "PAYMENT RECEIVED", "AUTOPAY", "BBPS PAYMENT").
- For credit card statements, set payment_method to "Credit Card" and payment_name to the card/bank name if visible (e.g. "Axis Bank Credit Card").
- Default transaction_type to "expense" unless clearly income, refund, or credit.
- Format all dates as YYYY-MM-DD.
- Return currency as a 3-letter ISO code (e.g. USD, INR, EUR).
- Default profile_type to "Personal" unless business/work is mentioned or clearly a business invoice.
- Default payment_method to "Cash" only if not specified and not a card/bank statement.
- Pick the best matching "category_pair" from the schema enum.
''';

    final json = await _callGemini(
      contents: [
        {'role': 'user', 'parts': userParts},
      ],
      systemInstruction: systemPrompt,
      responseSchema: _attachmentDraftsSchema,
    );

    if (json == null) return null;

    final rawList = json['transactions'];
    if (rawList is! List || rawList.isEmpty) return null;

    final now = DateTime.now();
    final List<TransactionModel> results = [];

    for (final item in rawList) {
      if (item is Map) {
        final tx = _mapJsonToTransaction(
          Map<String, dynamic>.from(item),
          defaultCurrency: defaultCurrency,
          timestamp: now,
        );
        if (tx.amount > 0) {
          results.add(tx);
        }
      }
    }

    return results.isEmpty ? null : results;
  }

  TransactionModel _mapJsonToTransaction(
    Map<String, dynamic> json, {
    required String defaultCurrency,
    DateTime? timestamp,
  }) {
    final now = timestamp ?? DateTime.now();

    DateTime parsedDate = now;
    final dateValue = json['date']?.toString().trim();
    if (dateValue != null && dateValue.isNotEmpty) {
      final parsed = _parseFlexibleDate(dateValue);
      if (parsed != null) {
        parsedDate = parsed;
      }
    }

    final rawAmount = (json['amount'] as num?)?.toDouble() ?? 0.0;
    final currencyValue = json['currency']?.toString().trim();
    final currency = currencyValue != null && currencyValue.isNotEmpty
        ? currencyValue
        : defaultCurrency;

    final transactionType =
        (json['transaction_type'] as String?)?.toLowerCase() ?? 'expense';

    String resolvedCategory =
        transactionType == 'transfer' ? 'Transfer' : 'Other';
    String resolvedSubCategory = 'Other';

    final rawPair = json['category_pair']?.toString().trim();
    if (rawPair != null && rawPair.contains('>')) {
      final parts = rawPair.split('>');
      final catPart = parts[0].trim();
      final subPart = parts.sublist(1).join('>').trim();
      if (catPart.isNotEmpty) resolvedCategory = catPart;
      if (subPart.isNotEmpty) resolvedSubCategory = subPart;
    }

    return TransactionModel(
      userId: FirebaseAuth.instance.currentUser?.uid ?? 'local_user',
      amount: rawAmount,
      currency: currency,
      exchangeRate: 1.0,
      baseAmount: rawAmount,
      transactionType: transactionType,
      profileType: json['profile_type'] as String? ?? 'Personal',
      category: resolvedCategory,
      subCategory: resolvedSubCategory,
      merchant: json['merchant'] as String?,
      paymentMethod: json['payment_method'] as String? ?? 'Cash',
      paymentName: json['payment_name'] as String?,
      note: json['note'] as String? ??
          (resolvedSubCategory != 'Other' ? resolvedSubCategory : null),
      date: parsedDate,
      source: 'chat',
      createdAt: now,
      updatedAt: now,
    );
  }

  // ============================================================
  // STAGE 2B: EXTRACT CHART INTENT
  // ============================================================

  Future<ChartIntent?> _extractChartIntent(String prompt) async {
    final now = DateTime.now();
    final monthStart =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
    final lastDay = DateTime(now.year, now.month + 1, 0).day;
    final monthEnd =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${lastDay.toString().padLeft(2, '0')}';

    final systemPrompt =
        '''
Extract chart parameters.

Today: ${_todayIso()}.
Dates: YYYY-MM-DD.
If no timeframe is mentioned, default start_date="$monthStart" and end_date="$monthEnd" (keep null for all-time/overall).

Rules:
- chart_type: "pie" for proportions/shares, "bar" for comparisons, "line" for trends over time.
- group_by: match the requested breakdown dimension ("subcategory" for subcategories or items inside one category, "merchant" for stores/vendors, "payment_method" for cash/card/UPI, "profile_type" for personal vs business, "time" for daily/chronological trends, else "category").
- category: set if scoped to a single parent category (e.g. "Food"), else null.
- payment_method: set if filtered to a specific method, else null.
- keywords: specific item, subcategory, or merchant filter words (empty list if general).
- profile_type: "Personal" or "Business" if filtered, else null.
- transaction_type: "expense" or "income" (default "expense").
''';

    final json = await _callGemini(
      contents: [
        {
          'role': 'user',
          'parts': [
            {'text': prompt},
          ],
        },
      ],
      systemInstruction: systemPrompt,
      responseSchema: _chartSchema,
    );

    if (json == null) {
      return null;
    }

    return ChartIntent.fromJson(json);
  }

  // ============================================================
  // STAGE 2C: EXTRACT QUERY / EXPORT INTENT
  // ============================================================

  Future<SpendingQueryIntent?> _extractQueryIntent(
    String prompt, {
    bool isExport = false,
  }) async {
    final now = DateTime.now();
    final monthStart =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
    final lastDay = DateTime(now.year, now.month + 1, 0).day;
    final monthEnd =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${lastDay.toString().padLeft(2, '0')}';

    final exportRule = isExport
        ? '''
This is a CSV EXPORT request.
Exclude words like "export", "csv", "transactions", "file"
from keywords.
Keep transaction_type null unless "expense" or "income"
is explicitly requested.
Leave start_date and end_date null unless a timeframe is explicitly mentioned.
'''
        : '''
Pick the matching intent_type:
spending_summary, period_overview, top_categories,
top_merchants, list_transactions.

If no timeframe is mentioned, default start_date="$monthStart" and end_date="$monthEnd" (keep null for all-time/overall or list_transactions).
''';

    final systemPrompt =
        '''
Extract database query filters.

Today: ${_todayIso()}.
Dates: YYYY-MM-DD.

$exportRule

- keywords: specific item, merchant, or category words only
  (empty list if general).

- profile_type: "Personal" or "Business" if specified,
  else null.

- transaction_type: "expense" or "income" if specified,
  else null.
''';

    final json = await _callGemini(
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

    if (json == null) {
      if (isExport) {
        return SpendingQueryIntent(
          intent: SpendingIntentType.spendingSummary,
          keywords: const [],
        );
      }

      return null;
    }

    final intentMap = Map<String, dynamic>.from(json);

    intentMap['intent'] = intentMap['intent_type'] ?? 'spending_summary';

    return SpendingQueryIntent.fromJson(intentMap);
  }

  // ============================================================
  // MAIN MESSAGE PROCESSOR
  // ============================================================

  Future<GeminiChatResult> processMessage(
    String prompt, {
    List<MessageModel> history = const [],
    Uint8List? attachmentBytes,
    String? attachmentMimeType,
    List<Uint8List>? attachmentImagePages,
  }) async {
    try {
      final defaultCurrency = await _resolveDefaultCurrency();

      final trimmedPrompt = prompt.trim();

      // --------------------------------------------------------
      // SHORT-CIRCUIT 1:
      // Attachment present -> extract 1 or more transactions.
      // --------------------------------------------------------

      final bool hasImagePages =
          attachmentImagePages != null && attachmentImagePages.isNotEmpty;
      final bool hasSingleAttachment =
          attachmentBytes != null &&
          attachmentMimeType != null &&
          attachmentBytes.isNotEmpty;

      if (hasImagePages || hasSingleAttachment) {
        final drafts = await _extractDraftTransactionsFromAttachment(
          trimmedPrompt,
          defaultCurrency: defaultCurrency,
          attachmentBytes: attachmentBytes,
          attachmentMimeType: attachmentMimeType,
          attachmentImagePages: attachmentImagePages,
        );

        if (drafts == null || drafts.isEmpty) {
          return GeminiChatResult(
            message: 'Sorry, I ran into an error scanning that document.',
            actionType: AiActionType.none,
          );
        }

        if (drafts.length == 1) {
          return GeminiChatResult(
            message: 'Here is the draft from your receipt:',
            actionType: AiActionType.addDraft,
            draftTransaction: drafts.first,
          );
        }

        return GeminiChatResult(
          message:
              'I found ${drafts.length} transactions in this document. Would you like to add them as a single transaction or multiple transactions?',
          actionType: AiActionType.addDraftList,
          draftTransactions: drafts,
        );
      }

      // --------------------------------------------------------
      // STAGE 1: ROUTE TEXT INTENT
      // --------------------------------------------------------

      final routeJson = await _routeIntent(trimmedPrompt, history);

      if (routeJson == null) {
        return GeminiChatResult(
          message: 'Sorry, I ran into an error processing that.',
          actionType: AiActionType.none,
        );
      }

      final rawAction = (routeJson['action_type'] as String? ?? 'NONE')
          .toUpperCase();

      final replyMessage = routeJson['message'] as String? ?? '';

      // --------------------------------------------------------
      // SHORT-CIRCUIT 2:
      // General conversation -> return immediately.
      // --------------------------------------------------------

      if (rawAction == 'NONE') {
        return GeminiChatResult(
          message: replyMessage.isNotEmpty
              ? replyMessage
              : 'How can I help with your finances?',
          actionType: AiActionType.none,
        );
      }

      // --------------------------------------------------------
      // STAGE 2: SPECIALIZED EXTRACTION
      // --------------------------------------------------------

      switch (rawAction) {
        // ------------------------------------------------------
        // ADD TRANSACTION DRAFT
        // ------------------------------------------------------

        case 'ADD_DRAFT':
          final draft = await _extractDraftTransaction(
            trimmedPrompt,
            defaultCurrency: defaultCurrency,
          );

          if (draft == null) {
            return GeminiChatResult(
              message: 'Sorry, I ran into an error creating that transaction.',
              actionType: AiActionType.none,
            );
          }

          return GeminiChatResult(
            message: replyMessage.isNotEmpty
                ? replyMessage
                : 'Opening transaction form...',
            actionType: AiActionType.addDraft,
            draftTransaction: draft,
          );

        // ------------------------------------------------------
        // CHART
        // ------------------------------------------------------

        case 'CHART':
          final chartIntent = await _extractChartIntent(trimmedPrompt);

          if (chartIntent == null) {
            return GeminiChatResult(
              message: 'Sorry, I ran into an error building that chart.',
              actionType: AiActionType.none,
            );
          }

          return GeminiChatResult(
            message: replyMessage.isNotEmpty
                ? replyMessage
                : 'Here is your breakdown:',
            actionType: AiActionType.chart,
            chartIntent: chartIntent,
          );

        // ------------------------------------------------------
        // CSV EXPORT
        // ------------------------------------------------------

        case 'EXPORT':
          final exportIntent = await _extractQueryIntent(
            trimmedPrompt,
            isExport: true,
          );

          return GeminiChatResult(
            message: replyMessage.isNotEmpty
                ? replyMessage
                : 'Preparing your CSV export...',
            actionType: AiActionType.export,
            queryIntent: exportIntent,
          );

        // ------------------------------------------------------
        // DATABASE QUERY
        // ------------------------------------------------------

        case 'QUERY':
          final queryIntent = await _extractQueryIntent(
            trimmedPrompt,
            isExport: false,
          );

          if (queryIntent == null) {
            return GeminiChatResult(
              message: 'Sorry, I ran into an error querying your records.',
              actionType: AiActionType.none,
            );
          }

          return GeminiChatResult(
            message: replyMessage,
            actionType: AiActionType.query,
            queryIntent: queryIntent,
          );

        // ------------------------------------------------------
        // UNKNOWN ACTION
        // ------------------------------------------------------

        default:
          return GeminiChatResult(
            message: replyMessage,
            actionType: AiActionType.none,
          );
      }
    } catch (e, stack) {
      debugPrint('REAL GEMINI EXCEPTION: $e');
      debugPrint('STACK: $stack');

      return GeminiChatResult(
        message: 'Sorry, I ran into an error processing that.',
        actionType: AiActionType.none,
      );
    }
  }
}
