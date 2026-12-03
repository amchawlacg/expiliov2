import 'package:expilio_v2/models/group_member_model.dart';
import 'package:expilio_v2/screens/edit_group_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../constants/app_colors.dart';
import '../constants/avatar_constants.dart'; // <-- ADD THIS
import '../constants/currency_constants.dart';
import '../database/database_helper.dart';
import '../models/group.dart';
import '../models/shared_transaction.dart';
import '../services/ledger_service.dart';
import '../services/preference_service.dart';
import '../widgets/app_alert_dialog.dart';
import 'add_edit_split_expense_screen.dart';

import '../models/contact.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/shared_transaction_tile.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/ledger_chat_service.dart';
import '../widgets/chat_input_bar.dart';
import '../widgets/tactile_wrapper.dart';

import '../services/ai_credit_service.dart';

class GroupMemberBalance {
  final String userId;
  final String name;
  final double baseBalance; // In USD anchor

  const GroupMemberBalance({
    required this.userId,
    required this.name,
    required this.baseBalance,
  });
}

class GroupDetailScreen extends StatefulWidget {
  final String groupId;
  final String groupTitle;
  final int badgeEmojiIndex;

  const GroupDetailScreen({
    super.key,
    required this.groupId,
    this.groupTitle = "Group",
    this.badgeEmojiIndex = 0,
  });

  @override
  State<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends State<GroupDetailScreen> {
  int _selectedFilterIndex = 0;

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
  String _currentUserName = 'You';

  String _activeCurrencyCode = "USD";
  String _activeCurrencySymbol = "\$";
  double _activeCurrencyRate = 1.0;

  String _currentGroupTitle = "Group";
  int _currentBadgeIndex = 0;

  bool _isSending = false; // 👈 Track sending state
  final LedgerChatService _ledgerChatService =
      LedgerChatService(); // 👈 Add LedgerChatService

  List<String> _filterTabs = ["All", "Balances"];
  List<GroupMemberModel> _members = [];
  List<SharedTransactionModel> _expenses = [];
  List<GroupMemberBalance> _memberBalances = [];
  double _netPositionBase = 0.0; // In USD anchor

  @override
  void initState() {
    super.initState();
    _currentGroupTitle = widget.groupTitle;
    _currentBadgeIndex = widget.badgeEmojiIndex;
    _initData();
  }

  Future<void> _initData() async {
    await _loadCurrency();
    await _loadGroupData();
    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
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
      _activeCurrencyCode = code;
      _activeCurrencySymbol =
          currencyData.first['symbol'] as String? ?? defaultSymbol;
      _activeCurrencyRate =
          (currencyData.first['rate_to_base'] as num?)?.toDouble() ??
          defaultRate;
    } else {
      _activeCurrencyCode = code;
      _activeCurrencySymbol = defaultSymbol;
      _activeCurrencyRate = defaultRate;
    }
  }

