import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../constants/app_colors.dart';
import '../constants/avatar_constants.dart';
import '../database/database_helper.dart';
import '../models/contact.dart';
import '../models/group.dart';
import '../models/group_member_model.dart';
import '../services/ledger_service.dart';
import '../services/sync_service.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_snackbar.dart';
import '../services/sync_service.dart';
import '../screens/connect_user_screen.dart';
import '../screens/ledger_individual_screen.dart';

import '../constants/currency_constants.dart';
import '../services/preference_service.dart';
import '../widgets/tactile_wrapper.dart';

class EditGroupScreen extends StatefulWidget {
  final GroupModel? group; // null = Create Mode, non-null = Edit Mode

  const EditGroupScreen({super.key, this.group});

  @override
  State<EditGroupScreen> createState() => _EditGroupScreenState();
}

class _EditGroupScreenState extends State<EditGroupScreen> {
  final TextEditingController _nameController = TextEditingController();
  final FocusNode _nameFocusNode = FocusNode();
  final LedgerService _ledgerService = LedgerService();

  bool get _isEditing => widget.group != null;

  int _selectedBadgeIndex = 0;
  bool _isSubmitting = false;
  bool _isLoadingContacts = true;
  bool _isSettling = false;
  String _activeCurrencyCode = "USD";
  double _activeCurrencyRate = 1.0;
  bool _isPickerOpen = false;

  // Preset badge icons matching the Ledger Design System
  static const List<String> _badgePresets = [
    '🏖️',
    '🏠',
    '🍕',
    '🍻',
    '✈️',
    '⛺',
    '🎉',
    '🛍️',
  ];

  List<ContactModel> _allDeviceContacts = [];
  List<GroupMemberModel> _currentGroupMembers = [];
  final Set<String> _selectedContactUserIds = {};
  String _currentUserId = '';
  String _currentUserName = 'You';
  int? _currentUserAvatarId; // <-- Added to hold your saved avatar index

  @override
  void initState() {
    super.initState();

    if (_isEditing) {
      _nameController.text = widget.group!.title;
      _selectedBadgeIndex = widget.group!.badgeEmojiIndex;
      _currentGroupMembers = List.from(widget.group!.members);
      for (final member in widget.group!.members) {
        _selectedContactUserIds.add(member.userId);
      }
    } else {
      _selectedBadgeIndex = 0;
    }

    _loadInitialData();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    try {
      final session = await DatabaseHelper.instance.getActiveUserSession();
      final authUser = FirebaseAuth.instance.currentUser;
      _currentUserId =
          authUser?.uid ?? session?['id'] as String? ?? 'local_user';
      _currentUserName =
          authUser?.displayName ?? session?['display_name'] as String? ?? 'You';
      _currentUserAvatarId =
          session?['avatar_id'] as int?; // <-- Loads saved avatar

      // Always ensure the active user is a member
      _selectedContactUserIds.add(_currentUserId);

      if (_isEditing) {
        final hasSelf = _currentGroupMembers.any(
          (m) =>
              m.userId == _currentUserId ||
              m.displayName.trim().toLowerCase() ==
                  _currentUserName.trim().toLowerCase() ||
              m.displayName.trim().toLowerCase() == 'you',
        );

        if (!hasSelf) {
          _currentGroupMembers.insert(
            0,
            GroupMemberModel(
              groupId: widget.group!.id ?? '',
              userId: _currentUserId,
              displayName: _currentUserName,
              joinedAt: widget.group!.createdAt,
            ),
          );
        }
      }

      // Fetch active currency & exchange rate
      final rawCurrency = await PreferencesService.getBaseCurrency();
      final code = rawCurrency.split(' ').first.trim();
      if (code.isNotEmpty) {
        final db = await DatabaseHelper.instance.database;
        final currencyData = await db.query(
          'currencies',
          where: 'code = ?',
          whereArgs: [code],
          limit: 1,
        );
        if (currencyData.isNotEmpty) {
          _activeCurrencyCode = code;
          _activeCurrencyRate =
              (currencyData.first['rate_to_base'] as num?)?.toDouble() ??
              CurrencyConstants.getDefaultExchangeRate(code);
        } else {
          _activeCurrencyCode = code;
          _activeCurrencyRate = CurrencyConstants.getDefaultExchangeRate(code);
        }
      }

      final contacts = await _ledgerService.getContacts();
      if (!mounted) return;

      setState(() {
        _allDeviceContacts = contacts;
        _isLoadingContacts = false;
      });
    } catch (e) {
      debugPrint("Error loading contacts in EditGroupScreen: $e");
      if (!mounted) return;
      setState(() => _isLoadingContacts = false);
    }
  }

