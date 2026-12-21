import 'package:sqflite/sqflite.dart';
import '../models/transaction.dart';
import '../models/attachment.dart';
import '../models/spending_query_models.dart';

class SpendingQueryService {
  final Database db;

  SpendingQueryService(this.db);

  DateTime _normalizeEndDate(DateTime date) {
    return DateTime(
      date.year,
      date.month,
      date.day,
      23,
      59,
      59,
      999,
    );
  }

  // --- 1. GENERAL MULTI-FILTER & MULTI-KEYWORD QUERY ---

  Future<SpendingSummary> querySpending({
    List<String> keywords = const [],
    DateTime? startDate,
    DateTime? endDate,
    String? transactionType, // 👈 Change this so null means ALL types
    String? profileType,
    String? paymentMethod,
    double? minAmount,
    double? maxAmount,
    bool includeTransactions = false,
  }) async {
    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    // Transaction Type Filter (expense / income)
    if (transactionType != null && transactionType.trim().isNotEmpty) {
      whereClauses.add('LOWER(transaction_type) = ?');
      whereArgs.add(transactionType.trim().toLowerCase());
    }

    // Profile Type Filter (Personal / Business)
    if (profileType != null && profileType.trim().isNotEmpty) {
      whereClauses.add('LOWER(profile_type) = ?');
      whereArgs.add(profileType.trim().toLowerCase());
    }

    // Payment Method Filter
    if (paymentMethod != null && paymentMethod.trim().isNotEmpty) {
      whereClauses.add('LOWER(payment_method) = ?');
      whereArgs.add(paymentMethod.trim().toLowerCase());
    }

    // Date Range Filters
    if (startDate != null) {
      whereClauses.add('date >= ?');
      whereArgs.add(startDate.toIso8601String().split('T').first);
    }
    if (endDate != null) {
      whereClauses.add('date <= ?');
      whereArgs.add("${endDate.toIso8601String().split('T').first} 23:59:59");
    }

    // Base Amount Boundary Filters
    if (minAmount != null) {
      whereClauses.add('base_amount >= ?');
      whereArgs.add(minAmount);
    }
    if (maxAmount != null) {
      whereClauses.add('base_amount <= ?');
      whereArgs.add(maxAmount);
    }

    // Multi-Keyword Disjunction ('coffee' OR 'tea') across fields
    if (keywords.isNotEmpty) {
      final keywordClauses = <String>[];
      for (final rawKw in keywords) {
        final trimmed = rawKw.trim().toLowerCase();
        final kw = '%$trimmed%';
        keywordClauses.add('''
          (
            LOWER(COALESCE(CAST(id AS TEXT), '')) = ? OR
            LOWER(COALESCE(CAST(id AS TEXT), '')) LIKE ? OR
            LOWER(COALESCE(category, '')) LIKE ? OR
            LOWER(COALESCE(subcategory, '')) LIKE ? OR
            LOWER(COALESCE(merchant, '')) LIKE ? OR
            LOWER(COALESCE(note, '')) LIKE ?
          )
        ''');
        // Match exact ID first, then substring ID, then the other text fields
        whereArgs.addAll([trimmed, kw, kw, kw, kw, kw]);
      }
      whereClauses.add('(${keywordClauses.join(' OR ')})');
    }

    final whereString = whereClauses.isNotEmpty
        ? 'WHERE ${whereClauses.join(' AND ')}'
        : '';

    // Calculate aggregate totals
    final summaryResult = await db.rawQuery('''
      SELECT 
        COALESCE(SUM(base_amount), 0.0) AS total_amount,
        COUNT(id) AS transaction_count
      FROM transactions
      $whereString
    ''', whereArgs);

    List<TransactionModel> transactions = [];

    // Optionally hydrate transaction models and attachments
    if (includeTransactions) {
      final rows = await db.rawQuery('''
        SELECT * FROM transactions
        $whereString
        ORDER BY date DESC
      ''', whereArgs);

      for (var row in rows) {
        final rawId = row['id'];
        final int? transId = rawId is int
            ? rawId
            : (rawId is String ? int.tryParse(rawId) : null);

        List<AttachmentModel> attachments = [];
        if (transId != null) {
          final attachRows = await db.query(
            'attachments',
            where: 'transaction_id = ? AND is_deleted = 0',
            whereArgs: [transId],
          );
          attachments =
              attachRows.map((e) => AttachmentModel.fromMap(e)).toList();
        }
        transactions.add(
          TransactionModel.fromMap(row, attachments: attachments),
        );
      }
    }

    return SpendingSummary.fromMap(
      summaryResult.first,
      transactions: transactions,
    );
  }

