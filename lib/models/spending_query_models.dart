import '../models/transaction.dart';

/// Action classification emitted by Gemini
enum AiActionType {
  query,
  addDraft,
  addDraftList,
  chart,
  export,
  none,
}

/// The target query intent determined by Gemini
enum SpendingIntentType {
  spendingSummary,
  periodOverview,
  topCategories,
  topMerchants,
  listTransactions,
  unknown,
}

/// The structured filter extracted from the natural language prompt
class SpendingQueryIntent {
  final SpendingIntentType intent;
  final List<String> keywords;
  final DateTime? startDate;
  final DateTime? endDate;
  final String? transactionType; // 'expense', 'income', or null
  final String? profileType;     // 'Personal', 'Business', or null
  final String? paymentMethod;
  final double? minAmount;
  final double? maxAmount;
  final int limit;

  SpendingQueryIntent({
    required this.intent,
    this.keywords = const [],
    this.startDate,
    this.endDate,
    this.transactionType,
    this.profileType,
    this.paymentMethod,
    this.minAmount,
    this.maxAmount,
    this.limit = 5,
  });

  factory SpendingQueryIntent.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic dateVal) {
      if (dateVal == null || dateVal is! String || dateVal.trim().isEmpty) {
        return null;
      }
      return DateTime.tryParse(dateVal.trim());
    }

    SpendingIntentType parseIntent(String? raw) {
      switch (raw?.toLowerCase()) {
        case 'spending_summary':
          return SpendingIntentType.spendingSummary;
        case 'period_overview':
          return SpendingIntentType.periodOverview;
        case 'top_categories':
          return SpendingIntentType.topCategories;
        case 'top_merchants':
          return SpendingIntentType.topMerchants;
        case 'list_transactions':
          return SpendingIntentType.listTransactions;
        default:
          return SpendingIntentType.unknown;
      }
    }

    return SpendingQueryIntent(
      intent: parseIntent(json['intent'] as String?),
      keywords: (json['keywords'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          [],
      startDate: parseDate(json['start_date']),
      endDate: parseDate(json['end_date']),
      transactionType: json['transaction_type'] as String?,
      profileType: json['profile_type'] as String?,
      paymentMethod: json['payment_method'] as String?,
      minAmount: (json['min_amount'] as num?)?.toDouble(),
      maxAmount: (json['max_amount'] as num?)?.toDouble(),
      limit: (json['limit'] as num?)?.toInt() ?? 5,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'intent': intent.name,
      'keywords': keywords,
      'start_date': startDate?.toIso8601String(),
      'end_date': endDate?.toIso8601String(),
      'transaction_type': transactionType,
      'profile_type': profileType,
      'payment_method': paymentMethod,
      'min_amount': minAmount,
      'max_amount': maxAmount,
      'limit': limit,
    };
  }
}


/// The structured chart instructions extracted by Gemini
class ChartIntent {
  final String chartType; // 'pie', 'bar', 'line'
  final String groupBy;   // 'profile_type', 'category', 'subcategory', 'merchant', 'payment_method', 'time'
  final DateTime? startDate;
  final DateTime? endDate;
  final String? profileType;     // 'Personal', 'Business', or null
  final String? transactionType; // 'expense', 'income', or null
  final String? category;        // Parent category filter, or null
  final String? paymentMethod;   // Payment method filter, or null
  final List<String> keywords;   // Item, subcategory, or merchant filter words

  ChartIntent({
    required this.chartType,
    required this.groupBy,
    this.startDate,
    this.endDate,
    this.profileType,
    this.transactionType,
    this.category,
    this.paymentMethod,
    this.keywords = const [],
  });

  factory ChartIntent.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic dateVal) {
      if (dateVal == null || dateVal is! String || dateVal.trim().isEmpty) {
        return null;
      }
      return DateTime.tryParse(dateVal.trim());
    }

    return ChartIntent(
      chartType: (json['chart_type'] as String?)?.toLowerCase() ?? 'pie',
      groupBy: (json['group_by'] as String?)?.toLowerCase() ?? 'category',
      startDate: parseDate(json['start_date']),
      endDate: parseDate(json['end_date']),
      profileType: json['profile_type'] as String?,
      transactionType: json['transaction_type'] as String?,
      category: json['category'] as String?,
      paymentMethod: json['payment_method'] as String?,
      keywords: (json['keywords'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'chart_type': chartType,
      'group_by': groupBy,
      'start_date': startDate?.toIso8601String(),
      'end_date': endDate?.toIso8601String(),
      'profile_type': profileType,
      'transaction_type': transactionType,
      'category': category,
      'payment_method': paymentMethod,
      'keywords': keywords,
    };
  }
}

