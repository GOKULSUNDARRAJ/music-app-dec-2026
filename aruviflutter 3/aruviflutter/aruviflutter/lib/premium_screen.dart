import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'services/monetization_service.dart';
import 'services/revenuecat_service.dart';
import 'stripe_checkout_screen.dart';

/// Renders the Aruvi round wave logo (`assets/images/aruvi_round_logo.png`) in White
/// (a monochrome white/grey circle with the 3 inner Aruvi S-waves cut out in black),
/// matching the Spotify Premium icon aesthetic requested by the user.
class AruviWhiteLogoIcon extends StatelessWidget {
  final double size;
  final Color color;

  const AruviWhiteLogoIcon({
    super.key,
    this.size = 24,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final double rScale = (color.r * 255.0).round() / 255.0;
    final double gScale = (color.g * 255.0).round() / 255.0;
    final double bScale = (color.b * 255.0).round() / 255.0;

    return SizedBox(
      width: size,
      height: size,
      child: ColorFiltered(
        colorFilter: ColorFilter.matrix(<double>[
          0, 1.15 * rScale, 0, 0, -40 * rScale,
          0, 1.15 * gScale, 0, 0, -40 * gScale,
          0, 1.15 * bScale, 0, 0, -40 * bScale,
          0, 0, 0, 1, 0,
        ]),
        child: Image.asset(
          'assets/images/aruvi_round_logo.png',
          width: size,
          height: size,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}

class PremiumScreen extends StatefulWidget {
  const PremiumScreen({super.key});

  @override
  State<PremiumScreen> createState() => _PremiumScreenState();
}

class _PremiumScreenState extends State<PremiumScreen> with WidgetsBindingObserver {
  final MonetizationService _monetization = MonetizationService();
  bool _isSubmitting = false;
  bool _isRestoring = false;
  String? _pendingStripeSessionId;
  String? _pendingStripePlanName;
  bool _verifyingExternalStripe = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _monetization.fetchConfig(showLoader: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _pendingStripeSessionId != null) {
      _verifyPendingExternalStripe();
    }
  }

  Future<void> _verifyPendingExternalStripe() async {
    final String? sessionId = _pendingStripeSessionId;
    if (sessionId == null || sessionId.isEmpty || _verifyingExternalStripe) return;
    _verifyingExternalStripe = true;
    final String planName = _pendingStripePlanName ?? 'Aruvi Premium';

    try {
      // Allow brief time for DeepLinkService or Stripe webhook to settle first.
      await Future.delayed(const Duration(milliseconds: 600));
      final res = await _monetization.verifyStripeSession(sessionId);
      if (res['status'] == true) {
        _pendingStripeSessionId = null;
        _pendingStripePlanName = null;
        await _monetization.fetchConfig(showLoader: true);
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text('🎉 $planName activated! Enjoy ad-free music & downloads.'),
              backgroundColor: const Color(0xFF1ED760),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 4),
            ),
          );
      } else {
        // Clear pending session after checking on resume so we don't re-verify forever if cancelled.
        _pendingStripeSessionId = null;
        _pendingStripePlanName = null;
      }
    } catch (_) {
      _pendingStripeSessionId = null;
      _pendingStripePlanName = null;
    } finally {
      _verifyingExternalStripe = false;
    }
  }

  String _formatPlanPrice(Map<String, dynamic> plan) {
    final String sym = (plan['currencySymbol'] ?? _monetization.detectedCurrencySymbol).toString();
    final String curr = (plan['currency'] ?? _monetization.detectedCurrency).toString();
    final double rawPrice = double.tryParse((plan['price'] ?? _monetization.subscriptionPrice).toString()) ?? 2.0;
    final bool isWhole = ['INR', 'LKR', 'JPY'].contains(curr) || (rawPrice == rawPrice.roundToDouble());
    return isWhole ? '$sym${rawPrice.toInt()}' : '$sym${rawPrice.toStringAsFixed(2)}';
  }

  Future<void> _startHybridPurchase(
    Map<String, dynamic> plan, {
    bool forceStripe = false,
  }) async {
    if (_isSubmitting || _isRestoring) return;

    if (forceStripe) {
      await _startStripeCheckout(plan);
      return;
    }

    if (_monetization.paymentRoutingMode == 'hybrid') {
      _showUkPaymentMethodSheet(plan);
      return;
    }

    if (_monetization.paymentRoutingMode == 'revenuecat') {
      if (_monetization.hasPlatformRevenueCatKey) {
        await _runRevenueCatPurchase(plan);
      } else {
        _showRevenueCatSetupPrompt(plan);
      }
      return;
    }

    await _startStripeCheckout(plan);
  }

  Future<void> _runRevenueCatPurchase(Map<String, dynamic> plan) async {
    if (_isSubmitting || _isRestoring) return;
    final String planName = (plan['name'] ?? 'Premium Monthly').toString();
    final String billingCycle = (plan['billingCycle'] ?? 'monthly').toString();

    setState(() => _isSubmitting = true);
    final rcResult = await RevenueCatService().purchasePlan(
      billingCycle: billingCycle,
      monetization: _monetization,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (rcResult.success) {
      await _monetization.fetchConfig(showLoader: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('🎉 $planName activated! Enjoy ad-free music & downloads.'),
          backgroundColor: const Color(0xFF1ED760),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    if (rcResult.cancelled) {
      return;
    }

    if (rcResult.fallbackToStripe &&
        _monetization.paymentRoutingMode == 'hybrid' &&
        _monetization.stripeEnabled) {
      await _startStripeCheckout(plan);
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(rcResult.message),
        backgroundColor: Colors.redAccent,
      ),
    );
  }

  void _showRevenueCatSetupPrompt(Map<String, dynamic> plan) {
    final bool isIOS = !kIsWeb && Platform.isIOS;
    final String storeName = isIOS ? 'Apple App Store' : 'Google Play Billing';
    final String keyHint = isIOS ? 'iOS Public Key (appl_...)' : 'Android Public Key (goog_...)';
    final String planName = (plan['name'] ?? 'Premium Monthly').toString();
    final String priceStr = _formatPlanPrice(plan);

    showDialog<void>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(
              isIOS ? Icons.apple_rounded : Icons.shop_rounded,
              color: Colors.white,
              size: 24,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '$storeName Setup',
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Text(
          'RevenueCat $storeName billing is ready in the app. Paste your RevenueCat $keyHint in Admin Portal → Payment Gateway to activate native store purchases.\n\n'
          'Meanwhile, you can subscribe to $planName ($priceStr) right now using Stripe UK Checkout (Apple Pay, Google Pay, Pay By Bank App & Card).',
          style: const TextStyle(color: Colors.white70, fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(),
            child: const Text('Cancel', style: TextStyle(color: Colors.white60)),
          ),
          if (_monetization.stripeEnabled)
            ElevatedButton(
              onPressed: () {
                Navigator.of(dlgCtx).pop();
                _startStripeCheckout(plan);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1ED760),
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
              ),
              child: const Text(
                'Pay with Stripe UK',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
        ],
      ),
    );
  }

  void _showUkPaymentMethodSheet(Map<String, dynamic> plan) {
    final bool isIOS = !kIsWeb && Platform.isIOS;
    final String planName = (plan['name'] ?? 'Premium Monthly').toString();
    final String billingCycle = (plan['billingCycle'] ?? 'monthly').toString();
    final String priceStr = _formatPlanPrice(plan);
    final String currCode = (plan['currency'] ?? _monetization.detectedCurrency).toString();
    final bool rcReady = _monetization.revenuecatEnabled && _monetization.hasPlatformRevenueCatKey;

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
          decoration: const BoxDecoration(
            color: Color(0xFF16181D),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1ED760).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.lock_rounded, color: Color(0xFF1ED760), size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Choose Payment Method',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$planName • $priceStr ($currCode • ${billingCycle.toUpperCase()})',
                            style: const TextStyle(
                              color: Color(0xFF1ED760),
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // Option 1: RevenueCat Native In-App Purchase (Apple App Store / Google Play)
                if (_monetization.revenuecatEnabled) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      if (rcReady) {
                        _runRevenueCatPurchase(plan);
                      } else {
                        _showRevenueCatSetupPrompt(plan);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF21252D),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: rcReady ? const Color(0xFF1ED760).withValues(alpha: 0.65) : Colors.white24,
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              isIOS ? Icons.apple_rounded : Icons.shop_rounded,
                              color: Colors.white,
                              size: 26,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        isIOS ? 'Apple App Store & Apple Pay' : 'Google Play & Google Pay',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: rcReady
                                            ? const Color(0xFF1ED760).withValues(alpha: 0.2)
                                            : Colors.orange.withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        rcReady ? 'IN-APP' : 'API KEY NEEDED',
                                        style: TextStyle(
                                          color: rcReady ? const Color(0xFF1ED760) : Colors.orangeAccent,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  isIOS
                                      ? 'Instant iOS subscription managed via Apple ID & RevenueCat'
                                      : 'Instant Android subscription managed via Google Play & RevenueCat',
                                  style: const TextStyle(color: Colors.white60, fontSize: 12, height: 1.35),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // Option 2: Stripe UK Checkout (Apple Pay / Google Pay / Pay By Bank App / Card)
                if (_monetization.stripeEnabled)
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      _startStripeCheckout(plan);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF21252D),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFF635BFF).withValues(alpha: 0.8),
                          width: 1.3,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: const Color(0xFF635BFF).withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.credit_card_rounded,
                              color: Color(0xFFA5B4FC),
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Flexible(
                                      child: Text(
                                        'Stripe UK Checkout',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF635BFF).withValues(alpha: 0.25),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        '£ GBP • READY',
                                        style: TextStyle(
                                          color: Color(0xFFC7D2FE),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  isIOS
                                      ? 'Apple Pay • Pay By Bank App • UK & International Cards'
                                      : 'Google Pay • Pay By Bank App • UK & International Cards',
                                  style: const TextStyle(color: Colors.white60, fontSize: 12, height: 1.35),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _handleRestorePurchases() async {
    if (_isSubmitting || _isRestoring) return;
    setState(() => _isRestoring = true);
    final res = await RevenueCatService().restorePurchases(_monetization);
    if (!mounted) return;
    setState(() => _isRestoring = false);

    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.ok ? const Color(0xFF1ED760) : const Color(0xFF334155),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _startStripeCheckout(Map<String, dynamic> plan) async {
    if (_isSubmitting) return;
    final String planName = (plan['name'] ?? 'Premium Monthly').toString();
    final String billingCycle = (plan['billingCycle'] ?? 'monthly').toString();
    final String priceStr = _formatPlanPrice(plan);
    final int? planId = plan['id'] is int ? plan['id'] as int : int.tryParse((plan['id'] ?? '').toString());
    final String planCode = (plan['planCode'] ?? 'aruvi_premium_$billingCycle').toString();

    setState(() => _isSubmitting = true);
    final res = await _monetization.createStripeCheckoutSession(
      billingCycle: billingCycle,
      planId: planId,
      planCode: planCode,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (res['status'] != true || res['checkoutUrl'] == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Unable to open Stripe Checkout').toString()),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final String checkoutUrl = res['checkoutUrl'].toString();
    final String sessionId = (res['sessionId'] ?? '').toString();

    // Open in native SFSafariViewController (iOS) / Chrome Custom Tabs (Android)
    // so Apple Pay and Google Pay work natively alongside Pay By Bank App & Card!
    final Uri? checkoutUri = Uri.tryParse(checkoutUrl);
    if (checkoutUri != null) {
      _pendingStripeSessionId = sessionId;
      _pendingStripePlanName = planName;
      try {
        final bool launched = await launchUrl(
          checkoutUri,
          mode: LaunchMode.inAppBrowserView,
        );
        if (launched) {
          return;
        }
      } catch (_) {
        // Fall through to embedded WebView if Custom Tabs / SFSafariViewController unavailable
      }
      _pendingStripeSessionId = null;
      _pendingStripePlanName = null;
    }

    if (!mounted) return;
    final bool? paid = await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => StripeCheckoutScreen(
          checkoutUrl: checkoutUrl,
          sessionId: sessionId,
          planName: planName,
          priceLabel: priceStr,
        ),
      ),
    );

    if (!mounted) return;
    if (paid == true) {
      await _monetization.fetchConfig(showLoader: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('🎉 $planName activated via Stripe! Enjoy ad-free music & downloads.'),
          backgroundColor: const Color(0xFF1ED760),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  void _openSupportRequestSheet(Map<String, dynamic> plan) {
    final String planName = (plan['name'] ?? 'Premium Monthly').toString();
    final String billingCycle = (plan['billingCycle'] ?? 'monthly').toString();
    final String priceStr = '${plan['currencySymbol'] ?? '₹'}${plan['price'] ?? _monetization.subscriptionPrice.toInt()}';
    final int? planId = plan['id'] is int ? plan['id'] as int : int.tryParse((plan['id'] ?? '').toString());
    final String planCode = (plan['planCode'] ?? 'aruvi_premium_$billingCycle').toString();

    final TextEditingController phoneCtrl = TextEditingController();
    final TextEditingController noteCtrl = TextEditingController(
      text: 'Please enable my $planName ($priceStr) subscription.',
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(sheetCtx).viewInsets.bottom),
          child: Container(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 30),
            decoration: const BoxDecoration(
              color: Color(0xFF1A1A1A),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEB1C24).withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(Icons.support_agent_rounded, color: Color(0xFFEB1C24), size: 28),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Activate $planName',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '$priceStr • ${billingCycle.toUpperCase()} PLAN',
                              style: const TextStyle(
                                color: Color(0xFF1ED760),
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _monetization.supportMessage,
                    style: const TextStyle(color: Colors.white70, fontSize: 13.5, height: 1.45),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Your Contact Number (Optional)',
                      labelStyle: const TextStyle(color: Colors.white60, fontSize: 13),
                      hintText: '+91 98765 43210',
                      hintStyle: const TextStyle(color: Colors.white30),
                      filled: true,
                      fillColor: const Color(0xFF262626),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 2,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Message to Support Team',
                      labelStyle: const TextStyle(color: Colors.white60, fontSize: 13),
                      filled: true,
                      fillColor: const Color(0xFF262626),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isSubmitting
                          ? null
                          : () async {
                              setState(() => _isSubmitting = true);
                              final res = await _monetization.requestSubscriptionFromSupport(
                                billingCycle: billingCycle,
                                planId: planId,
                                planCode: planCode,
                                contactNumber: phoneCtrl.text.trim(),
                                userMessage: noteCtrl.text.trim(),
                              );
                              if (mounted) {
                                setState(() => _isSubmitting = false);
                                Navigator.pop(sheetCtx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    backgroundColor: res['status'] == true
                                        ? const Color(0xFF059669)
                                        : const Color(0xFFDC2626),
                                    content: Text(
                                      (res['message'] ?? 'Request sent to Support Team!').toString(),
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.send_rounded, color: Colors.black, size: 19),
                      label: const Text(
                        'Send Activation Request to Admin',
                        style: TextStyle(color: Colors.black, fontWeight: FontWeight.w800, fontSize: 15),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Divider(color: Colors.white12),
                  const SizedBox(height: 8),
                  const Text(
                    'Direct Support Contact Channels:',
                    style: TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final cleanWa = _monetization.supportWhatsapp.replaceAll(RegExp(r'[^0-9]'), '');
                            final msg = 'Hi Aruvi Support, please enable my $planName ($priceStr) subscription.';
                            final uri = Uri.parse('https://wa.me/$cleanWa?text=${Uri.encodeComponent(msg)}');
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(uri, mode: LaunchMode.externalApplication);
                            }
                          },
                          icon: const Icon(Icons.chat_bubble_outline, color: Color(0xFF25D366), size: 17),
                          label: const Text('WhatsApp', style: TextStyle(color: Colors.white, fontSize: 12.5)),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Colors.white24),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final cleanPhone = _monetization.supportPhone.replaceAll(RegExp(r'[^0-9+]'), '');
                            final uri = Uri.parse('tel:$cleanPhone');
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(uri);
                            }
                          },
                          icon: const Icon(Icons.call_outlined, color: Colors.white70, size: 17),
                          label: const Text('Call Support', style: TextStyle(color: Colors.white, fontSize: 12.5)),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Colors.white24),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final uri = Uri.parse(
                              'mailto:${_monetization.supportEmail}?subject=${Uri.encodeComponent("Enable $planName Subscription")}',
                            );
                            if (await canLaunchUrl(uri)) {
                              await launchUrl(uri);
                            }
                          },
                          icon: const Icon(Icons.email_outlined, color: Colors.white70, size: 17),
                          label: const Text('Email', style: TextStyle(color: Colors.white, fontSize: 12.5)),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Colors.white24),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _monetization,
      builder: (context, _) {
        final bool isActive = _monetization.isActiveSubscriber;
        final bool isSubMode = _monetization.isSubscriptionMode;
        final bool isFreeMode = _monetization.isFreeMode;
        final bool isFreeTrial = _monetization.isFreeTrial;
        final int freeTrialDaysLeft = _monetization.freeTrialDaysRemaining;
        final String symbol = _monetization.detectedCurrencySymbol;
        final String currCode = _monetization.detectedCurrency;
        final String headlinePriceStr = _monetization.formattedHeadlinePrice;
        final double yearlyVal = _monetization.yearlySubscriptionPrice;
        final String yearlyPriceStr = ['INR', 'LKR', 'JPY'].contains(currCode) || (yearlyVal == yearlyVal.roundToDouble())
            ? '$symbol${yearlyVal.toInt()}'
            : '$symbol${yearlyVal.toStringAsFixed(2)}';

        final Map<String, dynamic>? activeSub = _monetization.currentSubscription;
        final String activeCycle = (activeSub?['billingCycle'] ?? 'monthly').toString().toLowerCase();
        final String activePlanName = isFreeTrial
            ? '3-Month Free Trial'
            : (activeSub?['planName']?.toString() ??
                (activeCycle == 'yearly' ? 'Premium Yearly' : 'Premium Monthly'));
        final String activePackageType = isFreeTrial
            ? '3-Month Trial Package'
            : (activeCycle == 'yearly' ? 'Yearly Package' : 'Monthly Package');
        final String activeSubCurrency = (activeSub?['currency'] ?? currCode).toString().toUpperCase();
        final double activeSubPrice = double.tryParse((activeSub?['price'] ?? 0).toString()) ?? 0;
        final String activeAmountPaid = isFreeTrial
            ? '£0 (Free Trial)'
            : '$activeSubPrice $activeSubCurrency';

        final String adminModeLabel = isSubMode
            ? 'SUB MODE'
            : (isFreeMode ? 'ALL FREE MODE' : 'AD MODE');
        final String modeLabel = isFreeTrial
            ? '3-MONTH TRIAL (${freeTrialDaysLeft}D LEFT)'
            : (isActive
                ? 'SUB MODE (ACTIVE)'
                : adminModeLabel);

        final List<Map<String, dynamic>> plans = _monetization.plans.isNotEmpty
            ? _monetization.plans
            : [
                {
                  'id': 1,
                  'name': 'Premium Monthly',
                  'planCode': 'aruvi_premium_monthly',
                  'billingCycle': 'monthly',
                  'durationDays': 30,
                  'price': _monetization.subscriptionPrice,
                  'basePriceGbp': _monetization.basePriceGbp,
                  'currencySymbol': symbol,
                  'currency': currCode,
                  'badgeText': 'POPULAR',
                  'description': 'Ad-free music listening, unlimited song playback, and offline downloads.',
                  'features': [
                    'Ad-free music listening',
                    'Download songs for offline playback',
                    'Play any song in any order without limits',
                  ]
                },
                {
                  'id': 2,
                  'name': 'Premium Yearly',
                  'planCode': 'aruvi_premium_yearly',
                  'billingCycle': 'yearly',
                  'durationDays': 365,
                  'price': yearlyVal,
                  'basePriceGbp': _monetization.baseYearlyPriceGbp,
                  'currencySymbol': symbol,
                  'currency': currCode,
                  'badgeText': 'BEST VALUE • SAVE 16%',
                  'description': '12 months of ad-free music listening and unlimited offline downloads.',
                  'features': [
                    '12 months of ad-free music listening',
                    'Unlimited offline song & playlist downloads',
                    'Play any song in any order without limits',
                  ]
                }
              ];

        final Map<String, dynamic> primaryPlan = plans.first;

        return Scaffold(
          backgroundColor: const Color(0xFF121212),
          body: RefreshIndicator(
            color: const Color(0xFFEB1C24),
            backgroundColor: const Color(0xFF1E1E1E),
            onRefresh: () => _monetization.fetchConfig(showLoader: true),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Spotify-style Hero Header with Tilted Album Art Collage
                      Stack(
                        children: [
                          SizedBox(
                            height: 310,
                            width: double.infinity,
                            child: ClipRect(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  // Decorative tilted album cards background
                                  Container(
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          Color(0xFF3B0D11),
                                          Color(0xFF1F2937),
                                          Color(0xFF121212),
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: -20,
                                    left: -20,
                                    right: -20,
                                    height: 220,
                                    child: Transform.rotate(
                                      angle: -0.18,
                                      child: Opacity(
                                        opacity: 0.42,
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Container(
                                                margin: const EdgeInsets.all(6),
                                                decoration: BoxDecoration(
                                                  borderRadius: BorderRadius.circular(14),
                                                  gradient: const LinearGradient(
                                                    colors: [Color(0xFF8B5CF6), Color(0xFFEC4899)],
                                                  ),
                                                ),
                                                child: const Center(
                                                  child: Icon(Icons.album, size: 64, color: Colors.white54),
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Container(
                                                margin: const EdgeInsets.all(6),
                                                decoration: BoxDecoration(
                                                  borderRadius: BorderRadius.circular(14),
                                                  gradient: const LinearGradient(
                                                    colors: [Color(0xFF10B981), Color(0xFF047857)],
                                                  ),
                                                ),
                                                child: const Center(
                                                  child: Icon(Icons.graphic_eq, size: 64, color: Colors.white54),
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Container(
                                                margin: const EdgeInsets.all(6),
                                                decoration: BoxDecoration(
                                                  borderRadius: BorderRadius.circular(14),
                                                  gradient: const LinearGradient(
                                                    colors: [Color(0xFFEB1C24), Color(0xFFF59E0B)],
                                                  ),
                                                ),
                                                child: const Center(
                                                  child: Icon(Icons.headphones, size: 64, color: Colors.white54),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  // Bottom gradient fade into #121212
                                  Container(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.black.withValues(alpha: 0.15),
                                          const Color(0xFF121212).withValues(alpha: 0.82),
                                          const Color(0xFF121212),
                                        ],
                                        stops: const [0.0, 0.68, 1.0],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            left: 20,
                            right: 20,
                            bottom: 0,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const AruviWhiteLogoIcon(
                                      size: 30,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 8),
                                    const Text(
                                      'Premium',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: isSubMode
                                            ? const Color(0xFFEA580C).withValues(alpha: 0.25)
                                            : (isFreeMode
                                                ? const Color(0xFF2563EB).withValues(alpha: 0.25)
                                                : const Color(0xFF10B981).withValues(alpha: 0.22)),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                          color: isSubMode
                                              ? const Color(0xFFEA580C)
                                              : (isFreeMode ? const Color(0xFF3B82F6) : const Color(0xFF10B981)),
                                        ),
                                      ),
                                      child: Text(
                                        modeLabel,
                                        style: TextStyle(
                                          color: isSubMode
                                              ? const Color(0xFFFDBA74)
                                              : (isFreeMode ? const Color(0xFF93C5FD) : const Color(0xFF6EE7B7)),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  isFreeTrial
                                      ? '3-Month Free Trial Active ($freeTrialDaysLeft days left) with Aruvi.'
                                      : (isActive
                                          ? 'Active: $activePlanName ($activePackageType)'
                                          : (isFreeMode
                                              ? 'All Free Mode Active — Enjoy Unlimited Music & Downloads.'
                                              : 'Listen without limits. Try Premium Standard for $headlinePriceStr with Aruvi.')),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 25,
                                    fontWeight: FontWeight.w900,
                                    height: 1.2,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF242424),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.bolt_rounded,
                                        color: Color(0xFF1ED760),
                                        size: 17,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          isFreeTrial
                                              ? 'Mode: 3-Month Trial • Package: Free Trial • Transitions to $adminModeLabel'
                                              : (isActive
                                                  ? 'Mode: Sub Mode • Package: $activePackageType • Amount: $activeAmountPaid'
                                                  : 'Mode: $adminModeLabel • Monthly: $headlinePriceStr • Yearly: $yearlyPriceStr ($currCode)'),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 20),

                      // Primary White Pill CTA Button (RevenueCat + Stripe UK Hybrid)
                      Builder(
                        builder: (context) {
                          final bool isPurchaseDisabledByMode = isFreeMode;
                          final bool isTopButtonDisabled =
                              _isSubmitting || _isRestoring || isPurchaseDisabledByMode || (isActive && !isFreeTrial);
                          final bool showGreenActiveStyle =
                              !isFreeMode && (isActive && !isFreeTrial);
                          final bool useHybridOrRc =
                              _monetization.paymentRoutingMode == 'hybrid' ||
                              _monetization.shouldTryRevenueCatFirst;

                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Column(
                              children: [
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    onPressed: isTopButtonDisabled
                                        ? null
                                        : () => _startHybridPurchase(primaryPlan),
                                    icon: Icon(
                                      isFreeMode
                                          ? Icons.lock_outline_rounded
                                          : (showGreenActiveStyle
                                              ? Icons.verified_rounded
                                              : (useHybridOrRc
                                                  ? Icons.workspace_premium_rounded
                                                  : Icons.credit_card_rounded)),
                                      color: showGreenActiveStyle
                                          ? const Color(0xFF1ED760)
                                          : (isTopButtonDisabled ? Colors.white54 : Colors.black),
                                      size: 20,
                                    ),
                                    label: Padding(
                                      padding: const EdgeInsets.only(left: 4),
                                      child: Text(
                                        _isSubmitting
                                            ? 'Preparing Secure Checkout...'
                                            : (isFreeMode
                                                ? 'All Free Mode Active • Plans Disabled'
                                                : (showGreenActiveStyle
                                                    ? '$activePackageType Active (${_monetization.subscriptionExpiryDate != null ? "Until ${_monetization.subscriptionExpiryDate!.toLocal().toString().substring(0, 10)}" : activeAmountPaid})'
                                                    : (useHybridOrRc
                                                        ? 'Subscribe Now • $headlinePriceStr ($currCode)'
                                                        : 'Subscribe with Stripe • $headlinePriceStr ($currCode)'))),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: showGreenActiveStyle
                                              ? const Color(0xFF1ED760)
                                              : (isTopButtonDisabled ? Colors.white54 : Colors.black),
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: Colors.black,
                                      disabledBackgroundColor: showGreenActiveStyle
                                          ? const Color(0xFF1C2B22)
                                          : const Color(0xFF282B33),
                                      disabledForegroundColor: showGreenActiveStyle
                                          ? const Color(0xFF1ED760)
                                          : Colors.white54,
                                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(30),
                                        side: showGreenActiveStyle
                                            ? const BorderSide(color: Color(0xFF1ED760), width: 1.5)
                                            : (isTopButtonDisabled
                                                ? const BorderSide(color: Colors.white24, width: 1.0)
                                                : BorderSide.none),
                                      ),
                                      elevation: 0,
                                    ),
                                  ),
                                ),
                                if (!isFreeMode)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      onPressed: (_isSubmitting || _isRestoring) ? null : _handleRestorePurchases,
                                      icon: const Icon(Icons.restore_rounded, color: Colors.white70, size: 16),
                                      label: Text(
                                        _isRestoring ? 'Restoring...' : 'Restore Purchases',
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),

                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          isActive && _monetization.subscriptionExpiryDate != null
                              ? 'Current Package: $activePlanName ($activePackageType • Amount: $activeAmountPaid) • Valid until ${_monetization.subscriptionExpiryDate!.toLocal().toString().slice0To16}.'
                              : '$headlinePriceStr/month for Monthly Package (30 Days) or $yearlyPriceStr/year for Yearly Package (365 Days) in ${_monetization.detectedCountryFlag} ${_monetization.detectedCountryName} ($currCode).',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12,
                            height: 1.45,
                          ),
                        ),
                      ),

                      const SizedBox(height: 22),

                      // 2. "Why join Premium Standard?" Card (Matching Screenshot)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E1E1E),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.fromLTRB(20, 20, 20, 14),
                                child: Text(
                                  'Why join Premium Standard?',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const Divider(color: Colors.white12, height: 1),
                              _buildBenefitRow(Icons.volume_off_outlined, 'Ad-free music listening'),
                              _buildBenefitRow(Icons.download_for_offline_outlined, 'Download songs to listen offline'),
                              _buildBenefitRow(Icons.shuffle_rounded, 'Play songs in any order'),
                              _buildBenefitRow(Icons.high_quality_outlined, 'High audio quality & instant access'),
                              const SizedBox(height: 8),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 24),

                      // 4. Available Monthly & Yearly Plans Section
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Available Plans',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      ...plans.map((plan) => _buildPlanCard(plan)),

                      const SizedBox(height: 140),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBenefitRow(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      child: Row(
        children: [
          Icon(icon, color: Colors.white, size: 24),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanCard(Map<String, dynamic> plan) {
    final String name = (plan['name'] ?? 'Premium Plan').toString();
    final String cycle = (plan['billingCycle'] ?? 'monthly').toString();
    final String sym = (plan['currencySymbol'] ?? _monetization.detectedCurrencySymbol).toString();
    final String curr = (plan['currency'] ?? _monetization.detectedCurrency).toString();
    final double rawPrice = double.tryParse((plan['price'] ?? 2).toString()) ?? 2.0;
    final bool isWhole = ['INR', 'LKR', 'JPY'].contains(curr) || (rawPrice == rawPrice.roundToDouble());
    final String price = isWhole ? '$sym${rawPrice.toInt()}' : '$sym${rawPrice.toStringAsFixed(2)}';
    final int durationDays = int.tryParse((plan['durationDays'] ?? 30).toString()) ?? 30;
    final String badge = (plan['badgeText'] ?? '').toString();
    final List<String> features = (plan['features'] is List)
        ? (plan['features'] as List).map((e) => e.toString()).toList()
        : [
            'Ad-free music listening',
            'Download songs for offline playback',
            'Play songs in any order',
          ];

    final bool isYearly = cycle.toLowerCase() == 'yearly';
    final bool isFreeMode = _monetization.isFreeMode;
    final bool isPurchaseDisabledByMode = isFreeMode;
    final bool isPaidActive = _monetization.isActiveSubscriber && !_monetization.isFreeTrial;
    final String activeCycle = (_monetization.currentSubscription?['billingCycle'] ?? 'monthly').toString().toLowerCase();
    final bool isThisPlanActive = !isFreeMode && isPaidActive && (activeCycle == cycle.toLowerCase());
    final bool isPlanButtonDisabled = _isSubmitting || isPurchaseDisabledByMode || isPaidActive;
    final DateTime? expDate = _monetization.subscriptionExpiryDate?.toLocal();
    final String expDateStr = expDate != null
        ? '${expDate.day.toString().padLeft(2, '0')}/${expDate.month.toString().padLeft(2, '0')}/${expDate.year}'
        : '';
    final String displayBadge = isThisPlanActive
        ? 'ACTIVE PLAN • ENABLED'
        : badge;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E1E),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isThisPlanActive ? const Color(0xFF1ED760) : Colors.white54,
            width: isThisPlanActive ? 2.2 : 1.2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (displayBadge.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isThisPlanActive ? const Color(0xFF1ED760) : const Color(0xFFEB1C24),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  displayBadge,
                  style: TextStyle(
                    color: isThisPlanActive ? Colors.black : Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      isYearly ? 'Yearly Package (365 Days)' : 'Monthly Package (30 Days)',
                      style: const TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      price,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'for $durationDays days',
                      style: const TextStyle(color: Colors.white60, fontSize: 11.5),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(color: Colors.white12),
            const SizedBox(height: 8),
            ...features.map(
              (f) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    const Icon(Icons.check, color: Color(0xFF1ED760), size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        f,
                        style: const TextStyle(color: Colors.white, fontSize: 13.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: isPlanButtonDisabled
                    ? null
                    : () => _startHybridPurchase(plan),
                icon: Icon(
                  isFreeMode
                      ? Icons.lock_outline_rounded
                      : (isThisPlanActive
                          ? Icons.verified_rounded
                          : (isPlanButtonDisabled
                              ? Icons.lock_outline_rounded
                              : ((_monetization.paymentRoutingMode == 'hybrid' ||
                                      _monetization.shouldTryRevenueCatFirst)
                                  ? Icons.workspace_premium_rounded
                                  : Icons.credit_card_rounded))),
                  color: isThisPlanActive
                      ? const Color(0xFF1ED760)
                      : (isPlanButtonDisabled ? Colors.white54 : Colors.black),
                  size: 19,
                ),
                label: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    isFreeMode
                        ? 'Disabled in All Free Mode'
                        : (isThisPlanActive
                            ? (expDateStr.isNotEmpty
                                ? 'Active Until $expDateStr (Enabled)'
                                : 'Active Plan (Disabled Until Expiry)')
                            : (isPaidActive
                                ? (expDateStr.isNotEmpty
                                    ? 'Available After $expDateStr'
                                    : 'Disabled Until Current Plan Expires')
                                : (isPurchaseDisabledByMode
                                    ? 'Plan Purchases Disabled'
                                    : ((_monetization.paymentRoutingMode == 'hybrid' ||
                                            _monetization.shouldTryRevenueCatFirst)
                                        ? 'Subscribe $price • $name'
                                        : 'Pay $price with Stripe • $name')))),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isThisPlanActive
                          ? const Color(0xFF1ED760)
                          : (isPlanButtonDisabled ? Colors.white54 : Colors.black),
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  disabledBackgroundColor: isThisPlanActive
                      ? const Color(0xFF1C2B22)
                      : const Color(0xFF282B33),
                  disabledForegroundColor: isThisPlanActive
                      ? const Color(0xFF1ED760)
                      : Colors.white54,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30),
                    side: isThisPlanActive
                        ? const BorderSide(color: Color(0xFF1ED760), width: 1.4)
                        : (isPlanButtonDisabled
                            ? const BorderSide(color: Colors.white24, width: 1.0)
                            : BorderSide.none),
                  ),
                ),
              ),
            ),
            if (!isPlanButtonDisabled &&
                _monetization.paymentRoutingMode == 'hybrid' &&
                _monetization.stripeEnabled) ...[
              const SizedBox(height: 8),
              Center(
                child: TextButton.icon(
                  onPressed: () => _startHybridPurchase(plan, forceStripe: true),
                  icon: const Icon(Icons.credit_card_rounded, color: Colors.white70, size: 15),
                  label: Text(
                    'Or pay $price directly via Stripe UK Checkout',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

extension _ShortDateStr on String {
  String get slice0To16 => length >= 16 ? substring(0, 16) : this;
}
