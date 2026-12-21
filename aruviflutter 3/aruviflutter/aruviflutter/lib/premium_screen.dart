import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  /// Pure One-Tap Subscription (RevenueCat + Stripe):
  /// - On iOS / Android with RevenueCat store key configured: opens native 1-tap Apple In-App Purchase (Face ID)
  ///   or Google Play Billing sheet directly.
  /// - Otherwise (or when store offerings aren't live yet): opens Express Subscription Checkout
  ///   (Apple Pay / Google Pay / Link) in SFSafariViewController / Chrome Custom Tabs with automatic monthly renewal.
  Future<void> _showUpdateOrPaymentNotIntegratedDialog({
    required bool updateAvailable,
    required String storeUrl,
    required String latestVersionLabel,
  }) async {
    if (!mounted) return;
    try {
      HapticFeedback.selectionClick();
    } catch (_) {}

    await showDialog<void>(
      context: context,
      builder: (dlgCtx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E1E1E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
          ),
          titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 10),
          contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          title: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: updateAvailable
                      ? const Color(0xFF1ED760).withValues(alpha: 0.16)
                      : const Color(0xFFF59E0B).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  updateAvailable
                      ? Icons.system_update_rounded
                      : Icons.payments_outlined,
                  color: updateAvailable
                      ? const Color(0xFF1ED760)
                      : const Color(0xFFFBBF24),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  updateAvailable
                      ? 'Update Available'
                      : 'Payment Not Integrated Yet',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            updateAvailable
                ? 'A newer version of Aruvi is available with Premium subscription payments. Please update the app to subscribe.'
                : 'Online subscription payment is not integrated yet in this version. Payment gateway support will be enabled in an upcoming update.',
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 13.8,
              height: 1.45,
            ),
          ),
          actions: updateAvailable
              ? [
                  TextButton(
                    onPressed: () => Navigator.of(dlgCtx).pop(),
                    child: const Text(
                      'Later',
                      style: TextStyle(
                        color: Colors.white60,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () async {
                      Navigator.of(dlgCtx).pop();
                      final String trimmed = storeUrl.trim();
                      if (trimmed.isNotEmpty) {
                        final Uri? uri = Uri.tryParse(trimmed);
                        if (uri != null) {
                          try {
                            final bool opened = await launchUrl(
                              uri,
                              mode: LaunchMode.externalApplication,
                            );
                            if (opened) return;
                          } catch (_) {}
                        }
                      }
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Please open the Play Store or App Store to update Aruvi.'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                    icon: const Icon(Icons.open_in_new_rounded, color: Colors.black, size: 17),
                    label: const Text(
                      'Update Now',
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1ED760),
                      foregroundColor: Colors.black,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                ]
              : [
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(dlgCtx).pop(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: const Text(
                        'OK',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
        );
      },
    );
  }

  Future<void> _startHybridPurchase(Map<String, dynamic> plan) async {
    if (_isSubmitting || _isRestoring) return;

    if (!MonetizationService.kPaymentGatewayIntegratedInBuild || !_monetization.paymentGatewayEnabled) {
      setState(() => _isSubmitting = true);
      final check = await _monetization.checkUpdateAvailabilityForPayment();
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      await _showUpdateOrPaymentNotIntegratedDialog(
        updateAvailable: check.updateAvailable,
        storeUrl: check.storeUrl,
        latestVersionLabel: check.latestVersionLabel,
      );
      return;
    }

    if (_monetization.shouldTryRevenueCatFirst) {
      await _runRevenueCatPurchase(plan);
      return;
    }

    if (_monetization.paymentRoutingMode == 'revenuecat' && !_monetization.stripeEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Subscription billing is being configured. Please try again shortly.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    await _startStripeCheckout(plan);
  }

  Future<void> _runRevenueCatPurchase(Map<String, dynamic> plan) async {
    if (_isSubmitting || _isRestoring) return;
    final String planName = (plan['name'] ?? 'Premium Membership').toString();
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
          content: Text('🎉 $planName activated! Enjoy ad-free music & offline downloads.'),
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

    if (rcResult.fallbackToStripe && _monetization.stripeEnabled) {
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

  Future<void> _handleCancelSubscription() async {
    if (_isSubmitting || _isRestoring) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Cancel Subscription?',
          style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'Automatic monthly renewals will stop immediately, and you will keep full Premium access until the end of your current billing period.',
          style: TextStyle(color: Colors.white70, fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('Keep Membership', style: TextStyle(color: Color(0xFF1ED760), fontWeight: FontWeight.w700)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            child: const Text('Cancel Renewal', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _isSubmitting = true);
    final res = await _monetization.cancelSubscription(immediate: false);
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Auto-renewal cancelled.').toString()),
          backgroundColor: res['status'] == true ? const Color(0xFF334155) : Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _handleRestorePurchases() async {
    if (_isSubmitting || _isRestoring) return;
    if (!MonetizationService.kPaymentGatewayIntegratedInBuild || !_monetization.paymentGatewayEnabled) {
      setState(() => _isRestoring = true);
      final check = await _monetization.checkUpdateAvailabilityForPayment();
      if (!mounted) return;
      setState(() => _isRestoring = false);
      if (_monetization.isActivePaidSubscriber) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              content: Text('Your Aruvi Premium subscription is active!'),
              backgroundColor: Color(0xFF1ED760),
              behavior: SnackBarBehavior.floating,
            ),
          );
        return;
      }
      await _showUpdateOrPaymentNotIntegratedDialog(
        updateAvailable: check.updateAvailable,
        storeUrl: check.storeUrl,
        latestVersionLabel: check.latestVersionLabel,
      );
      return;
    }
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

  Future<String?> _showInAppOneTapPurchaseSheet({
    required String planName,
    required String billingCycle,
    required String priceStr,
    required int? planId,
    required String planCode,
  }) async {
    final bool isYearly = billingCycle.trim().toLowerCase() == 'yearly';
    final String cycleLabel = isYearly ? 'year' : 'month';
    final bool isLiveStripe = _monetization.stripeMode.toLowerCase() == 'live';

    try {
      HapticFeedback.selectionClick();
    } catch (_) {}

    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (sheetCtx) {
        bool sheetSubmitting = false;
        bool sheetSuccess = false;
        String? sheetError;

        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SafeArea(
              top: false,
              child: Container(
                margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
                decoration: BoxDecoration(
                  color: const Color(0xFF1C1C1E),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                    width: 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.65),
                      blurRadius: 30,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Text(
                          'One-Tap Purchase',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1ED760).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: const Color(0xFF1ED760).withValues(alpha: 0.35),
                            ),
                          ),
                          child: Text(
                            isLiveStripe ? 'RevenueCat • Stripe' : 'Test Store • Stripe',
                            style: const TextStyle(
                              color: Color(0xFF1ED760),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: sheetSubmitting
                              ? null
                              : () => Navigator.of(sheetCtx).pop('cancelled'),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close_rounded,
                              color: Colors.white70,
                              size: 18,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2C2C2E),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFFEB1C24), Color(0xFFB80D14)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            alignment: Alignment.center,
                            child: const AruviWhiteLogoIcon(size: 28, color: Colors.white),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  planName,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                const Text(
                                  'Aruvi Music • Ad-free & Downloads',
                                  style: TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                priceStr,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                'per $cycleLabel',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF252528),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.credit_card_rounded,
                            color: Colors.white70,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              isLiveStripe
                                  ? 'Saved Payment Method • Instant Billing'
                                  : 'Visa •••• 4242 • RevenueCat + Stripe',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.verified_rounded,
                            color: Color(0xFF1ED760),
                            size: 18,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Automatically renews at $priceStr/$cycleLabel until cancelled in Settings.',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                    if (sheetError != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        sheetError!,
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: (sheetSubmitting || sheetSuccess)
                            ? null
                            : () async {
                                try {
                                  HapticFeedback.mediumImpact();
                                } catch (_) {}
                                setSheetState(() {
                                  sheetSubmitting = true;
                                  sheetError = null;
                                });

                                final res = await _monetization.oneTapStripeSubscribe(
                                  billingCycle: billingCycle,
                                  planId: planId,
                                  planCode: planCode,
                                );

                                if (!ctx.mounted) return;

                                if (res['status'] == true) {
                                  try {
                                    HapticFeedback.heavyImpact();
                                  } catch (_) {}
                                  setSheetState(() {
                                    sheetSubmitting = false;
                                    sheetSuccess = true;
                                  });
                                  await Future.delayed(const Duration(milliseconds: 450));
                                  if (ctx.mounted) {
                                    Navigator.of(sheetCtx).pop('activated');
                                  }
                                  return;
                                }

                                if (res['requiresPaymentSheet'] == true) {
                                  Navigator.of(sheetCtx).pop('fallback_checkout');
                                  return;
                                }

                                setSheetState(() {
                                  sheetSubmitting = false;
                                  sheetError = (res['message'] ?? 'Unable to complete purchase.').toString();
                                });
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1ED760),
                          disabledBackgroundColor: sheetSuccess
                              ? const Color(0xFF1ED760)
                              : const Color(0xFF1ED760).withValues(alpha: 0.65),
                          foregroundColor: Colors.black,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(28),
                          ),
                        ),
                        child: sheetSubmitting
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.black,
                                ),
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    sheetSuccess
                                        ? Icons.check_circle_rounded
                                        : Icons.touch_app_rounded,
                                    color: Colors.black,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    sheetSuccess
                                        ? 'Subscribed!'
                                        : 'Subscribe • $priceStr / $cycleLabel',
                                    style: const TextStyle(
                                      color: Colors.black,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        onPressed: sheetSubmitting
                            ? null
                            : () => Navigator.of(sheetCtx).pop('cancelled'),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                            color: Colors.white60,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _startStripeCheckout(Map<String, dynamic> plan) async {
    if (_isSubmitting) return;
    final String planName = (plan['name'] ?? 'Premium Monthly').toString();
    final String billingCycle = (plan['billingCycle'] ?? 'monthly').toString();
    final String priceStr = _formatPlanPrice(plan);
    final int? planId = plan['id'] is int ? plan['id'] as int : int.tryParse((plan['id'] ?? '').toString());
    final String planCode = (plan['planCode'] ?? 'aruvi_premium_$billingCycle').toString();

    // Open the native In-App 1-Tap Purchase Sheet right on top of PremiumScreen (no browser redirect!)
    final String? sheetOutcome = await _showInAppOneTapPurchaseSheet(
      planName: planName,
      billingCycle: billingCycle,
      priceStr: priceStr,
      planId: planId,
      planCode: planCode,
    );

    if (!mounted) return;

    if (sheetOutcome == 'activated') {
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
      return;
    }

    if (sheetOutcome != 'fallback_checkout') {
      return;
    }

    // Fallback for first-time Live Mode customers without a saved card yet:
    // open embedded in-app checkout modal (never redirecting out to external Safari)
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
          content: Text((res['message'] ?? 'Unable to open payment sheet').toString()),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final String checkoutUrl = res['checkoutUrl'].toString();
    final String sessionId = (res['sessionId'] ?? '').toString();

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
          content: Text('🎉 $planName activated! Enjoy ad-free music & downloads.'),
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

                      // Primary One-Tap Subscribe Pill CTA (RevenueCat + Stripe)
                      Builder(
                        builder: (context) {
                          final bool isPurchaseDisabledByMode = isFreeMode;
                          final bool isTopButtonDisabled =
                              _isSubmitting || _isRestoring || isPurchaseDisabledByMode || (isActive && !isFreeTrial);
                          final bool showGreenActiveStyle =
                              !isFreeMode && (isActive && !isFreeTrial);
                          final bool canCancelAutoRenew =
                              showGreenActiveStyle && (_monetization.currentSubscription?['autoRenew'] != false);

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
                                              : Icons.workspace_premium_rounded),
                                      color: showGreenActiveStyle
                                          ? const Color(0xFF1ED760)
                                          : (isTopButtonDisabled ? Colors.white54 : Colors.black),
                                      size: 20,
                                    ),
                                    label: Padding(
                                      padding: const EdgeInsets.only(left: 4),
                                      child: Text(
                                        _isSubmitting
                                            ? 'Confirming Subscription...'
                                            : (isFreeMode
                                                ? 'All Free Mode Active • Plans Disabled'
                                                : (showGreenActiveStyle
                                                    ? '$activePackageType Active (${_monetization.subscriptionExpiryDate != null ? "Until ${_monetization.subscriptionExpiryDate!.toLocal().toString().substring(0, 10)}" : activeAmountPaid})'
                                                    : 'Subscribe • $headlinePriceStr / month')),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: showGreenActiveStyle
                                              ? const Color(0xFF1ED760)
                                              : (isTopButtonDisabled ? Colors.white54 : Colors.black),
                                          fontSize: 15,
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
                                if (!isFreeMode) ...[
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Automatically renews monthly. Cancel anytime.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  Row(
                                    mainAxisAlignment: canCancelAutoRenew
                                        ? MainAxisAlignment.spaceBetween
                                        : MainAxisAlignment.center,
                                    children: [
                                      if (canCancelAutoRenew)
                                        TextButton(
                                          onPressed: (_isSubmitting || _isRestoring) ? null : _handleCancelSubscription,
                                          child: const Text(
                                            'Cancel Subscription',
                                            style: TextStyle(
                                              color: Colors.redAccent,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      TextButton.icon(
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
                                    ],
                                  ),
                                ],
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
                              : Icons.workspace_premium_rounded)),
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
                                    : 'Subscribe • $price / ${isYearly ? "year" : "month"}'))),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isThisPlanActive
                          ? const Color(0xFF1ED760)
                          : (isPlanButtonDisabled ? Colors.white54 : Colors.black),
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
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
            if (!isPlanButtonDisabled) ...[
              const SizedBox(height: 8),
              Center(
                child: Text(
                  'Automatically renews ${isYearly ? "yearly" : "monthly"}. Cancel anytime.',
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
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
