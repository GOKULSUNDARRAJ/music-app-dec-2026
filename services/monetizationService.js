const { Op } = require('sequelize');
const { AppSetting, SubscriptionPlan, UserSubscription, User } = require('../models');

const MODE_ADVERTISEMENT = 'ADVERTISEMENT';
const MODE_SUBSCRIPTION = 'SUBSCRIPTION';
const MODE_FREE = 'FREE';

let _cachedSettings = null;
let _cacheTimestamp = 0;
const CACHE_TTL_MS = 5000;

let _cachedGbpRates = null;
let _cachedGbpRatesTimestamp = 0;
const GBP_RATES_TTL_MS = 6 * 60 * 60 * 1000; // 6 hours

const SUPPORTED_COUNTRIES = [
  { countryCode: 'GB', countryName: 'United Kingdom', dialCode: '+44', flag: '🇬🇧', currency: 'GBP', symbol: '£', defaultMonthlyPrice: 2, defaultYearlyPrice: 10, defaultRate: 1.0, zeroDecimal: false },
  { countryCode: 'IN', countryName: 'India', dialCode: '+91', flag: '🇮🇳', currency: 'INR', symbol: '₹', defaultMonthlyPrice: 50, defaultYearlyPrice: 1000, defaultRate: 108.5, zeroDecimal: false, roundWhole: true },
  { countryCode: 'US', countryName: 'United States', dialCode: '+1', flag: '🇺🇸', currency: 'USD', symbol: '$', defaultMonthlyPrice: 3, defaultYearlyPrice: 15, defaultRate: 1.27, zeroDecimal: false },
  { countryCode: 'EU', countryName: 'Europe (Eurozone)', dialCode: '+49', flag: '🇪🇺', currency: 'EUR', symbol: '€', defaultMonthlyPrice: 2.5, defaultYearlyPrice: 12, defaultRate: 1.19, zeroDecimal: false },
  { countryCode: 'CA', countryName: 'Canada', dialCode: '+1', flag: '🇨🇦', currency: 'CAD', symbol: 'CA$', defaultMonthlyPrice: 4, defaultYearlyPrice: 20, defaultRate: 1.78, zeroDecimal: false },
  { countryCode: 'AU', countryName: 'Australia', dialCode: '+61', flag: '🇦🇺', currency: 'AUD', symbol: 'A$', defaultMonthlyPrice: 4, defaultYearlyPrice: 20, defaultRate: 1.95, zeroDecimal: false },
  { countryCode: 'SG', countryName: 'Singapore', dialCode: '+65', flag: '🇸🇬', currency: 'SGD', symbol: 'S$', defaultMonthlyPrice: 3.5, defaultYearlyPrice: 18, defaultRate: 1.71, zeroDecimal: false },
  { countryCode: 'MY', countryName: 'Malaysia', dialCode: '+60', flag: '🇲🇾', currency: 'MYR', symbol: 'RM ', defaultMonthlyPrice: 10, defaultYearlyPrice: 50, defaultRate: 5.68, zeroDecimal: false },
  { countryCode: 'AE', countryName: 'UAE', dialCode: '+971', flag: '🇦🇪', currency: 'AED', symbol: 'AED ', defaultMonthlyPrice: 10, defaultYearlyPrice: 50, defaultRate: 4.67, zeroDecimal: false },
  { countryCode: 'LK', countryName: 'Sri Lanka', dialCode: '+94', flag: '🇱🇰', currency: 'LKR', symbol: 'Rs ', defaultMonthlyPrice: 500, defaultYearlyPrice: 5000, defaultRate: 372.0, zeroDecimal: false, roundWhole: true },
  { countryCode: 'CH', countryName: 'Switzerland', dialCode: '+41', flag: '🇨🇭', currency: 'CHF', symbol: 'CHF ', defaultMonthlyPrice: 2.5, defaultYearlyPrice: 12, defaultRate: 1.12, zeroDecimal: false },
  { countryCode: 'SA', countryName: 'Saudi Arabia', dialCode: '+966', flag: '🇸🇦', currency: 'SAR', symbol: 'SAR ', defaultMonthlyPrice: 10, defaultYearlyPrice: 50, defaultRate: 4.76, zeroDecimal: false },
  { countryCode: 'QA', countryName: 'Qatar', dialCode: '+974', flag: '🇶🇦', currency: 'QAR', symbol: 'QAR ', defaultMonthlyPrice: 10, defaultYearlyPrice: 50, defaultRate: 4.62, zeroDecimal: false },
  { countryCode: 'NZ', countryName: 'New Zealand', dialCode: '+64', flag: '🇳🇿', currency: 'NZD', symbol: 'NZ$', defaultMonthlyPrice: 4.5, defaultYearlyPrice: 22, defaultRate: 2.14, zeroDecimal: false },
  { countryCode: 'ZA', countryName: 'South Africa', dialCode: '+27', flag: '🇿🇦', currency: 'ZAR', symbol: 'R ', defaultMonthlyPrice: 45, defaultYearlyPrice: 220, defaultRate: 23.1, zeroDecimal: false },
  { countryCode: 'JP', countryName: 'Japan', dialCode: '+81', flag: '🇯🇵', currency: 'JPY', symbol: '¥', defaultMonthlyPrice: 400, defaultYearlyPrice: 2000, defaultRate: 196.0, zeroDecimal: true, roundWhole: true }
];

const EURO_COUNTRY_CODES = new Set(['EU', 'DE', 'FR', 'IT', 'ES', 'NL', 'BE', 'AT', 'IE', 'PT', 'FI', 'GR', 'LU', 'CY', 'MT', 'SK', 'SI', 'EE', 'LV', 'LT']);

const DIAL_CODE_TO_COUNTRY = {
  '+44': 'GB',
  '+91': 'IN',
  '+1': 'US',
  '+61': 'AU',
  '+65': 'SG',
  '+60': 'MY',
  '+971': 'AE',
  '+94': 'LK',
  '+49': 'EU',
  '+33': 'EU',
  '+39': 'EU',
  '+34': 'EU',
  '+31': 'EU',
  '+353': 'EU',
  '+41': 'CH',
  '+966': 'SA',
  '+974': 'QA',
  '+64': 'NZ',
  '+27': 'ZA',
  '+81': 'JP'
};

function getCurrencyMeta(codeOrCountry = 'GBP') {
  const clean = String(codeOrCountry || 'GBP').trim().toUpperCase();
  if (!clean) return SUPPORTED_COUNTRIES[0];
  if (DIAL_CODE_TO_COUNTRY[clean]) {
    const mapped = DIAL_CODE_TO_COUNTRY[clean];
    if (EURO_COUNTRY_CODES.has(mapped)) return SUPPORTED_COUNTRIES.find(c => c.currency === 'EUR');
    return SUPPORTED_COUNTRIES.find(c => c.countryCode === mapped) || SUPPORTED_COUNTRIES[0];
  }
  if (clean.startsWith('+')) {
    for (const [dial, iso] of Object.entries(DIAL_CODE_TO_COUNTRY)) {
      if (clean.startsWith(dial)) {
        if (EURO_COUNTRY_CODES.has(iso)) return SUPPORTED_COUNTRIES.find(c => c.currency === 'EUR');
        return SUPPORTED_COUNTRIES.find(c => c.countryCode === iso) || SUPPORTED_COUNTRIES[0];
      }
    }
  }
  if (EURO_COUNTRY_CODES.has(clean)) {
    return SUPPORTED_COUNTRIES.find(c => c.currency === 'EUR');
  }
  const byCurrency = SUPPORTED_COUNTRIES.find(c => c.currency === clean);
  if (byCurrency) return byCurrency;
  const byCountry = SUPPORTED_COUNTRIES.find(c => c.countryCode === clean);
  if (byCountry) return byCountry;
  const byName = SUPPORTED_COUNTRIES.find(c => c.countryName.toUpperCase() === clean);
  if (byName) return byName;
  if (clean === 'UK' || clean.includes('BRITAIN') || clean.includes('ENGLAND')) return SUPPORTED_COUNTRIES[0];
  if (clean.includes('INDIA')) return SUPPORTED_COUNTRIES.find(c => c.countryCode === 'IN');
  return SUPPORTED_COUNTRIES[0];
}

async function getExchangeRatesFromGbp() {
  const now = Date.now();
  if (_cachedGbpRates && (now - _cachedGbpRatesTimestamp) < GBP_RATES_TTL_MS) {
    return _cachedGbpRates;
  }

  const fallback = {};
  for (const item of SUPPORTED_COUNTRIES) {
    fallback[item.currency] = item.defaultRate;
  }

  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 2500);
    const res = await fetch('https://open.er-api.com/v6/latest/GBP', { signal: controller.signal });
    clearTimeout(timer);
    if (res.ok) {
      const data = await res.json();
      if (data && data.rates && typeof data.rates === 'object') {
        const merged = { ...fallback };
        for (const item of SUPPORTED_COUNTRIES) {
          const liveRate = Number(data.rates[item.currency]);
          if (liveRate > 0) {
            merged[item.currency] = liveRate;
          }
        }
        merged.GBP = 1.0;
        _cachedGbpRates = merged;
        _cachedGbpRatesTimestamp = now;
        return merged;
      }
    }
  } catch (_) {
    // Use reliable built-in fallback rates if live rate fetch times out
  }

  _cachedGbpRates = fallback;
  _cachedGbpRatesTimestamp = now;
  return fallback;
}

function convertGbpAmount(gbpAmount, targetCurrency = 'GBP', rates = null) {
  const base = Number(gbpAmount || 0);
  const meta = getCurrencyMeta(targetCurrency);
  const curr = meta.currency;
  if (curr === 'GBP') {
    return Math.round(base * 100) / 100;
  }
  const rate = (rates && Number(rates[curr]) > 0) ? Number(rates[curr]) : meta.defaultRate;
  const raw = base * rate;
  if (meta.roundWhole) {
    return Math.max(1, Math.round(raw));
  }
  return Math.max(0.5, Math.round(raw * 100) / 100);
}

