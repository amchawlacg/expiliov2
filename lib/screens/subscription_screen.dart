import 'dart:io' show Platform;
import 'package:expilio_v2/services/subscription_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../constants/app_colors.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/tactile_wrapper.dart';

import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;

class _PlanTier {
  final String id;
  final String name;
  final String description;
  final double monthlyPrice;
  final double yearlyPrice;
  final List<String> features;

  const _PlanTier({
    required this.id,
    required this.name,
    required this.description,
    required this.monthlyPrice,
    required this.yearlyPrice,
    required this.features,
  });
}

class SubscriptionScreen extends StatefulWidget {
  final String currentPlan;

  const SubscriptionScreen({super.key, this.currentPlan = 'Free'});

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  bool _isYearly = true;
  bool _isRestoring = false;
  String? _processingPlanId;

  Map<String, StoreProduct> _storeProducts = {};

  late final PageController _pageController;
  int _activePageIndex = 1; // Starts on Personal (index 1)

  static const List<_PlanTier> _plans = [
    _PlanTier(
      id: 'Free',
      name: 'Free',
      description:
          'Everything you need to track daily expenses offline and keep your personal ledger organized.',
      monthlyPrice: 0,
      yearlyPrice: 0,
      features: [
        '100 MB cloud attachment storage',
        '200 AI credits every month',
        'Offline-first SQLite database',
        'Multi-currency & contact splits',
        'CSV spreadsheet exports',
      ],
    ),
    _PlanTier(
      id: 'Personal',
      name: 'Personal',
      description:
          'Automate receipt scanning and ask natural-language questions about your spending habits.',
      monthlyPrice: 5.99,
      yearlyPrice: 49.99,
      features: [
        '50 GB cloud attachment storage',
        '10,000 AI credits every month',
        'AI receipt & PDF invoice scanning',
        'Conversational spending insights',
        'Priority multi-device cloud sync',
      ],
    ),
    _PlanTier(
      id: 'Pro',
      name: 'Pro',
      description:
          'Built for heavy invoice archiving, business expense tracking, and high-volume AI usage.',
      monthlyPrice: 9.99,
      yearlyPrice: 89.99,
      features: [
        '200 GB cloud attachment storage',
        '50,000 AI credits every month',
        'Everything in Personal included',
        'Long-term receipt & tax archiving',
        'Priority support & early features',
      ],
    ),
  ];

  @override
  void initState() {
    super.initState();
    final currentIdx = _plans.indexWhere(
      (p) => p.id.toLowerCase() == widget.currentPlan.toLowerCase(),
    );
    _activePageIndex = (currentIdx <= 0) ? 1 : currentIdx;
    _pageController = PageController(initialPage: _activePageIndex);
    _loadLocalizedPrices();
  }

