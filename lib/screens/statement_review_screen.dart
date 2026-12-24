import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../constants/app_colors.dart';
import '../constants/currency_constants.dart';
import '../database/database_helper.dart';
import '../models/transaction.dart';
import '../services/preference_service.dart';
import '../services/sync_service.dart';
import '../widgets/app_alert_dialog.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/tactile_wrapper.dart';
import '../widgets/transaction_card.dart';
import 'add_transaction_screen.dart';

class StatementReviewScreen extends StatefulWidget {
  final List<TransactionModel> draftTransactions;

  const StatementReviewScreen({
    super.key,
    required this.draftTransactions,
  });

  @override
  State<StatementReviewScreen> createState() => _StatementReviewScreenState();
}

class _StatementReviewScreenState extends State<StatementReviewScreen> {
  late List<TransactionModel> _transactions;
  late Set<int> _selectedIndices;
  bool _saveAsSingle = false;
  TransactionModel? _singleCombinedDraft;
  bool _isSaving = false;
  String _baseCurrency = 'USD';
  String _baseSymbol = '\$';

  @override
  void initState() {
    super.initState();
    _transactions = List<TransactionModel>.from(widget.draftTransactions);
    _selectedIndices = Set<int>.from(
      List<int>.generate(_transactions.length, (i) => i),
    );
    _loadCurrencyPreference();
  }

  Future<void> _loadCurrencyPreference() async {
    final rawCurrency = await PreferencesService.getBaseCurrency();
    final code = rawCurrency.split(' ').first.trim();
    final resolvedCode = code.isNotEmpty ? code : 'USD';
    final symbol = CurrencyConstants.getSymbol(resolvedCode);
    if (mounted) {
      setState(() {
        _baseCurrency = resolvedCode;
        _baseSymbol = symbol;
      });
    }
  }

  double get _selectedTotal {
    if (_saveAsSingle && _singleCombinedDraft != null) {
      return _singleCombinedDraft!.baseAmount;
    }
    double sum = 0.0;
    for (final index in _selectedIndices) {
      if (index >= 0 && index < _transactions.length) {
        sum += _transactions[index].baseAmount;
      }
    }
    return sum;
  }