/// Unified container returned by GeminiService
class GeminiChatResult {
  final String message;
  final AiActionType actionType;
  final SpendingQueryIntent? queryIntent;
  final TransactionModel? draftTransaction;
  final List<TransactionModel>? draftTransactions;
  final ChartIntent? chartIntent;

  GeminiChatResult({
    required this.message,
    required this.actionType,
    this.queryIntent,
    this.draftTransaction,
    this.draftTransactions,
    this.chartIntent,
  });
}

/// Result of a targeted spending query (e.g., "coffee and tea in late May")
class SpendingSummary {
  final double totalAmount;
  final int transactionCount;
  final List<TransactionModel> transactions;

  SpendingSummary({
    required this.totalAmount,
    required this.transactionCount,
    this.transactions = const [],
  });

  factory SpendingSummary.fromMap(
    Map<String, dynamic> map, {
    List<TransactionModel> transactions = const [],
  }) {
    return SpendingSummary(
      totalAmount: (map['total_amount'] as num?)?.toDouble() ?? 0.0,
      transactionCount: (map['transaction_count'] as num?)?.toInt() ?? 0,
      transactions: transactions,
    );
  }
}

/// Cash flow comparison (Income vs Expense)
class CashFlowSummary {
  final double totalExpense;
  final double totalIncome;
  final double netSavings;

  CashFlowSummary({
    required this.totalExpense,
    required this.totalIncome,
  }) : netSavings = totalIncome - totalExpense;

  factory CashFlowSummary.fromMap(Map<String, dynamic> map) {
    final expense = (map['total_expense'] as num?)?.toDouble() ?? 0.0;
    final income = (map['total_income'] as num?)?.toDouble() ?? 0.0;
    return CashFlowSummary(
      totalExpense: expense,
      totalIncome: income,
    );
  }
}

/// Grouped category aggregation
class CategoryBreakdown {
  final String category;
  final double total;
  final int count;

  CategoryBreakdown({
    required this.category,
    required this.total,
    required this.count,
  });

  factory CategoryBreakdown.fromMap(Map<String, dynamic> map) {
    return CategoryBreakdown(
      category: map['category'] as String? ?? 'Uncategorized',
      total: (map['total'] as num?)?.toDouble() ?? 0.0,
      count: (map['count'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Grouped merchant/vendor aggregation
class MerchantBreakdown {
  final String merchant;
  final double total;
  final int count;

  MerchantBreakdown({
    required this.merchant,
    required this.total,
    required this.count,
  });

  factory MerchantBreakdown.fromMap(Map<String, dynamic> map) {
    return MerchantBreakdown(
      merchant: map['merchant'] as String? ?? 'Unknown',
      total: (map['total'] as num?)?.toDouble() ?? 0.0,
      count: (map['count'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Container for serializing chart data inside message metadata
class ChatChartData {
  final String chartType; // 'pie', 'bar', 'line'
  final Map<String, double> data;
  final double totalAmount;
  final String currencySymbol;

  ChatChartData({
    required this.chartType,
    required this.data,
    required this.totalAmount,
    required this.currencySymbol,
  });

  Map<String, dynamic> toJson() => {
    'chart_type': chartType,
    'data': data,
    'total_amount': totalAmount,
    'currency_symbol': currencySymbol,
  };

  factory ChatChartData.fromJson(Map<String, dynamic> json) => ChatChartData(
    chartType: json['chart_type'] as String? ?? 'pie',
    data: (json['data'] as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, (v as num).toDouble()),
    ),
    totalAmount: (json['total_amount'] as num?)?.toDouble() ?? 0.0,
    currencySymbol: json['currency_symbol'] as String? ?? '\$',
  );
}