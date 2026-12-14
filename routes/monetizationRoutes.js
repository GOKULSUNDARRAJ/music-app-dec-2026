const express = require('express');
const router = express.Router();
const monetizationController = require('../controllers/monetizationController');
const { requireAdminAuth, requireUserAuth, optionalUserAuth } = require('../middleware/authMiddleware');

// Public & Mobile User Routes (/api/monetization/...)
router.get('/config', optionalUserAuth, monetizationController.getMonetizationConfig);
router.get('/settings', optionalUserAuth, monetizationController.getMonetizationConfig);
router.get('/plans', monetizationController.getPlans);
router.get('/check-playback', optionalUserAuth, monetizationController.checkPlaybackPermission);
router.post('/check-playback', optionalUserAuth, monetizationController.checkPlaybackPermission);
router.get('/check-download', optionalUserAuth, monetizationController.checkDownloadPermission);
router.post('/check-download', optionalUserAuth, monetizationController.checkDownloadPermission);
router.get('/song-access/:songId', optionalUserAuth, monetizationController.authorizeSongAccess);

// Authenticated User Purchase & Subscription Routes
router.post('/verify-purchase', requireUserAuth, monetizationController.verifyPurchase);
router.post('/request-subscription', requireUserAuth, monetizationController.requestSubscriptionFromSupport);
router.post('/restore-purchases', requireUserAuth, monetizationController.restorePurchases);
router.post('/cancel-subscription', requireUserAuth, monetizationController.cancelMySubscription);
router.post('/renew-subscription', requireUserAuth, monetizationController.renewMySubscription);

// Stripe Payment Gateway Routes
router.post('/stripe/one-tap-subscribe', requireUserAuth, monetizationController.oneTapStripeSubscribe);
router.post('/stripe/payment-sheet', requireUserAuth, monetizationController.createStripePaymentSheet);
router.post('/stripe/create-checkout-session', requireUserAuth, monetizationController.createStripeCheckoutSession);
router.get('/stripe/sandbox-checkout', monetizationController.renderStripeSandboxCheckout);
router.get('/stripe/checkout-return', monetizationController.handleStripeCheckoutReturn);
router.post('/stripe/verify-session', optionalUserAuth, monetizationController.verifyStripeSession);
router.post('/stripe/webhook', monetizationController.handleStripeWebhook);

// RevenueCat (iOS App Store, Google Play & Stripe Web Billing) Routes
router.post('/revenuecat/verify', requireUserAuth, monetizationController.verifyRevenueCatEntitlement);
router.post('/revenuecat/webhook', monetizationController.handleRevenueCatWebhook);

// Admin Routes (also accessible under /api/monetization/admin/... and /api/admin/monetization/...)
router.get('/admin/settings', requireAdminAuth, monetizationController.adminGetMonetizationOverview);
router.put('/admin/mode', requireAdminAuth, monetizationController.adminUpdateMonetizationMode);
router.post('/admin/mode', requireAdminAuth, monetizationController.adminUpdateMonetizationMode);
router.post('/admin/plans', requireAdminAuth, monetizationController.adminCreatePlan);
router.put('/admin/plans/:id', requireAdminAuth, monetizationController.adminUpdatePlan);
router.delete('/admin/plans/:id', requireAdminAuth, monetizationController.adminDeletePlan);
router.put('/admin/subscriptions/:id', requireAdminAuth, monetizationController.adminUpdateSubscription);
router.post('/admin/users/:userId/subscription', requireAdminAuth, monetizationController.adminManageUserSubscription);
router.get('/admin/payment-gateway', requireAdminAuth, monetizationController.adminGetPaymentGatewaySettings);
router.put('/admin/payment-gateway', requireAdminAuth, monetizationController.adminUpdatePaymentGatewaySettings);
router.post('/admin/payment-gateway', requireAdminAuth, monetizationController.adminUpdatePaymentGatewaySettings);
router.post('/admin/payment-gateway/test', requireAdminAuth, monetizationController.adminTestStripeConnection);
router.post('/admin/payment-gateway/test-revenuecat', requireAdminAuth, monetizationController.adminTestRevenueCatConnection);

module.exports = router;