function formatCurrencyAmount(amount, currencyCode = 'GBP') {
  const meta = getCurrencyMeta(currencyCode);
  const num = Number(amount || 0);
  if (meta.roundWhole || Number.isInteger(num)) {
    return `${meta.symbol}${Math.round(num)}`;
  }
  return `${meta.symbol}${num.toFixed(2)}`;
}

function getDefaultCountryPricesMap() {
  const map = {};
  for (const item of SUPPORTED_COUNTRIES) {
    map[item.countryCode] = {
      monthlyPrice: item.defaultMonthlyPrice,
      yearlyPrice: item.defaultYearlyPrice
    };
  }
  return map;
}

function normalizeCountryPricesMap(rawInput, { useDefaultsWhenEmpty = true } = {}) {
  const defaults = getDefaultCountryPricesMap();
  if (!rawInput) return useDefaultsWhenEmpty ? defaults : {};

  let parsed = rawInput;
  if (typeof rawInput === 'string') {
    try {
      parsed = JSON.parse(rawInput);
    } catch (_) {
      return useDefaultsWhenEmpty ? defaults : {};
    }
  }

  const byCode = {};
  for (const c of SUPPORTED_COUNTRIES) {
    byCode[c.countryCode] = c;
  }

  const result = {};
  if (Array.isArray(parsed)) {
    for (const row of parsed) {
      if (!row || !row.countryCode) continue;
      const code = String(row.countryCode).trim().toUpperCase();
      const baseMeta = byCode[code] || {};
      const m = Number(row.monthlyPrice);
      const y = Number(row.yearlyPrice);
      result[code] = {
        countryCode: code,
        countryName: row.countryName || baseMeta.countryName || code,
        dialCode: row.dialCode || baseMeta.dialCode || '',
        flag: row.flag || baseMeta.flag || '🌐',
        currency: (row.currency || baseMeta.currency || 'GBP').toUpperCase(),
        symbol: row.symbol || baseMeta.symbol || '£',
        monthlyPrice: (!Number.isNaN(m) && m > 0) ? m : (baseMeta.defaultMonthlyPrice || 2),
        yearlyPrice: (!Number.isNaN(y) && y > 0) ? y : (baseMeta.defaultYearlyPrice || 10)
      };
    }
    return Object.keys(result).length > 0 ? result : (useDefaultsWhenEmpty ? defaults : {});
  }

  if (parsed && typeof parsed === 'object') {
    for (const [key, val] of Object.entries(parsed)) {
      const code = String(key).trim().toUpperCase();
      if (!val || typeof val !== 'object') continue;
      const baseMeta = byCode[code] || {};
      const m = Number(val.monthlyPrice);
      const y = Number(val.yearlyPrice);
      result[code] = {
        countryCode: code,
        countryName: val.countryName || baseMeta.countryName || code,
        dialCode: val.dialCode || baseMeta.dialCode || '',
        flag: val.flag || baseMeta.flag || '🌐',
        currency: (val.currency || baseMeta.currency || 'GBP').toUpperCase(),
        symbol: val.symbol || baseMeta.symbol || '£',
        monthlyPrice: (!Number.isNaN(m) && m > 0) ? m : (baseMeta.defaultMonthlyPrice || 2),
        yearlyPrice: (!Number.isNaN(y) && y > 0) ? y : (baseMeta.defaultYearlyPrice || 10)
      };
    }
    return Object.keys(result).length > 0 ? result : (useDefaultsWhenEmpty ? defaults : {});
  }

  return useDefaultsWhenEmpty ? defaults : {};
}

function getCountryPricingFor(codeOrCountry = 'GB', countryPricesMap = null) {
  const meta = getCurrencyMeta(codeOrCountry);
  const map = normalizeCountryPricesMap(countryPricesMap);
  const rawUpper = String(codeOrCountry || '').trim().toUpperCase();
  const customDirect = map[rawUpper] || Object.values(map).find(
    c => c.dialCode === rawUpper || c.currency === rawUpper || (c.countryName && c.countryName.toUpperCase() === rawUpper)
  );
  const entry = customDirect || map[meta.countryCode] || {
    monthlyPrice: meta.defaultMonthlyPrice,
    yearlyPrice: meta.defaultYearlyPrice
  };
  const resolvedCurrency = entry.currency || meta.currency;
  const resolvedSymbol = entry.symbol || meta.symbol;
  const monthlyPrice = Number(entry.monthlyPrice) > 0 ? Number(entry.monthlyPrice) : meta.defaultMonthlyPrice;
  const yearlyPrice = Number(entry.yearlyPrice) > 0 ? Number(entry.yearlyPrice) : meta.defaultYearlyPrice;

  return {
    countryCode: entry.countryCode || meta.countryCode,
    countryName: entry.countryName || meta.countryName,
    dialCode: entry.dialCode || meta.dialCode,
    flag: entry.flag || meta.flag,
    currency: resolvedCurrency,
    symbol: resolvedSymbol,
    zeroDecimal: Boolean(meta.zeroDecimal || resolvedCurrency === 'JPY'),
    monthlyPrice,
    yearlyPrice,
    formattedMonthly: `${resolvedSymbol}${monthlyPrice}`,
    formattedYearly: `${resolvedSymbol}${yearlyPrice}`
  };
}

function buildCountryPriceMatrix(monthlyGbp, yearlyGbp, rates = null, countryPricesMap = null) {
  const map = normalizeCountryPricesMap(countryPricesMap);
  const byCode = {};
  for (const c of SUPPORTED_COUNTRIES) {
    byCode[c.countryCode] = c;
  }
  return Object.entries(map).map(([code, entry]) => {
    const base = byCode[code] || {};
    const currency = entry.currency || base.currency || 'GBP';
    const symbol = entry.symbol || base.symbol || '£';
    const monthlyPrice = Number(entry.monthlyPrice) > 0 ? Number(entry.monthlyPrice) : (base.defaultMonthlyPrice || 2);
    const yearlyPrice = Number(entry.yearlyPrice) > 0 ? Number(entry.yearlyPrice) : (base.defaultYearlyPrice || 10);
    return {
      countryCode: code,
      countryName: entry.countryName || base.countryName || code,
      dialCode: entry.dialCode || base.dialCode || '',
      flag: entry.flag || base.flag || '🌐',
      currency,
      symbol,
      monthlyPrice,
      yearlyPrice,
      formattedMonthly: `${symbol}${monthlyPrice}`,
      formattedYearly: `${symbol}${yearlyPrice}`
    };
  });
}

function invalidateMonetizationCache() {
  _cachedSettings = null;
  _cacheTimestamp = 0;
}

async function getSettingValue(key, defaultValue) {
  try {
    const row = await AppSetting.findOne({ where: { key } });
    if (!row || row.value === null || row.value === undefined) return defaultValue;
    return row.value;
  } catch (_) {
    return defaultValue;
  }
}

async function setSettingValue(key, value) {
  const strVal = String(value);
  const existing = await AppSetting.findOne({ where: { key } });
  if (existing) {
    existing.value = strVal;
    await existing.save();
  } else {
    await AppSetting.create({ key, value: strVal });
  }
}

