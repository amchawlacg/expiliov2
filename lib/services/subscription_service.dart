import 'dart:io' show Platform;
import 'package:expilio_v2/constants/env_config.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, kDebugMode, kIsWeb;
import 'package:purchases_flutter/purchases_flutter.dart';
import '../database/database_helper.dart';
import 'package:url_launcher/url_launcher.dart';

typedef StoreProductMap = Map<String, StoreProduct>;

class SubscriptionService {
  SubscriptionService._();
  static final SubscriptionService instance = SubscriptionService._();

  // TODO: Replace with your production RevenueCat Public SDK Keys before release
  static const _appleApiKey = EnvConfig.revenueCatIosKey;
  static const _googleApiKey = EnvConfig.revenueCatAndroidKey;

  bool _isConfigured = false;
  bool _listenerRegistered = false;
  String? _currentFirebaseUid;
  String? _devOverridePlan;

  /// Reactive notifier so any widget can rebuild when the active plan changes
  final ValueNotifier<String> activePlanNotifier = ValueNotifier<String>('Free');

  bool get _isMobileSupported =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// Initialize RevenueCat on iOS/Android and attach the live CustomerInfo listener.
  Future<void> init({String? firebaseUid}) async {
    if (firebaseUid != null && firebaseUid.isNotEmpty) {
      _currentFirebaseUid = firebaseUid;
    }

    // Seed reactive state from local SQLite first (offline-first)
    final session = await DatabaseHelper.instance.getActiveUserSession();
    final savedPlan = (session?['plan'] as String?) ?? 'Free';
    activePlanNotifier.value = savedPlan;

    if (!_isMobileSupported) {
      if (kDebugMode) _devOverridePlan = savedPlan;
      return;
    }

    if (!_isConfigured) {
      await Purchases.setLogLevel(
        kDebugMode ? LogLevel.debug : LogLevel.warn,
      );

      final apiKey = Platform.isIOS ? _appleApiKey : _googleApiKey;
      final config = PurchasesConfiguration(apiKey);
      if (_currentFirebaseUid != null) {
        config.appUserID = _currentFirebaseUid;
      }

      await Purchases.configure(config);
      _isConfigured = true;
    }

    if (!_listenerRegistered) {
      Purchases.addCustomerInfoUpdateListener(_handleCustomerInfoUpdate);
      _listenerRegistered = true;
    }

    // Sync initial entitlements into SQLite on startup
    try {
      final info = await Purchases.getCustomerInfo();
      await _handleCustomerInfoUpdate(info);
    } catch (_) {
      // Offline or unconfigured: keep cached SQLite plan
    }
  }

  /// Sync RevenueCat customer ID with FirebaseAuth UID right after sign-in
  Future<void> logInUser(String firebaseUid) async {
    _currentFirebaseUid = firebaseUid;
    if (!_isMobileSupported || !_isConfigured) return;

    final result = await Purchases.logIn(firebaseUid);
    await _handleCustomerInfoUpdate(result.customerInfo);
  }

  /// Reset RevenueCat user session on Firebase sign-out so the next user starts clean
  Future<void> logOutUser() async {
    _currentFirebaseUid = null;
    _devOverridePlan = null;
    activePlanNotifier.value = 'Free';

    if (!_isMobileSupported || !_isConfigured) return;

    final isAnonymous = await Purchases.isAnonymous;
    if (!isAnonymous) {
      await Purchases.logOut();
    }
  }

  /// Debug-only plan switcher for macOS / desktop testing
  Future<void> setDevPlanOverride(String plan) async {
    if (!kDebugMode) return;
    _devOverridePlan = plan;
    activePlanNotifier.value = plan;

    final uid = await _resolveActiveUserId();
    if (uid != null) {
      await DatabaseHelper.instance.updateUserSubscriptionPlan(
        uid: uid,
        plan: plan,
      );
    }
  }

