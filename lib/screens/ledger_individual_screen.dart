import 'dart:async' show unawaited;

import 'package:expilio_v2/services/ledger_chat_service.dart';
import 'package:expilio_v2/widgets/chat_input_bar.dart';
import 'package:expilio_v2/widgets/tactile_wrapper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../constants/app_colors.dart';
import '../constants/avatar_constants.dart'; // <-- ADD THIS
import '../database/database_helper.dart';
import '../models/shared_transaction.dart';
import '../services/ledger_service.dart';
import '../widgets/app_alert_dialog.dart';
import 'add_edit_split_expense_screen.dart';

import '../widgets/shared_transaction_tile.dart';
import '../services/preference_service.dart';
import '../constants/currency_constants.dart';

import 'package:firebase_auth/firebase_auth.dart';
import '../screens/edit_contact_screen.dart';
import '../services/sync_service.dart';

import '../services/ai_credit_service.dart';
import '../widgets/app_snackbar.dart';

class SharedLedgerTransaction {
  final String id;
  final String title;
  final String dateString;
  final String paidBy;
  final String splitDetail;
  final double amount;
  final bool isSettlement;

  const SharedLedgerTransaction({
    required this.id,
    required this.title,
    required this.dateString,
    required this.paidBy,
    required this.splitDetail,
    required this.amount,
    this.isSettlement = false,
  });
}

class IndividualLedgerDetailScreen extends StatefulWidget {
  final String contactId;
  final String contactName;
  final String currentUserName;
  final int? avatarId; // <-- ADD THIS

  const IndividualLedgerDetailScreen({
    super.key,
    required this.contactId,
    required this.contactName,
    required this.currentUserName,
    this.avatarId, // <-- ADD THIS
  });

  @override
  State<IndividualLedgerDetailScreen> createState() =>
      _IndividualLedgerDetailScreenState();
}

