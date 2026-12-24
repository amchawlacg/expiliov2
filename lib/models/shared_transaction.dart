import 'dart:convert';

class SharedTransactionModel {
  final String? id; // UUID
  final String? groupId; // Nullable: set if group split
  final String? contactId; // Nullable: set if 1-to-1 split
  final String title;
  final String? note;
  final double totalAmount;
  final String currency;
  final double exchangeRate;
  final double baseAmount;
  final String paidByUserId; // Firebase UID of the payer
  final String paidByName; // Payer display name snapshot
  final String splitType; // 'EQUAL', 'EXACT', 'PERCENTAGE'
  final Map<String, double>? splitDetails; // 👈 ADDED: {userId: owedAmount}
  final List<SharedTransactionAuditEntry> updateHistory;
  final bool isSettlement; // true for repayments, false for expenses
  final DateTime date;
  final DateTime createdAt;
  final DateTime updatedAt;

  SharedTransactionModel({
    this.id,
    this.groupId,
    this.contactId,
    required this.title,
    this.note,
    required this.totalAmount,
    this.currency = 'USD',
    this.exchangeRate = 1.0,
    double? baseAmount,
    required this.paidByUserId,
    required this.paidByName,
    this.splitType = 'EQUAL',
    this.splitDetails, // 👈 ADDED
    this.updateHistory = const [],
    this.isSettlement = false,
    required this.date,
    required this.createdAt,
    required this.updatedAt,
  }) : baseAmount = baseAmount ??
            (totalAmount * (exchangeRate != 0.0 ? exchangeRate : 1.0));

  String? get lastEditedById =>
      updateHistory.isNotEmpty ? updateHistory.last.byId : null;

  String? get lastEditedByName =>
      updateHistory.isNotEmpty ? updateHistory.last.byName : null;

  SharedTransactionModel copyWith({
    String? id,
    String? groupId,
    String? contactId,
    String? title,
    String? note,
    double? totalAmount,
    String? currency,
    double? exchangeRate,
    double? baseAmount,
    String? paidByUserId,
    String? paidByName,
    String? splitType,
    Map<String, double>? splitDetails, // 👈 ADDED
    List<SharedTransactionAuditEntry>? updateHistory,
    bool? isSettlement,
    DateTime? date,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SharedTransactionModel(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      contactId: contactId ?? this.contactId,
      title: title ?? this.title,
      note: note ?? this.note,
      totalAmount: totalAmount ?? this.totalAmount,
      currency: currency ?? this.currency,
      exchangeRate: exchangeRate ?? this.exchangeRate,
      baseAmount: baseAmount ?? this.baseAmount,
      paidByUserId: paidByUserId ?? this.paidByUserId,
      paidByName: paidByName ?? this.paidByName,
      splitType: splitType ?? this.splitType,
      splitDetails: splitDetails ?? this.splitDetails, // 👈 ADDED
      updateHistory: updateHistory ?? this.updateHistory,
      isSettlement: isSettlement ?? this.isSettlement,
      date: date ?? this.date,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'group_id': groupId,
      'contact_id': contactId,
      'title': title,
      'note': note,
      'total_amount': totalAmount,
      'currency': currency,
      'exchange_rate': exchangeRate,
      'base_amount': baseAmount,
      'paid_by_user_id': paidByUserId,
      'paid_by_name': paidByName,
      'split_type': splitType,
      'split_details': splitDetails != null ? jsonEncode(splitDetails) : null, // 👈 Serialized to JSON
      'update_history': updateHistory.isNotEmpty
          ? jsonEncode(updateHistory.map((e) => e.toJson()).toList())
          : null,
      'is_settlement': isSettlement ? 1 : 0,
      'date': date.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  factory SharedTransactionModel.fromMap(Map<String, dynamic> map) {
    final double rawAmount = (map['total_amount'] as num).toDouble();
    final double rate = (map['exchange_rate'] as num?)?.toDouble() ?? 1.0;
    final double rawBase = (map['base_amount'] as num?)?.toDouble() ?? 0.0;
    final double computedBase =
        (rawBase > 0) ? rawBase : (rawAmount * (rate > 0 ? rate : 1.0));

    // Decode split_details JSON if present
    Map<String, double>? parsedSplitDetails;
    if (map['split_details'] != null) {
      if (map['split_details'] is Map) {
        parsedSplitDetails = (map['split_details'] as Map).map(
          (k, v) => MapEntry(k.toString(), (v as num).toDouble()),
        );
      } else if (map['split_details'] is String && (map['split_details'] as String).isNotEmpty) {
        try {
          final decoded = jsonDecode(map['split_details'] as String);
          if (decoded is Map) {
            parsedSplitDetails = decoded.map(
              (k, v) => MapEntry(k.toString(), (v as num).toDouble()),
            );
          }
        } catch (_) {}
      }
    }

    return SharedTransactionModel(
      id: map['id']?.toString(),
      groupId: map['group_id'] as String?,
      contactId: map['contact_id'] as String?,
      title: map['title'] as String,
      note: map['note'] as String?,
      totalAmount: rawAmount,
      currency: map['currency'] as String? ?? 'USD',
      exchangeRate: rate,
      baseAmount: computedBase,
      paidByUserId: map['paid_by_user_id'] as String,
      paidByName: map['paid_by_name'] as String,
      splitType: map['split_type'] as String? ?? 'EQUAL',
      splitDetails: parsedSplitDetails, // 👈 Parsed
      updateHistory: parseHistory(map['update_history']),
      isSettlement: (map['is_settlement'] as int? ?? 0) == 1,
      date: DateTime.parse(map['date'] as String),
      createdAt: DateTime.parse(map['created_at'] as String),
      updatedAt: DateTime.parse(map['updated_at'] as String),
    );
  }

  static List<SharedTransactionAuditEntry> parseHistory(dynamic raw) {
    if (raw == null) return <SharedTransactionAuditEntry>[];
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is List) {
        return decoded
            .whereType()
            .map(
              (item) => SharedTransactionAuditEntry.fromJson(
                Map<String, dynamic>.from(item),
              ),
            )
            .toList();
      }
    } catch (_) {}
    return <SharedTransactionAuditEntry>[];
  }
}

class SharedTransactionAuditEntry {
  final String action; // 'created' | 'edited'
  final String byId;
  final String byName;
  final DateTime at;
  final double amount;
  final Map<String, double> splits;

  const SharedTransactionAuditEntry({
    required this.action,
    required this.byId,
    required this.byName,
    required this.at,
    required this.amount,
    required this.splits,
  });

  Map<String, dynamic> toJson() {
    return {
      'action': action,
      'byId': byId,
      'byName': byName,
      'at': at.toIso8601String(),
      'amount': amount,
      'splits': splits,
    };
  }

  factory SharedTransactionAuditEntry.fromJson(Map<String, dynamic> json) {
    final rawSplits = json['splits'];
    final Map<String, double> parsedSplits = rawSplits is Map
        ? rawSplits.map(
            (k, v) => MapEntry(k.toString(), (v as num?)?.toDouble() ?? 0.0),
          )
        : <String, double>{};

    return SharedTransactionAuditEntry(
      action: json['action']?.toString() ?? 'edited',
      byId: json['byId']?.toString() ?? '',
      byName: json['byName']?.toString() ?? '',
      at: DateTime.tryParse(json['at']?.toString() ?? '') ?? DateTime.now().toUtc(),
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      splits: parsedSplits,
    );
  }
}