  Future<void> _loadGroupData() async {
    final session = await DatabaseHelper.instance.getActiveUserSession();
    final authUid = FirebaseAuth.instance.currentUser?.uid;
    _currentUserId = authUid ?? session?['id'] as String? ?? 'local_user';
    _currentUserName =
        FirebaseAuth.instance.currentUser?.displayName ??
        session?['display_name'] as String? ??
        'You';

    // Fetch latest group details (title & avatar index)
    final group = await _ledgerService.getGroupById(widget.groupId);
    if (group != null && mounted) {
      setState(() {
        _currentGroupTitle = group.title;
        _currentBadgeIndex = group.badgeEmojiIndex;
      });
    }

    // 1. Fetch group members
    final members = await DatabaseHelper.instance.getGroupMembers(
      widget.groupId,
    );
    _members = members;

    // 2. Build filter tabs
    final tabs = ["All", "Balances"];
    for (var m in members) {
      final isSelf =
          m.userId == _currentUserId ||
          m.displayName.trim().toLowerCase() ==
              _currentUserName.trim().toLowerCase();
      tabs.add(isSelf ? "You" : m.displayName);
    }
    _filterTabs = tabs;

    // 3. Fetch shared transactions for this group
    final txs = await _ledgerService.getTransactionsForGroupForUser(
  groupId: widget.groupId,
  currentUserId: _currentUserId,
);
    _expenses = txs;

    // 4. Calculate member balances dynamically in base USD
    final int memberCount = members.isEmpty ? 1 : members.length;
    final Map<String, double> balancesMap = {};
    for (var m in members) {
      balancesMap[m.userId] = 0.0;
    }

    for (final tx in txs) {
      final double totalBase = tx.baseAmount;

      // Match payer by either userId or displayName
      final payerMember = members.firstWhere(
        (m) =>
            m.userId == tx.paidByUserId ||
            m.displayName.trim().toLowerCase() ==
                tx.paidByName.trim().toLowerCase(),
        orElse: () => GroupMemberModel(
          groupId: widget.groupId,
          userId: tx.paidByUserId,
          displayName: tx.paidByName,
          joinedAt: DateTime.now(),
        ),
      );

      final resolvedPayerId = payerMember.userId;

      if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
        // Custom Split / Settlement: Allocate exactly as specified in splitDetails
        for (final entry in tx.splitDetails!.entries) {
          final recipientIdOrName = entry.key;
          final double allocatedAmount = entry.value;

          // Convert allocated amount to base USD
          final double shareBase = (tx.totalAmount > 0)
              ? (allocatedAmount / tx.totalAmount) * totalBase
              : allocatedAmount;

          // Resolve recipient member ID
          final recipientMember = members.firstWhere(
            (m) =>
                m.userId == recipientIdOrName ||
                m.displayName.trim().toLowerCase() ==
                    recipientIdOrName.trim().toLowerCase(),
            orElse: () => GroupMemberModel(
              groupId: widget.groupId,
              userId: recipientIdOrName,
              displayName: recipientIdOrName,
              joinedAt: DateTime.now(),
            ),
          );

          final resolvedRecipientId = recipientMember.userId;

          // Payer is credited; recipient debited
          balancesMap[resolvedPayerId] =
              (balancesMap[resolvedPayerId] ?? 0.0) + shareBase;
          balancesMap[resolvedRecipientId] =
              (balancesMap[resolvedRecipientId] ?? 0.0) - shareBase;
        }
      } else {
        // Fallback: Equal split
        final splitShare = totalBase / memberCount;

        balancesMap[resolvedPayerId] =
            (balancesMap[resolvedPayerId] ?? 0.0) + (totalBase - splitShare);

        for (var m in members) {
          if (m.userId != resolvedPayerId) {
            balancesMap[m.userId] = (balancesMap[m.userId] ?? 0.0) - splitShare;
          }
        }
      }
    }

    _memberBalances = members.map((m) {
      return GroupMemberBalance(
        userId: m.userId,
        name:
            (m.userId == _currentUserId ||
                m.displayName.trim().toLowerCase() ==
                    _currentUserName.trim().toLowerCase())
            ? "${m.displayName} (You)"
            : m.displayName,
        baseBalance: balancesMap[m.userId] ?? 0.0,
      );
    }).toList();

