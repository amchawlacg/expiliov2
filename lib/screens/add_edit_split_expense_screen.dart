import 'dart:io';

import 'package:expilio_v2/models/group_member_model.dart';
import 'package:expilio_v2/models/shared_transaction.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../constants/app_colors.dart';
import '../constants/avatar_constants.dart';
import '../constants/currency_constants.dart';
import '../models/attachment.dart';
import '../models/contact.dart';
import '../services/attachment_service.dart';
import '../services/preference_service.dart';
import '../database/database_helper.dart';
import '../widgets/transaction_option_tile.dart';
import '../widgets/transaction_input_tile.dart';
import '../widgets/attachment_thumbnail_view.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_snackbar.dart';
import 'attachment_gallery_screen.dart';

import '../services/ledger_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/sync_service.dart';

import '../models/group.dart';
import '../widgets/tactile_wrapper.dart';
import 'package:expilio_v2/widgets/date_wheel_picker_sheet.dart';
import '../widgets/custom_exchange_rate_dialog.dart';

import 'dart:async';

class SplitParticipant {
  final String id;
  final String name;
  final int? avatarId;
  double customValue; // Represents percentage or exact currency amount

  SplitParticipant({
    required this.id,
    required this.name,
    this.avatarId,
    this.customValue = 0.0,
  });
}

class AddEditSplitExpenseScreen extends StatefulWidget {
  final String? expenseId;
  final String? contactId;
  final String? groupId;
  final String? initialPayerName;
  final List<String> groupMemberNames;
  final List<AttachmentModel>? initialAttachments;
  final List<GroupMemberModel>? groupMembers;
  final SharedTransactionModel? draftTransaction; // 👈 Add this
  final bool isReadOnly;

  const AddEditSplitExpenseScreen({
    super.key,
    this.expenseId,
    this.contactId,
    this.groupId,
    this.initialPayerName,
    this.groupMemberNames = const [],
    this.initialAttachments,
    this.groupMembers,
    this.draftTransaction, // 👈 Add this
    this.isReadOnly = false,
  });

  @override
  State<AddEditSplitExpenseScreen> createState() =>
      _AddEditSplitExpenseScreenState();
}

class _AddEditSplitExpenseScreenState extends State<AddEditSplitExpenseScreen> {
  final amountController = TextEditingController();
  final titleController = TextEditingController();
  final noteController = TextEditingController();

  String selectedCurrency = "USD";
  String baseCurrencyCode = "USD";
  DateTime selectedDate = DateTime.now();

  // Split mode: "equal", "amount", "percentage"
  String splitMode = "equal";

  late String paidBy;
  late List<SplitParticipant> participants;
  final Map<String, TextEditingController> _participantControllers = {};
  final Set<String> _manuallyEditedParticipantIds = {};
  final Map<String, String> _hintValues = {};

  List<AttachmentModel> attachments = [];
  final AttachmentService attachmentService = AttachmentService();
  final LedgerService _ledgerService = LedgerService();

  final exchangeRateController = TextEditingController(text: "1.0");
  double exchangeRate = 1.0;
  DateTime? _existingCreatedAt;
  List<SharedTransactionAuditEntry> _auditHistory = const [];
  bool _isHistoryExpanded = false;

  @override
  void initState() {
    super.initState();
    paidBy =
        widget.initialPayerName ??
        (widget.groupMemberNames.isNotEmpty
            ? widget.groupMemberNames.first
            : 'You');

    final currentUid = FirebaseAuth.instance.currentUser?.uid ?? 'local_user';
    final currentDisplayName =
        FirebaseAuth.instance.currentUser?.displayName?.trim().toLowerCase() ??
        '';

    if (widget.groupMembers != null && widget.groupMembers!.isNotEmpty) {
      participants = widget.groupMembers!
          .map((m) => SplitParticipant(id: m.userId, name: m.displayName))
          .toList();
    } else {
      participants = widget.groupMemberNames.asMap().entries.map((entry) {
        final index = entry.key;
        final name = entry.value;
        final lower = name.trim().toLowerCase();
        final isSelf =
            lower == 'you' ||
            (currentDisplayName.isNotEmpty && lower == currentDisplayName);

        final resolvedId = isSelf
            ? currentUid
            : (widget.contactId != null && widget.contactId!.isNotEmpty
                  ? widget.contactId!
                  : 'contact_$index');

        return SplitParticipant(id: resolvedId, name: name);
      }).toList();
    }

    _participantControllers.clear();
    for (var p in participants) {
      _participantControllers[p.id] = TextEditingController();
    }

    if (widget.initialAttachments != null) {
      attachments = List.from(widget.initialAttachments!);
    }

    _loadBaseCurrency();
    _loadParticipantAvatars();

    // 1. Check if editing an existing expense from database
    if (widget.expenseId != null) {
      _loadExistingExpense();
    }
    // 2. Or initialize from the AI draft! 👈 Add this block
    else if (widget.draftTransaction != null) {
      _applyDraft(widget.draftTransaction!);
    }
  }