async function ensureMonetizationInitialized() {
  try {
    await SubscriptionPlan.sync({ alter: true });
    await UserSubscription.sync({ alter: true });

    const existingMode = await AppSetting.findOne({ where: { key: 'active_monetization_mode' } });
    if (!existingMode) {
      await AppSetting.create({ key: 'active_monetization_mode', value: MODE_ADVERTISEMENT });
    }

    const existingAds = await AppSetting.findOne({ where: { key: 'advertisements_enabled' } });
    if (!existingAds) {
      const legacyAds = await AppSetting.findOne({ where: { key: 'google_ads_enabled' } });
      await AppSetting.create({
        key: 'advertisements_enabled',
        value: legacyAds ? String(legacyAds.value) : 'true'
      });
    }

    const existingSubEnabled = await AppSetting.findOne({ where: { key: 'subscription_enabled' } });
    if (!existingSubEnabled) {
      await AppSetting.create({ key: 'subscription_enabled', value: 'true' });
    }

    const existingPrice = await AppSetting.findOne({ where: { key: 'subscription_price' } });
    if (!existingPrice) {
      await AppSetting.create({ key: 'subscription_price', value: '2' });
    } else if (existingPrice.value === '99') {
      existingPrice.value = '2';
      await existingPrice.save();
    }

    const existingYearlyPrice = await AppSetting.findOne({ where: { key: 'yearly_subscription_price' } });
    if (!existingYearlyPrice) {
      await AppSetting.create({ key: 'yearly_subscription_price', value: '10' });
    }

    const existingCountryPrices = await AppSetting.findOne({ where: { key: 'country_package_prices' } });
    if (!existingCountryPrices) {
      await AppSetting.create({
        key: 'country_package_prices',
        value: JSON.stringify(getDefaultCountryPricesMap())
      });
    }

    const existingSupportPhone = await AppSetting.findOne({ where: { key: 'support_phone' } });
    if (!existingSupportPhone) {
      await AppSetting.create({ key: 'support_phone', value: '+91 98765 43210' });
    }

    const existingSupportEmail = await AppSetting.findOne({ where: { key: 'support_email' } });
    if (!existingSupportEmail) {
      await AppSetting.create({ key: 'support_email', value: 'support@aruvi.thirai.net' });
    }

    const existingSupportWhatsapp = await AppSetting.findOne({ where: { key: 'support_whatsapp' } });
    if (!existingSupportWhatsapp) {
      await AppSetting.create({ key: 'support_whatsapp', value: '+919876543210' });
    }

    const existingSupportMsg = await AppSetting.findOne({ where: { key: 'support_message' } });
    if (!existingSupportMsg) {
      await AppSetting.create({
        key: 'support_message',
        value: 'Contact our Support Team or send an activation request below. Once verified, Admin will enable your Premium subscription immediately.'
      });
    }

    const existingFreeTrialEnabled = await AppSetting.findOne({ where: { key: 'free_trial_enabled' } });
    if (!existingFreeTrialEnabled) {
      await AppSetting.create({ key: 'free_trial_enabled', value: 'true' });
    }

    const existingFreeTrialDays = await AppSetting.findOne({ where: { key: 'free_trial_days' } });
    if (!existingFreeTrialDays) {
      await AppSetting.create({ key: 'free_trial_days', value: '90' });
    } else if (existingFreeTrialDays.value === '30') {
      existingFreeTrialDays.value = '90';
      await existingFreeTrialDays.save();
    }

    // Upgrade any legacy 1-Month (30-day) Free Trial records to 3-Month (90-day) Free Trial from their original startDate
    const legacyTrialSubs = await UserSubscription.findAll({
      where: {
        [Op.or]: [
          { planCode: 'aruvi_free_trial_1m' },
          { paymentProvider: 'free_trial', planName: '1-Month Free Trial' }
        ]
      }
    });
    const nowInit = new Date();
    for (const sub of legacyTrialSubs) {
      const baseStart = sub.startDate ? new Date(sub.startDate) : nowInit;
      const newExpiry = new Date(baseStart.getTime() + 90 * 24 * 60 * 60 * 1000);
      sub.planCode = 'aruvi_free_trial_3m';
      sub.productId = 'aruvi_free_trial_3m';
      sub.planName = '3-Month Free Trial';
      sub.expiryDate = newExpiry;
      sub.notes = '3-Month Free Trial (90 days) granted on login — transitions to Admin mode after expiry';
      if (sub.status === 'expired' && newExpiry > nowInit) {
        sub.status = 'active';
      }
      await sub.save();
    }

    const existingStripeEnabled = await AppSetting.findOne({ where: { key: 'stripe_enabled' } });
    if (!existingStripeEnabled) {
      await AppSetting.create({ key: 'stripe_enabled', value: 'true' });
    }

    const existingStripePubKey = await AppSetting.findOne({ where: { key: 'stripe_publishable_key' } });
    if (!existingStripePubKey) {
      await AppSetting.create({ key: 'stripe_publishable_key', value: process.env.STRIPE_PUBLISHABLE_KEY || '' });
    }

    const existingStripeSecKey = await AppSetting.findOne({ where: { key: 'stripe_secret_key' } });
    if (!existingStripeSecKey || !existingStripeSecKey.value) {
      const defaultSk = process.env.STRIPE_SECRET_KEY || 'sk_test_51UadgT2SU8B152iJTumydyPMuEKVU214OBlDBNG3ETyKj5kM10pT760gac3lsQv5yqG844lyv6WycOPi7rlqQk4B00qP9zbrgs';
      if (existingStripeSecKey) {
        existingStripeSecKey.value = defaultSk;
        await existingStripeSecKey.save();
      } else {
        await AppSetting.create({ key: 'stripe_secret_key', value: defaultSk });
      }
    }

    const existingStripeWebhook = await AppSetting.findOne({ where: { key: 'stripe_webhook_secret' } });
    if (!existingStripeWebhook) {
      await AppSetting.create({ key: 'stripe_webhook_secret', value: process.env.STRIPE_WEBHOOK_SECRET || '' });
    }

    const existingStripeCurrency = await AppSetting.findOne({ where: { key: 'stripe_currency' } });
    if (!existingStripeCurrency) {
      await AppSetting.create({ key: 'stripe_currency', value: 'GBP' });
    } else if (existingStripeCurrency.value === 'INR') {
      existingStripeCurrency.value = 'GBP';
      await existingStripeCurrency.save();
    }

    // Seed default Monthly & Yearly plans in GBP (£) if none exist, or migrate old 99/999 INR defaults to £2 / £20 GBP
    const planCount = await SubscriptionPlan.count();
    if (planCount === 0) {
      await SubscriptionPlan.bulkCreate([
        {
          planCode: 'aruvi_premium_monthly',
          googlePlayProductId: 'aruvi_premium_monthly',
          name: 'Premium Monthly',
          billingCycle: 'monthly',
          durationDays: 30,
          price: 2,
          currency: 'GBP',
          currencySymbol: '£',
          description: 'Ad-free music listening, unlimited song playback, and offline downloads billed monthly.',
          features: JSON.stringify([
            'Ad-free music listening',
            'Download songs for offline playback',
            'Play any song in any order without limits',
            'High-quality uninterrupted audio'
          ]),
          badgeText: 'POPULAR',
          isActive: true,
          sortOrder: 1
        },
        {
          planCode: 'aruvi_premium_yearly',
          googlePlayProductId: 'aruvi_premium_yearly',
          name: 'Premium Yearly',
          billingCycle: 'yearly',
          durationDays: 365,
          price: 20,
          currency: 'GBP',
          currencySymbol: '£',
          description: 'Full year of ad-free music listening, offline downloads, and unlimited access. Save 16%!',
          features: JSON.stringify([
            '12 months of ad-free music listening',
            'Unlimited offline song & playlist downloads',
            'Play any song in any order without limits',
            'Save 2 months compared to monthly billing'
          ]),
          badgeText: 'BEST VALUE • SAVE 16%',
          isActive: true,
          sortOrder: 2
        }
      ]);
    } else {
      const monthlyPlan = await SubscriptionPlan.findOne({ where: { billingCycle: 'monthly' } });
      if (monthlyPlan && Number(monthlyPlan.price) === 99 && monthlyPlan.currency === 'INR') {
        monthlyPlan.price = 2;
        monthlyPlan.currency = 'GBP';
        monthlyPlan.currencySymbol = '£';
        await monthlyPlan.save();
      }
      const yearlyPlan = await SubscriptionPlan.findOne({ where: { billingCycle: 'yearly' } });
      if (yearlyPlan && Number(yearlyPlan.price) === 999 && yearlyPlan.currency === 'INR') {
        yearlyPlan.price = 20;
        yearlyPlan.currency = 'GBP';
        yearlyPlan.currencySymbol = '£';
        await yearlyPlan.save();
      }
    }
    invalidateMonetizationCache();
  } catch (err) {
    console.error('[MonetizationService] Initialization error:', err.message);
  }
}

function formatPlanDto(plan, { targetCurrency = null, rates = null } = {}) {
  const raw = plan.toJSON ? plan.toJSON() : plan;
  let parsedFeatures = [];
  if (Array.isArray(raw.features)) {
    parsedFeatures = raw.features;
  } else if (typeof raw.features === 'string' && raw.features.trim()) {
    try {
      parsedFeatures = JSON.parse(raw.features);
    } catch (_) {
      parsedFeatures = raw.features.split('\n').map(s => s.trim()).filter(Boolean);
    }
  }
  const basePriceGbp = Number(raw.price || (raw.billingCycle === 'yearly' ? 20 : 2));
  const resolvedMeta = targetCurrency ? getCurrencyMeta(targetCurrency) : getCurrencyMeta('GBP');
  const convertedPrice = targetCurrency
    ? convertGbpAmount(basePriceGbp, resolvedMeta.currency, rates)
    : basePriceGbp;

  return {
    ...raw,
    basePriceGbp,
    baseCurrency: 'GBP',
    baseCurrencySymbol: '£',
    price: convertedPrice,
    currency: resolvedMeta.currency,
    currencySymbol: resolvedMeta.symbol,
    durationDays: Number(raw.durationDays || (raw.billingCycle === 'yearly' ? 365 : 30)),
    features: parsedFeatures
  };
}

