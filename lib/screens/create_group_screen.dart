/*import 'package:expilio_v2/models/group_member_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../constants/app_colors.dart';
import '../database/database_helper.dart';
import '../models/contact.dart';
import '../models/group.dart';
import '../services/ledger_service.dart';
import '../services/sync_service.dart';
import '../widgets/app_snackbar.dart';

class CreateGroupScreen extends StatefulWidget {
  const CreateGroupScreen({super.key});

  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  final TextEditingController _nameController = TextEditingController();
  final FocusNode _nameFocusNode = FocusNode();
  final LedgerService _ledgerService = LedgerService();

  bool _isBackHovered = false;
  bool _isCreateHovered = false;
  bool _isLoadingContacts = true;
  bool _isSubmitting = false;

  // Preset badge icons matching the Main Ledger group badges
  final List<String> _badgePresets = [
    '🏖️',
    '🏠',
    '🍕',
    '🍻',
    '✈️',
    '⛺',
    '🎉',
    '🛍️',
  ];
  int _selectedBadgeIndex = 0;
  // Real contacts loaded from SQLite database
  List<ContactModel> _availableContacts = [];

  // Selected contact userIds (remote Firebase UIDs)
  final Set<String> _selectedContactUserIds = {};

  @override
  void initState() {
    super.initState();
    _selectedBadgeIndex = 0;
    _loadContacts();
  }

  Future<void> _loadContacts() async {
    try {
      final contacts = await _ledgerService.getContacts();
      if (!mounted) return;
      setState(() {
        _availableContacts = contacts;
        _isLoadingContacts = false;
      });
    } catch (e) {
      debugPrint("Error loading contacts in CreateGroupScreen: $e");
      if (!mounted) return;
      setState(() => _isLoadingContacts = false);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameFocusNode.dispose();
    super.dispose();
  }

  Widget _buildCardContainer(List<Widget> children) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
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



  Future<void> _createGroup() async {
    final title = _nameController.text.trim();
    if (title.isEmpty) return;

    setState(() => _isSubmitting = true);

    try {
      // 1. Fetch current user session
      final session = await DatabaseHelper.instance.getActiveUserSession();
      final currentUserId = session?['id'] as String? ?? 'local_user';
      final currentUserName = session?['display_name'] as String? ?? 'You';

      final now = DateTime.now();
      final List<GroupMemberModel> members = [];

      // 2. Add current user as member
      members.add(
        GroupMemberModel(
          groupId: '', // Assigned in DatabaseHelper.insertGroup
          userId: currentUserId,
          displayName: currentUserName,
          joinedAt: now,
        ),
      );

      // 3. Add selected contacts as members
      for (final contact in _availableContacts) {
        if (_selectedContactUserIds.contains(contact.userId)) {
          members.add(
            GroupMemberModel(
              groupId: '',
              userId: contact.userId,
              displayName: contact.displayName,
              joinedAt: now,
            ),
          );
        }
      }

      // 4. Persist group and members in SQLite
      await _ledgerService.createGroup(
        title: title,
        badgeEmojiIndex: _selectedBadgeIndex, // Pass the integer index (e.g. 0, 1, 2...)
        createdBy: currentUserId,
        members: members,
      );

      // 5. Trigger sync queue
      SyncService().processSyncQueue();

      HapticFeedback.lightImpact();
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      debugPrint("Error creating group: $e");
      if (mounted) {
        setState(() => _isSubmitting = false);
        context.showSnackBar(
          "Failed to create group: $e",
          type: SnackBarType.error,
        );
      }
    }
  }



  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool canCreate = _nameController.text.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.only(top: 14, bottom: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 1. Top Bar
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: SizedBox(
                        height: 38,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                onEnter: (_) =>
                                    setState(() => _isBackHovered = true),
                                onExit: (_) =>
                                    setState(() => _isBackHovered = false),
                                child: GestureDetector(
                                  onTap: () => Navigator.pop(context),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: _isBackHovered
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
                              ),
                            ),
                            Text(
                              "Create New Group",
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 24),

                    // 2. Group Badge Selector
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        "CHOOSE ICON BADGE",
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 52,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: _badgePresets.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final emoji = _badgePresets[index];
                          final isSelected = index == _selectedBadgeIndex; // <-- check index

                          return GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedBadgeIndex = index); // <-- save index
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              width: 50,
                              height: 50,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? colors.hero.withOpacity(0.15)
                                    : colors.card,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isSelected
                                      ? colors.hero
                                      : colors.cardLight.withValues(alpha: 0.8),
                                  width: isSelected ? 2.0 : 1.0,
                                ),
                              ),
                              child: Text(
                                emoji,
                                style: const TextStyle(fontSize: 22),
                              ),
                            ),
                          );
                        },
                      ),
                    ),

                    const SizedBox(height: 24),

                    // 3. Group Name Input
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        "GROUP NAME",
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: colors.card,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Text(
    _badgePresets[_selectedBadgeIndex],
    style: const TextStyle(fontSize: 20),
  ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _nameController,
                                focusNode: _nameFocusNode,
                                textCapitalization: TextCapitalization.words,
                                onChanged: (_) => setState(() {}),
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                                decoration: InputDecoration(
                                  hintText: "e.g., Goa Trip 2026, Flat 402",
                                  hintStyle: TextStyle(
                                    color: colors.textHint,
                                    fontSize: 14,
                                    fontWeight: FontWeight.normal,
                                  ),
                                  border: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 28),

                    // 4. Add Members Section
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "ADD MEMBERS",
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                            ),
                          ),
                          Text(
                            "${_selectedContactUserIds.length} selected",
                            style: TextStyle(
                              color: colors.hero,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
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
                    else if (_availableContacts.isEmpty)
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
                      _buildCardContainer(
                        List.generate(
                          _availableContacts.length * 2 - 1,
                          (index) {
                            if (index.isOdd) return _buildDivider();
                            final contact = _availableContacts[index ~/ 2];
                            final isSelected = _selectedContactUserIds
                                .contains(contact.userId);
                            final displayName = contact.displayName;

                            return Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    if (isSelected) {
                                      _selectedContactUserIds.remove(contact.userId);
                                    } else {
                                      _selectedContactUserIds.add(contact.userId);
                                    }
                                  });
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: colors.cardLight,
                                          shape: BoxShape.circle,
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          displayName.isNotEmpty
                                              ? displayName[0].toUpperCase()
                                              : '?',
                                          style: TextStyle(
                                            color: colors.textPrimary,
                                            fontSize: 14,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              displayName,
                                              style: TextStyle(
                                                color: colors.textPrimary,
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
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
                                        duration:
                                            const Duration(milliseconds: 150),
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? colors.hero
                                              : Colors.transparent,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: isSelected
                                                ? colors.hero
                                                : colors.textSecondary
                                                    .withValues(alpha: 0.4),
                                            width: 1.5,
                                          ),
                                        ),
                                        child: isSelected
                                            ? const Icon(
                                                Icons.check,
                                                size: 14,
                                                color: Colors.white,
                                              )
                                            : null,
                                      ),
                                    ],
                                  ),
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

            // 5. Create Group Action Button
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: MouseRegion(
                cursor: canCreate && !_isSubmitting
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                onEnter: (_) => setState(() => _isCreateHovered = true),
                onExit: (_) => setState(() => _isCreateHovered = false),
                child: AnimatedContainer(
                  height: 44,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeInOut,
                  decoration: BoxDecoration(
                    color: !canCreate || _isSubmitting
                        ? colors.hero.withOpacity(0.4)
                        : (_isCreateHovered ? colors.heroLight : colors.hero),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      elevation: 0,
                      shadowColor: Colors.transparent,
                      backgroundColor: Colors.transparent,
                      surfaceTintColor: Colors.transparent,
                      overlayColor: Colors.transparent,
                      minimumSize: const Size(double.infinity, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: canCreate && !_isSubmitting ? _createGroup : null,
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            "Create Group",
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}*/