  Future<void> _loadParticipantAvatars() async {
    try {
      final session = await DatabaseHelper.instance.getActiveUserSession();
      final authUser = FirebaseAuth.instance.currentUser;
      final currentUserId =
          authUser?.uid ?? session?['id'] as String? ?? 'local_user';
      final currentUserName =
          authUser?.displayName ?? session?['display_name'] as String? ?? 'You';
      final currentUserAvatarId = session?['avatar_id'] as int?;

      final contacts = await _ledgerService.getContacts();
      if (!mounted) return;

      setState(() {
        participants = participants.map((p) {
          final lowerName = p.name.trim().toLowerCase();
          final isSelf =
              (p.id.isNotEmpty && p.id == currentUserId) ||
              lowerName == 'you' ||
              lowerName == currentUserName.trim().toLowerCase();

          final resolvedAvatarId = isSelf
              ? currentUserAvatarId
              : contacts
                    .cast<ContactModel?>()
                    .firstWhere(
                      (c) =>
                          c?.userId == p.id ||
                          c?.id == p.id ||
                          c?.displayName.trim().toLowerCase() == lowerName,
                      orElse: () => null,
                    )
                    ?.avatarId;

          return SplitParticipant(
            id: p.id,
            name: p.name,
            avatarId: resolvedAvatarId,
            customValue: p.customValue,
          );
        }).toList();
      });
    } catch (e) {
      debugPrint("Error loading participant avatars: $e");
    }
  }

  @override
  void dispose() {
    amountController.dispose();
    titleController.dispose();
    noteController.dispose();
    for (var c in _participantControllers.values) {
      c.dispose();
    }
    exchangeRateController.dispose();
    super.dispose();
  }

  void _applyDraft(SharedTransactionModel draft) {
    // Pre-fill amount
    amountController.text =
        draft.totalAmount.truncateToDouble() == draft.totalAmount
        ? draft.totalAmount.toInt().toString()
        : draft.totalAmount.toStringAsFixed(2);

    // Pre-fill title, note, date, currency, and payer
    titleController.text = draft.title;
    noteController.text = draft.note ?? "";
    selectedDate = draft.date;
    selectedCurrency = draft.currency;
    exchangeRate = draft.exchangeRate;
    exchangeRateController.text = draft.exchangeRate.toString();
    if (draft.paidByName.isNotEmpty) {
      paidBy = draft.paidByName;
    }

    // Pre-fill split mode
    final mode = draft.splitType.toLowerCase();
    if (mode == 'exact' || mode == 'amount') {
      splitMode = 'amount';
    } else if (mode == 'percentage' || mode == 'percent') {
      splitMode = 'percentage';
    } else {
      splitMode = 'equal';
    }

    // If specific amounts were returned in splitDetails, populate participant text controllers
    if (draft.splitDetails != null && draft.splitDetails!.isNotEmpty) {
      draft.splitDetails!.forEach((key, val) {
        // Find matching controller by participant id or name
        final matchedKey = _participantControllers.keys.firstWhere(
          (k) => k.toLowerCase() == key.toLowerCase(),
          orElse: () => '',
        );
        if (matchedKey.isNotEmpty) {
          _participantControllers[matchedKey]?.text = val.toStringAsFixed(2);
        }
      });
    }
  }

  Future<double> _fetchRateForCurrency(String code) async {
    final db = await DatabaseHelper.instance.database;
    final currencyData = await db.query(
      'currencies',
      where: 'code = ?',
      whereArgs: [code],
      limit: 1,
    );

    return currencyData.isNotEmpty
        ? (currencyData.first['rate_to_base'] as num).toDouble()
        : CurrencyConstants.getDefaultExchangeRate(code);
  }

  Future<void> _onCurrencyChanged(String newCurrency) async {
    setState(() {
      selectedCurrency = newCurrency;
    });

    final rate = await _fetchRateForCurrency(newCurrency);

    if (mounted) {
      setState(() {
        exchangeRate = rate;
        exchangeRateController.text = rate.toString();
      });
    }
  }

  Future<void> _loadBaseCurrency() async {
    final raw = await PreferencesService.getBaseCurrency();
    final code = raw.split(' ').first.trim();
    if (!mounted) return;

    final resolvedCode = code.isEmpty ? "USD" : code;
    final rate = await _fetchRateForCurrency(resolvedCode);
    if (!mounted) return;

    setState(() {
      baseCurrencyCode = resolvedCode;
      if (widget.expenseId == null && widget.draftTransaction == null) {
        selectedCurrency = resolvedCode;
        exchangeRate = rate;
        exchangeRateController.text = rate.toString();
      }
    });
  }

  double get _totalEnteredAmount =>
      double.tryParse(amountController.text.trim()) ?? 0.0;