  // --- 2. PERIOD OVERVIEW (INCOME VS EXPENSE) ---

  Future<CashFlowSummary> getPeriodOverview({
    required DateTime startDate,
    required DateTime endDate,
    String? profileType,
  }) async {
    final whereClauses = ['date BETWEEN ? AND ?'];
    final whereArgs = <dynamic>[
      startDate.toIso8601String(),
      _normalizeEndDate(endDate).toIso8601String(),
    ];

    if (profileType != null && profileType.trim().isNotEmpty) {
      whereClauses.add('LOWER(profile_type) = ?');
      whereArgs.add(profileType.trim().toLowerCase());
    }

    final result = await db.rawQuery('''
      SELECT 
        COALESCE(SUM(CASE WHEN LOWER(transaction_type) = 'expense' THEN base_amount ELSE 0 END), 0.0) AS total_expense,
        COALESCE(SUM(CASE WHEN LOWER(transaction_type) = 'income' THEN base_amount ELSE 0 END), 0.0) AS total_income
      FROM transactions
      WHERE ${whereClauses.join(' AND ')}
    ''', whereArgs);

    return CashFlowSummary.fromMap(result.first);
  }

  // --- 3. TOP SPENDING CATEGORIES ---

  Future<List<CategoryBreakdown>> getTopCategories({
    required DateTime startDate,
    required DateTime endDate,
    String? profileType,
    int limit = 5,
  }) async {
    final whereClauses = [
      "LOWER(transaction_type) = 'expense'",
      'date BETWEEN ? AND ?',
    ];
    final whereArgs = <dynamic>[
      startDate.toIso8601String(),
      _normalizeEndDate(endDate).toIso8601String(),
    ];

    if (profileType != null && profileType.trim().isNotEmpty) {
      whereClauses.add('LOWER(profile_type) = ?');
      whereArgs.add(profileType.trim().toLowerCase());
    }

    whereArgs.add(limit);

    final results = await db.rawQuery('''
      SELECT 
        COALESCE(category, 'Uncategorized') AS category, 
        COALESCE(SUM(base_amount), 0.0) AS total,
        COUNT(id) AS count
      FROM transactions
      WHERE ${whereClauses.join(' AND ')}
      GROUP BY category
      ORDER BY total DESC
      LIMIT ?
    ''', whereArgs);

    return results.map((e) => CategoryBreakdown.fromMap(e)).toList();
  }

  // --- 4. TOP MERCHANTS ---

  Future<List<MerchantBreakdown>> getTopMerchants({
    required DateTime startDate,
    required DateTime endDate,
    String? profileType,
    int limit = 5,
  }) async {
    final whereClauses = [
      "LOWER(transaction_type) = 'expense'",
      'date BETWEEN ? AND ?',
      'merchant IS NOT NULL',
      "TRIM(merchant) != ''"
    ];
    final whereArgs = <dynamic>[
      startDate.toIso8601String(),
      _normalizeEndDate(endDate).toIso8601String(),
    ];

    if (profileType != null && profileType.trim().isNotEmpty) {
      whereClauses.add('LOWER(profile_type) = ?');
      whereArgs.add(profileType.trim().toLowerCase());
    }

    whereArgs.add(limit);

    final results = await db.rawQuery('''
      SELECT 
        merchant, 
        COALESCE(SUM(base_amount), 0.0) AS total,
        COUNT(id) AS count
      FROM transactions
      WHERE ${whereClauses.join(' AND ')}
      GROUP BY merchant
      ORDER BY total DESC
      LIMIT ?
    ''', whereArgs);

    return results.map((e) => MerchantBreakdown.fromMap(e)).toList();
  }

  // --- 5. INTENT DISPATCHER ---