  bool _isCurrentUser(String userId, String displayName) {
    if (userId.isNotEmpty && userId == _currentUserId) return true;
    final lower = displayName.trim().toLowerCase();
    return lower == 'you' || lower == _currentUserName.trim().toLowerCase();
  }

  Future<bool> _onWillPop() async {
    final titleChanged = _isEditing
        ? _nameController.text.trim() != widget.group!.title
        : _nameController.text.trim().isNotEmpty;

    final badgeChanged = _isEditing
        ? _selectedBadgeIndex != widget.group!.badgeEmojiIndex
        : _selectedBadgeIndex != 0;

    bool membersChanged = false;
    if (_isEditing) {
      final existingMemberIds = widget.group!.members
          .map((m) => m.userId)
          .toSet();
      membersChanged =
          !_selectedContactUserIds.containsAll(existingMemberIds) ||
          !existingMemberIds.containsAll(_selectedContactUserIds);
    } else {
      membersChanged = _selectedContactUserIds.length > 1; // More than self
    }

    if (!titleChanged && !badgeChanged && !membersChanged) return true;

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

  Future<void> _handleSubmit() async {
    if (_isSubmitting) return;

    final title = _nameController.text.trim();
    if (title.isEmpty) {
      HapticFeedback.vibrate();
      context.showSnackBar(
        "Please enter a group name",
        type: SnackBarType.error,
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final now = DateTime.now();
      final List<GroupMemberModel> members = [];

      // 1. Current user membership
      members.add(
        GroupMemberModel(
          groupId: _isEditing ? widget.group!.id ?? '' : '',
          userId: _currentUserId,
          displayName: _currentUserName,
          joinedAt: _isEditing ? widget.group!.createdAt : now,
        ),
      );

      final existingMembersMap = _isEditing
          ? {for (final m in _currentGroupMembers) m.userId: m}
          : <String, GroupMemberModel>{};

      final contactsMap = {for (final c in _allDeviceContacts) c.userId: c};

      for (final userId in _selectedContactUserIds) {
        if (_isCurrentUser(userId, '')) continue;

        if (existingMembersMap.containsKey(userId)) {
          // Keep existing member details (retaining their original joinedAt)
          final existing = existingMembersMap[userId]!;
          members.add(
            existing.copyWith(
              groupId: _isEditing ? widget.group!.id ?? '' : '',
              displayName:
                  contactsMap[userId]?.displayName ?? existing.displayName,
            ),
          );
        } else if (contactsMap.containsKey(userId)) {
          // New member added from contacts
          final contact = contactsMap[userId]!;
          members.add(
            GroupMemberModel(
              groupId: _isEditing ? widget.group!.id ?? '' : '',
              userId: contact.userId,
              displayName: contact.displayName,
              joinedAt: now,
            ),
          );
        }
      }

      if (_isEditing) {
        final existingMemberIds = widget.group!.members
            .map((m) => m.userId)
            .toSet();
        final updatedMemberIds = members.map((m) => m.userId).toSet();
        final hasAddedMembers = updatedMemberIds.any(
          (id) => !existingMemberIds.contains(id),
        );
        final hasRemovedMembers = existingMemberIds.any(
          (id) => !updatedMemberIds.contains(id),
        );

        if ((hasAddedMembers || hasRemovedMembers) &&
            await _hasUnsettledGroupBalances()) {
          HapticFeedback.vibrate();
          if (mounted) {
            setState(() => _isSubmitting = false);
            context.showSnackBar(
              hasAddedMembers
                  ? "Settle all group balances before adding a member."
                  : "Settle all group balances before removing a member.",
              type: SnackBarType.error,
            );
          }
          return;
        }

        // UPDATE Existing Group via LedgerService
        final updatedGroup = widget.group!.copyWith(
          title: title,
          badgeEmojiIndex: _selectedBadgeIndex,
          updatedAt: now,
          members: members,
        );

        await _ledgerService.updateGroup(updatedGroup, members);
        SyncService().processSyncQueue();

        HapticFeedback.lightImpact();
        if (mounted) {
          context.showSnackBar(
            "Group updated successfully",
            type: SnackBarType.success,
          );
          Navigator.pop(context, true);
        }
      } else {
        // CREATE New Group
        await _ledgerService.createGroup(
          title: title,
          badgeEmojiIndex: _selectedBadgeIndex,
          createdBy: _currentUserId,
          members: members,
        );

        SyncService().processSyncQueue();

        HapticFeedback.lightImpact();
        if (mounted) {
          context.showSnackBar(
            "Group created successfully",
            type: SnackBarType.success,
          );
          Navigator.pop(context, true);
        }
      }
    } catch (e) {
      debugPrint("Error saving group: $e");
      if (mounted) {
        setState(() => _isSubmitting = false);
        context.showSnackBar(
          "Failed to save group: $e",
          type: SnackBarType.error,
        );
      }
    }
  }


  Future<void> _confirmDeleteGroup() async {
    if (!_isEditing || widget.group?.id == null) return;

    final myNetBalance = await _ledgerService.getGroupNetBalance(
      groupId: widget.group!.id!,
      currentUserId: _currentUserId,
      currentUserName: _currentUserName,
    );

    if (myNetBalance.abs() > 0.009) {
      HapticFeedback.vibrate();
      if (mounted) {
        context.showSnackBar(
          "Settle your balance in this group before exiting.",
          type: SnackBarType.error,
        );
      }
      return;
    }

    final shouldExit = await AppAlertDialog.show(
      context,
      title: "Exit Group?",
      message:
          "Are you sure you want to exit ${widget.group!.title}? If you are the last member, the group will be deleted.",
      confirmText: "Exit Group",
      cancelText: "Cancel",
      isDestructive: true,
    );

    if (shouldExit == true && mounted) {
      try {
        await _ledgerService.exitGroup(
          groupId: widget.group!.id!,
          userId: _currentUserId,
        );
        SyncService().processSyncQueue();

        if (mounted) {
          context.showSnackBar(
            "Exited ${widget.group!.title}",
            type: SnackBarType.info,
          );
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      } catch (e) {
        if (mounted) {
          context.showSnackBar(
            "Failed to exit group: $e",
            type: SnackBarType.error,
          );
        }
      }
    }
  }
  Future<void> _handleSettleMyShare() async {
    if (!_isEditing || widget.group?.id == null) return;

    final confirmed = await AppAlertDialog.show(
      context,
      title: "Settle My Share?",
      message:
          "This will record settlement payments between you and relevant group members to bring your personal balance in ${widget.group!.title} to zero.",
      confirmText: "Settle My Share",
      cancelText: "Cancel",
      isDestructive: false,
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isSettling = true);

    try {
      final count = await _ledgerService.settleUserGroupShare(
        groupId: widget.group!.id!,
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
        Navigator.pop(context, true);
      } else {
        context.showSnackBar(
          "Your balance in this group is already settled.",
          type: SnackBarType.info,
        );
      }
    } catch (e) {
      debugPrint("Error settling user share: $e");
      if (mounted) {
        context.showSnackBar(
          "Failed to settle share: $e",
          type: SnackBarType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSettling = false);
    }
  }

  Future<void> _handleSettleAllBalances() async {
    if (!_isEditing || widget.group?.id == null) return;

    final confirmed = await AppAlertDialog.show(
      context,
      title: "Settle All Group Balances?",
      message:
          "This will run debt minimization and record settlement payments for all members with outstanding balances, bringing the entire group to zero. Are you sure?",
      confirmText: "Settle All",
      cancelText: "Cancel",
      isDestructive: false,
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isSettling = true);

    try {
      final count = await _ledgerService.settleAllGroupBalances(
        groupId: widget.group!.id!,
        currency: _activeCurrencyCode,
        exchangeRate: _activeCurrencyRate,
      );

      if (!mounted) return;

      if (count > 0) {
        HapticFeedback.selectionClick();
        context.showSnackBar(
          "All group balances have been settled!",
          type: SnackBarType.success,
        );
        Navigator.pop(context, true);
      } else {
        context.showSnackBar(
          "All balances in this group are already settled.",
          type: SnackBarType.info,
        );
      }
    } catch (e) {
      debugPrint("Error settling all group balances: $e");
      if (mounted) {
        context.showSnackBar(
          "Failed to settle group: $e",
          type: SnackBarType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSettling = false);
    }
  }

  Future<void> _handleClearGroupData() async {
    if (!_isEditing || widget.group?.id == null) return;

    // 1. Verify that the user's personal net balance in this group is settled
    final netGroupBalance = await _ledgerService.getGroupNetBalance(
      groupId: widget.group!.id!,
      currentUserId: _currentUserId,
      currentUserName: _currentUserName,
    );

    if (netGroupBalance.abs() > 0.009) {
      HapticFeedback.vibrate();
      if (mounted) {
        context.showSnackBar(
          "Please settle your balance in this group before clearing data.",
          type: SnackBarType.error,
        );
      }
      return;
    }

    // 2. Destructive confirmation dialog
    final confirmed = await AppAlertDialog.show(
      context,
      title: "Clear Group History?",
      message:
          "This will clear past transactions from your view in ${widget.group!.title}. Other members will still see their history.",
      confirmText: "Clear Data",
      cancelText: "Cancel",
      isDestructive: true,
    );

    if (confirmed != true || !mounted) return;

    try {
      await _ledgerService.clearGroupHistoryForUser(
        groupId: widget.group!.id!,
        userId: _currentUserId,
      );

      if (mounted) {
        HapticFeedback.selectionClick();
        context.showSnackBar(
          "History cleared for ${widget.group!.title}",
          type: SnackBarType.success,
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      debugPrint("Error clearing group history: $e");
      if (mounted) {
        context.showSnackBar(
          "Failed to clear group history: $e",
          type: SnackBarType.error,
        );
      }
    }
  }

  Widget _buildSettlementSection() {
    final colors = context.colors;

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
              fontWeight: FontWeight.w500,
              letterSpacing: 0.5,
            ),
          ),
        ),
        _buildCardContainer([
          // 1. Settle My Share Tile
          TactileWrapper(
            enableHaptics: true,
            onTap: _isSettling ? null : _handleSettleMyShare,
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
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
                          "Settle My Share",
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Clear only what you owe or are owed",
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

          // 2. Settle All Balances Tile
          TactileWrapper(
            enableHaptics: true,
            onTap: _isSettling ? null : _handleSettleAllBalances,
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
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
                    'assets/icons/addtransaction/group_add.svg',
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
                          "Settle All Balances",
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Minimize group debts and bring everyone to 0.00",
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

          // 3. Clear Data Tile
          TactileWrapper(
            enableHaptics: true,
            onTap: _handleClearGroupData,
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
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
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Wipe all transactions and history in this group",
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



    Widget _buildCardContainer(List<Widget> children) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6),
      clipBehavior: Clip.antiAlias,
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
      indent: 12,
      endIndent: 12,
    );
  }


  Widget _buildInlineBadgeSelector() {
    final colors = context.colors;
    const double tileDiameter = 52.0;
    const double itemSpacing = 10.0;
    const double iconDisplaySize = 38.0;
    const double horizontalPadding = 20.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        const double itemStride = tileDiameter + itemSpacing;

        // 1. Exact total width: (2 * padding) + (all tile widths) + (all separator gaps)
        final double totalContentWidth =
            (2 * horizontalPadding) +
            (AvatarConstants.totalGroupAvatars * tileDiameter) +
            ((AvatarConstants.totalGroupAvatars - 1) * itemSpacing);

        // 2. Maximum allowable scroll extent
        final double maxScrollExtent =
            (totalContentWidth - constraints.maxWidth).clamp(
              0.0,
              double.infinity,
            );

        // 3. Compute offset to center the selected badge
        final double targetOffset =
            horizontalPadding +
            (_selectedBadgeIndex * itemStride) +
            (tileDiameter / 2) -
            (constraints.maxWidth / 2);

        // 4. Firmly clamp initial scroll offset between 0.0 and maxScrollExtent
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
            physics:
                const ClampingScrollPhysics(), // Clamps scroll to the hard edges
            padding: const EdgeInsets.symmetric(horizontal: horizontalPadding),
            itemCount: AvatarConstants.totalGroupAvatars,
            separatorBuilder: (_, __) => const SizedBox(width: itemSpacing),
            itemBuilder: (context, index) {
              final isSelected = index == _selectedBadgeIndex;

              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _selectedBadgeIndex = index;
                    _isPickerOpen = false; // Collapses immediately on selection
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
                      avatarIndex: index,
                      fallbackName: 'Group',
                      size: iconDisplaySize,
                      isGroup: true,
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

    Widget _buildCreateGroupMembersList() {
    final colors = context.colors;
    final totalCount = _allDeviceContacts.length + 1;

    return _buildCardContainer(
      List.generate(totalCount * 2 - 1, (index) {
        if (index.isOdd) return _buildDivider();

        final itemIndex = index ~/ 2;

        // Current user (Self) tile - always selected, no click interaction
        if (itemIndex == 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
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
                    width: 32,
                    height: 32,
                    child: AppAvatar(
                      avatarIndex: _currentUserAvatarId,
                      fallbackName: _currentUserName,
                      size: 32,
                      isGroup: false,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    "$_currentUserName (You)",
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: colors.hero,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: colors.hero,
                      width: 1.5,
                    ),
                  ),
                  child: const Icon(Icons.check, size: 14, color: Colors.white),
                ),
              ],
            ),
          );
        }

        // Contact selection tiles with TactileWrapper
        final contact = _allDeviceContacts[itemIndex - 1];
        final isSelected = _selectedContactUserIds.contains(contact.userId);

        return TactileWrapper(
          enableHaptics: true,
          onTap: () {
            setState(() {
              if (isSelected) {
                _selectedContactUserIds.remove(contact.userId);
              } else {
                _selectedContactUserIds.add(contact.userId);
              }
            });
          },
          builder: (context, isActive) => AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            decoration: BoxDecoration(
              color: isActive
                  ? colors.cardLight.withValues(alpha: 0.5)
                  : colors.cardLight.withValues(alpha: 0.0),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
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
                    width: 32,
                    height: 32,
                    child: AppAvatar(
                      avatarIndex: contact.avatarId,
                      fallbackName: contact.displayName,
                      size: 32,
                      isGroup: false,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        contact.displayName,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (contact.customNickname.isNotEmpty &&
                          contact.originalName.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          contact.originalName,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 50),
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: isSelected ? colors.hero : Colors.transparent,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected
                          ? colors.hero
                          : colors.textSecondary.withValues(alpha: 0.4),
                      width: 1.5,
                    ),
                  ),
                  child: isSelected
                      ? const Icon(Icons.check, size: 14, color: Colors.white)
                      : null,
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

   Widget _buildEditGroupMembersList() {
    final colors = context.colors;

    final activeMembers = _currentGroupMembers.where((m) {
      return _selectedContactUserIds.contains(m.userId) ||
          _isCurrentUser(m.userId, m.displayName);
    }).toList();

    activeMembers.sort((a, b) {
      final aSelf = _isCurrentUser(a.userId, a.displayName);
      final bSelf = _isCurrentUser(b.userId, b.displayName);
      if (aSelf && !bSelf) return -1;
      if (!aSelf && bSelf) return 1;
      return a.displayName.compareTo(b.displayName);
    });

    final List<Widget> cardChildren = [];

    if (activeMembers.isEmpty) {
      cardChildren.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Center(
            child: Text(
              "No members in this group.",
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
          ),
        ),
      );
    } else {
      for (int i = 0; i < activeMembers.length; i++) {
        if (i > 0) cardChildren.add(_buildDivider());

        final member = activeMembers[i];
        final isSelf = _isCurrentUser(member.userId, member.displayName);
        final displayName = isSelf
            ? "$_currentUserName (You)"
            : member.displayName;
        final memberAvatarId = isSelf
            ? _currentUserAvatarId
            : _allDeviceContacts
                  .cast<ContactModel?>()
                  .firstWhere(
                    (c) => c?.userId == member.userId,
                    orElse: () => null,
                  )
                  ?.avatarId;

        cardChildren.add(
          TactileWrapper(
            enableHaptics: !isSelf,
            onTap: isSelf ? null : () => _handleMemberRowTap(member),
            builder: (context, isActive) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
              decoration: BoxDecoration(
                color: isActive && !isSelf
                    ? colors.cardLight.withValues(alpha: 0.5)
                    : colors.cardLight.withValues(alpha: 0.0),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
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
                      width: 32,
                      height: 32,
                      child: AppAvatar(
                        avatarIndex: memberAvatarId,
                        fallbackName: member.displayName,
                        size: 32,
                        isGroup: false,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      displayName,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (!isSelf)
                    TactileWrapper(
                      enableHaptics: true,
                      onTap: () => _handleRemoveGroupMember(member),
                      builder: (context, isTrashActive) => AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: isTrashActive
                              ? colors.redLight
                              : colors.redLight.withValues(alpha: 0),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: SvgPicture.asset(
                          'assets/icons/components/trash.svg',
                          width: 18,
                          height: 18,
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
          ),
        );
      }
    }

    // Bottom "+ Add Member" row inside the card
    cardChildren.add(_buildDivider());
    cardChildren.add(
      TactileWrapper(
        enableHaptics: true,
        onTap: _openAddMemberSheet,
        builder: (context, isActive) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          decoration: BoxDecoration(
            color: isActive
                ? colors.cardLight.withValues(alpha: 0.5)
                : colors.cardLight.withValues(alpha: 0.0),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.hero.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.add_rounded,
                  size: 22,
                  color: colors.hero,
                ),
              ),
              const SizedBox(width: 14),
              Text(
                "Add Member",
                style: TextStyle(
                  color: colors.hero,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return _buildCardContainer(cardChildren);
  }


  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool canSubmit = _nameController.text.trim().isNotEmpty;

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
                // 1. Stack: Back (left), Trash (right), and Centered Avatar with Name & Inline Slider
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.topCenter,
                    children: [
                      // Centered content: Avatar -> Inline Slider (when open) -> Group Name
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
                                        avatarIndex: _selectedBadgeIndex,
                                        fallbackName:
                                            _nameController.text
                                                .trim()
                                                .isNotEmpty
                                            ? _nameController.text.trim()
                                            : (_isEditing
                                                  ? widget.group!.title
                                                  : "Group"),
                                        size: 62,
                                        isGroup: true,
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

                            // Inline Avatar Slider expands directly below the avatar
                            AnimatedSize(
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeInOut,
                              child: _isPickerOpen
                                  ? _buildInlineBadgeSelector()
                                  : const SizedBox.shrink(),
                            ),

                            const SizedBox(height: 12),

                            // Centered Group Name TextField with "Group Name" hint
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              child: TextField(
                                controller: _nameController,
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
                                  hintText: "Group Name",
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
                            if (_isEditing)
                              TactileWrapper(
                                enableHaptics: true,
                                onTap: _confirmDeleteGroup,
                                builder: (context, isActive) =>
                                    AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 150,
                                      ),
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: isActive
                                            ? colors.redLight
                                            : colors.redLight.withValues(
                                                alpha: 0,
                                              ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: SvgPicture.asset(
                                        'assets/icons/components/exit.svg',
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
                              const SizedBox(width: 36),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 2. Members Section
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _isEditing ? "GROUP MEMBERS" : "SELECT MEMBERS",
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.5,
                        ),
                      ),
                      Text(
                        "${_selectedContactUserIds.length} members",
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
                if (_isLoadingContacts)
                  Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.hero,
                      ),
                    ),
                  )
                else if (!_isEditing && _allDeviceContacts.isEmpty)
                  _buildCardContainer([
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 24,
                      ),
                      child: Center(
                        child: Text(
                          "No contacts available.\nAdd contacts first to include them in groups.",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ])
                else
                  _isEditing
                      ? _buildEditGroupMembersList()
                      : _buildCreateGroupMembersList(),

                // 3. Settlement Section (Edit mode only)
                if (_isEditing) ...[
                  const SizedBox(height: 24),
                  _buildSettlementSection(),
                ],

                // 4. Action Button (Inside scroll view at the bottom)
                Padding(
                  padding: const EdgeInsets.only(top: 24, bottom: 20),
                  child: Center(
                    child: SizedBox(
                      width: 100,
                      height: 38,
                      child: TactileWrapper(
                        enableHaptics: canSubmit && !_isSubmitting,
                        onTap: canSubmit && !_isSubmitting
                            ? _handleSubmit
                            : null,
                        builder: (context, isActive) => AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeInOut,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: !canSubmit || _isSubmitting
                                ? colors.cardLight
                                : (isActive ? colors.heroLight : colors.hero),
                            borderRadius: BorderRadius.circular(999),
                            border: !canSubmit || _isSubmitting
                                ? Border.all(
                                    color: colors.cardLight,
                                    width: 1.0,
                                  )
                                : null,
                          ),
                          child: _isSubmitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _isEditing ? "Save" : "Create",
                                  style: TextStyle(
                                    color: !canSubmit || _isSubmitting
                                        ? colors.textPrimary
                                        : Colors.white,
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

  Future<void> _handleMemberRowTap(GroupMemberModel member) async {
    if (_isCurrentUser(member.userId, member.displayName)) return;

    HapticFeedback.selectionClick();

    final savedContact = _allDeviceContacts.cast<ContactModel?>().firstWhere(
      (c) => c?.userId == member.userId && c?.id != null,
      orElse: () => null,
    );

    if (savedContact != null) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => IndividualLedgerDetailScreen(
            contactId: savedContact.id ?? '',
            contactName: savedContact.displayName,
            currentUserName: _currentUserName,
            avatarId: savedContact.avatarId, // <-- PASS IT HERE
          ),
        ),
      );
      await _loadInitialData();
    } else {
      final shouldConnect = await AppAlertDialog.show(
        context,
        title: "Connect with ${member.displayName}?",
        message:
            "You need to connect with ${member.displayName} using their share code before logging 1-on-1 expenses.",
        confirmText: "Connect User",
        cancelText: "Not Now",
        isDestructive: false,
      );

      if (shouldConnect == true && mounted) {
        final connected = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => const ConnectUserScreen(),
          ),
        );

        if (connected == true && mounted) {
          SyncService.onDataChanged.value++;
          await _loadInitialData();
        }
      }
    }
  }

  Future<void> _openAddMemberSheet() async {
    if (!_isEditing || widget.group?.id == null) return;

    if (await _hasUnsettledGroupBalances()) {
      HapticFeedback.vibrate();
      if (mounted) {
        context.showSnackBar(
          "Settle all group balances before adding a member.",
          type: SnackBarType.error,
        );
      }
      return;
    }

    final availableContacts = _allDeviceContacts
        .where((c) => !_selectedContactUserIds.contains(c.userId))
        .toList();

    if (availableContacts.isEmpty) {
      if (mounted) {
        context.showSnackBar(
          "All your contacts are already in this group.",
          type: SnackBarType.info,
        );
      }
      return;
    }

    final colors = context.colors;

    await showModalBottomSheet(
  context: context,
  backgroundColor: Colors.transparent,
  elevation: 0,
  isScrollControlled: true,
  builder: (sheetCtx) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 16,
        ),
        child: Container(
          clipBehavior: Clip.antiAlias,
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetCtx).size.height * 0.75,
          ),
          padding: const EdgeInsets.symmetric(vertical: 16),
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
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  "Add Member",
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: availableContacts.length,
                  separatorBuilder: (_, __) => _buildDivider(),
                  itemBuilder: (_, index) {
                    final contact = availableContacts[index];
                    return TactileWrapper(
                      enableHaptics: true,
                      onTap: () {
                        final now = DateTime.now();
                        setState(() {
                          _selectedContactUserIds.add(contact.userId);
                          _currentGroupMembers.add(
                            GroupMemberModel(
                              groupId: widget.group!.id!,
                              userId: contact.userId,
                              displayName: contact.displayName,
                              joinedAt: now,
                            ),
                          );
                        });
                        Navigator.pop(sheetCtx);
                      },
                      builder: (context, isActive) => AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: isActive
                              ? colors.cardLight.withValues(alpha: 0.5)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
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
                                width: 32,
                                height: 32,
                                child: AppAvatar(
                                  avatarIndex: contact.avatarId,
                                  fallbackName: contact.displayName,
                                  size: 32,
                                  isGroup: false,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                contact.displayName,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.add_circle_outline_rounded,
                              color: colors.hero,
                              size: 20,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  },
);
  
  }

  Future<bool> _hasUnsettledGroupBalances() async {
    if (!_isEditing || widget.group?.id == null) return false;

    final balancesMap = await _ledgerService.getGroupBalancesMap(
      widget.group!.id!,
    );
    return balancesMap.values.any((balance) => balance.abs() > 0.009);
  }


  Future<void> _handleRemoveGroupMember(GroupMemberModel member) async {
    HapticFeedback.selectionClick();

    if (await _hasUnsettledGroupBalances()) {
      HapticFeedback.vibrate();
      if (mounted) {
        context.showSnackBar(
          "Settle all group balances before removing a member.",
          type: SnackBarType.error,
        );
      }
      return;
    }

    final shouldRemove = await AppAlertDialog.show(
      context,
      title: "Remove Member?",
      message:
          "Are you sure you want to remove ${member.displayName} from this group?",
      confirmText: "Remove",
      cancelText: "Cancel",
      isDestructive: true,
    );

    if (shouldRemove == true && mounted) {
      setState(() {
        _selectedContactUserIds.remove(member.userId);
        _currentGroupMembers.removeWhere((m) => m.userId == member.userId);
      });

      context.showSnackBar(
        "${member.displayName} removed from group",
        type: SnackBarType.info,
      );
    }
  }
}
