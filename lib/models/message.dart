import 'dart:convert';
import 'spending_query_models.dart';

class MessageModel {
  final int? id;
  final String role;
  final String message;
  final DateTime createdAt;
  final List<dynamic> transactionIds;
  final String status; // 'sent', 'failed'
  final ChatChartData? chartData;
  final String? exportFilePath;
  final String? cardsState; // 'prompt', 'shown', 'dismissed' (null = 'shown')

  MessageModel({
    this.id,
    required this.role,
    required this.message,
    required this.createdAt,
    this.transactionIds = const [],
    this.status = 'sent',
    this.chartData,
    this.exportFilePath,
    this.cardsState,
  });

  MessageModel copyWith({
    int? id,
    String? role,
    String? message,
    DateTime? createdAt,
    List<dynamic>? transactionIds,
    String? status,
    ChatChartData? chartData,
    String? exportFilePath,
    String? cardsState,
  }) {
    return MessageModel(
      id: id ?? this.id,
      role: role ?? this.role,
      message: message ?? this.message,
      createdAt: createdAt ?? this.createdAt,
      transactionIds: transactionIds ?? this.transactionIds,
      status: status ?? this.status,
      chartData: chartData ?? this.chartData,
      exportFilePath: exportFilePath ?? this.exportFilePath,
      cardsState: cardsState ?? this.cardsState,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'role': role,
      'message': message,
      'created_at': createdAt.toIso8601String(),
      'metadata': jsonEncode({
        'transaction_ids': transactionIds,
        'status': status,
        if (chartData != null) 'chart_data': chartData!.toJson(),
        if (exportFilePath != null) 'export_file_path': exportFilePath,
        if (cardsState != null) 'cards_state': cardsState,
      }),
    };
  }

  factory MessageModel.fromMap(Map<String, dynamic> map) {
    List<dynamic> parsedTransactionIds = [];
    String parsedStatus = 'sent';
    ChatChartData? parsedChartData;
    String? parsedExportFilePath;
    String? parsedCardsState;

    final rawMetadata = map['metadata'];
    if (rawMetadata != null &&
        rawMetadata is String &&
        rawMetadata.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMetadata);
        if (decoded is Map<String, dynamic>) {
          if (decoded['transaction_ids'] is List) {
            parsedTransactionIds =
                List<dynamic>.from(decoded['transaction_ids'] as List);
          }
          if (decoded['status'] is String) {
            parsedStatus = decoded['status'] as String;
          }
          if (decoded['chart_data'] is Map<String, dynamic>) {
            parsedChartData = ChatChartData.fromJson(
              decoded['chart_data'] as Map<String, dynamic>,
            );
          }
          if (decoded['export_file_path'] is String) {
            parsedExportFilePath = decoded['export_file_path'] as String;
          }
          if (decoded['cards_state'] is String) {
            parsedCardsState = decoded['cards_state'] as String;
          }
        }
      } catch (_) {
        // Fallback gracefully if metadata isn't valid JSON
      }
    }

    // Safe id parsing (handles int or string from SQLite)
    final rawId = map['id'];
    final int? parsedId = rawId is int
        ? rawId
        : (rawId is String ? int.tryParse(rawId) : null);

    return MessageModel(
      id: parsedId,
      role: map['role'] as String,
      message: map['message'] as String,
      createdAt: DateTime.parse(map['created_at'] as String),
      transactionIds: parsedTransactionIds,
      status: parsedStatus,
      chartData: parsedChartData,
      exportFilePath: parsedExportFilePath,
      cardsState: parsedCardsState,
    );
  }
}