async function getMonetizationSettings({ includeInactivePlans = false, forceRefresh = false } = {}) {
  const now = Date.now();
  if (!forceRefresh && !includeInactivePlans && _cachedSettings && (now - _cacheTimestamp) < CACHE_TTL_MS) {
    return _cachedSettings;
  }

  const rawMode = await getSettingValue('active_monetization_mode', MODE_ADVERTISEMENT);
  const upperMode = String(rawMode).toUpperCase().trim();
  const activeMode = [MODE_ADVERTISEMENT, MODE_SUBSCRIPTION, MODE_FREE].includes(upperMode)
    ? upperMode
    : MODE_ADVERTISEMENT;

  const rawAds = await getSettingValue('advertisements_enabled', 'true');
  const advertisementsEnabled = (rawAds === 'true' || rawAds === true || rawAds === '1' || rawAds === 1);

  const rawSub = await getSettingValue('subscription_enabled', 'true');
  const subscriptionEnabled = (rawSub === 'true' || rawSub === true || rawSub === '1' || rawSub === 1);

  const rawPrice = await getSettingValue('subscription_price', '2');
  const subscriptionPrice = Number(rawPrice) || 2;

  const rawYearlyPrice = await getSettingValue('yearly_subscription_price', '10');
  const yearlySubscriptionPrice = Number(rawYearlyPrice) || 10;

  const rawCountryPrices = await getSettingValue('country_package_prices', JSON.stringify(getDefaultCountryPricesMap()));
  const countryPackagePrices = normalizeCountryPricesMap(rawCountryPrices);

  const supportPhone = await getSettingValue('support_phone', '+91 98765 43210');
  const supportEmail = await getSettingValue('support_email', 'support@aruvi.thirai.net');
  const supportWhatsapp = await getSettingValue('support_whatsapp', '+919876543210');
  const supportMessage = await getSettingValue(
    'support_message',
    'Contact our Support Team or send an activation request below. Once verified, Admin will enable your Premium subscription immediately.'
  );

  const rawFreeTrialEnabled = await getSettingValue('free_trial_enabled', 'true');
  const freeTrialEnabled = (rawFreeTrialEnabled === 'true' || rawFreeTrialEnabled === true || rawFreeTrialEnabled === '1' || rawFreeTrialEnabled === 1);
  const rawFreeTrialDays = await getSettingValue('free_trial_days', '90');
  const freeTrialDays = Number(rawFreeTrialDays) || 90;

  const defaultSk = process.env.STRIPE_SECRET_KEY || 'sk_test_51UadgT2SU8B152iJTumydyPMuEKVU214OBlDBNG3ETyKj5kM10pT760gac3lsQv5yqG844lyv6WycOPi7rlqQk4B00qP9zbrgs';
  const rawStripeEnabled = await getSettingValue('stripe_enabled', 'true');
  const stripeEnabled = (rawStripeEnabled === 'true' || rawStripeEnabled === true || rawStripeEnabled === '1' || rawStripeEnabled === 1);

  const legacyPublishableKey = (await getSettingValue('stripe_publishable_key', process.env.STRIPE_PUBLISHABLE_KEY || '')).trim();
  const rawLegacySecretKey = (await getSettingValue('stripe_secret_key', defaultSk)).trim();
  const legacySecretKey = rawLegacySecretKey || defaultSk;
  const legacyWebhookSecret = (await getSettingValue('stripe_webhook_secret', process.env.STRIPE_WEBHOOK_SECRET || '')).trim();

  const stripeTestPublishableKey = (await getSettingValue(
    'stripe_test_publishable_key',
    legacyPublishableKey.startsWith('pk_test_') ? legacyPublishableKey : ''
  )).trim();
  const stripeTestSecretKey = (await getSettingValue(
    'stripe_test_secret_key',
    legacySecretKey.startsWith('sk_test_') || legacySecretKey.startsWith('rk_test_') ? legacySecretKey : defaultSk
  )).trim();
  const stripeTestWebhookSecret = (await getSettingValue(
    'stripe_test_webhook_secret',
    !legacySecretKey.startsWith('sk_live_') ? legacyWebhookSecret : ''
  )).trim();

  const stripeLivePublishableKey = (await getSettingValue(
    'stripe_live_publishable_key',
    legacyPublishableKey.startsWith('pk_live_') ? legacyPublishableKey : ''
  )).trim();
  const stripeLiveSecretKey = (await getSettingValue(
    'stripe_live_secret_key',
    legacySecretKey.startsWith('sk_live_') || legacySecretKey.startsWith('rk_live_') ? legacySecretKey : ''
  )).trim();
  const stripeLiveWebhookSecret = (await getSettingValue(
    'stripe_live_webhook_secret',
    legacySecretKey.startsWith('sk_live_') ? legacyWebhookSecret : ''
  )).trim();

  const inferredEnv = legacySecretKey.startsWith('sk_live_') || legacySecretKey.startsWith('rk_live_')
    ? 'live'
    : ((legacySecretKey.startsWith('sk_test_') || legacySecretKey.startsWith('rk_test_')) ? 'test' : 'sandbox');
  const rawStripeEnv = (await getSettingValue('stripe_environment', inferredEnv)).trim().toLowerCase();
  const stripeEnvironment = ['test', 'live', 'sandbox'].includes(rawStripeEnv) ? rawStripeEnv : inferredEnv;

  let stripePublishableKey = '';
  let stripeSecretKey = '';
  let stripeWebhookSecret = '';
  if (stripeEnvironment === 'live') {
    stripePublishableKey = stripeLivePublishableKey;
    stripeSecretKey = stripeLiveSecretKey;
    stripeWebhookSecret = stripeLiveWebhookSecret;
  } else if (stripeEnvironment === 'test') {
    stripePublishableKey = stripeTestPublishableKey;
    stripeSecretKey = stripeTestSecretKey;
    stripeWebhookSecret = stripeTestWebhookSecret;
  }

  const stripeCurrency = (await getSettingValue('stripe_currency', 'GBP')).trim().toUpperCase() || 'GBP';
  const stripeConfigured = stripeEnvironment !== 'sandbox' && Boolean(
    stripeSecretKey && (stripeSecretKey.startsWith('sk_') || stripeSecretKey.startsWith('rk_'))
  );
  const stripeMode = stripeEnvironment === 'sandbox'
    ? 'sandbox'
    : ((stripeSecretKey.startsWith('sk_live_') || stripeSecretKey.startsWith('rk_live_'))
        ? 'live'
        : ((stripeSecretKey.startsWith('sk_test_') || stripeSecretKey.startsWith('rk_test_')) ? 'test' : 'sandbox'));

  // RevenueCat + Stripe Hybrid UK Configuration
  const rawRoutingMode = (await getSettingValue('payment_routing_mode', 'hybrid')).trim().toLowerCase();
  const paymentRoutingMode = ['hybrid', 'revenuecat', 'stripe'].includes(rawRoutingMode) ? rawRoutingMode : 'hybrid';

  const rawRcEnabled = await getSettingValue('revenuecat_enabled', 'true');
  const revenuecatEnabled = (rawRcEnabled === 'true' || rawRcEnabled === true || rawRcEnabled === '1' || rawRcEnabled === 1);
  const revenuecatIosApiKey = (await getSettingValue('revenuecat_ios_api_key', process.env.REVENUECAT_IOS_API_KEY || '')).trim();
  const revenuecatAndroidApiKey = (await getSettingValue('revenuecat_android_api_key', process.env.REVENUECAT_ANDROID_API_KEY || '')).trim();
  const revenuecatStripePublicKey = (await getSettingValue('revenuecat_stripe_public_key', process.env.REVENUECAT_STRIPE_PUBLIC_KEY || '')).trim();
  const revenuecatSecretApiKey = (await getSettingValue('revenuecat_secret_api_key', process.env.REVENUECAT_SECRET_API_KEY || '')).trim();
  const revenuecatWebhookAuthHeader = (await getSettingValue('revenuecat_webhook_auth_header', process.env.REVENUECAT_WEBHOOK_SECRET || '')).trim();
  const revenuecatEntitlementId = (await getSettingValue('revenuecat_entitlement_id', 'premium')).trim() || 'premium';
  const revenuecatOfferingId = (await getSettingValue('revenuecat_offering_id', 'default')).trim() || 'default';
  const revenuecatMonthlyProductId = (await getSettingValue('revenuecat_monthly_product_id', 'aruvi_uk_monthly')).trim() || 'aruvi_uk_monthly';
  const revenuecatYearlyProductId = (await getSettingValue('revenuecat_yearly_product_id', 'aruvi_uk_yearly')).trim() || 'aruvi_uk_yearly';
  const revenuecatConfigured = Boolean(revenuecatIosApiKey || revenuecatAndroidApiKey || revenuecatSecretApiKey);

  // 1st Release vs 2nd Release Payment Gateway & App Store / Play Store Update Controls
  const rawPaymentGatewayEnabled = await getSettingValue('payment_gateway_enabled', 'false');
  const paymentGatewayEnabled = (
    rawPaymentGatewayEnabled === 'true' ||
    rawPaymentGatewayEnabled === true ||
    rawPaymentGatewayEnabled === '1' ||
    rawPaymentGatewayEnabled === 1
  );
  const latestAndroidVersion = (await getSettingValue('latest_android_version', '1.0.0')).trim() || '1.0.0';
  const latestAndroidBuildNumber = Number(await getSettingValue('latest_android_build_number', '37')) || 37;
  const latestIosVersion = (await getSettingValue('latest_ios_version', '1.0.0')).trim() || '1.0.0';
  const latestIosBuildNumber = Number(await getSettingValue('latest_ios_build_number', '37')) || 37;
  const playStoreUrl = (await getSettingValue('play_store_url', '')).trim();
  const appStoreUrl = (await getSettingValue('app_store_url', '')).trim();

  const whereClause = includeInactivePlans ? {} : { isActive: true };
  const plans = await SubscriptionPlan.findAll({
    where: whereClause,
    order: [['sortOrder', 'ASC'], ['id', 'ASC']]
  });

  const rates = await getExchangeRatesFromGbp();
  const formattedPlans = plans.map(p => formatPlanDto(p, { targetCurrency: 'GBP', rates }));
  const monthlyPlanGbp = countryPackagePrices.GB?.monthlyPrice || subscriptionPrice;
  const yearlyPlanGbp = countryPackagePrices.GB?.yearlyPrice || yearlySubscriptionPrice;
  const countryPriceMatrix = buildCountryPriceMatrix(monthlyPlanGbp, yearlyPlanGbp, rates, countryPackagePrices);

  const result = {
    active_monetization_mode: activeMode,
    activeMonetizationMode: activeMode,
    isAdvertisementMode: activeMode === MODE_ADVERTISEMENT,
    isSubscriptionMode: activeMode === MODE_SUBSCRIPTION,
    isFreeMode: activeMode === MODE_FREE,
    advertisements_enabled: advertisementsEnabled,
    advertisementsEnabled,
    subscription_enabled: subscriptionEnabled,
    subscriptionEnabled,
    base_currency: 'GBP',
    base_currency_symbol: '£',
    subscription_price: monthlyPlanGbp,
    subscriptionPrice: monthlyPlanGbp,
    yearly_subscription_price: yearlyPlanGbp,
    yearlySubscriptionPrice: yearlyPlanGbp,
    country_package_prices: countryPackagePrices,
    countryPackagePrices,
    free_trial_enabled: freeTrialEnabled,
    freeTrialEnabled,
    free_trial_days: freeTrialDays,
    freeTrialDays,
    payment_gateway_enabled: paymentGatewayEnabled,
    paymentGatewayEnabled,
    latest_android_version: latestAndroidVersion,
    latestAndroidVersion,
    latest_android_build_number: latestAndroidBuildNumber,
    latestAndroidBuildNumber,
    latest_ios_version: latestIosVersion,
    latestIosVersion,
    latest_ios_build_number: latestIosBuildNumber,
    latestIosBuildNumber,
    play_store_url: playStoreUrl,
    playStoreUrl,
    app_store_url: appStoreUrl,
    appStoreUrl,
    payment_routing_mode: paymentRoutingMode,
    paymentRoutingMode,
    stripe_enabled: stripeEnabled,
    stripeEnabled,
    stripe_environment: stripeEnvironment,
    stripeEnvironment,
    stripe_publishable_key: stripePublishableKey,
    stripePublishableKey,
    stripe_currency: stripeCurrency,
    stripeCurrency,
    stripe_configured: stripeConfigured,
    stripeConfigured,
    stripe_mode: stripeMode,
    stripeMode,
    revenuecat_enabled: revenuecatEnabled,
    revenuecatEnabled,
    revenuecat_configured: revenuecatConfigured,
    revenuecatConfigured,
    revenuecat_ios_api_key: revenuecatIosApiKey,
    revenuecat_android_api_key: revenuecatAndroidApiKey,
    revenuecat_stripe_public_key: revenuecatStripePublicKey,
    revenuecat_entitlement_id: revenuecatEntitlementId,
    revenuecat_offering_id: revenuecatOfferingId,
    revenuecat_monthly_product_id: revenuecatMonthlyProductId,
    revenuecat_yearly_product_id: revenuecatYearlyProductId,
    ...(includeInactivePlans ? {
      stripe_secret_key: stripeSecretKey,
      stripe_webhook_secret: stripeWebhookSecret,
      stripe_test_publishable_key: stripeTestPublishableKey,
      stripe_test_secret_key: stripeTestSecretKey,
      stripe_test_webhook_secret: stripeTestWebhookSecret,
      stripe_live_publishable_key: stripeLivePublishableKey,
      stripe_live_secret_key: stripeLiveSecretKey,
      stripe_live_webhook_secret: stripeLiveWebhookSecret,
      revenuecat_secret_api_key: revenuecatSecretApiKey,
      revenuecat_webhook_auth_header: revenuecatWebhookAuthHeader
    } : {}),
    support_phone: supportPhone,
    support_email: supportEmail,
    support_whatsapp: supportWhatsapp,
    support_message: supportMessage,
    subscription_plans: formattedPlans,
    subscriptionPlans: formattedPlans,
    country_price_matrix: countryPriceMatrix,
    countryPriceMatrix,
    exchange_rates_from_gbp: rates,
    updatedAt: new Date().toISOString()
  };

  if (!includeInactivePlans) {
    _cachedSettings = result;
    _cacheTimestamp = now;
  }

  return result;
}

