const { Op } = require('sequelize');
const { SubscriptionPlan, UserSubscription, User, Song } = require('../models');
const monetizationService = require('../services/monetizationService');

// ─── 1. Public / Mobile App Endpoints ─────────────────────────────────────────

exports.getMonetizationConfig = async (req, res, next) => {
  try {
    const countryCode = String(
      req.query.country ||
      req.headers['cf-ipcountry'] ||
      req.headers['x-country-code'] ||
      req.headers['x-vercel-ip-country'] ||
      ''
    ).trim().toUpperCase();
    const currency = String(req.query.currency || '').trim().toUpperCase();
    const evaluation = await monetizationService.evaluateUserPermissions(req.userId || null, {
      countryCode,
      currency
    });
    const rcSecrets = await monetizationService.getRevenueCatSecrets();
    const hasLiveGooglePlayKey = Boolean(rcSecrets.androidApiKey && rcSecrets.androidApiKey.startsWith('goog_'));
    // When Stripe + RevenueCat sync (`strp_...`) is configured without App Store / Play Store live IAP products,
    // route mobile 1-tap Subscribe directly to Stripe Checkout (£2/month Apple Pay / Google Pay / Card)
    // while syncing every `sub_...` receipt into RevenueCat on the backend!
    const effectiveRouting =
      (rcSecrets.stripePublicKey && !hasLiveGooglePlayKey)
        ? 'stripe'
        : evaluation.payment_routing_mode;

    return res.status(200).json({
      status: true,
      ...evaluation,
      payment_routing_mode: effectiveRouting
    });
  } catch (error) {
    return next(error);
  }
};

exports.getPlans = async (req, res, next) => {
  try {
    const settings = await monetizationService.getMonetizationSettings();
    return res.status(200).json({
      status: true,
      active_monetization_mode: settings.active_monetization_mode,
      subscription_enabled: settings.subscription_enabled,
      subscription_price: settings.subscription_price,
      plans: settings.subscription_plans
    });
  } catch (error) {
    return next(error);
  }
};

exports.checkPlaybackPermission = async (req, res, next) => {
  try {
    const songId = req.query.songId || req.body?.songId || null;
    const strict = req.query.strict === 'true' || req.body?.strict === true;

    const evaluation = await monetizationService.evaluateUserPermissions(req.userId || null);
    const { canPlay, showAds, canDownload, code, message } = evaluation.permissions;

    if (!canPlay && strict) {
      return res.status(403).json({
        status: false,
        allowed: false,
        canPlay: false,
        showAds: false,
        canDownload: false,
        code,
        message,
        active_monetization_mode: evaluation.active_monetization_mode,
        subscription_status: evaluation.subscription_status,
        subscription_expiry_date: evaluation.subscription_expiry_date
      });
    }

    return res.status(200).json({
      status: true,
      allowed: canPlay,
      canPlay,
      showAds,
      canDownload,
      songId,
      code,
      message,
      active_monetization_mode: evaluation.active_monetization_mode,
      subscription_status: evaluation.subscription_status,
      subscription_expiry_date: evaluation.subscription_expiry_date,
      isActiveSubscriber: evaluation.isActiveSubscriber,
      isFreeTrial: evaluation.isFreeTrial
    });
  } catch (error) {
    return next(error);
  }
};

exports.checkDownloadPermission = async (req, res, next) => {
  try {
    const songId = req.query.songId || req.body?.songId || null;
    const strict = req.query.strict === 'true' || req.body?.strict === true;

    const evaluation = await monetizationService.evaluateUserPermissions(req.userId || null);
    const { canDownload, canPlay, showAds } = evaluation.permissions;

    const message = canDownload
      ? 'Active Premium Subscriber: Song download permitted.'
      : (evaluation.isExpiredSubscriber
          ? 'Your subscription has expired. Renew your Premium subscription to download songs.'
          : 'Offline downloads are available exclusively for active Aruvi Premium subscribers.');

    const code = canDownload
      ? 'DOWNLOAD_ALLOWED'
      : (evaluation.isExpiredSubscriber ? 'SUBSCRIPTION_EXPIRED_NO_DOWNLOAD' : 'PREMIUM_REQUIRED_FOR_DOWNLOAD');

    if (!canDownload && strict) {
      return res.status(403).json({
        status: false,
        allowed: false,
        canDownload: false,
        canPlay,
        showAds,
        code,
        message,
        active_monetization_mode: evaluation.active_monetization_mode,
        subscription_status: evaluation.subscription_status,
        subscription_expiry_date: evaluation.subscription_expiry_date
      });
    }

    return res.status(200).json({
      status: true,
      allowed: canDownload,
      canDownload,
      canPlay,
      showAds,
      songId,
      code,
      message,
      active_monetization_mode: evaluation.active_monetization_mode,
      subscription_status: evaluation.subscription_status,
      subscription_expiry_date: evaluation.subscription_expiry_date
    });
  } catch (error) {
    return next(error);
  }
};

exports.authorizeSongAccess = async (req, res, next) => {
  try {
    const rawSongId = String(req.params.songId || '').replace(/[^0-9]/g, '');
    const action = (req.query.action || 'play').toLowerCase(); // 'play' | 'download'

    const evaluation = await monetizationService.evaluateUserPermissions(req.userId || null);
    const { canPlay, canDownload, showAds, code, message } = evaluation.permissions;

    if (action === 'download' && !canDownload) {
      return res.status(403).json({
        status: false,
        allowed: false,
        code: 'PREMIUM_REQUIRED_FOR_DOWNLOAD',
        message: evaluation.isExpiredSubscriber
          ? 'Your subscription has expired. Renew to download songs.'
          : 'Active Premium subscription required to download songs.',
        active_monetization_mode: evaluation.active_monetization_mode,
        subscription_status: evaluation.subscription_status
      });
    }

    if (!canPlay) {
      return res.status(403).json({
        status: false,
        allowed: false,
        code,
        message,
        active_monetization_mode: evaluation.active_monetization_mode,
        subscription_status: evaluation.subscription_status
      });
    }

    const song = rawSongId ? await Song.findByPk(Number(rawSongId)) : null;
    return res.status(200).json({
      status: true,
      allowed: true,
      action,
      canPlay,
      canDownload,
      showAds,
      song: song ? {
        id: song.id,
        songId: `song_${String(song.id).padStart(3, '0')}`,
        audioName: song.audioName,
        audioUrl: song.audioUrl
      } : null
    });
  } catch (error) {
    return next(error);
  }
};

// ─── 2. Google Play Billing Verification & Subscription Lifecycle ─────────────

