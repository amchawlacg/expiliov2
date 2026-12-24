import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:pdfx/pdfx.dart';

class PdfPrepareResult {
  /// True when the PDF is encrypted and requires a password (or wrong password).
  final bool needsPassword;

  /// True when a password was supplied but rejected by the PDF.
  final bool wrongPassword;

  /// Exact page count reported by pdfx (0 if locked/failed).
  final int pageCount;

  /// Populated ONLY when the PDF was password-protected and unlocked locally.
  /// Each entry is a rendered JPEG page ready to send to Gemini as image/jpeg.
  /// When null (and needsPassword == false), send the original PDF bytes as-is.
  final List<Uint8List>? renderedPageImages;

  /// Optional error message (e.g. corrupt file or too many pages).
  final String? errorMessage;

  const PdfPrepareResult({
    this.needsPassword = false,
    this.wrongPassword = false,
    this.pageCount = 0,
    this.renderedPageImages,
    this.errorMessage,
  });

  bool get isReady => !needsPassword && errorMessage == null && pageCount > 0;
}

class PdfUnlockService {
  static const int maxAllowedPages = 15;

  /// Inspects [filePath] with optional [password].
  /// - If unlocked without a password: returns exact [pageCount] and `renderedPageImages: null`.
  /// - If encrypted and no password was given: returns `needsPassword: true`.
  /// - If encrypted and [password] is wrong: returns `needsPassword: true, wrongPassword: true`.
  /// - If encrypted and [password] is valid: renders pages to JPEG bytes locally.
  static Future<PdfPrepareResult> preparePdf(
    String filePath, {
    String? password,
  }) async {
    PdfDocument? document;
    try {
      document = await PdfDocument.openFile(
        filePath,
        password: (password != null && password.isNotEmpty) ? password : null,
      );

      final int pageCount = document.pagesCount;
      if (pageCount <= 0) {
        return const PdfPrepareResult(
          errorMessage: 'This PDF has no readable pages.',
        );
      }

      if (pageCount > maxAllowedPages) {
        return PdfPrepareResult(
          pageCount: pageCount,
          errorMessage:
              'This PDF has $pageCount pages. Please upload a statement with $maxAllowedPages pages or fewer.',
        );
      }

      // If no password was needed, we can send the raw PDF bytes directly to Gemini.
      if (password == null || password.isEmpty) {
        return PdfPrepareResult(pageCount: pageCount);
      }

      // Password-protected PDF: render each page locally to JPEG so Gemini can read it
      // without ever sending the password off-device.
      final List<Uint8List> pageImages = [];
      for (int i = 1; i <= pageCount; i++) {
        final page = await document.getPage(i);
        try {
          // Target ~1400px width for sharp statement text without huge payloads
          final double targetWidth = page.width > 0 ? 1400.0 : 1200.0;
          final double scale = page.width > 0 ? (targetWidth / page.width) : 2.0;
          final double targetHeight =
              page.height > 0 ? (page.height * scale) : 1600.0;

          final rendered = await page.render(
            width: targetWidth,
            height: targetHeight,
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: 85,
          );

          if (rendered != null && rendered.bytes.isNotEmpty) {
            pageImages.add(rendered.bytes);
          }
        } finally {
          await page.close();
        }
      }

      if (pageImages.isEmpty) {
        return const PdfPrepareResult(
          errorMessage: 'Could not render pages from this PDF.',
        );
      }

      return PdfPrepareResult(
        pageCount: pageCount,
        renderedPageImages: pageImages,
      );
    } catch (e) {
      final msg = e.toString().toLowerCase();
      final bool isPasswordError = msg.contains('password') ||
          msg.contains('encrypted') ||
          msg.contains('security') ||
          msg.contains('locked');

      if (isPasswordError) {
        return PdfPrepareResult(
          needsPassword: true,
          wrongPassword: password != null && password.isNotEmpty,
        );
      }

      debugPrint('PdfUnlockService error: $e');
      return const PdfPrepareResult(
        errorMessage: 'Could not open this PDF file.',
      );
    } finally {
      await document?.close();
    }
  }
}