  // --- Scaffolding Helpers ---

  void _recalculateAutoDistribution({String? changedId}) {
    final total = _totalEnteredAmount;
    if (total <= 0 || splitMode == "equal") return;

    if (splitMode == "amount") {
      double sumManual = 0.0;
      final unedited = <String>[];

      for (var p in participants) {
        final text = _participantControllers[p.id]?.text.trim() ?? '';
        final val = double.tryParse(text);
        if (_manuallyEditedParticipantIds.contains(p.id) && val != null) {
          sumManual += val;
        } else {
          unedited.add(p.id);
        }
      }

      final remaining = total - sumManual;
      final share = (unedited.isNotEmpty && remaining > 0)
          ? remaining / unedited.length
          : 0.0;

      final formattedShare = share > 0.009 ? share.toStringAsFixed(2) : "0.00";

      for (var id in unedited) {
        final ctrl = _participantControllers[id];
        if (ctrl != null && ctrl.text != formattedShare) {
          ctrl.value = TextEditingValue(
            text: formattedShare,
            selection: TextSelection.collapsed(offset: formattedShare.length),
          );
        }
      }
    } else if (splitMode == "percentage") {
      double sumPct = 0.0;
      final unedited = <String>[];

      for (var p in participants) {
        final text = _participantControllers[p.id]?.text.trim() ?? '';
        final val = double.tryParse(text);
        if (_manuallyEditedParticipantIds.contains(p.id) && val != null) {
          sumPct += val;
        } else {
          unedited.add(p.id);
        }
      }

      final remainingPct = 100.0 - sumPct;
      final sharePct = (unedited.isNotEmpty && remainingPct > 0)
          ? remainingPct / unedited.length
          : 0.0;

      final formattedPct = sharePct > 0.01
          ? sharePct.toStringAsFixed(1)
          : "0.0";

      for (var id in unedited) {
        final ctrl = _participantControllers[id];
        if (ctrl != null && ctrl.text != formattedPct) {
          ctrl.value = TextEditingValue(
            text: formattedPct,
            selection: TextSelection.collapsed(offset: formattedPct.length),
          );
        }
      }
    }
  }

  void _onParticipantInputChanged(String participantId, String value) {
    final trimmed = value.trim();

    if (trimmed.isEmpty) {
      _manuallyEditedParticipantIds.remove(participantId);
      _recalculateAutoDistribution();
      return;
    }

    final enteredVal = double.tryParse(trimmed);
    if (enteredVal == null) return;

    final total = _totalEnteredAmount;

    if (splitMode == "amount" && total > 0 && enteredVal > total) {
      HapticFeedback.lightImpact();
      final corrected = total.toStringAsFixed(2);
      _participantControllers[participantId]?.value = TextEditingValue(
        text: corrected,
        selection: TextSelection.collapsed(offset: corrected.length),
      );
    } else if (splitMode == "percentage" && enteredVal > 100.0) {
      HapticFeedback.lightImpact();
      const corrected = "100.0";
      _participantControllers[participantId]?.value = const TextEditingValue(
        text: corrected,
        selection: TextSelection.collapsed(offset: corrected.length),
      );
    }

    _manuallyEditedParticipantIds.add(participantId);
    _recalculateAutoDistribution(changedId: participantId);
  }