async function getRevenueCatSecrets() {
  const rcEnabledRaw = await getSettingValue('revenuecat_enabled', 'true');
  const revenuecatEnabled = (rcEnabledRaw === 'true' || rcEnabledRaw === true || rcEnabledRaw === '1' || rcEnabledRaw === 1);
  const rawRoutingMode = (await getSettingValue('payment_routing_mode', 'hybrid')).trim().toLowerCase();
  const paymentRoutingMode = ['hybrid', 'revenuecat', 'stripe'].includes(rawRoutingMode) ? rawRoutingMode : 'hybrid';
  const iosApiKey = (await getSettingValue('revenuecat_ios_api_key', process.env.REVENUECAT_IOS_API_KEY || '')).trim();
  const androidApiKey = (await getSettingValue('revenuecat_android_api_key', process.env.REVENUECAT_ANDROID_API_KEY || '')).trim();
  const stripePublicKey = (await getSettingValue('revenuecat_stripe_public_key', process.env.REVENUECAT_STRIPE_PUBLIC_KEY || '')).trim();
  const secretApiKey = (await getSettingValue('revenuecat_secret_api_key', process.env.REVENUECAT_SECRET_API_KEY || '')).trim();
  const webhookAuthHeader = (await getSettingValue('revenuecat_webhook_auth_header', process.env.REVENUECAT_WEBHOOK_SECRET || '')).trim();
  const entitlementId = (await getSettingValue('revenuecat_entitlement_id', 'premium')).trim() || 'premium';
  const offeringId = (await getSettingValue('revenuecat_offering_id', 'default')).trim() || 'default';
  const monthlyProductId = (await getSettingValue('revenuecat_monthly_product_id', 'aruvi_uk_monthly')).trim() || 'aruvi_uk_monthly';
  const yearlyProductId = (await getSettingValue('revenuecat_yearly_product_id', 'aruvi_uk_yearly')).trim() || 'aruvi_uk_yearly';

  return {
    revenuecatEnabled,
    paymentRoutingMode,
    iosApiKey,
    androidApiKey,
    stripePublicKey,
    secretApiKey,
    webhookAuthHeader,
    entitlementId,
    offeringId,
    monthlyProductId,
    yearlyProductId,
    isConfigured: Boolean(iosApiKey || androidApiKey || secretApiKey)
  };
}

async function getStripeSecrets() {
  const defaultSk = process.env.STRIPE_SECRET_KEY || 'sk_test_51UadgT2SU8B152iJTumydyPMuEKVU214OBlDBNG3ETyKj5kM10pT760gac3lsQv5yqG844lyv6WycOPi7rlqQk4B00qP9zbrgs';
  const stripeEnabledRaw = await getSettingValue('stripe_enabled', 'true');
  const stripeEnabled = (stripeEnabledRaw === 'true' || stripeEnabledRaw === true || stripeEnabledRaw === '1' || stripeEnabledRaw === 1);

  const legacyPublishableKey = (await getSettingValue('stripe_publishable_key', process.env.STRIPE_PUBLISHABLE_KEY || '')).trim();
  const rawLegacySecretKey = (await getSettingValue('stripe_secret_key', defaultSk)).trim();
  const legacySecretKey = rawLegacySecretKey || defaultSk;
  const legacyWebhookSecret = (await getSettingValue('stripe_webhook_secret', process.env.STRIPE_WEBHOOK_SECRET || '')).trim();

  const testPub = (await getSettingValue('stripe_test_publishable_key', legacyPublishableKey.startsWith('pk_test_') ? legacyPublishableKey : '')).trim();
  const testSec = (await getSettingValue('stripe_test_secret_key', (legacySecretKey.startsWith('sk_test_') || legacySecretKey.startsWith('rk_test_')) ? legacySecretKey : defaultSk)).trim();
  const testWh = (await getSettingValue('stripe_test_webhook_secret', !legacySecretKey.startsWith('sk_live_') ? legacyWebhookSecret : '')).trim();

  const livePub = (await getSettingValue('stripe_live_publishable_key', legacyPublishableKey.startsWith('pk_live_') ? legacyPublishableKey : '')).trim();
  const liveSec = (await getSettingValue('stripe_live_secret_key', (legacySecretKey.startsWith('sk_live_') || legacySecretKey.startsWith('rk_live_')) ? legacySecretKey : '')).trim();
  const liveWh = (await getSettingValue('stripe_live_webhook_secret', legacySecretKey.startsWith('sk_live_') ? legacyWebhookSecret : '')).trim();

  const inferredEnv = (legacySecretKey.startsWith('sk_live_') || legacySecretKey.startsWith('rk_live_'))
    ? 'live'
    : ((legacySecretKey.startsWith('sk_test_') || legacySecretKey.startsWith('rk_test_')) ? 'test' : 'sandbox');
  const rawEnv = (await getSettingValue('stripe_environment', inferredEnv)).trim().toLowerCase();
  const environment = ['test', 'live', 'sandbox'].includes(rawEnv) ? rawEnv : inferredEnv;

  let publishableKey = '';
  let secretKey = '';
  let webhookSecret = '';
  if (environment === 'live') {
    publishableKey = livePub;
    secretKey = liveSec;
    webhookSecret = liveWh;
  } else if (environment === 'test') {
    publishableKey = testPub;
    secretKey = testSec;
    webhookSecret = testWh;
  }

  const currency = (await getSettingValue('stripe_currency', 'GBP')).trim().toUpperCase() || 'GBP';
  const isLiveKey = environment !== 'sandbox' && Boolean(secretKey && (secretKey.startsWith('sk_') || secretKey.startsWith('rk_')));

  return {
    stripeEnabled,
    environment,
    publishableKey,
    secretKey,
    webhookSecret,
    currency,
    isLiveKey
  };
}

