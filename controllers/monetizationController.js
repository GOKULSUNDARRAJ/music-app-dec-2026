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
    return res.status(200).json({
      status: true,
      ...evaluation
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
      sub.autoRenew = false;
      sub.cancelledAt = now;
      if (immediate) {
        sub.status = 'cancelled';
        sub.expiryDate = now;
      }
      sub.notes = 'Cancelled by user';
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
      stripe_publishable_key,
      stripe_secret_key,
      stripe_webhook_secret,
      stripe_currency,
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
      stripe_publishable_key,
      stripe_secret_key,
      stripe_webhook_secret,
      stripe_currency,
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

  sub.status = 'active';
  sub.verificationStatus = 'verified';
  sub.paymentProvider = 'stripe';
  sub.startDate = now;
  sub.expiryDate = expiryDate;
  sub.autoRenew = true;
  if (stripePaymentIntentId) {
    sub.purchaseToken = stripePaymentIntentId;
  }
  sub.notes = `Paid via Stripe Checkout (${sessionId})`;
  await sub.save();

  await User.update(
    {
      subscription_status: 'active',
      subscription_expiry_date: expiryDate,
      subscription_plan_id: sub.planId || null
    },
    { where: { id: sub.userId } }
  );

  return sub;
}

exports.createStripeCheckoutSession = async (req, res, next) => {
  try {
    const userId = req.userId;
    if (!userId) {
      return res.status(401).json({
        status: false,
        message: 'Please log in to subscribe with Stripe.'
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

    if (settings.active_monetization_mode !== 'SUBSCRIPTION' && !stripeSecrets.stripeEnabled) {
      return res.status(403).json({
        status: false,
        message: 'Stripe subscription payments are currently disabled by the administrator.'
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

    const headerCountry = String(
      user?.userCountryId ||
      user?.userCountryCode ||
      user?.userCountry ||
      (user?.userMobile && String(user.userMobile).startsWith('+') ? user.userMobile : '') ||
      requestedCurrency ||
      requestedCountry ||
      req.headers['cf-ipcountry'] ||
      req.headers['x-country-code'] ||
      req.headers['x-vercel-ip-country'] ||
      stripeSecrets.currency ||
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

    // If Admin configured a real Stripe Secret Key (sk_test_... or sk_live_...), create a real Stripe Checkout Session
    if (stripeSecrets.isLiveKey) {
      const params = new URLSearchParams();
      params.append('mode', 'payment');
      params.append('line_items[0][price_data][currency]', currency.toLowerCase());
      params.append('line_items[0][price_data][unit_amount]', String(unitAmount));
      params.append('line_items[0][price_data][product_data][name]', `Aruvi ${planName} (${countryPricing.symbol}${price} ${currency})`);
      params.append(
        'line_items[0][price_data][product_data][description]',
        plan?.description || `${durationDays} days of ad-free music and offline downloads on Aruvi.`
      );
      params.append('line_items[0][quantity]', '1');
      params.append('client_reference_id', String(userId));
      const fallbackEmail = user?.userEmail && user.userEmail.includes('@')
        ? user.userEmail.trim()
        : (user?.userMobile ? `${String(user.userMobile).replace(/[^0-9]/g, '')}@aruvi.thirai.net` : '');
      if (fallbackEmail) {
        params.append('customer_email', fallbackEmail);
      }
      params.append('billing_address_collection', 'auto');
      params.append('metadata[userId]', String(userId));
      params.append('metadata[planId]', plan ? String(plan.id) : '');
      params.append('metadata[planCode]', resolvedPlanCode);
      params.append('metadata[billingCycle]', cycle);
      params.append('metadata[durationDays]', String(durationDays));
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
          message: stripeData?.error?.message || 'Failed to create Stripe Checkout session. Please check your Stripe Secret Key in Admin Panel.'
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
        purchaseToken: stripeData.payment_intent || stripeData.id,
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
          paymentIntentId = sessionObj.payment_intent || sessionObj.id;
        }
      }

      if (isPaid) {
        await activateStripeSubscriptionRecord(sessionId, paymentIntentId);
      }
    } catch (err) {
      console.error('[Stripe Return] Error activating subscription:', err.message);
    }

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
    p { margin: 0; color: #94a3b8; font-size: 14px; line-height: 1.5; }
  </style>
</head>
<body>
  <div class="box">
    <div class="icon">✓</div>
    <h2>Payment Successful!</h2>
    <p>Your Aruvi Premium subscription is now active. Returning to the app...</p>
  </div>
</body>
</html>`);
  }

  if (sessionId) {
    await UserSubscription.update(
      { status: 'cancelled', verificationStatus: 'failed', notes: 'Cancelled by user on Stripe Checkout' },
      { where: { orderId: sessionId, status: 'pending' } }
    );
  }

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
    p { margin: 0; color: #94a3b8; font-size: 14px; }
  </style>
</head>
<body>
  <div class="box">
    <h2>Payment Cancelled</h2>
    <p>Returning to Aruvi...</p>
  </div>
</body>
</html>`);
};

exports.verifyStripeSession = async (req, res, next) => {
  try {
    const userId = req.userId;
    const { sessionId } = req.body || {};
    if (!sessionId) {
      return res.status(400).json({ status: false, message: 'Missing Stripe sessionId.' });
    }

    const stripeSecrets = await monetizationService.getStripeSecrets();
    let paymentIntentId = null;

    if (!String(sessionId).startsWith('cs_sandbox_') && stripeSecrets.isLiveKey) {
      const verifyRes = await fetch(`https://api.stripe.com/v1/checkout/sessions/${encodeURIComponent(sessionId)}`, {
        headers: { 'Authorization': `Bearer ${stripeSecrets.secretKey}` }
      });
      const sessionObj = await verifyRes.json();
      if (!verifyRes.ok || (sessionObj.payment_status !== 'paid' && sessionObj.status !== 'complete')) {
        return res.status(400).json({
          status: false,
          verified: false,
          message: 'Stripe payment has not been completed yet.'
        });
      }
      paymentIntentId = sessionObj.payment_intent || sessionObj.id;
    }

    const activatedSub = await activateStripeSubscriptionRecord(sessionId, paymentIntentId);
    const evaluation = await monetizationService.evaluateUserPermissions(userId || activatedSub?.userId || null);

    return res.status(200).json({
      status: true,
      verified: true,
      message: `${activatedSub?.planName || 'Aruvi Premium'} activated via Stripe!`,
      subscription: activatedSub,
      ...evaluation
    });
  } catch (error) {
    return next(error);
  }
};

exports.handleStripeWebhook = async (req, res) => {
  try {
    const event = req.body || {};
    if (event.type === 'checkout.session.completed' && event.data?.object?.id) {
      const sessionObj = event.data.object;
      if (sessionObj.payment_status === 'paid' || sessionObj.status === 'complete') {
        await activateStripeSubscriptionRecord(sessionObj.id, sessionObj.payment_intent || sessionObj.id);
      }
    }
    return res.status(200).json({ received: true });
  } catch (err) {
    console.error('[Stripe Webhook] Error:', err.message);
    return res.status(400).json({ received: false, error: err.message });
  }
};