  Widget _buildCardContainer(List<Widget> children) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(children: children),
    );
  }

  Widget _buildDivider() {
    return Divider(
      height: 1,
      thickness: 1,
      color: context.colors.cardLight.withValues(alpha: 0.6),
      indent: 16,
      endIndent: 16,
    );
  }

  // --- Split Mode Toggle Pill ---

  Widget _buildSplitModeToggle() {
    final colors = context.colors;
    const modes = ["equal", "amount", "percentage"];
    final labels = ["Equal", "Amount", "Percent"];
    final selectedIndex = modes.indexOf(splitMode).clamp(0, 2);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: SizedBox(
            height: 38,
            width: double.infinity,
            child: Container(
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: colors.cardLight.withValues(alpha: 0.8),
                  width: 1.0,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final tabWidth = constraints.maxWidth / modes.length;

                    return Stack(
                      children: [
                        // 1. Sliding Active Hero Pill
                        AnimatedPositioned(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeInOutCubic,
                          left: selectedIndex * tabWidth,
                          top: 0,
                          bottom: 0,
                          width: tabWidth,
                          child: Container(
                            decoration: BoxDecoration(
                              color: colors.hero,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),

                        // 2. Interactive Tabs with TactileWrapper
                        Row(
                          children: modes.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final mode = entry.value;
                            final isSelected = splitMode == mode;

                            return Expanded(
                              child: TactileWrapper(
                                enableHaptics: !widget.isReadOnly,
                                onTap: widget.isReadOnly
                                    ? null
                                    : () {
                                        setState(() {
                                          splitMode = mode;
                                          _manuallyEditedParticipantIds.clear();
                                          for (var c
                                              in _participantControllers
                                                  .values) {
                                            c.clear();
                                          }
                                        });
                                        _recalculateAutoDistribution();
                                      },
                                builder: (context, isActive) => Container(
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? (isActive
                                              ? Colors.white.withValues(
                                                  alpha: 0.14,
                                                )
                                              : Colors.transparent)
                                        : (isActive
                                              ? colors.cardLight.withValues(
                                                  alpha: 0.5,
                                                )
                                              : Colors.transparent),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    labels[idx],
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color: isSelected
                                          ? Colors.white
                                          : colors.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // --- Dynamic Split Breakdown Rows ---

  Widget _buildSplitBreakdown() {
    final colors = context.colors;
    final total = _totalEnteredAmount;
    final count = participants.length;
    final equalShare = count > 0 ? (total / count) : 0.0;
    final currencySymbol = CurrencyConstants.getSymbol(selectedCurrency);

    final nameTextStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.normal,
      color: colors.textPrimary,
    );

    final amountTextStyle = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: colors.textSecondary,
    );

    return _buildCardContainer(
      List.generate(participants.length * 2 - 1, (index) {
        if (index.isOdd) return _buildDivider();
        final p = participants[index ~/ 2];

        final controller = _participantControllers.putIfAbsent(
          p.id,
          () => TextEditingController(),
        );

        final isEqualMode = splitMode == "equal" || widget.isReadOnly;
        final isPercentageMode = splitMode == "percentage";

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.cardLight,
                  shape: BoxShape.circle,
                ),
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: AppAvatar(
                    avatarIndex: p.avatarId,
                    fallbackName: p.name,
                    size: 28,
                    isGroup: false,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(p.name, style: nameTextStyle)),
              Align(
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    if (!isPercentageMode)
                      Text(currencySymbol, style: amountTextStyle),
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 15,
                        maxWidth: 90,
                      ),
                      child: IntrinsicWidth(
                        child: TextField(
                          key: ValueKey(
                            '${p.id}_${isEqualMode ? "readonly" : "editable"}',
                          ),
                          controller: isEqualMode
                              ? TextEditingController(
                                  text: equalShare.toStringAsFixed(2),
                                )
                              : controller,
                          readOnly: isEqualMode,
                          showCursor: !isEqualMode,
                          enableInteractiveSelection: !isEqualMode,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'^\d*\.?\d{0,2}'),
                            ),
                          ],
                          onChanged: (val) =>
                              _onParticipantInputChanged(p.id, val),
                          textAlign: TextAlign.right,
                          cursorHeight: 14,
                          cursorColor: colors.hero,
                          style: amountTextStyle,
                          decoration: const InputDecoration(
                            isCollapsed: true,
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    ),
                    if (isPercentageMode) Text("%", style: amountTextStyle),
                  ],
                ),
              ),
            ],
          ),
        );
      }),
    );
  } // --- Attachments & Gallery ---

  Future<void> _pickInvoice() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
        allowMultiple: true,
      );

      if (result == null || result.files.isEmpty) return;

      final List<AttachmentModel> newAttachments = [];

      for (final file in result.files) {
        if (file.path == null) continue;

        final String pickedPath = file.path!;
        final String fileName = file.name;
        final String ext = pickedPath.split('.').last.toLowerCase();
        final bool isPdf = ext == 'pdf';

        AttachmentModel model;
        if (isPdf) {
          final String savedPdfPath = await attachmentService.copyToAppStorage(
            pickedPath,
            fileName,
          );
          final int pdfFileSize = await File(savedPdfPath).length();
          final String? thumbPath = await attachmentService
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
          model = await attachmentService.processPickedFilePath(pickedPath);
        }

        newAttachments.add(model);
      }

      if (newAttachments.isNotEmpty && mounted) {
        setState(() {
          attachments.addAll(newAttachments);
        });
      }
    } catch (e) {
      debugPrint("Error picking invoice in split screen: $e");
    }
  }

  void _openGallery({int initialIndex = 0}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AttachmentGalleryScreen(
          attachments: attachments,
          initialIndex: initialIndex,
          onAddMore: () async {
            await _pickInvoice();
            setState(() {});
          },
          onDelete: (index) {
            setState(() {
              attachments.removeAt(index);
            });
          },
        ),
      ),
    );
  }

  // --- Custom Pickers & Popups ---

  void _showPicker(
    List<String> items,
    Function(String) selected, {
    String? currentSelected,
    String? title,
  }) {
    final colors = context.colors;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 16,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.textSecondary.withOpacity(0.4),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  if (title != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      title,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(sheetContext).size.height * 0.45,
                    ),
                    child: ListView.builder(
                      shrinkWrap: true,
                      physics: const ClampingScrollPhysics(),
                      itemCount: items.length,
                      itemBuilder: (itemContext, index) {
                        final item = items[index];
                        final isSelected =
                            currentSelected != null &&
                            (currentSelected.toLowerCase() ==
                                item.toLowerCase());

                        return InkWell(
                          onTap: () {
                            selected(item);
                            Navigator.pop(sheetContext);
                          },
                          borderRadius: BorderRadius.circular(10),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 6,
                              horizontal: 4,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  item,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: colors.textPrimary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                if (isSelected)
                                  Icon(
                                    Icons.check,
                                    color: colors.textPrimary,
                                    size: 18,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _selectDate() async {
    await showDateWheelPicker(
      context,
      initialDate: selectedDate,
      firstYear: 2000,
      lastYear: 2100,
      onDateChanged: (picked) {
        if (mounted) {
          setState(() => selectedDate = picked);
        }
      },
    );
  }

  Future<void> _loadExistingExpense() async {
    try {
      final tx = await _ledgerService.getSharedTransactionById(
        widget.expenseId!,
      );
      if (tx == null || !mounted) return;

      setState(() {
        amountController.text =
            tx.totalAmount.truncateToDouble() == tx.totalAmount
            ? tx.totalAmount.toInt().toString()
            : tx.totalAmount.toStringAsFixed(2);

        _existingCreatedAt = tx.createdAt;
        _auditHistory = tx.updateHistory ?? const [];
        titleController.text = tx.title;
        noteController.text = tx.note ?? "";
        selectedDate = tx.date;
        paidBy = tx.paidByName;
        selectedCurrency = tx.currency; // ✅ Restore the transaction's currency
        exchangeRate = tx.exchangeRate;
        exchangeRateController.text = tx.exchangeRate.toString();

        final mode = tx.splitType.toLowerCase();
        if (mode == 'exact' || mode == 'amount') {
          splitMode = 'amount';
        } else if (mode == 'percentage' || mode == 'percent') {
          splitMode = 'percentage';
        } else {
          splitMode = 'equal';
        }

        if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
          for (var entry in tx.splitDetails!.entries) {
            final matchedP = participants.firstWhere(
              (p) =>
                  p.id.toLowerCase() == entry.key.toLowerCase() ||
                  p.name.toLowerCase() == entry.key.toLowerCase(),
              orElse: () => SplitParticipant(id: entry.key, name: entry.key),
            );

            if (splitMode == 'amount') {
              _participantControllers[matchedP.id]?.text = entry.value
                  .toStringAsFixed(2);
              _manuallyEditedParticipantIds.add(matchedP.id);
            } else if (splitMode == 'percentage' && tx.totalAmount > 0) {
              final pct = (entry.value / tx.totalAmount) * 100.0;
              _participantControllers[matchedP.id]?.text = pct.toStringAsFixed(
                1,
              );
              _manuallyEditedParticipantIds.add(matchedP.id);
            }
          }
        }
      });
      _recalculateAutoDistribution();
    } catch (e) {
      debugPrint("Error loading existing expense: $e");
    }
  }

  Future<void> _saveSplitExpense() async {
    if (widget.isReadOnly) return;

    // 1. Authenticate user matching personal transaction screen
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      HapticFeedback.vibrate();
      context.showSnackBar(
        "User session not found. Please sign in again.",
        type: SnackBarType.error,
      );
      return;
    }

    final rawAmount = amountController.text.trim();
    final parsedAmount = double.tryParse(rawAmount);
    if (rawAmount.isEmpty || parsedAmount == null || parsedAmount <= 0) {
      HapticFeedback.vibrate();
      context.showSnackBar(
        "Please enter a valid amount",
        type: SnackBarType.error,
      );
      return;
    }

    final title = titleController.text.trim();
    if (title.isEmpty) {
      HapticFeedback.vibrate();
      context.showSnackBar(
        "Please enter a title or description",
        type: SnackBarType.error,
      );
      return;
    }

    // 2. Resolve currency exchange rate matching your transaction screen
    final double dbRate = await _fetchRateForCurrency(selectedCurrency);
    final customRate = double.tryParse(exchangeRateController.text.trim());
    final double effectiveRate = (selectedCurrency == "USD")
        ? 1.0
        : ((customRate != null && customRate > 0) ? customRate : dbRate);

    final double calculatedBase = parsedAmount * effectiveRate;
    final double finalBaseAmount = calculatedBase > 0
        ? calculatedBase
        : parsedAmount;

    // 3. Resolve whether current user paid or contact paid
    final currentUserName =
        user.displayName ?? widget.initialPayerName ?? 'You';
    final isCurrentUserPayer =
        paidBy.trim().toLowerCase() == 'you' ||
        paidBy.trim().toLowerCase() == currentUserName.trim().toLowerCase() ||
        paidBy.trim().toLowerCase() ==
            (widget.initialPayerName ?? '').trim().toLowerCase();

    String payerUserId = user.uid;
    if (!isCurrentUserPayer) {
      if (widget.groupMembers != null && widget.groupMembers!.isNotEmpty) {
        final matchedMember = widget.groupMembers!.firstWhere(
          (m) =>
              m.displayName.trim().toLowerCase() == paidBy.trim().toLowerCase(),
          orElse: () => GroupMemberModel(
            groupId: widget.groupId ?? '',
            userId: widget.contactId ?? 'contact_user',
            displayName: paidBy,
            joinedAt: DateTime.now(),
          ),
        );
        payerUserId = matchedMember.userId;
      } else {
        payerUserId = widget.contactId ?? 'contact_user';
      }
    }

    // 4. Compute split breakdown directly from participant controllers
    final Map<String, double> splitDetails = {};

    if (splitMode == "equal") {
      final share = parsedAmount / participants.length;
      for (var p in participants) {
        splitDetails[p.id] = share;
      }
    } else if (splitMode == "amount") {
      double totalAllocated = 0.0;
      for (var p in participants) {
        final text = _participantControllers[p.id]?.text.trim() ?? '';
        final allocated = double.tryParse(text) ?? 0.0;
        splitDetails[p.id] = allocated;
        totalAllocated += allocated;
      }

      if ((totalAllocated - parsedAmount).abs() > 0.05) {
        HapticFeedback.vibrate();
        final diff = parsedAmount - totalAllocated;
        if (diff > 0) {
          context.showSnackBar(
            "Split total is short by ${CurrencyConstants.getSymbol(selectedCurrency)}${diff.toStringAsFixed(2)}",
            type: SnackBarType.error,
          );
        } else {
          context.showSnackBar(
            "Split total exceeds expense by ${CurrencyConstants.getSymbol(selectedCurrency)}${diff.abs().toStringAsFixed(2)}",
            type: SnackBarType.error,
          );
        }
        return;
      }
    } else if (splitMode == "percentage") {
      double totalPct = 0.0;
      for (var p in participants) {
        final text = _participantControllers[p.id]?.text.trim() ?? '';
        final allocatedPct = double.tryParse(text) ?? 0.0;
        totalPct += allocatedPct;
        splitDetails[p.id] = (allocatedPct / 100.0) * parsedAmount;
      }

      if ((totalPct - 100.0).abs() > 0.5) {
        HapticFeedback.vibrate();
        context.showSnackBar(
          "Total percentage is ${totalPct.toStringAsFixed(1)}%. It must equal 100%.",
          type: SnackBarType.error,
        );
        return;
      }
    }

    final now = DateTime.now();

    final trimmedNote = noteController.text.trim();

    final tx = SharedTransactionModel(
      id: widget.expenseId ?? now.millisecondsSinceEpoch.toString(),
      contactId: widget.contactId,
      groupId: widget.groupId,
      title: title,
      note: trimmedNote.isEmpty ? null : trimmedNote,
      totalAmount: parsedAmount,
      currency: selectedCurrency,
      exchangeRate: effectiveRate,
      baseAmount: finalBaseAmount,
      paidByUserId: payerUserId,
      paidByName: paidBy,
      splitType: splitMode.toUpperCase(),
      splitDetails: splitDetails,
      updateHistory: _auditHistory,
      isSettlement: false,
      date: selectedDate,
      createdAt: _existingCreatedAt ?? now,
      updatedAt: now,
    );

    try {
      if (widget.expenseId != null) {
        await _ledgerService.updateSharedTransaction(
          tx,
          actorId: user.uid,
          actorName: currentUserName,
        );
      } else {
        await _ledgerService.addSharedTransaction(tx);
      }

      // Trigger sync queue dispatch immediately
      SyncService().processSyncQueue();

      HapticFeedback.lightImpact();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      debugPrint("Failed to save split transaction: $e");
      if (mounted) {
        context.showSnackBar(
          "Failed to save expense: $e",
          type: SnackBarType.error,
        );
      }
    }
  }

  String _formatParticipantLabel(String idOrName) {
    final match = participants.cast<SplitParticipant?>().firstWhere(
      (p) =>
          p != null &&
          (p.id == idOrName ||
              p.name.trim().toLowerCase() == idOrName.trim().toLowerCase()),
      orElse: () => null,
    );
    return match?.name ?? idOrName;
  }

  String _formatAuditTimestamp(DateTime dt) {
    final local = dt.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/${local.year} $hour:$minute';
  }

  Widget _buildAuditHistoryCard() {
    final colors = context.colors;
    final symbol = CurrencyConstants.getSymbol(selectedCurrency);

    return _buildCardContainer([
      InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => setState(() => _isHistoryExpanded = !_isHistoryExpanded),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Edit History',// (${_auditHistory.length})',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
              Icon(
                _isHistoryExpanded
                    ? Icons.keyboard_arrow_up
                    : Icons.keyboard_arrow_down,
                color: colors.textSecondary,
                size: 20,
              ),
            ],
          ),
        ),
      ),
      if (_isHistoryExpanded) ...[
        _buildDivider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: List.generate(_auditHistory.length, (index) {
              final entry = _auditHistory[index];
              final splitSummary = entry.splits.entries
                  .map(
                    (e) =>
                        '${_formatParticipantLabel(e.key)}: $symbol${e.value.toStringAsFixed(2)}',
                  )
                  .join(' · ');

              return Padding(
                padding: EdgeInsets.only(
                  bottom: index < _auditHistory.length - 1 ? 12 : 0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${entry.action == 'created' ? 'Created' : 'Edited'} by ${entry.byName}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          '$symbol${entry.amount.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colors.hero,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatAuditTimestamp(entry.at),
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.textSecondary,
                      ),
                    ),
                    if (splitSummary.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        splitSummary,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
          ),
        ),
      ],
    ]);
  }

  Future<bool> _onWillPop() async {
    final hasInput =
        amountController.text.trim().isNotEmpty ||
        titleController.text.trim().isNotEmpty ||
        noteController.text.trim().isNotEmpty ||
        attachments.isNotEmpty;

    if (!hasInput) return true;

    final shouldDiscard = await AppAlertDialog.show(
      context,
      title: "Discard Split Expense?",
      message:
          "You have unsaved changes. Are you sure you want to exit without saving?",
      confirmText: "Discard",
      cancelText: "Keep Editing",
      isDestructive: true,
    );

    return shouldDiscard ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final shouldPop = await _onWillPop();
        if (shouldPop && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        backgroundColor: colors.background,
        body: SafeArea(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.only(top: 14, bottom: 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Top Bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SizedBox(
                    height: 38,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TactileWrapper(
                          onTap: () async {
                            final shouldPop = await _onWillPop();
                            if (shouldPop && context.mounted) {
                              Navigator.pop(context);
                            }
                          },
                          builder: (context, isActive) => AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? colors.cardLight
                                  : colors.cardLight.withValues(alpha: 0),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: SvgPicture.asset(
                              'assets/icons/components/back.svg',
                              width: 20,
                              height: 20,
                              colorFilter: ColorFilter.mode(
                                colors.textPrimary,
                                BlendMode.srcIn,
                              ),
                            ),
                          ),
                        ),
                        if (widget.expenseId != null && !widget.isReadOnly)
                          TactileWrapper(
                            enableHaptics: true,
                            onTap: () async {
                              final confirmed = await AppAlertDialog.show(
                                context,
                                title: "Delete Expense",
                                message:
                                    "Are you sure you want to delete this shared expense?",
                                confirmText: "Delete",
                                cancelText: "Cancel",
                                isDestructive: true,
                              );
                              if (confirmed == true && mounted) {
                                try {
                                  await _ledgerService.deleteSharedTransaction(
                                    widget.expenseId!,
                                  );
                                  unawaited(SyncService().processSyncQueue());
                                  HapticFeedback.lightImpact();
                                  if (mounted) {
                                    Navigator.pop(context, true);
                                  }
                                } catch (e) {
                                  debugPrint("Error deleting transaction: $e");
                                  if (mounted) {
                                    context.showSnackBar(
                                      "Failed to delete expense: $e",
                                      type: SnackBarType.error,
                                    );
                                  }
                                }
                              }
                            },
                            builder: (context, isActive) => AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: isActive
                                    ? colors.redLight
                                    : colors.redLight.withValues(alpha: 0),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: SvgPicture.asset(
                                'assets/icons/components/trash.svg',
                                width: 20,
                                height: 20,
                                colorFilter: ColorFilter.mode(
                                  colors.red,
                                  BlendMode.srcIn,
                                ),
                              ),
                            ),
                          )
                        else
                          const SizedBox(width: 36, height: 36),
                      ],
                    ),
                  ),
                ),

                // 2. Amount Input Row
                Transform.translate(
                  offset: const Offset(0, -26),
                  child: Column(
                    children: [
                      Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            GestureDetector(
                              onTap: widget.isReadOnly
                                  ? null
                                  : () {
                                _showPicker(
                                  CurrencyConstants.supportedCurrencies,
                                  (val) async => await _onCurrencyChanged(val),
                                  currentSelected: selectedCurrency,
                                  title: "Currency",
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.only(right: 6.0),
                                child: Text(
                                  CurrencyConstants.getSymbol(selectedCurrency),
                                  style: TextStyle(
                                    fontSize: 20,
                                    color: colors.hero,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 30,
                                maxWidth: 220,
                              ),
                              child: IntrinsicWidth(
                                child: TextField(
                                  controller: amountController,
                                  readOnly: widget.isReadOnly,
                                  showCursor: !widget.isReadOnly,
                                  enableInteractiveSelection:
                                      !widget.isReadOnly,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.allow(
                                      RegExp(r'^\d*\.?\d{0,2}'),
                                    ),
                                  ],
                                  onChanged: (_) {
                                    setState(() {});
                                    _recalculateAutoDistribution();
                                  },
                                  style: TextStyle(
                                    fontSize: 32,
                                    color: colors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    contentPadding: EdgeInsets.zero,
                                    hintText: "0",
                                    border: InputBorder.none,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildSplitModeToggle(),
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // 3. Primary Fields Card
                IgnorePointer(
                  ignoring: widget.isReadOnly,
                  child: Opacity(
                    opacity: widget.isReadOnly ? 0.65 : 1.0,
                    child: _buildCardContainer([
                      TransactionInputTile(
                        controller: titleController,
                        readOnly: widget.isReadOnly,
                        hintText: "Description or Title",
                        svgAssetPath:
                            'assets/icons/addtransaction/merchant.svg',
                      ),
                      _buildDivider(),
                      TransactionOptionTile(
                        svgAssetPath: 'assets/icons/addtransaction/profile.svg',
                        title: "Paid By",
                        value: paidBy,
                        onTap: () {
                          _showPicker(
                            participants.map((p) => p.name).toList(),
                            (val) => setState(() => paidBy = val),
                            currentSelected: paidBy,
                            title: "Who Paid?",
                          );
                        },
                      ),
                      _buildDivider(),
                      TransactionOptionTile(
                        svgAssetPath: 'assets/icons/addtransaction/date.svg',
                        title: "Date",
                        value:
                            "${selectedDate.day}/${selectedDate.month}/${selectedDate.year}",
                        onTap: _selectDate,
                      ),
                      if (selectedCurrency != baseCurrencyCode) ...[
                        _buildDivider(),
                        TransactionOptionTile(
                          svgAssetPath:
                              'assets/icons/addtransaction/exchange.svg',
                          title:
                              "Exchange Rate (1 $selectedCurrency = $baseCurrencyCode)",
                          value: exchangeRateController.text,
                          onTap: () async {
                            final updatedRate =
                                await CustomExchangeRateDialog.show(
                                  context,
                                  initialRate: exchangeRateController.text,
                                  sourceCurrency: selectedCurrency,
                                  baseCurrency: baseCurrencyCode,
                                );

                            if (updatedRate != null && mounted) {
                              setState(() {
                                exchangeRateController.text = updatedRate;
                                exchangeRate =
                                    double.tryParse(updatedRate) ??
                                    exchangeRate;
                              });
                            }
                          },
                        ),
                      ],
                      _buildDivider(),
                      TransactionOptionTile(
                        svgAssetPath: 'assets/icons/addtransaction/invoice.svg',
                        title: "Receipt / Invoice",
                        trailingWidget: attachments.isNotEmpty
                            ? Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  AttachmentThumbnailView(
                                    attachment: attachments.first,
                                    size: 34,
                                    borderRadius: 6,
                                  ),
                                  if (attachments.length > 1)
                                    Positioned(
                                      right: -4,
                                      bottom: -4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: colors.hero,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          "+${attachments.length - 1}",
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              )
                            : Text(
                                "Add",
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                        onTap: () {
                          if (attachments.isEmpty) {
                            _pickInvoice();
                          } else {
                            _openGallery();
                          }
                        },
                      ),
                      _buildDivider(),
                      TransactionInputTile(
                        controller: noteController,
                        readOnly: widget.isReadOnly,
                        hintText: "Add note",
                        svgAssetPath: 'assets/icons/addtransaction/note.svg',
                        minLines: 1,
                        maxLines: 5,
                        keyboardType: TextInputType.multiline,
                      ),
                    ]),
                  ),
                ),

                const SizedBox(height: 16),

                // 4. Split Ratio / Breakdown Section Header
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "SPLIT BREAKDOWN",
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.5,
                        ),
                      ),
                      Text(
                        splitMode == "equal"
                            ? "Split Equally"
                            : (splitMode == "amount"
                                  ? "By Exact Amount"
                                  : "By Percentage"),
                        style: TextStyle(
                          color: colors.hero,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                // 5. Participants Breakdown List
                _buildSplitBreakdown(),

                // 5b. Read-only Expandable Edit History (only when multiple entries exist)
                if (_auditHistory.length > 1) ...[
                  const SizedBox(height: 16),
                  _buildAuditHistoryCard(),
                ],

                // 6. Save Action Button
                Padding(
                  padding: const EdgeInsets.only(top: 14, bottom: 24),
                  child: Center(
                    child: SizedBox(
                      width: 100,
                      height: 38,
                      child: TactileWrapper(
                        enableHaptics: !widget.isReadOnly,
                        onTap: widget.isReadOnly ? null : _saveSplitExpense,
                        builder: (context, isActive) => AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeInOut,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: widget.isReadOnly
                                ? colors.hero.withValues(alpha: 0.4)
                                : (isActive ? colors.heroLight : colors.hero),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            "Save",
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w500,
                              fontSize: 13,
                            ),
                          ),
                        ),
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
}