async function updateMonetizationSettings({
  active_monetization_mode,
  advertisements_enabled,
  subscription_enabled,
  subscription_price,
  yearly_subscription_price,
  country_package_prices,
  free_trial_enabled,
  free_trial_days,
  payment_routing_mode,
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
  support_phone,
  support_email,
  support_whatsapp,
  support_message,
  payment_gateway_enabled,
  latest_android_version,
  latest_android_build_number,
  latest_ios_version,
  latest_ios_build_number,
  play_store_url,
  app_store_url
}) {
  if (active_monetization_mode !== undefined) {
    const normalized = String(active_monetization_mode).toUpperCase().trim();
    if (![MODE_ADVERTISEMENT, MODE_SUBSCRIPTION, MODE_FREE].includes(normalized)) {
      throw new Error('Invalid monetization mode. Must be ADVERTISEMENT, SUBSCRIPTION, or FREE.');
    }
    await setSettingValue('active_monetization_mode', normalized);
    if (normalized === MODE_ADVERTISEMENT) {
      if (advertisements_enabled === undefined) {
        await setSettingValue('advertisements_enabled', 'true');
        await setSettingValue('google_ads_enabled', 'true');
      }
    }
    if (normalized !== MODE_FREE) {
      if (subscription_enabled === undefined) {
        await setSettingValue('subscription_enabled', 'true');
      }
      // Note: Do NOT auto-enable payment_gateway_enabled on mode switch —
      // 1st Release keeps payment_gateway_enabled=false until Admin enables it in 2nd Release.
    }
  }

  if (payment_gateway_enabled !== undefined) {
    const boolPg = (
      payment_gateway_enabled === true ||
      payment_gateway_enabled === 'true' ||
      payment_gateway_enabled === 1 ||
      payment_gateway_enabled === '1'
    );
    await setSettingValue('payment_gateway_enabled', String(boolPg));
  }
  if (latest_android_version !== undefined && String(latest_android_version).trim()) {
    await setSettingValue('latest_android_version', String(latest_android_version).trim());
  }
  if (latest_android_build_number !== undefined && !Number.isNaN(Number(latest_android_build_number)) && Number(latest_android_build_number) > 0) {
    await setSettingValue('latest_android_build_number', String(Math.floor(Number(latest_android_build_number))));
  }
  if (latest_ios_version !== undefined && String(latest_ios_version).trim()) {
    await setSettingValue('latest_ios_version', String(latest_ios_version).trim());
  }
  if (latest_ios_build_number !== undefined && !Number.isNaN(Number(latest_ios_build_number)) && Number(latest_ios_build_number) > 0) {
    await setSettingValue('latest_ios_build_number', String(Math.floor(Number(latest_ios_build_number))));
  }
  if (play_store_url !== undefined) {
    await setSettingValue('play_store_url', String(play_store_url).trim());
  }
  if (app_store_url !== undefined) {
    await setSettingValue('app_store_url', String(app_store_url).trim());
  }

  if (advertisements_enabled !== undefined) {
    const boolAds = (advertisements_enabled === true || advertisements_enabled === 'true' || advertisements_enabled === 1 || advertisements_enabled === '1');
    await setSettingValue('advertisements_enabled', String(boolAds));
    await setSettingValue('google_ads_enabled', String(boolAds));
  }

  if (subscription_enabled !== undefined) {
    const boolSub = (subscription_enabled === true || subscription_enabled === 'true' || subscription_enabled === 1 || subscription_enabled === '1');
    await setSettingValue('subscription_enabled', String(boolSub));
  }

  if (country_package_prices !== undefined && country_package_prices !== null) {
    const incomingMap = normalizeCountryPricesMap(country_package_prices, { useDefaultsWhenEmpty: false });
    await setSettingValue('country_package_prices', JSON.stringify(incomingMap));

    if (incomingMap.GB) {
      await setSettingValue('subscription_price', String(incomingMap.GB.monthlyPrice));
      await setSettingValue('yearly_subscription_price', String(incomingMap.GB.yearlyPrice));
      await SubscriptionPlan.update(
        { price: incomingMap.GB.monthlyPrice, currency: 'GBP', currencySymbol: '£' },
        { where: { billingCycle: 'monthly' } }
      );
      await SubscriptionPlan.update(
        { price: incomingMap.GB.yearlyPrice, currency: 'GBP', currencySymbol: '£' },
        { where: { billingCycle: 'yearly' } }
      );
    }
  }

  if (subscription_price !== undefined && !Number.isNaN(Number(subscription_price)) && Number(subscription_price) > 0) {
    const gbpMonthly = Number(subscription_price);
    await setSettingValue('subscription_price', String(gbpMonthly));
    await SubscriptionPlan.update(
      { price: gbpMonthly, currency: 'GBP', currencySymbol: '£' },
      { where: { billingCycle: 'monthly' } }
    );
  }

  if (yearly_subscription_price !== undefined && !Number.isNaN(Number(yearly_subscription_price)) && Number(yearly_subscription_price) > 0) {
    const gbpYearly = Number(yearly_subscription_price);
    await setSettingValue('yearly_subscription_price', String(gbpYearly));
    await SubscriptionPlan.update(
      { price: gbpYearly, currency: 'GBP', currencySymbol: '£' },
      { where: { billingCycle: 'yearly' } }
    );
  }

  if (free_trial_enabled !== undefined) {
    const boolTrial = (free_trial_enabled === true || free_trial_enabled === 'true' || free_trial_enabled === 1 || free_trial_enabled === '1');
    await setSettingValue('free_trial_enabled', String(boolTrial));
  }

  if (free_trial_days !== undefined && !Number.isNaN(Number(free_trial_days)) && Number(free_trial_days) > 0) {
    await setSettingValue('free_trial_days', String(Number(free_trial_days)));
  }

  if (payment_routing_mode !== undefined) {
    const normRoute = String(payment_routing_mode).trim().toLowerCase();
    if (['hybrid', 'revenuecat', 'stripe'].includes(normRoute)) {
      await setSettingValue('payment_routing_mode', normRoute);
    }
  }

  if (stripe_enabled !== undefined) {
    const boolStripe = (stripe_enabled === true || stripe_enabled === 'true' || stripe_enabled === 1 || stripe_enabled === '1');
    await setSettingValue('stripe_enabled', String(boolStripe));
  }

  if (stripe_test_publishable_key !== undefined) {
    await setSettingValue('stripe_test_publishable_key', String(stripe_test_publishable_key).trim());
  }
  if (stripe_test_secret_key !== undefined) {
    await setSettingValue('stripe_test_secret_key', String(stripe_test_secret_key).trim());
  }
  if (stripe_test_webhook_secret !== undefined) {
    await setSettingValue('stripe_test_webhook_secret', String(stripe_test_webhook_secret).trim());
  }
  if (stripe_live_publishable_key !== undefined) {
    await setSettingValue('stripe_live_publishable_key', String(stripe_live_publishable_key).trim());
  }
  if (stripe_live_secret_key !== undefined) {
    await setSettingValue('stripe_live_secret_key', String(stripe_live_secret_key).trim());
  }
  if (stripe_live_webhook_secret !== undefined) {
    await setSettingValue('stripe_live_webhook_secret', String(stripe_live_webhook_secret).trim());
  }

  if (stripe_publishable_key !== undefined) {
    const cleanPk = String(stripe_publishable_key).trim();
    await setSettingValue('stripe_publishable_key', cleanPk);
    if (cleanPk.startsWith('pk_live_') && stripe_live_publishable_key === undefined) {
      await setSettingValue('stripe_live_publishable_key', cleanPk);
    } else if (cleanPk.startsWith('pk_test_') && stripe_test_publishable_key === undefined) {
      await setSettingValue('stripe_test_publishable_key', cleanPk);
    }
  }

  if (stripe_secret_key !== undefined) {
    const cleanSk = String(stripe_secret_key).trim();
    await setSettingValue('stripe_secret_key', cleanSk);
    if ((cleanSk.startsWith('sk_live_') || cleanSk.startsWith('rk_live_')) && stripe_live_secret_key === undefined) {
      await setSettingValue('stripe_live_secret_key', cleanSk);
      if (stripe_environment === undefined) await setSettingValue('stripe_environment', 'live');
    } else if ((cleanSk.startsWith('sk_test_') || cleanSk.startsWith('rk_test_')) && stripe_test_secret_key === undefined) {
      await setSettingValue('stripe_test_secret_key', cleanSk);
      if (stripe_environment === undefined) await setSettingValue('stripe_environment', 'test');
    }
  }

  if (stripe_webhook_secret !== undefined) {
    await setSettingValue('stripe_webhook_secret', String(stripe_webhook_secret).trim());
  }

  if (stripe_environment !== undefined) {
    const normEnv = String(stripe_environment).trim().toLowerCase();
    if (['test', 'live', 'sandbox'].includes(normEnv)) {
      await setSettingValue('stripe_environment', normEnv);
      if (normEnv === 'live') {
        const lp = stripe_live_publishable_key !== undefined
          ? String(stripe_live_publishable_key).trim()
          : (await getSettingValue('stripe_live_publishable_key', '')).trim();
        const ls = stripe_live_secret_key !== undefined
          ? String(stripe_live_secret_key).trim()
          : (await getSettingValue('stripe_live_secret_key', '')).trim();
        const lw = stripe_live_webhook_secret !== undefined
          ? String(stripe_live_webhook_secret).trim()
          : (await getSettingValue('stripe_live_webhook_secret', '')).trim();
        await setSettingValue('stripe_publishable_key', lp);
        await setSettingValue('stripe_secret_key', ls);
        await setSettingValue('stripe_webhook_secret', lw);
      } else if (normEnv === 'test') {
        const tp = stripe_test_publishable_key !== undefined
          ? String(stripe_test_publishable_key).trim()
          : (await getSettingValue('stripe_test_publishable_key', '')).trim();
        const ts = stripe_test_secret_key !== undefined
          ? String(stripe_test_secret_key).trim()
          : (await getSettingValue('stripe_test_secret_key', '')).trim();
        const tw = stripe_test_webhook_secret !== undefined
          ? String(stripe_test_webhook_secret).trim()
          : (await getSettingValue('stripe_test_webhook_secret', '')).trim();
        await setSettingValue('stripe_publishable_key', tp);
        await setSettingValue('stripe_secret_key', ts);
        await setSettingValue('stripe_webhook_secret', tw);
      }
    }
  }

  if (stripe_currency !== undefined && String(stripe_currency).trim()) {
    await setSettingValue('stripe_currency', String(stripe_currency).trim().toUpperCase());
  }

  if (revenuecat_enabled !== undefined) {
    const boolRc = (revenuecat_enabled === true || revenuecat_enabled === 'true' || revenuecat_enabled === 1 || revenuecat_enabled === '1');
    await setSettingValue('revenuecat_enabled', String(boolRc));
  }
  if (revenuecat_ios_api_key !== undefined) {
    await setSettingValue('revenuecat_ios_api_key', String(revenuecat_ios_api_key).trim());
  }
  if (revenuecat_android_api_key !== undefined) {
    await setSettingValue('revenuecat_android_api_key', String(revenuecat_android_api_key).trim());
  }
  if (revenuecat_stripe_public_key !== undefined) {
    await setSettingValue('revenuecat_stripe_public_key', String(revenuecat_stripe_public_key).trim());
  }
  if (revenuecat_secret_api_key !== undefined) {
    await setSettingValue('revenuecat_secret_api_key', String(revenuecat_secret_api_key).trim());
  }
  if (revenuecat_webhook_auth_header !== undefined) {
    await setSettingValue('revenuecat_webhook_auth_header', String(revenuecat_webhook_auth_header).trim());
  }
  if (revenuecat_entitlement_id !== undefined && String(revenuecat_entitlement_id).trim()) {
    await setSettingValue('revenuecat_entitlement_id', String(revenuecat_entitlement_id).trim());
  }
  if (revenuecat_offering_id !== undefined && String(revenuecat_offering_id).trim()) {
    await setSettingValue('revenuecat_offering_id', String(revenuecat_offering_id).trim());
  }
  if (revenuecat_monthly_product_id !== undefined && String(revenuecat_monthly_product_id).trim()) {
    await setSettingValue('revenuecat_monthly_product_id', String(revenuecat_monthly_product_id).trim());
  }
  if (revenuecat_yearly_product_id !== undefined && String(revenuecat_yearly_product_id).trim()) {
    await setSettingValue('revenuecat_yearly_product_id', String(revenuecat_yearly_product_id).trim());
  }

  if (support_phone !== undefined) await setSettingValue('support_phone', String(support_phone));
  if (support_email !== undefined) await setSettingValue('support_email', String(support_email));
  if (support_whatsapp !== undefined) await setSettingValue('support_whatsapp', String(support_whatsapp));
  if (support_message !== undefined) await setSettingValue('support_message', String(support_message));

  invalidateMonetizationCache();
  return getMonetizationSettings({ includeInactivePlans: true, forceRefresh: true });
}

