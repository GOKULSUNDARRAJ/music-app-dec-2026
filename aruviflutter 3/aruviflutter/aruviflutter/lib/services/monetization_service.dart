import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'revenuecat_service.dart';

class MonetizationService extends ChangeNotifier {
  /// 1st Release Flag: set to `false` so 1st Release builds publish without any payment gateway.
  /// Flip to `true` in 2nd Release once Payment Gateway is integrated and enabled in Admin.
  static const bool kPaymentGatewayIntegratedInBuild = false;

  static final MonetizationService _instance = MonetizationService._internal();
  factory MonetizationService() => _instance;

  MonetizationService._internal() {
    _loadCachedState();
  }

  static const String _baseUrl = 'https://aruvi.thirai.net';
  static const String _defaultIosRevenueCatKey = 'appl_akFRjCxzGPymJXgeoQZkiFgPUGa';

  String _activeMode = 'ADVERTISEMENT'; // 'ADVERTISEMENT' | 'SUBSCRIPTION'
  bool _advertisementsEnabled = true;
  bool _subscriptionEnabled = true;
  double _subscriptionPrice = 2.0;
  double _yearlySubscriptionPrice = 10.0;
  double _basePriceGbp = 2.0;
  double _baseYearlyPriceGbp = 10.0;
  String _paymentRoutingMode = 'hybrid'; // 'hybrid' | 'revenuecat' | 'stripe'
  bool _paymentGatewayEnabled = false;
  String _latestAndroidVersion = '1.0.0';
  int _latestAndroidBuildNumber = 38;
  String _latestIosVersion = '1.0.0';
  int _latestIosBuildNumber = 38;
  String _playStoreUrl = '';
  String _appStoreUrl = '';
  bool _stripeEnabled = true;
  String _stripePublishableKey = '';
  String _stripeMode = 'test';
  String _stripeCurrency = 'GBP';

  bool _revenuecatEnabled = true;
  bool _revenuecatConfigured = true;
  String _revenuecatIosApiKey = _defaultIosRevenueCatKey;
  String _revenuecatAndroidApiKey = '';
  String _revenuecatStripePublicKey = '';
  String _revenuecatEntitlementId = 'premium';
  String _revenuecatOfferingId = 'default';
  String _revenuecatMonthlyProductId = 'aruvi_uk_monthly';
  String _revenuecatYearlyProductId = 'aruvi_uk_yearly';

  String _selectedCountryCode = '';
  String _selectedCurrency = '';
  String _detectedCountryCode = 'GB';
  String _detectedCountryName = 'United Kingdom';
  String _detectedCountryFlag = '🇬🇧';
  String _detectedCurrency = 'GBP';
  String _detectedCurrencySymbol = '£';
  List<Map<String, dynamic>> _countryPriceMatrix = [];

  String _supportPhone = '+91 98765 43210';
  String _supportEmail = 'support@aruvi.thirai.net';
  String _supportWhatsapp = '+919876543210';
  String _supportMessage =
      'Contact our Support Team or send an activation request below. Once verified, Admin will enable your Premium subscription immediately.';

  String _subscriptionStatus = 'free'; // 'free' | 'active' | 'expired' | 'cancelled'
  DateTime? _subscriptionExpiryDate;
  bool _isActiveSubscriber = false;
  bool _isExpiredSubscriber = false;
  bool _isFreeTrial = false;
  int _freeTrialDaysRemaining = 0;

  Map<String, dynamic>? _currentSubscription;
  Map<String, dynamic>? _pendingSupportRequest;
  List<Map<String, dynamic>> _plans = [];

  bool _canPlay = true;
  bool _canDownload = false;
  bool _showAds = true;
  String _permissionMessage = '';
  String _permissionCode = 'ALLOWED';

  bool _isLoading = false;
  Timer? _pollTimer;

  /// Callback invoked when mode switches to SUBSCRIPTION and user is not allowed to play.
  void Function(String reason)? onPlaybackRevoked;

  /// Callback to switch MainActivity to the Premium tab.
  VoidCallback? onNavigateToPremiumTab;