  /// Resolves active tier ('Free', 'Personal', or 'Pro') from RevenueCat entitlements
  String resolveActivePlan(CustomerInfo info) {
    if (info.entitlements.active.containsKey('pro')) return 'Pro';
    if (info.entitlements.active.containsKey('personal')) return 'Personal';
    return 'Free';
  }

  Future<String> getCurrentPlan() async {
    if (!_isMobileSupported) {
      if (kDebugMode && _devOverridePlan != null) {
        return _devOverridePlan!;
      }
      final session = await DatabaseHelper.instance.getActiveUserSession();
      return (session?['plan'] as String?) ?? 'Free';
    }

    if (!_isConfigured) return activePlanNotifier.value;

    final info = await Purchases.getCustomerInfo();
    final plan = resolveActivePlan(info);
    activePlanNotifier.value = plan;
    return plan;
  }

  /// Purchase by product identifier (e.g. 'expilio_personal_yearly').
  /// Automatically handles mid-cycle upgrades on Android via GoogleProductChangeInfo.
  Future<CustomerInfo?> purchaseByProductId(String productId) async {
    if (!_isMobileSupported || !_isConfigured) return null;

    final offerings = await Purchases.getOfferings();
    final current = offerings.current;
    if (current == null) return null;

    final package = current.availablePackages.firstWhere(
      (pkg) => pkg.storeProduct.identifier == productId,
      orElse: () => throw Exception('Product $productId not found in offering'),
    );

    GoogleProductChangeInfo? googleProductChangeInfo;
    if (Platform.isAndroid) {
      final currentInfo = await Purchases.getCustomerInfo();
      final existingProductId = currentInfo.activeSubscriptions.firstWhere(
        (id) => id != productId,
        orElse: () => '',
      );

      if (existingProductId.isNotEmpty) {
        googleProductChangeInfo = GoogleProductChangeInfo(
          existingProductId,
          prorationMode: GoogleProrationMode.immediateWithTimeProration,
        );
      }
    }

    final result = await Purchases.purchase(
      PurchaseParams.package(
        package,
        googleProductChangeInfo: googleProductChangeInfo,
      ),
    );
    await _handleCustomerInfoUpdate(result.customerInfo);
    return result.customerInfo;
  }

  Future<CustomerInfo?> restorePurchases() async {
    if (!_isMobileSupported || !_isConfigured) return null;

    final info = await Purchases.restorePurchases();
    await _handleCustomerInfoUpdate(info);
    return info;
  }

 /// Opens Apple App Store / Google Play native subscription management page
  Future<void> showManageSubscriptions() async {
    if (!_isMobileSupported || !_isConfigured) return;

    final info = await Purchases.getCustomerInfo();
    final fallbackUrl = Platform.isIOS
        ? 'https://apps.apple.com/account/subscriptions'
        : 'https://play.google.com/store/account/subscriptions';

    final uri = Uri.parse(info.managementURL ?? fallbackUrl);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  /// Fetches live localized StoreProducts keyed by product identifier
  Future<StoreProductMap> getStoreProducts() async {
    if (!_isMobileSupported || !_isConfigured) return {};

    final offerings = await Purchases.getOfferings();
    final current = offerings.current;
    if (current == null) return {};

    return {
      for (final pkg in current.availablePackages)
        pkg.storeProduct.identifier: pkg.storeProduct,
    };
  }

  /// Keeps local SQLite `users` table and reactive notifier synced whenever entitlements change
  Future<void> _handleCustomerInfoUpdate(CustomerInfo info) async {
    final resolvedPlan = resolveActivePlan(info);
    activePlanNotifier.value = resolvedPlan;

    final uid = await _resolveActiveUserId();
    if (uid != null) {
      await DatabaseHelper.instance.updateUserSubscriptionPlan(
        uid: uid,
        plan: resolvedPlan,
      );
    }
  }

  Future<String?> _resolveActiveUserId() async {
    if (_currentFirebaseUid != null && _currentFirebaseUid!.isNotEmpty) {
      return _currentFirebaseUid;
    }
    final session = await DatabaseHelper.instance.getActiveUserSession();
    return session?['id'] as String?;
  }
}