  Future<dynamic> executeIntent(
    SpendingQueryIntent intent, {
    bool includeTransactions = true,
  }) async {
    switch (intent.intent) {
      case SpendingIntentType.spendingSummary:
        return await querySpending(
          keywords: intent.keywords,
          startDate: intent.startDate,
          endDate: intent.endDate,
          transactionType: intent.transactionType ?? 'expense',
          profileType: intent.profileType,
          paymentMethod: intent.paymentMethod,
          minAmount: intent.minAmount,
          maxAmount: intent.maxAmount,
          includeTransactions: includeTransactions,
        );

      case SpendingIntentType.periodOverview:
        return await getPeriodOverview(
          startDate: intent.startDate ?? DateTime(DateTime.now().year, 1, 1),
          endDate: intent.endDate ?? DateTime.now(),
          profileType: intent.profileType,
        );

      case SpendingIntentType.topCategories:
        return await getTopCategories(
          startDate: intent.startDate ?? DateTime(DateTime.now().year, 1, 1),
          endDate: intent.endDate ?? DateTime.now(),
          profileType: intent.profileType,
          limit: intent.limit,
        );

      case SpendingIntentType.topMerchants:
        return await getTopMerchants(
          startDate: intent.startDate ?? DateTime(DateTime.now().year, 1, 1),
          endDate: intent.endDate ?? DateTime.now(),
          profileType: intent.profileType,
          limit: intent.limit,
        );

      case SpendingIntentType.listTransactions:
        return await querySpending(
          keywords: intent.keywords,
          startDate: intent.startDate,
          endDate: intent.endDate,
          transactionType: intent.transactionType,
          profileType: intent.profileType,
          paymentMethod: intent.paymentMethod,
          minAmount: intent.minAmount,
          maxAmount: intent.maxAmount,
          includeTransactions: true,
        );

      case SpendingIntentType.unknown:
        return null;
    }
  }

  /*Future<Map<String, double>> executeChartIntentold(ChartIntent intent) async {
  String whereClause = "WHERE transaction_type = 'expense'";
  final List<dynamic> whereArgsold = [];

  if (intent.startDate != null) {
    whereClause += " AND date >= ?";
    whereArgs.add(intent.startDate!.toIso8601String().split('T').first);
  }
  if (intent.endDate != null) {
    whereClause += " AND date <= ?";
    // Append end-of-day time boundary or date string
    whereArgs.add("${intent.endDate!.toIso8601String().split('T').first} 23:59:59");
  }

  String selectLabel;
  String groupByColumn;
  String orderBy = "total DESC";

  switch (intent.groupBy) {
    case 'profile_type':
      selectLabel = "COALESCE(profile_type, 'Personal') AS label";
      groupByColumn = "profile_type";
      break;

    case 'time':
      selectLabel = "strftime('%m-%d', date) AS label";
      groupByColumn = "strftime('%m-%d', date)";
      orderBy = "label ASC";
      break;

    case 'category':
    default:
      selectLabel = "COALESCE(category, 'Other') AS label";
      groupByColumn = "category";
      break;
  }

  final query = '''
    SELECT $selectLabel, SUM(base_amount) AS total
    FROM transactions
    $whereClause
    GROUP BY $groupByColumn
    ORDER BY $orderBy
  ''';

  final List<Map<String, dynamic>> rows = await db.rawQuery(query, whereArgs);

  final Map<String, double> chartData = {};
  for (final row in rows) {
    final label = row['label'] as String? ?? 'Other';
    final total = (row['total'] as num?)?.toDouble() ?? 0.0;
    if (total > 0) {
      chartData[label] = total;
    }
  }

  return chartData;
}
*/
  
