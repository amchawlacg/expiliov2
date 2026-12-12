import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/attachment.dart';
import '../models/transaction.dart';

class ExportService {
  /// Exports transactions as a standalone CSV or a ZIP containing the CSV + receipts.
  /// Pass [includeDocuments] = true to bundle all attachments under `receipts/`.
  static Future<bool> exportTransactionsToCsv({
    required List<TransactionModel> transactions,
    required BuildContext context,
    String? customFileNamePrefix,
    bool includeDocuments = false,
  }) async {
    if (transactions.isEmpty) return false;

    final filePath = includeDocuments
        ? await generateZipBundle(
            transactions: transactions,
            customFileNamePrefix: customFileNamePrefix,
          )
        : await generateCsvFile(
            transactions: transactions,
            customFileNamePrefix: customFileNamePrefix,
          );

    if (filePath == null) return false;

    final dateStr = DateTime.now().toIso8601String().split('T').first;
    final mimeType = includeDocuments ? 'application/zip' : 'text/csv';

    final box = context.findRenderObject() as RenderBox?;
    final result = await Share.shareXFiles(
      [XFile(filePath, mimeType: mimeType)],
      text: "Expilio Export ($dateStr)",
      subject: "Expilio Transaction Records",
      sharePositionOrigin: box != null
          ? box.localToGlobal(Offset.zero) & box.size
          : null,
    );

    return result.status == ShareResultStatus.success ||
        result.status == ShareResultStatus.dismissed;
  }

  /// Generates a ZIP file containing `<prefix>_<date>.csv` and a flat `receipts/` folder
  /// with descriptive filenames (`YYYY-MM-DD_Merchant_TxId_filename.ext`).
  static Future<String?> generateZipBundle({
    required List<TransactionModel> transactions,
    String? customFileNamePrefix,
  }) async {
    if (transactions.isEmpty) return null;

    final archive = Archive();
    final Set<String> usedNames = {};
    final Map<AttachmentModel, String> resolvedZipPaths = {};

    // 1. Resolve every active attachment's bytes and add it to `receipts/`
    for (int i = 0; i < transactions.length; i++) {
      final t = transactions[i];
      final activeAttachments =
          t.attachments.where((a) => !a.isDeleted).toList();

      for (final a in activeAttachments) {
        final bytes = await _readAttachmentBytes(a);
        if (bytes == null || bytes.isEmpty) continue;

        final uniqueFileName = _buildDescriptiveFileName(
          transaction: t,
          attachment: a,
          rowIndex: i + 1,
          usedNames: usedNames,
        );

        final zipEntryPath = 'receipts/$uniqueFileName';
        resolvedZipPaths[a] = zipEntryPath;
        archive.addFile(ArchiveFile(zipEntryPath, bytes.length, bytes));
      }
    }

    // 2. Build the CSV with the exact `receipts/...` paths matching the ZIP
    final dateStr = DateTime.now().toIso8601String().split('T').first;
    final prefix = customFileNamePrefix ?? 'expilio_export';
    final csvContent = _buildCsvContent(
      transactions: transactions,
      resolvedZipPaths: resolvedZipPaths,
    );
    final csvBytes = utf8.encode(csvContent);
    archive.addFile(
      ArchiveFile('${prefix}_$dateStr.csv', csvBytes.length, csvBytes),
    );

    // 3. Encode and write the final ZIP to the temporary directory
    final zipBytes = ZipEncoder().encode(archive);
    if (zipBytes == null) return null;

    final tempDir = await getTemporaryDirectory();
    final zipPath = '${tempDir.path}/${prefix}_$dateStr.zip';
    final zipFile = File(zipPath);
    await zipFile.writeAsBytes(zipBytes, flush: true);

    return zipPath;
  }

  /// Generates the standalone CSV file and returns the local file path.
  static Future<String?> generateCsvFile({
    required List<TransactionModel> transactions,
    String? customFileNamePrefix,
  }) async {
    if (transactions.isEmpty) return null;

    final csvContent = _buildCsvContent(transactions: transactions);
    final tempDir = await getTemporaryDirectory();
    final dateStr = DateTime.now().toIso8601String().split('T').first;
    final prefix = customFileNamePrefix ?? 'expilio_export';
    final filePath = '${tempDir.path}/${prefix}_$dateStr.csv';

    final file = File(filePath);
    await file.writeAsString(csvContent);
    return filePath;
  }

