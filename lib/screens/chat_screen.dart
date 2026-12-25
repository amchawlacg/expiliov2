import 'package:flutter/material.dart';

import '../models/message.dart';
import '../services/chat_service.dart';
import '../constants/app_colors.dart';
import 'add_transaction_screen.dart';
import '../models/transaction.dart';
import '../widgets/transaction_card.dart';
import '../database/database_helper.dart';

import '../widgets/typing_indicator.dart';
import '../widgets/app_alert_dialog.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/attachment.dart';

import '../widgets/charts/app_pie_chart.dart';
import '../widgets/charts/app_bar_chart.dart';
import '../widgets/charts/app_line_chart.dart';
import '../models/spending_query_models.dart';

import '../services/export_service.dart';
import 'package:share_plus/share_plus.dart';
import 'package:open_filex/open_filex.dart';

import 'package:expilio_v2/widgets/chat_input_bar.dart';

import 'profile/ProfileScreen.dart';
import 'dart:io';
import 'dart:typed_data';

import '../services/ai_credit_service.dart';
import '../services/pdf_unlock_service.dart';
import 'statement_review_screen.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/tactile_wrapper.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final ChatService chatService = ChatService();
  final TextEditingController messageController = TextEditingController();
  final ScrollController scrollController = ScrollController();
  final FocusNode _inputFocusNode = FocusNode();
  // Tracks message indices whose transaction card lists are fully expanded
  final Set<int> _expandedTransactionGroups = {};

  List<MessageModel> messages = [];
  bool isSending = false;

  // Tracks message indices that have been manually expanded
  final Set<int> _expandedIndices = {};
  bool _showStarterPrompts = false;
  bool _isDismissingPills = false;

  final List<String> _suggestedPrompts = [
    "What did I spend this month?",
    "Log 15 on lunch today",
    "Show recent transactions",
    "Compare personal vs business spending this month",
    "Export this month's transactions",
    "Clear chat",
  ];

  List<String> get _currentPrompts {
    if (messages.isEmpty) {
      return _suggestedPrompts.where((p) => p != "Clear chat").toList();
    }
    return _suggestedPrompts;
  }

  Future<void> _executeClearChat() async {
    try {
      await DatabaseHelper.instance.clearAllMessages();
      if (mounted) {
        setState(() {
          messages.clear();
          _expandedIndices.clear();
          _expandedTransactionGroups.clear();
          _showStarterPrompts = false;
          _isDismissingPills = false;
        });
      }
    } catch (e) {
      debugPrint("Error clearing messages: $e");
    }
  }

  void _onPromptTap(String prompt) async {
    if (isSending || _isDismissingPills) return;

    if (prompt == "Clear chat") {
      _confirmClearChat();
      return;
    }

    // 1. Fade out the pills
    setState(() {
      _isDismissingPills = true;
    });

    // 2. Wait for the 200ms fade animation to finish
    await Future.delayed(const Duration(milliseconds: 200));
    if (!mounted) return;

    // 3. Reset flag and dispatch the message
    setState(() {
      _isDismissingPills = false;
    });

    sendMessage(overrideText: prompt);
  }

  Widget _buildPromptPill(String prompt, {bool isInline = false}) {
    final isClear = prompt == "Clear chat";
    final borderColor = isClear
        ? context.colors.redLight
        : context.colors.cardLight;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TactileWrapper(
        enableHaptics: true,
        onTap: () => _onPromptTap(prompt),
        builder: (context, isActive) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: isActive ? borderColor : context.colors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Row(
            children: [
              SvgPicture.asset(
                isClear
                    ? 'assets/icons/components/trash.svg'
                    : 'assets/icons/components/direct-right.svg',
                width: 15,
                height: 15,
                colorFilter: ColorFilter.mode(
                  isClear ? context.colors.red : context.colors.textSecondary,
                  BlendMode.srcIn,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  prompt,
                  style: TextStyle(
                    color: isClear
                        ? context.colors.red
                        : context.colors.textPrimary,
                    fontSize: 13,
                    fontWeight: isClear ? FontWeight.w500 : FontWeight.normal,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _shouldShowPills {
    if (messages.isEmpty) return true;

    final lastMessage = messages.last;
    if (lastMessage.role != "user") {
      final text = lastMessage.message.toLowerCase();
      return text.contains("manage your finances today") ||
          text.contains("how can i help you");
    }

    return false;
  }

  @override
  void initState() {
    super.initState();
    loadMessages();

    // Scroll to bottom as soon as the keyboard opens
    _inputFocusNode.addListener(() {
      if (_inputFocusNode.hasFocus) {
        Future.delayed(const Duration(milliseconds: 300), () {
          _scrollToBottom();
        });
      }
    });
  }

  @override
  void dispose() {
    _inputFocusNode.dispose();
    messageController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  Future<void> loadMessages() async {
    final data = await chatService.getMessages();
    if (mounted) {
      setState(() {
        messages = data;
      });
      // Delay slightly so layout finishes before computing maxScrollExtent
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToBottom(animated: false);
      });
    }
  }

  Future<List<TransactionModel>> _fetchTransactionsByIds(
    List<dynamic> ids,
  ) async {
    if (ids.isEmpty) return [];
    final db = await DatabaseHelper.instance.database;
    final placeholders = List.filled(ids.length, '?').join(',');
    final stringIds = ids.map((id) => id.toString()).toList();
    final rows = await db.rawQuery(
      'SELECT * FROM transactions WHERE id IN ($placeholders) ORDER BY date DESC',
      stringIds,
    );
    return rows.map((r) => TransactionModel.fromMap(r)).toList();
  }

  Future<void> _handleCardsPromptResponse(
    int messageIndex,
    MessageModel message, {
    required bool showCards,
  }) async {
    final newState = showCards ? 'shown' : 'dismissed';
    setState(() {
      messages[messageIndex] = message.copyWith(cardsState: newState);
    });
    await chatService.updateMessageCardsState(message, newState);
    if (showCards && messageIndex == messages.length - 1) {
      _scrollToBottom();
    }
  }

  void _scrollToBottom({bool animated = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!scrollController.hasClients) return;
      if (animated) {
        scrollController.animateTo(
          scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      } else {
        scrollController.jumpTo(scrollController.position.maxScrollExtent);
      }
    });
  }

  Future<void> _confirmClearChat() async {
    final confirmed = await AppAlertDialog.show(
      context,
      title: "Clear Chat?",
      message:
          "This will permanently remove all messages from your chat history.",
      confirmText: "Clear",
      cancelText: "Cancel",
      isDestructive: true,
    );

    if (confirmed == true) {
      await _executeClearChat();
    }
  }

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

  Future<String?> _showPdfPasswordDialog() async {
    final colors = context.colors;
    final controller = TextEditingController();

    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.card,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        title: Text(
          "PDF Password Required",
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w500,
          ),
        ),
        contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: controller,
            obscureText: true,
            autofocus: true,
            onSubmitted: (val) {
              final pwd = val.trim();
              if (pwd.isNotEmpty) {
                Navigator.pop(ctx, pwd);
              }
            },
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w400,
            ),
            decoration: InputDecoration(
              isDense: true,
              hintText: "Enter PDF password",
              hintStyle: TextStyle(
                color: colors.textSecondary.withValues(alpha: 0.5),
                fontSize: 14,
              ),
              filled: true,
              fillColor: colors.cardLight,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: colors.hero, width: 1.5),
              ),
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 16, 16),
        actions: [
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TactileWrapper(
                onTap: () => Navigator.pop(ctx, null),
                builder: (context, isActive) => AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isActive
                        ? colors.cardLight
                        : colors.cardLight.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    "Cancel",
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TactileWrapper(
                enableHaptics: true,
                onTap: () {
                  final pwd = controller.text.trim();
                  if (pwd.isNotEmpty) {
                    Navigator.pop(ctx, pwd);
                  }
                },
                builder: (context, isActive) => AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isActive
                        ? colors.heroBackground
                        : colors.heroBackground.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    "Unlock",
                    style: TextStyle(
                      color: colors.hero,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    controller.dispose();
    return result;
  }

  /// Prepares a PDF attachment locally (gets exact page count and prompts for password if locked).
  /// Returns null if the user cancelled or the PDF could not be opened.
  Future<PdfPrepareResult?> _preparePdfAttachment(String filePath) async {
    PdfPrepareResult result = await PdfUnlockService.preparePdf(filePath);

    while (result.needsPassword) {
      if (!mounted) return null;

      if (result.wrongPassword) {
        context.showSnackBar(
          'Incorrect password. Please try again.',
          type: SnackBarType.error,
        );
      }

      final password = await _showPdfPasswordDialog();
      if (password == null || password.isEmpty) {
        return null;
      }

      result = await PdfUnlockService.preparePdf(filePath, password: password);
    }

    if (result.errorMessage != null) {
      if (mounted) {
        context.showSnackBar(result.errorMessage!, type: SnackBarType.error);
      }
      return null;
    }

    return result;
  }

  TransactionModel _buildCombinedSingleDraft(List<TransactionModel> drafts) {
    final first = drafts.first;
    final double totalAmount = drafts.fold(0.0, (sum, t) => sum + t.amount);
    final double totalBase = drafts.fold(0.0, (sum, t) => sum + t.baseAmount);

    final lines = drafts.map((t) {
      final label = (t.merchant?.trim().isNotEmpty == true)
          ? t.merchant!.trim()
          : (t.subCategory?.trim().isNotEmpty == true
              ? t.subCategory!.trim()
              : (t.category ?? 'Item'));
      final amt = t.amount.toStringAsFixed(
        t.amount.truncateToDouble() == t.amount ? 0 : 2,
      );
      return '• $label (${t.currency} $amt)';
    }).join('\n');

    final now = DateTime.now();
    return TransactionModel(
      userId: first.userId,
      amount: totalAmount,
      currency: first.currency,
      exchangeRate: first.exchangeRate,
      baseAmount: totalBase > 0 ? totalBase : totalAmount,
      transactionType: first.transactionType,
      profileType: first.profileType,
      category: first.category,
      subCategory: first.subCategory,
      merchant: first.paymentName ?? first.merchant,
      paymentMethod: first.paymentMethod,
      paymentName: first.paymentName,
      note: lines,
      date: first.date,
      source: 'chat',
      createdAt: now,
      updatedAt: now,
    );
  }

  AttachmentModel? _attachmentFromMessage(MessageModel msg) {
    final path = msg.attachmentPath;
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    if (!file.existsSync()) return null;

    final now = DateTime.now();
    return AttachmentModel(
      fileName: msg.attachmentName ?? path.split(Platform.pathSeparator).last,
      localPath: path,
      localThumbnailPath: msg.attachmentThumbnailPath,
      fileType: msg.attachmentType ?? 'application/octet-stream',
      fileSize: file.lengthSync(),
      isSynced: false,
      isDeleted: false,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> _openStatementReview(MessageModel message) async {
    final drafts = message.draftTransactions;
    if (drafts == null || drafts.isEmpty || !mounted) return;

    final bool wasLast = messages.isNotEmpty && messages.last.id == message.id;

    final List<TransactionModel>? savedTransactions =
        await Navigator.push<List<TransactionModel>>(
          context,
          MaterialPageRoute(
            builder: (_) => StatementReviewScreen(draftTransactions: drafts),
          ),
        );

    if (!mounted || savedTransactions == null || savedTransactions.isEmpty) {
      return;
    }

    await chatService.markDraftMessageSaved(message, savedTransactions);

    if (mounted) {
      await loadMessages();
      if (wasLast) _scrollToBottom();
    }
  }

  Future<void> _openSingleCombinedDraft(MessageModel message) async {
    final drafts = message.draftTransactions;
    if (drafts == null || drafts.isEmpty || !mounted) return;

    final bool wasLast = messages.isNotEmpty && messages.last.id == message.id;
    final combined = _buildCombinedSingleDraft(drafts);
    final attachment = _attachmentFromMessage(message);

    final TransactionModel? savedTransaction =
        await Navigator.push<TransactionModel>(
          context,
          MaterialPageRoute(
            builder: (_) => AddTransactionScreen(
              draftTransaction: combined,
              initialAttachments: attachment != null ? [attachment] : null,
              returnTransaction: true,
            ),
          ),
        );

    if (!mounted || savedTransaction == null || savedTransaction.id == null) {
      return;
    }

    await chatService.markDraftMessageSaved(message, [savedTransaction]);

    if (mounted) {
      await loadMessages();
      if (wasLast) _scrollToBottom();
    }
  }

  Future<void> _openSingleDraft(MessageModel message) async {
    final drafts = message.draftTransactions;
    if (drafts == null || drafts.isEmpty || !mounted) return;

    final bool wasLast = messages.isNotEmpty && messages.last.id == message.id;
    final attachment = _attachmentFromMessage(message);

    final TransactionModel? savedTransaction =
        await Navigator.push<TransactionModel>(
          context,
          MaterialPageRoute(
            builder: (_) => AddTransactionScreen(
              draftTransaction: drafts.first,
              initialAttachments: attachment != null ? [attachment] : null,
              returnTransaction: true,
            ),
          ),
        );

    if (!mounted || savedTransaction == null || savedTransaction.id == null) {
      return;
    }

    await chatService.markDraftMessageSaved(message, [savedTransaction]);

    if (mounted) {
      await loadMessages();
      if (wasLast) _scrollToBottom();
    }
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
                "Not saved",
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

  Widget _buildDraftPreview(MessageModel message) {
    final colors = context.colors;
    final drafts = message.draftTransactions!;
    final bool isMultiple = drafts.length > 1;
    final bool isPending = message.draftStatus == 'pending';
    final bool showChoicePills = isMultiple && isPending && !isSending;

    final VoidCallback onTapDraft = isMultiple
        ? () => _openStatementReview(message)
        : () => _openSingleDraft(message);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: isMultiple
              ? Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Back rotated card 2
                    Positioned.fill(
                      child: Transform.translate(
                        offset: const Offset(0, 6),
                        child: Transform.rotate(
                          angle: 0.032,
                          child: Container(
                            decoration: BoxDecoration(
                              color: colors.cardLight.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: colors.cardLight,
                                width: 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Back rotated card 1
                    Positioned.fill(
                      child: Transform.translate(
                        offset: const Offset(0, 3),
                        child: Transform.rotate(
                          angle: -0.028,
                          child: Container(
                            decoration: BoxDecoration(
                              color: colors.card.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: colors.cardLight,
                                width: 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Front top card
                    Container(
                      decoration: BoxDecoration(
                        color: colors.card,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: colors.cardLight,
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: TransactionCard(
                        transaction: drafts.first,
                        onTap: onTapDraft,
                        onDelete: () {},
                      ),
                    ),
                  ],
                )
              : Container(
                  decoration: BoxDecoration(
                    color: colors.card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: colors.cardLight,
                      width: 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: TransactionCard(
                    transaction: drafts.first,
                    onTap: onTapDraft,
                    onDelete: () {},
                  ),
                ),
        ),
        if (showChoicePills)
          Padding(
            padding: const EdgeInsets.only(
              left: 16,
              right: 16,
              top: 2,
              bottom: 10,
            ),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text(
                    "Store as multiple transactions?",
                    style: TextStyle(
                      color: colors.chatBubbleBotText,
                      fontSize: 13,
                    ),
                  ),
                ),
                TactileWrapper(
                  enableHaptics: true,
                  onTap: () => _openStatementReview(message),
                  builder: (context, isActive) => AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: isActive ? colors.heroLight : colors.hero,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      "Yes",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                TactileWrapper(
                  enableHaptics: true,
                  onTap: () => _openSingleCombinedDraft(message),
                  builder: (context, isActive) => AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: isActive ? colors.cardLight : colors.card,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: colors.cardLight,
                        width: 1,
                      ),
                    ),
                    child: Text(
                      "No",
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          _buildNotSavedBadge(onTapDraft),
      ],
    );
  }

  Future<void> sendMessage({
    MessageModel? retryMessage,
    String? overrideText,
    AttachmentModel? attachment,
  }) async {
    if (isSending) return;

    String text = retryMessage != null
        ? retryMessage.message
        : (overrideText ?? messageController.text).trim();

    // Allow dispatch if there is text OR an attachment
    if (text.isEmpty && attachment == null) return;
    if (text.isEmpty && attachment != null) {
      text = "Scan receipt";
    }

    final effectiveAttachment =
        attachment ??
        (retryMessage?.attachmentPath != null &&
                retryMessage!.attachmentPath!.isNotEmpty
            ? AttachmentModel(
                fileName:
                    retryMessage.attachmentName ??
                    retryMessage.attachmentPath!.split('/').last,
                localPath: retryMessage.attachmentPath,
                localThumbnailPath: retryMessage.attachmentThumbnailPath,
                fileType: retryMessage.attachmentType ?? 'image/jpeg',
                createdAt: retryMessage.createdAt,
                updatedAt: retryMessage.createdAt,
              )
            : null);

    final cleanCommand = text.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (effectiveAttachment == null &&
        retryMessage == null &&
        cleanCommand == 'clearchat') {
      messageController.clear();
      if (messages.isNotEmpty) {
        await _confirmClearChat();
      }
      return;
    }

    // Prepare PDF locally (exact page count + password unlock if encrypted)
    List<Uint8List>? preparedPdfPages;
    int? preparedPdfPageCount;
    final attachPath = effectiveAttachment?.localPath;
    final isPdfAttach =
        attachPath != null &&
        attachPath.isNotEmpty &&
        (attachPath.toLowerCase().endsWith('.pdf') ||
            (effectiveAttachment?.fileType?.toLowerCase().contains('pdf') ??
                false));

    if (isPdfAttach) {
      final prep = await _preparePdfAttachment(attachPath);
      if (prep == null) {
        return;
      }
      preparedPdfPages = prep.renderedPageImages;
      preparedPdfPageCount = prep.pageCount;
    }

    // Convert any ignored pending draft prompt to "not_saved" before sending
    if (messages.any((m) => m.draftStatus == 'pending')) {
      await chatService.markPendingDraftsNotSaved();
      if (mounted) {
        setState(() {
          messages = messages
              .map(
                (m) => m.draftStatus == 'pending'
                    ? m.copyWith(draftStatus: 'not_saved')
                    : m,
              )
              .toList();
        });
      }
    }

    // 1. Instantiate the user message so it is in scope
    final userMessage =
        retryMessage ??
        MessageModel(
          role: "user",
          message: text,
          createdAt: DateTime.now(),
          status: 'sent',
          attachmentPath: effectiveAttachment?.localPath,
          attachmentName: effectiveAttachment?.fileName,
          attachmentType: effectiveAttachment?.fileType,
          attachmentThumbnailPath: effectiveAttachment?.localThumbnailPath,
        );

    if (retryMessage == null) {
      messageController.clear();
      setState(() {
        messages.add(userMessage);
      });
      _scrollToBottom();
    } else {
      // If retrying, optimistically reset status in the UI
      setState(() {
        final idx = messages.indexOf(retryMessage);
        if (idx != -1) {
          messages[idx] = retryMessage.copyWith(status: 'sent');
        }
      });
    }

    setState(() {
      isSending = true;
    });

    final clean = text.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    final isGreeting = clean == "hi" || clean == "hello" || clean == "hey";

    if (isGreeting) {
      if (retryMessage == null) {
        final insertedUserId = await DatabaseHelper.instance.insertMessage(
          userMessage,
        );
        final idx = messages.indexOf(userMessage);
        if (idx != -1) {
          messages[idx] = userMessage.copyWith(id: insertedUserId);
        }
      }

      await Future.delayed(const Duration(milliseconds: 250));
      if (mounted) {
        final botGreeting = MessageModel(
          role: "assistant",
          message: "Hi! How can I help you manage your finances today?",
          createdAt: DateTime.now(),
          status: 'sent',
        );

        final insertedBotId = await DatabaseHelper.instance.insertMessage(
          botGreeting,
        );

        setState(() {
          messages.add(botGreeting.copyWith(id: insertedBotId));
          isSending = false;
        });
        _scrollToBottom();
      }
      return;
    }

    try {
      final result = await chatService.sendMessage(
        text,
        existingFailedMessageId: retryMessage?.id,
        attachment: effectiveAttachment,
        attachmentImagePages: preparedPdfPages,
        attachmentPageCount: preparedPdfPageCount,
      );

      final freshMessages = await chatService.getMessages();
      if (freshMessages.isNotEmpty && mounted) {
        setState(() {
          messages = freshMessages;
        });
      }
      _scrollToBottom();

      if (result?.draftTransactions != null &&
          result!.draftTransactions!.isNotEmpty &&
          mounted) {
        _scrollToBottom();
      } else if (result?.draftTransaction != null && mounted) {
        await Future.delayed(const Duration(milliseconds: 200));
        if (!mounted) return;

        final TransactionModel? savedTransaction =
            await Navigator.push<TransactionModel>(
              context,
              MaterialPageRoute(
                builder: (_) => AddTransactionScreen(
                  draftTransaction: result!.draftTransaction,
                  initialAttachments: effectiveAttachment != null
                      ? [effectiveAttachment]
                      : null,
                  returnTransaction: true,
                ),
              ),
            );

        await chatService.recordDraftOutcome(
  savedTransaction: savedTransaction,
  originalDraft: result!.draftTransaction,
  attachment: effectiveAttachment,
);


        if (mounted) {
          await loadMessages();
          _scrollToBottom();
        }
      }
    } on InsufficientAiCreditsException catch (e) {
      await loadMessages();
      if (mounted) {
        if (retryMessage == null) {
          messageController.text = text;
        }
        context.showSnackBar(e.message, type: SnackBarType.error);
      }
    } catch (e) {
      debugPrint("Error sending message: $e");
      await loadMessages();
    } finally {
      if (mounted) {
        setState(() {
          isSending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Message List / Starter Prompts
            Expanded(
              child: Stack(
                children: [
                  messages.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                            physics: const ClampingScrollPhysics(),
                            padding: const EdgeInsets.only(
                              left: 12,
                              right: 12,
                              top: 60,
                              bottom: 16,
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 720),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Center(
                                    child: Column(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(12),
                                          decoration: BoxDecoration(
                                            color: context.colors.card,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.black.withOpacity(
                                                0.08,
                                              ),
                                              width: 1,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.auto_awesome_rounded,
                                            color: context.colors.primary,
                                            size: 28,
                                          ),
                                        ),
                                        const SizedBox(height: 14),
                                        Text(
                                          "How can I help you today?",
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: context.colors.textPrimary,
                                            fontSize: 17,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          "Choose a prompt below or type your question",
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: context.colors.textSecondary,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 420,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        AnimatedCrossFade(
                                          duration: const Duration(
                                            milliseconds: 320,
                                          ),
                                          firstCurve: Curves.easeOutCubic,
                                          secondCurve: Curves.easeInCubic,
                                          sizeCurve: Curves.easeInOutCubic,
                                          crossFadeState: _showStarterPrompts
                                              ? CrossFadeState.showSecond
                                              : CrossFadeState.showFirst,
                                          // 1. FIRST CHILD: Trigger pill matching prompt pills
                                          firstChild: Align(
                                            alignment: Alignment.centerLeft,
                                            child: TactileWrapper(
                                              enableHaptics: true,
                                              onTap: () {
                                                setState(() {
                                                  _showStarterPrompts = true;
                                                });
                                              },
                                              builder: (context, isActive) =>
                                                  AnimatedContainer(
                                                    duration: const Duration(
                                                      milliseconds: 150,
                                                    ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 14,
                                                          vertical: 10,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: isActive
                                                          ? context
                                                                .colors
                                                                .cardLight
                                                          : context.colors.card,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            16,
                                                          ),
                                                      border: Border.all(
                                                        color: context
                                                            .colors
                                                            .cardLight,
                                                        width: 1,
                                                      ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          Icons
                                                              .tips_and_updates_outlined,
                                                          size: 15,
                                                          color: context
                                                              .colors
                                                              .textSecondary,
                                                        ),
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                        Text(
                                                          "See what I can do",
                                                          style: TextStyle(
                                                            color: context
                                                                .colors
                                                                .textPrimary,
                                                            fontSize: 13,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          width: 4,
                                                        ),
                                                        Icon(
                                                          Icons
                                                              .keyboard_arrow_down_rounded,
                                                          size: 16,
                                                          color: context
                                                              .colors
                                                              .textSecondary,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                            ),
                                          ),
                                          // 2. SECOND CHILD: Expanded pills with dismissal fade-out
                                          secondChild: IgnorePointer(
                                            ignoring: _isDismissingPills,
                                            child: AnimatedOpacity(
                                              duration: const Duration(
                                                milliseconds: 200,
                                              ),
                                              curve: Curves.easeOut,
                                              opacity: _isDismissingPills
                                                  ? 0.0
                                                  : 1.0,
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.stretch,
                                                children: _currentPrompts
                                                    .map(
                                                      (prompt) =>
                                                          _buildPromptPill(
                                                            prompt,
                                                          ),
                                                    )
                                                    .toList(),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      : ShaderMask(
                          shaderCallback: (Rect bounds) {
                            return const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white,
                                Colors.white,
                                Colors.transparent,
                              ],
                              stops: [0.0, 0.92, 1.0],
                            ).createShader(bounds);
                          },
                          blendMode: BlendMode.dstIn,
                          child: ListView.builder(
                            controller: scrollController,
                            physics: const ClampingScrollPhysics(),
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.only(top: 60, bottom: 32),
                            itemCount:
                                messages.length +
                                (_shouldShowPills ? 1 : 0) +
                                (isSending ? 1 : 0),
                            itemBuilder: (context, index) {
                              // 1. Inline typing indicator directly below the user bubble
                              if (isSending && index == messages.length) {
                                return Padding(
                                  padding: const EdgeInsets.only(
                                    left: 16,
                                    top: 8,
                                    bottom: 8,
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: TypingIndicator(
                                      color: context.colors.textSecondary,
                                      dotSize: 8.0,
                                    ),
                                  ),
                                );
                              }

                              // 2. Render inline vertical pills below the local "hi" greeting
                              final pillsIndex =
                                  messages.length + (isSending ? 1 : 0);
                              if (_shouldShowPills && index == pillsIndex) {
                                return IgnorePointer(
                                  ignoring: _isDismissingPills,
                                  child: AnimatedOpacity(
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOut,
                                    opacity: _isDismissingPills ? 0.0 : 1.0,
                                    child: AnimatedSize(
                                      duration: const Duration(
                                        milliseconds: 200,
                                      ),
                                      curve: Curves.easeInOut,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          left: 12,
                                          top: 8,
                                          bottom: 12,
                                          right: 64,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: _currentPrompts
                                              .map(
                                                (prompt) => _buildPromptPill(
                                                  prompt,
                                                  isInline: true,
                                                ),
                                              )
                                              .toList(),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }

                              // 🛡️ Safe guard against index out of range
                              if (index >= messages.length) {
                                return const SizedBox.shrink();
                              }

                              final message = messages[index];
                              final isUser = message.role == "user";
                              final isFailed = message.status == 'failed';
                              final isLastMessage =
                                  index == messages.length - 1;
                              final isExpanded = _expandedIndices.contains(
                                index,
                              );
                              final showCardsPrompt =
                                  !isUser &&
                                  isLastMessage &&
                                  !isSending &&
                                  message.transactionIds.isNotEmpty &&
                                  message.cardsState == 'prompt';

                              return Column(
                                crossAxisAlignment: isUser
                                    ? CrossAxisAlignment.end
                                    : CrossAxisAlignment.start,
                                children: [
                                  Align(
                                    alignment: isUser
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    child: LayoutBuilder(
                                      builder: (context, constraints) {
                                        if (!isUser) {
                                          final paragraphs = message.message
                                              .split(RegExp(r'\n{2,}'))
                                              .where((p) => p.trim().isNotEmpty)
                                              .toList();

                                          return Container(
                                            margin: EdgeInsets.only(
                                              top: 4,
                                              bottom: showCardsPrompt ? 0 : 4,
                                              left: 16,
                                              right: 16,
                                            ),
                                            padding: EdgeInsets.only(
                                              top: 8,
                                              bottom: showCardsPrompt ? 4 : 8,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: List.generate(
                                                paragraphs.length,
                                                (pIndex) {
                                                  return Padding(
                                                    padding: EdgeInsets.only(
                                                      bottom:
                                                          pIndex ==
                                                              paragraphs
                                                                      .length -
                                                                  1
                                                          ? 0
                                                          : 12, // 👈 THIS EXACT NUMBER CONTROLS THE GAP BETWEEN THE TWO LINES
                                                    ),
                                                    child: Text(
                                                      paragraphs[pIndex].trim(),
                                                      strutStyle:
                                                          const StrutStyle(
                                                            fontSize: 16,
                                                            height: 1.65,
                                                            forceStrutHeight:
                                                                true,
                                                          ),
                                                      style: TextStyle(
                                                        color: context
                                                            .colors
                                                            .chatBubbleBotText,
                                                        fontSize: 16,
                                                        height: 1.65,
                                                      ),
                                                    ),
                                                  );
                                                },
                                              ),
                                            ),
                                          );
                                        }

                                        final double maxBubbleWidth =
                                            (constraints.maxWidth - 80).clamp(
                                              0.0,
                                              double.infinity,
                                            );
                                        final double maxTextWidth =
                                            (maxBubbleWidth - 48).clamp(
                                              0.0,
                                              double.infinity,
                                            );

                                        final textStyle =
                                            DefaultTextStyle.of(
                                              context,
                                            ).style.merge(
                                              TextStyle(
                                                color: context
                                                    .colors
                                                    .chatBubbleUserText,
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
                                          text: TextSpan(
                                            text: message.message,
                                            style: textStyle,
                                          ),
                                          strutStyle: strutStyle,
                                          textDirection: TextDirection.ltr,
                                          textScaler: MediaQuery.textScalerOf(
                                            context,
                                          ),
                                          locale: Localizations.maybeLocaleOf(
                                            context,
                                          ),
                                          maxLines: isExpanded ? null : 3,
                                        )..layout(maxWidth: maxTextWidth);

                                        final bool exceedsThreeLines =
                                            !isExpanded &&
                                            textPainter.didExceedMaxLines;

                                        double longestLineWidth = 0.0;
                                        for (final line
                                            in textPainter
                                                .computeLineMetrics()) {
                                          if (line.width > longestLineWidth) {
                                            longestLineWidth = line.width;
                                          }
                                        }

                                        final double exactBubbleWidth =
                                            longestLineWidth > 0
                                            ? (longestLineWidth.ceilToDouble() +
                                                      49.0)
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
                                            color:
                                                context.colors.chatBubbleUser,
                                            borderRadius:
                                                const BorderRadius.only(
                                                  topLeft: Radius.circular(36),
                                                  bottomLeft: Radius.circular(
                                                    36,
                                                  ),
                                                  bottomRight: Radius.circular(
                                                    36,
                                                  ),
                                                  topRight: Radius.circular(4),
                                                ),
                                          ),
                                          child: Stack(
                                            clipBehavior: Clip.none,
                                            children: [
                                              Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 24,
                                                      vertical: 16,
                                                    ),
                                                child: AnimatedSize(
                                                  duration: const Duration(
                                                    milliseconds: 200,
                                                  ),
                                                  curve: Curves.easeInOut,
                                                  alignment: Alignment.topLeft,
                                                  child: Text(
                                                    message.message,
                                                    strutStyle: strutStyle,
                                                    style: textStyle,
                                                    maxLines:
                                                        (!exceedsThreeLines ||
                                                            isExpanded)
                                                        ? null
                                                        : 3,
                                                    overflow:
                                                        (!exceedsThreeLines ||
                                                            isExpanded)
                                                        ? TextOverflow.visible
                                                        : TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ),
                                              if (exceedsThreeLines ||
                                                  isExpanded)
                                                Positioned(
                                                  bottom: 8,
                                                  right: 8,
                                                  child: TactileWrapper(
                                                    onTap: () {
                                                      setState(() {
                                                        if (isExpanded) {
                                                          _expandedIndices
                                                              .remove(index);
                                                        } else {
                                                          _expandedIndices.add(
                                                            index,
                                                          );
                                                        }
                                                      });
                                                    },
                                                    builder: (context, isActive) => AnimatedContainer(
                                                      duration: const Duration(
                                                        milliseconds: 150,
                                                      ),
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                            vertical: 2,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: isActive
                                                            ? Colors.white
                                                                  .withValues(
                                                                    alpha: 0.85,
                                                                  )
                                                            : Colors.white,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              12,
                                                            ),
                                                        boxShadow: [
                                                          BoxShadow(
                                                            color: Colors.black
                                                                .withValues(
                                                                  alpha: 0.12,
                                                                ),
                                                            blurRadius: 4,
                                                            offset:
                                                                const Offset(
                                                                  0,
                                                                  1,
                                                                ),
                                                          ),
                                                        ],
                                                      ),
                                                      child: Icon(
                                                        isExpanded
                                                            ? Icons
                                                                  .keyboard_arrow_up_rounded
                                                            : Icons
                                                                  .keyboard_arrow_down_rounded,
                                                        size: 14,
                                                        color: context
                                                            .colors
                                                            .chatBubbleUser,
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

                                  // User attachment thumbnail just below the message bubble
                                  if (isUser &&
                                      message.attachmentPath != null &&
                                      message.attachmentPath!.isNotEmpty)
                                    _buildUserAttachmentPreview(message),

                                  // Permanent "Not delivered" badge on any failed user message
                                  if (isUser && isFailed)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        right: 14,
                                        top: 2,
                                      ),
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.error_outline_rounded,
                                              size: 13,
                                              color: Colors.redAccent
                                                  .withOpacity(0.85),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              "Not delivered",
                                              style: TextStyle(
                                                color: Colors.redAccent
                                                    .withOpacity(0.85),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),

                                  // Retry pill: ONLY rendered if the failed message is still the last message
                                  if (isUser &&
                                      isLastMessage &&
                                      isFailed &&
                                      !isSending)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        right: 12,
                                        top: 4,
                                        bottom: 6,
                                      ),
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: TactileWrapper(
                                          enableHaptics: true,
                                          onTap: () => sendMessage(
                                            retryMessage: message,
                                          ),
                                          builder: (context, isActive) =>
                                              AnimatedContainer(
                                                duration: const Duration(
                                                  milliseconds: 150,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 4,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: isActive
                                                      ? Colors.red.withValues(
                                                          alpha: 0.16,
                                                        )
                                                      : Colors.red.withValues(
                                                          alpha: 0.08,
                                                        ),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  border: Border.all(
                                                    color: Colors.red
                                                        .withValues(
                                                          alpha: 0.25,
                                                        ),
                                                    width: 1,
                                                  ),
                                                ),
                                                child: const Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      Icons.refresh_rounded,
                                                      size: 13,
                                                      color: Colors.redAccent,
                                                    ),
                                                    SizedBox(width: 4),
                                                    Text(
                                                      "Tap to retry",
                                                      style: TextStyle(
                                                        color: Colors.redAccent,
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                        ),
                                      ),
                                    ),

                                  // Render interactive chart if the assistant returned chart data
                                  if (!isUser && message.chartData != null)
                                    Container(
                                      margin: const EdgeInsets.only(
                                        left: 12,
                                        right: 12,
                                        top: 6,
                                        bottom: 8,
                                      ),
                                      padding: const EdgeInsets.only(
                                        left: 10,
                                        top: 30,
                                        right: 14,
                                        bottom: 14,
                                      ),
                                      decoration: BoxDecoration(
                                        color: context.colors.card,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: Colors.black.withOpacity(0.08),
                                          width: 1,
                                        ),
                                      ),
                                      child: Builder(
                                        builder: (context) {
                                          final chart = message.chartData!;
                                          switch (chart.chartType) {
                                            case 'bar':
                                              return AppBarChart(
                                                data: chart.data,
                                                currencySymbol:
                                                    chart.currencySymbol,
                                              );
                                            case 'line':
                                              return AppLineChart(
                                                data: chart.data,
                                                currencySymbol:
                                                    chart.currencySymbol,
                                                showBottomTitles: true,
                                                showLeftTitles: true,
                                              );
                                            case 'pie':
                                            default:
                                              return AppPieChart(
                                                data: chart.data,
                                                totalAmount: chart.totalAmount,
                                                currencySymbol:
                                                    chart.currencySymbol,
                                                centerLabel: "Expenses",
                                              );
                                          }
                                        },
                                      ),
                                    ),

                                  // Render downloadable CSV file tile if this message generated an export
                                  if (!isUser && message.exportFilePath != null)
                                    Builder(
                                      builder: (tileContext) => Padding(
                                        padding: const EdgeInsets.only(
                                          left: 12,
                                          right: 12,
                                          top: 6,
                                          bottom: 8,
                                        ),
                                        child: TactileWrapper(
                                          enableHaptics: true,
                                          onTap: () async {
                                            final path =
                                                message.exportFilePath!;
                                            final file = File(path);
                                            if (await file.exists()) {
                                              await OpenFilex.open(path);
                                            } else {
                                              if (context.mounted) {
                                                ScaffoldMessenger.of(
                                                  context,
                                                ).showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      "File no longer exists. Please re-export.",
                                                    ),
                                                  ),
                                                );
                                              }
                                            }
                                          },
                                          builder: (context, isActive) => AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 150,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 12,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isActive
                                                  ? context.colors.cardLight
                                                  : context.colors.card,
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              border: Border.all(
                                                color: Colors.black.withValues(
                                                  alpha: 0.08,
                                                ),
                                                width: 1,
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets.all(
                                                    8,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.green
                                                        .withValues(
                                                          alpha: 0.12,
                                                        ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          8,
                                                        ),
                                                  ),
                                                  child: const Icon(
                                                    Icons.table_chart_rounded,
                                                    color: Colors.green,
                                                    size: 22,
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        message.exportFilePath!
                                                            .split('/')
                                                            .last,
                                                        style: TextStyle(
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          fontSize: 13,
                                                          color: context
                                                              .colors
                                                              .textPrimary,
                                                        ),
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Builder(
                                                        builder: (_) {
                                                          final file = File(
                                                            message
                                                                .exportFilePath!,
                                                          );
                                                          String sizeStr = "";
                                                          if (file
                                                              .existsSync()) {
                                                            final bytes = file
                                                                .lengthSync();
                                                            sizeStr =
                                                                bytes >=
                                                                    1024 * 1024
                                                                ? "${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB"
                                                                : "${(bytes / 1024).toStringAsFixed(1)} KB";
                                                          }
                                                          return Text(
                                                            sizeStr.isNotEmpty
                                                                ? "$sizeStr • Tap to open"
                                                                : "Tap to open • Share icon to send",
                                                            style: TextStyle(
                                                              fontSize: 11,
                                                              color: context
                                                                  .colors
                                                                  .textSecondary,
                                                            ),
                                                          );
                                                        },
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                TactileWrapper(
                                                  onTap: () {
                                                    final box =
                                                        tileContext
                                                                .findRenderObject()
                                                            as RenderBox?;
                                                    Share.shareXFiles(
                                                      [
                                                        XFile(
                                                          message
                                                              .exportFilePath!,
                                                          mimeType: 'text/csv',
                                                        ),
                                                      ],
                                                      sharePositionOrigin:
                                                          box != null
                                                          ? box.localToGlobal(
                                                                  Offset.zero,
                                                                ) &
                                                                box.size
                                                          : null,
                                                    );
                                                  },
                                                  builder:
                                                      (
                                                        context,
                                                        isShareActive,
                                                      ) => AnimatedContainer(
                                                        duration:
                                                            const Duration(
                                                              milliseconds: 150,
                                                            ),
                                                        padding:
                                                            const EdgeInsets.all(
                                                              8,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: isShareActive
                                                              ? context
                                                                    .colors
                                                                    .cardLight
                                                              : context
                                                                    .colors
                                                                    .cardLight
                                                                    .withValues(
                                                                      alpha: 0,
                                                                    ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                999,
                                                              ),
                                                        ),
                                                        child: Icon(
                                                          Icons.share_outlined,
                                                          size: 20,
                                                          color: context
                                                              .colors
                                                              .textPrimary,
                                                        ),
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),

                                  if (!isUser &&
                                      message.draftTransactions != null &&
                                      message.draftTransactions!.isNotEmpty &&
                                      (message.draftStatus == 'pending' ||
                                          message.draftStatus == 'not_saved'))
                                    _buildDraftPreview(message),

                                  if (showCardsPrompt)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        left: 16,
                                        right: 16,
                                        top: 0,
                                        bottom: 10,
                                      ),
                                      child: Wrap(
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              right: 4,
                                            ),
                                            child: Text(
                                              message.transactionIds.length == 1
                                                  ? "Show transaction?"
                                                  : "Show transactions?",
                                              style: TextStyle(
                                                color: context
                                                    .colors
                                                    .chatBubbleBotText,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ),
                                          TactileWrapper(
                                            enableHaptics: true,
                                            onTap: () =>
                                                _handleCardsPromptResponse(
                                                  index,
                                                  message,
                                                  showCards: true,
                                                ),
                                            builder: (context, isActive) =>
                                                AnimatedContainer(
                                                  duration: const Duration(
                                                    milliseconds: 150,
                                                  ),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 12,
                                                        vertical: 5,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: isActive
                                                        ? context
                                                              .colors
                                                              .heroLight
                                                        : context.colors.hero,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          999,
                                                        ),
                                                  ),
                                                  child: const Text(
                                                    "Yes",
                                                    style: TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                          ),
                                          TactileWrapper(
                                            enableHaptics: true,
                                            onTap: () =>
                                                _handleCardsPromptResponse(
                                                  index,
                                                  message,
                                                  showCards: false,
                                                ),
                                            builder: (context, isActive) =>
                                                AnimatedContainer(
                                                  duration: const Duration(
                                                    milliseconds: 150,
                                                  ),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 12,
                                                        vertical: 5,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: isActive
                                                        ? context
                                                              .colors
                                                              .cardLight
                                                        : context.colors.card,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          999,
                                                        ),
                                                    border: Border.all(
                                                      color: context
                                                          .colors
                                                          .cardLight,
                                                      width: 1,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    "No",
                                                    style: TextStyle(
                                                      color: context
                                                          .colors
                                                          .textPrimary,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                    ),
                                                  ),
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),

                                  if (!isUser &&
                                      message.transactionIds.isNotEmpty &&
                                      (message.cardsState ?? 'shown') ==
                                          'shown')
                                    FutureBuilder<List<TransactionModel>>(
                                      future: _fetchTransactionsByIds(
                                        message.transactionIds,
                                      ),
                                      builder: (context, snapshot) {
                                        if (!snapshot.hasData ||
                                            snapshot.data!.isEmpty) {
                                          return const SizedBox.shrink();
                                        }
                                        final txs = snapshot.data!;
                                        final bool isTxExpanded =
                                            _expandedTransactionGroups.contains(
                                              index,
                                            );
                                        final displayedTxs = isTxExpanded
                                            ? txs
                                            : txs.take(4).toList();

                                        return Container(
                                          margin: const EdgeInsets.only(
                                            left: 12,
                                            right: 12,
                                            top: 6,
                                            bottom: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: context.colors.card,
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                            border: Border.all(
                                              color: context.colors.cardLight,
                                              width: 1,
                                            ),
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: Column(
                                            children: [
                                              ...List.generate(
                                                displayedTxs.length * 2 - 1,
                                                (itemIdx) {
                                                  if (itemIdx.isOdd) {
                                                    return Divider(
                                                      height: 1,
                                                      thickness: 1,
                                                      color: context
                                                          .colors
                                                          .cardLight
                                                          .withValues(
                                                            alpha: 0.6,
                                                          ),
                                                      indent: 16,
                                                      endIndent: 16,
                                                    );
                                                  }
                                                  final tx =
                                                      displayedTxs[itemIdx ~/
                                                          2];
                                                  return TransactionCard(
                                                    transaction: tx,
                                                    onTap: () async {
                                                      await Navigator.push(
                                                        context,
                                                        MaterialPageRoute(
                                                          builder: (_) =>
                                                              AddTransactionScreen(
                                                                transaction: tx,
                                                              ),
                                                        ),
                                                      );
                                                      loadMessages();
                                                    },
                                                    onDelete: () {},
                                                  );
                                                },
                                              ),

                                              if (txs.length > 4)
                                                TactileWrapper(
                                                  enableHaptics: true,
                                                  onTap: () {
                                                    setState(() {
                                                      if (isTxExpanded) {
                                                        _expandedTransactionGroups
                                                            .remove(index);
                                                      } else {
                                                        _expandedTransactionGroups
                                                            .add(index);
                                                      }
                                                    });
                                                  },
                                                  builder:
                                                      (
                                                        context,
                                                        isActive,
                                                      ) => AnimatedContainer(
                                                        duration:
                                                            const Duration(
                                                              milliseconds: 150,
                                                            ),
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              vertical: 10,
                                                            ),
                                                        color: isActive
                                                            ? context
                                                                  .colors
                                                                  .cardLight
                                                                  .withValues(
                                                                    alpha: 0.5,
                                                                  )
                                                            : context
                                                                  .colors
                                                                  .cardLight
                                                                  .withValues(
                                                                    alpha: 0,
                                                                  ),
                                                        child: Row(
                                                          mainAxisAlignment:
                                                              MainAxisAlignment
                                                                  .center,
                                                          children: [
                                                            Text(
                                                              isTxExpanded
                                                                  ? "Show less"
                                                                  : "+ ${txs.length - 4} more transactions",
                                                              style: TextStyle(
                                                                color: context
                                                                    .colors
                                                                    .hero,
                                                                fontSize: 12,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                              ),
                                                            ),
                                                            const SizedBox(
                                                              width: 4,
                                                            ),
                                                            Icon(
                                                              isTxExpanded
                                                                  ? Icons
                                                                        .keyboard_arrow_up_rounded
                                                                  : Icons
                                                                        .keyboard_arrow_down_rounded,
                                                              size: 16,
                                                              color: context
                                                                  .colors
                                                                  .hero,
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              );
                            },
                          ),
                        ),

                  // Floating Settings Button Pinned to Top-Left
                  Positioned(
                    top: 15,
                    left: 16,
                    child: TactileWrapper(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const ProfileScreen(),
                          ),
                        );
                      },
                      builder: (context, isActive) => AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isActive
                              ? context.colors.cardLight
                              : context.colors.background,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: SvgPicture.asset(
                          'assets/icons/settings.svg',
                          width: 20,
                          height: 20,
                          colorFilter: ColorFilter.mode(
                            context.colors.textPrimary,
                            BlendMode.srcIn,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Reusable Floating ChatInputBar
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ChatInputBar(
                  controller: messageController,
                  focusNode: _inputFocusNode,
                  isSending: isSending,
                  hintText: "Ask Expilio anything...",
                  onSend: (text, attachment) async {
                    await sendMessage(
                      overrideText: text,
                      attachment: attachment,
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