  TransactionModel _buildCombinedDraft() {
    final sorted = _selectedIndices.toList()..sort();
    final source = sorted.isNotEmpty
        ? sorted.map((i) => _transactions[i]).toList()
        : _transactions;
    final first = source.first;
    final double totalAmount = source.fold(0.0, (sum, t) => sum + t.amount);
    final double totalBase = source.fold(0.0, (sum, t) => sum + t.baseAmount);

    final lines = source.map((t) {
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

  bool get _allSelected =>
      _transactions.isNotEmpty &&
      _selectedIndices.length == _transactions.length;

  void _toggleSelection(int index) {
    setState(() {
      if (_selectedIndices.contains(index)) {
        _selectedIndices.remove(index);
      } else {
        _selectedIndices.add(index);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _selectedIndices.clear();
      } else {
        _selectedIndices = Set<int>.from(
          List<int>.generate(_transactions.length, (i) => i),
        );
      }
    });
  }

  void _toggleSaveAsSingle() {
    setState(() {
      _saveAsSingle = !_saveAsSingle;
      if (_saveAsSingle) {
        _singleCombinedDraft = _buildCombinedDraft();
      }
    });
  }

  Future<void> _editSingleCombinedDraft() async {
    if (_isSaving || _singleCombinedDraft == null) return;

    final TransactionModel? updated = await Navigator.push<TransactionModel>(
      context,
      MaterialPageRoute(
        builder: (_) => AddTransactionScreen(
          draftTransaction: _singleCombinedDraft,
          returnTransaction: true,
          saveToDatabase: false,
        ),
      ),
    );

    if (updated != null && mounted) {
      setState(() {
        _singleCombinedDraft = updated;
      });
    }
  }

  Future<void> _editTransaction(int index) async {
    if (_isSaving) return;
    final tx = _transactions[index];

    final TransactionModel? updated = await Navigator.push<TransactionModel>(
      context,
      MaterialPageRoute(
        builder: (_) => AddTransactionScreen(
          draftTransaction: tx,
          returnTransaction: true,
          saveToDatabase: false,
        ),
      ),
    );

    if (updated != null && mounted) {
      setState(() {
        _transactions[index] = updated;
      });
    }
  }

  Future<bool> _onWillPop() async {
    if (_isSaving) return false;

    final hasUnsaved = _transactions.any((t) => t.id == null);
    if (!hasUnsaved) return true;

    final confirmed = await AppAlertDialog.show(
      context,
      title: "Discard Unsaved Transactions?",
      message:
          "Any transactions not saved yet will be discarded. Do you want to go back?",
      confirmText: "Discard",
      cancelText: "Cancel",
      isDestructive: true,
    );

    return confirmed == true;
  }

  Future<void> _handleBackNavigation() async {
    final shouldPop = await _onWillPop();
    if (shouldPop && mounted) {
      Navigator.pop<List<TransactionModel>?>(context, null);
    }
  }

  Future<void> _saveSelectedTransactions() async {
    if (_isSaving) return;
    if (!_saveAsSingle && _selectedIndices.isEmpty) return;

    setState(() => _isSaving = true);

    try {
      final List<TransactionModel> savedTransactions = [];

      if (_saveAsSingle && _singleCombinedDraft != null) {
        final tx = _singleCombinedDraft!;
        final insertedId = await DatabaseHelper.instance.insertTransaction(tx);
        savedTransactions.add(tx.copyWith(id: insertedId));
      } else {
        final sortedIndices = _selectedIndices.toList()..sort();
        for (final idx in sortedIndices) {
          final tx = _transactions[idx];
          if (tx.id != null && tx.id!.isNotEmpty) {
            savedTransactions.add(tx);
          } else {
            final insertedId =
                await DatabaseHelper.instance.insertTransaction(tx);
            savedTransactions.add(tx.copyWith(id: insertedId));
          }
        }
      }

      SyncService.onDataChanged.value++;

      if (mounted) {
        Navigator.pop<List<TransactionModel>>(context, savedTransactions);
      }
    } catch (e) {
      debugPrint('Error saving statement transactions: $e');
      if (mounted) {
        setState(() => _isSaving = false);
        context.showSnackBar(
          'Failed to save transactions. Please try again.',
          type: SnackBarType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final selectedCount = _saveAsSingle ? 1 : _selectedIndices.length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _handleBackNavigation();
      },
      child: Scaffold(
        backgroundColor: colors.background,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                children: [
                  // Top Bar
                  Container(
                    color: colors.background,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: SizedBox(
                      height: 40,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TactileWrapper(
                              onTap: _handleBackNavigation,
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
                          ),
                          Text(
                            "Review Transactions",
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Selection Controls
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TactileWrapper(
                          enableHaptics: true,
                          onTap: _isSaving ? null : _toggleSaveAsSingle,
                          builder: (context, isActive) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 50),
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    color: _saveAsSingle
                                        ? colors.hero
                                        : Colors.transparent,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _saveAsSingle
                                          ? colors.hero
                                          : colors.textSecondary
                                              .withValues(alpha: 0.4),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: _saveAsSingle
                                      ? const Icon(
                                          Icons.check,
                                          size: 13,
                                          color: Colors.white,
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  "Save as single",
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (!_saveAsSingle && _transactions.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          TactileWrapper(
                            enableHaptics: true,
                            onTap: _isSaving ? null : _toggleSelectAll,
                            builder: (context, isActive) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 50),
                                    width: 20,
                                    height: 20,
                                    decoration: BoxDecoration(
                                      color: _allSelected
                                          ? colors.hero
                                          : Colors.transparent,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: _allSelected
                                            ? colors.hero
                                            : colors.textSecondary
                                                .withValues(alpha: 0.4),
                                        width: 1.5,
                                      ),
                                    ),
                                    child: _allSelected
                                        ? const Icon(
                                            Icons.check,
                                            size: 13,
                                            color: Colors.white,
                                          )
                                        : null,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    "Select all",
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    ),
                  ),

                  // Summary Strip
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _saveAsSingle
                              ? "Combined into 1 transaction"
                              : "$selectedCount of ${_transactions.length} selected",
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          "$_baseSymbol${_selectedTotal.toStringAsFixed(_selectedTotal.truncateToDouble() == _selectedTotal ? 0 : 2)}",
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Transaction List
                  Expanded(
                    child: ListView(
                      physics: const ClampingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            color: colors.card,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: colors.cardLight,
                              width: 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: _saveAsSingle && _singleCombinedDraft != null
                              ? TransactionCard(
                                  transaction: _singleCombinedDraft!,
                                  baseCurrency: _baseCurrency,
                                  onTap: _editSingleCombinedDraft,
                                  onDelete: () {},
                                )
                              : Column(
                                  children: List.generate(
                                    _transactions.isEmpty
                                        ? 0
                                        : _transactions.length * 2 - 1,
                              (itemIdx) {
                                if (itemIdx.isOdd) {
                                  return Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: colors.cardLight.withValues(
                                      alpha: 0.6,
                                    ),
                                    indent: 16,
                                    endIndent: 16,
                                  );
                                }

                                final index = itemIdx ~/ 2;
                                final tx = _transactions[index];
                                final isSelected = _selectedIndices.contains(
                                  index,
                                );

                                return AnimatedOpacity(
                                  duration: const Duration(milliseconds: 150),
                                  opacity: isSelected ? 1.0 : 0.45,
                                  child: TransactionCard(
                                    transaction: tx,
                                    baseCurrency: _baseCurrency,
                                    onTap: () => _editTransaction(index),
                                    onDelete: () {},
                                    trailing: TactileWrapper(
                                      enableHaptics: true,
                                      onTap: () => _toggleSelection(index),
                                      builder: (context, isActive) =>
                                          AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 50,
                                        ),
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
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Bottom Save CTA
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    child: Center(
                      child: SizedBox(
                        width: 100,
                        height: 38,
                        child: TactileWrapper(
                          enableHaptics: selectedCount > 0 && !_isSaving,
                          onTap: selectedCount > 0 && !_isSaving
                              ? _saveSelectedTransactions
                              : null,
                          builder: (context, isActive) => AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            curve: Curves.easeInOut,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selectedCount == 0 || _isSaving
                                  ? colors.cardLight
                                  : (isActive ? colors.heroLight : colors.hero),
                              borderRadius: BorderRadius.circular(999),
                              border: selectedCount == 0 || _isSaving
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
                                      color: selectedCount == 0 || _isSaving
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
      ),
    );
  }
}
