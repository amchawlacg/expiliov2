import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../constants/app_colors.dart';
import '../constants/avatar_constants.dart';
import '../constants/currency_constants.dart';
import '../database/database_helper.dart';
import '../models/contact.dart';
import '../services/ledger_service.dart';
import '../services/preference_service.dart';
import '../services/sync_service.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/tactile_wrapper.dart';

class EditContactScreen extends StatefulWidget {
  final ContactModel contact;

  const EditContactScreen({super.key, required this.contact});

  @override
  State<EditContactScreen> createState() => _EditContactScreenState();
}

class _EditContactScreenState extends State<EditContactScreen> {
  final TextEditingController _nicknameController = TextEditingController();
  final FocusNode _nameFocusNode = FocusNode();
  final LedgerService _ledgerService = LedgerService();

  late ContactModel _currentContact;
  int? _selectedAvatarId;

  bool _isSaving = false;
  bool _isPickerOpen = false;

  double _currentNetBalance = 0.0;
  String _activeCurrencyCode = "USD";
  String _activeCurrencySymbol = "\$";
  double _activeCurrencyRate = 1.0;
  bool _isSettling = false;

  @override
  void initState() {
    super.initState();
    _currentContact = widget.contact;
    _nicknameController.text = _currentContact.customNickname.isNotEmpty
        ? _currentContact.customNickname
        : _currentContact.displayName;
    _selectedAvatarId = _currentContact.avatarId;
    _loadBalanceAndCurrency();
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    _nameFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadBalanceAndCurrency() async {
    final rawCurrency = await PreferencesService.getBaseCurrency();
    final code = rawCurrency.split(' ').first.trim();
    final defaultSymbol = CurrencyConstants.getSymbol(code);
    final defaultRate = CurrencyConstants.getDefaultExchangeRate(code);

    String resolvedSymbol = defaultSymbol;
    double resolvedRate = defaultRate;

    if (code.isNotEmpty) {
      final db = await DatabaseHelper.instance.database;
      final currencyData = await db.query(
        'currencies',
        where: 'code = ?',
        whereArgs: [code],
        limit: 1,
      );
      if (currencyData.isNotEmpty) {
        resolvedSymbol =
            currencyData.first['symbol'] as String? ?? defaultSymbol;
        resolvedRate =
            (currencyData.first['rate_to_base'] as num?)?.toDouble() ??
            defaultRate;
      }
    }

    final session = await DatabaseHelper.instance.getActiveUserSession();
    final authUid = FirebaseAuth.instance.currentUser?.uid;
    final currentUserId = authUid ?? session?['id'] as String? ?? 'local_user';
    final currentUserName =
        FirebaseAuth.instance.currentUser?.displayName ??
        session?['display_name'] as String? ??
        'You';

    if (_currentContact.id != null) {
      final bal = await _ledgerService.getContactNetBalance(
        contactId: _currentContact.id!,
        currentUserId: currentUserId,
        currentUserName: currentUserName,
      );

      if (mounted) {
        setState(() {
          _activeCurrencyCode = code.isEmpty ? "USD" : code;
          _activeCurrencySymbol = resolvedSymbol;
          _activeCurrencyRate = resolvedRate;
          _currentNetBalance = bal;
        });
      }
    }
  }

  Future<bool> _onWillPop() async {
    final nicknameChanged =
        _nicknameController.text.trim() != _currentContact.customNickname &&
        _nicknameController.text.trim() != _currentContact.displayName;
    final avatarChanged = _selectedAvatarId != _currentContact.avatarId;

    if (!nicknameChanged && !avatarChanged) return true;

    final shouldDiscard = await AppAlertDialog.show(
      context,
      title: "Discard Changes?",
      message:
          "You have unsaved changes. Are you sure you want to exit without saving?",
      confirmText: "Discard",
      cancelText: "Keep Editing",
      isDestructive: true,
    );

    return shouldDiscard ?? false;
  }

  Future<void> _saveContact() async {
    if (_isSaving) return;

    final updatedNickname = _nicknameController.text.trim();

    if (updatedNickname.isEmpty) {
      HapticFeedback.vibrate();
      context.showSnackBar(
        "Please enter a contact name",
        type: SnackBarType.error,
      );
      return;
    }

    final latestContact = _currentContact.id != null
        ? await _ledgerService.getContactById(_currentContact.id!)
        : null;
    if (latestContact == null) {
      if (mounted) {
        context.showSnackBar(
          "You need to connect again to this contact.",
          type: SnackBarType.info,
        );
      }
      return;
    }

    setState(() => _isSaving = true);

    try {
      final updatedContact = latestContact.copyWith(
        customNickname: updatedNickname,
        avatarId: _selectedAvatarId,
        updatedAt: DateTime.now(),
      );

      await _ledgerService.updateContact(updatedContact);
      SyncService().processSyncQueue();

      HapticFeedback.lightImpact();
      if (mounted) {
        context.showSnackBar(
          "Contact updated successfully",
          type: SnackBarType.success,
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        context.showSnackBar(
          "Failed to update contact: $e",
          type: SnackBarType.error,
        );
      }
    }
  }

  Future<void> _handleSettleBalance() async {
    if (_isSettling || _currentContact.id == null) return;

    final double effectiveRate = _activeCurrencyRate > 0
        ? _activeCurrencyRate
        : 1.0;
    final double displayAmount = (_activeCurrencyCode == "USD")
        ? _currentNetBalance.abs()
        : _currentNetBalance.abs() / effectiveRate;

    final absBalStr =
        "$_activeCurrencySymbol${displayAmount.toStringAsFixed(2)}";
    final hasBalance = _currentNetBalance.abs() > 0.009;

    if (!hasBalance) {
      context.showSnackBar(
        "Balance with ${_currentContact.displayName} is already settled.",
        type: SnackBarType.info,
      );
      return;
    }

    final isUserOwed = _currentNetBalance > 0.009;
    final String message = isUserOwed
        ? "Record receipt of $absBalStr from ${_currentContact.displayName} to bring this balance to zero?"
        : "Record a payment of $absBalStr to ${_currentContact.displayName} to bring this balance to zero?";

    final confirmed = await AppAlertDialog.show(
      context,
      title: "Settle Balance?",
      message: message,
      confirmText: "Settle Balance",
      cancelText: "Cancel",
      isDestructive: false,
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isSettling = true);

    try {
      final session = await DatabaseHelper.instance.getActiveUserSession();
      final authUser = FirebaseAuth.instance.currentUser;
      final currentUserId =
          authUser?.uid ?? session?['id'] as String? ?? 'local_user';
      final currentUserName =
          authUser?.displayName ?? session?['display_name'] as String? ?? 'You';

      final settled = await _ledgerService.settleContactBalance(
        contactId: _currentContact.id!,
        currentUserId: currentUserId,
        currentUserName: currentUserName,
        currency: _activeCurrencyCode,
        exchangeRate: _activeCurrencyRate,
      );

      if (!mounted) return;

      if (settled) {
        HapticFeedback.selectionClick();
        context.showSnackBar(
          "Balance with ${_currentContact.displayName} settled!",
          type: SnackBarType.success,
        );
        Navigator.pop(context, true);
      } else {
        context.showSnackBar(
          "Balance is already settled.",
          type: SnackBarType.info,
        );
      }
    } catch (e) {
      debugPrint("Failed to settle contact balance: $e");
      if (mounted) {
        context.showSnackBar(
          "Failed to record settlement: $e",
          type: SnackBarType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSettling = false);
    }
  }

  Future<void> _confirmDeleteContact() async {
    if (_currentContact.id == null) return;

    final hasBalance = _currentNetBalance.abs() > 0.009;
    final warningText = hasBalance
        ? "Warning: You still have an outstanding balance with this contact.\n\nAre you sure you want to delete this contact?"
        : "Are you sure you want to remove this contact from your ledger?";

    final shouldDelete = await AppAlertDialog.show(
      context,
      title: "Delete Contact?",
      message: warningText,
      confirmText: "Delete",
      cancelText: "Cancel",
      isDestructive: true,
    );

    if (shouldDelete == true && mounted) {
      await _ledgerService.deleteContact(_currentContact.id!);
      SyncService().processSyncQueue();

      if (mounted) {
        context.showSnackBar(
          "${_currentContact.displayName} removed",
          type: SnackBarType.info,
        );
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  Widget _buildCardContainer(List<Widget> children) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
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

  Widget _buildInlineAvatarSelector() {
    final colors = context.colors;
    const double tileDiameter = 52.0;
    const double itemSpacing = 10.0;
    const double iconDisplaySize = 38.0;
    const double horizontalPadding = 20.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        const double itemStride = tileDiameter + itemSpacing;

        // Ensure 1-based selected ID (default to avatar 1 if null or 0)
        final currentAvatarId =
            (_selectedAvatarId == null || _selectedAvatarId! < 1)
            ? 1
            : _selectedAvatarId!;

        // Exact content width: left padding + (all tiles) + (all gaps between them) + right padding
        final double totalContentWidth =
            (2 * horizontalPadding) +
            (AvatarConstants.totalIndividualAvatars * tileDiameter) +
            ((AvatarConstants.totalIndividualAvatars - 1) * itemSpacing);

        // Maximum allowable scroll extent
        final double maxScrollExtent =
            (totalContentWidth - constraints.maxWidth).clamp(
              0.0,
              double.infinity,
            );

        // Target offset to center the active avatar
        final int scrollSlot = currentAvatarId - 1;
        final double targetOffset =
            horizontalPadding +
            (scrollSlot * itemStride) +
            (tileDiameter / 2) -
            (constraints.maxWidth / 2);

        // Clamp strictly between 0.0 (left boundary) and maxScrollExtent (right boundary)
        final double initialOffset = targetOffset.clamp(0.0, maxScrollExtent);

        final scrollController = ScrollController(
          initialScrollOffset: initialOffset,
        );

        return Container(
          margin: const EdgeInsets.only(top: 14, bottom: 4),
          height: 60,
          child: ListView.separated(
            controller: scrollController,
            scrollDirection: Axis.horizontal,
            physics: const ClampingScrollPhysics(), // Clamps boundary bouncing
            padding: const EdgeInsets.symmetric(horizontal: horizontalPadding),
            itemCount: AvatarConstants.totalIndividualAvatars,
            separatorBuilder: (_, __) => const SizedBox(width: itemSpacing),
            itemBuilder: (context, index) {
              // Force 1-based numbering: slot 0 becomes Avatar ID 1
              final int avatarId = index + 1;
              final bool isSelected = _selectedAvatarId == avatarId;

              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _selectedAvatarId = avatarId;
                    _isPickerOpen = false;
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: tileDiameter,
                  height: tileDiameter,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.cardLight,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected
                          ? colors.hero
                          : colors.cardLight.withValues(alpha: 0.8),
                      width: isSelected ? 2.5 : 1.0,
                    ),
                  ),
                  child: SizedBox(
                    width: iconDisplaySize,
                    height: iconDisplaySize,
                    child: AppAvatar(
                      avatarIndex: avatarId,
                      fallbackName: _currentContact.displayName,
                      size: iconDisplaySize,
                      isGroup: false,
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _handleClearContactData() async {
    if (_currentContact.id == null) return;

    // 1. Enforce zero-balance requirement
    final hasBalance = _currentNetBalance.abs() > 0.009;
    if (hasBalance) {
      HapticFeedback.vibrate();
      context.showSnackBar(
        "Please settle your balance before clearing data.",
        type: SnackBarType.error,
      );
      return;
    }

    // 2. Destructive confirmation dialog
    final confirmed = await AppAlertDialog.show(
      context,
      title: "Clear Contact Data?",
      message:
          "This will clear all past transaction history with ${_currentContact.displayName} on this device. Future transactions will start fresh.",
      confirmText: "Clear Data",
      cancelText: "Cancel",
      isDestructive: true,
    );

    if (confirmed != true || !mounted) return;

    try {
      await _ledgerService.clearContactHistory(contactId: _currentContact.id!);

      if (mounted) {
        HapticFeedback.selectionClick();
        context.showSnackBar(
          "Transaction history cleared for ${_currentContact.displayName}",
          type: SnackBarType.success,
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      debugPrint("Error clearing contact data: $e");
      if (mounted) {
        context.showSnackBar(
          "Failed to clear data: $e",
          type: SnackBarType.error,
        );
      }
    }
  }

  Widget _buildSettlementSection() {
    final colors = context.colors;

    final hasBalance = _currentNetBalance.abs() > 0.009;
    final double effectiveRate = _activeCurrencyRate > 0
        ? _activeCurrencyRate
        : 1.0;
    final double displayAmount = (_activeCurrencyCode == "USD")
        ? _currentNetBalance.abs()
        : _currentNetBalance.abs() / effectiveRate;
    final absBalStr =
        "$_activeCurrencySymbol${displayAmount.toStringAsFixed(2)}";

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 20, bottom: 8),
          child: Text(
            "SETTLEMENT & ARCHIVE",
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),
        ),
        _buildCardContainer([
          // 1. Settle Balance Tile
          TactileWrapper(
            enableHaptics: true,
            onTap: _isSettling ? null : _handleSettleBalance,
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              decoration: BoxDecoration(
                color: isActive && !_isSettling
                    ? colors.cardLight.withValues(alpha: 0.5)
                    : colors.cardLight.withValues(alpha: 0.0),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  SvgPicture.asset(
                    'assets/icons/addtransaction/user_add.svg',
                    width: 20,
                    height: 20,
                    colorFilter: ColorFilter.mode(
                      colors.textPrimary,
                      BlendMode.srcIn,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Settle Balance",
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hasBalance
                              ? "Record payment of $absBalStr to bring balance to 0.00"
                              : "Balance is already settled",
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                ],
              ),
            ),
          ),

          _buildDivider(),

          // 2. Clear Data Tile
          TactileWrapper(
            enableHaptics: true,
            onTap: _handleClearContactData,
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              decoration: BoxDecoration(
                color: isActive
                    ? colors.cardLight.withValues(alpha: 0.5)
                    : colors.cardLight.withValues(alpha: 0.0),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  SvgPicture.asset(
                    'assets/icons/addtransaction/clear.svg',
                    width: 20,
                    height: 20,
                    colorFilter: ColorFilter.mode(
                      colors.textPrimary,
                      BlendMode.srcIn,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Clear Data",
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Wipe all shared transaction history with this contact",
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool canSubmit = _nicknameController.text.trim().isNotEmpty;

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
            padding: const EdgeInsets.only(top: 14, bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Stack: Back (left), Trash (right), Centered Avatar & Input
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.topCenter,
                    children: [
                      // Centered content: Avatar -> Inline Slider (when open) -> Name Input
                      Padding(
                        padding: const EdgeInsets.only(top: 6.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _isPickerOpen = !_isPickerOpen);
                              },
                              child: Stack(
                                children: [
                                  Container(
                                    width: 84,
                                    height: 84,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: colors.cardLight,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: _isPickerOpen
                                            ? colors.hero
                                            : colors.cardLight.withValues(
                                                alpha: 0.8,
                                              ),
                                        width: _isPickerOpen ? 2.5 : 1.5,
                                      ),
                                    ),
                                    child: SizedBox(
                                      width: 62,
                                      height: 62,
                                      child: AppAvatar(
                                        avatarIndex: _selectedAvatarId,
                                        fallbackName:
                                            _nicknameController.text
                                                .trim()
                                                .isNotEmpty
                                            ? _nicknameController.text.trim()
                                            : _currentContact.displayName,
                                        size: 62,
                                        isGroup: false,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    bottom: 0,
                                    right: 0,
                                    child: Container(
                                      width: 26,
                                      height: 26,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: colors.hero,
                                        shape: BoxShape.circle,
                                      ),
                                      child: _isPickerOpen
                                          ? const Icon(
                                              Icons.close_rounded,
                                              size: 13,
                                              color: Colors.white,
                                            )
                                          : SvgPicture.asset(
                                              'assets/icons/components/edit.svg',
                                              width: 13,
                                              height: 13,
                                              colorFilter:
                                                  const ColorFilter.mode(
                                                Colors.white,
                                                BlendMode.srcIn,
                                              ),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Inline Avatar Slider expands directly below avatar
                            AnimatedSize(
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeInOut,
                              child: _isPickerOpen
                                  ? _buildInlineAvatarSelector()
                                  : const SizedBox.shrink(),
                            ),

                            const SizedBox(height: 12),

                            // Centered Contact Name Field
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              child: TextField(
                                controller: _nicknameController,
                                focusNode: _nameFocusNode,
                                textAlign: TextAlign.center,
                                textCapitalization: TextCapitalization.words,
                                onChanged: (_) => setState(() {}),
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w500,
                                ),
                                decoration: InputDecoration(
                                  hintText: "Contact Name",
                                  hintStyle: TextStyle(
                                    color: colors.textSecondary.withValues(
                                      alpha: 0.5,
                                    ),
                                    fontSize: 18,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Navigation Bar Buttons positioned at top of Stack
                      SizedBox(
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
                            TactileWrapper(
                              enableHaptics: true,
                              onTap: _confirmDeleteContact,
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
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 2. Settlement Section
                _buildSettlementSection(),

                // 3. Action Save Pill Button (100x38 centered)
                Padding(
                  padding: const EdgeInsets.only(top: 24, bottom: 20),
                  child: Center(
                    child: SizedBox(
                      width: 100,
                      height: 38,
                      child: TactileWrapper(
                        enableHaptics: canSubmit && !_isSaving,
                        onTap: canSubmit && !_isSaving ? _saveContact : null,
                        builder: (context, isActive) => AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeInOut,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: !canSubmit || _isSaving
                                ? colors.cardLight
                                : (isActive ? colors.heroLight : colors.hero),
                            borderRadius: BorderRadius.circular(999),
                            border: !canSubmit || _isSaving
                                ? Border.all(
                                    color: colors.cardLight,
                                    width: 1.0,
                                  )
                                : null,
                          ),
                          child: _isSaving
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  "Save",
                                  style: TextStyle(
                                    color: !canSubmit || _isSaving
                                        ? colors.textPrimary
                                        : Colors.white,
                                    fontWeight: FontWeight.w600,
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