    // 5. User's overall net position in base USD (match by currentUserId or by 'You' member)
    final selfMember = members.firstWhere(
      (m) =>
          m.userId == _currentUserId ||
          m.displayName.trim().toLowerCase() == 'you' ||
          m.displayName.trim().toLowerCase() ==
              _currentUserName.trim().toLowerCase(),
      orElse: () => GroupMemberModel(
        groupId: widget.groupId,
        userId: _currentUserId,
        displayName: _currentUserName,
        joinedAt: DateTime.now(),
      ),
    );
    _netPositionBase =
        balancesMap[selfMember.userId] ?? balancesMap[_currentUserId] ?? 0.0;
  }

  @override
  void dispose() {
    _inputController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  List<SharedTransactionModel> get _filteredTransactions {
    if (_selectedFilterIndex == 0 || _selectedFilterIndex == 1) {
      return _expenses;
    }
    // _filterTabs is ["All", "Balances", ..._members]
    final memberIndex = _selectedFilterIndex - 2;
    if (memberIndex < 0 || memberIndex >= _members.length) {
      return _expenses;
    }

    final selectedMember = _members[memberIndex];
    final isSelf =
        selectedMember.userId == _currentUserId ||
        selectedMember.displayName.trim().toLowerCase() ==
            _currentUserName.trim().toLowerCase();

    return _expenses.where((e) {
      if (isSelf) {
        return e.paidByUserId == _currentUserId ||
            e.paidByName.trim().toLowerCase() ==
                _currentUserName.trim().toLowerCase();
      }
      return e.paidByUserId == selectedMember.userId ||
          e.paidByName.trim().toLowerCase() ==
              selectedMember.displayName.trim().toLowerCase();
    }).toList();
  }

  double _convertBase(double baseAmount) {
    return _activeCurrencyRate > 0
        ? baseAmount / _activeCurrencyRate
        : baseAmount;
  }

  Widget _buildFilterBar() {
    final colors = context.colors;

    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _filterTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final tabName = _filterTabs[index];
          final isSelected = _selectedFilterIndex == index;

          return TactileWrapper(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _selectedFilterIndex = index);
            },
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSelected
                    ? colors.hero
                    : (isActive ? colors.secondaryLight : colors.card),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isSelected
                      ? colors.hero
                      : colors.cardLight.withValues(alpha: 0.8),
                  width: 1.0,
                ),
              ),
              child: Text(
                tabName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? Colors.white : colors.textPrimary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBalanceBreakdown() {
    final colors = context.colors;

    return Column(
      children: [
        ListView.builder(
          physics: const NeverScrollableScrollPhysics(),
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          itemCount: _memberBalances.length,
          itemBuilder: (context, index) {
            final member = _memberBalances[index];
            final convertedBalance = _convertBase(member.baseBalance);
            final isPositive = convertedBalance > 0.009;
            final isZero = convertedBalance.abs() <= 0.009;

            // Check if current logged-in user is this member
            final isSelf =
                member.userId == _currentUserId ||
                member.name.toLowerCase().contains("(you)");

            final absAmountStr =
                "$_activeCurrencySymbol${convertedBalance.abs().toStringAsFixed(2)}";

            void triggerMemberSettlement() {
              final payerId = isPositive ? _currentUserId : member.userId;
              final payerName = isPositive ? _currentUserName : member.name;
              final recipientId = isPositive ? member.userId : _currentUserId;
              final recipientName = isPositive ? member.name : _currentUserName;

              _showSettlementSheet(
                context: context,
                title: "Settle Member Balance",
                description:
                    "Record a direct settlement between $payerName and $recipientName in $_currentGroupTitle.",
                items: [
                  SettlementTransferItem(
                    from: payerName,
                    to: recipientName,
                    amount: absAmountStr,
                  ),
                ],
                canSettle: true,
                onConfirmSettlement: () async {
                  try {
                    await _ledgerService.recordSettlement(
                      groupId: widget.groupId,
                      payerId: payerId,
                      payerName: payerName,
                      recipientId: recipientId,
                      amount: convertedBalance.abs(),
                      currency: _activeCurrencyCode,
                      exchangeRate: _activeCurrencyRate,
                    );

                    HapticFeedback.selectionClick();
                    if (mounted) {
                      await _initData();
                    }
                  } catch (e) {
                    debugPrint("Error settling group balance: $e");
                  }
                },
              );
            }

            final canSettleMember = !isZero && !isSelf;

            return TactileWrapper(
              enableHaptics: canSettleMember,
              onTap: canSettleMember ? triggerMemberSettlement : null,
              builder: (context, isActive) => AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: double.infinity,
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
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Member avatar & name
                    Row(
                      children: [
                        AppAvatar(
                          avatarIndex: null,
                          fallbackName: member.name,
                          size: 36,
                          isGroup: false,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          member.name,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),

                    // Balance value, status label, and settle button
                    Row(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              isZero
                                  ? "$_activeCurrencySymbol 0.00"
                                  : "${isPositive ? '+' : '-'}$absAmountStr",
                              style: TextStyle(
                                color: isZero
                                    ? colors.textSecondary
                                    : (isPositive
                                          ? colors.income
                                          : colors.expense),
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isZero
                                  ? "Settled"
                                  : (isPositive ? "gets back" : "owes"),
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),

                        // Settle icon button for unsettled non-self members
                        if (canSettleMember) ...[
                          const SizedBox(width: 10),
                          TactileWrapper(
                            enableHaptics: true,
                            onTap: triggerMemberSettlement,
                            builder: (context, isBtnActive) =>
                                AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: isBtnActive
                                    ? colors.cardLight
                                    : colors.cardLight.withValues(alpha: 0.6),
                                shape: BoxShape.circle,
                              ),
                              child: SvgPicture.asset(
                                'assets/icons/components/settle.svg',
                                width: 14,
                                height: 14,
                                colorFilter: ColorFilter.mode(
                                  colors.textPrimary,
                                  BlendMode.srcIn,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildGroupNetBanner() {
    final colors = context.colors;
    final convertedNet = _convertBase(_netPositionBase);

    // Hide completely if settled
    if (convertedNet.abs() <= 0.009) {
      return const SizedBox.shrink();
    }

    final isOwed = convertedNet > 0.009;
    final absBalanceStr =
        "$_activeCurrencySymbol${convertedNet.abs().toStringAsFixed(2)}";

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(999), // Clean pill shape
        border: Border.all(
          color: colors.cardLight.withValues(alpha: 0.8),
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
                fontWeight: FontWeight.w600,
              ),
              children: [
                TextSpan(text: isOwed ? "You get back " : "You owe "),
                TextSpan(
                  text: absBalanceStr,
                  style: TextStyle(
                    color: isOwed ? colors.income : colors.expense,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          TactileWrapper(
            enableHaptics: true,
            onTap: () {
              final breakdown = _calculateMySettlementBreakdown();

              _showSettlementSheet(
                context: context,
                title: "Settle Group Balance",
                description: isOwed
                    ? "Record receipt of $absBalanceStr from group members."
                    : "Record payments totaling $absBalanceStr to settle your share in $_currentGroupTitle.",
                items: breakdown,
                canSettle: true,
                onConfirmSettlement: () async {
                  try {
                    final count = await _ledgerService.settleUserGroupShare(
                      groupId: widget.groupId,
                      currentUserId: _currentUserId,
                      currentUserName: _currentUserName,
                      currency: _activeCurrencyCode,
                      exchangeRate: _activeCurrencyRate,
                    );

                    HapticFeedback.selectionClick();
                    if (mounted) {
                      if (count > 0) {
                        context.showSnackBar(
                          "Your group balance is now settled!",
                          type: SnackBarType.success,
                        );
                      }
                      await _initData();
                    }
                  } catch (e) {
                    debugPrint("Error settling group share: $e");
                    if (mounted) {
                      context.showSnackBar(
                        "Failed to settle group balance: $e",
                        type: SnackBarType.error,
                      );
                    }
                  }
                },
              );
            },
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: isActive
                    ? colors.cardLight
                    : colors.cardLight.withValues(alpha: 0),
                shape: BoxShape.circle,
              ),
              child: SvgPicture.asset(
                'assets/icons/components/settle.svg',
                width: 16,
                height: 16,
                colorFilter: ColorFilter.mode(
                  isOwed ? colors.income : colors.expense,
                  BlendMode.srcIn,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloatingActionButton() {
    final colors = context.colors;

    return TactileWrapper(
      enableHaptics: true,
      onTap: () async {
        final updated = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => AddEditSplitExpenseScreen(
              groupId: widget.groupId,
              initialPayerName: _currentUserName,
              groupMemberNames: _members.map((m) => m.displayName).toList(),
              groupMembers: _members,
            ),
          ),
        );

        if (updated == true && mounted) {
          _initData(); // Reloads group expenses and member balances
        }
      },
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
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
    return ChatInputBar(
      controller: _inputController,
      focusNode: _inputFocusNode,
      isSending: _isSending,
      hintText: 'Add to group: "Villa deposit 80 by Rahul"',
      onSend: (text, attachment) async {
        setState(() => _isSending = true);

        try {
          // 1. Dispatch to LedgerChatService with 'group' context
          final result = await _ledgerChatService.sendMessage(
            text,
            contextType: 'group',
            contextId: widget.groupId,
            attachment: attachment,
          );

          if (!mounted) return;

          // 2. If Gemini returned a draft split, open AddEditSplitExpenseScreen prefilled
          if (result?.draftSharedTransaction != null) {
            final updated = await Navigator.push<bool>(
              context,
              MaterialPageRoute(
                builder: (_) => AddEditSplitExpenseScreen(
                  groupId: widget.groupId,
                  initialPayerName:
                      result!.draftSharedTransaction!.paidByName.isNotEmpty
                      ? result.draftSharedTransaction!.paidByName
                      : _currentUserName,
                  groupMemberNames: _members.map((m) => m.displayName).toList(),
                  groupMembers: _members,
                  draftTransaction: result
                      .draftSharedTransaction, // 👈 Pre-populates the screen
                ),
              ),
            );

            // 3. If user clicked "Save Split", reload the screen's balances & expenses
            if (updated == true && mounted) {
              await _initData();
            }
          }
        } on InsufficientAiCreditsException catch (e) {
          if (mounted) {
            _inputController.text = text;
            context.showSnackBar(
              e.message,
              type: SnackBarType.error,
            );
          }
        } catch (e) {
          debugPrint("Error sending group ledger chat message: $e");
        } finally {
          if (mounted) {
            setState(() => _isSending = false);
          }
        }
      },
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

  Future<void> _showSettlementSheet({
    required BuildContext context,
    required String title,
    required String description,
    List<SettlementTransferItem> items = const [],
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
                  if (items.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    ...items.map(
                      (transfer) => Text(
                        "${transfer.from} → ${transfer.to}: ${transfer.amount}",
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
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
                                  ? colors.heroBackground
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

  List<SettlementTransferItem> _calculateMySettlementBreakdown() {
    final convertedNet = _convertBase(_netPositionBase);
    if (convertedNet.abs() <= 0.009) return [];

    final isOwed = convertedNet > 0.009;
    final results = <SettlementTransferItem>[];

    if (isOwed) {
      double remaining = convertedNet.abs();

      final debtors =
          _memberBalances
              .where(
                (m) =>
                    !m.name.toLowerCase().contains('(you)') &&
                    m.baseBalance < -0.009,
              )
              .toList()
            ..sort((a, b) => a.baseBalance.compareTo(b.baseBalance));

      for (final d in debtors) {
        if (remaining <= 0.009) break;

        final dDebtDisplay = _convertBase(d.baseBalance.abs());
        final settleAmount = remaining < dDebtDisplay
            ? remaining
            : dDebtDisplay;

        final cleanMemberName = d.name
            .replaceAll(RegExp(r'\s*\(You\)', caseSensitive: false), '')
            .trim();

        results.add(
          SettlementTransferItem(
            from: cleanMemberName,
            to: _currentUserName,
            amount: "$_activeCurrencySymbol${settleAmount.toStringAsFixed(2)}",
          ),
        );

        remaining -= settleAmount;
      }
    } else {
      double remaining = convertedNet.abs();

      final creditors =
          _memberBalances
              .where(
                (m) =>
                    !m.name.toLowerCase().contains('(you)') &&
                    m.baseBalance > 0.009,
              )
              .toList()
            ..sort((a, b) => b.baseBalance.compareTo(a.baseBalance));

      for (final c in creditors) {
        if (remaining <= 0.009) break;

        final cCreditDisplay = _convertBase(c.baseBalance);
        final settleAmount = remaining < cCreditDisplay
            ? remaining
            : cCreditDisplay;

        final cleanMemberName = c.name
            .replaceAll(RegExp(r'\s*\(You\)', caseSensitive: false), '')
            .trim();

        results.add(
          SettlementTransferItem(
            from: _currentUserName,
            to: cleanMemberName,
            amount: "$_activeCurrencySymbol${settleAmount.toStringAsFixed(2)}",
          ),
        );

        remaining -= settleAmount;
      }
    }

    return results;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isBalancesTab = _selectedFilterIndex == 1;
    final items = _filteredTransactions;

    // Dynamic clearances derived directly from the measured dock height
    final double bottomScrollClearance = _dockHeight + 84.0;
    final double floatingControlsBottom = _dockHeight + 12.0;
    final double scrimHeight = _dockHeight + 64.0;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  const SizedBox(height: 14),

                  // Top Header Bar
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      height: 38,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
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
                                      color: colors.cardLight.withValues(
                                        alpha: 0.8,
                                      ),
                                      width: 1.0,
                                    ),
                                  ),
                                  child: SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: AppAvatar(
                                      avatarIndex: _currentBadgeIndex,
                                      fallbackName: _currentGroupTitle,
                                      size: 24,
                                      isGroup: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    _currentGroupTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TactileWrapper(
                            enableHaptics: true,
                            onTap: () async {
                              final group = await _ledgerService.getGroupById(
                                widget.groupId,
                              );
                              if (group == null || !mounted) return;

                              final updated = await Navigator.push<bool>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      EditGroupScreen(group: group),
                                ),
                              );

                              if (updated == true && mounted) {
                                _initData();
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
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Horizontal Filter Chips
                  _buildFilterBar(),
                  const SizedBox(height: 14),
                  _buildFullWidthDivider(),

                  // Content, Floating Controls, Gradient Scrim & Chat Dock
                  Expanded(
                    child: Stack(
                      children: [
                        // Scrollable content layer (Extends behind the dock with dynamic clearance)
                        Positioned.fill(
                          child: isBalancesTab
                              ? SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(),
                                  padding: EdgeInsets.only(
                                    top: 8,
                                    bottom: bottomScrollClearance,
                                  ),
                                  child: _buildBalanceBreakdown(),
                                )
                              : (items.isEmpty
                                    ? Center(
                                        child: Text(
                                          "No group expenses found",
                                          style: TextStyle(
                                            color: colors.textSecondary,
                                          ),
                                        ),
                                      )
                                    : ListView.builder(
                                        physics: const BouncingScrollPhysics(),
                                        padding: EdgeInsets.only(
                                          top: 8,
                                          bottom: bottomScrollClearance,
                                        ),
                                        itemCount: items.length,
                                        itemBuilder: (context, index) {
                                          final item = items[index];
                                          final resolvedPayerName = _members
                                              .firstWhere(
                                                (m) =>
                                                    m.userId ==
                                                    item.paidByUserId,
                                                orElse: () => GroupMemberModel(
                                                  groupId: widget.groupId,
                                                  userId: item.paidByUserId,
                                                  displayName: item.paidByName,
                                                  joinedAt: DateTime.now(),
                                                ),
                                              )
                                              .displayName;

                                          return SharedTransactionTile(
                                            item: item,
                                            currentUserId: _currentUserId,
                                            currentUserName: _currentUserName,
                                            contactName: resolvedPayerName,
                                            baseCurrency: _activeCurrencyCode,
                                            currencyRate: _activeCurrencyRate,
                                            onTap: () async {
                                              HapticFeedback.lightImpact();
                                              final updated =
                                                  await Navigator.push<bool>(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      AddEditSplitExpenseScreen(
                                                        expenseId: item.id,
                                                        groupId: widget.groupId,
                                                        initialPayerName:
                                                            item.paidByName,
                                                        groupMemberNames: _members
                                                            .map(
                                                              (m) =>
                                                                  m.displayName,
                                                            )
                                                            .toList(),
                                                        groupMembers: _members,
                                                      ),
                                                ),
                                              );

                                              if (updated == true && mounted) {
                                                _initData();
                                              }
                                            },
                                          );
                                        },
                                      )),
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

                        // Floating Action Layer: Net Banner + FAB (Smoothly animates up as the dock expands)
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
                              _buildGroupNetBanner(),
                              const Spacer(),
                              _buildFloatingActionButton(),
                            ],
                          ),
                        ),

                        // Floating Bottom Input Dock with Size Notifier & Layout Listener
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

class SettlementTransferItem {
  final String from;
  final String to;
  final String amount;

  const SettlementTransferItem({
    required this.from,
    required this.to,
    required this.amount,
  });
}
