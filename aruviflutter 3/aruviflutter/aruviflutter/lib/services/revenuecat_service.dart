import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'monetization_service.dart';

/// 1st Release No-SDK Stub:
/// Kept without `purchases_flutter` so 1st Release carries zero Google Play Billing
/// (`com.android.vending.BILLING`) permissions and zero iOS StoreKit IAP frameworks.
/// In 2nd Release, uncomment `purchases_flutter` in `pubspec.yaml` and enable payment gateway.
class RevenueCatService {
  static final RevenueCatService _instance = RevenueCatService._internal();
  factory RevenueCatService() => _instance;
  RevenueCatService._internal();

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
    } catch (_) {}
    return null;
  }

  Future<bool> ensureConfigured({
    required String iosApiKey,
    required String androidApiKey,
    String? appUserId,
    MonetizationService? monetization,
  }) async {
    return false;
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
    return (
      success: false,
      cancelled: false,
      fallbackToStripe: false,
      message: 'Payment gateway is not integrated in this release yet.',
    );
  }

  Future<({bool ok, String message})> restorePurchases(
    MonetizationService monetization,
  ) async {
    final backendRes = await monetization.restorePurchases();
    if (monetization.isActivePaidSubscriber) {
      return (
        ok: true,
        message: 'Your Aruvi Premium subscription is active!',
      );
    }
    return (
      ok: false,
      message: (backendRes['message'] ?? 'Online payment gateway is not integrated in this release yet.').toString(),
    );
  }
}
