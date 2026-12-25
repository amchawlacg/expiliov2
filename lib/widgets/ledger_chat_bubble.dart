import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';

import '../constants/app_colors.dart';
import '../models/message.dart';
import 'app_snackbar.dart';
import 'tactile_wrapper.dart';

class LedgerChatBubble extends StatefulWidget {
  final MessageModel message;
  final bool isLastMessage;
  final bool isSending;
  final String? draftStatus; // 'not_saved' | 'saved' | null
  final VoidCallback? onRetry;
  final VoidCallback? onOpenUnsavedDraft;

  const LedgerChatBubble({
    super.key,
    required this.message,
    required this.isLastMessage,
    required this.isSending,
    this.draftStatus,
    this.onRetry,
    this.onOpenUnsavedDraft,
  });

  @override
  State<LedgerChatBubble> createState() => _LedgerChatBubbleState();
}

class _LedgerChatBubbleState extends State<LedgerChatBubble> {
  bool _isExpanded = false;

  bool _isPdfAttachment(MessageModel message) {
    final type = message.attachmentType?.toLowerCase() ?? '';
    final path = message.attachmentPath?.toLowerCase() ?? '';
    return type.contains('pdf') || path.endsWith('.pdf');
  }

  Future<void> _openMessageAttachment(MessageModel message) async {
    final path = message.attachmentPath;
    if (path == null || path.isEmpty) return;

    final file = File(path);
    if (!await file.exists()) {
      if (mounted) {
        context.showSnackBar(
          'Attachment file no longer exists on this device.',
          type: SnackBarType.error,
        );
      }
      return;
    }

    if (_isPdfAttachment(message)) {
      await OpenFilex.open(path);
      return;
    }

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.75),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(20),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(dialogContext).size.width * 0.9,
              maxHeight: MediaQuery.of(dialogContext).size.height * 0.75,
            ),
            color: Colors.black,
            child: InteractiveViewer(
              minScale: 1.0,
              maxScale: 4.0,
              child: Image.file(file, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUserAttachmentPreview(MessageModel message) {
    final isPdf = _isPdfAttachment(message);
    final previewPath =
        (message.attachmentThumbnailPath != null &&
            message.attachmentThumbnailPath!.isNotEmpty)
        ? message.attachmentThumbnailPath!
        : message.attachmentPath!;
    final previewFile = File(previewPath);
    final hasPreviewImage = previewFile.existsSync() &&
        (!isPdf ||
            (message.attachmentThumbnailPath != null &&
                message.attachmentThumbnailPath!.isNotEmpty));

    return Padding(
      padding: const EdgeInsets.only(left: 64, right: 16, bottom: 14),
      child: Align(
        alignment: Alignment.centerRight,
        child: TactileWrapper(
          enableHaptics: true,
          onTap: () => _openMessageAttachment(message),
          builder: (context, isActive) => Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              color: context.colors.card,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: context.colors.cardLight,
                width: 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (hasPreviewImage)
                  Image.file(
                    previewFile,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Center(
                      child: Icon(
                        isPdf
                            ? Icons.picture_as_pdf_rounded
                            : Icons.image_not_supported_outlined,
                        size: 32,
                        color: isPdf
                            ? context.colors.red
                            : context.colors.textSecondary,
                      ),
                    ),
                  )
                else
                  Center(
                    child: Icon(
                      isPdf
                          ? Icons.picture_as_pdf_rounded
                          : Icons.insert_drive_file_outlined,
                      size: 32,
                      color: isPdf
                          ? context.colors.red
                          : context.colors.textSecondary,
                    ),
                  ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      color: Colors.black.withValues(
                        alpha: isActive ? 0.03 : 0.0,
                      ),
                    ),
                  ),
                ),
                if (isPdf)
                  Positioned(
                    bottom: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'PDF',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNotSavedBadge(VoidCallback onTap) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 2, bottom: 10),
      child: TactileWrapper(
        enableHaptics: true,
        onTap: onTap,
        builder: (context, isActive) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: isActive
                ? colors.redLight
                : colors.redLight.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 13,
                color: colors.red,
              ),
              const SizedBox(width: 4),
              Text(
                'Not saved',
                style: TextStyle(
                  color: colors.red,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final isUser = message.role == 'user';
    final isFailed = message.status == 'failed';

    return Column(
      crossAxisAlignment:
          isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Align(
          alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (!isUser) {
                final paragraphs = message.message
                    .split(RegExp(r'\n{2,}'))
                    .where((p) => p.trim().isNotEmpty)
                    .toList();

                return Container(
                  margin: const EdgeInsets.only(
                    top: 4,
                    bottom: 4,
                    left: 16,
                    right: 16,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(paragraphs.length, (pIndex) {
                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: pIndex == paragraphs.length - 1 ? 0 : 12,
                        ),
                        child: Text(
                          paragraphs[pIndex].trim(),
                          strutStyle: const StrutStyle(
                            fontSize: 16,
                            height: 1.65,
                            forceStrutHeight: true,
                          ),
                          style: TextStyle(
                            color: context.colors.chatBubbleBotText,
                            fontSize: 16,
                            height: 1.65,
                          ),
                        ),
                      );
                    }),
                  ),
                );
              }

              final double maxBubbleWidth = (constraints.maxWidth - 80).clamp(
                0.0,
                double.infinity,
              );
              final double maxTextWidth = (maxBubbleWidth - 48).clamp(
                0.0,
                double.infinity,
              );

              final textStyle = DefaultTextStyle.of(context).style.merge(
                TextStyle(
                  color: context.colors.chatBubbleUserText,
                  fontSize: 16,
                  height: 1.5,
                ),
              );

              const strutStyle = StrutStyle(
                fontSize: 16,
                height: 1.5,
                forceStrutHeight: true,
              );

              final textPainter = TextPainter(
                text: TextSpan(text: message.message, style: textStyle),
                strutStyle: strutStyle,
                textDirection: TextDirection.ltr,
                textScaler: MediaQuery.textScalerOf(context),
                locale: Localizations.maybeLocaleOf(context),
                maxLines: _isExpanded ? null : 3,
              )..layout(maxWidth: maxTextWidth);

              final bool exceedsThreeLines =
                  !_isExpanded && textPainter.didExceedMaxLines;

              double longestLineWidth = 0.0;
              for (final line in textPainter.computeLineMetrics()) {
                if (line.width > longestLineWidth) {
                  longestLineWidth = line.width;
                }
              }

              final double exactBubbleWidth = longestLineWidth > 0
                  ? (longestLineWidth.ceilToDouble() + 49.0)
                        .clamp(0.0, maxBubbleWidth)
                  : maxBubbleWidth;

              final hasAttachment =
                  message.attachmentPath != null &&
                  message.attachmentPath!.isNotEmpty;

              return Container(
                width: exactBubbleWidth,
                margin: EdgeInsets.only(
                  top: 24,
                  bottom: hasAttachment ? 6 : 20,
                  left: 64,
                  right: 16,
                ),
                decoration: BoxDecoration(
                  color: context.colors.chatBubbleUser,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(36),
                    bottomLeft: Radius.circular(36),
                    bottomRight: Radius.circular(36),
                    topRight: Radius.circular(4),
                  ),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 16,
                      ),
                      child: AnimatedSize(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeInOut,
                        alignment: Alignment.topLeft,
                        child: Text(
                          message.message,
                          strutStyle: strutStyle,
                          style: textStyle,
                          maxLines: (!exceedsThreeLines || _isExpanded)
                              ? null
                              : 3,
                          overflow: (!exceedsThreeLines || _isExpanded)
                              ? TextOverflow.visible
                              : TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (exceedsThreeLines || _isExpanded)
                      Positioned(
                        bottom: 8,
                        right: 8,
                        child: TactileWrapper(
                          onTap: () {
                            setState(() {
                              _isExpanded = !_isExpanded;
                            });
                          },
                          builder: (context, isActive) => AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.12),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                            child: Icon(
                              _isExpanded
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 14,
                              color: context.colors.chatBubbleUser,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        if (isUser &&
            message.attachmentPath != null &&
            message.attachmentPath!.isNotEmpty)
          _buildUserAttachmentPreview(message),
        if (isUser && isFailed)
          Padding(
            padding: const EdgeInsets.only(right: 14, top: 2),
            child: Align(
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 13,
                    color: Colors.redAccent.withValues(alpha: 0.85),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Not delivered',
                    style: TextStyle(
                      color: Colors.redAccent.withValues(alpha: 0.85),
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (isUser &&
            widget.isLastMessage &&
            isFailed &&
            !widget.isSending &&
            widget.onRetry != null)
          Padding(
            padding: const EdgeInsets.only(right: 12, top: 4, bottom: 6),
            child: Align(
              alignment: Alignment.centerRight,
              child: TactileWrapper(
                enableHaptics: true,
                onTap: widget.onRetry,
                builder: (context, isActive) => AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isActive
                        ? Colors.red.withValues(alpha: 0.16)
                        : Colors.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.red.withValues(alpha: 0.25),
                      width: 1,
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.refresh_rounded,
                        size: 13,
                        color: Colors.redAccent,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'Tap to retry',
                        style: TextStyle(
                          color: Colors.redAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (!isUser &&
            widget.draftStatus == 'not_saved' &&
            widget.onOpenUnsavedDraft != null)
          _buildNotSavedBadge(widget.onOpenUnsavedDraft!),
      ],
    );
  }
}