  static String _buildCsvContent({
    required List<TransactionModel> transactions,
    Map<AttachmentModel, String>? resolvedZipPaths,
  }) {
    final List<List<dynamic>> csvRows = [
      [
        "Transaction ID",
        "Date",
        "Type",
        "Profile",
        "Category",
        "Subcategory",
        "Amount",
        "Currency",
        "Exchange Rate",
        "Base Amount (USD)",
        "Merchant",
        "Payment Method",
        "Note",
        "Has Receipt",
        "Receipt File Name",
      ],
    ];

    for (final t in transactions) {
      final activeAttachments =
          t.attachments.where((a) => !a.isDeleted).toList();
      final hasReceipt = activeAttachments.isNotEmpty;

      final receiptFileName = hasReceipt
          ? activeAttachments
              .map((a) => resolvedZipPaths?[a] ?? a.fileName)
              .join('; ')
          : "None";

      csvRows.add([
        t.id ?? '',
        t.date.toIso8601String().split('T').first,
        t.transactionType,
        t.profileType,
        t.category ?? 'Uncategorized',
        t.subCategory ?? '',
        t.amount,
        t.currency,
        t.exchangeRate,
        t.baseAmount,
        t.merchant ?? '',
        t.paymentMethod ?? '',
        t.note ?? '',
        hasReceipt ? 'Yes' : 'No',
        receiptFileName,
      ]);
    }

    return const ListToCsvConverter().convert(csvRows);
  }

  /// Reads bytes from local storage first, falling back to `cloudUrl` if not cached locally.
  static Future<List<int>?> _readAttachmentBytes(
    AttachmentModel attachment,
  ) async {
    try {
      final localPath = attachment.localPath;
      if (localPath != null && localPath.isNotEmpty) {
        final localFile = File(localPath);
        if (await localFile.exists()) {
          return await localFile.readAsBytes();
        }
      }

      final remoteUrl = attachment.cloudUrl;
      if (remoteUrl != null && remoteUrl.startsWith('http')) {
        final response = await http.get(Uri.parse(remoteUrl));
        if (response.statusCode == 200) {
          return response.bodyBytes;
        }
      }
    } catch (e) {
      debugPrint('Failed to bundle attachment ${attachment.fileName}: $e');
    }
    return null;
  }

  /// Builds `YYYY-MM-DD_<MerchantOrCategory>_<TxId>_<OriginalName>` and prevents duplicates.
  static String _buildDescriptiveFileName({
    required TransactionModel transaction,
    required AttachmentModel attachment,
    required int rowIndex,
    required Set<String> usedNames,
  }) {
    final txDate = transaction.date.toIso8601String().split('T').first;

    final rawLabel = (transaction.merchant != null &&
            transaction.merchant!.trim().isNotEmpty)
        ? transaction.merchant!.trim()
        : (transaction.category ?? 'receipt');
    final cleanLabel = _sanitizeSegment(rawLabel, maxLength: 24);

    final rawId = (transaction.id != null && transaction.id!.isNotEmpty)
        ? transaction.id!
        : 'row$rowIndex';
    final shortId = rawId.length > 12 ? rawId.substring(0, 8) : rawId;
    final cleanId = _sanitizeSegment(shortId, maxLength: 12);

    final ext = p.extension(attachment.fileName);
    final rawBase = p.basenameWithoutExtension(attachment.fileName);
    final cleanBase = _sanitizeSegment(
      rawBase.isNotEmpty ? rawBase : 'file',
      maxLength: 32,
    );

    final baseCandidate = '${txDate}_${cleanLabel}_${cleanId}_$cleanBase';
    String candidate = '$baseCandidate$ext';
    int counter = 1;
    while (usedNames.contains(candidate)) {
      candidate = '${baseCandidate}_$counter$ext';
      counter++;
    }
    usedNames.add(candidate);
    return candidate;
  }

  static String _sanitizeSegment(String input, {int maxLength = 30}) {
    final cleaned = input
        .replaceAll(RegExp(r'[^\w\-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    if (cleaned.isEmpty) return 'item';
    return cleaned.length > maxLength
        ? cleaned.substring(0, maxLength)
        : cleaned;
  }
}