  Future<void> _loadLocalizedPrices() async {
    if (kIsWeb || (!Platform.isIOS && !Platform.isAndroid)) return;
    try {
      final products = await SubscriptionService.instance.getStoreProducts();
      if (!mounted || products.isEmpty) return;
      setState(() => _storeProducts = products);
    } catch (e) {
      debugPrint('⚠️ [SUBSCRIPTIONS] Failed to load localized prices: $e');
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  /// Resolves localized price strings from StoreProduct with USD fallback
  ({String mainPrice, String unitLabel, String billingSubtitle})
  _resolvePricingDisplay(_PlanTier plan) {
    if (plan.monthlyPrice == 0) {
      return (
        mainPrice: "\$0",
        unitLabel: "/ forever",
        billingSubtitle: "No credit card required",
      );
    }

    final productId =
        'expilio_${plan.id.toLowerCase()}_${_isYearly ? 'yearly' : 'monthly'}';
    final storeProduct = _storeProducts[productId];

    if (storeProduct != null) {
      final currencyCode = storeProduct.currencyCode;
      if (_isYearly) {
        final monthlyEq = (storeProduct.price / 12).toStringAsFixed(2);
        // Extract leading currency symbol from storeProduct.priceString (e.g. "₹", "$", "€", "£")
        final symbolMatch = RegExp(r'^[^\d\s]+').firstMatch(storeProduct.priceString);
        final symbol = symbolMatch?.group(0) ?? '$currencyCode ';
        return (
          mainPrice: "$symbol$monthlyEq",
          unitLabel: "/ month ($currencyCode)",
          billingSubtitle: "${storeProduct.priceString} billed yearly",
        );
      } else {
        return (
          mainPrice: storeProduct.priceString,
          unitLabel: "/ month ($currencyCode)",
          billingSubtitle: "Billed monthly",
        );
      }
    }

    // Fallback to hardcoded USD pricing (Desktop / Web / offline)
    final double monthlyEquivalent = _isYearly
        ? (plan.yearlyPrice / 12)
        : plan.monthlyPrice;
    return (
      mainPrice: "\$${monthlyEquivalent.toStringAsFixed(2)}",
      unitLabel: "/ month (USD)",
      billingSubtitle: _isYearly
          ? "\$${plan.yearlyPrice.toStringAsFixed(2)} billed yearly"
          : "Billed monthly",
    );
  }

Future<void> _handleSelectPlan(_PlanTier plan) async {
    if (_processingPlanId != null) return;
    HapticFeedback.mediumImpact();

    // Desktop / Web dev shortcut: directly switch plan in debug mode
    if (kIsWeb || (!Platform.isIOS && !Platform.isAndroid)) {
      if (kDebugMode) {
        await SubscriptionService.instance.setDevPlanOverride(plan.id);
        if (!mounted) return;
        context.showSnackBar(
          "[Dev] Switched to ${plan.id}!",
          type: SnackBarType.success,
        );
        Navigator.pop(context, plan.id);
      } else {
        context.showSnackBar(
          "Subscriptions can only be managed on the iOS or Android app.",
          type: SnackBarType.info,
        );
      }
      return;
    }

    // Downgrading to Free or another lower tier is handled via App Store / Google Play settings
    final int currentRank = _plans.indexWhere(
      (p) => p.id.toLowerCase() == widget.currentPlan.toLowerCase(),
    );
    final int targetRank = _plans.indexWhere((p) => p.id == plan.id);

    if (plan.id == 'Free' || currentRank > targetRank) {
      await SubscriptionService.instance.showManageSubscriptions();
      return;
    }

    setState(() => _processingPlanId = plan.id);
    try {
      final productId =
          'expilio_${plan.id.toLowerCase()}_${_isYearly ? 'yearly' : 'monthly'}';

      final customerInfo = await SubscriptionService.instance
          .purchaseByProductId(productId);

      if (!mounted || customerInfo == null) return;

      final activePlan = SubscriptionService.instance.resolveActivePlan(
        customerInfo,
      );

      context.showSnackBar(
        "Welcome to $activePlan!",
        type: SnackBarType.success,
      );
      Navigator.pop(context, activePlan);
    } on PlatformException catch (e) {
      final errorCode = PurchasesErrorHelper.getErrorCode(e);
      if (errorCode != PurchasesErrorCode.purchaseCancelledError && mounted) {
        context.showSnackBar(
          e.message ?? "Purchase failed. Please try again.",
          type: SnackBarType.error,
        );
      }
    } catch (e) {
      if (!mounted) return;
      context.showSnackBar(
        "Could not start checkout. Please try again.",
        type: SnackBarType.error,
      );
    } finally {
      if (mounted) setState(() => _processingPlanId = null);
    }
  }

  Future<void> _handleRestorePurchases() async {
    if (_isRestoring) return;

    if (kIsWeb || (!Platform.isIOS && !Platform.isAndroid)) {
      context.showSnackBar(
        "Purchases can only be restored on the iOS or Android app.",
        type: SnackBarType.info,
      );
      return;
    }

    setState(() => _isRestoring = true);
    try {
      final info = await SubscriptionService.instance.restorePurchases();
      if (info == null) return;

      final activePlan = SubscriptionService.instance.resolveActivePlan(info);

      if (!mounted) return;
      context.showSnackBar(
        activePlan == 'Free'
            ? "No active subscriptions found."
            : "Restored $activePlan plan!",
        type: SnackBarType.info,
      );
      if (activePlan != 'Free') {
        Navigator.pop(context, activePlan);
      }
    } catch (_) {
      if (!mounted) return;
      context.showSnackBar(
        "Could not restore purchases. Please try again.",
        type: SnackBarType.error,
      );
    } finally {
      if (mounted) setState(() => _isRestoring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 14),

            // 1. Full-width Top Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                height: 38,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TactileWrapper(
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
                    ),

                    // Centered fixed-width sliding toggle
                    _buildBillingToggle(colors),
                  ],
                ),
              ),
            ),

            // Constrained body content below the top bar
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 2. 3-Dash Page Indicator Row
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Row(
                              children: List.generate(_plans.length, (index) {
                                final bool isActive = index == _activePageIndex;
                                return GestureDetector(
                                  onTap: () {
                                    _pageController.animateToPage(
                                      index,
                                      duration: const Duration(
                                        milliseconds: 280,
                                      ),
                                      curve: Curves.easeOutCubic,
                                    );
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 220),
                                    margin: const EdgeInsets.only(left: 5),
                                    width: isActive ? 18 : 12,
                                    height: 3.5,
                                    decoration: BoxDecoration(
                                      color: isActive
                                          ? colors.textPrimary
                                          : colors.textSecondary.withValues(
                                              alpha: 0.35,
                                            ),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ],
                        ),
                      ),

                      // 3. Swipeable Plan Card with Top-Right Notch
                      Expanded(
                        child: PageView.builder(
                          controller: _pageController,
                          physics: const BouncingScrollPhysics(),
                          itemCount: _plans.length,
                          onPageChanged: (index) {
                            HapticFeedback.selectionClick();
                            setState(() => _activePageIndex = index);
                          },
                          itemBuilder: (context, index) {
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                              child: _buildNotchedPlanCard(
                                _plans[index],
                                colors,
                              ),
                            );
                          },
                        ),
                      ),

                     // 4. Subtle Footer
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                GestureDetector(
                                  onTap: _isRestoring
                                      ? null
                                      : _handleRestorePurchases,
                                  child: Text(
                                    _isRestoring
                                        ? "Restoring..."
                                        : "Restore Purchases",
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (widget.currentPlan.toLowerCase() !=
                                    'free') ...[
                                  const SizedBox(width: 16),
                                  GestureDetector(
                                    onTap: () => SubscriptionService.instance
                                        .showManageSubscriptions(),
                                    child: Text(
                                      "Manage Plan",
                                      style: TextStyle(
                                        color: colors.textPrimary,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              "Credits reset monthly.\nDowngrading pauses new backups if over limit; excess files are removed after 30 days.",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.textSecondary.withValues(
                                  alpha: 0.8,
                                ),
                                fontSize: 10.5,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                    
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBillingToggle(AppColorScheme colors) {
    final tabs = ["Annual", "Monthly"];
    final selectedIndex = _isYearly ? 0 : 1;

    return Container(
      width: 260,
      height: 38,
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
                Row(
                  children: tabs.asMap().entries.map((entry) {
                    final index = entry.key;
                    final title = entry.value;
                    final isSelected = selectedIndex == index;

                    return Expanded(
                      child: TactileWrapper(
                        enableHaptics: true,
                        onTap: () {
                          final nextIsYearly = index == 0;
                          if (_isYearly != nextIsYearly) {
                            setState(() => _isYearly = nextIsYearly);
                          }
                        },
                        builder: (context, isActive) => AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        curve: Curves.easeInOut,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? (isActive
                                    ? Colors.white.withValues(alpha: 0.14)
                                    : Colors.transparent)
                              : (isActive ? colors.cardLight : colors.card),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeInOut,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: isSelected
                                ? Colors.white
                                : colors.textPrimary,
                          ),
                          child: Text(title),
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
    );
  }

  Widget _buildNotchedPlanCard(_PlanTier plan, AppColorScheme colors) {
    final int currentRank = _plans.indexWhere(
      (p) => p.id.toLowerCase() == widget.currentPlan.toLowerCase(),
    );
    final int cardRank = _plans.indexWhere((p) => p.id == plan.id);

    final bool isCurrentPlan = currentRank == cardRank;
    final bool isDowngrade = currentRank > cardRank;
    final bool isProcessing = _processingPlanId == plan.id;
    final bool isButtonDisabled = isCurrentPlan || isProcessing;
    final bool isFree = plan.monthlyPrice == 0;
    
    final pricing = _resolvePricingDisplay(plan);

    return Stack(
      children: [
        // Main Card with Step-Down Top-Right Notch
        Positioned.fill(
          child: ClipPath(
            clipper: _NotchedCardClipper(
              cornerRadius: 24,
              notchWidth: 118,
              notchHeight: 36,
            ),
            child: Container(
              color: colors.card,
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Plan Name
                  Text(
                    plan.name,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Large Price + Stacked Billing Details
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            pricing.mainPrice,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 42,
                              fontWeight: FontWeight.bold,
                              height: 1.0,
                              letterSpacing: -1.0,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pricing.unitLabel,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            pricing.billingSubtitle,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),

                  const SizedBox(height: 14),

                  // 1-2 Line Description
                  Text(
                    plan.description,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Subtle Dotted Divider
                  CustomPaint(
                    size: const Size(double.infinity, 1),
                    painter: _DottedLinePainter(
                      color: colors.textSecondary.withValues(alpha: 0.25),
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Feature Checklist
                  ...plan.features.map(
                    (feature) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: [
                          Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: colors.hero.withValues(alpha: 0.15),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 12,
                              color: colors.hero,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              feature,
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const Spacer(),

                  // Bottom Pill CTA Button
                  SizedBox(
                    width: double.infinity,
                    height: 38,
                    child: TactileWrapper(
                      onTap: isButtonDisabled
                          ? null
                          : () => _handleSelectPlan(plan),
                      builder: (context, isActive) => AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        curve: Curves.easeInOut,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isCurrentPlan
                              ? colors.cardLight
                              : isDowngrade
                                  ? (isActive
                                        ? colors.cardLight
                                        : colors.cardLight.withValues(alpha: 0.7))
                                  : (isActive
                                        ? colors.heroLight
                                        : colors.hero),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: isProcessing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    Colors.white,
                                  ),
                                ),
                              )
                            : Text(
                                isCurrentPlan
                                    ? "Current Plan"
                                    : isDowngrade
                                        ? (isFree
                                              ? "Switch to Free"
                                              : "Manage in Store")
                                        : (isFree
                                              ? "Switch to Free"
                                              : "Get ${plan.name}"),
                                style: TextStyle(
                                  color: isCurrentPlan
                                      ? colors.textSecondary
                                      : isDowngrade
                                          ? colors.textPrimary
                                          : Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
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
      ],
    );
  }
}

/// Clips the top-right corner with a smooth S-curve notch matching the reference UI
class _NotchedCardClipper extends CustomClipper<Path> {
  final double cornerRadius;
  final double notchWidth;
  final double notchHeight;

  _NotchedCardClipper({
    required this.cornerRadius,
    required this.notchWidth,
    required this.notchHeight,
  });

  @override
  Path getClip(Size size) {
    final r = cornerRadius;
    final nw = notchWidth;
    final nh = notchHeight;
    const curve = 16.0;

    final path = Path()
      ..moveTo(r, 0)
      ..lineTo(size.width - nw - curve, 0)
      ..cubicTo(
        size.width - nw,
        0,
        size.width - nw,
        nh,
        size.width - nw + curve,
        nh,
      )
      ..lineTo(size.width - r, nh)
      ..quadraticBezierTo(size.width, nh, size.width, nh + r)
      ..lineTo(size.width, size.height - r)
      ..quadraticBezierTo(size.width, size.height, size.width - r, size.height)
      ..lineTo(r, size.height)
      ..quadraticBezierTo(0, size.height, 0, size.height - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();

    return path;
  }

  @override
  bool shouldReclip(covariant _NotchedCardClipper oldClipper) {
    return oldClipper.cornerRadius != cornerRadius ||
        oldClipper.notchWidth != notchWidth ||
        oldClipper.notchHeight != notchHeight;
  }
}

class _DottedLinePainter extends CustomPainter {
  final Color color;

  _DottedLinePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;

    const dashWidth = 2.0;
    const dashSpace = 5.0;
    double startX = 0;

    while (startX < size.width) {
      canvas.drawCircle(Offset(startX, size.height / 2), dashWidth / 2, paint);
      startX += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(covariant _DottedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}