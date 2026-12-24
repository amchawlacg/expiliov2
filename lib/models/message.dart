import 'dart:convert';
import 'spending_query_models.dart';
import 'transaction.dart';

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
  final String? attachmentPath;
  final String? attachmentName;
  final String? attachmentType;
  final String? attachmentThumbnailPath;
  final List<TransactionModel>? draftTransactions;
  final String? draftStatus; // 'pending', 'saved', 'not_saved'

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
    this.attachmentPath,
    this.attachmentName,
    this.attachmentType,
    this.attachmentThumbnailPath,
    this.draftTransactions,
    this.draftStatus,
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
    String? attachmentPath,
    String? attachmentName,
    String? attachmentType,
    String? attachmentThumbnailPath,
    List<TransactionModel>? draftTransactions,
    String? draftStatus,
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
      attachmentPath: attachmentPath ?? this.attachmentPath,
      attachmentName: attachmentName ?? this.attachmentName,
      attachmentType: attachmentType ?? this.attachmentType,
      attachmentThumbnailPath:
          attachmentThumbnailPath ?? this.attachmentThumbnailPath,
      draftTransactions: draftTransactions ?? this.draftTransactions,
      draftStatus: draftStatus ?? this.draftStatus,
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
        if (attachmentPath != null) 'attachment_path': attachmentPath,
        if (attachmentName != null) 'attachment_name': attachmentName,
        if (attachmentType != null) 'attachment_type': attachmentType,
        if (attachmentThumbnailPath != null)
          'attachment_thumbnail_path': attachmentThumbnailPath,
        if (draftTransactions != null && draftTransactions!.isNotEmpty)
          'draft_transactions':
              draftTransactions!.map((t) => t.toMap()).toList(),
        if (draftStatus != null) 'draft_status': draftStatus,
      }),
    };
  }

  factory MessageModel.fromMap(Map<String, dynamic> map) {
    List<dynamic> parsedTransactionIds = [];
    String parsedStatus = 'sent';
    ChatChartData? parsedChartData;
    String? parsedExportFilePath;
    String? parsedCardsState;
    String? parsedAttachmentPath;
    String? parsedAttachmentName;
    String? parsedAttachmentType;
    String? parsedAttachmentThumbnailPath;
    List<TransactionModel>? parsedDraftTransactions;
    String? parsedDraftStatus;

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
          if (decoded['attachment_path'] is String) {
            parsedAttachmentPath = decoded['attachment_path'] as String;
          }
          if (decoded['attachment_name'] is String) {
            parsedAttachmentName = decoded['attachment_name'] as String;
          }
          if (decoded['attachment_type'] is String) {
            parsedAttachmentType = decoded['attachment_type'] as String;
          }
          if (decoded['attachment_thumbnail_path'] is String) {
            parsedAttachmentThumbnailPath =
                decoded['attachment_thumbnail_path'] as String;
          }
          if (decoded['draft_transactions'] is List) {
            final list = (decoded['draft_transactions'] as List)
                .whereType()
                .map((m) => TransactionModel.fromMap(Map<String, dynamic>.from(m)))
                .toList();
            if (list.isNotEmpty) {
              parsedDraftTransactions = list;
            }
          }
          if (decoded['draft_status'] is String) {
            parsedDraftStatus = decoded['draft_status'] as String;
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
      attachmentPath: parsedAttachmentPath,
      attachmentName: parsedAttachmentName,
      attachmentType: parsedAttachmentType,
      attachmentThumbnailPath: parsedAttachmentThumbnailPath,
      draftTransactions: parsedDraftTransactions,
      draftStatus: parsedDraftStatus,
    );
  }
}