  // Getters
  String get activeMode => _activeMode;
  bool get isAdvertisementMode => _activeMode == 'ADVERTISEMENT';
  bool get isSubscriptionMode => _activeMode == 'SUBSCRIPTION';
  bool get isFreeMode => _activeMode == 'FREE';
  bool get isActivePaidSubscriber => isActiveSubscriber && !isFreeTrial;
  bool get isTransportRestricted =>
      (isAdvertisementMode || isSubscriptionMode) && !isActivePaidSubscriber;
  bool get advertisementsEnabled => !isFreeMode && _advertisementsEnabled;
  bool get subscriptionEnabled => !isFreeMode;
  double get subscriptionPrice => _subscriptionPrice;
  double get yearlySubscriptionPrice => _yearlySubscriptionPrice;
  double get basePriceGbp => _basePriceGbp;
  double get baseYearlyPriceGbp => _baseYearlyPriceGbp;
  String get paymentRoutingMode => _paymentRoutingMode;
  bool get paymentGatewayEnabled => !isFreeMode && _paymentGatewayEnabled;
  String get latestAndroidVersion => _latestAndroidVersion;
  int get latestAndroidBuildNumber => _latestAndroidBuildNumber;
  String get latestIosVersion => _latestIosVersion;
  int get latestIosBuildNumber => _latestIosBuildNumber;
  String get playStoreUrl => _playStoreUrl;
  String get appStoreUrl => _appStoreUrl;
  bool get stripeEnabled => !isFreeMode && _stripeEnabled;
  String get stripePublishableKey => _stripePublishableKey;
  String get stripeMode => _stripeMode;
  String get stripeCurrency => _stripeCurrency;
  bool get revenuecatEnabled => !isFreeMode && _revenuecatEnabled;
  bool get revenuecatConfigured => _revenuecatConfigured;
  String get revenuecatIosApiKey => _revenuecatIosApiKey;
  String get revenuecatAndroidApiKey => _revenuecatAndroidApiKey;
  String get revenuecatStripePublicKey => _revenuecatStripePublicKey;
  String get revenuecatEntitlementId => _revenuecatEntitlementId;
  String get revenuecatOfferingId => _revenuecatOfferingId;
  String get revenuecatMonthlyProductId => _revenuecatMonthlyProductId;
  String get revenuecatYearlyProductId => _revenuecatYearlyProductId;

  bool get hasPlatformRevenueCatKey {
    if (kIsWeb) return false;
    final String key = Platform.isIOS
        ? _revenuecatIosApiKey.trim()
        : (Platform.isAndroid ? _revenuecatAndroidApiKey.trim() : '');
    if (key.isEmpty) return false;
    // RevenueCat `test_...` Test Store keys only work in debug builds; release builds require `appl_...` or `goog_...`
    if (kReleaseMode && key.startsWith('test_')) return false;
    return true;
  }

  bool get shouldTryRevenueCatFirst =>
      !isFreeMode &&
      _revenuecatEnabled &&
      _paymentRoutingMode != 'stripe' &&
      hasPlatformRevenueCatKey;
  String get detectedCountryCode => _detectedCountryCode;
  String get detectedCountryName => _detectedCountryName;
  String get detectedCountryFlag => _detectedCountryFlag;
  String get detectedCurrency => _detectedCurrency;
  String get detectedCurrencySymbol => _detectedCurrencySymbol;
  List<Map<String, dynamic>> get countryPriceMatrix => _countryPriceMatrix;

  String get formattedHeadlinePrice {
    final bool isWhole = ['INR', 'LKR', 'JPY'].contains(_detectedCurrency) ||
        (_subscriptionPrice == _subscriptionPrice.roundToDouble());
    final String numStr = isWhole
        ? _subscriptionPrice.toInt().toString()
        : _subscriptionPrice.toStringAsFixed(2);
    return '$_detectedCurrencySymbol$numStr';
  }

  String get supportPhone => _supportPhone;
  String get supportEmail => _supportEmail;
  String get supportWhatsapp => _supportWhatsapp;
  String get supportMessage => _supportMessage;

  String get subscriptionStatus => _subscriptionStatus;
  DateTime? get subscriptionExpiryDate => _subscriptionExpiryDate;
  bool get isActiveSubscriber => _isActiveSubscriber && !_isExpiredNow;
  bool get isExpiredSubscriber => _isExpiredSubscriber || (_isActiveSubscriber && _isExpiredNow);
  bool get isFreeTrial => _isFreeTrial && isActiveSubscriber;
  int get freeTrialDaysRemaining => _freeTrialDaysRemaining;

  bool get _isExpiredNow {
    if (_subscriptionExpiryDate == null) return false;
    return DateTime.now().isAfter(_subscriptionExpiryDate!);
  }

  Map<String, dynamic>? get currentSubscription => _currentSubscription;
  Map<String, dynamic>? get pendingSupportRequest => _pendingSupportRequest;
  List<Map<String, dynamic>> get plans => _plans;

  bool get canPlay {
    if (_activeMode == 'FREE' || isActiveSubscriber) return true;
    return _activeMode != 'SUBSCRIPTION';
  }

  bool get canDownload {
    if (_activeMode == 'FREE') return true;
    if (_activeMode == 'SUBSCRIPTION' && isActiveSubscriber) return true;
    return isActivePaidSubscriber;
  }

  bool get showAds {
    if (_activeMode != 'ADVERTISEMENT') return false;
    if (isActivePaidSubscriber) return false;
    return true;
  }