class _IndividualLedgerDetailScreenState
    extends State<IndividualLedgerDetailScreen> {
  String _activeCurrencyCode = "USD";
  String _activeCurrencySymbol = "\$";
  double _activeCurrencyRate = 1.0;
  bool _isSending = false;

  final LedgerChatService _ledgerChatService =
      LedgerChatService(); // 👈 Add ledger service

  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();

  final LedgerService _ledgerService = LedgerService();

  // --- Add these lines ---
  final GlobalKey _dockKey = GlobalKey();
  double _dockHeight = 56.0;

  void _updateDockHeight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final renderBox =
          _dockKey.currentContext?.findRenderObject() as RenderBox?;
      if (renderBox != null && renderBox.hasSize) {
        final newHeight = renderBox.size.height;
        if (newHeight > 0 && (newHeight - _dockHeight).abs() > 0.5 && mounted) {
          setState(() {
            _dockHeight = newHeight;
          });
        }
      }
    });
  }

  bool _isLoading = true;
  String _currentUserId = '';
  List<SharedTransactionModel> _allTransactions = [];
  double _netBalance = 0.0;
  bool _hasMarkedInitialSeen = false;

  String _currentContactName = "";
  int? _currentAvatarId;
  bool _isContactDisconnected = false;

  void _handleDataChanged() {
    if (!mounted) return;
    unawaited(_loadTransactions());
  }

  @override
  void initState() {
    super.initState();
    _currentContactName = widget.contactName;
    _currentAvatarId = widget.avatarId; // <-- Initializes avatar immediately
    SyncService.onDataChanged.addListener(_handleDataChanged);
    _loadCurrency();
    _loadTransactions();
  }

  Future<void> _loadCurrency() async {
    final rawCurrency = await PreferencesService.getBaseCurrency();
    final code = rawCurrency.split(' ').first.trim();
    if (code.isEmpty) return;

    final defaultSymbol = CurrencyConstants.getSymbol(code);
    final defaultRate = CurrencyConstants.getDefaultExchangeRate(code);

    final db = await DatabaseHelper.instance.database;
    final currencyData = await db.query(
      'currencies',
      where: 'code = ?',
      whereArgs: [code],
      limit: 1,
    );

    if (!mounted) return;
    if (currencyData.isNotEmpty) {
      setState(() {
        _activeCurrencyCode = code;
        _activeCurrencySymbol =
            currencyData.first['symbol'] as String? ?? defaultSymbol;
        _activeCurrencyRate =
            (currencyData.first['rate_to_base'] as num?)?.toDouble() ??
            defaultRate;
      });
    } else {
      setState(() {
        _activeCurrencyCode = code;
        _activeCurrencySymbol = defaultSymbol;
        _activeCurrencyRate = defaultRate;
      });
    }
  }

  Future<void> _loadTransactions() async {
    setState(() => _isLoading = true);

    final session = await DatabaseHelper.instance.getActiveUserSession();
    final authUid = FirebaseAuth.instance.currentUser?.uid;
    _currentUserId = authUid ?? session?['id'] as String? ?? 'local_user';

    // Fetch latest contact details (name & avatar); null means contact was removed/disconnected
    final contact = await _ledgerService.getContactById(widget.contactId);
    if (mounted) {
      setState(() {
        if (contact != null) {
          _currentContactName = contact.displayName;
          _currentAvatarId = contact.avatarId;
        }
        _isContactDisconnected = contact == null;
      });
    }

    final txs = await _ledgerService.getTransactionsForContact(
      widget.contactId,
    );

    final balance = await _ledgerService.getContactNetBalance(
      contactId: widget.contactId,
      currentUserId: _currentUserId,
      currentUserName:
          widget.currentUserName, // 👈 Passes current user name as fallback
    );

    if (!mounted) return;
    setState(() {
      _allTransactions = txs;
      _netBalance = balance;
      _isLoading = false;
    });

    if (!_hasMarkedInitialSeen) {
      _hasMarkedInitialSeen = true;
      unawaited(_markContactSeen(txs));
    }
  }

  Future<void> _markContactSeen(List<SharedTransactionModel> txs) async {
    if (widget.contactId.isEmpty) return;

    DateTime latestSeen = DateTime.now().toUtc();
    for (final tx in txs) {
      for (final candidate in [tx.updatedAt, tx.createdAt, tx.date]) {
        if (candidate.isAfter(latestSeen)) {
          latestSeen = candidate;
        }
      }
    }

    final contact = await _ledgerService.getContactById(widget.contactId);
    final prevSeen = contact?.lastSeenAt;
    if (prevSeen != null && !latestSeen.isAfter(prevSeen)) {
      return;
    }

    await DatabaseHelper.instance.updateContactLastSeenAt(
      contactId: widget.contactId,
      lastSeenAt: latestSeen,
    );
    unawaited(SyncService().processSyncQueue());
  }

  @override
  void dispose() {
    SyncService.onDataChanged.removeListener(_handleDataChanged);
    _inputController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  List<SharedTransactionModel> get _filteredTransactions => _allTransactions;

  Widget _buildTransactionTile(SharedTransactionModel item) {
    return SharedTransactionTile(
      item: item,
      currentUserId: _currentUserId,
      currentUserName: widget.currentUserName,
      contactName: widget.contactName,
      baseCurrency: _activeCurrencyCode, // Added
      currencyRate: _activeCurrencyRate, // Added
      onTap: () async {
        HapticFeedback.lightImpact();
        final updated = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => AddEditSplitExpenseScreen(
              expenseId: item.id,
              contactId: widget.contactId,
              initialPayerName: item.paidByName,
              groupMemberNames: [widget.currentUserName, widget.contactName],
              isReadOnly: _isContactDisconnected,
            ),
          ),
        );

        if (updated == true && mounted) {
          _loadTransactions();
        }
      },
    );
  }

  Widget _buildNetBalanceBanner() {
    final colors = context.colors;

    // Convert USD base net balance to the user's active viewing currency
    final convertedBalance = _activeCurrencyRate > 0
        ? _netBalance / _activeCurrencyRate
        : _netBalance;

    // Hide completely if account is settled
    if (convertedBalance.abs() <= 0.009) {
      return const SizedBox.shrink();
    }

    final isPositive = convertedBalance > 0.009;
    final absBalance = convertedBalance.abs().toStringAsFixed(2);
    final absBalanceStr = "$_activeCurrencySymbol$absBalance";
    final balanceText = _isContactDisconnected
        ? (isPositive ? "You were owed " : "You had owed ")
        : (isPositive
              ? "$_currentContactName owes you "
              : "You owe $_currentContactName ");
    final balanceColor = isPositive ? colors.income : colors.expense;

    Future<void> openSettlementDialog() async {
      if (_isContactDisconnected) return;

      final String message = isPositive
          ? "Record receipt of $absBalanceStr from $_currentContactName to bring this balance to zero?"
          : "Record a payment of $absBalanceStr to $_currentContactName to bring this balance to zero?";

      final confirmed = await AppAlertDialog.show(
        context,
        title: "Settle Balance?",
        message: message,
        confirmText: "Settle Balance",
        cancelText: "Cancel",
        isDestructive: false,
      );

      if (confirmed != true || !mounted) return;

      try {
        final settled = await _ledgerService.settleContactBalance(
          contactId: widget.contactId,
          currentUserId: _currentUserId,
          currentUserName: widget.currentUserName,
          currency: _activeCurrencyCode,
          exchangeRate: _activeCurrencyRate,
        );

        if (!mounted) return;

        if (settled) {
          SyncService().processSyncQueue();
          HapticFeedback.selectionClick();
          context.showSnackBar(
            "Balance with $_currentContactName settled!",
            type: SnackBarType.success,
          );
          await _loadTransactions();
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
      }
    }

    return TactileWrapper(
      enableHaptics: !_isContactDisconnected,
      onTap: _isContactDisconnected ? null : openSettlementDialog,
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: EdgeInsets.only(
          left: 14,
          right: _isContactDisconnected ? 14 : 6,
          top: 6,
          bottom: 6,
        ),
        decoration: BoxDecoration(
          color: isActive && !_isContactDisconnected
              ? colors.secondaryLight
              : colors.card,
          borderRadius: BorderRadius.circular(999), // Clean pill shape
          border: Border.all(
            color: isActive && !_isContactDisconnected
                ? colors.secondaryLight
                : colors.cardLight.withValues(alpha: 0.8),
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RichText(
              overflow: TextOverflow.ellipsis,
              text: TextSpan(
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                children: [
                  TextSpan(text: balanceText),
                  TextSpan(
                    text: absBalanceStr,
                    style: TextStyle(
                      color: balanceColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            if (!_isContactDisconnected) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                ),
                child: SvgPicture.asset(
                  'assets/icons/components/settle.svg',
                  width: 16,
                  height: 16,
                  colorFilter: ColorFilter.mode(balanceColor, BlendMode.srcIn),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
  
  Widget _buildDisconnectedBanner() {
    final colors = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: colors.cardLight.withValues(alpha: 0.9),
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.link_off_rounded,
            size: 18,
            color: colors.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              "Connect again in order to send new transactions",
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloatingActionButton() {
    final colors = context.colors;
    final bool isDisabled = _isContactDisconnected;

    return TactileWrapper(
      enableHaptics: !isDisabled,
      onTap: isDisabled
          ? null
          : () async {
        final updated = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => AddEditSplitExpenseScreen(
              contactId:
                  widget.contactId, // or widget.groupId in GroupDetailScreen
              initialPayerName: widget.currentUserName,
              groupMemberNames: [widget.currentUserName, widget.contactName],
            ),
          ),
        );

        if (updated == true && mounted) {
          _loadTransactions(); // or _initData() in GroupDetailScreen
        }
      },
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isActive ? colors.heroLight : colors.hero,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: SvgPicture.asset(
          'assets/icons/components/add.svg',
          width: 32,
          height: 32,
          colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
        ),
      ),
    );
  }

Widget _buildFloatingInputDock() {
    return IgnorePointer(
      ignoring: _isContactDisconnected,
      child: Opacity(
        opacity: _isContactDisconnected ? 0.5 : 1.0,
        child: ChatInputBar(
          controller: _inputController,
          focusNode: _inputFocusNode,
          isSending: _isSending || _isContactDisconnected,
          hintText: _isContactDisconnected
              ? 'Connect again in order to send new transactions'
              : 'Ask or log: "$_currentContactName paid 20 for coffee"',
          onSend: (text, attachment) async {
            if (_isContactDisconnected) return;
            setState(() => _isSending = true);

            try {
              final result = await _ledgerChatService.sendMessage(
                text,
                contextType: 'individual',
                contextId: widget.contactId,
                attachment: attachment,
              );

              if (!mounted) return;

              // If Gemini generated a draft, launch your existing AddEditSplitExpenseScreen with the draft
              if (result?.draftSharedTransaction != null) {
                final updated = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AddEditSplitExpenseScreen(
                      contactId: widget.contactId,
                      initialPayerName:
                          result!.draftSharedTransaction!.paidByName,
                      groupMemberNames: [
                        widget.currentUserName,
                        widget.contactName,
                      ],
                      draftTransaction:
                          result.draftSharedTransaction, // 👈 Pre-fills the screen
                    ),
                  ),
                );

                if (updated == true && mounted) {
                  await _loadTransactions();
                }
              }
            } on InsufficientAiCreditsException catch (e) {
              if (mounted) {
                context.showSnackBar(
                  e.message,
                  type: SnackBarType.error,
                );
              }
            } catch (e) {
              debugPrint("Error sending ledger chat message: $e");
            } finally {
              if (mounted) {
                setState(() => _isSending = false);
              }
            }
          },
        ),
      ),
    );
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

  Widget _buildFullWidthDivider() {
    return Divider(
      height: 1,
      thickness: 1,
      color: context.colors.cardLight.withValues(alpha: 0.6),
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

  /*Future<void> _showSettlementSheet({
    required BuildContext context,
    required String title,
    required String description,
    required String payerName,
    required String recipientName,
    required String formattedAmount,
    required bool canSettle,
    required VoidCallback onConfirmSettlement,
  }) {
    final colors = context.colors;

    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      isScrollControlled: true,
      builder: (modalCtx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 20,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: colors.cardLight.withValues(alpha: 0.8),
                  width: 1.0,
                ),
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
                        color: colors.textSecondary.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    description,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (canSettle) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TactileWrapper(
                          onTap: () => Navigator.pop(modalCtx),
                          builder: (context, isActive) => AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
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
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TactileWrapper(
                          enableHaptics: true,
                          onTap: () {
                            Navigator.pop(modalCtx);
                            onConfirmSettlement();
                          },
                          builder: (context, isActive) => AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? colors.heroBackground//it waas heroshadow
                                  : colors.heroBackground.withValues(alpha: 0),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              "Record Payment",
                              style: TextStyle(
                                color: colors.hero,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

*/
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final items = _filteredTransactions;

    // Derived dynamic clearances based on measured dock height
    final double effectiveDockHeight = _isContactDisconnected ? 0.0 : _dockHeight;
    final double bottomScrollClearance = effectiveDockHeight + 84.0;
    final double floatingControlsBottom = effectiveDockHeight + 12.0;
    final double scrimHeight = effectiveDockHeight + 64.0;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 14),

            // Top Header Row
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                height: 38,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // 1. Back Button (Left)
                    TactileWrapper(
                      onTap: () => Navigator.pop(context),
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

                    // 2. Contact Avatar & Name (Center)
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: colors.cardLight,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.cardLight.withValues(alpha: 0.8),
                                width: 1.0,
                              ),
                            ),
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: AppAvatar(
                                avatarIndex: _currentAvatarId,
                                fallbackName: _currentContactName,
                                size: 24,
                                isGroup: false,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              _currentContactName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 3. Info / Edit Contact Button (Right)
                    Opacity(
                      opacity: _isContactDisconnected ? 0.35 : 1.0,
                      child: TactileWrapper(
                        enableHaptics: !_isContactDisconnected,
                        onTap: _isContactDisconnected
                            ? null
                            : () async {
                                final contact = await _ledgerService
                                    .getContactById(widget.contactId);
                                if (contact != null && mounted) {
                                  final updated = await Navigator.push<bool>(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          EditContactScreen(contact: contact),
                                    ),
                                  );

                                  if (updated == true && mounted) {
                                    _loadTransactions();
                                  }
                                }
                              },
                        builder: (context, isActive) => AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: isActive && !_isContactDisconnected
                                ? colors.cardLight
                                : colors.cardLight.withValues(alpha: 0),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: SvgPicture.asset(
                            'assets/icons/components/info.svg',
                            width: 20,
                            height: 20,
                            colorFilter: ColorFilter.mode(
                              colors.textPrimary,
                              BlendMode.srcIn,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 14),
            _buildFullWidthDivider(),

            if (_isContactDisconnected) _buildDisconnectedBanner(),

            // Transactions List, Overlaid Actions, and Floating Chat Dock
            Expanded(
              child: Stack(
                children: [
                  // Full-Height Scrollable List (Extends behind input bar with dynamic clearance)
                  Positioned.fill(
                    child: _isLoading
                        ? const Center(child: CircularProgressIndicator())
                        : items.isEmpty
                        ? Center(
                            child: Text(
                              "No shared transactions",
                              style: TextStyle(color: colors.textSecondary),
                            ),
                          )
                        : ListView.builder(
                            physics: const ClampingScrollPhysics(),
                            padding: EdgeInsets.only(
                              top: 8,
                              bottom: bottomScrollClearance,
                            ),
                            itemCount: items.length,
                            itemBuilder: (context, index) {
                              return _buildTransactionTile(items[index]);
                            },
                          ),
                  ),

                  // Bottom Gradient Scrim (Expands dynamically to match dock height)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: scrimHeight,
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              colors.background.withValues(alpha: 0.0),
                              colors.background.withValues(alpha: 0.65),
                              colors.background,
                            ],
                            stops: const [0.0, 0.45, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Floating Action Row (Net Banner & FAB) - Smoothly animates up as dock expands
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    left: 16,
                    right: 16,
                    bottom: floatingControlsBottom,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _buildNetBalanceBanner(),
                        const Spacer(),
                        _buildFloatingActionButton(),
                      ],
                    ),
                  ),

                  // Floating Bottom Input Dock with Size Notification & GlobalKey
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: NotificationListener<SizeChangedLayoutNotification>(
                      onNotification: (_) {
                        _updateDockHeight();
                        return true;
                      },
                      child: SizeChangedLayoutNotifier(
                        child: Container(
                          key: _dockKey,
                          child: Builder(
                            builder: (context) {
                              _updateDockHeight();
                              return _buildFloatingInputDock();
                            },
                          ),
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
    );
  }
}
