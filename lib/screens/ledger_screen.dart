import 'package:expilio_v2/screens/edit_group_screen.dart';
import 'package:expilio_v2/services/sync_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../constants/app_colors.dart';
import '../constants/avatar_constants.dart'; // <-- ADD THIS
import 'profile/ProfileScreen.dart';

// Add these two imports alongside your other imports:
import 'connect_user_screen.dart';
import 'ledger_individual_screen.dart';

import 'create_group_screen.dart';
import 'ledger_group_screen.dart';

import '../models/contact.dart';
import '../models/group.dart';
import '../services/ledger_service.dart';
import '../database/database_helper.dart';

import '../constants/currency_constants.dart';
import '../services/preference_service.dart';
import '../database/database_helper.dart';

import 'package:firebase_auth/firebase_auth.dart';
import '../widgets/tactile_wrapper.dart';

// Mock model types for UI display (swap with real models when wiring the backend)
class IndividualLedgerItem {
  final String id;
  final String name;
  final int? avatarId;
  final double amount; // Positive: owes you, Negative: you owe, 0: settled

  const IndividualLedgerItem({
    required this.id,
    required this.name,
    this.avatarId,
    required this.amount,
  });
}

class GroupLedgerItem {
  final String id;
  final String title;
  final String badgeEmoji;
  final int memberCount;
  final double amount; // Positive: you're owed, Negative: you owe, 0: settled

  const GroupLedgerItem({
    required this.id,
    required this.title,
    required this.badgeEmoji,
    required this.memberCount,
    required this.amount,
  });
}

class MainLedgerScreen extends StatefulWidget {
  const MainLedgerScreen({super.key});

  @override
  State<MainLedgerScreen> createState() => _MainLedgerScreenState();
}

class _MainLedgerScreenState extends State<MainLedgerScreen> {
  // Active Tab: 0 -> Individual, 1 -> Group
  int _selectedTabIndex = 0;

  final LedgerService _ledgerService = LedgerService();

  bool _isLoading = true;
  String _currentUserId = '';
  String _currentUserName = 'Me';

  String _activeCurrencyCode = "USD";
  String _activeCurrencySymbol = "\$";
  double _activeCurrencyRate = 1.0;

  List<ContactModel> _contacts = [];
  Map<String, double> _contactBalances = {}; // contactId -> net balance
  Map<String, int> _contactUnseenCounts = {}; // contactId -> unseen count

  List<GroupModel> _groups = [];
  Map<String, double> _groupBalances = {}; // groupId -> net balance
  Map<String, int> _groupUnseenCounts = {}; // groupId -> unseen count

  late PageController _tabPageController;
  double _horizontalDragDelta = 0.0;

  void _onDataChanged() {
    if (mounted) {
      _loadCurrency();
      _loadLedgerData();
    }
  }

  @override
  void initState() {
    super.initState();
    _tabPageController = PageController(initialPage: _selectedTabIndex);
    _loadCurrency();
    _loadLedgerData(showLoader: true);
    SyncService.onDataChanged.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    SyncService.onDataChanged.removeListener(_onDataChanged);
    _tabPageController.dispose();
    super.dispose();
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

  Future<void> _loadLedgerData({bool showLoader = false}) async {
    if (showLoader) {
      setState(() => _isLoading = true);
    }

    final session = await DatabaseHelper.instance.getActiveUserSession();
    final authUid = FirebaseAuth.instance.currentUser?.uid;
    _currentUserId = authUid ?? session?['id'] as String? ?? 'local_user';
    _currentUserName =
        FirebaseAuth.instance.currentUser?.displayName ??
        session?['display_name'] as String? ??
        'You';

    final contacts = await _ledgerService.getContacts();
    final groups = await _ledgerService.getGroups();

    final Map<String, double> contactBalMap = {};
    final Map<String, int> contactUnseenMap = {};
    for (final c in contacts) {
      if (c.id != null) {
        contactBalMap[c.id!] = await _ledgerService.getContactNetBalance(
          contactId: c.id!,
          currentUserId: _currentUserId,
        );
        contactUnseenMap[c.id!] = await DatabaseHelper.instance
            .getUnseenSharedTxCountForContact(
              contactId: c.id!,
              currentUserId: _currentUserId,
            );
      }
    }

    final Map<String, double> groupBalMap = {};
    final Map<String, int> groupUnseenMap = {};
    for (final g in groups) {
      if (g.id != null) {
        groupBalMap[g.id!] = await _ledgerService.getGroupNetBalance(
          groupId: g.id!,
          currentUserId: _currentUserId,
          currentUserName: _currentUserName, // 👈 Passed currentUserName
        );
        groupUnseenMap[g.id!] = await DatabaseHelper.instance
            .getUnseenSharedTxCountForGroup(
              groupId: g.id!,
              currentUserId: _currentUserId,
            );
      }
    }

    if (!mounted) return;
    setState(() {
      _contacts = contacts;
      _contactBalances = contactBalMap;
      _contactUnseenCounts = contactUnseenMap;
      _groups = groups;
      _groupBalances = groupBalMap;
      _groupUnseenCounts = groupUnseenMap;
      _isLoading = false;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tabPageController.hasClients) {
        final currentPage = _tabPageController.page?.round() ?? 0;
        if (currentPage != _selectedTabIndex) {
          _tabPageController.jumpToPage(_selectedTabIndex);
        }
      }
    });
  }