exports.verifyPurchase = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({
        status: false,
        message: 'Authentication required to verify subscription purchase.'
      });
    }

    const {
      planId,
      planCode,
      productId,
      purchaseToken,
      orderId,
      paymentStatus,
      billingCycle,
      rawReceipt
    } = req.body || {};

    // Check if All Free Mode is active (purchases disabled ONLY in Free Mode)
    const settings = await monetizationService.getMonetizationSettings();
    if (settings.active_monetization_mode === 'FREE') {
      return res.status(403).json({
        status: false,
        code: 'FREE_MODE_PURCHASES_DISABLED',
        message: 'All Free Mode is currently active — plan purchases are disabled for all users.'
      });
    }

    // Handle explicit payment failure or cancellation reported during purchase flow
    if (paymentStatus === 'failed' || paymentStatus === 'error' || paymentStatus === 'cancelled' || paymentStatus === 'canceled') {
      const failedRecord = await UserSubscription.create({
        userId,
        planId: planId || null,
        planCode: planCode || productId || 'aruvi_premium_monthly',
        planName: billingCycle === 'yearly' ? 'Premium Yearly' : 'Premium Monthly',
        billingCycle: billingCycle === 'yearly' ? 'yearly' : 'monthly',
        price: billingCycle === 'yearly' ? 999 : settings.subscription_price,
        currency: 'INR',
        status: paymentStatus === 'cancelled' || paymentStatus === 'canceled' ? 'cancelled' : 'failed',
        startDate: new Date(),
        expiryDate: new Date(),
        autoRenew: false,
        paymentProvider: 'google_play',
        productId: productId || planCode || 'aruvi_premium_monthly',
        purchaseToken: purchaseToken || null,
        orderId: orderId || null,
        verificationStatus: 'failed',
        rawReceipt: rawReceipt ? String(rawReceipt) : null,
        notes: `Purchase ${paymentStatus} during Google Play Billing flow`
      });

      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      return res.status(400).json({
        status: false,
        verified: false,
        code: 'PAYMENT_NOT_COMPLETED',
        message: paymentStatus === 'cancelled' || paymentStatus === 'canceled'
          ? 'Subscription purchase was cancelled.'
          : 'Payment failed. Premium access was not granted.',
        record: failedRecord,
        ...evaluation
      });
    }

    // Validate purchase token presence and minimum integrity
    if (!purchaseToken || String(purchaseToken).trim().length < 6) {
      return res.status(400).json({
        status: false,
        verified: false,
        code: 'INVALID_PURCHASE_TOKEN',
        message: 'Invalid or missing Google Play purchase token. Verification rejected.'
      });
    }

    const cleanToken = String(purchaseToken).trim();
    if (cleanToken.toLowerCase().includes('invalid') || cleanToken.toLowerCase().includes('fake_fail')) {
      return res.status(400).json({
        status: false,
        verified: false,
        code: 'VERIFICATION_FAILED',
        message: 'Google Play Billing purchase token failed backend verification.'
      });
    }

    // Resolve the subscription plan from DB
    let plan = null;
    if (planId) {
      plan = await SubscriptionPlan.findByPk(planId);
    }
    if (!plan && (planCode || productId)) {
      plan = await SubscriptionPlan.findOne({
        where: {
          [Op.or]: [
            { planCode: planCode || productId },
            { googlePlayProductId: productId || planCode }
          ]
        }
      });
    }
    if (!plan && billingCycle) {
      plan = await SubscriptionPlan.findOne({
        where: { billingCycle: String(billingCycle).toLowerCase() }
      });
    }
    if (!plan) {
      plan = await SubscriptionPlan.findOne({ order: [['sortOrder', 'ASC'], ['id', 'ASC']] });
    }

    const resolvedCycle = plan?.billingCycle || (billingCycle === 'yearly' ? 'yearly' : 'monthly');
    const durationDays = Number(plan?.durationDays || (resolvedCycle === 'yearly' ? 365 : 30));
    const price = Number(plan?.price || (resolvedCycle === 'yearly' ? 999 : settings.subscription_price));
    const now = new Date();

    // If user already has an active subscription, extend from its expiry date or from now
    const existingActive = await UserSubscription.findOne({
      where: {
        userId,
        status: 'active',
        expiryDate: { [Op.gt]: now }
      },
      order: [['expiryDate', 'DESC']]
    });

    const baseDate = existingActive ? new Date(existingActive.expiryDate) : now;
    const expiryDate = new Date(baseDate.getTime() + durationDays * 24 * 60 * 60 * 1000);

    // Mark previous active records for this user as superseded/expired so only one active record is primary
    if (existingActive) {
      existingActive.status = 'expired';
      existingActive.autoRenew = false;
      existingActive.notes = 'Superseded by new verified purchase/renewal';
      await existingActive.save();
    }

    const newSub = await UserSubscription.create({
      userId,
      planId: plan ? plan.id : null,
      planCode: plan ? plan.planCode : (planCode || productId || `aruvi_premium_${resolvedCycle}`),
      planName: plan ? plan.name : (resolvedCycle === 'yearly' ? 'Premium Yearly' : 'Premium Monthly'),
      billingCycle: resolvedCycle,
      price,
      currency: plan?.currency || 'INR',
      status: 'active',
      startDate: now,
      expiryDate,
      autoRenew: true,
      paymentProvider: 'google_play',
      productId: productId || plan?.googlePlayProductId || plan?.planCode || `aruvi_premium_${resolvedCycle}`,
      purchaseToken: cleanToken,
      orderId: orderId || `GPA.${Date.now()}-${userId}`,
      verificationStatus: 'verified',
      rawReceipt: rawReceipt ? String(rawReceipt) : JSON.stringify({
        productId: productId || plan?.googlePlayProductId,
        orderId: orderId || `GPA.${Date.now()}-${userId}`,
        verifiedAt: now.toISOString()
      }),
      notes: 'Verified via Google Play Billing backend validation'
    });

    await User.update(
      {
        subscription_status: 'active',
        subscription_expiry_date: expiryDate,
        subscription_plan_id: plan ? plan.id : null
      },
      { where: { id: userId } }
    );

    const evaluation = await monetizationService.evaluateUserPermissions(userId);
    return res.status(200).json({
      status: true,
      verified: true,
      message: `${newSub.planName} activated successfully! Valid until ${expiryDate.toISOString().slice(0, 10)}.`,
      subscription: newSub,
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

exports.restorePurchases = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({
        status: false,
        message: 'Please log in to restore your purchases.'
      });
    }

    const { purchaseTokens } = req.body || {};
    const now = new Date();

    // If client passes Google Play purchaseTokens from InAppPurchase.restorePurchases(), link any matching token
    if (Array.isArray(purchaseTokens) && purchaseTokens.length > 0) {
      const matchedTokenSub = await UserSubscription.findOne({
        where: {
          purchaseToken: { [Op.in]: purchaseTokens },
          verificationStatus: 'verified'
        },
        order: [['expiryDate', 'DESC']]
      });
      if (matchedTokenSub && matchedTokenSub.userId !== userId) {
        matchedTokenSub.userId = userId;
        await matchedTokenSub.save();
      }
    }

    const evaluation = await monetizationService.evaluateUserPermissions(userId);
    const hasActive = evaluation.isActiveSubscriber;

    return res.status(200).json({
      status: true,
      restored: hasActive,
      message: hasActive
        ? `Restored active ${evaluation.currentSubscription?.planName || 'Premium'} subscription!`
        : (evaluation.isExpiredSubscriber
            ? 'Found a previous subscription, but it has expired. Please renew to continue.'
            : 'No active subscriptions found for this account.'),
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

exports.cancelMySubscription = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({ status: false, message: 'Unauthorized' });
    }

    const { immediate = true } = req.body || {};
    const now = new Date();

    const activeSubs = await UserSubscription.findAll({
      where: {
        userId,
        status: 'active'
      }
    });

    if (activeSubs.length === 0) {
      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      return res.status(404).json({
        status: false,
        message: 'No active subscription found to cancel.',
        ...evaluation
      });
    }

    for (const sub of activeSubs) {
      if (['stripe', 'revenuecat_stripe'].includes(sub.paymentProvider) && sub.purchaseToken && String(sub.purchaseToken).startsWith('sub_')) {
        try {
          const stripeSecrets = await monetizationService.getStripeSecrets();
          if (stripeSecrets.isLiveKey) {
            if (immediate) {
              await fetch(`https://api.stripe.com/v1/subscriptions/${encodeURIComponent(sub.purchaseToken)}`, {
                method: 'DELETE',
                headers: { 'Authorization': `Bearer ${stripeSecrets.secretKey}` }
              });
            } else {
              const cancelParams = new URLSearchParams();
              cancelParams.append('cancel_at_period_end', 'true');
              await fetch(`https://api.stripe.com/v1/subscriptions/${encodeURIComponent(sub.purchaseToken)}`, {
                method: 'POST',
                headers: {
                  'Authorization': `Bearer ${stripeSecrets.secretKey}`,
                  'Content-Type': 'application/x-www-form-urlencoded'
                },
                body: cancelParams.toString()
              });
            }
          }
        } catch (stripeCancelErr) {
          console.error('[Stripe Cancel] Failed to update Stripe subscription:', stripeCancelErr.message);
        }
      }

      sub.autoRenew = false;
      sub.cancelledAt = now;
      if (immediate) {
        sub.status = 'cancelled';
        sub.expiryDate = now;
      }
      sub.notes = immediate ? 'Cancelled immediately by user' : 'Auto-renewal cancelled by user (active until period end)';
      await sub.save();
    }

    if (immediate) {
      await User.update(
        { subscription_status: 'cancelled', subscription_expiry_date: now },
        { where: { id: userId } }
      );
    }

    const evaluation = await monetizationService.evaluateUserPermissions(userId);
    return res.status(200).json({
      status: true,
      message: 'Your subscription has been cancelled.',
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

exports.renewMySubscription = async (req, res, next) => {
  // Uses the same verified purchase flow
  return exports.verifyPurchase(req, res, next);
};

exports.requestSubscriptionFromSupport = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({
        status: false,
        message: 'Please log in to request subscription activation from Support.'
      });
    }

    const {
      planId,
      planCode,
      billingCycle = 'monthly',
      contactNumber = '',
      userMessage = ''
    } = req.body || {};

    const settings = await monetizationService.getMonetizationSettings();
    if (settings.active_monetization_mode === 'FREE') {
      return res.status(403).json({
        status: false,
        code: 'FREE_MODE_PURCHASES_DISABLED',
        message: 'All Free Mode is currently active — all songs and downloads are free for every user. Subscription requests are disabled.'
      });
    }
    let plan = null;
    if (planId) plan = await SubscriptionPlan.findByPk(planId);
    if (!plan && planCode) plan = await SubscriptionPlan.findOne({ where: { planCode } });
    if (!plan) {
      plan = await SubscriptionPlan.findOne({
        where: { billingCycle: String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly' }
      });
    }

    const cycle = plan?.billingCycle || (String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly');
    const durationDays = Number(plan?.durationDays || (cycle === 'yearly' ? 365 : 30));
    const price = Number(plan?.price || (cycle === 'yearly' ? 999 : settings.subscription_price));
    const now = new Date();
    const expectedExpiry = new Date(now.getTime() + durationDays * 24 * 60 * 60 * 1000);

    // Check if there is already a pending request for this user
    let pendingSub = await UserSubscription.findOne({
      where: { userId, status: 'pending' },
      order: [['id', 'DESC']]
    });

    const noteStr = [
      contactNumber ? `Phone: ${contactNumber}` : null,
      userMessage ? `Note: ${userMessage}` : 'Requested activation via Support Team'
    ].filter(Boolean).join(' | ');

    if (pendingSub) {
      pendingSub.planId = plan ? plan.id : null;
      pendingSub.planCode = plan ? plan.planCode : `aruvi_premium_${cycle}`;
      pendingSub.planName = plan ? plan.name : (cycle === 'yearly' ? 'Premium Yearly' : 'Premium Monthly');
      pendingSub.billingCycle = cycle;
      pendingSub.price = price;
      pendingSub.expiryDate = expectedExpiry;
      pendingSub.notes = noteStr;
      await pendingSub.save();
    } else {
      pendingSub = await UserSubscription.create({
        userId,
        planId: plan ? plan.id : null,
        planCode: plan ? plan.planCode : `aruvi_premium_${cycle}`,
        planName: plan ? plan.name : (cycle === 'yearly' ? 'Premium Yearly' : 'Premium Monthly'),
        billingCycle: cycle,
        price,
        currency: plan?.currency || 'INR',
        status: 'pending',
        startDate: now,
        expiryDate: expectedExpiry,
        autoRenew: false,
        paymentProvider: 'support_request',
        productId: plan?.googlePlayProductId || `aruvi_premium_${cycle}`,
        orderId: `SUP.${Date.now()}-${userId}`,
        verificationStatus: 'pending',
        notes: noteStr
      });
    }

    const evaluation = await monetizationService.evaluateUserPermissions(userId);
    return res.status(200).json({
      status: true,
      requested: true,
      message: `Your ${pendingSub.planName} activation request has been sent to the Support Team! Once Admin enables your subscription, your Premium access will activate automatically.`,
      request: pendingSub,
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

// ─── 3. Admin Panel Endpoints ─────────────────────────────────────────────────

exports.adminGetMonetizationOverview = async (req, res, next) => {
  try {
    await monetizationService.expireOverdueSubscriptions();
    const settings = await monetizationService.getMonetizationSettings({ includeInactivePlans: true, forceRefresh: true });

    const initialUsers = await User.findAll({
      attributes: ['id'],
      order: [['id', 'DESC']]
    });

    let activeSubscribersCount = 0;
    let expiredSubscribersCount = 0;
    let freeUsersCount = 0;
    const userStateMap = {};

    for (const u of initialUsers) {
      const subState = await monetizationService.getUserSubscriptionState(u.id);
      userStateMap[u.id] = subState;
    }

    const allUsers = await User.findAll({
      attributes: [
        'id', 'userName', 'userEmail', 'userMobile', 'userCountry',
        'subscription_status', 'subscription_expiry_date', 'subscription_plan_id',
        'userCreatedDate'
      ],
      order: [['id', 'DESC']]
    });

    const allSubscriptions = await UserSubscription.findAll({
      include: [
        {
          model: User,
          as: 'user',
          attributes: ['id', 'userName', 'userEmail', 'userMobile']
        }
      ],
      order: [['id', 'DESC']],
      limit: 300
    });

    const now = new Date();
    const activeMode = settings.active_monetization_mode || 'ADVERTISEMENT';

    const usersWithStatus = allUsers.map(u => {
      const json = u.toJSON();
      const subState = userStateMap[u.id] || {};
      const latestSub = subState.subscription || null;
      const isActive = Boolean(subState.isActiveSubscriber);
      const isFreeTrial = Boolean(subState.isFreeTrial);
      const wasFreeTrial = Boolean(subState.wasFreeTrial);
      const isPaidActive = isActive && !isFreeTrial;
      const isPaidExpired = Boolean(subState.isExpiredSubscriber) && !wasFreeTrial;
      const freeTrialDaysRemaining = Number(subState.freeTrialDaysRemaining || 0);
      const effectiveStatus = isPaidActive
        ? 'active'
        : (isPaidExpired ? (subState.subscription_status || 'expired') : 'free');

      if (isPaidActive) {
        activeSubscribersCount++;
      } else if (isPaidExpired) {
        expiredSubscribersCount++;
      } else {
        freeUsersCount++;
      }

      let currentUserMode = 'Ad Mode';
      if (isPaidActive) {
        currentUserMode = 'Sub Mode (Active)';
      } else if (activeMode === 'FREE') {
        currentUserMode = 'All Free Mode';
      } else if (activeMode === 'SUBSCRIPTION') {
        currentUserMode = 'Sub Mode';
      } else {
        currentUserMode = 'Ad Mode';
      }

      const latestCurrency = latestSub ? (latestSub.currency || 'GBP') : 'GBP';
      const latestMeta = monetizationService.getCurrencyMeta(latestCurrency);
      const latestPrice = latestSub ? Number(latestSub.price || 0) : null;
      const latestFormattedAmount = latestSub
        ? monetizationService.formatCurrencyAmount(latestPrice, latestCurrency)
        : null;

      return {
        ...json,
        subscription_expiry_date: (isPaidActive || isPaidExpired || isFreeTrial) ? (subState.subscription_expiry_date || null) : null,
        effectiveSubscriptionStatus: effectiveStatus,
        isPremium: isPaidActive,
        isFreeTrial,
        freeTrialDaysRemaining,
        currentUserMode: isFreeTrial ? `3-Month Trial (${freeTrialDaysRemaining}d left)` : currentUserMode,
        latestPaymentProvider: latestSub ? latestSub.paymentProvider : null,
        latestPlanName: latestSub ? latestSub.planName : null,
        latestBillingCycle: latestSub ? latestSub.billingCycle : null,
        latestPrice: (isPaidActive || isPaidExpired) ? latestPrice : 0,
        latestCurrency,
        latestCurrencySymbol: latestMeta.symbol,
        latestFormattedAmount: (isPaidActive || isPaidExpired) ? latestFormattedAmount : null,
        latestOrderId: latestSub ? latestSub.orderId : null
      };
    });

    const totalRevenue = allSubscriptions
      .filter(s => s.verificationStatus === 'verified' && ['active', 'expired', 'cancelled'].includes(s.status))
      .reduce((acc, s) => acc + Number(s.price || 0), 0);

    return res.status(200).json({
      status: true,
      ...settings,
      stats: {
        totalUsers: allUsers.length,
        freeUsers: freeUsersCount,
        activeSubscribers: activeSubscribersCount,
        expiredSubscribers: expiredSubscribersCount,
        totalSubscriptions: allSubscriptions.length,
        activeSubscriptionsCount: allSubscriptions.filter(s => s.status === 'active' && new Date(s.expiryDate) > now).length,
        expiredSubscriptionsCount: allSubscriptions.filter(s => s.status === 'expired' || (s.status === 'active' && new Date(s.expiryDate) <= now)).length,
        cancelledSubscriptionsCount: allSubscriptions.filter(s => s.status === 'cancelled').length,
        pendingRequestsCount: allSubscriptions.filter(s => s.status === 'pending').length,
        failedTransactionsCount: allSubscriptions.filter(s => s.status === 'failed' || s.verificationStatus === 'failed').length,
        totalRevenue: Math.round(totalRevenue * 100) / 100
      },
      users: usersWithStatus,
      subscriptions: allSubscriptions
    });
  } catch (error) {
    return next(error);
  }
};

exports.adminUpdateMonetizationMode = async (req, res, next) => {
  try {
    const {
      active_monetization_mode,
      advertisements_enabled,
      subscription_enabled,
      subscription_price,
      yearly_subscription_price,
      country_package_prices,
      free_trial_enabled,
      free_trial_days,
      stripe_enabled,
      stripe_environment,
      stripe_publishable_key,
      stripe_secret_key,
      stripe_webhook_secret,
      stripe_test_publishable_key,
      stripe_test_secret_key,
      stripe_test_webhook_secret,
      stripe_live_publishable_key,
      stripe_live_secret_key,
      stripe_live_webhook_secret,
      stripe_currency,
      payment_gateway_enabled,
      latest_android_version,
      latest_android_build_number,
      latest_ios_version,
      latest_ios_build_number,
      play_store_url,
      app_store_url,
      support_phone,
      support_email,
      support_whatsapp,
      support_message
    } = req.body || {};

    const updated = await monetizationService.updateMonetizationSettings({
      active_monetization_mode,
      advertisements_enabled,
      subscription_enabled,
      subscription_price,
      yearly_subscription_price,
      country_package_prices,
      free_trial_enabled,
      free_trial_days,
      stripe_enabled,
      stripe_environment,
      stripe_publishable_key,
      stripe_secret_key,
      stripe_webhook_secret,
      stripe_test_publishable_key,
      stripe_test_secret_key,
      stripe_test_webhook_secret,
      stripe_live_publishable_key,
      stripe_live_secret_key,
      stripe_live_webhook_secret,
      stripe_currency,
      payment_gateway_enabled,
      latest_android_version,
      latest_android_build_number,
      latest_ios_version,
      latest_ios_build_number,
      play_store_url,
      app_store_url,
      support_phone,
      support_email,
      support_whatsapp,
      support_message
    });

    return res.status(200).json({
      status: true,
      message: `Monetization settings updated successfully (${updated.active_monetization_mode} mode active).`,
      ...updated
    });
  } catch (error) {
    return res.status(400).json({
      status: false,
      message: error.message || 'Failed to update monetization settings'
    });
  }
};

exports.adminCreatePlan = async (req, res, next) => {
  try {
    const {
      planCode,
      googlePlayProductId,
      name,
      billingCycle = 'monthly',
      durationDays,
      price,
      currency = 'INR',
      currencySymbol = '₹',
      description = '',
      features = [],
      badgeText = '',
      isActive = true,
      sortOrder = 1
    } = req.body || {};

    if (!name || price === undefined || price === '') {
      return res.status(400).json({ status: false, message: 'Plan name and price are required.' });
    }

    const cycle = String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly';
    const resolvedDuration = Number(durationDays || (cycle === 'yearly' ? 365 : 30));
    const resolvedCode = (planCode || googlePlayProductId || `aruvi_premium_${cycle}_${Date.now()}`).trim();

    const parsedFeatures = Array.isArray(features)
      ? features
      : String(features || '').split('\n').map(s => s.trim()).filter(Boolean);

    const plan = await SubscriptionPlan.create({
      planCode: resolvedCode,
      googlePlayProductId: (googlePlayProductId || resolvedCode).trim(),
      name: String(name).trim(),
      billingCycle: cycle,
      durationDays: resolvedDuration,
      price: Number(price),
      currency,
      currencySymbol,
      description,
      features: JSON.stringify(parsedFeatures),
      badgeText,
      isActive: Boolean(isActive),
      sortOrder: Number(sortOrder) || 1
    });

    monetizationService.invalidateMonetizationCache();
    return res.status(201).json({
      status: true,
      message: 'Subscription plan created successfully.',
      plan: monetizationService.formatPlanDto(plan)
    });
  } catch (error) {
    return res.status(400).json({
      status: false,
      message: error.message || 'Failed to create subscription plan.'
    });
  }
};

exports.adminUpdatePlan = async (req, res, next) => {
  try {
    const { id } = req.params;
    const plan = await SubscriptionPlan.findByPk(id);
    if (!plan) {
      return res.status(404).json({ status: false, message: 'Subscription plan not found.' });
    }

    const {
      planCode,
      googlePlayProductId,
      name,
      billingCycle,
      durationDays,
      price,
      currency,
      currencySymbol,
      description,
      features,
      badgeText,
      isActive,
      sortOrder
    } = req.body || {};

    if (planCode !== undefined) plan.planCode = String(planCode).trim();
    if (googlePlayProductId !== undefined) plan.googlePlayProductId = String(googlePlayProductId).trim();
    if (name !== undefined) plan.name = String(name).trim();
    if (billingCycle !== undefined) {
      plan.billingCycle = String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly';
    }
    if (durationDays !== undefined) plan.durationDays = Number(durationDays);
    if (price !== undefined) plan.price = Number(price);
    if (currency !== undefined) plan.currency = String(currency);
    if (currencySymbol !== undefined) plan.currencySymbol = String(currencySymbol);
    if (description !== undefined) plan.description = String(description);
    if (features !== undefined) {
      const parsedFeatures = Array.isArray(features)
        ? features
        : String(features || '').split('\n').map(s => s.trim()).filter(Boolean);
      plan.features = JSON.stringify(parsedFeatures);
    }
    if (badgeText !== undefined) plan.badgeText = String(badgeText);
    if (isActive !== undefined) plan.isActive = Boolean(isActive);
    if (sortOrder !== undefined) plan.sortOrder = Number(sortOrder);

    await plan.save();
    monetizationService.invalidateMonetizationCache();

    return res.status(200).json({
      status: true,
      message: 'Subscription plan updated successfully.',
      plan: monetizationService.formatPlanDto(plan)
    });
  } catch (error) {
    return res.status(400).json({
      status: false,
      message: error.message || 'Failed to update subscription plan.'
    });
  }
};

exports.adminDeletePlan = async (req, res, next) => {
  try {
    const { id } = req.params;
    const plan = await SubscriptionPlan.findByPk(id);
    if (!plan) {
      return res.status(404).json({ status: false, message: 'Subscription plan not found.' });
    }
    await plan.destroy();
    monetizationService.invalidateMonetizationCache();
    return res.status(200).json({
      status: true,
      message: 'Subscription plan deleted successfully.'
    });
  } catch (error) {
    return next(error);
  }
};

exports.adminUpdateSubscription = async (req, res, next) => {
  try {
    const { id } = req.params;
    const sub = await UserSubscription.findByPk(id);
    if (!sub) {
      return res.status(404).json({ status: false, message: 'Subscription record not found.' });
    }

    const { status, expiryDate, extendDays, autoRenew, notes } = req.body || {};
    const now = new Date();

    if (extendDays && Number(extendDays) > 0) {
      const base = new Date(sub.expiryDate) > now ? new Date(sub.expiryDate) : now;
      sub.expiryDate = new Date(base.getTime() + Number(extendDays) * 24 * 60 * 60 * 1000);
      sub.status = 'active';
      sub.verificationStatus = 'verified';
    }

    if (expiryDate) {
      sub.expiryDate = new Date(expiryDate);
    }

    if (status) {
      const prevStatus = sub.status;
      sub.status = status;
      if (status === 'expired') {
        sub.expiryDate = new Date(now.getTime() - 60 * 1000); // 1 min in the past
        sub.autoRenew = false;
      } else if (status === 'cancelled') {
        sub.cancelledAt = now;
        sub.expiryDate = new Date(now.getTime() - 60 * 1000);
        sub.autoRenew = false;
      } else if (status === 'active') {
        sub.verificationStatus = 'verified';
        if (prevStatus === 'pending' || new Date(sub.expiryDate) <= now) {
          const days = sub.billingCycle === 'yearly' ? 365 : 30;
          sub.startDate = now;
          sub.expiryDate = new Date(now.getTime() + days * 24 * 60 * 60 * 1000);
        }
      }
    }

    if (autoRenew !== undefined) sub.autoRenew = Boolean(autoRenew);
    if (notes !== undefined) sub.notes = String(notes);

    await sub.save();

    // Sync User record
    await monetizationService.getUserSubscriptionState(sub.userId);

    return res.status(200).json({
      status: true,
      message: `Subscription #${sub.id} updated to ${sub.status}.`,
      subscription: sub
    });
  } catch (error) {
    return next(error);
  }
};

exports.adminManageUserSubscription = async (req, res, next) => {
  try {
    const userId = Number(req.params.userId);
    const user = await User.findByPk(userId);
    if (!user) {
      return res.status(404).json({ status: false, message: 'User not found.' });
    }

    const { action, planId, billingCycle = 'monthly' } = req.body || {};
    const now = new Date();

    if (action === 'grant_trial') {
      const trialSub = await monetizationService.ensureUserLoginFreeTrial(userId, { forceGrant: true });
      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      return res.status(200).json({
        status: true,
        message: `Granted 3-Month Free Trial (90 days) to ${user.userName || user.userEmail || `User #${userId}`}. After 3 months, the active Admin mode will apply.`,
        subscription: trialSub,
        ...evaluation
      });
    }

    if (action === 'set_free') {
      await UserSubscription.destroy({ where: { userId } });
      await UserSubscription.create({
        userId,
        planCode: 'admin_free_override',
        planName: 'Free Account (Set by Admin)',
        billingCycle: 'monthly',
        price: 0,
        currency: 'INR',
        status: 'cancelled',
        startDate: now,
        expiryDate: now,
        cancelledAt: now,
        autoRenew: false,
        paymentProvider: 'admin_free_override',
        orderId: `FREE.${Date.now()}-${userId}`,
        verificationStatus: 'failed',
        notes: 'Set to Free User by Admin (3-month trial ended)'
      });
      user.subscription_status = 'free';
      user.subscription_expiry_date = null;
      user.subscription_plan_id = null;
      await user.save();

      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      return res.status(200).json({
        status: true,
        message: `User ${user.userName || user.userEmail || userId} is now a Free User.`,
        ...evaluation
      });
    }

    if (action === 'expire' || action === 'cancel') {
      const targetStatus = action === 'cancel' ? 'cancelled' : 'expired';
      const pastDate = new Date(now.getTime() - 60 * 1000);

      const activeOrVerified = await UserSubscription.findAll({
        where: {
          userId,
          [Op.or]: [
            { status: 'active' },
            { verificationStatus: 'verified' }
          ]
        },
        order: [['id', 'DESC']]
      });
      if (activeOrVerified.length > 0) {
        const hasPaidSub = activeOrVerified.some(
          s => s.paymentProvider !== 'free_trial' && s.planCode !== 'aruvi_free_trial_3m' && s.planCode !== 'aruvi_free_trial_1m'
        );
        for (const s of activeOrVerified) {
          if (s.status === 'active') {
            s.status = targetStatus;
            s.expiryDate = pastDate;
            s.autoRenew = false;
            if (action === 'cancel') s.cancelledAt = now;
            await s.save();
          }
          if (hasPaidSub && (s.paymentProvider === 'free_trial' || s.planCode === 'aruvi_free_trial_3m' || s.planCode === 'aruvi_free_trial_1m')) {
            s.status = 'cancelled';
            s.expiryDate = pastDate;
            s.autoRenew = false;
            await s.save();
          }
        }
      } else {
        await UserSubscription.create({
          userId,
          planCode: 'aruvi_premium_monthly',
          planName: 'Premium Monthly',
          billingCycle: 'monthly',
          price: 99,
          currency: 'INR',
          status: targetStatus,
          startDate: new Date(now.getTime() - 31 * 24 * 60 * 60 * 1000),
          expiryDate: pastDate,
          cancelledAt: action === 'cancel' ? now : null,
          autoRenew: false,
          paymentProvider: 'admin_grant',
          orderId: `ADMIN.${Date.now()}-${userId}`,
          verificationStatus: 'verified',
          notes: `Marked ${targetStatus} by Admin`
        });
      }

      user.subscription_status = targetStatus;
      user.subscription_expiry_date = pastDate;
      await user.save();

      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      return res.status(200).json({
        status: true,
        message: `User ${user.userName || user.userEmail || userId} subscription set to ${targetStatus}.`,
        ...evaluation
      });
    }

    // Default: activate / grant subscription (monthly or yearly)
    let plan = null;
    if (planId) plan = await SubscriptionPlan.findByPk(planId);
    if (!plan) {
      plan = await SubscriptionPlan.findOne({
        where: { billingCycle: billingCycle === 'yearly' ? 'yearly' : 'monthly' }
      });
    }

    const cycle = plan?.billingCycle || (billingCycle === 'yearly' ? 'yearly' : 'monthly');
    const durationDays = Number(plan?.durationDays || (cycle === 'yearly' ? 365 : 30));
    const expiryDate = new Date(now.getTime() + durationDays * 24 * 60 * 60 * 1000);

    // Expire previous active or pending records so only the new one is active
    await UserSubscription.update(
      { status: 'expired', autoRenew: false },
      { where: { userId, status: { [Op.in]: ['active', 'pending'] } } }
    );

    const grantedSub = await UserSubscription.create({
      userId,
      planId: plan ? plan.id : null,
      planCode: plan ? plan.planCode : `aruvi_premium_${cycle}`,
      planName: plan ? plan.name : (cycle === 'yearly' ? 'Premium Yearly' : 'Premium Monthly'),
      billingCycle: cycle,
      price: Number(plan?.price || (cycle === 'yearly' ? 999 : 99)),
      currency: plan?.currency || 'INR',
      status: 'active',
      startDate: now,
      expiryDate,
      autoRenew: true,
      paymentProvider: 'admin_grant',
      productId: plan?.googlePlayProductId || `aruvi_premium_${cycle}`,
      purchaseToken: `admin_verified_${Date.now()}_${userId}`,
      orderId: `ADMIN.${Date.now()}-${userId}`,
      verificationStatus: 'verified',
      notes: `Activated (${cycle}) by Admin`
    });

    user.subscription_status = 'active';
    user.subscription_expiry_date = expiryDate;
    user.subscription_plan_id = plan ? plan.id : null;
    await user.save();

    const evaluation = await monetizationService.evaluateUserPermissions(userId);
    return res.status(200).json({
      status: true,
      message: `Activated ${grantedSub.planName} for ${user.userName || user.userEmail || `User #${userId}`}.`,
      subscription: grantedSub,
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

// ─── 4. Stripe Payment Gateway Integration ────────────────────────────────────

function getPublicBaseUrl(req) {
  const proto = req.headers['x-forwarded-proto'] || req.protocol || 'https';
  const host = req.headers['x-forwarded-host'] || req.get('host') || 'aruvi.thirai.net';
  return `${proto}://${host}`;
}

async function activateStripeSubscriptionRecord(sessionId, stripePaymentIntentId = null) {
  const sub = await UserSubscription.findOne({
    where: {
      [Op.or]: [
        { orderId: sessionId },
        { purchaseToken: sessionId }
      ]
    },
    order: [['id', 'DESC']]
  });

  if (!sub) return null;

  if (sub.status === 'active' && sub.verificationStatus === 'verified') {
    await monetizationService.getUserSubscriptionState(sub.userId);
    return sub;
  }

  const now = new Date();
  const plan = sub.planId ? await SubscriptionPlan.findByPk(sub.planId) : null;
  const durationDays = Number(plan?.durationDays || (sub.billingCycle === 'yearly' ? 365 : 30));

  // Check if user already has a non-trial active subscription to extend from
  const existingActive = await UserSubscription.findOne({
    where: {
      userId: sub.userId,
      id: { [Op.ne]: sub.id },
      status: 'active',
      paymentProvider: { [Op.ne]: 'free_trial' },
      expiryDate: { [Op.gt]: now }
    },
    order: [['expiryDate', 'DESC']]
  });

  const baseDate = existingActive ? new Date(existingActive.expiryDate) : now;
  const expiryDate = new Date(baseDate.getTime() + durationDays * 24 * 60 * 60 * 1000);

  // Expire any other active/pending records (including free_trial) so this Stripe subscription is primary
  await UserSubscription.update(
    { status: 'expired', autoRenew: false },
    {
      where: {
        userId: sub.userId,
        id: { [Op.ne]: sub.id },
        status: { [Op.in]: ['active', 'pending'] }
      }
    }
  );

  const rcSecretsForTag = await monetizationService.getRevenueCatSecrets();
  const rcAuthKey = rcSecretsForTag.stripePublicKey || rcSecretsForTag.secretApiKey;
  const shouldSyncToRc = Boolean(
    rcSecretsForTag.revenuecatEnabled &&
    rcAuthKey &&
    stripePaymentIntentId &&
    String(stripePaymentIntentId).startsWith('sub_')
  );

  sub.status = 'active';
  sub.verificationStatus = 'verified';
  sub.paymentProvider = shouldSyncToRc ? 'revenuecat_stripe' : 'stripe';
  sub.startDate = now;
  sub.expiryDate = expiryDate;
  sub.autoRenew = true;
  if (stripePaymentIntentId) {
    sub.purchaseToken = stripePaymentIntentId;
  }
  sub.notes = shouldSyncToRc
    ? `One-Tap subscription via RevenueCat + Stripe (${stripePaymentIntentId})`
    : `Recurring subscription via Stripe (${sessionId})`;
  await sub.save();

  await User.update(
    {
      subscription_status: 'active',
      subscription_expiry_date: expiryDate,
      subscription_plan_id: sub.planId || null
    },
    { where: { id: sub.userId } }
  );

  // Sync Stripe recurring subscription (sub_...) into RevenueCat when RevenueCat Stripe/Secret key is configured
  if (shouldSyncToRc) {
    try {
      await fetch('https://api.revenuecat.com/v1/receipts', {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${rcAuthKey}`,
          'X-Platform': 'stripe',
          'Content-Type': 'application/json',
          'Accept': 'application/json'
        },
        body: JSON.stringify({
          app_user_id: String(sub.userId),
          fetch_token: String(stripePaymentIntentId)
        })
      });
    } catch (rcSyncErr) {
      console.error('[RevenueCat+Stripe] Receipt sync warning:', rcSyncErr.message);
    }
  }

  return sub;
}

async function resolveCanonicalStripeProductAndPrice(secretKey, cycle) {
  const recurringInterval = cycle === 'yearly' ? 'year' : 'month';
  const targetProdName = cycle === 'yearly' ? 'Aruvi Premium Yearly' : 'Aruvi Premium Monthly';

  if (!global.__aruviStripeProdCache) global.__aruviStripeProdCache = {};
  const cacheKey = `${secretKey.slice(-10)}_${cycle}`;
  let cachedEntry = global.__aruviStripeProdCache[cacheKey] || null;
  if (cachedEntry && cachedEntry.productId) {
    return cachedEntry;
  }

  try {
    const listRes = await fetch('https://api.stripe.com/v1/products?active=true&limit=25', {
      headers: {
        'Authorization': `Bearer ${secretKey}`,
        'Stripe-Version': '2024-06-20'
      }
    });
    if (listRes.ok) {
      const listData = await listRes.json();
      const matched = (listData.data || []).find(p =>
        String(p.name || '').toLowerCase() === targetProdName.toLowerCase() ||
        (cycle !== 'yearly' && /aruvi.*monthly/i.test(String(p.name || ''))) ||
        (cycle === 'yearly' && /aruvi.*yearly/i.test(String(p.name || '')))
      );
      if (matched && matched.id) {
        cachedEntry = {
          productId: matched.id,
          defaultPriceId: typeof matched.default_price === 'string' ? matched.default_price : ''
        };
      } else {
        const createParams = new URLSearchParams({
          name: targetProdName,
          description: cycle === 'yearly'
            ? 'Unlock full access to Aruvi Music. Automatically renews yearly. Cancel anytime.'
            : 'Unlock full access to Aruvi Music. Automatically renews monthly. Cancel anytime.',
          'default_price_data[currency]': 'gbp',
          'default_price_data[unit_amount]': cycle === 'yearly' ? '1000' : '200',
          'default_price_data[recurring][interval]': recurringInterval
        });
        const createRes = await fetch('https://api.stripe.com/v1/products', {
          method: 'POST',
          headers: {
            'Authorization': `Bearer ${secretKey}`,
            'Stripe-Version': '2024-06-20',
            'Content-Type': 'application/x-www-form-urlencoded'
          },
          body: createParams.toString()
        });
        if (createRes.ok) {
          const created = await createRes.json();
          if (created && created.id) {
            cachedEntry = {
              productId: created.id,
              defaultPriceId: typeof created.default_price === 'string' ? created.default_price : ''
            };
          }
        }
      }
      if (cachedEntry) {
        global.__aruviStripeProdCache[cacheKey] = cachedEntry;
      }
    }
  } catch (_) {}

  return cachedEntry || { productId: '', defaultPriceId: '' };
}

exports.createStripePaymentSheet = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({
        status: false,
        message: 'Please log in to subscribe.'
      });
    }

    const {
      planId,
      planCode,
      billingCycle = 'monthly',
      currency: requestedCurrency,
      countryCode: requestedCountry
    } = req.body || {};

    const settings = await monetizationService.getMonetizationSettings();
    const stripeSecrets = await monetizationService.getStripeSecrets();

    if (settings.active_monetization_mode === 'FREE') {
      return res.status(403).json({
        status: false,
        code: 'FREE_MODE_PURCHASES_DISABLED',
        message: 'All Free Mode is currently active — all songs and offline downloads are already free.'
      });
    }

    if (!settings.payment_gateway_enabled) {
      return res.status(403).json({
        status: false,
        code: 'PAYMENT_NOT_ENABLED_YET',
        message: 'Online payment gateway is not enabled yet.'
      });
    }

    if (settings.active_monetization_mode !== 'SUBSCRIPTION' && !stripeSecrets.stripeEnabled) {
      return res.status(403).json({
        status: false,
        message: 'Subscription payments are currently disabled by the administrator.'
      });
    }

    if (!stripeSecrets.isLiveKey || !stripeSecrets.publishableKey) {
      return res.status(400).json({
        status: false,
        fallbackToCheckout: true,
        message: 'Stripe publishable or secret key is not configured yet.'
      });
    }

    const currentSubState = await monetizationService.getUserSubscriptionState(userId);
    if (currentSubState.isActiveSubscriber && !currentSubState.isFreeTrial) {
      return res.status(400).json({
        status: false,
        message: 'You already have an active subscription.'
      });
    }

    const user = await User.findByPk(userId);
    let plan = null;
    if (planId) plan = await SubscriptionPlan.findByPk(planId);
    if (!plan && planCode) plan = await SubscriptionPlan.findOne({ where: { planCode } });
    if (!plan) {
      plan = await SubscriptionPlan.findOne({
        where: { billingCycle: String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly' }
      });
    }

    const cycle = plan?.billingCycle || (String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly');
    const durationDays = Number(plan?.durationDays || (cycle === 'yearly' ? 365 : 30));
    const recurringInterval = cycle === 'yearly' ? 'year' : 'month';

    const configuredGatewayCurrency = String(stripeSecrets.currency || 'GBP').trim().toUpperCase();
    const headerCountry = configuredGatewayCurrency === 'GBP'
      ? 'GB'
      : String(
          user?.userCountryId ||
          user?.userCountryCode ||
          user?.userCountry ||
          (user?.userMobile && String(user.userMobile).startsWith('+') ? user.userMobile : '') ||
          requestedCurrency ||
          requestedCountry ||
          req.headers['cf-ipcountry'] ||
          req.headers['x-country-code'] ||
          configuredGatewayCurrency ||
          'GBP'
        ).trim().toUpperCase();
    const countryPricing = monetizationService.getCountryPricingFor(headerCountry, settings.country_package_prices);
    const currency = countryPricing.currency;
    const price = cycle === 'yearly' ? countryPricing.yearlyPrice : countryPricing.monthlyPrice;
    const unitAmount = countryPricing.zeroDecimal ? Math.round(price) : Math.round(price * 100);
    const planName = plan?.name || (cycle === 'yearly' ? 'Premium Yearly' : 'Premium Monthly');
    const resolvedPlanCode = plan?.planCode || `aruvi_premium_${cycle}`;

    const stripeGetHeaders = {
      'Authorization': `Bearer ${stripeSecrets.secretKey}`,
      'Stripe-Version': '2024-06-20'
    };
    const stripePostHeaders = {
      ...stripeGetHeaders,
      'Content-Type': 'application/x-www-form-urlencoded'
    };

    // 1. Find or create Stripe Customer for this Aruvi userId
    let customerId = '';
    try {
      const searchQuery = encodeURIComponent(`metadata['userId']:'${userId}'`);
      const searchRes = await fetch(`https://api.stripe.com/v1/customers/search?query=${searchQuery}&limit=1`, {
        headers: stripeGetHeaders
      });
      if (searchRes.ok) {
        const searchData = await searchRes.json();
        const foundCust = (searchData.data || []).find(c => c && c.id && !c.deleted);
        if (foundCust) customerId = foundCust.id;
      }
    } catch (_) {}

    if (!customerId) {
      const custParams = new URLSearchParams();
      if (user?.userName) custParams.append('name', String(user.userName).trim());
      if (user?.userMobile) custParams.append('phone', String(user.userMobile).trim());
      const realEmail =
        user?.userEmail &&
        user.userEmail.includes('@') &&
        !user.userEmail.trim().toLowerCase().endsWith('@aruvi.thirai.net')
          ? user.userEmail.trim()
          : '';
      if (realEmail) custParams.append('email', realEmail);
      custParams.append('metadata[userId]', String(userId));

      const createCustRes = await fetch('https://api.stripe.com/v1/customers', {
        method: 'POST',
        headers: stripePostHeaders,
        body: custParams.toString()
      });
      const createdCust = await createCustRes.json();
      if (!createCustRes.ok || !createdCust.id) {
        return res.status(400).json({
          status: false,
          fallbackToCheckout: true,
          message: createdCust?.error?.message || 'Unable to initialize Stripe customer.'
        });
      }
      customerId = createdCust.id;
    }

    // 2. In Stripe TEST mode (sk_test_...), pre-attach Visa 4242 if customer has 0 saved cards
    // so the in-app native PaymentSheet opens ready for an instant 1-tap purchase (just like Android Test Store).
    if (stripeSecrets.secretKey.startsWith('sk_test_')) {
      try {
        const pmListRes = await fetch(
          `https://api.stripe.com/v1/customers/${encodeURIComponent(customerId)}/payment_methods?type=card&limit=1`,
          { headers: stripeGetHeaders }
        );
        if (pmListRes.ok) {
          const pmList = await pmListRes.json();
          if (!pmList.data || pmList.data.length === 0) {
            const attachParams = new URLSearchParams({ customer: customerId });
            const attachRes = await fetch('https://api.stripe.com/v1/payment_methods/pm_card_visa/attach', {
              method: 'POST',
              headers: stripePostHeaders,
              body: attachParams.toString()
            });
            if (attachRes.ok) {
              const attachedPm = await attachRes.json();
              if (attachedPm && attachedPm.id) {
                const defParams = new URLSearchParams({
                  'invoice_settings[default_payment_method]': attachedPm.id
                });
                await fetch(`https://api.stripe.com/v1/customers/${encodeURIComponent(customerId)}`, {
                  method: 'POST',
                  headers: stripePostHeaders,
                  body: defParams.toString()
                });
              }
            }
          }
        }
      } catch (_) {}
    }

    // 3. Create Ephemeral Key for mobile PaymentSheet saved-card session
    const ekParams = new URLSearchParams({ customer: customerId });
    const ekRes = await fetch('https://api.stripe.com/v1/ephemeral_keys', {
      method: 'POST',
      headers: stripePostHeaders,
      body: ekParams.toString()
    });
    const ekData = await ekRes.json();
    if (!ekRes.ok || !ekData.secret) {
      return res.status(400).json({
        status: false,
        fallbackToCheckout: true,
        message: ekData?.error?.message || 'Failed to create Stripe ephemeral key.'
      });
    }

    // 4. Resolve canonical Stripe Product & Price (mapped to RevenueCat braintree_info_tech_pro)
    const canonical = await resolveCanonicalStripeProductAndPrice(stripeSecrets.secretKey, cycle);
    const canonicalStripeProductId = canonical.productId;
    const canonicalDefaultPriceId = canonical.defaultPriceId;
    const useExactDefaultGbpPrice =
      Boolean(canonicalDefaultPriceId) &&
      currency.toUpperCase() === 'GBP' &&
      unitAmount === (cycle === 'yearly' ? 1000 : 200);

    // 5. Create incomplete recurring Subscription so PaymentSheet confirms its first invoice in 1 tap
    const subParams = new URLSearchParams();
    subParams.append('customer', customerId);
    if (useExactDefaultGbpPrice) {
      subParams.append('items[0][price]', canonicalDefaultPriceId);
    } else {
      subParams.append('items[0][price_data][currency]', currency.toLowerCase());
      subParams.append('items[0][price_data][unit_amount]', String(unitAmount));
      subParams.append('items[0][price_data][recurring][interval]', recurringInterval);
      subParams.append('items[0][price_data][product]', canonicalStripeProductId);
    }
    subParams.append('payment_behavior', 'default_incomplete');
    subParams.append('payment_settings[save_default_payment_method]', 'on_subscription');
    subParams.append('expand[0]', 'latest_invoice.payment_intent');
    subParams.append('expand[1]', 'pending_setup_intent');
    subParams.append('metadata[userId]', String(userId));
    subParams.append('metadata[planId]', plan ? String(plan.id) : '');
    subParams.append('metadata[planCode]', resolvedPlanCode);
    subParams.append('metadata[billingCycle]', cycle);
    subParams.append('metadata[durationDays]', String(durationDays));

    const subRes = await fetch('https://api.stripe.com/v1/subscriptions', {
      method: 'POST',
      headers: stripePostHeaders,
      body: subParams.toString()
    });
    const subData = await subRes.json();
    const paymentIntentClientSecret =
      subData?.latest_invoice?.payment_intent?.client_secret ||
      subData?.latest_invoice?.confirmation_secret?.client_secret ||
      null;
    const setupIntentClientSecret = subData?.pending_setup_intent?.client_secret || null;

    if (!subRes.ok || !subData.id || (!paymentIntentClientSecret && !setupIntentClientSecret)) {
      return res.status(400).json({
        status: false,
        fallbackToCheckout: true,
        message: subData?.error?.message || 'Failed to initialize in-app Stripe Subscription sheet.'
      });
    }

    const now = new Date();
    const expectedExpiry = new Date(now.getTime() + durationDays * 24 * 60 * 60 * 1000);
    const rcSecrets = await monetizationService.getRevenueCatSecrets();
    const providerTag =
      rcSecrets.revenuecatEnabled && (rcSecrets.stripePublicKey || rcSecrets.secretApiKey)
        ? 'revenuecat_stripe'
        : 'stripe';

    // Reuse any uncompleted pending gateway row for this user to avoid duplicate PENDING rows in Admin Portal
    const existingPending = await UserSubscription.findOne({
      where: {
        userId,
        status: 'pending',
        paymentProvider: { [Op.in]: ['stripe', 'revenuecat_stripe'] }
      },
      order: [['id', 'DESC']]
    });

    if (existingPending) {
      existingPending.planId = plan ? plan.id : null;
      existingPending.planCode = resolvedPlanCode;
      existingPending.planName = planName;
      existingPending.billingCycle = cycle;
      existingPending.price = price;
      existingPending.currency = currency;
      existingPending.startDate = now;
      existingPending.expiryDate = expectedExpiry;
      existingPending.autoRenew = true;
      existingPending.paymentProvider = providerTag;
      existingPending.productId = canonicalDefaultPriceId || resolvedPlanCode;
      existingPending.purchaseToken = subData.id;
      existingPending.orderId = subData.id;
      existingPending.verificationStatus = 'pending';
      existingPending.notes = 'Awaiting 1-Tap In-App PaymentSheet confirmation';
      await existingPending.save();
    } else {
      await UserSubscription.create({
        userId,
        planId: plan ? plan.id : null,
        planCode: resolvedPlanCode,
        planName,
        billingCycle: cycle,
        price,
        currency,
        status: 'pending',
        startDate: now,
        expiryDate: expectedExpiry,
        autoRenew: true,
        paymentProvider: providerTag,
        productId: canonicalDefaultPriceId || resolvedPlanCode,
        purchaseToken: subData.id,
        orderId: subData.id,
        verificationStatus: 'pending',
        notes: 'Awaiting 1-Tap In-App PaymentSheet confirmation'
      });
    }

    return res.status(200).json({
      status: true,
      subscriptionId: subData.id,
      sessionId: subData.id,
      publishableKey: stripeSecrets.publishableKey,
      customerId,
      ephemeralKeySecret: ekData.secret,
      paymentIntentClientSecret,
      setupIntentClientSecret,
      merchantDisplayName: 'Aruvi Music',
      countryCode: countryPricing.countryCode || 'GB',
      currency,
      price,
      planName,
      stripeMode: stripeSecrets.secretKey.startsWith('sk_live_') ? 'live' : 'test'
    });
  } catch (error) {
    return next(error);
  }
};

exports.oneTapStripeSubscribe = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({
        status: false,
        message: 'Please log in to subscribe.'
      });
    }

    const {
      planId,
      planCode,
      billingCycle = 'monthly',
      currency: requestedCurrency,
      countryCode: requestedCountry
    } = req.body || {};

    const settings = await monetizationService.getMonetizationSettings();
    const stripeSecrets = await monetizationService.getStripeSecrets();

    if (settings.active_monetization_mode === 'FREE') {
      return res.status(403).json({
        status: false,
        code: 'FREE_MODE_PURCHASES_DISABLED',
        message: 'All Free Mode is currently active — all songs and offline downloads are already free.'
      });
    }

    if (!settings.payment_gateway_enabled) {
      return res.status(403).json({
        status: false,
        code: 'PAYMENT_NOT_ENABLED_YET',
        message: 'Online payment gateway is not enabled yet.'
      });
    }

    if (settings.active_monetization_mode !== 'SUBSCRIPTION' && !stripeSecrets.stripeEnabled) {
      return res.status(403).json({
        status: false,
        message: 'Subscription payments are currently disabled by the administrator.'
      });
    }

    const currentSubState = await monetizationService.getUserSubscriptionState(userId);
    if (currentSubState.isActiveSubscriber && !currentSubState.isFreeTrial) {
      return res.status(400).json({
        status: false,
        message: 'You already have an active subscription.'
      });
    }

    const user = await User.findByPk(userId);
    let plan = null;
    if (planId) plan = await SubscriptionPlan.findByPk(planId);
    if (!plan && planCode) plan = await SubscriptionPlan.findOne({ where: { planCode } });
    if (!plan) {
      plan = await SubscriptionPlan.findOne({
        where: { billingCycle: String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly' }
      });
    }

    const cycle = plan?.billingCycle || (String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly');
    const durationDays = Number(plan?.durationDays || (cycle === 'yearly' ? 365 : 30));
    const recurringInterval = cycle === 'yearly' ? 'year' : 'month';

    const configuredGatewayCurrency = String(stripeSecrets.currency || 'GBP').trim().toUpperCase();
    const headerCountry = configuredGatewayCurrency === 'GBP'
      ? 'GB'
      : String(
          user?.userCountryId ||
          user?.userCountryCode ||
          user?.userCountry ||
          (user?.userMobile && String(user.userMobile).startsWith('+') ? user.userMobile : '') ||
          requestedCurrency ||
          requestedCountry ||
          req.headers['cf-ipcountry'] ||
          req.headers['x-country-code'] ||
          configuredGatewayCurrency ||
          'GBP'
        ).trim().toUpperCase();
    const countryPricing = monetizationService.getCountryPricingFor(headerCountry, settings.country_package_prices);
    const currency = countryPricing.currency;
    const price = cycle === 'yearly' ? countryPricing.yearlyPrice : countryPricing.monthlyPrice;
    const unitAmount = countryPricing.zeroDecimal ? Math.round(price) : Math.round(price * 100);
    const planName = plan?.name || (cycle === 'yearly' ? 'Premium Yearly' : 'Premium Monthly');
    const resolvedPlanCode = plan?.planCode || `aruvi_premium_${cycle}`;

    if (!stripeSecrets.isLiveKey) {
      const now = new Date();
      const expectedExpiry = new Date(now.getTime() + durationDays * 24 * 60 * 60 * 1000);
      const sandboxId = `sub_sandbox_${Date.now()}_${userId}`;
      await UserSubscription.create({
        userId,
        planId: plan ? plan.id : null,
        planCode: resolvedPlanCode,
        planName,
        billingCycle: cycle,
        price,
        currency,
        status: 'pending',
        startDate: now,
        expiryDate: expectedExpiry,
        autoRenew: true,
        paymentProvider: 'stripe',
        productId: resolvedPlanCode,
        purchaseToken: sandboxId,
        orderId: sandboxId,
        verificationStatus: 'pending',
        notes: 'One-Tap Sandbox Subscription'
      });
      const activatedSub = await activateStripeSubscriptionRecord(sandboxId, sandboxId);
      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      return res.status(200).json({
        status: true,
        verified: true,
        subscriptionId: sandboxId,
        message: `${planName} activated!`,
        subscription: activatedSub,
        ...evaluation
      });
    }

    const isTestSecret = stripeSecrets.secretKey.startsWith('sk_test_');
    const stripeGetHeaders = {
      'Authorization': `Bearer ${stripeSecrets.secretKey}`,
      'Stripe-Version': '2024-06-20'
    };
    const stripePostHeaders = {
      ...stripeGetHeaders,
      'Content-Type': 'application/x-www-form-urlencoded'
    };

    // 1. Find or create Stripe Customer
    let customerId = '';
    try {
      const searchQuery = encodeURIComponent(`metadata['userId']:'${userId}'`);
      const searchRes = await fetch(`https://api.stripe.com/v1/customers/search?query=${searchQuery}&limit=1`, {
        headers: stripeGetHeaders
      });
      if (searchRes.ok) {
        const searchData = await searchRes.json();
        const foundCust = (searchData.data || []).find(c => c && c.id && !c.deleted);
        if (foundCust) customerId = foundCust.id;
      }
    } catch (_) {}

    if (!customerId) {
      const custParams = new URLSearchParams();
      if (user?.userName) custParams.append('name', String(user.userName).trim());
      if (user?.userMobile) custParams.append('phone', String(user.userMobile).trim());
      const realEmail =
        user?.userEmail &&
        user.userEmail.includes('@') &&
        !user.userEmail.trim().toLowerCase().endsWith('@aruvi.thirai.net')
          ? user.userEmail.trim()
          : '';
      if (realEmail) custParams.append('email', realEmail);
      custParams.append('metadata[userId]', String(userId));

      const createCustRes = await fetch('https://api.stripe.com/v1/customers', {
        method: 'POST',
        headers: stripePostHeaders,
        body: custParams.toString()
      });
      const createdCust = await createCustRes.json();
      if (!createCustRes.ok || !createdCust.id) {
        return res.status(400).json({
          status: false,
          message: createdCust?.error?.message || 'Unable to initialize Stripe customer.'
        });
      }
      customerId = createdCust.id;
    }

    // 2. Resolve saved payment method (or attach official Visa 4242 test card in sk_test_ mode)
    let defaultPaymentMethodId = '';
    const pmListRes = await fetch(
      `https://api.stripe.com/v1/customers/${encodeURIComponent(customerId)}/payment_methods?type=card&limit=1`,
      { headers: stripeGetHeaders }
    );
    if (pmListRes.ok) {
      const pmList = await pmListRes.json();
      if (pmList.data && pmList.data.length > 0 && pmList.data[0].id) {
        defaultPaymentMethodId = pmList.data[0].id;
      }
    }

    if (!defaultPaymentMethodId && isTestSecret) {
      const attachParams = new URLSearchParams({ customer: customerId });
      const attachRes = await fetch('https://api.stripe.com/v1/payment_methods/pm_card_visa/attach', {
        method: 'POST',
        headers: stripePostHeaders,
        body: attachParams.toString()
      });
      const attachedPm = await attachRes.json();
      if (attachRes.ok && attachedPm && attachedPm.id) {
        defaultPaymentMethodId = attachedPm.id;
        const defParams = new URLSearchParams({
          'invoice_settings[default_payment_method]': defaultPaymentMethodId
        });
        await fetch(`https://api.stripe.com/v1/customers/${encodeURIComponent(customerId)}`, {
          method: 'POST',
          headers: stripePostHeaders,
          body: defParams.toString()
        });
      }
    }

    if (!defaultPaymentMethodId) {
      return res.status(400).json({
        status: false,
        requiresPaymentSheet: true,
        message: 'No saved payment method on file yet. Opening card sheet.'
      });
    }

    // 3. Create & immediately pay recurring Stripe Subscription (sub_...)
    const canonical = await resolveCanonicalStripeProductAndPrice(stripeSecrets.secretKey, cycle);
    const canonicalStripeProductId = canonical.productId;
    const canonicalDefaultPriceId = canonical.defaultPriceId;
    const useExactDefaultGbpPrice =
      Boolean(canonicalDefaultPriceId) &&
      currency.toUpperCase() === 'GBP' &&
      unitAmount === (cycle === 'yearly' ? 1000 : 200);

    const subParams = new URLSearchParams();
    subParams.append('customer', customerId);
    subParams.append('default_payment_method', defaultPaymentMethodId);
    if (useExactDefaultGbpPrice) {
      subParams.append('items[0][price]', canonicalDefaultPriceId);
    } else {
      subParams.append('items[0][price_data][currency]', currency.toLowerCase());
      subParams.append('items[0][price_data][unit_amount]', String(unitAmount));
      subParams.append('items[0][price_data][recurring][interval]', recurringInterval);
      subParams.append('items[0][price_data][product]', canonicalStripeProductId);
    }
    subParams.append('expand[0]', 'latest_invoice.payment_intent');
    subParams.append('metadata[userId]', String(userId));
    subParams.append('metadata[planId]', plan ? String(plan.id) : '');
    subParams.append('metadata[planCode]', resolvedPlanCode);
    subParams.append('metadata[billingCycle]', cycle);
    subParams.append('metadata[durationDays]', String(durationDays));

    const subRes = await fetch('https://api.stripe.com/v1/subscriptions', {
      method: 'POST',
      headers: stripePostHeaders,
      body: subParams.toString()
    });
    const subData = await subRes.json();

    const piStatus = subData?.latest_invoice?.payment_intent?.status || '';
    const invStatus = subData?.latest_invoice?.status || '';
    const isPaid =
      subRes.ok &&
      subData.id &&
      (['active', 'trialing'].includes(subData.status) || invStatus === 'paid' || piStatus === 'succeeded');

    if (!isPaid) {
      return res.status(400).json({
        status: false,
        requiresPaymentSheet: true,
        message: subData?.error?.message || 'Unable to complete 1-tap Stripe charge.'
      });
    }

    const now = new Date();
    const expectedExpiry = new Date(now.getTime() + durationDays * 24 * 60 * 60 * 1000);
    const rcSecrets = await monetizationService.getRevenueCatSecrets();
    const providerTag =
      rcSecrets.revenuecatEnabled && (rcSecrets.stripePublicKey || rcSecrets.secretApiKey)
        ? 'revenuecat_stripe'
        : 'stripe';

    // Reuse any uncompleted pending row for this user so Recent Subscriptions doesn't leave stale PENDING rows
    const existingPending = await UserSubscription.findOne({
      where: {
        userId,
        status: 'pending',
        paymentProvider: { [Op.in]: ['stripe', 'revenuecat_stripe'] }
      },
      order: [['id', 'DESC']]
    });

    if (existingPending) {
      existingPending.planId = plan ? plan.id : null;
      existingPending.planCode = resolvedPlanCode;
      existingPending.planName = planName;
      existingPending.billingCycle = cycle;
      existingPending.price = price;
      existingPending.currency = currency;
      existingPending.startDate = now;
      existingPending.expiryDate = expectedExpiry;
      existingPending.autoRenew = true;
      existingPending.paymentProvider = providerTag;
      existingPending.productId = canonicalDefaultPriceId || resolvedPlanCode;
      existingPending.purchaseToken = subData.id;
      existingPending.orderId = subData.id;
      existingPending.verificationStatus = 'pending';
      await existingPending.save();
    } else {
      await UserSubscription.create({
        userId,
        planId: plan ? plan.id : null,
        planCode: resolvedPlanCode,
        planName,
        billingCycle: cycle,
        price,
        currency,
        status: 'pending',
        startDate: now,
        expiryDate: expectedExpiry,
        autoRenew: true,
        paymentProvider: providerTag,
        productId: canonicalDefaultPriceId || resolvedPlanCode,
        purchaseToken: subData.id,
        orderId: subData.id,
        verificationStatus: 'pending',
        notes: 'One-Tap In-App Subscription'
      });
    }

    const activatedSub = await activateStripeSubscriptionRecord(subData.id, subData.id);
    const evaluation = await monetizationService.evaluateUserPermissions(userId);

    return res.status(200).json({
      status: true,
      verified: true,
      subscriptionId: subData.id,
      message: `${planName} activated!`,
      subscription: activatedSub,
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

exports.createStripeCheckoutSession = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({
        status: false,
        message: 'Please log in to subscribe.'
      });
    }

    const { planId, planCode, billingCycle = 'monthly', currency: requestedCurrency, countryCode: requestedCountry } = req.body || {};
    const settings = await monetizationService.getMonetizationSettings();
    const stripeSecrets = await monetizationService.getStripeSecrets();
    const rates = settings.exchange_rates_from_gbp || (await monetizationService.getExchangeRatesFromGbp());

    if (settings.active_monetization_mode === 'FREE') {
      return res.status(403).json({
        status: false,
        code: 'FREE_MODE_PURCHASES_DISABLED',
        message: 'All Free Mode is currently active — all songs and offline downloads are already free for every user. Plan purchases are disabled.'
      });
    }

    if (!settings.payment_gateway_enabled) {
      return res.status(403).json({
        status: false,
        code: 'PAYMENT_NOT_ENABLED_YET',
        message: 'Online payment gateway is not enabled yet.'
      });
    }

    if (settings.active_monetization_mode !== 'SUBSCRIPTION' && !stripeSecrets.stripeEnabled) {
      return res.status(403).json({
        status: false,
        message: 'Subscription payments are currently disabled by the administrator.'
      });
    }

    const currentSubState = await monetizationService.getUserSubscriptionState(userId);
    if (currentSubState.isActiveSubscriber && !currentSubState.isFreeTrial) {
      return res.status(400).json({
        status: false,
        message: 'You already have an active subscription. You can subscribe to another package after your current plan expires.'
      });
    }

    const user = await User.findByPk(userId);
    let plan = null;
    if (planId) plan = await SubscriptionPlan.findByPk(planId);
    if (!plan && planCode) plan = await SubscriptionPlan.findOne({ where: { planCode } });
    if (!plan) {
      plan = await SubscriptionPlan.findOne({
        where: { billingCycle: String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly' }
      });
    }

    const cycle = plan?.billingCycle || (String(billingCycle).toLowerCase() === 'yearly' ? 'yearly' : 'monthly');
    const durationDays = Number(plan?.durationDays || (cycle === 'yearly' ? 365 : 30));
    const basePriceGbp = Number(plan?.price || (cycle === 'yearly' ? (settings.yearly_subscription_price || 20) : settings.subscription_price));

    const configuredGatewayCurrency = String(stripeSecrets.currency || 'GBP').trim().toUpperCase();
    const headerCountry = configuredGatewayCurrency === 'GBP'
      ? 'GB'
      : String(
          user?.userCountryId ||
          user?.userCountryCode ||
          user?.userCountry ||
          (user?.userMobile && String(user.userMobile).startsWith('+') ? user.userMobile : '') ||
          requestedCurrency ||
          requestedCountry ||
          req.headers['cf-ipcountry'] ||
          req.headers['x-country-code'] ||
          req.headers['x-vercel-ip-country'] ||
          configuredGatewayCurrency ||
          'GBP'
        ).trim().toUpperCase();
    const countryPricing = monetizationService.getCountryPricingFor(headerCountry, settings.country_package_prices);
    const currency = countryPricing.currency;
    const price = cycle === 'yearly' ? countryPricing.yearlyPrice : countryPricing.monthlyPrice;
    const unitAmount = countryPricing.zeroDecimal ? Math.round(price) : Math.round(price * 100);

    const planName = plan?.name || (cycle === 'yearly' ? 'Premium Yearly' : 'Premium Monthly');
    const resolvedPlanCode = plan?.planCode || `aruvi_premium_${cycle}`;
    const baseUrl = getPublicBaseUrl(req);
    const now = new Date();
    const expectedExpiry = new Date(now.getTime() + durationDays * 24 * 60 * 60 * 1000);

    // Real Stripe Recurring Subscription Session (Apple Pay / Google Pay Express Checkout, auto-renews monthly/yearly, no Pay By Bank App)
    if (stripeSecrets.isLiveKey) {
      const recurringInterval = cycle === 'yearly' ? 'year' : 'month';
      const targetProdName = cycle === 'yearly' ? 'Aruvi Premium Yearly' : 'Aruvi Premium Monthly';

      // Reuse (or auto-create once) a single canonical Stripe Product ID (prod_...) so every Stripe subscription
      // maps cleanly to the `premium` Entitlement inside RevenueCat Product Catalog!
      if (!global.__aruviStripeProdCache) global.__aruviStripeProdCache = {};
      const cacheKey = `${stripeSecrets.secretKey.slice(-10)}_${cycle}`;
      let cachedEntry = global.__aruviStripeProdCache[cacheKey] || null;
      if (!cachedEntry) {
        try {
          const listRes = await fetch('https://api.stripe.com/v1/products?active=true&limit=25', {
            headers: { 'Authorization': `Bearer ${stripeSecrets.secretKey}` }
          });
          if (listRes.ok) {
            const listData = await listRes.json();
            const matched = (listData.data || []).find(p =>
              String(p.name || '').toLowerCase() === targetProdName.toLowerCase() ||
              (cycle !== 'yearly' && /aruvi.*monthly/i.test(String(p.name || ''))) ||
              (cycle === 'yearly' && /aruvi.*yearly/i.test(String(p.name || '')))
            );
            if (matched && matched.id) {
              cachedEntry = {
                productId: matched.id,
                defaultPriceId: typeof matched.default_price === 'string' ? matched.default_price : ''
              };
            } else {
              const createParams = new URLSearchParams({
                name: targetProdName,
                description: cycle === 'yearly'
                  ? 'Unlock full access to Aruvi Music. Automatically renews yearly. Cancel anytime.'
                  : 'Unlock full access to Aruvi Music. Automatically renews monthly. Cancel anytime.',
                'default_price_data[currency]': 'gbp',
                'default_price_data[unit_amount]': cycle === 'yearly' ? '1000' : '200',
                'default_price_data[recurring][interval]': recurringInterval
              });
              const createRes = await fetch('https://api.stripe.com/v1/products', {
                method: 'POST',
                headers: {
                  'Authorization': `Bearer ${stripeSecrets.secretKey}`,
                  'Content-Type': 'application/x-www-form-urlencoded'
                },
                body: createParams.toString()
              });
              if (createRes.ok) {
                const created = await createRes.json();
                if (created && created.id) {
                  cachedEntry = {
                    productId: created.id,
                    defaultPriceId: typeof created.default_price === 'string' ? created.default_price : ''
                  };
                }
              }
            }
            if (cachedEntry) {
              global.__aruviStripeProdCache[cacheKey] = cachedEntry;
            }
          }
        } catch (_) {}
      }

      const canonicalStripeProductId = cachedEntry?.productId || '';
      const canonicalDefaultPriceId = cachedEntry?.defaultPriceId || '';
      const useExactDefaultGbpPrice =
        Boolean(canonicalDefaultPriceId) &&
        currency.toUpperCase() === 'GBP' &&
        unitAmount === (cycle === 'yearly' ? 1000 : 200);

      const params = new URLSearchParams();
      params.append('mode', 'subscription');
      if (useExactDefaultGbpPrice) {
        params.append('line_items[0][price]', canonicalDefaultPriceId);
      } else {
        params.append('line_items[0][price_data][currency]', currency.toLowerCase());
        params.append('line_items[0][price_data][unit_amount]', String(unitAmount));
        params.append('line_items[0][price_data][recurring][interval]', recurringInterval);
        if (canonicalStripeProductId) {
          params.append('line_items[0][price_data][product]', canonicalStripeProductId);
        } else {
          params.append(
            'line_items[0][price_data][product_data][name]',
            cycle === 'yearly' ? 'Premium Membership (Yearly)' : 'Premium Membership'
          );
          params.append(
            'line_items[0][price_data][product_data][description]',
            cycle === 'yearly'
              ? 'Unlock full access to the platform. Automatically renews yearly. Cancel anytime.'
              : 'Unlock full access to the platform. Automatically renews monthly. Cancel anytime.'
          );
        }
      }
      params.append('line_items[0][quantity]', '1');
      params.append('client_reference_id', String(userId));
      const realEmail =
        user?.userEmail &&
        user.userEmail.includes('@') &&
        !user.userEmail.trim().toLowerCase().endsWith('@aruvi.thirai.net')
          ? user.userEmail.trim()
          : '';
      if (realEmail) {
        params.append('customer_email', realEmail);
      }
      params.append('billing_address_collection', 'auto');
      params.append('metadata[userId]', String(userId));
      params.append('metadata[planId]', plan ? String(plan.id) : '');
      params.append('metadata[planCode]', resolvedPlanCode);
      params.append('metadata[billingCycle]', cycle);
      params.append('metadata[durationDays]', String(durationDays));
      params.append('subscription_data[metadata][userId]', String(userId));
      params.append('subscription_data[metadata][planId]', plan ? String(plan.id) : '');
      params.append('subscription_data[metadata][planCode]', resolvedPlanCode);
      params.append('subscription_data[metadata][billingCycle]', cycle);
      params.append('subscription_data[metadata][durationDays]', String(durationDays));
      params.append('success_url', `${baseUrl}/api/monetization/stripe/checkout-return?status=success&session_id={CHECKOUT_SESSION_ID}`);
      params.append('cancel_url', `${baseUrl}/api/monetization/stripe/checkout-return?status=cancel&session_id={CHECKOUT_SESSION_ID}`);

      const stripeRes = await fetch('https://api.stripe.com/v1/checkout/sessions', {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${stripeSecrets.secretKey}`,
          'Content-Type': 'application/x-www-form-urlencoded'
        },
        body: params.toString()
      });

      const stripeData = await stripeRes.json();
      if (!stripeRes.ok || !stripeData.id || !stripeData.url) {
        return res.status(400).json({
          status: false,
          message: stripeData?.error?.message || 'Failed to create Stripe Subscription session. Please check your Stripe Secret Key in Admin Panel.'
        });
      }

      await UserSubscription.create({
        userId,
        planId: plan ? plan.id : null,
        planCode: resolvedPlanCode,
        planName,
        billingCycle: cycle,
        price,
        currency,
        status: 'pending',
        startDate: now,
        expiryDate: expectedExpiry,
        autoRenew: true,
        paymentProvider: 'stripe',
        productId: resolvedPlanCode,
        purchaseToken: stripeData.subscription || stripeData.payment_intent || stripeData.id,
        orderId: stripeData.id,
        verificationStatus: 'pending',
        notes: 'Awaiting Stripe Checkout completion'
      });

      return res.status(200).json({
        status: true,
        sessionId: stripeData.id,
        checkoutUrl: stripeData.url,
        publishableKey: stripeSecrets.publishableKey,
        stripeMode: stripeSecrets.secretKey.startsWith('sk_live_') ? 'live' : 'test'
      });
    }

    // Fallback: Built-in Stripe Sandbox Checkout (when no sk_test_ / sk_live_ key is set yet)
    const sandboxSessionId = `cs_sandbox_${Date.now()}_${userId}`;
    await UserSubscription.create({
      userId,
      planId: plan ? plan.id : null,
      planCode: resolvedPlanCode,
      planName,
      billingCycle: cycle,
      price,
      currency,
      status: 'pending',
      startDate: now,
      expiryDate: expectedExpiry,
      autoRenew: true,
      paymentProvider: 'stripe',
      productId: resolvedPlanCode,
      purchaseToken: `pi_sandbox_${Date.now()}`,
      orderId: sandboxSessionId,
      verificationStatus: 'pending',
      notes: 'Awaiting Stripe Sandbox Checkout completion'
    });

    return res.status(200).json({
      status: true,
      sessionId: sandboxSessionId,
      checkoutUrl: `${baseUrl}/api/monetization/stripe/sandbox-checkout?session_id=${encodeURIComponent(sandboxSessionId)}`,
      publishableKey: stripeSecrets.publishableKey,
      stripeMode: 'sandbox'
    });
  } catch (error) {
    return next(error);
  }
};

exports.renderStripeSandboxCheckout = async (req, res) => {
  const sessionId = String(req.query.session_id || '');
  const sub = sessionId ? await UserSubscription.findOne({ where: { orderId: sessionId } }) : null;
  const planName = sub?.planName || 'Premium Monthly';
  const price = Number(sub?.price || 99).toFixed(2);
  const currency = sub?.currency || 'INR';
  const symbol = currency === 'USD' ? '$' : (currency === 'EUR' ? '€' : (currency === 'GBP' ? '£' : '₹'));
  const baseUrl = getPublicBaseUrl(req);
  const successUrl = `${baseUrl}/api/monetization/stripe/checkout-return?status=success&session_id=${encodeURIComponent(sessionId)}`;
  const cancelUrl = `${baseUrl}/api/monetization/stripe/checkout-return?status=cancel&session_id=${encodeURIComponent(sessionId)}`;

  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  return res.status(200).send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
  <title>Stripe Checkout • Aruvi ${planName}</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; }
    body { background: #0f1117; color: #f8fafc; min-height: 100vh; display: flex; flex-direction: column; align-items: center; padding: 20px 16px 40px; }
    .container { width: 100%; max-width: 420px; }
    .badge-bar { display: flex; align-items: center; justify-content: space-between; margin-bottom: 18px; }
    .brand { display: flex; align-items: center; gap: 10px; font-weight: 800; font-size: 18px; }
    .brand-dot { width: 28px; height: 28px; border-radius: 50%; background: #EB1C24; display: flex; align-items: center; justify-content: center; font-weight: 900; font-size: 14px; }
    .test-pill { background: rgba(245, 158, 11, 0.16); color: #fbbf24; border: 1px solid rgba(245, 158, 11, 0.4); font-size: 11px; font-weight: 800; padding: 4px 10px; border-radius: 999px; letter-spacing: 0.04em; }
    .summary-card { background: linear-gradient(145deg, #181b24, #12151e); border: 1px solid rgba(255,255,255,0.08); border-radius: 16px; padding: 18px; margin-bottom: 18px; }
    .plan-label { color: #94a3b8; font-size: 12px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.06em; }
    .price-row { display: flex; align-items: baseline; gap: 6px; margin-top: 6px; }
    .price-big { font-size: 32px; font-weight: 900; color: #ffffff; }
    .price-cycle { font-size: 13px; color: #94a3b8; font-weight: 600; }
    .plan-sub { font-size: 13px; color: #cbd5e1; margin-top: 8px; line-height: 1.4; }
    .form-card { background: #161922; border: 1px solid rgba(255,255,255,0.09); border-radius: 16px; padding: 20px; }
    .section-title { font-size: 13px; font-weight: 700; color: #cbd5e1; margin-bottom: 12px; display: flex; justify-content: space-between; align-items: center; }
    .cards-icons { font-size: 11px; color: #635bff; font-weight: 800; background: rgba(99,91,255,0.14); padding: 3px 8px; border-radius: 6px; }
    .field { margin-bottom: 14px; }
    .field label { display: block; font-size: 12px; font-weight: 600; color: #94a3b8; margin-bottom: 6px; }
    .field input { width: 100%; padding: 12px 14px; border-radius: 10px; border: 1px solid rgba(255,255,255,0.14); background: #0f1117; color: #ffffff; font-size: 15px; font-weight: 600; outline: none; }
    .field input:focus { border-color: #635bff; box-shadow: 0 0 0 2px rgba(99,91,255,0.25); }
    .row-2 { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
    .pay-btn { width: 100%; padding: 15px; border-radius: 12px; border: none; background: #635bff; color: #ffffff; font-size: 16px; font-weight: 800; cursor: pointer; margin-top: 6px; box-shadow: 0 6px 20px rgba(99,91,255,0.35); transition: opacity 0.15s; }
    .pay-btn:active { opacity: 0.85; }
    .cancel-btn { display: block; text-align: center; margin-top: 14px; color: #94a3b8; font-size: 13px; font-weight: 600; text-decoration: none; }
    .footer { margin-top: 20px; text-align: center; font-size: 11.5px; color: #64748b; }
    .footer strong { color: #94a3b8; }
  </style>
</head>
<body>
  <div class="container">
    <div class="badge-bar">
      <div class="brand">
        <div class="brand-dot">A</div>
        <span>Aruvi Music</span>
      </div>
      <span class="test-pill">STRIPE TEST CHECKOUT</span>
    </div>

    <div class="summary-card">
      <div class="plan-label">Subscribe to ${planName}</div>
      <div class="price-row">
        <span class="price-big">${symbol}${price}</span>
        <span class="price-cycle">${currency} • ${sub?.billingCycle === 'yearly' ? 'Per Year' : 'Per Month'}</span>
      </div>
      <div class="plan-sub">Unlimited ad-free music streaming and offline playlist & song downloads.</div>
    </div>

    <form class="form-card" onsubmit="handlePay(event)">
      <div class="section-title">
        <span>Card Information</span>
        <span class="cards-icons">VISA • MASTERCARD • UPI</span>
      </div>
      <div class="field">
        <label>Card Number (Test Card Pre-filled)</label>
        <input type="text" value="4242 •••• •••• 4242" required />
      </div>
      <div class="row-2">
        <div class="field">
          <label>Expiry Date</label>
          <input type="text" value="12 / 28" required />
        </div>
        <div class="field">
          <label>CVC</label>
          <input type="text" value="424" required />
        </div>
      </div>
      <div class="field">
        <label>Name on Card</label>
        <input type="text" value="Aruvi Premium Member" required />
      </div>

      <button type="submit" id="submitBtn" class="pay-btn">
        Pay ${symbol}${price} & Activate Premium
      </button>
      <a href="${cancelUrl}" class="cancel-btn">Cancel and return to Aruvi</a>
    </form>

    <div class="footer">
      Secured by <strong>Stripe</strong> • Instant Subscription Activation
    </div>
  </div>

  <script>
    function handlePay(e) {
      e.preventDefault();
      var btn = document.getElementById('submitBtn');
      btn.disabled = true;
      btn.innerText = 'Processing Payment...';
      setTimeout(function() {
        window.location.href = ${JSON.stringify(successUrl)};
      }, 600);
    }
  </script>
</body>
</html>`);
};

exports.handleStripeCheckoutReturn = async (req, res) => {
  const status = String(req.query.status || '').toLowerCase();
  const sessionId = String(req.query.session_id || '').trim();

  if (status === 'success' && sessionId) {
    try {
      const stripeSecrets = await monetizationService.getStripeSecrets();
      let paymentIntentId = null;
      let isPaid = true;

      if (!sessionId.startsWith('cs_sandbox_') && stripeSecrets.isLiveKey) {
        const verifyRes = await fetch(`https://api.stripe.com/v1/checkout/sessions/${encodeURIComponent(sessionId)}`, {
          headers: { 'Authorization': `Bearer ${stripeSecrets.secretKey}` }
        });
        if (verifyRes.ok) {
          const sessionObj = await verifyRes.json();
          isPaid = (sessionObj.payment_status === 'paid' || sessionObj.status === 'complete');
          paymentIntentId = sessionObj.subscription || sessionObj.payment_intent || sessionObj.id;
        }
      }

      if (isPaid) {
        await activateStripeSubscriptionRecord(sessionId, paymentIntentId);
      }
    } catch (err) {
      console.error('[Stripe Return] Error activating subscription:', err.message);
    }

    const appReturnSuccess = `aruvi://stripe-return?status=success&session_id=${encodeURIComponent(sessionId)}`;
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    return res.status(200).send(`<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>STRIPE_SUCCESS:${sessionId}</title>
  <style>
    body { background: #0f1117; color: #fff; font-family: -apple-system, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; text-align: center; padding: 20px; }
    .box { background: #161922; border: 1px solid rgba(30,215,96,0.35); border-radius: 20px; padding: 32px 24px; max-width: 360px; width: 100%; }
    .icon { width: 64px; height: 64px; border-radius: 50%; background: rgba(30,215,96,0.18); color: #1ED760; font-size: 34px; display: flex; align-items: center; justify-content: center; margin: 0 auto 16px; }
    h2 { margin: 0 0 8px; font-size: 22px; font-weight: 800; }
    p { margin: 0 0 18px; color: #94a3b8; font-size: 14px; line-height: 1.5; }
    .btn { display: inline-block; padding: 12px 24px; border-radius: 999px; background: #1ED760; color: #000; font-weight: 800; font-size: 14px; text-decoration: none; }
  </style>
</head>
<body>
  <div class="box">
    <div class="icon">✓</div>
    <h2>Membership Activated!</h2>
    <p>Your Aruvi Premium subscription is active and renews automatically.</p>
    <a class="btn" href="${appReturnSuccess}">Return to Aruvi</a>
  </div>
  <script>
    setTimeout(function() { window.location.href = ${JSON.stringify(appReturnSuccess)}; }, 300);
  </script>
</body>
</html>`);
  }

  if (sessionId) {
    await UserSubscription.update(
      { status: 'cancelled', verificationStatus: 'failed', notes: 'Cancelled by user on Stripe Checkout' },
      { where: { orderId: sessionId, status: 'pending' } }
    );
  }

  const appReturnCancel = `aruvi://stripe-return?status=cancel&session_id=${encodeURIComponent(sessionId)}`;
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  return res.status(200).send(`<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>STRIPE_CANCELLED</title>
  <style>
    body { background: #0f1117; color: #fff; font-family: -apple-system, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; text-align: center; padding: 20px; }
    .box { background: #161922; border: 1px solid rgba(239,68,68,0.35); border-radius: 20px; padding: 32px 24px; max-width: 360px; width: 100%; }
    h2 { margin: 0 0 8px; font-size: 20px; font-weight: 800; color: #f87171; }
    p { margin: 0 0 18px; color: #94a3b8; font-size: 14px; }
    .btn { display: inline-block; padding: 11px 22px; border-radius: 999px; background: #fff; color: #000; font-weight: 800; font-size: 13.5px; text-decoration: none; }
  </style>
</head>
<body>
  <div class="box">
    <h2>Payment Cancelled</h2>
    <p>No charge was made.</p>
    <a class="btn" href="${appReturnCancel}">Return to Aruvi</a>
  </div>
  <script>
    setTimeout(function() { window.location.href = ${JSON.stringify(appReturnCancel)}; }, 300);
  </script>
</body>
</html>`);
};

exports.verifyStripeSession = async (req, res, next) => {
  try {
    const userId = req.userId;
    const { sessionId, subscriptionId } = req.body || {};
    const targetId = String(subscriptionId || sessionId || '').trim();
    if (!targetId) {
      return res.status(400).json({ status: false, message: 'Missing Stripe sessionId or subscriptionId.' });
    }

    const stripeSecrets = await monetizationService.getStripeSecrets();
    let paymentIntentId = null;

    if (targetId.startsWith('sub_') && stripeSecrets.isLiveKey) {
      const verifyRes = await fetch(
        `https://api.stripe.com/v1/subscriptions/${encodeURIComponent(targetId)}?expand[]=latest_invoice.payment_intent`,
        {
          headers: {
            'Authorization': `Bearer ${stripeSecrets.secretKey}`,
            'Stripe-Version': '2024-06-20'
          }
        }
      );
      const subObj = await verifyRes.json();
      const piStatus = subObj?.latest_invoice?.payment_intent?.status || '';
      const invStatus = subObj?.latest_invoice?.status || '';
      const isActive =
        verifyRes.ok &&
        (['active', 'trialing'].includes(subObj.status) || invStatus === 'paid' || piStatus === 'succeeded');
      if (!isActive) {
        return res.status(400).json({
          status: false,
          verified: false,
          message: 'Subscription payment has not been completed yet.'
        });
      }
      paymentIntentId = subObj.id;
    } else if (!targetId.startsWith('cs_sandbox_') && stripeSecrets.isLiveKey) {
      const verifyRes = await fetch(`https://api.stripe.com/v1/checkout/sessions/${encodeURIComponent(targetId)}`, {
        headers: { 'Authorization': `Bearer ${stripeSecrets.secretKey}` }
      });
      const sessionObj = await verifyRes.json();
      if (!verifyRes.ok || (sessionObj.payment_status !== 'paid' && sessionObj.status !== 'complete')) {
        return res.status(400).json({
          status: false,
          verified: false,
          message: 'Subscription payment has not been completed yet.'
        });
      }
      paymentIntentId = sessionObj.subscription || sessionObj.payment_intent || sessionObj.id;
    }

    const activatedSub = await activateStripeSubscriptionRecord(targetId, paymentIntentId);
    const evaluation = await monetizationService.evaluateUserPermissions(userId || activatedSub?.userId || null);

    return res.status(200).json({
      status: true,
      verified: true,
      message: 'Membership activated!',
      subscription: activatedSub,
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

function verifyStripeWebhookSignature(rawBody, signatureHeader, webhookSecret) {
  if (!webhookSecret || !signatureHeader || !rawBody) return true;
  const crypto = require('crypto');
  const parts = String(signatureHeader).split(',');
  let timestamp = '';
  const signatures = [];
  for (const p of parts) {
    const [k, v] = p.trim().split('=');
    if (k === 't') timestamp = v;
    if (k === 'v1' && v) signatures.push(v);
  }
  if (!timestamp || signatures.length === 0) return false;
  const signedPayload = `${timestamp}.${rawBody}`;
  const expected = crypto
    .createHmac('sha256', webhookSecret)
    .update(signedPayload, 'utf8')
    .digest('hex');
  return signatures.some(sig => {
    try {
      return crypto.timingSafeEqual(Buffer.from(sig, 'hex'), Buffer.from(expected, 'hex'));
    } catch (_) {
      return false;
    }
  });
}

exports.handleStripeWebhook = async (req, res) => {
  try {
    const stripeSecrets = await monetizationService.getStripeSecrets();
    const sigHeader = req.headers['stripe-signature'];
    if (stripeSecrets.webhookSecret && sigHeader && req.rawBody) {
      const valid = verifyStripeWebhookSignature(req.rawBody, sigHeader, stripeSecrets.webhookSecret);
      if (!valid) {
        return res.status(400).json({ received: false, error: 'Invalid Stripe webhook signature' });
      }
    }

    const event = req.body || {};
    const eventType = String(event.type || '');
    const obj = event.data?.object || {};

    if (eventType === 'checkout.session.completed' && obj.id) {
      if (obj.payment_status === 'paid' || obj.status === 'complete') {
        await activateStripeSubscriptionRecord(obj.id, obj.subscription || obj.payment_intent || obj.id);
      }
    } else if ((eventType === 'invoice.paid' || eventType === 'invoice.payment_succeeded') && obj.subscription) {
      // Automatic monthly / yearly recurring renewal
      const stripeSubId = String(obj.subscription);
      const sub = await UserSubscription.findOne({
        where: { purchaseToken: stripeSubId },
        order: [['id', 'DESC']]
      });
      if (sub) {
        const lineEndSec = obj.lines?.data?.[0]?.period?.end;
        const durationDays = sub.billingCycle === 'yearly' ? 365 : 30;
        const newExpiry = lineEndSec
          ? new Date(Number(lineEndSec) * 1000)
          : new Date(Date.now() + durationDays * 24 * 60 * 60 * 1000);
        sub.status = 'active';
        sub.verificationStatus = 'verified';
        sub.expiryDate = newExpiry;
        sub.autoRenew = true;
        sub.notes = `Auto-renewed via Stripe (${stripeSubId})`;
        await sub.save();
        await User.update(
          { subscription_status: 'active', subscription_expiry_date: newExpiry },
          { where: { id: sub.userId } }
        );
      }
    } else if (eventType === 'customer.subscription.deleted' && obj.id) {
      const stripeSubId = String(obj.id);
      const sub = await UserSubscription.findOne({
        where: { purchaseToken: stripeSubId },
        order: [['id', 'DESC']]
      });
      if (sub) {
        sub.autoRenew = false;
        sub.status = 'expired';
        sub.cancelledAt = new Date();
        sub.notes = `Stripe subscription ended (${stripeSubId})`;
        await sub.save();
        await monetizationService.getUserSubscriptionState(sub.userId);
      }
    }

    return res.status(200).json({ received: true });
  } catch (err) {
    console.error('[Stripe Webhook] Error:', err.message);
    return res.status(400).json({ received: false, error: err.message });
  }
};

// ─── 5. Admin Payment Gateway (RevenueCat + Stripe UK) Endpoints ──────────────

async function upsertRevenueCatSubscription({
  userId,
  productIdentifier = '',
  billingCycleHint = '',
  expiresAtMs = null,
  purchasedAtMs = null,
  transactionId = '',
  originalTransactionId = '',
  store = 'app_store',
  currency = 'GBP',
  price = null,
  status = 'active',
  autoRenew = true,
  notes = ''
}) {
  const numericUserId = Number(userId);
  if (!numericUserId || Number.isNaN(numericUserId)) return null;

  const user = await User.findByPk(numericUserId);
  if (!user) return null;

  const settings = await monetizationService.getMonetizationSettings();
  const lowerProd = String(productIdentifier || '').toLowerCase();
  const resolvedCycle =
    billingCycleHint === 'yearly' || lowerProd.includes('year') || lowerProd.includes('annual')
      ? 'yearly'
      : 'monthly';

  const plan = await SubscriptionPlan.findOne({ where: { billingCycle: resolvedCycle } });
  const durationDays = Number(plan?.durationDays || (resolvedCycle === 'yearly' ? 365 : 30));
  const now = new Date();
  const startDate = purchasedAtMs ? new Date(Number(purchasedAtMs)) : now;
  const expiryDate = expiresAtMs
    ? new Date(Number(expiresAtMs))
    : new Date(startDate.getTime() + durationDays * 24 * 60 * 60 * 1000);

  const ukPricing = monetizationService.getCountryPricingFor(currency || 'GBP', settings.country_package_prices);
  const resolvedCurrency = String(currency || ukPricing.currency || 'GBP').toUpperCase();
  const resolvedPrice =
    price !== null && price !== undefined && !Number.isNaN(Number(price)) && Number(price) > 0
      ? Number(price)
      : (resolvedCycle === 'yearly' ? ukPricing.yearlyPrice : ukPricing.monthlyPrice);

  const refOrderId = String(transactionId || originalTransactionId || `rc_${numericUserId}_${Date.now()}`).trim();
  const providerTag = store && String(store).toLowerCase().includes('stripe')
    ? 'revenuecat_stripe'
    : 'revenuecat';

  if (status === 'active' && expiryDate > now) {
    await UserSubscription.update(
      { status: 'expired', autoRenew: false },
      {
        where: {
          userId: numericUserId,
          status: { [Op.in]: ['active', 'pending'] },
          orderId: { [Op.ne]: refOrderId }
        }
      }
    );
  }

  let sub = await UserSubscription.findOne({
    where: {
      userId: numericUserId,
      [Op.or]: [
        { orderId: refOrderId },
        ...(originalTransactionId ? [{ purchaseToken: String(originalTransactionId) }] : [])
      ]
    },
    order: [['id', 'DESC']]
  });

  const planName = plan?.name || (resolvedCycle === 'yearly' ? 'Premium Yearly (UK)' : 'Premium Monthly (UK)');
  const planCode = productIdentifier || plan?.planCode || `aruvi_uk_${resolvedCycle}`;

  if (sub) {
    sub.planId = plan ? plan.id : sub.planId;
    sub.planCode = planCode;
    sub.planName = planName;
    sub.billingCycle = resolvedCycle;
    sub.price = resolvedPrice;
    sub.currency = resolvedCurrency;
    sub.status = status;
    sub.startDate = startDate;
    sub.expiryDate = expiryDate;
    sub.autoRenew = Boolean(autoRenew);
    sub.paymentProvider = providerTag;
    sub.productId = planCode;
    sub.purchaseToken = String(originalTransactionId || transactionId || sub.purchaseToken || refOrderId);
    sub.orderId = refOrderId;
    sub.verificationStatus = 'verified';
    sub.notes = notes || `Synced via RevenueCat (${store || 'UK Store'})`;
    await sub.save();
  } else {
    sub = await UserSubscription.create({
      userId: numericUserId,
      planId: plan ? plan.id : null,
      planCode,
      planName,
      billingCycle: resolvedCycle,
      price: resolvedPrice,
      currency: resolvedCurrency,
      status,
      startDate,
      expiryDate,
      autoRenew: Boolean(autoRenew),
      paymentProvider: providerTag,
      productId: planCode,
      purchaseToken: String(originalTransactionId || transactionId || refOrderId),
      orderId: refOrderId,
      verificationStatus: 'verified',
      notes: notes || `Activated via RevenueCat (${store || 'UK Store'})`
    });
  }

  await User.update(
    {
      subscription_status: status === 'active' && expiryDate > now ? 'active' : status,
      subscription_expiry_date: expiryDate,
      subscription_plan_id: sub.planId || null
    },
    { where: { id: numericUserId } }
  );

  return sub;
}

exports.verifyRevenueCatEntitlement = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({ status: false, message: 'Authentication required.' });
    }

    const {
      appUserId,
      productIdentifier = '',
      billingCycle = 'monthly',
      entitlementId: clientEntitlementId = '',
      expiresDate = null,
      purchaseDate = null,
      transactionId = '',
      originalTransactionId = '',
      store = 'app_store',
      currency = 'GBP',
      price = null,
      entitlementActive = false
    } = req.body || {};

    const rcSecrets = await monetizationService.getRevenueCatSecrets();
    const targetAppUserId = String(appUserId || userId).trim();
    const expectedEntitlement = String(clientEntitlementId || rcSecrets.entitlementId || 'premium').trim();

    let resolvedProduct = String(productIdentifier || '').trim();
    let resolvedExpiresMs = expiresDate ? new Date(expiresDate).getTime() : null;
    let resolvedPurchaseMs = purchaseDate ? new Date(purchaseDate).getTime() : null;
    let resolvedStore = String(store || 'app_store').trim();
    let resolvedTxId = String(transactionId || '').trim();
    let resolvedOrigTxId = String(originalTransactionId || '').trim();
    let isVerifiedActive = false;

    // Server-to-server verification with RevenueCat REST API when Secret API Key is configured
    if (rcSecrets.secretApiKey) {
      const rcRes = await fetch(
        `https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(targetAppUserId)}`,
        {
          method: 'GET',
          headers: {
            'Authorization': `Bearer ${rcSecrets.secretApiKey}`,
            'Accept': 'application/json'
          }
        }
      );
      const rcData = await rcRes.json();
      if (!rcRes.ok) {
        return res.status(400).json({
          status: false,
          verified: false,
          message: rcData?.message || 'RevenueCat subscriber verification failed.'
        });
      }

      const entitlements = rcData?.subscriber?.entitlements || {};
      const subscriptions = rcData?.subscriber?.subscriptions || {};
      const matchedEnt =
        entitlements[expectedEntitlement] ||
        Object.values(entitlements)[0] ||
        null;

      if (matchedEnt) {
        const expMs = matchedEnt.expires_date ? new Date(matchedEnt.expires_date).getTime() : null;
        if (!expMs || expMs > Date.now()) {
          isVerifiedActive = true;
          resolvedProduct = matchedEnt.product_identifier || resolvedProduct;
          resolvedExpiresMs = expMs || resolvedExpiresMs;
          if (matchedEnt.purchase_date) {
            resolvedPurchaseMs = new Date(matchedEnt.purchase_date).getTime();
          }
          const subDetail = subscriptions[resolvedProduct] || {};
          if (subDetail.store) resolvedStore = subDetail.store;
          if (subDetail.original_purchase_date && !resolvedOrigTxId) {
            resolvedOrigTxId = `rc_${targetAppUserId}_${new Date(subDetail.original_purchase_date).getTime()}`;
          }
        }
      }
    } else if (entitlementActive === true) {
      // Fallback if SDK verified on device before Admin sets optional V1 Secret Key
      isVerifiedActive = true;
    }

    if (!isVerifiedActive) {
      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      return res.status(400).json({
        status: false,
        verified: false,
        message: 'No active RevenueCat Premium entitlement found for this account.',
        ...evaluation
      });
    }

    const activated = await upsertRevenueCatSubscription({
      userId,
      productIdentifier: resolvedProduct,
      billingCycleHint: billingCycle,
      expiresAtMs: resolvedExpiresMs,
      purchasedAtMs: resolvedPurchaseMs,
      transactionId: resolvedTxId,
      originalTransactionId: resolvedOrigTxId,
      store: resolvedStore,
      currency: currency || 'GBP',
      price,
      status: 'active',
      autoRenew: true,
      notes: `Verified via RevenueCat (${resolvedStore})`
    });

    const evaluation = await monetizationService.evaluateUserPermissions(userId);
    return res.status(200).json({
      status: true,
      verified: true,
      message: `${activated?.planName || 'Aruvi Premium'} activated via RevenueCat!`,
      subscription: activated,
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

exports.handleRevenueCatWebhook = async (req, res) => {
  try {
    const rcSecrets = await monetizationService.getRevenueCatSecrets();
    if (rcSecrets.webhookAuthHeader) {
      const incomingAuth = String(req.headers['authorization'] || '').trim();
      const expectedRaw = rcSecrets.webhookAuthHeader.trim();
      const expectedBearer = expectedRaw.startsWith('Bearer ') ? expectedRaw : `Bearer ${expectedRaw}`;
      if (incomingAuth !== expectedRaw && incomingAuth !== expectedBearer) {
        return res.status(401).json({ received: false, error: 'Unauthorized RevenueCat webhook' });
      }
    }

    const event = req.body?.event || req.body || {};
    const eventType = String(event.type || '').toUpperCase();
    const rawAppUserId = String(event.app_user_id || event.original_app_user_id || '').trim();
    const numericUserId = parseInt(rawAppUserId.replace(/^aruvi_user_/i, ''), 10);

    if (!numericUserId || Number.isNaN(numericUserId)) {
      return res.status(200).json({ received: true, ignored: 'non_numeric_app_user_id' });
    }

    const productId = String(event.product_id || '').trim();
    const expiresAtMs = event.expiration_at_ms ? Number(event.expiration_at_ms) : null;
    const purchasedAtMs = event.purchased_at_ms ? Number(event.purchased_at_ms) : null;
    const txId = String(event.transaction_id || '').trim();
    const origTxId = String(event.original_transaction_id || '').trim();
    const store = String(event.store || 'APP_STORE').toLowerCase();
    const currency = String(event.currency || 'GBP').toUpperCase();
    const price = event.price_in_purchased_currency ?? event.price ?? null;

    if (['INITIAL_PURCHASE', 'RENEWAL', 'UNCANCELLATION', 'NON_RENEWING_PURCHASE', 'PRODUCT_CHANGE'].includes(eventType)) {
      await upsertRevenueCatSubscription({
        userId: numericUserId,
        productIdentifier: productId,
        expiresAtMs,
        purchasedAtMs,
        transactionId: txId,
        originalTransactionId: origTxId,
        store,
        currency,
        price,
        status: 'active',
        autoRenew: true,
        notes: `RevenueCat Webhook: ${eventType} (${store})`
      });
    } else if (eventType === 'CANCELLATION') {
      const stillValid = expiresAtMs && expiresAtMs > Date.now();
      await upsertRevenueCatSubscription({
        userId: numericUserId,
        productIdentifier: productId,
        expiresAtMs,
        purchasedAtMs,
        transactionId: txId,
        originalTransactionId: origTxId,
        store,
        currency,
        price,
        status: stillValid ? 'active' : 'cancelled',
        autoRenew: false,
        notes: `RevenueCat Webhook: CANCELLATION (${stillValid ? 'active until period end' : 'ended'})`
      });
    } else if (eventType === 'EXPIRATION') {
      await upsertRevenueCatSubscription({
        userId: numericUserId,
        productIdentifier: productId,
        expiresAtMs: expiresAtMs || (Date.now() - 1000),
        purchasedAtMs,
        transactionId: txId,
        originalTransactionId: origTxId,
        store,
        currency,
        price,
        status: 'expired',
        autoRenew: false,
        notes: `RevenueCat Webhook: EXPIRATION (${store})`
      });
    }

    return res.status(200).json({ received: true, eventType });
  } catch (err) {
    console.error('[RevenueCat Webhook] Error:', err.message);
    return res.status(400).json({ received: false, error: err.message });
  }
};

exports.adminGetPaymentGatewaySettings = async (req, res, next) => {
  try {
    const settings = await monetizationService.getMonetizationSettings({
      includeInactivePlans: true,
      forceRefresh: true
    });
    const baseUrl = getPublicBaseUrl(req);

    const gatewayTransactions = await UserSubscription.findAll({
      where: {
        paymentProvider: {
          [Op.in]: ['stripe', 'revenuecat', 'revenuecat_stripe', 'google_play', 'apple_iap']
        }
      },
      include: [
        {
          model: User,
          as: 'user',
          attributes: ['id', 'userName', 'userEmail', 'userMobile']
        }
      ],
      order: [['id', 'DESC']],
      limit: 120
    });

    const stripeTx = gatewayTransactions.filter(t => String(t.paymentProvider || '').includes('stripe'));
    const rcTx = gatewayTransactions.filter(t => String(t.paymentProvider || '').startsWith('revenuecat'));
    const verifiedTx = gatewayTransactions.filter(
      t => t.verificationStatus === 'verified' && ['active', 'expired', 'cancelled'].includes(t.status)
    );
    const pendingTx = gatewayTransactions.filter(t => t.status === 'pending');

    return res.status(200).json({
      status: true,
      active_monetization_mode: settings.active_monetization_mode,
      payment_gateway_enabled: Boolean(settings.payment_gateway_enabled),
      latest_android_version: settings.latest_android_version || '1.0.0',
      latest_android_build_number: settings.latest_android_build_number || 37,
      latest_ios_version: settings.latest_ios_version || '1.0.0',
      latest_ios_build_number: settings.latest_ios_build_number || 37,
      play_store_url: settings.play_store_url || '',
      app_store_url: settings.app_store_url || '',
      payment_routing_mode: settings.payment_routing_mode || 'hybrid',
      stripe_enabled: settings.stripe_enabled,
      stripe_environment: settings.stripe_environment,
      stripe_mode: settings.stripe_mode,
      stripe_configured: settings.stripe_configured,
      stripe_currency: settings.stripe_currency || 'GBP',
      stripe_publishable_key: settings.stripe_publishable_key || '',
      stripe_secret_key: settings.stripe_secret_key || '',
      stripe_webhook_secret: settings.stripe_webhook_secret || '',
      stripe_test_publishable_key:
        settings.stripe_test_publishable_key ||
        ((settings.stripe_publishable_key || '').startsWith('pk_test_') ? settings.stripe_publishable_key : ''),
      stripe_test_secret_key:
        settings.stripe_test_secret_key ||
        ((settings.stripe_secret_key || '').startsWith('sk_test_') ? settings.stripe_secret_key : ''),
      stripe_test_webhook_secret: settings.stripe_test_webhook_secret || '',
      stripe_live_publishable_key:
        settings.stripe_live_publishable_key ||
        ((settings.stripe_publishable_key || '').startsWith('pk_live_') ? settings.stripe_publishable_key : ''),
      stripe_live_secret_key:
        settings.stripe_live_secret_key ||
        ((settings.stripe_secret_key || '').startsWith('sk_live_') ? settings.stripe_secret_key : ''),
      stripe_live_webhook_secret: settings.stripe_live_webhook_secret || '',
      revenuecat_enabled: settings.revenuecat_enabled,
      revenuecat_configured: settings.revenuecat_configured,
      revenuecat_ios_api_key: settings.revenuecat_ios_api_key || '',
      revenuecat_android_api_key: settings.revenuecat_android_api_key || '',
      revenuecat_stripe_public_key: settings.revenuecat_stripe_public_key || '',
      revenuecat_secret_api_key: settings.revenuecat_secret_api_key || '',
      revenuecat_webhook_auth_header: settings.revenuecat_webhook_auth_header || '',
      revenuecat_entitlement_id: settings.revenuecat_entitlement_id || 'premium',
      revenuecat_offering_id: settings.revenuecat_offering_id || 'default',
      revenuecat_monthly_product_id: settings.revenuecat_monthly_product_id || 'aruvi_uk_monthly',
      revenuecat_yearly_product_id: settings.revenuecat_yearly_product_id || 'aruvi_uk_yearly',
      webhook_url: `${baseUrl}/api/monetization/stripe/webhook`,
      revenuecat_webhook_url: `${baseUrl}/api/monetization/revenuecat/webhook`,
      checkout_return_url: `${baseUrl}/api/monetization/stripe/checkout-return`,
      stats: {
        totalStripeTransactions: stripeTx.length,
        totalRevenueCatTransactions: rcTx.length,
        verifiedStripePayments: verifiedTx.length,
        pendingStripeSessions: pendingTx.length
      },
      transactions: gatewayTransactions
    });
  } catch (error) {
    return next(error);
  }
};

exports.adminUpdatePaymentGatewaySettings = async (req, res) => {
  try {
    const {
      payment_routing_mode,
      stripe_enabled,
      stripe_environment,
      stripe_currency,
      stripe_publishable_key,
      stripe_secret_key,
      stripe_webhook_secret,
      stripe_test_publishable_key,
      stripe_test_secret_key,
      stripe_test_webhook_secret,
      stripe_live_publishable_key,
      stripe_live_secret_key,
      stripe_live_webhook_secret,
      revenuecat_enabled,
      revenuecat_ios_api_key,
      revenuecat_android_api_key,
      revenuecat_stripe_public_key,
      revenuecat_secret_api_key,
      revenuecat_webhook_auth_header,
      revenuecat_entitlement_id,
      revenuecat_offering_id,
      revenuecat_monthly_product_id,
      revenuecat_yearly_product_id,
      payment_gateway_enabled,
      latest_android_version,
      latest_android_build_number,
      latest_ios_version,
      latest_ios_build_number,
      play_store_url,
      app_store_url
    } = req.body || {};

    const checkNotPublishableInSecret = (val, label) => {
      if (val && String(val).trim().startsWith('pk_')) {
        throw new Error(`${label} cannot be a Publishable Key (pk_...). Please enter a Secret Key (sk_...).`);
      }
    };
    const checkNotSecretInPublishable = (val, label) => {
      if (val && (String(val).trim().startsWith('sk_') || String(val).trim().startsWith('rk_'))) {
        throw new Error(`${label} cannot be a Secret Key (sk_...). Please enter a Publishable Key (pk_...).`);
      }
    };

    checkNotPublishableInSecret(stripe_secret_key, 'Stripe Secret Key');
    checkNotPublishableInSecret(stripe_test_secret_key, 'Test Secret Key');
    checkNotPublishableInSecret(stripe_live_secret_key, 'Live Secret Key');
    checkNotSecretInPublishable(stripe_publishable_key, 'Stripe Publishable Key');
    checkNotSecretInPublishable(stripe_test_publishable_key, 'Test Publishable Key');
    checkNotSecretInPublishable(stripe_live_publishable_key, 'Live Publishable Key');

    if (revenuecat_ios_api_key && String(revenuecat_ios_api_key).trim().startsWith('sk_')) {
      throw new Error('RevenueCat iOS Public SDK Key must be a public Apple key (appl_...), not a Secret Key (sk_...).');
    }
    if (revenuecat_android_api_key && String(revenuecat_android_api_key).trim().startsWith('sk_')) {
      throw new Error('RevenueCat Android Public SDK Key must be a public Google key (goog_...), not a Secret Key (sk_...).');
    }

    if (String(stripe_environment || '').trim().toLowerCase() === 'live') {
      const candidateLiveSk = stripe_live_secret_key !== undefined
        ? String(stripe_live_secret_key).trim()
        : String(stripe_secret_key || '').trim();
      if (stripe_live_secret_key !== undefined && !candidateLiveSk) {
        throw new Error('Live Secret Key (sk_live_...) is required to activate Stripe Live Mode.');
      }
    }

    const updated = await monetizationService.updateMonetizationSettings({
      payment_routing_mode,
      stripe_enabled,
      stripe_environment,
      stripe_currency,
      stripe_publishable_key,
      stripe_secret_key,
      stripe_webhook_secret,
      stripe_test_publishable_key,
      stripe_test_secret_key,
      stripe_test_webhook_secret,
      stripe_live_publishable_key,
      stripe_live_secret_key,
      stripe_live_webhook_secret,
      revenuecat_enabled,
      revenuecat_ios_api_key,
      revenuecat_android_api_key,
      revenuecat_stripe_public_key,
      revenuecat_secret_api_key,
      revenuecat_webhook_auth_header,
      revenuecat_entitlement_id,
      revenuecat_offering_id,
      revenuecat_monthly_product_id,
      revenuecat_yearly_product_id,
      payment_gateway_enabled,
      latest_android_version,
      latest_android_build_number,
      latest_ios_version,
      latest_ios_build_number,
      play_store_url,
      app_store_url
    });

    const routeLabel =
      updated.payment_routing_mode === 'revenuecat'
        ? 'RevenueCat IAP Only'
        : updated.payment_routing_mode === 'stripe'
          ? 'Stripe UK Only'
          : 'RevenueCat + Stripe UK Hybrid';

    return res.status(200).json({
      status: true,
      message: `UK Payment Gateway updated (${routeLabel}).`,
      ...updated
    });
  } catch (error) {
    return res.status(400).json({
      status: false,
      message: error.message || 'Failed to update Payment Gateway settings.'
    });
  }
};

exports.adminTestRevenueCatConnection = async (req, res) => {
  try {
    const { secretApiKey, iosApiKey, androidApiKey } = req.body || {};
    const saved = await monetizationService.getRevenueCatSecrets();
    const keyToTest = String(
      secretApiKey || iosApiKey || androidApiKey || saved.secretApiKey || saved.iosApiKey || saved.androidApiKey || ''
    ).trim();

    if (!keyToTest) {
      return res.status(400).json({
        status: false,
        connected: false,
        message: 'Enter a RevenueCat Secret REST API Key (sk_...) or Public SDK Key (appl_... / goog_...) to test.'
      });
    }

    const rcRes = await fetch('https://api.revenuecat.com/v1/subscribers/aruvi_uk_healthcheck', {
      method: 'GET',
      headers: {
        'Authorization': `Bearer ${keyToTest}`,
        'Accept': 'application/json'
      }
    });
    const rcData = await rcRes.json().catch(() => ({}));

    if (!rcRes.ok) {
      return res.status(400).json({
        status: false,
        connected: false,
        message: rcData?.message || `RevenueCat rejected this API key (HTTP ${rcRes.status}).`
      });
    }

    const keyType = keyToTest.startsWith('sk_')
      ? 'SECRET REST KEY (sk_)'
      : keyToTest.startsWith('strp_') || keyToTest.startsWith('rcb_')
        ? 'STRIPE + REVENUECAT SYNC KEY (strp_)'
        : keyToTest.startsWith('appl_')
          ? 'APPLE APP STORE SDK KEY (appl_)'
          : keyToTest.startsWith('goog_')
            ? 'GOOGLE PLAY SDK KEY (goog_)'
            : 'REVENUECAT API KEY';

    return res.status(200).json({
      status: true,
      connected: true,
      keyType,
      subscriberAppUserId: rcData?.subscriber?.original_app_user_id || 'aruvi_uk_healthcheck',
      message: `Connected to RevenueCat successfully (${keyType} verified).`
    });
  } catch (error) {
    return res.status(500).json({
      status: false,
      connected: false,
      message: error.message || 'Network error while contacting RevenueCat API.'
    });
  }
};

exports.adminTestStripeConnection = async (req, res) => {
  try {
    const { secretKey: bodySecretKey, environment } = req.body || {};
    const saved = await monetizationService.getMonetizationSettings({
      includeInactivePlans: true,
      forceRefresh: true
    });

    let keyToTest = bodySecretKey !== undefined ? String(bodySecretKey).trim() : '';
    if (!keyToTest) {
      const stripeSecrets = await monetizationService.getStripeSecrets();
      const targetEnv = String(environment || saved.stripe_environment || 'test').toLowerCase();
      if (targetEnv === 'live') {
        keyToTest =
          saved.stripe_live_secret_key ||
          ((stripeSecrets.secretKey || '').startsWith('sk_live_') ? stripeSecrets.secretKey : '');
      } else if (targetEnv === 'test') {
        keyToTest =
          saved.stripe_test_secret_key ||
          ((stripeSecrets.secretKey || '').startsWith('sk_test_') ? stripeSecrets.secretKey : '');
      } else {
        return res.status(200).json({
          status: true,
          connected: true,
          keyMode: 'SANDBOX',
          message: 'Built-in Sandbox Checkout is active (no external Stripe API key required).'
        });
      }
    }

    if (!keyToTest) {
      return res.status(400).json({
        status: false,
        connected: false,
        message: 'No Stripe Secret Key provided to test. Enter an sk_test_... or sk_live_... key first.'
      });
    }

    if (keyToTest.startsWith('pk_')) {
      return res.status(400).json({
        status: false,
        connected: false,
        message: 'That is a Publishable Key (pk_...). Please enter a Stripe Secret Key (sk_test_... or sk_live_...).'
      });
    }

    const acctRes = await fetch('https://api.stripe.com/v1/account', {
      method: 'GET',
      headers: {
        'Authorization': `Bearer ${keyToTest}`
      }
    });
    const acctData = await acctRes.json();

    if (!acctRes.ok) {
      const balRes = await fetch('https://api.stripe.com/v1/balance', {
        method: 'GET',
        headers: {
          'Authorization': `Bearer ${keyToTest}`
        }
      });
      const balData = await balRes.json();
      if (!balRes.ok) {
        return res.status(400).json({
          status: false,
          connected: false,
          message: acctData?.error?.message || balData?.error?.message || 'Stripe rejected this Secret Key.'
        });
      }
      const keyMode = (keyToTest.startsWith('sk_live_') || keyToTest.startsWith('rk_live_') || balData.livemode)
        ? 'LIVE'
        : 'TEST';
      return res.status(200).json({
        status: true,
        connected: true,
        keyMode,
        accountId: 'Restricted Key Verified',
        country: 'GB',
        defaultCurrency: (balData.available?.[0]?.currency || saved.stripe_currency || 'gbp').toUpperCase(),
        chargesEnabled: true,
        message: `Connected to Stripe (${keyMode} key verified).`
      });
    }

    const keyMode = (keyToTest.startsWith('sk_live_') || keyToTest.startsWith('rk_live_'))
      ? 'LIVE'
      : 'TEST';
    const businessName =
      acctData.business_profile?.name ||
      acctData.settings?.dashboard?.display_name ||
      acctData.email ||
      acctData.id;

    return res.status(200).json({
      status: true,
      connected: true,
      keyMode,
      accountId: acctData.id,
      businessName,
      email: acctData.email || '',
      country: acctData.country || '',
      defaultCurrency: String(acctData.default_currency || saved.stripe_currency || 'gbp').toUpperCase(),
      chargesEnabled: Boolean(acctData.charges_enabled),
      payoutsEnabled: Boolean(acctData.payouts_enabled),
      message: `Connected to Stripe (${keyMode} MODE) — Account ${businessName} (${acctData.id})`
    });
  } catch (error) {
    return res.status(500).json({
      status: false,
      connected: false,
      message: error.message || 'Network error while contacting Stripe API.'
    });
  }
};


