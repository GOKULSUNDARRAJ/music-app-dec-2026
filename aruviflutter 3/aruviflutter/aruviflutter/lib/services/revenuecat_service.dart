import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'monetization_service.dart';

class RevenueCatService {
  static final RevenueCatService _instance = RevenueCatService._internal();
  factory RevenueCatService() => _instance;
  RevenueCatService._internal();

  String _configuredApiKey = '';
  String _configuredAppUserId = '';
  bool _listenerAttached = false;
  DateTime? _noNativeStoreProductsUntil;

  bool get isSupportedPlatform => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  Future<String?> resolveBackendUserId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = (prefs.getString('access_token') ?? '').trim();
      if (token.isEmpty) return null;
      final rawJwt = token.startsWith('Bearer ') ? token.substring(7).trim() : token;
      final parts = rawJwt.split('.');
      if (parts.length < 2) return null;
      final normalized = base64Url.normalize(parts[1]);
      final payloadStr = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(payloadStr);
      if (payload is Map && payload['sub'] != null) {
        final sub = payload['sub'].toString().trim();
        if (sub.isNotEmpty) return sub;
      }
    } catch (e) {
      debugPrint('[RevenueCatService] resolveBackendUserId error: $e');
    }
    return null;
  }

  Future<bool> ensureConfigured({
    required String iosApiKey,
    required String androidApiKey,
    String? appUserId,
    MonetizationService? monetization,
  }) async {
    if (!isSupportedPlatform) return false;

    final String apiKey = Platform.isIOS ? iosApiKey.trim() : androidApiKey.trim();
    if (apiKey.isEmpty) return false;
    if (kReleaseMode && apiKey.startsWith('test_')) {
      debugPrint('[RevenueCatService] Skipping test_ API key in release mode (requires goog_/appl_ key).');
      return false;
    }

    final resolvedUserId = (appUserId != null && appUserId.trim().isNotEmpty)
        ? appUserId.trim()
        : await resolveBackendUserId();

    try {
      if (_configuredApiKey.isEmpty) {
        final config = PurchasesConfiguration(apiKey)
          ..appUserID = resolvedUserId;
        await Purchases.configure(config);
        _configuredApiKey = apiKey;
        _configuredAppUserId = resolvedUserId ?? '';

        if (!_listenerAttached && monetization != null) {
          _listenerAttached = true;
          Purchases.addCustomerInfoUpdateListener((CustomerInfo info) {
            _handleCustomerInfoUpdated(info, monetization);
          });
        }
        return true;
      }

      if (resolvedUserId != null &&
          resolvedUserId.isNotEmpty &&
          resolvedUserId != _configuredAppUserId) {
        await Purchases.logIn(resolvedUserId);
        _configuredAppUserId = resolvedUserId;
      }
      return true;
    } catch (e) {
      debugPrint('[RevenueCatService] configure error: $e');
      return false;
    }
  }

  Future<void> _handleCustomerInfoUpdated(
    CustomerInfo info,
    MonetizationService monetization,
  ) async {
    final entId = monetization.revenuecatEntitlementId;
    final EntitlementInfo? activeEnt = info.entitlements.active[entId] ??
        (info.entitlements.active.isNotEmpty
            ? info.entitlements.active.values.first
            : null);
    if (activeEnt != null && activeEnt.isActive) {
      await monetization.verifyRevenueCatPurchase(
        productIdentifier: activeEnt.productIdentifier,
        entitlementId: activeEnt.identifier,
        expiresDate: activeEnt.expirationDate,
        purchaseDate: activeEnt.latestPurchaseDate,
        store: activeEnt.store.name,
        entitlementActive: true,
      );
    }
  }

  Future<({
    bool success,
    bool cancelled,
    bool fallbackToStripe,
    String message,
  })> purchasePlan({
    required String billingCycle,
    required MonetizationService monetization,
  }) async {
    if (!isSupportedPlatform) {
      return (
        success: false,
        cancelled: false,
        fallbackToStripe: true,
        message: 'Native store billing is not available on this platform.',
      );
    }

    final String activePlatformKey = Platform.isIOS
        ? monetization.revenuecatIosApiKey.trim()
        : monetization.revenuecatAndroidApiKey.trim();
    if (!activePlatformKey.startsWith('test_') &&
        _noNativeStoreProductsUntil != null &&
        DateTime.now().isBefore(_noNativeStoreProductsUntil!)) {
      return (
        success: false,
        cancelled: false,
        fallbackToStripe: true,
        message: 'Opening in-app 1-tap Stripe + RevenueCat sheet.',
      );
    }

    final userId = await resolveBackendUserId();
    final configured = await ensureConfigured(
      iosApiKey: monetization.revenuecatIosApiKey,
      androidApiKey: monetization.revenuecatAndroidApiKey,
      appUserId: userId,
      monetization: monetization,
    );

    if (!configured) {
      return (
        success: false,
        cancelled: false,
        fallbackToStripe: true,
        message: 'RevenueCat store key is not configured yet in Admin Portal.',
      );
    }

    final bool isYearly = billingCycle.trim().toLowerCase() == 'yearly';
    final String targetProductId = isYearly
        ? monetization.revenuecatYearlyProductId
        : monetization.revenuecatMonthlyProductId;

    try {
      final Offerings offerings = await Purchases.getOfferings();
      final Offering? offering =
          offerings.getOffering(monetization.revenuecatOfferingId) ??
              offerings.current ??
              (offerings.all.isNotEmpty ? offerings.all.values.first : null);

      Package? targetPackage;
      if (offering != null && offering.availablePackages.isNotEmpty) {
        for (final pkg in offering.availablePackages) {
          if (pkg.storeProduct.identifier == targetProductId) {
            targetPackage = pkg;
            break;
          }
        }
        targetPackage ??= isYearly ? offering.annual : offering.monthly;
        targetPackage ??= offering.availablePackages.first;
      }

      PurchaseResult purchaseResult;
      double? purchasedPrice;
      String purchasedCurrency = monetization.detectedCurrency;

      if (targetPackage != null) {
        purchasedPrice = targetPackage.storeProduct.price;
        purchasedCurrency = targetPackage.storeProduct.currencyCode;
        purchaseResult = await Purchases.purchase(
          PurchaseParams.package(targetPackage),
        );
      } else {
        final candidateIds = <String>{
          targetProductId,
          if (isYearly) ...[
            'aruvi_uk_yearly',
            'yearly',
            'aruvi_yearly',
            'com.Aruvi.iOS.yearly',
          ] else ...[
            'aruvi_uk_monthly',
            'monthly',
            'aruvi_monthly',
            'com.Aruvi.iOS.monthly',
          ],
        }.where((id) => id.trim().isNotEmpty).toList();

        final List<StoreProduct> products = await Purchases.getProducts(
          candidateIds,
        );
        if (products.isEmpty) {
          final String activeKey = Platform.isIOS
              ? monetization.revenuecatIosApiKey.trim()
              : monetization.revenuecatAndroidApiKey.trim();
          final bool isTestKey = activeKey.startsWith('test_');
          if (!isTestKey) {
            _noNativeStoreProductsUntil = DateTime.now().add(const Duration(minutes: 5));
          }
          return (
            success: false,
            cancelled: false,
            fallbackToStripe: !isTestKey,
            message: isTestKey
                ? 'RevenueCat connected! Next: add a Monthly product & Offering in RevenueCat → Product catalog to open the 1-tap purchase sheet.'
                : 'Product "$targetProductId" is not yet published in the store.',
          );
        }
        purchasedPrice = products.first.price;
        purchasedCurrency = products.first.currencyCode;
        purchaseResult = await Purchases.purchase(
          PurchaseParams.storeProduct(products.first),
        );
      }

      final CustomerInfo info = purchaseResult.customerInfo;
      final EntitlementInfo? activeEnt =
          info.entitlements.active[monetization.revenuecatEntitlementId] ??
              (info.entitlements.active.isNotEmpty
                  ? info.entitlements.active.values.first
                  : null);

      final verifyRes = await monetization.verifyRevenueCatPurchase(
        appUserId: userId,
        productIdentifier:
            activeEnt?.productIdentifier ?? purchaseResult.storeTransaction.productIdentifier,
        billingCycle: billingCycle,
        entitlementId: activeEnt?.identifier ?? monetization.revenuecatEntitlementId,
        expiresDate: activeEnt?.expirationDate,
        purchaseDate: activeEnt?.latestPurchaseDate ?? purchaseResult.storeTransaction.purchaseDate,
        transactionId: purchaseResult.storeTransaction.transactionIdentifier,
        store: activeEnt?.store.name ?? (Platform.isIOS ? 'app_store' : 'play_store'),
        currency: purchasedCurrency,
        price: purchasedPrice,
        entitlementActive: activeEnt?.isActive ?? true,
      );

      if (verifyRes['status'] == true) {
        return (
          success: true,
          cancelled: false,
          fallbackToStripe: false,
          message: (verifyRes['message'] ?? 'Aruvi Premium activated!').toString(),
        );
      }

      return (
        success: false,
        cancelled: false,
        fallbackToStripe: false,
        message: (verifyRes['message'] ?? 'Unable to verify purchase.').toString(),
      );
    } on PlatformException catch (e) {
      final errorCode = PurchasesErrorHelper.getErrorCode(e);
      if (errorCode == PurchasesErrorCode.purchaseCancelledError) {
        return (
          success: false,
          cancelled: true,
          fallbackToStripe: false,
          message: 'Purchase cancelled.',
        );
      }
      final bool configOrProductMissing =
          errorCode == PurchasesErrorCode.configurationError ||
          errorCode == PurchasesErrorCode.productNotAvailableForPurchaseError ||
          errorCode == PurchasesErrorCode.invalidCredentialsError;
      return (
        success: false,
        cancelled: false,
        fallbackToStripe: configOrProductMissing,
        message: e.message ?? 'In-app purchase failed.',
      );
    } catch (e) {
      return (
        success: false,
        cancelled: false,
        fallbackToStripe: true,
        message: 'Error starting in-app purchase: $e',
      );
    }
  }

  Future<({bool ok, String message})> restorePurchases(
    MonetizationService monetization,
  ) async {
    try {
      final userId = await resolveBackendUserId();
      final configured = await ensureConfigured(
        iosApiKey: monetization.revenuecatIosApiKey,
        androidApiKey: monetization.revenuecatAndroidApiKey,
        appUserId: userId,
        monetization: monetization,
      );

      if (configured) {
        final CustomerInfo info = await Purchases.restorePurchases();
        final EntitlementInfo? activeEnt =
            info.entitlements.active[monetization.revenuecatEntitlementId] ??
                (info.entitlements.active.isNotEmpty
                    ? info.entitlements.active.values.first
                    : null);

        if (activeEnt != null && activeEnt.isActive) {
          final verifyRes = await monetization.verifyRevenueCatPurchase(
            appUserId: userId,
            productIdentifier: activeEnt.productIdentifier,
            entitlementId: activeEnt.identifier,
            expiresDate: activeEnt.expirationDate,
            purchaseDate: activeEnt.latestPurchaseDate,
            store: activeEnt.store.name,
            entitlementActive: true,
          );
          if (verifyRes['status'] == true) {
            return (
              ok: true,
              message: 'Your Aruvi Premium subscription has been restored!',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[RevenueCatService] restorePurchases SDK check: $e');
    }

    // Also check Stripe / backend subscription records
    final backendRes = await monetization.restorePurchases();
    if (monetization.isActivePaidSubscriber) {
      return (
        ok: true,
        message: 'Your Aruvi Premium subscription is active!',
      );
    }
    return (
      ok: false,
      message: (backendRes['message'] ?? 'No previous active purchase found for this account.').toString(),
    );
  }
}