/**
 * Automatically grants a 3-Month (90-day) Free Trial to a user on login/registration
 * if free_trial_enabled is true and the user has never received a trial or subscription before.
 * Once the 3-month trial expires, the user automatically transitions to whichever mode
 * the Admin has selected (Advertisement Mode, Subscription Mode, or All Free Mode).
 */
async function ensureUserLoginFreeTrial(userId, { forceGrant = false } = {}) {
  if (!userId) return null;
  try {
    const settings = await getMonetizationSettings();
    if (!forceGrant && !settings.free_trial_enabled) return null;

    const user = await User.findByPk(userId);
    if (!user) return null;

    if (!forceGrant) {
      // Check if user has ever had any subscription/trial record or admin override
      const existingCount = await UserSubscription.count({ where: { userId } });
      if (existingCount > 0) return null;
      if (user.subscription_status && user.subscription_status !== 'free') return null;
    }

    const trialDays = Number(settings.free_trial_days) || 90;
    const now = new Date();
    const expiryDate = new Date(now.getTime() + trialDays * 24 * 60 * 60 * 1000);

    if (forceGrant) {
      await UserSubscription.update(
        { status: 'expired', autoRenew: false },
        { where: { userId, status: { [Op.in]: ['active', 'pending'] } } }
      );
    }

    const trialSub = await UserSubscription.create({
      userId,
      planId: null,
      planCode: 'aruvi_free_trial_3m',
      planName: '3-Month Free Trial',
      billingCycle: 'monthly',
      price: 0,
      currency: 'INR',
      status: 'active',
      startDate: now,
      expiryDate,
      autoRenew: false,
      paymentProvider: 'free_trial',
      productId: 'aruvi_free_trial_3m',
      purchaseToken: `free_trial_${userId}_${Date.now()}`,
      orderId: `TRIAL.${Date.now()}-${userId}`,
      verificationStatus: 'verified',
      notes: `3-Month Free Trial (${trialDays} days) granted on login — transitions to Admin mode after expiry`
    });

    user.subscription_status = 'free';
    user.subscription_expiry_date = expiryDate;
    user.subscription_plan_id = null;
    await user.save();

    return trialSub;
  } catch (err) {
    console.error('[MonetizationService] ensureUserLoginFreeTrial error:', err.message);
    return null;
  }
}

/**
 * Automatically checks and marks expired subscriptions in the database.
 */
async function expireOverdueSubscriptions(userId = null) {
  try {
    const now = new Date();
    const where = {
      status: 'active',
      expiryDate: { [Op.lte]: now }
    };
    if (userId) where.userId = userId;

    const overdue = await UserSubscription.findAll({ where });
    if (overdue.length > 0) {
      const overdueIds = overdue.map(s => s.id);
      const affectedUserIds = [...new Set(overdue.map(s => s.userId))];

      await UserSubscription.update(
        { status: 'expired', autoRenew: false },
        { where: { id: { [Op.in]: overdueIds } } }
      );

      for (const uid of affectedUserIds) {
        const stillActive = await UserSubscription.findOne({
          where: {
            userId: uid,
            status: 'active',
            expiryDate: { [Op.gt]: now }
          }
        });
        if (!stillActive) {
          await User.update(
            { subscription_status: 'expired' },
            { where: { id: uid } }
          );
        }
      }
    }
  } catch (err) {
    console.error('[MonetizationService] expireOverdueSubscriptions error:', err.message);
  }
}

/**
 * Resolves a user's current subscription state and synchronizes User table columns.
 */
async function getUserSubscriptionState(userId) {
  if (!userId) {
    return {
      userType: 'free',
      subscription_status: 'free',
      subscription_expiry_date: null,
      isActiveSubscriber: false,
      isExpiredSubscriber: false,
      isFreeTrial: false,
      freeTrialDaysRemaining: 0,
      subscription: null
    };
  }

  const settings = await getMonetizationSettings();
  if (settings.free_trial_enabled) {
    await ensureUserLoginFreeTrial(userId);
  }
  await expireOverdueSubscriptions(userId);

  const now = new Date();
  const activeSubWhere = {
    userId,
    verificationStatus: 'verified',
    status: 'active',
    expiryDate: { [Op.gt]: now }
  };
  if (!settings.free_trial_enabled) {
    activeSubWhere.paymentProvider = { [Op.ne]: 'free_trial' };
  }

  // Always prioritize an active, non-expired subscription first
  let latestSub = await UserSubscription.findOne({
    where: activeSubWhere,
    order: [
      ['expiryDate', 'DESC'],
      ['id', 'DESC']
    ]
  });

  // Only fall back to expired/cancelled history if there is no active subscription
  if (!latestSub) {
    const historyWhere = {
      userId,
      verificationStatus: 'verified',
      status: { [Op.in]: ['expired', 'cancelled'] }
    };
    if (!settings.free_trial_enabled) {
      historyWhere.paymentProvider = { [Op.ne]: 'free_trial' };
    }
    latestSub = await UserSubscription.findOne({
      where: historyWhere,
      order: [['id', 'DESC']]
    });
  }

  const user = await User.findByPk(userId);

  if (!latestSub) {
    if (!settings.free_trial_enabled) {
      return {
        userType: 'free',
        subscription_status: 'free',
        subscription_expiry_date: null,
        isActiveSubscriber: false,
        isExpiredSubscriber: false,
        isFreeTrial: false,
        freeTrialDaysRemaining: 0,
        subscription: null
      };
    }
    if (user && user.subscription_status === 'active' && user.subscription_expiry_date && new Date(user.subscription_expiry_date) > now) {
      const daysLeft = Math.max(0, Math.ceil((new Date(user.subscription_expiry_date).getTime() - now.getTime()) / (1000 * 60 * 60 * 24)));
      return {
        userType: 'active',
        subscription_status: 'active',
        subscription_expiry_date: user.subscription_expiry_date,
        isActiveSubscriber: true,
        isExpiredSubscriber: false,
        isFreeTrial: false,
        freeTrialDaysRemaining: daysLeft,
        subscription: {
          planName: 'Premium Subscription',
          billingCycle: 'monthly',
          status: 'active',
          expiryDate: user.subscription_expiry_date
        }
      };
    }
    const fallbackStatus = (user && ['expired', 'cancelled'].includes(user.subscription_status))
      ? user.subscription_status
      : 'free';
    return {
      userType: fallbackStatus === 'free' ? 'free' : 'expired',
      subscription_status: fallbackStatus,
      subscription_expiry_date: user?.subscription_expiry_date || null,
      isActiveSubscriber: false,
      isExpiredSubscriber: fallbackStatus !== 'free',
      isFreeTrial: false,
      freeTrialDaysRemaining: 0,
      subscription: null
    };
  }

  const isExpiredTime = new Date(latestSub.expiryDate) <= now;
  let effectiveStatus = latestSub.status;
  if (effectiveStatus === 'active' && isExpiredTime) {
    effectiveStatus = 'expired';
    latestSub.status = 'expired';
    await latestSub.save();
  }

  const isActive = (effectiveStatus === 'active' && !isExpiredTime);
  const isTrialRecord = (
    latestSub.paymentProvider === 'free_trial' ||
    latestSub.planCode === 'aruvi_free_trial_3m' ||
    latestSub.planCode === 'aruvi_free_trial_1m'
  );
  const daysRemaining = isActive
    ? Math.max(0, Math.ceil((new Date(latestSub.expiryDate).getTime() - now.getTime()) / (1000 * 60 * 60 * 24)))
    : 0;

  const syncedDbStatus = isTrialRecord ? 'free' : effectiveStatus;
  if (user && (user.subscription_status !== syncedDbStatus || String(user.subscription_expiry_date) !== String(latestSub.expiryDate))) {
    user.subscription_status = syncedDbStatus;
    user.subscription_expiry_date = latestSub.expiryDate;
    user.subscription_plan_id = latestSub.planId || null;
    await user.save();
  }

  return {
    userType: isActive ? 'active' : 'expired',
    subscription_status: effectiveStatus,
    subscription_expiry_date: latestSub.expiryDate,
    isActiveSubscriber: isActive,
    isExpiredSubscriber: !isActive,
    isFreeTrial: isActive && isTrialRecord,
    wasFreeTrial: isTrialRecord,
    freeTrialDaysRemaining: daysRemaining,
    subscription: latestSub.toJSON()
  };
}

/**
 * Evaluates full playback, ad, and download permissions for a user under the active monetization mode.
 *
 * Matrix:
 * | User               | Advertisement Mode             | Subscription Mode              | All Free Mode                  |
 * |--------------------|--------------------------------|--------------------------------|--------------------------------|
 * | 1-Month Free Trial | Play without ads + Download    | Play without ads + Download    | Play without ads + Download    |
 * | Free user          | Play with ads, No download     | No access (cannot play/dl)     | Play without ads + Download    |
 * | Active subscriber  | Play without ads + Download    | Play without ads + Download    | Play without ads + Download    |
 * | Expired subscriber | Play with ads, No download     | No access (cannot play/dl)     | Play without ads + Download    |
 */
