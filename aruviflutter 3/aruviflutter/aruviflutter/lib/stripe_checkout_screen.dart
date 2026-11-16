import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'services/monetization_service.dart';

class StripeCheckoutScreen extends StatefulWidget {
  final String checkoutUrl;
  final String sessionId;
  final String planName;
  final String priceLabel;

  const StripeCheckoutScreen({
    super.key,
    required this.checkoutUrl,
    required this.sessionId,
    required this.planName,
    required this.priceLabel,
  });

  @override
  State<StripeCheckoutScreen> createState() => _StripeCheckoutScreenState();
}

class _StripeCheckoutScreenState extends State<StripeCheckoutScreen> {
  late final WebViewController _controller;
  bool _isLoadingPage = true;
  bool _isVerifyingPayment = false;
  bool _handledCompletion = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF0F1117))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (mounted) {
              setState(() => _isLoadingPage = true);
            }
            _checkReturnUrl(url);
          },
          onPageFinished: (url) {
            if (mounted) {
              setState(() => _isLoadingPage = false);
            }
            _hideRedundantCountryField();
            _checkReturnUrl(url);
          },
          onNavigationRequest: (request) {
            final url = request.url;
            if (url.contains('/api/monetization/stripe/checkout-return')) {
              _checkReturnUrl(url);
              return NavigationDecision.navigate;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.checkoutUrl));
  }

  Future<void> _hideRedundantCountryField() async {
    try {
      await _controller.runJavaScript('''
        (function() {
          function hideIndiaCountryRow() {
            var sel = document.getElementById('billingCountry') || document.querySelector('select[name="billingCountry"]');
            if (sel) {
              var group = sel.closest('.FormFieldGroup') || sel.closest('.FormFieldGroup-child') || sel.parentElement;
              if (group) {
                group.style.position = 'absolute';
                group.style.opacity = '0';
                group.style.pointerEvents = 'none';
                group.style.height = '0px';
                group.style.overflow = 'hidden';
                group.style.margin = '0';
                group.style.padding = '0';
              }
            }
            var labels = document.querySelectorAll('label, span, div');
            for (var i = 0; i < labels.length; i++) {
              var el = labels[i];
              if (el.children.length === 0 && el.textContent && el.textContent.trim() === 'Country or region') {
                el.style.display = 'none';
                if (el.parentElement && el.parentElement.classList && el.parentElement.classList.contains('FormFieldGroup-labelContainer')) {
                  el.parentElement.style.display = 'none';
                }
              }
            }
          }
          hideIndiaCountryRow();
          setTimeout(hideIndiaCountryRow, 600);
          setTimeout(hideIndiaCountryRow, 1500);
          setTimeout(hideIndiaCountryRow, 3000);
        })();
      ''');
    } catch (_) {}
  }

  Future<void> _checkReturnUrl(String url) async {
    if (_handledCompletion) return;
    if (!url.contains('/api/monetization/stripe/checkout-return')) return;

    final uri = Uri.tryParse(url);
    final status = (uri?.queryParameters['status'] ?? '').toLowerCase();
    final returnedSessionId = uri?.queryParameters['session_id'] ?? widget.sessionId;

    if (status == 'success') {
      _handledCompletion = true;
      if (mounted) {
        setState(() {
          _isVerifyingPayment = true;
        });
      }

      final res = await MonetizationService().verifyStripeSession(returnedSessionId);
      await MonetizationService().fetchConfig();

      if (!mounted) return;
      Navigator.of(context).pop(res['status'] == true || MonetizationService().isActiveSubscriber);
    } else if (status == 'cancel') {
      _handledCompletion = true;
      if (!mounted) return;
      Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F1117),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141720),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(false),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF635BFF).withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.lock_rounded, color: Color(0xFF8B85FF), size: 16),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Stripe Secure Checkout',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    '${widget.planName} • ${widget.priceLabel}',
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Stack(
        children: [
          WebViewWidget(controller: _controller),
          if (_isLoadingPage && !_isVerifyingPayment)
            const LinearProgressIndicator(
              color: Color(0xFF635BFF),
              backgroundColor: Colors.transparent,
              minHeight: 3,
            ),
          if (_isVerifyingPayment)
            Container(
              color: Colors.black.withValues(alpha: 0.85),
              child: Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 32),
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: const Color(0xFF181B24),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF1ED760).withValues(alpha: 0.4)),
                  ),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Color(0xFF1ED760)),
                      SizedBox(height: 18),
                      Text(
                        'Activating Aruvi Premium...',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Verifying your Stripe payment and unlocking ad-free playback & downloads.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