  Future<Map<String, double>> executeChartIntent(ChartIntent intent) async {
    final txType = (intent.transactionType != null &&
            intent.transactionType!.trim().isNotEmpty)
        ? intent.transactionType!.trim().toLowerCase()
        : 'expense';

    String whereClause = "WHERE LOWER(transaction_type) = ?";
    final List<dynamic> whereArgs = [txType];

    if (intent.profileType != null && intent.profileType!.trim().isNotEmpty) {
      whereClause += " AND LOWER(profile_type) = ?";
      whereArgs.add(intent.profileType!.trim().toLowerCase());
    }

    if (intent.category != null && intent.category!.trim().isNotEmpty) {
      whereClause += " AND LOWER(category) = ?";
      whereArgs.add(intent.category!.trim().toLowerCase());
    }

    if (intent.paymentMethod != null &&
        intent.paymentMethod!.trim().isNotEmpty) {
      whereClause += " AND LOWER(payment_method) = ?";
      whereArgs.add(intent.paymentMethod!.trim().toLowerCase());
    }

    if (intent.keywords.isNotEmpty) {
      final keywordClauses = <String>[];
      for (final rawKw in intent.keywords) {
        final trimmed = rawKw.trim().toLowerCase();
        if (trimmed.isEmpty) continue;
        final kw = '%$trimmed%';
        keywordClauses.add('''
          (
            LOWER(COALESCE(category, '')) LIKE ? OR
            LOWER(COALESCE(subcategory, '')) LIKE ? OR
            LOWER(COALESCE(merchant, '')) LIKE ? OR
            LOWER(COALESCE(note, '')) LIKE ?
          )
        ''');
        whereArgs.addAll([kw, kw, kw, kw]);
      }
      if (keywordClauses.isNotEmpty) {
        whereClause += ' AND (${keywordClauses.join(' OR ')})';
      }
    }

    if (intent.startDate != null) {
      whereClause += " AND date >= ?";
      whereArgs.add(intent.startDate!.toIso8601String().split('T').first);
    }
    if (intent.endDate != null) {
      whereClause += " AND date <= ?";
      whereArgs.add(
          "${intent.endDate!.toIso8601String().split('T').first}T23:59:59.999");
    }

    String selectLabel;
    String groupByColumn = "label";
    String orderBy = "total DESC";

    switch (intent.groupBy) {
      case 'profile_type':
        selectLabel =
          "COALESCE(NULLIF(TRIM(profile_type), ''), 'Personal') AS label";
          break;

      case 'subcategory':
        selectLabel =
            "COALESCE(NULLIF(TRIM(subcategory), ''), COALESCE(NULLIF(TRIM(category), ''), 'Other')) AS label";
        break;

      case 'merchant':
        selectLabel =
            "COALESCE(NULLIF(TRIM(merchant), ''), 'Unknown') AS label";
        break;

      case 'payment_method':
        selectLabel =
            "COALESCE(NULLIF(TRIM(payment_method), ''), 'Cash') AS label";
        break;

      case 'time':
        selectLabel = "strftime('%Y-%m-%d', date) AS label";
        groupByColumn = "strftime('%Y-%m-%d', date)";
        orderBy = "label ASC";
        break;

      case 'category':
      default:
        selectLabel =
        "COALESCE(NULLIF(TRIM(category), ''), 'Other') AS label";

        break;
    }

    final query = '''
      SELECT $selectLabel, SUM(base_amount) AS total
      FROM transactions
      $whereClause
      GROUP BY $groupByColumn
      ORDER BY $orderBy
    ''';

    final List<Map<String, dynamic>> rows = await db.rawQuery(query, whereArgs);

    if (intent.groupBy == 'time') {
      final Map<String, double> rawByDay = {};
      for (final row in rows) {
        final label = row['label'] as String?;
        final total = (row['total'] as num?)?.toDouble() ?? 0.0;
        if (label != null && label.isNotEmpty && total > 0) {
          rawByDay[label] = total;
        }
      }

      if (rawByDay.isEmpty) return {};

      const months = [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ];

      final firstParsed = DateTime.tryParse(rawByDay.keys.first);
      final lastParsed = DateTime.tryParse(rawByDay.keys.last);
      final rawStart = intent.startDate ?? firstParsed;
      final rawEnd = intent.endDate ?? lastParsed;
      if (rawStart == null || rawEnd == null) return rawByDay;

      final start = DateTime(rawStart.year, rawStart.month, rawStart.day);
      final end = DateTime(rawEnd.year, rawEnd.month, rawEnd.day);
      if (end.isBefore(start)) return rawByDay;

      final Map<String, double> filled = {};
      final daySpan = end.difference(start).inDays;

      if (daySpan <= 62) {
        var current = start;
        while (!current.isAfter(end)) {
          final isoKey =
              '${current.year}-${current.month.toString().padLeft(2, '0')}-${current.day.toString().padLeft(2, '0')}';
          final displayKey = '${months[current.month - 1]} ${current.day}';
          filled[displayKey] = rawByDay[isoKey] ?? 0.0;
          current = DateTime(current.year, current.month, current.day + 1);
        }
      } else {
        final Map<String, double> byMonth = {};
        for (final entry in rawByDay.entries) {
          final ym = entry.key.length >= 7 ? entry.key.substring(0, 7) : entry.key;
          byMonth[ym] = (byMonth[ym] ?? 0.0) + entry.value;
        }

        final crossYear = start.year != end.year;
        var current = DateTime(start.year, start.month, 1);
        final endMonth = DateTime(end.year, end.month, 1);

        while (!current.isAfter(endMonth)) {
          final ymKey =
              '${current.year}-${current.month.toString().padLeft(2, '0')}';
          final displayKey = crossYear
              ? '${months[current.month - 1]} ${current.year % 100}'
              : months[current.month - 1];
          filled[displayKey] = byMonth[ymKey] ?? 0.0;
          current = DateTime(current.year, current.month + 1, 1);
        }
      }

      return filled;
    }

    final Map<String, double> chartData = {};
    for (final row in rows) {
      final label = row['label'] as String? ?? 'Other';
      final total = (row['total'] as num?)?.toDouble() ?? 0.0;
      if (total > 0) {
        chartData[label] = total;
      }
    }

    return chartData;
  }

   
}