async function evaluateUserPermissions(userId, options = {}) {
  const settings = await getMonetizationSettings();
  const subState = await getUserSubscriptionState(userId);
  const rates = settings.exchange_rates_from_gbp || (await getExchangeRatesFromGbp());

  // When Admin configures UK GBP in Payment Gateway, prioritize UK GBP (£) pricing
  // unless an explicit country/currency override is requested via query params.
  const explicitOverride = String(options.currency || options.countryCode || '').trim();
  const configuredGatewayCurrency = String(settings.stripe_currency || 'GBP').trim().toUpperCase();

  let rawCountryOrCurrency = '';
  if (explicitOverride) {
    rawCountryOrCurrency = explicitOverride;
  } else if (configuredGatewayCurrency === 'GBP') {
    rawCountryOrCurrency = 'GB';
  } else if (userId) {
    try {
      const u = await User.findByPk(userId, {
        attributes: ['userCountryId', 'userCountryCode', 'userCountry', 'userMobile']
      });
      if (u) {
        rawCountryOrCurrency =
          u.userCountryId ||
          u.userCountryCode ||
          u.userCountry ||
          (u.userMobile && String(u.userMobile).startsWith('+') ? u.userMobile : '') ||
          '';
      }
    } catch (_) {}
  }
  const countryPricing = getCountryPricingFor(rawCountryOrCurrency || configuredGatewayCurrency || 'GB', settings.country_package_prices);
  const activeCurrency = countryPricing.currency;
  const activeSymbol = countryPricing.symbol;
  const activeRate = Number(rates[activeCurrency] || 1.0);

  const baseMonthlyGbp = Number(settings.country_package_prices?.GB?.monthlyPrice || settings.subscription_price || 2);
  const baseYearlyGbp = Number(settings.country_package_prices?.GB?.yearlyPrice || settings.yearly_subscription_price || 10);
  const localizedMonthlyPrice = countryPricing.monthlyPrice;
  const localizedYearlyPrice = countryPricing.yearlyPrice;

  const localizedPlans = (settings.subscription_plans || []).map(p => {
    const isYearly = String(p.billingCycle || '').toLowerCase() === 'yearly';
    const planBaseGbp = isYearly ? baseYearlyGbp : baseMonthlyGbp;
    const countryPrice = isYearly ? localizedYearlyPrice : localizedMonthlyPrice;
    const rawFeatures = Array.isArray(p.features) ? p.features : [];
    const cleanedFeatures = rawFeatures.map(f => {
      if (typeof f === 'string' && f.toLowerCase().includes('compared to monthly')) {
        const diff = (localizedMonthlyPrice * 12) - localizedYearlyPrice;
        return diff > 0
          ? `Save ${activeSymbol}${Math.round(diff)} compared to monthly billing`
          : 'Full 365 days of uninterrupted Premium access';
      }
      return f;
    });
    return {
      ...p,
      features: cleanedFeatures,
      badgeText: isYearly ? 'BEST VALUE • YEARLY PACKAGE' : (p.badgeText || 'POPULAR'),
      basePriceGbp: planBaseGbp,
      baseCurrency: activeCurrency,
      baseCurrencySymbol: activeSymbol,
      price: countryPrice,
      currency: activeCurrency,
      currencySymbol: activeSymbol,
      formattedPrice: formatCurrencyAmount(countryPrice, activeCurrency),
      formattedBaseGbp: `${activeSymbol}${countryPrice}`
    };
  });

  const mode = settings.active_monetization_mode;
  const isActiveSub = subState.isActiveSubscriber;
  const isExpiredSub = subState.isExpiredSubscriber;
  const isFreeTrial = Boolean(subState.isFreeTrial);
  const isPaidActiveSub = Boolean(isActiveSub && !isFreeTrial);
  const freeTrialDaysRemaining = Number(subState.freeTrialDaysRemaining || 0);

  let canPlay = true;
  let canDownload = false;
  let showAds = false;
  let message = '';
  let code = 'ALLOWED';

  const postTrialModeLabel = mode === MODE_SUBSCRIPTION
    ? 'Subscription Mode'
    : (mode === MODE_FREE ? 'All Free Mode' : 'Advertisement Mode');

  if (mode === MODE_FREE) {
    canPlay = true;
    canDownload = true;
    showAds = false;
    code = 'ALL_FREE_MODE';
    message = isFreeTrial
      ? `3-Month Free Trial (${freeTrialDaysRemaining} days left) + All Free Mode active: Enjoy unlimited ad-free music and offline downloads.`
      : 'All Free Mode is active: Enjoy unlimited ad-free music and offline downloads.';
  } else if (mode === MODE_ADVERTISEMENT) {
    if (isPaidActiveSub) {
      canPlay = true;
      canDownload = true;
      showAds = false;
      code = 'ALLOWED';
      message = 'Active Premium Subscriber: Ad-free playback and offline downloads enabled.';
    } else if (isExpiredSub && !subState.wasFreeTrial) {
      canPlay = true;
      canDownload = false;
      showAds = true;
      code = 'SUBSCRIPTION_EXPIRED_AD_MODE';
      message = 'Your subscription has expired. You can play songs with Google advertisements, or renew Premium for ad-free music and offline downloads.';
    } else {
      canPlay = true;
      canDownload = false;
      showAds = true;
      code = 'FREE_USER_AD_MODE';
      message = 'Advertisement Mode active: Free streaming enabled with Google advertisements. Upgrade to Premium for ad-free music and offline downloads.';
    }
  } else {
    // MODE_SUBSCRIPTION
    if (isActiveSub) {
      canPlay = true;
      canDownload = true;
      showAds = false;
      code = isFreeTrial ? 'FREE_TRIAL_ACTIVE' : 'ALLOWED';
      message = isFreeTrial
        ? `3-Month Free Trial Active (${freeTrialDaysRemaining} days remaining): Full access to playback and offline downloads! After 3 months, ${postTrialModeLabel} will apply.`
        : 'Active Premium Subscriber: Full access to playback and offline downloads.';
    } else if (isExpiredSub) {
      canPlay = false;
      canDownload = false;
      showAds = false;
      code = 'SUBSCRIPTION_EXPIRED_BLOCKED';
      message = subState.wasFreeTrial
        ? 'Your 3-Month Free Trial has ended and Subscription Mode is active. Please subscribe to continue playing and downloading songs.'
        : 'Your subscription has expired. Please renew your subscription to play or download songs.';
    } else {
      canPlay = false;
      canDownload = false;
      showAds = false;
      code = 'SUBSCRIPTION_REQUIRED';
      message = 'An active subscription is required to play and download songs.';
    }
  }

  // Check if user also has a pending support activation request
  const pendingRequest = userId ? await UserSubscription.findOne({
    where: {
      userId,
      status: 'pending'
    },
    order: [['id', 'DESC']]
  }) : null;

  return {
    active_monetization_mode: mode,
    advertisements_enabled: mode === MODE_ADVERTISEMENT ? true : false,
    subscription_enabled: mode === MODE_FREE ? false : true,
    base_currency: 'GBP',
    base_currency_symbol: '£',
    base_subscription_price_gbp: baseMonthlyGbp,
    base_yearly_price_gbp: baseYearlyGbp,
    detected_country: countryPricing.countryCode,
    detected_country_name: countryPricing.countryName,
    detected_country_flag: countryPricing.flag,
    detected_currency: activeCurrency,
    detected_currency_symbol: activeSymbol,
    exchange_rate_from_gbp: Math.round(activeRate * 1000) / 1000,
    subscription_price: localizedMonthlyPrice,
    yearly_subscription_price: localizedYearlyPrice,
    country_package_prices: settings.country_package_prices,
    free_trial_enabled: settings.free_trial_enabled,
    free_trial_days: settings.free_trial_days,
    payment_gateway_enabled: mode === MODE_FREE ? false : Boolean(settings.payment_gateway_enabled),
    latest_android_version: settings.latest_android_version || '1.0.0',
    latest_android_build_number: settings.latest_android_build_number || 37,
    latest_ios_version: settings.latest_ios_version || '1.0.0',
    latest_ios_build_number: settings.latest_ios_build_number || 37,
    play_store_url: settings.play_store_url || '',
    app_store_url: settings.app_store_url || '',
    payment_routing_mode: settings.payment_routing_mode,
    stripe_enabled: mode === MODE_FREE ? false : Boolean(settings.stripe_enabled),
    stripe_publishable_key: settings.stripe_publishable_key,
    stripe_currency: activeCurrency,
    stripe_configured: settings.stripe_configured,
    stripe_mode: settings.stripe_mode,
    revenuecat_enabled: mode === MODE_FREE ? false : Boolean(settings.revenuecat_enabled),
    revenuecat_configured: settings.revenuecat_configured,
    revenuecat_ios_api_key: settings.revenuecat_ios_api_key,
    revenuecat_android_api_key: settings.revenuecat_android_api_key,
    revenuecat_stripe_public_key: settings.revenuecat_stripe_public_key,
    revenuecat_entitlement_id: settings.revenuecat_entitlement_id,
    revenuecat_offering_id: settings.revenuecat_offering_id,
    revenuecat_monthly_product_id: settings.revenuecat_monthly_product_id,
    revenuecat_yearly_product_id: settings.revenuecat_yearly_product_id,
    support_phone: settings.support_phone,
    support_email: settings.support_email,
    support_whatsapp: settings.support_whatsapp,
    support_message: settings.support_message,
    subscription_plans: localizedPlans,
    country_price_matrix: settings.country_price_matrix || buildCountryPriceMatrix(baseMonthlyGbp, baseYearlyGbp, rates),
    subscription_status: subState.subscription_status,
    subscription_expiry_date: subState.subscription_expiry_date,
    userType: subState.userType,
    isActiveSubscriber: isActiveSub,
    isExpiredSubscriber: isExpiredSub,
    isFreeTrial,
    freeTrialDaysRemaining,
    currentSubscription: subState.subscription,
    pendingSupportRequest: pendingRequest ? pendingRequest.toJSON() : null,
    permissions: {
      canPlay,
      canDownload,
      showAds,
      code,
      message
    }
  };
}

module.exports = {
  MODE_ADVERTISEMENT,
  MODE_SUBSCRIPTION,
  MODE_FREE,
  SUPPORTED_COUNTRIES,
  getCurrencyMeta,
  getCountryPricingFor,
  getDefaultCountryPricesMap,
  normalizeCountryPricesMap,
  getExchangeRatesFromGbp,
  convertGbpAmount,
  formatCurrencyAmount,
  buildCountryPriceMatrix,
  ensureMonetizationInitialized,
  invalidateMonetizationCache,
  getMonetizationSettings,
  getStripeSecrets,
  getRevenueCatSecrets,
  updateMonetizationSettings,
  ensureUserLoginFreeTrial,
  expireOverdueSubscriptions,
  getUserSubscriptionState,
  evaluateUserPermissions,
  formatPlanDto
};
