import 'dart:async' show unawaited;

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
import '../services/sync_service.dart';
import '../widgets/app_alert_dialog.dart';
import 'add_edit_split_expense_screen.dart';

import '../models/contact.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/shared_transaction_tile.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../services/ledger_chat_service.dart';
import '../widgets/chat_input_bar.dart';
import '../widgets/tactile_wrapper.dart';

import '../models/attachment.dart';
import '../models/message.dart';
import '../services/ai_credit_service.dart';
import '../services/pdf_unlock_service.dart';
import '../widgets/ledger_chat_bubble.dart';
import '../widgets/typing_indicator.dart';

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
  final ScrollController _scrollController = ScrollController();
  final LedgerService _ledgerService = LedgerService();

  int? _currentUserAvatarId;
  Map<String, int?> _memberAvatarIds = {};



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
  List<LedgerChatMessage> _messages = [];
  List<GroupMemberBalance> _memberBalances = [];
  double _netPositionBase = 0.0; // In USD anchor
  bool _hasMarkedInitialSeen = false;
  bool _hasDoneInitialScroll = false;
  bool _isDismissingPills = false;

  final List<String> _suggestedPrompts = [
    'Who owes whom?',
    'Check balances',
    'Show recent transactions',
    'Split 60 for dinner equally',
    'Clear chat',
  ];

  List<String> get _currentPrompts {
    if (_messages.isEmpty) {
      return _suggestedPrompts.where((p) => p != 'Clear chat').toList();
    }
    return _suggestedPrompts;
  }

  bool _shouldShowPillsFor(
    List<_GroupFeedEntry> feedItems, {
    required bool isAllTab,
  }) {
    if (!isAllTab || _isSending || feedItems.isEmpty) return false;
    final last = feedItems.last;
    if (last.chatMessage == null) return false;
    final msg = last.chatMessage!.message;
    if (msg.role == 'user') return false;
    final text = msg.message.toLowerCase();
    return text.contains('how can i help you') ||
        text.contains('help with this ledger');
  }

  Future<void> _onPromptTap(String prompt) async {
    if (_isSending || _isDismissingPills) return;

    if (prompt == 'Clear chat') {
      await _confirmClearChat();
      return;
    }

    setState(() => _isDismissingPills = true);
    await Future.delayed(const Duration(milliseconds: 200));
    if (!mounted) return;

    setState(() => _isDismissingPills = false);
    await _sendMessage(overrideText: prompt);
  }

  Widget _buildPromptPill(String prompt) {
    final isClear = prompt == 'Clear chat';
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

  void _handleDataChanged() {
    if (!mounted) return;
    unawaited(_loadGroupData().then((_) {
      if (mounted) setState(() {});
    }));
  }

  @override
  void initState() {
    super.initState();
    _currentGroupTitle = widget.groupTitle;
    _currentBadgeIndex = widget.badgeEmojiIndex;
    SyncService.onDataChanged.addListener(_handleDataChanged);
    _inputFocusNode.addListener(() {
      if (_inputFocusNode.hasFocus) {
        Future.delayed(const Duration(milliseconds: 300), () {
          _scrollToBottom();
        });
      }
    });
    _initData();
  }

  void _scrollToBottom({bool animated = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      if (animated) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  Future<void> _initData({bool scrollToEnd = false}) async {
    await _loadCurrency();
    await _loadGroupData();
    if (mounted) {
      setState(() {
        _isLoading = false;
      });
      if (!_hasDoneInitialScroll) {
        _hasDoneInitialScroll = true;
        _scrollToBottom(animated: false);
      } else if (scrollToEnd) {
        _scrollToBottom();
      }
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

    _currentUserAvatarId = session?['avatar_id'] as int?;
    final contacts = await _ledgerService.getContacts();
    final contactAvatarMap = {
      for (final c in contacts) c.userId: c.avatarId,
    };

    final Map<String, int?> avatarMap = {};
    for (final m in members) {
      final isSelf =
          m.userId == _currentUserId ||
          m.displayName.trim().toLowerCase() ==
              _currentUserName.trim().toLowerCase();
      avatarMap[m.userId] = isSelf
          ? _currentUserAvatarId
          : contactAvatarMap[m.userId];
    }
    _memberAvatarIds = avatarMap;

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

    _messages = await _ledgerChatService.getLedgerChatMessages(
      contextType: 'group',
      contextId: widget.groupId,
    );

    if (!_hasMarkedInitialSeen) {
      _hasMarkedInitialSeen = true;
      unawaited(_markGroupSeen(txs));
    }
  }

  Future<void> _reloadMessages() async {
    final chatMessages = await _ledgerChatService.getLedgerChatMessages(
      contextType: 'group',
      contextId: widget.groupId,
    );
    if (mounted) {
      setState(() => _messages = chatMessages);
    }
  }

  Future<void> _markGroupSeen(List<SharedTransactionModel> txs) async {
    if (widget.groupId.isEmpty || _currentUserId.isEmpty) return;

    DateTime latestSeen = DateTime.now().toUtc();
    for (final tx in txs) {
      for (final candidate in [tx.updatedAt, tx.createdAt, tx.date]) {
        if (candidate.isAfter(latestSeen)) {
          latestSeen = candidate;
        }
      }
    }

    final currentMember = _members.cast<GroupMemberModel?>().firstWhere(
      (m) => m?.userId == _currentUserId,
      orElse: () => null,
    );
    final prevSeen = currentMember?.lastSeenAt;
    if (prevSeen != null && !latestSeen.isAfter(prevSeen)) {
      return;
    }

    await DatabaseHelper.instance.updateGroupMemberLastSeenAt(
      groupId: widget.groupId,
      userId: _currentUserId,
      lastSeenAt: latestSeen,
    );
    unawaited(SyncService().processSyncQueue());
  }

  @override
  void dispose() {
    SyncService.onDataChanged.removeListener(_handleDataChanged);
    _inputController.dispose();
    _inputFocusNode.dispose();
    _scrollController.dispose();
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
                  fontWeight: FontWeight.normal,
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

    return _buildCardContainer(
      List.generate(_memberBalances.length * 2 - 1, (index) {
        if (index.isOdd) return _buildDivider();

        final member = _memberBalances[index ~/ 2];
        final convertedBalance = _convertBase(member.baseBalance);
        final isPositive = convertedBalance > 0.009;
        final isZero = convertedBalance.abs() <= 0.009;

        // Check if current logged-in user is this member
        final isSelf =
            member.userId == _currentUserId ||
            member.name.toLowerCase().contains("(you)");

        final absAmountStr =
            "$_activeCurrencySymbol${convertedBalance.abs().toStringAsFixed(2)}";

        final cleanMemberName = member.name
            .replaceAll(RegExp(r'\s*\(You\)', caseSensitive: false), '')
            .trim();

        final memberAvatarId =
            _memberAvatarIds[member.userId] ??
            (isSelf ? _currentUserAvatarId : null);

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 14,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Member avatar & name
              Expanded(
                child: Row(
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
                          avatarIndex: memberAvatarId,
                          fallbackName: cleanMemberName,
                          size: 28,
                          isGroup: false,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        member.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              // Balance value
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
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        );
      }),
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

    Future<void> openSettlementDialog() async {
      final confirmed = await AppAlertDialog.show(
        context,
        title: "Settle My Share?",
        message:
            "This will record settlement payments between you and relevant group members to bring your personal balance in $_currentGroupTitle to zero.",
        confirmText: "Settle My Share",
        cancelText: "Cancel",
        isDestructive: false,
      );

      if (confirmed != true || !mounted) return;

      try {
        final count = await _ledgerService.settleUserGroupShare(
          groupId: widget.groupId,
          currentUserId: _currentUserId,
          currentUserName: _currentUserName,
          currency: _activeCurrencyCode,
          exchangeRate: _activeCurrencyRate,
        );

        if (!mounted) return;

        if (count > 0) {
          HapticFeedback.selectionClick();
          context.showSnackBar(
            "Your group balance is now settled!",
            type: SnackBarType.success,
          );
          await _initData();
        } else {
          context.showSnackBar(
            "Your balance in this group is already settled.",
            type: SnackBarType.info,
          );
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
    }

    return TactileWrapper(
      enableHaptics: true,
      onTap: openSettlementDialog,
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.only(left: 14, right: 6, top: 6, bottom: 6),
        decoration: BoxDecoration(
          color: isActive ? colors.secondaryLight : colors.card,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isActive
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
                  TextSpan(text: isOwed ? "You get back " : "You owe "),
                  TextSpan(
                    text: absBalanceStr,
                    style: TextStyle(
                      color: isOwed ? colors.income : colors.expense,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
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
                colorFilter: ColorFilter.mode(
                  isOwed ? colors.income : colors.expense,
                  BlendMode.srcIn,
                ),
              ),
            ),
          ],
        ),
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

  Future<void> _openDraft(
    SharedTransactionModel draft, {
    AttachmentModel? attachment,
    int? existingUnsavedMessageId,
  }) async {
    if (!mounted) return;
    final updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => AddEditSplitExpenseScreen(
          groupId: widget.groupId,
          initialPayerName: draft.paidByName.isNotEmpty
              ? draft.paidByName
              : _currentUserName,
          groupMemberNames: _members.map((m) => m.displayName).toList(),
          groupMembers: _members,
          draftTransaction: draft,
        ),
      ),
    );

    await _ledgerChatService.recordDraftOutcome(
      contextType: 'group',
      contextId: widget.groupId,
      saved: updated == true,
      draft: draft,
      attachment: attachment,
      existingUnsavedMessageId: existingUnsavedMessageId,
    );

    if (!mounted) return;
    if (updated == true) {
      await _initData(scrollToEnd: true);
    } else {
      await _reloadMessages();
      _scrollToBottom();
    }
  }

  Future<void> _confirmClearChat() async {
    final confirmed = await AppAlertDialog.show(
      context,
      title: 'Clear Chat?',
      message:
          'This only removes your local chat messages in this group. Your shared transaction cards will stay—you can clear the ledger separately once settled.',
      confirmText: 'Clear',
      cancelText: 'Cancel',
      isDestructive: true,
    );

    if (confirmed == true) {
      await _ledgerChatService.clearChat(
        contextType: 'group',
        contextId: widget.groupId,
      );
      if (mounted) {
        setState(() {
          _messages.clear();
        });
      }
    }
  }

  Future<void> _sendMessage({
    String? overrideText,
    AttachmentModel? attachment,
    MessageModel? retryMessage,
  }) async {
    if (_isSending) return;

    final rawText = retryMessage != null
        ? retryMessage.message
        : (overrideText ?? _inputController.text);
    final effectiveText = (rawText.trim().isEmpty && attachment != null)
        ? 'Scan bill'
        : rawText.trim();
    if (effectiveText.isEmpty && attachment == null) return;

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

    final cleanCommand =
        effectiveText.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (effectiveAttachment == null &&
        retryMessage == null &&
        cleanCommand == 'clearchat') {
      _inputController.clear();
      if (_messages.isNotEmpty) {
        await _confirmClearChat();
      }
      return;
    }

    final isGreeting =
        cleanCommand == 'hi' ||
        cleanCommand == 'hello' ||
        cleanCommand == 'hey';
    if (effectiveAttachment == null && retryMessage == null && isGreeting) {
      _inputController.clear();
      setState(() {
        if (_selectedFilterIndex != 0) _selectedFilterIndex = 0;
        _isSending = true;
      });
      _scrollToBottom();

      try {
        await DatabaseHelper.instance.insertLedgerMessage(
          contextType: 'group',
          contextId: widget.groupId,
          role: 'user',
          message: effectiveText,
          metadata: const {'status': 'sent'},
        );
        await _reloadMessages();
        _scrollToBottom();

        await Future.delayed(const Duration(milliseconds: 250));
        if (!mounted) return;

        await DatabaseHelper.instance.insertLedgerMessage(
          contextType: 'group',
          contextId: widget.groupId,
          role: 'assistant',
          message: 'Hi! How can I help you with this ledger today?',
          metadata: const {'status': 'sent'},
        );
        await _reloadMessages();
      } finally {
        if (mounted) {
          setState(() => _isSending = false);
          _scrollToBottom();
        }
      }
      return;
    }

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
      if (prep == null) return;
      preparedPdfPages = prep.renderedPageImages;
      preparedPdfPageCount = prep.pageCount;
    }

    if (retryMessage == null) {
      final optimistic = LedgerChatMessage(
        message: MessageModel(
          role: 'user',
          message: effectiveText,
          createdAt: DateTime.now(),
          status: 'sent',
          attachmentPath: effectiveAttachment?.localPath,
          attachmentName: effectiveAttachment?.fileName,
          attachmentType: effectiveAttachment?.fileType,
          attachmentThumbnailPath: effectiveAttachment?.localThumbnailPath,
        ),
      );
      _inputController.clear();
      setState(() {
        if (_selectedFilterIndex != 0) _selectedFilterIndex = 0;
        _messages.add(optimistic);
        _isSending = true;
      });
    } else {
      setState(() {
        if (_selectedFilterIndex != 0) _selectedFilterIndex = 0;
        final idx = _messages.indexWhere(
          (m) => m.message.id == retryMessage.id,
        );
        if (idx != -1) {
          _messages[idx] = LedgerChatMessage(
            message: retryMessage.copyWith(status: 'sent'),
          );
        }
        _isSending = true;
      });
    }
    _scrollToBottom();

    try {
      final result = await _ledgerChatService.sendMessage(
        effectiveText,
        contextType: 'group',
        contextId: widget.groupId,
        existingFailedMessageId: retryMessage?.id,
        attachment: effectiveAttachment,
        attachmentImagePages: preparedPdfPages,
        attachmentPageCount: preparedPdfPageCount,
      );

      await _reloadMessages();
      _scrollToBottom();

      if (result?.draftSharedTransaction != null && mounted) {
        await _openDraft(
          result!.draftSharedTransaction!,
          attachment: effectiveAttachment,
        );
      }
    } on InsufficientAiCreditsException catch (e) {
      await _reloadMessages();
      if (mounted) {
        if (retryMessage == null) {
          _inputController.text = effectiveText;
        }
        context.showSnackBar(
          e.message,
          type: SnackBarType.error,
        );
      }
    } catch (e) {
      debugPrint('Error sending group ledger chat message: $e');
      await _reloadMessages();
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Widget _buildFloatingInputDock() {
    return ChatInputBar(
      controller: _inputController,
      focusNode: _inputFocusNode,
      isSending: _isSending,
      hintText: 'Ask Expillio',
      onSend: (text, attachment) async {
        await _sendMessage(overrideText: text, attachment: attachment);
      },
    );
  }

  Widget _buildCardContainer(List<Widget> children) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6),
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
      indent: 12,
      endIndent: 12,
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

  /*List<SettlementTransferItem> _calculateMySettlementBreakdown() {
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

*/
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final isAllTab = _selectedFilterIndex == 0;
    final isBalancesTab = _selectedFilterIndex == 1;
    final items = _filteredTransactions;

    final feedItems = <_GroupFeedEntry>[
      ...items.map(_GroupFeedEntry.transaction),
      if (isAllTab) ..._messages.map(_GroupFeedEntry.message),
    ]..sort((a, b) => a.timestamp.toUtc().compareTo(b.timestamp.toUtc()));

    final int? lastMessageId =
        _messages.isNotEmpty ? _messages.last.message.id : null;
    final bool showPills = _shouldShowPillsFor(feedItems, isAllTab: isAllTab);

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
                                      fontWeight: FontWeight.w500,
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
                                  physics: const ClampingScrollPhysics(),
                                  padding: EdgeInsets.only(
                                    top: 8,
                                    bottom: bottomScrollClearance,
                                  ),
                                  child: _buildBalanceBreakdown(),
                                )
                              : (feedItems.isEmpty && !(isAllTab && _isSending)
                                    ? Center(
                                        child: Text(
                                          "No group expenses found",
                                          style: TextStyle(
                                            color: colors.textSecondary,
                                          ),
                                        ),
                                      )
                                    : ListView.builder(
                                        controller: _scrollController,
                                        physics: const ClampingScrollPhysics(),
                                        keyboardDismissBehavior:
                                            ScrollViewKeyboardDismissBehavior
                                                .onDrag,
                                        padding: EdgeInsets.only(
                                          top: 8,
                                          bottom: bottomScrollClearance,
                                        ),
                                        itemCount:
                                            feedItems.length +
                                            (isAllTab && _isSending ? 1 : 0) +
                                            (showPills ? 1 : 0),
                                        itemBuilder: (context, index) {
                                          if (isAllTab &&
                                              _isSending &&
                                              index == feedItems.length) {
                                            return Padding(
                                              padding: const EdgeInsets.only(
                                                left: 16,
                                                top: 8,
                                                bottom: 8,
                                              ),
                                              child: Align(
                                                alignment: Alignment.centerLeft,
                                                child: TypingIndicator(
                                                  color: colors.textSecondary,
                                                  dotSize: 8.0,
                                                ),
                                              ),
                                            );
                                          }

                                          if (showPills &&
                                              index == feedItems.length) {
                                            return IgnorePointer(
                                              ignoring: _isDismissingPills,
                                              child: AnimatedOpacity(
                                                duration: const Duration(
                                                  milliseconds: 200,
                                                ),
                                                curve: Curves.easeOut,
                                                opacity: _isDismissingPills
                                                    ? 0.0
                                                    : 1.0,
                                                child: AnimatedSize(
                                                  duration: const Duration(
                                                    milliseconds: 200,
                                                  ),
                                                  curve: Curves.easeInOut,
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          left: 12,
                                                          top: 8,
                                                          bottom: 12,
                                                          right: 64,
                                                        ),
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .stretch,
                                                      children: _currentPrompts
                                                          .map(_buildPromptPill)
                                                          .toList(),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            );
                                          }

                                          final entry = feedItems[index];
                                          if (entry.transaction != null) {
                                            final item = entry.transaction!;
                                            final resolvedPayerName = _members
                                                .firstWhere(
                                                  (m) =>
                                                      m.userId ==
                                                      item.paidByUserId,
                                                  orElse: () =>
                                                      GroupMemberModel(
                                                        groupId: widget.groupId,
                                                        userId:
                                                            item.paidByUserId,
                                                        displayName:
                                                            item.paidByName,
                                                        joinedAt: DateTime.now(),
                                                      ),
                                                )
                                                .displayName;

                                            return KeyedSubtree(
                                              key: ValueKey('tx_${item.id}'),
                                              child: SharedTransactionTile(
                                                item: item,
                                                currentUserId: _currentUserId,
                                                currentUserName:
                                                    _currentUserName,
                                                contactName: resolvedPayerName,
                                                baseCurrency:
                                                    _activeCurrencyCode,
                                                currencyRate:
                                                    _activeCurrencyRate,
                                                onTap: () async {
                                                  HapticFeedback.lightImpact();
                                                  final updated =
                                                      await Navigator.push<
                                                        bool
                                                      >(
                                                        context,
                                                        MaterialPageRoute(
                                                          builder: (_) =>
                                                              AddEditSplitExpenseScreen(
                                                                expenseId:
                                                                    item.id,
                                                                groupId: widget
                                                                    .groupId,
                                                                initialPayerName:
                                                                    item.paidByName,
                                                                groupMemberNames:
                                                                    _members
                                                                        .map(
                                                                          (m) =>
                                                                              m.displayName,
                                                                        )
                                                                        .toList(),
                                                                groupMembers:
                                                                    _members,
                                                              ),
                                                        ),
                                                      );

                                                  if (updated == true &&
                                                      mounted) {
                                                    _initData();
                                                  }
                                                },
                                              ),
                                            );
                                          }

                                          final chatEntry = entry.chatMessage!;
                                          final msg = chatEntry.message;
                                          final isLastMsg =
                                              lastMessageId != null &&
                                              msg.id == lastMessageId;

                                          return LedgerChatBubble(
                                            key: ValueKey(
                                              'msg_${msg.id ?? index}',
                                            ),
                                            message: msg,
                                            isLastMessage: isLastMsg,
                                            isSending: _isSending,
                                            draftStatus: chatEntry.draftStatus,
                                            onRetry: () =>
                                                _sendMessage(retryMessage: msg),
                                            onOpenUnsavedDraft:
                                                chatEntry.draftSharedTransaction !=
                                                    null
                                                ? () => _openDraft(
                                                    chatEntry
                                                        .draftSharedTransaction!,
                                                    existingUnsavedMessageId:
                                                        msg.id,
                                                  )
                                                : null,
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

class _GroupFeedEntry {
  final SharedTransactionModel? transaction;
  final LedgerChatMessage? chatMessage;
  final DateTime timestamp;

  const _GroupFeedEntry._({
    this.transaction,
    this.chatMessage,
    required this.timestamp,
  });

  factory _GroupFeedEntry.transaction(SharedTransactionModel tx) =>
      _GroupFeedEntry._(transaction: tx, timestamp: tx.createdAt);

  factory _GroupFeedEntry.message(LedgerChatMessage msg) =>
      _GroupFeedEntry._(chatMessage: msg, timestamp: msg.message.createdAt);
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
