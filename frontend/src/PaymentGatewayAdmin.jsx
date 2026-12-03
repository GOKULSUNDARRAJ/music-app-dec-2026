import { useCallback, useEffect, useState } from 'react';
import api from './api';

const CURRENCY_OPTIONS = [
  { code: 'GBP', label: '🇬🇧 GBP (£) — United Kingdom Pound (Default)' },
  { code: 'EUR', label: '🇪🇺 EUR (€) — Euro' },
  { code: 'USD', label: '🇺🇸 USD ($) — US Dollar' },
  { code: 'INR', label: '🇮🇳 INR (₹) — Indian Rupee' },
  { code: 'CAD', label: '🇨🇦 CAD (CA$) — Canadian Dollar' },
  { code: 'AUD', label: '🇦🇺 AUD (A$) — Australian Dollar' },
  { code: 'SGD', label: '🇸🇬 SGD (S$) — Singapore Dollar' },
  { code: 'AED', label: '🇦🇪 AED — UAE Dirham' }
];

export default function PaymentGatewayAdmin({ onDataChange, onOpenMonetization }) {
  const [data, setData] = useState(null);
  const [isLoading, setIsLoading] = useState(true);
  const [isSaving, setIsSaving] = useState(false);
  const [isTestingStripe, setIsTestingStripe] = useState(false);
  const [isTestingRc, setIsTestingRc] = useState(false);
  const [statusMsg, setStatusMsg] = useState('');
  const [errorMsg, setErrorMsg] = useState('');
  const [stripeTestResult, setStripeTestResult] = useState(null);
  const [rcTestResult, setRcTestResult] = useState(null);

  const [providerTab, setProviderTab] = useState('revenuecat'); // 'revenuecat' | 'stripe' | 'webhooks'
  const [activeStripeKeyTab, setActiveStripeKeyTab] = useState('test'); // 'test' | 'live'
  const [txFilter, setTxFilter] = useState('all'); // 'all' | 'revenuecat' | 'stripe'

  const [showSecrets, setShowSecrets] = useState({
    rcSecret: false,
    rcWebhook: false,
    testSecret: false,
    testWebhook: false,
    liveSecret: false,
    liveWebhook: false
  });

  const [form, setForm] = useState({
    payment_routing_mode: 'hybrid', // 'hybrid' | 'revenuecat' | 'stripe'
    stripe_enabled: true,
    stripe_environment: 'test',
    stripe_currency: 'GBP',
    stripe_test_publishable_key: '',
    stripe_test_secret_key: '',
    stripe_test_webhook_secret: '',
    stripe_live_publishable_key: '',
    stripe_live_secret_key: '',
    stripe_live_webhook_secret: '',
    revenuecat_enabled: true,
    revenuecat_ios_api_key: '',
    revenuecat_android_api_key: '',
    revenuecat_stripe_public_key: '',
    revenuecat_secret_api_key: '',
    revenuecat_webhook_auth_header: '',
    revenuecat_entitlement_id: 'premium',
    revenuecat_offering_id: 'default',
    revenuecat_monthly_product_id: 'aruvi_uk_monthly',
    revenuecat_yearly_product_id: 'aruvi_uk_yearly'
  });

  const showToast = (msg, isError = false) => {
    if (isError) {
      setErrorMsg(msg);
      setStatusMsg('');
    } else {
      setStatusMsg(msg);
      setErrorMsg('');
      setTimeout(() => setStatusMsg(''), 4500);
    }
  };

  const fetchGatewayData = useCallback(async () => {
    try {
      setErrorMsg('');
      const res = await api.get('/admin/payment-gateway');
      if (res.data) {
        setData(res.data);
        const env = res.data.stripe_environment || res.data.stripe_mode || 'test';
        setForm({
          payment_routing_mode: res.data.payment_routing_mode || 'hybrid',
          stripe_enabled: res.data.stripe_enabled !== false,
          stripe_environment: env,
          stripe_currency: res.data.stripe_currency || 'GBP',
          stripe_test_publishable_key: res.data.stripe_test_publishable_key || '',
          stripe_test_secret_key: res.data.stripe_test_secret_key || '',
          stripe_test_webhook_secret: res.data.stripe_test_webhook_secret || '',
          stripe_live_publishable_key: res.data.stripe_live_publishable_key || '',
          stripe_live_secret_key: res.data.stripe_live_secret_key || '',
          stripe_live_webhook_secret: res.data.stripe_live_webhook_secret || '',
          revenuecat_enabled: res.data.revenuecat_enabled !== false,
          revenuecat_ios_api_key: res.data.revenuecat_ios_api_key || '',
          revenuecat_android_api_key: res.data.revenuecat_android_api_key || '',
          revenuecat_stripe_public_key: res.data.revenuecat_stripe_public_key || '',
          revenuecat_secret_api_key: res.data.revenuecat_secret_api_key || '',
          revenuecat_webhook_auth_header: res.data.revenuecat_webhook_auth_header || '',
          revenuecat_entitlement_id: res.data.revenuecat_entitlement_id || 'premium',
          revenuecat_offering_id: res.data.revenuecat_offering_id || 'default',
          revenuecat_monthly_product_id: res.data.revenuecat_monthly_product_id || 'aruvi_uk_monthly',
          revenuecat_yearly_product_id: res.data.revenuecat_yearly_product_id || 'aruvi_uk_yearly'
        });
        if (env === 'live' || env === 'test') {
          setActiveStripeKeyTab(env);
        }
      }
    } catch (err) {
      setErrorMsg(err.response?.data?.message || 'Failed to load UK Payment Gateway settings.');
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    fetchGatewayData();
  }, [fetchGatewayData]);

  const handleSave = async (overridePatch = null) => {
    try {
      setIsSaving(true);
      setErrorMsg('');
      const payload = overridePatch ? { ...form, ...overridePatch } : { ...form };
      const res = await api.put('/admin/payment-gateway', payload);
      showToast(res.data?.message || 'UK Payment Gateway (RevenueCat + Stripe) saved successfully.');
      await fetchGatewayData();
      if (onDataChange) onDataChange();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to save Payment Gateway settings.', true);
    } finally {
      setIsSaving(false);
    }
  };

  const handleTestRevenueCat = async () => {
    try {
      setIsTestingRc(true);
      setRcTestResult(null);
      const res = await api.post('/admin/payment-gateway/test-revenuecat', {
        secretApiKey: form.revenuecat_secret_api_key,
        iosApiKey: form.revenuecat_ios_api_key,
        androidApiKey: form.revenuecat_android_api_key
      });
      setRcTestResult({ ok: true, ...res.data });
    } catch (err) {
      setRcTestResult({
        ok: false,
        message: err.response?.data?.message || 'RevenueCat API verification failed.'
      });
    } finally {
      setIsTestingRc(false);
    }
  };

  const handleTestStripe = async (targetTab = null) => {
    const modeToTest = targetTab || (form.stripe_environment === 'sandbox' ? 'sandbox' : activeStripeKeyTab);
    const secretToTest =
      modeToTest === 'live'
        ? form.stripe_live_secret_key
        : modeToTest === 'test'
          ? form.stripe_test_secret_key
          : '';

    try {
      setIsTestingStripe(true);
      setStripeTestResult(null);
      const res = await api.post('/admin/payment-gateway/test', {
        environment: modeToTest,
        secretKey: secretToTest
      });
      setStripeTestResult({ ok: true, ...res.data });
    } catch (err) {
      setStripeTestResult({
        ok: false,
        message: err.response?.data?.message || 'Stripe API connection test failed.'
      });
    } finally {
      setIsTestingStripe(false);
    }
  };

  const copyToClipboard = async (text, label) => {
    try {
      await navigator.clipboard.writeText(text);
      showToast(`${label} copied to clipboard.`);
    } catch (_) {
      showToast(`Could not copy ${label}.`, true);
    }
  };

  if (isLoading) {
    return (
      <div style={{ padding: '40px', textAlign: 'center', color: '#64748b', fontWeight: 600 }}>
        Loading UK Payment Gateway (RevenueCat + Stripe)...
      </div>
    );
  }

  const isFreeMode = data?.active_monetization_mode === 'FREE';
  const routingMode = form.payment_routing_mode || 'hybrid';
  const currentStripeEnv = form.stripe_environment || 'test';
  const stats = data?.stats || {};
  const allTransactions = Array.isArray(data?.transactions) ? data.transactions : [];
  const filteredTransactions = allTransactions.filter(tx => {
    const prov = String(tx.paymentProvider || '').toLowerCase();
    if (txFilter === 'revenuecat') return prov.startsWith('revenuecat') || prov === 'apple_iap' || prov === 'google_play';
    if (txFilter === 'stripe') return prov === 'stripe';
    return true;
  });

  const stripeWebhookUrl = data?.webhook_url || 'https://aruvi.thirai.net/api/monetization/stripe/webhook';
  const rcWebhookUrl = data?.revenuecat_webhook_url || 'https://aruvi.thirai.net/api/monetization/revenuecat/webhook';
  const returnUrl = data?.checkout_return_url || 'https://aruvi.thirai.net/api/monetization/stripe/checkout-return';

  const getKeyBadge = (val, expectedPrefix) => {
    const clean = String(val || '').trim();
    if (!clean) return { text: 'Not Set', bg: '#f1f5f9', color: '#64748b' };
    const prefixes = Array.isArray(expectedPrefix) ? expectedPrefix : [expectedPrefix];
    if (prefixes.some(p => clean.startsWith(p))) {
      return { text: 'Valid Format', bg: '#dcfce7', color: '#166534' };
    }
    return { text: 'Check Prefix', bg: '#fef3c7', color: '#92400e' };
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '24px', maxWidth: '1340px' }}>
      {/* UK RevenueCat + Stripe Hero Banner */}
      <div
        style={{
          background: 'linear-gradient(135deg, #0f172a 0%, #312e81 52%, #e11d48 100%)',
          borderRadius: '18px',
          padding: '26px 30px',
          color: '#fff',
          display: 'flex',
          justifyContent: 'space-between',
          alignItems: 'center',
          flexWrap: 'wrap',
          gap: '18px',
          boxShadow: '0 14px 32px rgba(15, 23, 42, 0.24)'
        }}
      >
        <div style={{ maxWidth: '740px' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '10px', flexWrap: 'wrap' }}>
            <span style={{ fontSize: '22px' }}>🇬🇧</span>
            <h2 style={{ margin: 0, fontSize: '22px', fontWeight: 800 }}>
              UK Payment Gateway: RevenueCat + Stripe (£ GBP)
            </h2>
            <span
              style={{
                padding: '4px 12px',
                borderRadius: '999px',
                fontSize: '11.5px',
                fontWeight: 800,
                background: isFreeMode ? 'rgba(239, 68, 68, 0.28)' : 'rgba(16, 185, 129, 0.28)',
                border: '1px solid rgba(255,255,255,0.28)',
                color: '#fff'
              }}
            >
              {isFreeMode
                ? 'PAUSED (ALL FREE MODE)'
                : routingMode === 'hybrid'
                  ? 'ACTIVE: REVENUECAT + STRIPE HYBRID (UK)'
                  : routingMode === 'revenuecat'
                    ? 'ACTIVE: REVENUECAT IAP ONLY'
                    : 'ACTIVE: STRIPE UK CHECKOUT ONLY'}
            </span>
          </div>
          <p style={{ margin: '8px 0 0 0', fontSize: '13.5px', color: 'rgba(255,255,255,0.88)', lineHeight: 1.5 }}>
            Unified UK (£ GBP) subscription billing: <strong>RevenueCat</strong> powers native Apple App Store (StoreKit 2) & Google Play in-app subscriptions, while <strong>Stripe UK</strong> powers Web Billing, Apple Pay, Google Pay & Card Checkout — all synced into one Aruvi Premium entitlement.
          </p>
        </div>

        <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap' }}>
          {[
            { label: 'REVENUECAT SUBS', value: stats.totalRevenueCatTransactions || 0 },
            { label: 'STRIPE UK SESSIONS', value: stats.totalStripeTransactions || 0 },
            { label: 'VERIFIED PAID', value: stats.verifiedStripePayments || 0 }
          ].map(item => (
            <div
              key={item.label}
              style={{
                background: 'rgba(255,255,255,0.13)',
                border: '1px solid rgba(255,255,255,0.22)',
                borderRadius: '12px',
                padding: '10px 16px',
                minWidth: '132px',
                textAlign: 'center'
              }}
            >
              <div style={{ fontSize: '10.5px', fontWeight: 700, opacity: 0.85, letterSpacing: '0.05em' }}>
                {item.label}
              </div>
              <div style={{ fontSize: '22px', fontWeight: 900, marginTop: '2px' }}>{item.value}</div>
            </div>
          ))}
        </div>
      </div>

      {/* Toast Banners */}
      {statusMsg && (
        <div style={{ padding: '13px 18px', borderRadius: '12px', background: '#ecfdf5', border: '1px solid #6ee7b7', color: '#065f46', fontWeight: 700, fontSize: '13.5px' }}>
          ✓ {statusMsg}
        </div>
      )}
      {errorMsg && (
        <div style={{ padding: '13px 18px', borderRadius: '12px', background: '#fef2f2', border: '1px solid #fca5a5', color: '#991b1b', fontWeight: 700, fontSize: '13.5px' }}>
          ⚠ {errorMsg}
        </div>
      )}

      {isFreeMode && (
        <div
          style={{
            padding: '14px 18px',
            borderRadius: '12px',
            background: '#eff6ff',
            border: '1px solid #93c5fd',
            color: '#1e3a8a',
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            gap: '12px',
            flexWrap: 'wrap'
          }}
        >
          <div style={{ fontSize: '13px', fontWeight: 600 }}>
            <strong>All Free Mode is currently active:</strong> Configure and test your RevenueCat & Stripe UK keys below; live purchases automatically activate when you switch Monetization to Advertisement Mode or Subscription Mode.
          </div>
          {onOpenMonetization && (
            <button
              type="button"
              onClick={onOpenMonetization}
              style={{
                padding: '7px 14px',
                borderRadius: '8px',
                border: '1px solid #2563eb',
                background: '#2563eb',
                color: '#fff',
                fontWeight: 700,
                fontSize: '12px',
                cursor: 'pointer'
              }}
            >
              Open Monetization →
            </button>
          )}
        </div>
      )}

      {/* 1. UK Billing Routing Architecture */}
      <div style={{ background: '#fff', borderRadius: '16px', padding: '24px', border: '1px solid #e2e8f0' }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '12px', marginBottom: '16px' }}>
          <div>
            <h3 style={{ margin: 0, fontSize: '17px', fontWeight: 800, color: '#0f172a' }}>
              1. UK Billing Architecture (RevenueCat + Stripe Routing)
            </h3>
            <p style={{ margin: '4px 0 0 0', fontSize: '12.5px', color: '#64748b' }}>
              Choose how iOS (iPhone), Android, and Web UK (£ GBP) subscription checkouts are routed.
            </p>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
            <label style={{ fontSize: '12.5px', fontWeight: 700, color: '#334155' }}>Primary Currency:</label>
            <select
              value={form.stripe_currency}
              onChange={e => setForm(prev => ({ ...prev, stripe_currency: e.target.value }))}
              style={{
                padding: '8px 12px',
                borderRadius: '9px',
                border: '1px solid #cbd5e1',
                fontWeight: 700,
                fontSize: '12.5px',
                background: '#f8fafc',
                color: '#0f172a'
              }}
            >
              {CURRENCY_OPTIONS.map(c => (
                <option key={c.code} value={c.code}>{c.label}</option>
              ))}
            </select>
          </div>
        </div>

        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(270px, 1fr))', gap: '14px' }}>
          {[
            {
              id: 'hybrid',
              title: 'RevenueCat + Stripe Hybrid (UK Recommended)',
              badge: 'RECOMMENDED',
              border: '#e11d48',
              bg: '#fff1f2',
              desc: 'Uses RevenueCat native Apple StoreKit 2 / Google Play IAP when SDK keys are configured, and seamlessly offers/falls back to Stripe UK (£ GBP) Checkout for Web & direct card payments.'
            },
            {
              id: 'revenuecat',
              title: 'RevenueCat In-App Purchases Only',
              badge: 'iOS + ANDROID IAP',
              border: '#7c3aed',
              bg: '#f5f3ff',
              desc: 'Routes mobile purchases strictly through RevenueCat (Apple App Store & Google Play Billing in £ GBP) with native Restore Purchases.'
            },
            {
              id: 'stripe',
              title: 'Stripe UK Checkout Only',
              badge: 'STRIPE £ GBP',
              border: '#4f46e5',
              bg: '#eef2ff',
              desc: 'Routes subscription upgrades directly through Stripe Checkout (£ GBP Cards, Apple Pay, Google Pay & Link).'
            }
          ].map(card => {
            const selected = routingMode === card.id;
            return (
              <div
                key={card.id}
                onClick={() => setForm(prev => ({ ...prev, payment_routing_mode: card.id }))}
                style={{
                  padding: '18px',
                  borderRadius: '14px',
                  border: selected ? `2px solid ${card.border}` : '1px solid #e2e8f0',
                  background: selected ? card.bg : '#fff',
                  cursor: 'pointer'
                }}
              >
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '8px' }}>
                  <span style={{ fontWeight: 800, fontSize: '14.5px', color: '#0f172a' }}>{card.title}</span>
                  <span
                    style={{
                      padding: '3px 9px',
                      borderRadius: '999px',
                      fontSize: '10.5px',
                      fontWeight: 800,
                      background: selected ? card.border : '#f1f5f9',
                      color: selected ? '#fff' : '#475569'
                    }}
                  >
                    {selected ? 'SELECTED' : card.badge}
                  </span>
                </div>
                <p style={{ margin: '8px 0 0 0', fontSize: '12.5px', color: '#475569', lineHeight: 1.5 }}>
                  {card.desc}
                </p>
              </div>
            );
          })}
        </div>
      </div>

      {/* 2. Provider Configuration Sub-Tabs */}
      <div style={{ background: '#fff', borderRadius: '16px', padding: '24px', border: '1px solid #e2e8f0' }}>
        <div style={{ display: 'flex', gap: '10px', flexWrap: 'wrap', borderBottom: '2px solid #f1f5f9', paddingBottom: '14px', marginBottom: '22px' }}>
          {[
            { id: 'revenuecat', label: '🐾 RevenueCat SDK & Products (iOS / Android / Stripe Bridge)' },
            { id: 'stripe', label: '💳 Stripe UK API Keys (£ GBP Test & Live)' },
            { id: 'webhooks', label: '🔗 Webhooks & UK Setup Checklist' }
          ].map(tab => (
            <button
              key={tab.id}
              type="button"
              onClick={() => setProviderTab(tab.id)}
              style={{
                padding: '10px 18px',
                borderRadius: '10px',
                border: 'none',
                fontWeight: 800,
                fontSize: '13px',
                cursor: 'pointer',
                background: providerTab === tab.id ? '#0f172a' : '#f1f5f9',
                color: providerTab === tab.id ? '#fff' : '#475569'
              }}
            >
              {tab.label}
            </button>
          ))}
        </div>

        {/* SUB-TAB A: REVENUECAT */}
        {providerTab === 'revenuecat' && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '18px' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '12px' }}>
              <div>
                <h4 style={{ margin: 0, fontSize: '16px', fontWeight: 800, color: '#0f172a' }}>
                  RevenueCat API Keys & UK Store Product Identifiers
                </h4>
                <p style={{ margin: '4px 0 0 0', fontSize: '12.5px', color: '#64748b' }}>
                  Copy your Public SDK Keys from RevenueCat Dashboard → Project Settings → API Keys. Mobile apps load these dynamically on launch.
                </p>
              </div>

              <button
                type="button"
                onClick={() => setForm(prev => ({ ...prev, revenuecat_enabled: !prev.revenuecat_enabled }))}
                style={{
                  padding: '8px 16px',
                  borderRadius: '999px',
                  border: 'none',
                  fontWeight: 800,
                  fontSize: '12px',
                  cursor: 'pointer',
                  background: form.revenuecat_enabled ? '#e11d48' : '#94a3b8',
                  color: '#fff'
                }}
              >
                {form.revenuecat_enabled ? '● REVENUECAT ENABLED' : '○ REVENUECAT DISABLED'}
              </button>
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(300px, 1fr))', gap: '16px' }}>
              <div>
                <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '6px' }}>
                  <label style={{ fontSize: '13px', fontWeight: 700, color: '#1e293b' }}>
                    iOS App Store Public SDK Key (Apple)
                  </label>
                  {(() => {
                    const b = getKeyBadge(form.revenuecat_ios_api_key, 'appl_');
                    return <span style={{ fontSize: '11px', fontWeight: 800, padding: '2px 8px', borderRadius: '999px', background: b.bg, color: b.color }}>{b.text}</span>;
                  })()}
                </div>
                <input
                  type="text"
                  placeholder="appl_..."
                  value={form.revenuecat_ios_api_key}
                  onChange={e => setForm(prev => ({ ...prev, revenuecat_ios_api_key: e.target.value }))}
                  style={{ width: '100%', padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                />
              </div>

              <div>
                <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '6px' }}>
                  <label style={{ fontSize: '13px', fontWeight: 700, color: '#1e293b' }}>
                    Android Google Play Public SDK Key
                  </label>
                  {(() => {
                    const b = getKeyBadge(form.revenuecat_android_api_key, 'goog_');
                    return <span style={{ fontSize: '11px', fontWeight: 800, padding: '2px 8px', borderRadius: '999px', background: b.bg, color: b.color }}>{b.text}</span>;
                  })()}
                </div>
                <input
                  type="text"
                  placeholder="goog_..."
                  value={form.revenuecat_android_api_key}
                  onChange={e => setForm(prev => ({ ...prev, revenuecat_android_api_key: e.target.value }))}
                  style={{ width: '100%', padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                />
              </div>
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(300px, 1fr))', gap: '16px' }}>
              <div>
                <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '6px' }}>
                  <label style={{ fontSize: '13px', fontWeight: 700, color: '#1e293b' }}>
                    RevenueCat Secret REST API Key (V1 Server Verification)
                  </label>
                  {(() => {
                    const b = getKeyBadge(form.revenuecat_secret_api_key, 'sk_');
                    return <span style={{ fontSize: '11px', fontWeight: 800, padding: '2px 8px', borderRadius: '999px', background: b.bg, color: b.color }}>{b.text}</span>;
                  })()}
                </div>
                <div style={{ display: 'flex', gap: '8px' }}>
                  <input
                    type={showSecrets.rcSecret ? 'text' : 'password'}
                    placeholder="sk_..."
                    value={form.revenuecat_secret_api_key}
                    onChange={e => setForm(prev => ({ ...prev, revenuecat_secret_api_key: e.target.value }))}
                    style={{ flex: 1, padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                  />
                  <button
                    type="button"
                    onClick={() => setShowSecrets(s => ({ ...s, rcSecret: !s.rcSecret }))}
                    style={{ padding: '0 14px', borderRadius: '10px', border: '1px solid #cbd5e1', background: '#f8fafc', fontWeight: 700, fontSize: '12px', cursor: 'pointer' }}
                  >
                    {showSecrets.rcSecret ? 'Hide' : 'Show'}
                  </button>
                </div>
              </div>

              <div>
                <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '6px' }}>
                  <label style={{ fontSize: '13px', fontWeight: 700, color: '#1e293b' }}>
                    RevenueCat Stripe / Web Billing Public Key (Optional)
                  </label>
                  {(() => {
                    const b = getKeyBadge(form.revenuecat_stripe_public_key, ['strp_', 'rcb_']);
                    return <span style={{ fontSize: '11px', fontWeight: 800, padding: '2px 8px', borderRadius: '999px', background: b.bg, color: b.color }}>{b.text}</span>;
                  })()}
                </div>
                <input
                  type="text"
                  placeholder="strp_... or rcb_..."
                  value={form.revenuecat_stripe_public_key}
                  onChange={e => setForm(prev => ({ ...prev, revenuecat_stripe_public_key: e.target.value }))}
                  style={{ width: '100%', padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                />
              </div>
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: '14px' }}>
              <div>
                <label style={{ display: 'block', fontSize: '12.5px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                  Entitlement Identifier
                </label>
                <input
                  type="text"
                  placeholder="premium"
                  value={form.revenuecat_entitlement_id}
                  onChange={e => setForm(prev => ({ ...prev, revenuecat_entitlement_id: e.target.value }))}
                  style={{ width: '100%', padding: '10px 12px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                />
              </div>

              <div>
                <label style={{ display: 'block', fontSize: '12.5px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                  Offering Identifier
                </label>
                <input
                  type="text"
                  placeholder="default"
                  value={form.revenuecat_offering_id}
                  onChange={e => setForm(prev => ({ ...prev, revenuecat_offering_id: e.target.value }))}
                  style={{ width: '100%', padding: '10px 12px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                />
              </div>

              <div>
                <label style={{ display: 'block', fontSize: '12.5px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                  UK Monthly Product ID
                </label>
                <input
                  type="text"
                  placeholder="aruvi_uk_monthly"
                  value={form.revenuecat_monthly_product_id}
                  onChange={e => setForm(prev => ({ ...prev, revenuecat_monthly_product_id: e.target.value }))}
                  style={{ width: '100%', padding: '10px 12px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                />
              </div>

              <div>
                <label style={{ display: 'block', fontSize: '12.5px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                  UK Yearly Product ID
                </label>
                <input
                  type="text"
                  placeholder="aruvi_uk_yearly"
                  value={form.revenuecat_yearly_product_id}
                  onChange={e => setForm(prev => ({ ...prev, revenuecat_yearly_product_id: e.target.value }))}
                  style={{ width: '100%', padding: '10px 12px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                />
              </div>
            </div>

            <div>
              <label style={{ display: 'block', fontSize: '12.5px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                RevenueCat Webhook Authorization Header Secret (Optional)
              </label>
              <div style={{ display: 'flex', gap: '8px' }}>
                <input
                  type={showSecrets.rcWebhook ? 'text' : 'password'}
                  placeholder="Bearer secret configured in RevenueCat → Integrations → Webhooks"
                  value={form.revenuecat_webhook_auth_header}
                  onChange={e => setForm(prev => ({ ...prev, revenuecat_webhook_auth_header: e.target.value }))}
                  style={{ flex: 1, padding: '10px 12px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                />
                <button
                  type="button"
                  onClick={() => setShowSecrets(s => ({ ...s, rcWebhook: !s.rcWebhook }))}
                  style={{ padding: '0 14px', borderRadius: '10px', border: '1px solid #cbd5e1', background: '#f8fafc', fontWeight: 700, fontSize: '12px', cursor: 'pointer' }}
                >
                  {showSecrets.rcWebhook ? 'Hide' : 'Show'}
                </button>
              </div>
            </div>

            {rcTestResult && (
              <div
                style={{
                  padding: '14px 18px',
                  borderRadius: '12px',
                  background: rcTestResult.ok ? '#f0fdf4' : '#fef2f2',
                  border: rcTestResult.ok ? '1px solid #86efac' : '1px solid #fca5a5',
                  color: rcTestResult.ok ? '#14532d' : '#991b1b'
                }}
              >
                <div style={{ fontWeight: 800, fontSize: '13.5px' }}>
                  {rcTestResult.ok ? '✓ RevenueCat Connection Verified' : '✕ RevenueCat Connection Failed'}
                </div>
                <div style={{ fontSize: '12.5px', marginTop: '4px' }}>{rcTestResult.message}</div>
              </div>
            )}

            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '12px', flexWrap: 'wrap', paddingTop: '12px', borderTop: '1px solid #f1f5f9' }}>
              <button
                type="button"
                disabled={isTestingRc || isSaving}
                onClick={handleTestRevenueCat}
                style={{
                  padding: '11px 20px',
                  borderRadius: '10px',
                  border: '1px solid #e11d48',
                  background: '#fff1f2',
                  color: '#be123c',
                  fontWeight: 800,
                  fontSize: '13px',
                  cursor: 'pointer'
                }}
              >
                {isTestingRc ? 'Testing RevenueCat API...' : 'Test RevenueCat Connection'}
              </button>

              <button
                type="button"
                disabled={isSaving}
                onClick={() => handleSave()}
                style={{
                  padding: '11px 24px',
                  borderRadius: '10px',
                  border: 'none',
                  background: '#0f172a',
                  color: '#fff',
                  fontWeight: 800,
                  fontSize: '13.5px',
                  cursor: 'pointer'
                }}
              >
                {isSaving ? 'Saving...' : 'Save RevenueCat & Gateway Settings'}
              </button>
            </div>
          </div>
        )}

        {/* SUB-TAB B: STRIPE UK */}
        {providerTab === 'stripe' && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '18px' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '12px' }}>
              <div>
                <h4 style={{ margin: 0, fontSize: '16px', fontWeight: 800, color: '#0f172a' }}>
                  Stripe UK (£ GBP) Environment & API Credentials
                </h4>
                <p style={{ margin: '4px 0 0 0', fontSize: '12.5px', color: '#64748b' }}>
                  Used for UK Web / Card / Apple Pay / Google Pay Checkout and connected into RevenueCat Stripe Billing.
                </p>
              </div>

              <div style={{ display: 'flex', gap: '10px', alignItems: 'center', flexWrap: 'wrap' }}>
                <select
                  value={currentStripeEnv}
                  onChange={e => {
                    const v = e.target.value;
                    setForm(prev => ({ ...prev, stripe_environment: v }));
                    if (v === 'live' || v === 'test') setActiveStripeKeyTab(v);
                  }}
                  style={{ padding: '8px 12px', borderRadius: '9px', border: '1px solid #cbd5e1', fontWeight: 700, fontSize: '12.5px', background: '#f8fafc' }}
                >
                  <option value="test">Stripe Test Mode (sk_test_)</option>
                  <option value="live">Stripe Live Mode (sk_live_)</option>
                  <option value="sandbox">Built-in Demo Sandbox</option>
                </select>

                <button
                  type="button"
                  onClick={() => setForm(prev => ({ ...prev, stripe_enabled: !prev.stripe_enabled }))}
                  style={{
                    padding: '8px 16px',
                    borderRadius: '999px',
                    border: 'none',
                    fontWeight: 800,
                    fontSize: '12px',
                    cursor: 'pointer',
                    background: form.stripe_enabled ? '#635bff' : '#94a3b8',
                    color: '#fff'
                  }}
                >
                  {form.stripe_enabled ? '● STRIPE ENABLED' : '○ STRIPE DISABLED'}
                </button>
              </div>
            </div>

            <div style={{ display: 'flex', gap: '8px', background: '#f1f5f9', padding: '4px', borderRadius: '10px', alignSelf: 'flex-start' }}>
              <button
                type="button"
                onClick={() => setActiveStripeKeyTab('test')}
                style={{
                  padding: '8px 16px',
                  borderRadius: '8px',
                  border: 'none',
                  fontWeight: 800,
                  fontSize: '12.5px',
                  cursor: 'pointer',
                  background: activeStripeKeyTab === 'test' ? '#fff' : 'transparent',
                  color: activeStripeKeyTab === 'test' ? '#b45309' : '#64748b'
                }}
              >
                Test Keys (pk_test_ / sk_test_)
              </button>
              <button
                type="button"
                onClick={() => setActiveStripeKeyTab('live')}
                style={{
                  padding: '8px 16px',
                  borderRadius: '8px',
                  border: 'none',
                  fontWeight: 800,
                  fontSize: '12.5px',
                  cursor: 'pointer',
                  background: activeStripeKeyTab === 'live' ? '#fff' : 'transparent',
                  color: activeStripeKeyTab === 'live' ? '#047857' : '#64748b'
                }}
              >
                Live UK Keys (pk_live_ / sk_live_)
              </button>
            </div>

            {activeStripeKeyTab === 'test' ? (
              <div style={{ display: 'flex', flexDirection: 'column', gap: '14px' }}>
                <div>
                  <label style={{ display: 'block', fontSize: '13px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                    Test Publishable Key
                  </label>
                  <input
                    type="text"
                    placeholder="pk_test_51..."
                    value={form.stripe_test_publishable_key}
                    onChange={e => setForm(prev => ({ ...prev, stripe_test_publishable_key: e.target.value }))}
                    style={{ width: '100%', padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                  />
                </div>
                <div>
                  <label style={{ display: 'block', fontSize: '13px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                    Test Secret Key
                  </label>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    <input
                      type={showSecrets.testSecret ? 'text' : 'password'}
                      placeholder="sk_test_51..."
                      value={form.stripe_test_secret_key}
                      onChange={e => setForm(prev => ({ ...prev, stripe_test_secret_key: e.target.value }))}
                      style={{ flex: 1, padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                    />
                    <button
                      type="button"
                      onClick={() => setShowSecrets(s => ({ ...s, testSecret: !s.testSecret }))}
                      style={{ padding: '0 14px', borderRadius: '10px', border: '1px solid #cbd5e1', background: '#f8fafc', fontWeight: 700, fontSize: '12px', cursor: 'pointer' }}
                    >
                      {showSecrets.testSecret ? 'Hide' : 'Show'}
                    </button>
                  </div>
                </div>
                <div>
                  <label style={{ display: 'block', fontSize: '13px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                    Test Webhook Signing Secret
                  </label>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    <input
                      type={showSecrets.testWebhook ? 'text' : 'password'}
                      placeholder="whsec_..."
                      value={form.stripe_test_webhook_secret}
                      onChange={e => setForm(prev => ({ ...prev, stripe_test_webhook_secret: e.target.value }))}
                      style={{ flex: 1, padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                    />
                    <button
                      type="button"
                      onClick={() => setShowSecrets(s => ({ ...s, testWebhook: !s.testWebhook }))}
                      style={{ padding: '0 14px', borderRadius: '10px', border: '1px solid #cbd5e1', background: '#f8fafc', fontWeight: 700, fontSize: '12px', cursor: 'pointer' }}
                    >
                      {showSecrets.testWebhook ? 'Hide' : 'Show'}
                    </button>
                  </div>
                </div>
              </div>
            ) : (
              <div style={{ display: 'flex', flexDirection: 'column', gap: '14px' }}>
                <div>
                  <label style={{ display: 'block', fontSize: '13px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                    Live UK Publishable Key
                  </label>
                  <input
                    type="text"
                    placeholder="pk_live_51..."
                    value={form.stripe_live_publishable_key}
                    onChange={e => setForm(prev => ({ ...prev, stripe_live_publishable_key: e.target.value }))}
                    style={{ width: '100%', padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                  />
                </div>
                <div>
                  <label style={{ display: 'block', fontSize: '13px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                    Live UK Secret Key
                  </label>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    <input
                      type={showSecrets.liveSecret ? 'text' : 'password'}
                      placeholder="sk_live_51..."
                      value={form.stripe_live_secret_key}
                      onChange={e => setForm(prev => ({ ...prev, stripe_live_secret_key: e.target.value }))}
                      style={{ flex: 1, padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                    />
                    <button
                      type="button"
                      onClick={() => setShowSecrets(s => ({ ...s, liveSecret: !s.liveSecret }))}
                      style={{ padding: '0 14px', borderRadius: '10px', border: '1px solid #cbd5e1', background: '#f8fafc', fontWeight: 700, fontSize: '12px', cursor: 'pointer' }}
                    >
                      {showSecrets.liveSecret ? 'Hide' : 'Show'}
                    </button>
                  </div>
                </div>
                <div>
                  <label style={{ display: 'block', fontSize: '13px', fontWeight: 700, color: '#1e293b', marginBottom: '6px' }}>
                    Live Webhook Signing Secret
                  </label>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    <input
                      type={showSecrets.liveWebhook ? 'text' : 'password'}
                      placeholder="whsec_..."
                      value={form.stripe_live_webhook_secret}
                      onChange={e => setForm(prev => ({ ...prev, stripe_live_webhook_secret: e.target.value }))}
                      style={{ flex: 1, padding: '11px 14px', borderRadius: '10px', border: '1px solid #cbd5e1', fontFamily: 'monospace', fontSize: '13px' }}
                    />
                    <button
                      type="button"
                      onClick={() => setShowSecrets(s => ({ ...s, liveWebhook: !s.liveWebhook }))}
                      style={{ padding: '0 14px', borderRadius: '10px', border: '1px solid #cbd5e1', background: '#f8fafc', fontWeight: 700, fontSize: '12px', cursor: 'pointer' }}
                    >
                      {showSecrets.liveWebhook ? 'Hide' : 'Show'}
                    </button>
                  </div>
                </div>
              </div>
            )}

            {stripeTestResult && (
              <div
                style={{
                  padding: '14px 18px',
                  borderRadius: '12px',
                  background: stripeTestResult.ok ? '#f0fdf4' : '#fef2f2',
                  border: stripeTestResult.ok ? '1px solid #86efac' : '1px solid #fca5a5',
                  color: stripeTestResult.ok ? '#14532d' : '#991b1b'
                }}
              >
                <div style={{ fontWeight: 800, fontSize: '13.5px' }}>
                  {stripeTestResult.ok ? '✓ Stripe UK Connection Verified' : '✕ Stripe Connection Failed'}
                </div>
                <div style={{ fontSize: '12.5px', marginTop: '4px' }}>{stripeTestResult.message}</div>
              </div>
            )}

            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '12px', flexWrap: 'wrap', paddingTop: '12px', borderTop: '1px solid #f1f5f9' }}>
              <button
                type="button"
                disabled={isTestingStripe || isSaving}
                onClick={() => handleTestStripe(activeStripeKeyTab)}
                style={{
                  padding: '11px 20px',
                  borderRadius: '10px',
                  border: '1px solid #635bff',
                  background: '#f5f3ff',
                  color: '#4f46e5',
                  fontWeight: 800,
                  fontSize: '13px',
                  cursor: 'pointer'
                }}
              >
                {isTestingStripe ? 'Testing Stripe API...' : `Test Stripe ${activeStripeKeyTab === 'live' ? 'Live' : 'Test'} Key`}
              </button>

              <button
                type="button"
                disabled={isSaving}
                onClick={() => handleSave()}
                style={{
                  padding: '11px 24px',
                  borderRadius: '10px',
                  border: 'none',
                  background: '#635bff',
                  color: '#fff',
                  fontWeight: 800,
                  fontSize: '13.5px',
                  cursor: 'pointer'
                }}
              >
                {isSaving ? 'Saving...' : 'Save Stripe UK & Gateway Settings'}
              </button>
            </div>
          </div>
        )}

        {/* SUB-TAB C: WEBHOOKS & UK SETUP GUIDE */}
        {providerTab === 'webhooks' && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(320px, 1fr))', gap: '14px' }}>
              {[
                { title: 'RevenueCat Webhook Endpoint (POST)', url: rcWebhookUrl, label: 'RevenueCat Webhook URL' },
                { title: 'Stripe UK Webhook Endpoint (POST)', url: stripeWebhookUrl, label: 'Stripe Webhook URL' },
                { title: 'Mobile Checkout Return URL', url: returnUrl, label: 'Return URL' }
              ].map(item => (
                <div key={item.title} style={{ padding: '14px', borderRadius: '12px', background: '#f8fafc', border: '1px solid #e2e8f0' }}>
                  <div style={{ fontSize: '12px', fontWeight: 800, color: '#334155', marginBottom: '6px' }}>{item.title}</div>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    <input
                      type="text"
                      readOnly
                      value={item.url}
                      style={{ flex: 1, padding: '9px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', background: '#fff', fontFamily: 'monospace', fontSize: '12px' }}
                    />
                    <button
                      type="button"
                      onClick={() => copyToClipboard(item.url, item.label)}
                      style={{ padding: '9px 14px', borderRadius: '8px', border: 'none', background: '#0f172a', color: '#fff', fontWeight: 700, fontSize: '12px', cursor: 'pointer' }}
                    >
                      Copy
                    </button>
                  </div>
                </div>
              ))}
            </div>

            <div style={{ padding: '16px 18px', borderRadius: '12px', background: '#f8fafc', border: '1px solid #e2e8f0', fontSize: '13px', color: '#334155', lineHeight: 1.65 }}>
              <div style={{ fontWeight: 800, color: '#0f172a', marginBottom: '6px' }}>
                🇬🇧 How RevenueCat + Stripe UK Works Together:
              </div>
              <ol style={{ margin: 0, paddingLeft: '20px' }}>
                <li>In <strong>RevenueCat Dashboard</strong>, create an Entitlement named <code>{form.revenuecat_entitlement_id || 'premium'}</code> and attach your iOS App Store, Google Play, and Stripe (£ GBP) products (<code>{form.revenuecat_monthly_product_id}</code> & <code>{form.revenuecat_yearly_product_id}</code>).</li>
                <li>Paste your <code>appl_...</code> (iOS), <code>goog_...</code> (Android), and <code>sk_...</code> (Secret V1) keys in the <strong>RevenueCat SDK</strong> tab above.</li>
                <li>Paste your UK Stripe <code>pk_live_...</code> / <code>sk_live_...</code> (or Test) keys in the <strong>Stripe UK</strong> tab above.</li>
                <li>Add the <strong>RevenueCat Webhook URL</strong> in RevenueCat → Integrations → Webhooks so renewals, cancellations, and Stripe Web Billing events sync automatically 24/7.</li>
              </ol>
            </div>
          </div>
        )}
      </div>

      {/* 3. Unified RevenueCat + Stripe Transactions Log */}
      <div style={{ background: '#fff', borderRadius: '16px', padding: '24px', border: '1px solid #e2e8f0' }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '12px', marginBottom: '16px' }}>
          <h3 style={{ margin: 0, fontSize: '17px', fontWeight: 800, color: '#0f172a' }}>
            3. RevenueCat & Stripe UK Transactions ({filteredTransactions.length})
          </h3>

          <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
            {[
              { id: 'all', label: `All (${allTransactions.length})` },
              { id: 'revenuecat', label: `RevenueCat IAP (${stats.totalRevenueCatTransactions || 0})` },
              { id: 'stripe', label: `Stripe UK (${stats.totalStripeTransactions || 0})` }
            ].map(f => (
              <button
                key={f.id}
                type="button"
                onClick={() => setTxFilter(f.id)}
                style={{
                  padding: '6px 13px',
                  borderRadius: '999px',
                  border: txFilter === f.id ? '2px solid #0f172a' : '1px solid #cbd5e1',
                  background: txFilter === f.id ? '#0f172a' : '#fff',
                  color: txFilter === f.id ? '#fff' : '#475569',
                  fontWeight: 700,
                  fontSize: '12px',
                  cursor: 'pointer'
                }}
              >
                {f.label}
              </button>
            ))}
          </div>
        </div>

        <div style={{ overflowX: 'auto' }}>
          <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
            <thead>
              <tr style={{ background: '#f8fafc', textAlign: 'left', borderBottom: '2px solid #e2e8f0' }}>
                <th style={{ padding: '10px' }}>Transaction / Session ID</th>
                <th style={{ padding: '10px' }}>User</th>
                <th style={{ padding: '10px' }}>Package & Amount</th>
                <th style={{ padding: '10px' }}>Gateway</th>
                <th style={{ padding: '10px' }}>Status</th>
                <th style={{ padding: '10px' }}>Created</th>
              </tr>
            </thead>
            <tbody>
              {filteredTransactions.map(tx => {
                const prov = String(tx.paymentProvider || '').toLowerCase();
                const isRc = prov.startsWith('revenuecat');
                return (
                  <tr key={tx.id} style={{ borderBottom: '1px solid #f1f5f9' }}>
                    <td style={{ padding: '10px', fontFamily: 'monospace', fontSize: '11.5px', color: '#334155' }}>
                      {tx.orderId || `SUB-${tx.id}`}
                    </td>
                    <td style={{ padding: '10px' }}>
                      <div style={{ fontWeight: 700 }}>{tx.user?.userName || `User #${tx.userId}`}</div>
                      <div style={{ fontSize: '11.5px', color: '#64748b' }}>{tx.user?.userMobile || tx.user?.userEmail || ''}</div>
                    </td>
                    <td style={{ padding: '10px', fontWeight: 700 }}>
                      {tx.planName} • {tx.currency === 'GBP' ? '£' : ''}{tx.price} ({tx.currency || 'GBP'})
                    </td>
                    <td style={{ padding: '10px' }}>
                      <span
                        style={{
                          padding: '3px 9px',
                          borderRadius: '999px',
                          fontSize: '11px',
                          fontWeight: 800,
                          background: isRc ? '#ffe4e6' : '#eef2ff',
                          color: isRc ? '#be123c' : '#4338ca'
                        }}
                      >
                        {isRc ? 'REVENUECAT' : prov.toUpperCase()}
                      </span>
                    </td>
                    <td style={{ padding: '10px' }}>
                      <span
                        style={{
                          padding: '3px 9px',
                          borderRadius: '999px',
                          fontSize: '11px',
                          fontWeight: 800,
                          textTransform: 'uppercase',
                          background: tx.status === 'active' ? '#d1fae5' : tx.status === 'pending' ? '#fef3c7' : '#fee2e2',
                          color: tx.status === 'active' ? '#065f46' : tx.status === 'pending' ? '#92400e' : '#991b1b'
                        }}
                      >
                        {tx.status}
                      </span>
                    </td>
                    <td style={{ padding: '10px', fontSize: '12px', color: '#64748b' }}>
                      {tx.createdAt ? new Date(tx.createdAt).toLocaleString() : '—'}
                    </td>
                  </tr>
                );
              })}
              {filteredTransactions.length === 0 && (
                <tr>
                  <td colSpan={6} style={{ padding: '24px', textAlign: 'center', color: '#94a3b8' }}>
                    No RevenueCat or Stripe UK transactions recorded yet.
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