  String get permissionMessage => _permissionMessage;
  String? get playbackReason => _permissionMessage.isNotEmpty ? _permissionMessage : null;
  String? get downloadReason => _permissionMessage.isNotEmpty ? _permissionMessage : null;
  String get permissionCode => _permissionCode;
  bool get isLoading => _isLoading;

  Future<void> _loadCachedState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _selectedCountryCode = prefs.getString('selected_country_code') ?? '';
      _selectedCurrency = prefs.getString('selected_currency') ?? '';
      if (_selectedCountryCode.isEmpty) {
        final localeCountry = WidgetsBinding.instance.platformDispatcher.locale.countryCode?.toUpperCase() ?? '';
        final tzName = DateTime.now().timeZoneName.toUpperCase();
        final tzOffset = DateTime.now().timeZoneOffset;
        if (tzOffset.inMinutes == 330 || tzName.contains('IST') || localeCountry == 'IN') {
          _selectedCountryCode = 'IN';
          _selectedCurrency = 'INR';
        } else if (localeCountry.isNotEmpty) {
          _selectedCountryCode = localeCountry;
        }
      }
      final cachedJson = prefs.getString('monetization_config_cache');
      if (cachedJson != null && cachedJson.isNotEmpty) {
        final data = jsonDecode(cachedJson);
        if (data is Map<String, dynamic>) {
          _applyConfigMap(data, notify: true);
        }
      }
    } catch (e) {
      debugPrint('[MonetizationService] Error loading cached state: $e');
    }
  }

  Future<void> setCountryCurrency(String countryCode, String currency) async {
    _selectedCountryCode = countryCode.trim().toUpperCase();
    _selectedCurrency = currency.trim().toUpperCase();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selected_country_code', _selectedCountryCode);
    await prefs.setString('selected_currency', _selectedCurrency);
    await fetchConfig(showLoader: true);
  }

  void startPolling({Duration interval = const Duration(seconds: 10)}) {
    _pollTimer?.cancel();
    fetchConfig();
    _pollTimer = Timer.periodic(interval, (_) {
      fetchConfig();
    });
  }

  void stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<String> _getAuthHeader() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('access_token') ?? '';
    if (token.isEmpty) return '';
    return token.startsWith('Bearer ') ? token : 'Bearer $token';
  }

  Future<void> fetchConfig({bool showLoader = false}) async {
    if (showLoader) {
      _isLoading = true;
      notifyListeners();
    }

    try {
      final authHeader = await _getAuthHeader();
      final headers = <String, String>{
        'Accept': 'application/json',
        if (authHeader.isNotEmpty) 'Authorization': authHeader,
      };

      final prefs = await SharedPreferences.getInstance();
      final savedUserCountry = prefs.getString('userCountryId') ?? prefs.getString('userCountryCode') ?? '';
      if (savedUserCountry.isNotEmpty) {
        _selectedCountryCode = savedUserCountry;
      }
      final queryParams = <String, String>{};
      if (_selectedCountryCode.isNotEmpty) queryParams['country'] = _selectedCountryCode;
      if (_selectedCurrency.isNotEmpty) queryParams['currency'] = _selectedCurrency;
      final configUri = Uri.parse('$_baseUrl/api/monetization/config').replace(
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );

      final response = await http
          .get(configUri, headers: headers)
          .timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['status'] == true) {
          final prevCanPlay = canPlay;
          _applyConfigMap(data, notify: true);

          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('monetization_config_cache', jsonEncode(data));

          // If playback was previously allowed and is now blocked (e.g., Admin switched to Subscription Mode
          // or user's subscription expired while in Subscription Mode), immediately stop active playback!
          if (prevCanPlay && !canPlay) {
            onPlaybackRevoked?.call(
              _permissionMessage.isNotEmpty
                  ? _permissionMessage
                  : 'An active subscription is required to play songs.',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[MonetizationService] fetchConfig error: $e');
    } finally {
      if (showLoader) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  void _applyConfigMap(Map<String, dynamic> data, {bool notify = true}) {
    final rawMode = (data['active_monetization_mode'] ?? 'ADVERTISEMENT').toString().toUpperCase().trim();
    if (rawMode == 'SUBSCRIPTION' || rawMode == 'FREE' || rawMode == 'ADVERTISEMENT') {
      _activeMode = rawMode;
    } else {
      _activeMode = 'ADVERTISEMENT';
    }

    _advertisementsEnabled = data['advertisements_enabled'] == true || data['advertisements_enabled'] == 'true';
    _subscriptionEnabled = data['subscription_enabled'] != false && data['subscription_enabled'] != 'false';
    _subscriptionPrice = double.tryParse((data['subscription_price'] ?? 2).toString()) ?? 2.0;
    _yearlySubscriptionPrice = double.tryParse((data['yearly_subscription_price'] ?? 20).toString()) ?? 20.0;
    _basePriceGbp = double.tryParse((data['base_subscription_price_gbp'] ?? 2).toString()) ?? 2.0;
    _baseYearlyPriceGbp = double.tryParse((data['base_yearly_price_gbp'] ?? 20).toString()) ?? 20.0;
    if (data['payment_routing_mode'] != null) {
      final rm = data['payment_routing_mode'].toString().trim().toLowerCase();
      if (rm == 'hybrid' || rm == 'revenuecat' || rm == 'stripe') {
        _paymentRoutingMode = rm;
      }
    }
    if (data['payment_gateway_enabled'] != null) {
      _paymentGatewayEnabled =
          data['payment_gateway_enabled'] == true ||
          data['payment_gateway_enabled'] == 'true' ||
          data['payment_gateway_enabled'] == 1 ||
          data['payment_gateway_enabled'] == '1';
    }
    if (data['latest_android_version'] != null &&
        data['latest_android_version'].toString().trim().isNotEmpty) {
      _latestAndroidVersion = data['latest_android_version'].toString().trim();
    }
    if (data['latest_android_build_number'] != null) {
      _latestAndroidBuildNumber =
          int.tryParse(data['latest_android_build_number'].toString()) ?? _latestAndroidBuildNumber;
    }
    if (data['latest_ios_version'] != null &&
        data['latest_ios_version'].toString().trim().isNotEmpty) {
      _latestIosVersion = data['latest_ios_version'].toString().trim();
    }
    if (data['latest_ios_build_number'] != null) {
      _latestIosBuildNumber =
          int.tryParse(data['latest_ios_build_number'].toString()) ?? _latestIosBuildNumber;
    }
    if (data['play_store_url'] != null) {
      _playStoreUrl = data['play_store_url'].toString().trim();
    }
    if (data['app_store_url'] != null) {
      _appStoreUrl = data['app_store_url'].toString().trim();
    }
    _stripeEnabled = data['stripe_enabled'] != false && data['stripe_enabled'] != 'false';
    if (data['stripe_publishable_key'] != null) {
      _stripePublishableKey = data['stripe_publishable_key'].toString();
    }
    if (data['stripe_mode'] != null) {
      _stripeMode = data['stripe_mode'].toString();
    }
    if (data['stripe_currency'] != null) {
      _stripeCurrency = data['stripe_currency'].toString();
    }
    _revenuecatEnabled = data['revenuecat_enabled'] != false && data['revenuecat_enabled'] != 'false';
    _revenuecatConfigured = data['revenuecat_configured'] == true || data['revenuecat_configured'] == 'true';
    if (data['revenuecat_ios_api_key'] != null) {
      final incomingIosKey = data['revenuecat_ios_api_key'].toString().trim();
      _revenuecatIosApiKey = incomingIosKey.isNotEmpty ? incomingIosKey : _defaultIosRevenueCatKey;
    }
    if (data['revenuecat_android_api_key'] != null) {
      _revenuecatAndroidApiKey = data['revenuecat_android_api_key'].toString().trim();
    }
    if (data['revenuecat_stripe_public_key'] != null) {
      _revenuecatStripePublicKey = data['revenuecat_stripe_public_key'].toString().trim();
    }
    if (data['revenuecat_entitlement_id'] != null && data['revenuecat_entitlement_id'].toString().trim().isNotEmpty) {
      _revenuecatEntitlementId = data['revenuecat_entitlement_id'].toString().trim();
    }
    if (data['revenuecat_offering_id'] != null && data['revenuecat_offering_id'].toString().trim().isNotEmpty) {
      _revenuecatOfferingId = data['revenuecat_offering_id'].toString().trim();
    }
    if (data['revenuecat_monthly_product_id'] != null && data['revenuecat_monthly_product_id'].toString().trim().isNotEmpty) {
      _revenuecatMonthlyProductId = data['revenuecat_monthly_product_id'].toString().trim();
    }
    if (data['revenuecat_yearly_product_id'] != null && data['revenuecat_yearly_product_id'].toString().trim().isNotEmpty) {
      _revenuecatYearlyProductId = data['revenuecat_yearly_product_id'].toString().trim();
    }

    if (hasPlatformRevenueCatKey && _revenuecatEnabled) {
      unawaited(
        RevenueCatService().ensureConfigured(
          iosApiKey: _revenuecatIosApiKey,
          androidApiKey: _revenuecatAndroidApiKey,
          monetization: this,
        ),
      );
    }
    if (data['detected_country'] != null) {
      _detectedCountryCode = data['detected_country'].toString();
    }
    if (data['detected_country_name'] != null) {
      _detectedCountryName = data['detected_country_name'].toString();
    }
    if (data['detected_country_flag'] != null) {
      _detectedCountryFlag = data['detected_country_flag'].toString();
    }
    if (data['detected_currency'] != null) {
      _detectedCurrency = data['detected_currency'].toString();
    }
    if (data['detected_currency_symbol'] != null) {
      _detectedCurrencySymbol = data['detected_currency_symbol'].toString();
    }
    if (data['country_price_matrix'] is List) {
      _countryPriceMatrix = (data['country_price_matrix'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    if (data['support_phone'] != null) _supportPhone = data['support_phone'].toString();
    if (data['support_email'] != null) _supportEmail = data['support_email'].toString();
    if (data['support_whatsapp'] != null) _supportWhatsapp = data['support_whatsapp'].toString();
    if (data['support_message'] != null) _supportMessage = data['support_message'].toString();

    _subscriptionStatus = (data['subscription_status'] ?? 'free').toString();
    if (data['subscription_expiry_date'] != null && data['subscription_expiry_date'].toString().isNotEmpty) {
      _subscriptionExpiryDate = DateTime.tryParse(data['subscription_expiry_date'].toString());
    } else {
      _subscriptionExpiryDate = null;
    }

    _isActiveSubscriber = data['isActiveSubscriber'] == true;
    _isExpiredSubscriber = data['isExpiredSubscriber'] == true;
    _isFreeTrial = data['isFreeTrial'] == true;
    _freeTrialDaysRemaining = int.tryParse((data['freeTrialDaysRemaining'] ?? 0).toString()) ?? 0;

    if (data['currentSubscription'] is Map) {
      _currentSubscription = Map<String, dynamic>.from(data['currentSubscription']);
    } else {
      _currentSubscription = null;
    }

    if (data['pendingSupportRequest'] is Map) {
      _pendingSupportRequest = Map<String, dynamic>.from(data['pendingSupportRequest']);
    } else {
      _pendingSupportRequest = null;
    }

    if (data['subscription_plans'] is List) {
      _plans = (data['subscription_plans'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    if (data['permissions'] is Map) {
      final perms = data['permissions'] as Map;
      _canPlay = perms['canPlay'] == true;
      _canDownload = perms['canDownload'] == true;
      _showAds = perms['showAds'] == true;
      _permissionMessage = (perms['message'] ?? '').toString();
      _permissionCode = (perms['code'] ?? 'ALLOWED').toString();
    }

    if (notify) {
      notifyListeners();
    }
  }

  /// Validates playback permission with the backend API before playing a song.
  Future<bool> verifyPlaybackPermission({String? songId}) async {
    try {
      final authHeader = await _getAuthHeader();
      final uri = Uri.parse(
        '$_baseUrl/api/monetization/check-playback?strict=true${songId != null ? '&songId=$songId' : ''}',
      );
      final response = await http.get(
        uri,
        headers: {
          'Accept': 'application/json',
          if (authHeader.isNotEmpty) 'Authorization': authHeader,
        },
      ).timeout(const Duration(seconds: 4));

      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        if (data['active_monetization_mode'] != null) {
          _activeMode = data['active_monetization_mode'].toString().toUpperCase();
        }
        if (data['subscription_status'] != null) {
          _subscriptionStatus = data['subscription_status'].toString();
          _isActiveSubscriber = data['isActiveSubscriber'] != null
              ? data['isActiveSubscriber'] == true
              : _subscriptionStatus == 'active';
          _isExpiredSubscriber = _subscriptionStatus == 'expired' || _subscriptionStatus == 'cancelled';
        }
        if (data['isFreeTrial'] != null) {
          _isFreeTrial = data['isFreeTrial'] == true;
        }
        if (data['showAds'] != null) {
          _showAds = data['showAds'] == true;
          if (_showAds) _advertisementsEnabled = true;
        }
        if (data['canDownload'] != null) {
          _canDownload = data['canDownload'] == true;
        }
        if (data['message'] != null) {
          _permissionMessage = data['message'].toString();
        }
        notifyListeners();
        return response.statusCode == 200 && data['canPlay'] == true;
      }
    } catch (e) {
      debugPrint('[MonetizationService] verifyPlaybackPermission fallback to local: $e');
    }
    return canPlay;
  }

  /// Validates download permission with the backend API before downloading a song/playlist.
  Future<bool> verifyDownloadPermission({String? songId}) async {
    try {
      final authHeader = await _getAuthHeader();
      final uri = Uri.parse(
        '$_baseUrl/api/monetization/check-download?strict=true${songId != null ? '&songId=$songId' : ''}',
      );
      final response = await http.get(
        uri,
        headers: {
          'Accept': 'application/json',
          if (authHeader.isNotEmpty) 'Authorization': authHeader,
        },
      ).timeout(const Duration(seconds: 4));

      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        if (data['message'] != null) {
          _permissionMessage = data['message'].toString();
        }
        notifyListeners();
        return response.statusCode == 200 && data['canDownload'] == true;
      }
    } catch (e) {
      debugPrint('[MonetizationService] verifyDownloadPermission fallback to local: $e');
    }
    return canDownload;
  }

  bool _isSemanticVersionNewer(String candidate, String installed) {
    final cParts = candidate
        .split('+')[0]
        .split('-')
        .first
        .split('.')
        .map((e) => int.tryParse(e.trim()) ?? 0)
        .toList();
    final iParts = installed
        .split('+')[0]
        .split('-')
        .first
        .split('.')
        .map((e) => int.tryParse(e.trim()) ?? 0)
        .toList();
    final maxLen = cParts.length > iParts.length ? cParts.length : iParts.length;
    for (int i = 0; i < maxLen; i++) {
      final cv = i < cParts.length ? cParts[i] : 0;
      final iv = i < iParts.length ? iParts[i] : 0;
      if (cv > iv) return true;
      if (cv < iv) return false;
    }
    return false;
  }

  /// Checks whether a newer app update (2nd Release with Payment Gateway) is available
  /// via real-time Admin release metadata, Payment Option enablement, or live App Store / Play Store lookup.
  Future<({bool updateAvailable, String storeUrl, String latestVersionLabel})>
      checkUpdateAvailabilityForPayment() async {
    await fetchConfig();

    String installedVersion = '1.0.0';
    int installedBuild = 37;
    String pkgName = !kIsWeb && Platform.isIOS ? 'com.Aruvi.iOS' : 'com.example.aruviflutter';

    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.trim().isNotEmpty) {
        installedVersion = info.version.trim();
      }
      installedBuild = int.tryParse(info.buildNumber.trim()) ?? installedBuild;
      if (info.packageName.trim().isNotEmpty) {
        pkgName = info.packageName.trim();
      }
    } catch (_) {}

    final bool isIos = !kIsWeb && Platform.isIOS;
    final int serverLatestBuild = isIos ? _latestIosBuildNumber : _latestAndroidBuildNumber;
    final String serverLatestVer = isIos ? _latestIosVersion : _latestAndroidVersion;
    String resolvedStoreUrl = isIos ? _appStoreUrl : _playStoreUrl;
    String latestLabel = serverLatestVer;
    bool updateAvailable = false;

    if (serverLatestBuild > installedBuild ||
        _isSemanticVersionNewer(serverLatestVer, installedVersion)) {
      updateAvailable = true;
    }

    // If Admin enabled the 2nd-Release Payment Gateway while user is still on a 1st-Release non-payment binary
    if (_paymentGatewayEnabled && !kPaymentGatewayIntegratedInBuild) {
      updateAvailable = true;
    }

    // Also query live App Store / Play Store metadata if not already flagged
    if (!updateAvailable && !kIsWeb) {
      if (Platform.isIOS) {
        try {
          final lookupUri = Uri.parse(
            'https://itunes.apple.com/lookup?bundleId=${Uri.encodeComponent(pkgName)}',
          );
          final res = await http.get(lookupUri).timeout(const Duration(seconds: 3));
          if (res.statusCode == 200) {
            final decoded = jsonDecode(res.body);
            if (decoded is Map &&
                decoded['results'] is List &&
                (decoded['results'] as List).isNotEmpty) {
              final first = (decoded['results'] as List).first;
              if (first is Map) {
                final storeVer = (first['version'] ?? '').toString().trim();
                final trackUrl = (first['trackViewUrl'] ?? '').toString().trim();
                if (trackUrl.isNotEmpty && resolvedStoreUrl.isEmpty) {
                  resolvedStoreUrl = trackUrl;
                }
                if (storeVer.isNotEmpty &&
                    _isSemanticVersionNewer(storeVer, installedVersion)) {
                  updateAvailable = true;
                  latestLabel = storeVer;
                }
              }
            }
          }
        } catch (_) {}
      } else if (Platform.isAndroid) {
        try {
          final playUri = Uri.parse(
            'https://play.google.com/store/apps/details?id=${Uri.encodeComponent(pkgName)}&hl=en',
          );
          final res = await http.get(playUri).timeout(const Duration(seconds: 3));
          if (res.statusCode == 200) {
            final match = RegExp(r'\[\[\["(\d+\.\d+(?:\.\d+)?)"\]\]').firstMatch(res.body);
            final storeVer = match?.group(1)?.trim() ?? '';
            if (storeVer.isNotEmpty &&
                _isSemanticVersionNewer(storeVer, installedVersion)) {
              updateAvailable = true;
              latestLabel = storeVer;
            }
          }
        } catch (_) {}
      }
    }

    if (resolvedStoreUrl.isEmpty && !kIsWeb) {
      if (Platform.isAndroid) {
        resolvedStoreUrl = 'https://play.google.com/store/apps/details?id=$pkgName';
      } else if (Platform.isIOS) {
        resolvedStoreUrl = 'itms-beta://';
      }
    }

    return (
      updateAvailable: updateAvailable,
      storeUrl: resolvedStoreUrl,
      latestVersionLabel: latestLabel,
    );
  }

  /// Completes a 1-tap in-app recurring subscription via Stripe + RevenueCat sync
  /// without redirecting out to an external checkout.stripe.com browser page.
  Future<Map<String, dynamic>> oneTapStripeSubscribe({
    required String billingCycle,
    int? planId,
    String? planCode,
  }) async {
    final authHeader = await _getAuthHeader();
    if (authHeader.isEmpty) {
      return {
        'status': false,
        'message': 'Please log in to subscribe.',
      };
    }

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/api/monetization/stripe/one-tap-subscribe'),
            headers: {
              'Authorization': authHeader,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'billingCycle': billingCycle,
              'currency': _detectedCurrency,
              'countryCode': _detectedCountryCode,
              if (planId != null) 'planId': planId,
              if (planCode != null) 'planCode': planCode,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        if (data['status'] == true) {
          _applyConfigMap(data, notify: true);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('monetization_config_cache', jsonEncode(data));
        }
        return data;
      }
    } catch (e) {
      return {
        'status': false,
        'message': 'Network error while completing 1-tap subscription: $e',
      };
    }
    return {'status': false, 'message': 'Unable to complete 1-tap subscription.'};
  }

  /// Creates a Stripe Checkout Session for the selected plan and returns { status, sessionId, checkoutUrl }.
  Future<Map<String, dynamic>> createStripeCheckoutSession({
    required String billingCycle,
    int? planId,
    String? planCode,
  }) async {
    final authHeader = await _getAuthHeader();
    if (authHeader.isEmpty) {
      return {
        'status': false,
        'message': 'Please log in to subscribe with Stripe.'
      };
    }

    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/api/monetization/stripe/create-checkout-session'),
        headers: {
          'Authorization': authHeader,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'billingCycle': billingCycle,
          'currency': _detectedCurrency,
          'countryCode': _detectedCountryCode,
          if (planId != null) 'planId': planId,
          if (planCode != null) 'planCode': planCode,
        }),
      ).timeout(const Duration(seconds: 12));

      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        return data;
      }
    } catch (e) {
      return {
        'status': false,
        'message': 'Network error while starting Stripe Checkout: $e'
      };
    }
    return {'status': false, 'message': 'Unable to start Stripe Checkout.'};
  }

  /// Verifies a completed Stripe Checkout session and immediately activates Aruvi Premium.
  Future<Map<String, dynamic>> verifyStripeSession(String sessionId) async {
    final authHeader = await _getAuthHeader();
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/api/monetization/stripe/verify-session'),
        headers: {
          if (authHeader.isNotEmpty) 'Authorization': authHeader,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'sessionId': sessionId}),
      ).timeout(const Duration(seconds: 12));

      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        if (data['status'] == true) {
          _applyConfigMap(data, notify: true);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('monetization_config_cache', jsonEncode(data));
        }
        return data;
      }
    } catch (e) {
      return {
        'status': false,
        'message': 'Error verifying Stripe payment: $e'
      };
    }
    return {'status': false, 'message': 'Unable to verify Stripe payment.'};
  }

  /// Verifies a RevenueCat native In-App Purchase or restored entitlement with the backend.
  Future<Map<String, dynamic>> verifyRevenueCatPurchase({
    String? appUserId,
    required String productIdentifier,
    String billingCycle = 'monthly',
    String? entitlementId,
    String? expiresDate,
    String? purchaseDate,
    String? transactionId,
    String? store,
    String? currency,
    double? price,
    bool entitlementActive = true,
  }) async {
    final authHeader = await _getAuthHeader();
    if (authHeader.isEmpty) {
      return {
        'status': false,
        'message': 'Please log in to verify your subscription.',
      };
    }

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/api/monetization/revenuecat/verify'),
            headers: {
              'Authorization': authHeader,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              if (appUserId != null) 'appUserId': appUserId,
              'productIdentifier': productIdentifier,
              'billingCycle': billingCycle,
              'entitlementId': entitlementId ?? _revenuecatEntitlementId,
              if (expiresDate != null) 'expiresDate': expiresDate,
              if (purchaseDate != null) 'purchaseDate': purchaseDate,
              if (transactionId != null) 'transactionId': transactionId,
              if (store != null) 'store': store,
              'currency': currency ?? _detectedCurrency,
              if (price != null) 'price': price,
              'entitlementActive': entitlementActive,
            }),
          )
          .timeout(const Duration(seconds: 12));

      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        if (data['status'] == true) {
          _applyConfigMap(data, notify: true);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('monetization_config_cache', jsonEncode(data));
        }
        return data;
      }
    } catch (e) {
      return {
        'status': false,
        'message': 'Error verifying RevenueCat purchase: $e',
      };
    }
    return {'status': false, 'message': 'Unable to verify RevenueCat purchase.'};
  }

  /// Sends a subscription activation request to the Support Team / Admin Panel.
  Future<Map<String, dynamic>> requestSubscriptionFromSupport({
    required String billingCycle,
    int? planId,
    String? planCode,
    String? contactNumber,
    String? userMessage,
  }) async {
    final authHeader = await _getAuthHeader();
    if (authHeader.isEmpty) {
      return {
        'status': false,
        'message': 'Please log in to request a subscription from Support.'
      };
    }

    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/api/monetization/request-subscription'),
        headers: {
          'Authorization': authHeader,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'billingCycle': billingCycle,
          if (planId != null) 'planId': planId,
          if (planCode != null) 'planCode': planCode,
          if (contactNumber != null) 'contactNumber': contactNumber,
          if (userMessage != null) 'userMessage': userMessage,
        }),
      ).timeout(const Duration(seconds: 8));

      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        if (data['status'] == true) {
          _applyConfigMap(data, notify: true);
        }
        return data;
      }
    } catch (e) {
      return {
        'status': false,
        'message': 'Network error while contacting support: $e'
      };
    }
    return {'status': false, 'message': 'Unable to submit request.'};
  }

  Future<Map<String, dynamic>> restorePurchases() async {
    final authHeader = await _getAuthHeader();
    if (authHeader.isEmpty) {
      return {'status': false, 'message': 'Please log in to check your subscription status.'};
    }
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/api/monetization/restore-purchases'),
        headers: {
          'Authorization': authHeader,
          'Content-Type': 'application/json',
        },
      ).timeout(const Duration(seconds: 8));
      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        _applyConfigMap(data, notify: true);
        return data;
      }
    } catch (e) {
      return {'status': false, 'message': 'Failed to refresh subscription status: $e'};
    }
    return {'status': false, 'message': 'Failed to restore purchases.'};
  }

  Future<Map<String, dynamic>> cancelSubscription({bool immediate = false}) async {
    final authHeader = await _getAuthHeader();
    if (authHeader.isEmpty) {
      return {'status': false, 'message': 'Please log in first.'};
    }
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/api/monetization/cancel-subscription'),
        headers: {
          'Authorization': authHeader,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'immediate': immediate}),
      ).timeout(const Duration(seconds: 8));
      final data = jsonDecode(response.body);
      if (data is Map<String, dynamic>) {
        _applyConfigMap(data, notify: true);
        return data;
      }
    } catch (e) {
      return {'status': false, 'message': 'Error cancelling subscription: $e'};
    }
    return {'status': false, 'message': 'Failed to cancel subscription.'};
  }

  /// Displays a clean bottom sheet when playback or download is restricted by Monetization rules.
  void showRestrictionSheet(
    BuildContext context, {
    required bool isForDownload,
    String? customReason,
  }) {
    final bool expired = isExpiredSubscriber;
    final String title = isForDownload
        ? (expired ? 'Membership Expired — Downloads Locked' : 'Premium Membership Required')
        : (expired ? 'Membership Expired — Renew to Play' : 'Premium Membership Required');

    final String subtitle = (customReason != null && customReason.trim().isNotEmpty)
        ? customReason
        : (isForDownload
            ? (expired
                ? 'Your Premium Membership has expired. Subscribe in one tap to unlock offline song downloads immediately.'
                : 'Unlock full access to offline song and playlist downloads with Premium Membership.')
            : (expired
                ? 'Your membership has expired. Subscribe in one tap to continue playing and downloading songs.'
                : 'Unlock full access to ad-free playback and offline downloads. Automatically renews monthly. Cancel anytime.'));

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (sheetCtx) {
        return Container(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
          decoration: const BoxDecoration(
            color: Color(0xFF1A1A1A),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 20),
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFEB1C24), Color(0xFFFF6B35)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  isForDownload ? Icons.download_for_offline_rounded : Icons.workspace_premium_rounded,
                  color: Colors.white,
                  size: 36,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 14,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(sheetCtx);
                    onNavigateToPremiumTab?.call();
                  },
                  icon: const Icon(Icons.workspace_premium_rounded, color: Colors.black),
                  label: Text(
                    expired ? 'Renew Membership • $formattedHeadlinePrice / month' : 'Subscribe • $formattedHeadlinePrice / month',
                    style: const TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