  /*// Placeholder UI mock data
  final List<IndividualLedgerItem> _individualItems = const [
    IndividualLedgerItem(id: '1', name: 'Shubham', amount: 35.00),
    IndividualLedgerItem(id: '2', name: 'Rahul', amount: -12.50),
    IndividualLedgerItem(id: '3', name: 'Priya', amount: 0.00),
    IndividualLedgerItem(id: '4', name: 'Ankit', amount: 80.00),
  ];

  final List<GroupLedgerItem> _groupItems = const [
    GroupLedgerItem(
      id: 'g1',
      title: 'Goa Trip 2026',
      badgeEmoji: '🏖️',
      memberCount: 4,
      amount: 120.00,
    ),
    GroupLedgerItem(
      id: 'g2',
      title: 'Flat 402',
      badgeEmoji: '🏠',
      memberCount: 3,
      amount: -45.00,
    ),
    GroupLedgerItem(
      id: 'g3',
      title: 'Friday Dinners',
      badgeEmoji: '🍕',
      memberCount: 5,
      amount: 0.00,
    ),
  ];
*/
  // --- Sub-widgets & Builders ---

  Widget _buildCardContainer(List<Widget> children) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6),
      clipBehavior: Clip
          .antiAlias, // Ensures the hover pill clips to the card's 20px corners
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

  Widget _buildFullWidthDivider() {
    return Divider(
      height: 1,
      thickness: 1,
      color: context.colors.cardLight.withValues(alpha: 0.6),
    );
  }

  Widget _buildUnseenPill(int count) {
    if (count <= 0) return const SizedBox.shrink();
    final colors = context.colors;
    final label = count > 99 ? '99+' : count.toString();

    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.hero,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          height: 1.1,
        ),
      ),
    );
  }

  Widget _buildFloatingActionButton() {
    final colors = context.colors;
    final isGroup = _selectedTabIndex == 1;

    final iconPath = isGroup
        ? 'assets/icons/addtransaction/group_add.svg'
        : 'assets/icons/addtransaction/user_add.svg';

    return TactileWrapper(
      enableHaptics: true,
      onTap: () async {
        if (isGroup) {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const EditGroupScreen()),
          );
        } else {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ConnectUserScreen()),
          );
        }
        _loadLedgerData();
      },
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeInOut,
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: isActive ? colors.heroLight : colors.hero,
          shape: BoxShape.circle,
        ),
        child: Center(
          child: SvgPicture.asset(
            iconPath,
            width: 22,
            height: 22,
            colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
          ),
        ),
      ),
    );
  }

  Widget _buildTabToggle() {
    final colors = context.colors;
    final tabs = ["Individual", "Group"];

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: SizedBox(
        width: double.infinity,
        height: 38,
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
                final tabWidth = constraints.maxWidth / tabs.length;

                return Stack(
                  children: [
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeInOutCubic,
                      left: _selectedTabIndex * tabWidth,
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
                    Row(
                      children: tabs.asMap().entries.map((entry) {
                        final index = entry.key;
                        final title = entry.value;
                        final isSelected = _selectedTabIndex == index;

                        return Expanded(
                          child: TactileWrapper(
                            enableHaptics: true,
                            onTap: () {
                              setState(() => _selectedTabIndex = index);
                              if (_tabPageController.hasClients) {
                                _tabPageController.animateToPage(
                                  index,
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                );
                              }
                            },
                            builder: (context, isActive) => Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? (isActive
                                          ? Colors.white.withValues(alpha: 0.14)
                                          : Colors.transparent)
                                    : (isActive
                                          ? colors.cardLight.withValues(
                                              alpha: 0.5,
                                            )
                                          : Colors.transparent),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                title,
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
    );
  }

  Widget _buildTopActionButton() {
    final colors = context.colors;
    final isGroupTab = _selectedTabIndex == 1;
    final buttonLabel = isGroupTab
        ? "+ Create New Group"
        : "+ Add New User / Contact";

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        height: 44,
        width: double.infinity,
        child: TactileWrapper(
          enableHaptics: true,
          onTap: () {
            if (isGroupTab) {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const EditGroupScreen()),
              );
            } else {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ConnectUserScreen()),
              );
            }
          },
          builder: (context, isActive) => AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeInOut,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isActive ? colors.heroLight : colors.hero,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              buttonLabel,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIndividualRow(ContactModel contact) {
    final colors = context.colors;

    // Convert base amount (USD) to active currency
    final baseAmount = _contactBalances[contact.id] ?? 0.0;
    final amount = _activeCurrencyRate > 0
        ? baseAmount / _activeCurrencyRate
        : baseAmount;

    final Color amountColor;

    if (amount > 0.009) {
      amountColor = colors.income;
    } else if (amount < -0.009) {
      amountColor = colors.expense;
    } else {
      amountColor = colors.textSecondary;
    }

    final formattedAmount = amount.abs() <= 0.009
        ? "$_activeCurrencySymbol 0.00"
        : "${amount > 0 ? '+' : '-'}$_activeCurrencySymbol${amount.abs().toStringAsFixed(2)}";

    return TactileWrapper(
      enableHaptics: true,
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => IndividualLedgerDetailScreen(
              contactId: contact.id ?? '',
              contactName: contact.displayName,
              currentUserName: _currentUserName,
            ),
          ),
        );
        _loadLedgerData();
      },
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: double.infinity,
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
                      contact.customNickname != contact.originalName) ...[
                    const SizedBox(height: 2),
                    Text(
                      contact.originalName,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formattedAmount,
                  style: TextStyle(
                    color: amountColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                _buildUnseenPill(_contactUnseenCounts[contact.id] ?? 0),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupRow(GroupModel group) {
    final colors = context.colors;

    // 1. Read base amount (USD) and convert to active currency
    final baseAmount = _groupBalances[group.id] ?? 0.0;
    final amount = _activeCurrencyRate > 0
        ? baseAmount / _activeCurrencyRate
        : baseAmount;

    final Color amountColor;

    if (amount > 0.009) {
      amountColor = colors.income;
    } else if (amount < -0.009) {
      amountColor = colors.expense;
    } else {
      amountColor = colors.textSecondary;
    }

    // 2. Format with dynamic active currency symbol
    final formattedAmount = amount.abs() <= 0.009
        ? "$_activeCurrencySymbol 0.00"
        : "${amount > 0 ? '+' : '-'}$_activeCurrencySymbol${amount.abs().toStringAsFixed(2)}";

    return TactileWrapper(
      enableHaptics: true,
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => GroupDetailScreen(
              groupId: group.id ?? '',
              groupTitle: group.title,
              badgeEmojiIndex: group.badgeEmojiIndex,
            ),
          ),
        );
        _loadLedgerData();
      },
      builder: (context, isActive) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        decoration: BoxDecoration(
          color: isActive
              ? colors.cardLight.withValues(alpha: 0.5)
              : colors.cardLight.withValues(alpha: 0.0),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            // Exact same avatar container as _buildIndividualRow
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
                  avatarIndex: group.badgeEmojiIndex,
                  fallbackName: group.title,
                  size: 32,
                  isGroup: true,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    group.title,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "${group.members.length} members",
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formattedAmount,
                  style: TextStyle(
                    color: amountColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                _buildUnseenPill(_groupUnseenCounts[group.id] ?? 0),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.background,
      floatingActionButton: _buildFloatingActionButton(),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 14),

            // 1. Unified Single Top Bar: [Settings] + [Toggle]
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                height: 38,
                child: Row(
                  children: [
                    // Settings button pinned to the left
                    TactileWrapper(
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
                              ? colors.cardLight
                              : colors.cardLight.withValues(alpha: 0),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: SvgPicture.asset(
                          'assets/icons/settings.svg',
                          width: 20,
                          height: 20,
                          colorFilter: ColorFilter.mode(
                            colors.textPrimary,
                            BlendMode.srcIn,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(width: 8),

                    // Centered toggle that shrinks cleanly on narrow widths
                    Expanded(child: Center(child: _buildTabToggle())),

                    const SizedBox(width: 44),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),
            _buildFullWidthDivider(),

            // 2. Ledger Content Pages (Threshold-gated switch, no live slide or bounce)
            Expanded(
              child: _isLoading
                  ? Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: colors.hero,
                      ),
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragStart: (_) {
                        _horizontalDragDelta = 0.0;
                      },
                      onHorizontalDragUpdate: (details) {
                        // Block drag when already on Group (1) and dragging left/right past end
                        if (_selectedTabIndex == 1 && details.delta.dx < 0) {
                          return;
                        }
                        // Block drag when already on Individual (0) and dragging right past start
                        if (_selectedTabIndex == 0 && details.delta.dx > 0) {
                          return;
                        }
                        _horizontalDragDelta += details.delta.dx;
                      },
                      onHorizontalDragEnd: (_) {
                        const double threshold = 72.0;
                        int? nextIndex;

                        // Swipe left (negative delta) -> Individual (0) to Group (1)
                        if (_selectedTabIndex == 0 &&
                            _horizontalDragDelta <= -threshold) {
                          nextIndex = 1;
                        }
                        // Swipe right (positive delta) -> Group (1) to Individual (0)
                        else if (_selectedTabIndex == 1 &&
                            _horizontalDragDelta >= threshold) {
                          nextIndex = 0;
                        }

                        _horizontalDragDelta = 0.0;

                        if (nextIndex != null &&
                            nextIndex != _selectedTabIndex) {
                          setState(() => _selectedTabIndex = nextIndex!);
                          if (_tabPageController.hasClients) {
                            _tabPageController.animateToPage(
                              nextIndex,
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                            );
                          }
                        }
                      },
                      onHorizontalDragCancel: () {
                        _horizontalDragDelta = 0.0;
                      },
                      child: PageView(
                        controller: _tabPageController,
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          // Page 0: Individual
                          _contacts.isEmpty
                              ? Center(
                                  child: Text(
                                    "No contacts yet",
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                )
                              : SingleChildScrollView(
                                  physics: const ClampingScrollPhysics(),
                                  padding: const EdgeInsets.only(
                                    top: 4,
                                    bottom: 80,
                                  ),
                                  child: _buildCardContainer(
                                    List.generate(_contacts.length * 2 - 1, (
                                      index,
                                    ) {
                                      if (index.isOdd) return _buildDivider();
                                      return _buildIndividualRow(
                                        _contacts[index ~/ 2],
                                      );
                                    }),
                                  ),
                                ),

                          // Page 1: Group
                          _groups.isEmpty
                              ? Center(
                                  child: Text(
                                    "No groups yet",
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                )
                              : SingleChildScrollView(
                                  physics: const ClampingScrollPhysics(),
                                  padding: const EdgeInsets.only(
                                    top: 4,
                                    bottom: 80,
                                  ),
                                  child: _buildCardContainer(
                                    List.generate(_groups.length * 2 - 1, (
                                      index,
                                    ) {
                                      if (index.isOdd) return _buildDivider();
                                      return _buildGroupRow(
                                        _groups[index ~/ 2],
                                      );
                                    }),
                                  ),
                                ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
