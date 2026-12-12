import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:file_picker/file_picker.dart';

import '../constants/app_colors.dart';
import '../models/attachment.dart';
import '../services/attachment_service.dart';
import 'attachment_thumbnail_view.dart';
import 'tactile_wrapper.dart';

class ChatInputBar extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool isSending;
  final String hintText;
  final AttachmentModel? initialAttachment;
  final Future<void> Function(String text, AttachmentModel? attachment) onSend;

  const ChatInputBar({
    super.key,
    required this.controller,
    this.focusNode,
    required this.isSending,
    this.hintText = "Ask Expilio anything...",
    this.initialAttachment,
    required this.onSend,
  });

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar> {
  final AttachmentService _attachmentService = AttachmentService();
  AttachmentModel? _pendingAttachment;

  @override
  void initState() {
    super.initState();
    _pendingAttachment = widget.initialAttachment;
  }

  Future<void> _pickAttachment() async {
    if (widget.isSending) return;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
        allowMultiple: false,
      );

      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      if (file.path == null) return;

      final String pickedPath = file.path!;
      final String fileName = file.name;
      final bool isPdf = pickedPath.split('.').last.toLowerCase() == 'pdf';

      AttachmentModel model;
      if (isPdf) {
        final String savedPdfPath = await _attachmentService.copyToAppStorage(
          pickedPath,
          fileName,
        );
        final int pdfFileSize = await File(savedPdfPath).length();
        final String? thumbPath = await _attachmentService
            .generatePdfThumbnailBestEffort(savedPdfPath, fileName);

        final now = DateTime.now();
        model = AttachmentModel(
          fileName: fileName,
          localPath: savedPdfPath,
          localThumbnailPath: thumbPath,
          fileType: 'application/pdf',
          fileSize: pdfFileSize,
          isSynced: false,
          isDeleted: false,
          createdAt: now,
          updatedAt: now,
        );
      } else {
        model = await _attachmentService.processPickedFilePath(pickedPath);
      }

      if (mounted) {
        setState(() {
          _pendingAttachment = model;
        });
      }
    } catch (e) {
      debugPrint("Error picking attachment: $e");
    }
  }

  void _handleSend() {
    final text = widget.controller.text.trim();
    final attachment = _pendingAttachment;
    if (text.isEmpty && attachment == null) return;

    final dispatchText = (text.isEmpty && attachment != null)
        ? "Scan receipt"
        : text;

    widget.controller.clear();
    setState(() => _pendingAttachment = null);
    widget.onSend(dispatchText, attachment);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF1E1F20)
                  : colors.card,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
    color: colors.cardLight.withValues(alpha: 0.8),
    width: 1.0,
  ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.08),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            padding: const EdgeInsets.all(8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textSpan = TextSpan(
                  text: widget.controller.text.isEmpty
                      ? widget.hintText
                      : widget.controller.text,
                  style: const TextStyle(fontSize: 15, height: 1.25),
                );
                final textPainter = TextPainter(
                  text: textSpan,
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                )..layout();

                final bool shouldWrap =
                    _pendingAttachment != null ||
                    (widget.controller.text.isNotEmpty &&
                        (textPainter.width > (constraints.maxWidth * 0.60) ||
                            widget.controller.text.contains('\n')));

                final bool canSend =
                    !widget.isSending &&
                    (widget.controller.text.trim().isNotEmpty ||
                        _pendingAttachment != null);

                final actionButtons = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Attachment Button
                    TactileWrapper(
                      onTap: widget.isSending ? null : _pickAttachment,
                      builder: (context, isActive) => AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: (isActive && !widget.isSending)
                              ? colors.cardLight
                              : colors.cardLight.withValues(alpha: 0),
                          shape: BoxShape.circle,
                        ),
                        child: SvgPicture.asset(
                          'assets/icons/components/add.svg',
                          width: 32,
                          height: 32,
                          colorFilter: ColorFilter.mode(
                            widget.isSending
                                ? colors.textSecondary.withValues(alpha: 0.4)
                                : colors.textPrimary,
                            BlendMode.srcIn,
                          ),
                        ),
                      ),
                    ),

                    // Send Button
                    TactileWrapper(
                      enableHaptics: canSend,
                      onTap: canSend ? _handleSend : null,
                      builder: (context, isActive) => Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        child: TweenAnimationBuilder<Color?>(
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeInOut,
                          tween: ColorTween(
                            end: !canSend
                                ? colors.textHint
                                : (isActive ? colors.heroLight : colors.hero),
                          ),
                          builder: (context, color, child) {
                            final isDark =
                                Theme.of(context).brightness == Brightness.dark;

                            return Stack(
                              alignment: Alignment.center,
                              children: [
                                // Dummy circle behind the transparent arrow cutout
                                if (isDark && canSend)
                                  Container(
                                    width: 22,
                                    height: 22,
                                    decoration: const BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                SvgPicture.asset(
                                  'assets/icons/components/send.svg',
                                  width: 34,
                                  height: 34,
                                  colorFilter: ColorFilter.mode(
                                    color ?? colors.hero,
                                    BlendMode.srcIn,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                );

                Widget? thumbnailPreview;
                if (_pendingAttachment != null) {
                  thumbnailPreview = Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: colors.textSecondary.withValues(
                                alpha: 0.25,
                              ),
                              width: 1,
                            ),
                          ),
                          child: AttachmentThumbnailView(
                            attachment: _pendingAttachment!,
                            size: 38,
                            borderRadius: 7,
                          ),
                        ),
                        Positioned(
                          top: -6,
                          right: -6,
                          child: TactileWrapper(
                            onTap: () {
                              setState(() {
                                _pendingAttachment = null;
                              });
                            },
                            builder: (context, isActive) => AnimatedScale(
                              scale: isActive ? 1.1 : 1.0,
                              duration: const Duration(milliseconds: 150),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                width: 18,
                                height: 18,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isActive
                                      ? colors.cardLight
                                      : colors.card,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colors.textSecondary.withValues(
                                      alpha: 0.25,
                                    ),
                                    width: 1,
                                  ),
                                ),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 11,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Stack(
                      alignment: Alignment.centerRight,
                      children: [
                        Padding(
                          padding: EdgeInsets.only(right: shouldWrap ? 0 : 86),
                          child: TextField(
                            controller: widget.controller,
                            focusNode: widget.focusNode,
                            onChanged: (_) => setState(() {}),
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 15,
                              height: 1.25,
                            ),
                            cursorHeight: 18,
                            minLines: 1,
                            maxLines: 5,
                            keyboardType: TextInputType.multiline,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(
                              hintText: widget.hintText,
                              hintStyle: TextStyle(
                                color: colors.textHint,
                                fontSize: 15,
                                height: 1.25,
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                        if (!shouldWrap) actionButtons,
                      ],
                    ),
                    if (shouldWrap) ...[
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          thumbnailPreview ?? const SizedBox.shrink(),
                          actionButtons,
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
