import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../constants/app_colors.dart';

import 'chat_screen.dart';
import 'transaction_list_screen.dart';
import 'insights_screen.dart';
import 'add_transaction_screen.dart';
import 'ledger_screen.dart';
import '../widgets/tactile_wrapper.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  // 0: Chat, 1: Spending, 2: Insights, 3: Ledger
  int selectedIndex = 0;

  final GlobalKey<TransactionListScreenState> _spendingKey =
      GlobalKey<TransactionListScreenState>();

  // Tracks which tabs have been opened at least once to prevent cold-boot overload
  final Set<int> _loadedTabs = {0};

  late final List<Widget Function()> _screenBuilders = [
    () => const ChatScreen(), // 0: Chat
    () => TransactionListScreen(key: _spendingKey), // 1: Spending
    () => const InsightsScreen(), // 2: Insights
    () => const MainLedgerScreen(), // 3: Ledger
  ];

  late final List<Widget?> _initializedScreens;

  @override
  void initState() {
    super.initState();
    _initializedScreens = List<Widget?>.filled(_screenBuilders.length, null);
    _initializedScreens[selectedIndex] = _screenBuilders[selectedIndex]();
  }

  void _onTabSelected(int index) {
    setState(() {
      selectedIndex = index;
      if (!_loadedTabs.contains(index)) {
        _loadedTabs.add(index);
        _initializedScreens[index] = _screenBuilders[index]();
      }
    });

    // When tapping into Spending tab (now index 1), refresh currency and transactions
    if (index == 1) {
      _spendingKey.currentState?.loadCurrency();
      _spendingKey.currentState?.loadTransactions();
    }
  }

  Future<void> _openAddTransaction() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const AddTransactionScreen(),
        fullscreenDialog: true,
      ),
    );

    if (result == true) {
      _spendingKey.currentState?.loadTransactions();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.background,
      body: IndexedStack(
        index: selectedIndex,
        children: List.generate(_screenBuilders.length, (index) {
          return _initializedScreens[index] ?? const SizedBox.shrink();
        }),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: colors.card,
          border: Border(top: BorderSide(color: colors.cardLight, width: 1)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 78,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                // 0: Chat
                _navItem(
                  index: 0,
                  icon: "assets/icons/bottom/chat.svg",
                  selectedIcon: "assets/icons/bottom/chat_filled.svg",
                  label: "Chat",
                ),

                // 1: Spending
                _navItem(
                  index: 1,
                  icon: "assets/icons/bottom/spending.svg",
                  selectedIcon: "assets/icons/bottom/spending_filled.svg",
                  label: "Spending",
                ),

                // Center: Add Button
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _buildAddButton(colors),
                ),

                // 2: Insights
                _navItem(
                  index: 2,
                  icon: "assets/icons/bottom/insights.svg",
                  selectedIcon: "assets/icons/bottom/insights_filled.svg",
                  label: "Insights",
                ),

                // 3: Ledger
                _navItem(
                  index: 3,
                  icon: "assets/icons/bottom/ledger.svg",
                  selectedIcon: "assets/icons/bottom/ledger_filled.svg",
                  label: "Ledger",
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAddButton(dynamic colors) {
    return TactileWrapper(
      enableHaptics: true,
      onTap: _openAddTransaction,
      builder: (context, isActive) => SizedBox(
        width: 55,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeInOut,
              width: 54,
              height: 54,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isActive ? colors.heroLight : colors.hero,
                shape: BoxShape.circle,
              ),
              child: SvgPicture.asset(
                'assets/icons/components/add.svg',
                width: 48,
                height: 48,
                colorFilter: const ColorFilter.mode(
                  Colors.white,
                  BlendMode.srcIn,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

     Widget _navItem({
    required int index,
    required String icon,
    required String selectedIcon,
    required String label,
  }) {
    final bool selected = selectedIndex == index;
    final colors = context.colors;

    return Expanded(
      child: TactileWrapper(
        enableHaptics: true,
        onTap: () => _onTabSelected(index),
        builder: (context, isActive) => Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              // Only scales based on selected state, ignoring hover/press
              scale: selected ? 1.2 : 1.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                transitionBuilder: (child, animation) {
                  return FadeTransition(opacity: animation, child: child);
                },
                child: SvgPicture.asset(
                  selected ? selectedIcon : icon,
                  key: ValueKey<bool>(selected),
                  height: 24,
                  width: 24,
                  colorFilter: ColorFilter.mode(
                    selected ? colors.textPrimary : colors.textSecondary,
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 5),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500, // Constant weight
                color: selected ? colors.textPrimary : colors.textSecondary,
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }


}
