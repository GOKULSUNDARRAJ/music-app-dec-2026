import { useCallback, useEffect, useState } from 'react';
import api from './api';

export default function MonetizationSettings({ onDataChange, onOpenPaymentGateway }) {
  const [data, setData] = useState(null);
  const [isLoading, setIsLoading] = useState(true);
  const [isSaving, setIsSaving] = useState(false);
  const [statusMsg, setStatusMsg] = useState('');
  const [errorMsg, setErrorMsg] = useState('');
  const [subTab, setSubTab] = useState('users'); // 'users' | 'plans' | 'subscriptions' | 'history'

  // Filters
  const [userFilter, setUserFilter] = useState('all'); // 'all' | 'free' | 'active' | 'expired'
  const [userSearch, setUserSearch] = useState('');
  const [subStatusFilter, setSubStatusFilter] = useState('all'); // 'all' | 'pending' | 'active' | 'expired' | 'cancelled'

  // Support, Price & Stripe Form
  const [settingsForm, setSettingsForm] = useState({
    subscription_price: 2,
    yearly_subscription_price: 10,
    stripe_publishable_key: '',
    stripe_secret_key: '',
    stripe_webhook_secret: '',
    stripe_currency: 'GBP',
    payment_gateway_enabled: false,
    latest_android_version: '1.0.0',
    latest_android_build_number: 37,
    latest_ios_version: '1.0.0',
    latest_ios_build_number: 37,
    play_store_url: '',
    app_store_url: '',
    support_phone: '+91 98765 43210',
    support_whatsapp: '+919876543210',
    support_email: 'support@aruvi.thirai.net',
    support_message: ''
  });
  const [countryPricesForm, setCountryPricesForm] = useState({});
  const [showAddCountryModal, setShowAddCountryModal] = useState(false);
  const [newCountryForm, setNewCountryForm] = useState({
    countryCode: 'IN',
    countryName: 'India',
    dialCode: '+91',
    currency: 'INR',
    symbol: '₹',
    monthlyPrice: '50',
    yearlyPrice: '1000'
  });

  const COUNTRY_PRESETS = [
    { countryCode: 'IN', countryName: 'India', dialCode: '+91', currency: 'INR', symbol: '₹', monthlyPrice: 50, yearlyPrice: 1000 },
    { countryCode: 'GB', countryName: 'United Kingdom', dialCode: '+44', currency: 'GBP', symbol: '£', monthlyPrice: 2, yearlyPrice: 10 },
    { countryCode: 'US', countryName: 'United States', dialCode: '+1', currency: 'USD', symbol: '$', monthlyPrice: 3, yearlyPrice: 15 },
    { countryCode: 'EU', countryName: 'Europe (Eurozone)', dialCode: '+49', currency: 'EUR', symbol: '€', monthlyPrice: 2.5, yearlyPrice: 12 },
    { countryCode: 'CA', countryName: 'Canada', dialCode: '+1', currency: 'CAD', symbol: 'CA$', monthlyPrice: 4, yearlyPrice: 20 },
    { countryCode: 'AU', countryName: 'Australia', dialCode: '+61', currency: 'AUD', symbol: 'A$', monthlyPrice: 4, yearlyPrice: 20 },
    { countryCode: 'SG', countryName: 'Singapore', dialCode: '+65', currency: 'SGD', symbol: 'S$', monthlyPrice: 3.5, yearlyPrice: 18 },
    { countryCode: 'MY', countryName: 'Malaysia', dialCode: '+60', currency: 'MYR', symbol: 'RM ', monthlyPrice: 10, yearlyPrice: 50 },
    { countryCode: 'AE', countryName: 'UAE', dialCode: '+971', currency: 'AED', symbol: 'AED ', monthlyPrice: 10, yearlyPrice: 50 },
    { countryCode: 'LK', countryName: 'Sri Lanka', dialCode: '+94', currency: 'LKR', symbol: 'Rs ', monthlyPrice: 500, yearlyPrice: 5000 },
    { countryCode: 'CH', countryName: 'Switzerland', dialCode: '+41', currency: 'CHF', symbol: 'CHF ', monthlyPrice: 2.5, yearlyPrice: 12 },
    { countryCode: 'SA', countryName: 'Saudi Arabia', dialCode: '+966', currency: 'SAR', symbol: 'SAR ', monthlyPrice: 10, yearlyPrice: 50 },
    { countryCode: 'QA', countryName: 'Qatar', dialCode: '+974', currency: 'QAR', symbol: 'QAR ', monthlyPrice: 10, yearlyPrice: 50 },
    { countryCode: 'NZ', countryName: 'New Zealand', dialCode: '+64', currency: 'NZD', symbol: 'NZ$', monthlyPrice: 4.5, yearlyPrice: 22 },
    { countryCode: 'ZA', countryName: 'South Africa', dialCode: '+27', currency: 'ZAR', symbol: 'R ', monthlyPrice: 45, yearlyPrice: 220 },
    { countryCode: 'JP', countryName: 'Japan', dialCode: '+81', currency: 'JPY', symbol: '¥', monthlyPrice: 400, yearlyPrice: 2000 }
  ];

  // Plan Create / Edit Form
  const [editingPlanId, setEditingPlanId] = useState(null);
  const [planForm, setPlanForm] = useState({
    name: '',
    planCode: '',
    googlePlayProductId: '',
    billingCycle: 'monthly',
    durationDays: 30,
    price: 2,
    badgeText: 'POPULAR',
    description: '',
    featuresText: 'Ad-free music listening\nDownload songs for offline playback\nPlay any song in any order',
    isActive: true
  });

  const fetchOverview = useCallback(async () => {
    try {
      setErrorMsg('');
      const res = await api.get('/admin/monetization/settings');
      if (res.data) {
        setData(res.data);
        setSettingsForm({
          subscription_price: res.data.subscription_price ?? 2,
          yearly_subscription_price: res.data.yearly_subscription_price ?? 10,
          stripe_publishable_key: res.data.stripe_publishable_key || '',
          stripe_secret_key: res.data.stripe_secret_key || '',
          stripe_webhook_secret: res.data.stripe_webhook_secret || '',
          stripe_currency: res.data.stripe_currency || 'GBP',
          payment_gateway_enabled: Boolean(res.data.payment_gateway_enabled),
          latest_android_version: res.data.latest_android_version || '1.0.0',
          latest_android_build_number: res.data.latest_android_build_number ?? 37,
          latest_ios_version: res.data.latest_ios_version || '1.0.0',
          latest_ios_build_number: res.data.latest_ios_build_number ?? 37,
          play_store_url: res.data.play_store_url || '',
          app_store_url: res.data.app_store_url || '',
          support_phone: res.data.support_phone || '+91 98765 43210',
          support_whatsapp: res.data.support_whatsapp || '+919876543210',
          support_email: res.data.support_email || 'support@aruvi.thirai.net',
          support_message: res.data.support_message || ''
        });
        const matrix = Array.isArray(res.data.country_price_matrix) ? res.data.country_price_matrix : [];
        const initialCountryMap = {};
        for (const item of matrix) {
          initialCountryMap[item.countryCode] = {
            countryCode: item.countryCode,
            countryName: item.countryName,
            dialCode: item.dialCode,
            currency: item.currency,
            symbol: item.symbol,
            monthlyPrice: item.monthlyPrice,
            yearlyPrice: item.yearlyPrice
          };
        }
        setCountryPricesForm(initialCountryMap);
      }
    } catch (err) {
      setErrorMsg(err.response?.data?.message || 'Failed to load monetization settings.');
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    fetchOverview();
  }, [fetchOverview]);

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

  const handleSwitchMode = async (newMode) => {
    if (!data || isSaving) return;
    setIsSaving(true);
    try {
      const res = await api.put('/admin/monetization/mode', {
        active_monetization_mode: newMode
      });
      showToast(res.data?.message || `Switched to ${newMode} Mode!`);
      await fetchOverview();
      if (onDataChange) onDataChange();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to switch monetization mode', true);
    } finally {
      setIsSaving(false);
    }
  };

  const handleToggleSetting = async (field, value) => {
    if (isSaving) return;
    setIsSaving(true);
    try {
      const res = await api.put('/admin/monetization/mode', {
        [field]: value
      });
      showToast(res.data?.message || 'Updated setting successfully');
      await fetchOverview();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to update setting', true);
    } finally {
      setIsSaving(false);
    }
  };

  const saveCountryPricesMap = async (updatedMap, successMessage = 'Country package prices updated!') => {
    setIsSaving(true);
    try {
      const gbPrices = updatedMap.GB || {
        monthlyPrice: settingsForm.subscription_price,
        yearlyPrice: settingsForm.yearly_subscription_price
      };
      await api.put('/admin/monetization/mode', {
        subscription_price: gbPrices.monthlyPrice,
        yearly_subscription_price: gbPrices.yearlyPrice,
        country_package_prices: updatedMap,
        stripe_currency: 'GBP'
      });
      showToast(successMessage);
      await fetchOverview();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to save country package prices', true);
    } finally {
      setIsSaving(false);
    }
  };

  const handleAddCountryPackage = async (e) => {
    e.preventDefault();
    const code = String(newCountryForm.countryCode || '').trim().toUpperCase();
    if (!code) {
      showToast('Please enter a valid Country Code (e.g. IN, GB, US).', true);
      return;
    }
    const updatedMap = {
      ...countryPricesForm,
      [code]: {
        countryCode: code,
        countryName: String(newCountryForm.countryName || code).trim(),
        dialCode: String(newCountryForm.dialCode || '').trim(),
        currency: String(newCountryForm.currency || 'GBP').trim().toUpperCase(),
        symbol: String(newCountryForm.symbol || '£'),
        monthlyPrice: Number(newCountryForm.monthlyPrice) || 2,
        yearlyPrice: Number(newCountryForm.yearlyPrice) || 10
      }
    };
    setCountryPricesForm(updatedMap);
    await saveCountryPricesMap(updatedMap, `Added / updated ${newCountryForm.countryName} (${code}) package pricing!`);
    setShowAddCountryModal(false);
  };

  const handleDeleteCountryPackage = async (code, countryName) => {
    const updatedMap = { ...countryPricesForm };
    delete updatedMap[code];
    setCountryPricesForm(updatedMap);
    await saveCountryPricesMap(updatedMap, `Removed ${countryName} (${code}) package pricing.`);
  };

  const handleUserSubscriptionAction = async (userId, action, billingCycle = 'monthly') => {
    setIsSaving(true);
    try {
      const res = await api.post(`/admin/monetization/users/${userId}/subscription`, {
        action,
        billingCycle
      });
      showToast(res.data?.message || 'User subscription updated!');
      await fetchOverview();
      if (onDataChange) onDataChange();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to update user subscription', true);
    } finally {
      setIsSaving(false);
    }
  };

  const handleSubscriptionRecordAction = async (subId, payload) => {
    setIsSaving(true);
    try {
      const res = await api.put(`/admin/monetization/subscriptions/${subId}`, payload);
      showToast(res.data?.message || 'Subscription record updated!');
      await fetchOverview();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to update subscription record', true);
    } finally {
      setIsSaving(false);
    }
  };

  const handleSavePlan = async (e) => {
    e.preventDefault();
    setIsSaving(true);
    try {
      const payload = {
        name: planForm.name,
        planCode: planForm.planCode || `aruvi_premium_${planForm.billingCycle}`,
        googlePlayProductId: planForm.googlePlayProductId || planForm.planCode || `aruvi_premium_${planForm.billingCycle}`,
        billingCycle: planForm.billingCycle,
        durationDays: Number(planForm.durationDays || (planForm.billingCycle === 'yearly' ? 365 : 30)),
        price: Number(planForm.price || 2),
        currency: 'GBP',
        currencySymbol: '£',
        badgeText: planForm.badgeText,
        description: planForm.description,
        features: planForm.featuresText.split('\n').map(s => s.trim()).filter(Boolean),
        isActive: Boolean(planForm.isActive)
      };

      if (editingPlanId) {
        await api.put(`/admin/monetization/plans/${editingPlanId}`, payload);
        showToast('Subscription plan updated successfully!');
      } else {
        await api.post('/admin/monetization/plans', payload);
        showToast('New subscription plan created!');
      }
      setEditingPlanId(null);
      setPlanForm({
        name: '',
        planCode: '',
        googlePlayProductId: '',
        billingCycle: 'monthly',
        durationDays: 30,
        price: 2,
        badgeText: 'POPULAR',
        description: '',
        featuresText: 'Ad-free music listening\nDownload songs for offline playback\nPlay any song in any order',
        isActive: true
      });
      await fetchOverview();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to save plan', true);
    } finally {
      setIsSaving(false);
    }
  };

  const handleEditPlanClick = (plan) => {
    setEditingPlanId(plan.id);
    setPlanForm({
      name: plan.name || '',
      planCode: plan.planCode || '',
      googlePlayProductId: plan.googlePlayProductId || plan.planCode || '',
      billingCycle: plan.billingCycle || 'monthly',
      durationDays: plan.durationDays || (plan.billingCycle === 'yearly' ? 365 : 30),
      price: plan.price ?? 2,
      badgeText: plan.badgeText || '',
      description: plan.description || '',
      featuresText: Array.isArray(plan.features) ? plan.features.join('\n') : '',
      isActive: plan.isActive !== false
    });
    setSubTab('plans');
  };

  const handleDeletePlan = async (planId) => {
    if (!window.confirm('Delete this subscription plan?')) return;
    setIsSaving(true);
    try {
      await api.delete(`/admin/monetization/plans/${planId}`);
      showToast('Subscription plan deleted.');
      await fetchOverview();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to delete plan', true);
    } finally {
      setIsSaving(false);
    }
  };

  if (isLoading && !data) {
    return (
      <div style={{ padding: '40px', textAlign: 'center', color: '#64748b' }}>
        Loading Monetization & Subscription Management...
      </div>
    );
  }

  const activeMode = (data?.active_monetization_mode || 'ADVERTISEMENT').toUpperCase();
  const isAdMode = activeMode === 'ADVERTISEMENT';
  const isSubMode = activeMode === 'SUBSCRIPTION';
  const isFreeMode = activeMode === 'FREE';
  const isFreeTrialEnabled = data?.free_trial_enabled !== false;
  const stats = data?.stats || {};
  const plans = data?.subscription_plans || [];
  const allUsers = data?.users || [];
  const allSubscriptions = data?.subscriptions || [];
  const pendingRequests = allSubscriptions.filter(s => s.status === 'pending');

  const filteredUsers = allUsers.filter(u => {
    if (userFilter === 'free' && u.effectiveSubscriptionStatus !== 'free') return false;
    if (userFilter === 'active' && u.effectiveSubscriptionStatus !== 'active') return false;
    if (userFilter === 'expired' && !['expired', 'cancelled'].includes(u.effectiveSubscriptionStatus)) return false;
    if (userSearch.trim()) {
      const q = userSearch.toLowerCase().trim();
      const matchName = (u.userName || '').toLowerCase().includes(q);
      const matchEmail = (u.userEmail || '').toLowerCase().includes(q);
      const matchMobile = (u.userMobile || '').toLowerCase().includes(q);
      const matchId = String(u.id).includes(q);
      return matchName || matchEmail || matchMobile || matchId;
    }
    return true;
  });

  const filteredSubscriptions = allSubscriptions.filter(s => {
    if (subStatusFilter === 'all') return true;
    return s.status === subStatusFilter;
  });

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '24px' }}>
      {/* Header Banner */}
      <div style={{
        background: isSubMode
          ? 'linear-gradient(135deg, #7c2d12 0%, #c2410c 50%, #ea580c 100%)'
          : isFreeMode
            ? 'linear-gradient(135deg, #064e3b 0%, #059669 50%, #2563eb 100%)'
            : 'linear-gradient(135deg, #0f172a 0%, #1e293b 50%, #334155 100%)',
        color: '#fff',
        borderRadius: '18px',
        padding: '26px 30px',
        boxShadow: '0 12px 32px rgba(15, 23, 42, 0.18)',
        display: 'flex',
        justifyContent: 'space-between',
        alignItems: 'center',
        flexWrap: 'wrap',
        gap: '16px'
      }}>
        <div>
          <div style={{ display: 'flex', alignItems: 'center', gap: '12px', flexWrap: 'wrap' }}>
            <h2 style={{ margin: 0, fontSize: '22px', fontWeight: 800, color: '#fff' }}>
              Monetization & Subscription Control Center
            </h2>
            <span style={{
              background: isSubMode ? '#fbbf24' : isFreeMode ? '#38bdf8' : '#10b981',
              color: (isSubMode || isFreeMode) ? '#0f172a' : '#fff',
              padding: '4px 14px',
              borderRadius: '999px',
              fontSize: '12px',
              fontWeight: 800,
              letterSpacing: '0.5px'
            }}>
              ACTIVE: {isSubMode ? 'SUBSCRIPTION MODE' : isFreeMode ? 'ALL FREE MODE' : 'ADVERTISEMENT MODE'}
            </span>
          </div>
          <p style={{ margin: '8px 0 0 0', color: 'rgba(255,255,255,0.85)', fontSize: '14px', maxWidth: '760px' }}>
            {isSubMode
              ? 'Subscription Mode is active: Only active subscribers can play and download songs (ad-free). Free and expired users must contact Support / subscribe to unlock access.'
              : isFreeMode
                ? 'All Free Mode is active: Every user (Free, Active, and Expired) can play all songs without advertisements and download songs for offline listening.'
                : 'Advertisement Mode is active: Free & expired users can stream all songs with advertisements (downloads disabled). Active subscribers enjoy ad-free playback and offline downloads.'}
          </p>
        </div>

        <div style={{ display: 'flex', gap: '14px', flexWrap: 'wrap' }}>
          <div style={{ background: 'rgba(255,255,255,0.12)', padding: '12px 18px', borderRadius: '12px', textAlign: 'center' }}>
            <div style={{ fontSize: '11px', textTransform: 'uppercase', opacity: 0.8 }}>Active Subscribers</div>
            <div style={{ fontSize: '22px', fontWeight: 800, color: '#34d399' }}>{stats.activeSubscribers || 0}</div>
          </div>
          <div style={{ background: 'rgba(255,255,255,0.12)', padding: '12px 18px', borderRadius: '12px', textAlign: 'center' }}>
            <div style={{ fontSize: '11px', textTransform: 'uppercase', opacity: 0.8 }}>Free Users</div>
            <div style={{ fontSize: '22px', fontWeight: 800, color: '#93c5fd' }}>{stats.freeUsers || 0}</div>
          </div>
          <div style={{ background: 'rgba(255,255,255,0.12)', padding: '12px 18px', borderRadius: '12px', textAlign: 'center' }}>
            <div style={{ fontSize: '11px', textTransform: 'uppercase', opacity: 0.8 }}>Support Requests</div>
            <div style={{ fontSize: '22px', fontWeight: 800, color: '#fde047' }}>{pendingRequests.length}</div>
          </div>
        </div>
      </div>

      {/* Status / Error Alerts */}
      {statusMsg && (
        <div style={{
          background: '#ecfdf5',
          border: '1px solid #10b981',
          color: '#065f46',
          padding: '14px 18px',
          borderRadius: '12px',
          fontWeight: 700,
          fontSize: '14px'
        }}>
          {statusMsg}
        </div>
      )}
      {errorMsg && (
        <div style={{
          background: '#fef2f2',
          border: '1px solid #ef4444',
          color: '#991b1b',
          padding: '14px 18px',
          borderRadius: '12px',
          fontWeight: 700,
          fontSize: '14px'
        }}>
          {errorMsg}
        </div>
      )}

      {/* 1. Three Exclusive Monetization Mode Cards + 1-Month Free Trial Card */}
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(260px, 1fr))', gap: '18px' }}>
        {/* Mode 1: Advertisement Mode */}
        <div style={{
          background: '#fff',
          borderRadius: '16px',
          padding: '24px',
          border: isAdMode ? '3px solid #10b981' : '2px solid #e2e8f0',
          boxShadow: isAdMode ? '0 10px 28px rgba(16, 185, 129, 0.16)' : '0 4px 12px rgba(0,0,0,0.04)',
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'space-between'
        }}>
          <div>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 800, color: '#0f172a' }}>
                  Mode 1: Advertisement Mode
                </h3>
              </div>
              <span style={{
                padding: '4px 12px',
                borderRadius: '999px',
                fontSize: '11px',
                fontWeight: 800,
                background: isAdMode ? '#d1fae5' : '#f1f5f9',
                color: isAdMode ? '#065f46' : '#64748b'
              }}>
                {isAdMode ? 'ACTIVE' : 'INACTIVE'}
              </span>
            </div>
            <ul style={{ margin: '0 0 18px 0', paddingLeft: '20px', color: '#334155', fontSize: '13.5px', lineHeight: 1.7 }}>
              <li><strong>Free Users:</strong> Play all songs for free with advertisements; <strong>cannot download</strong> songs.</li>
              <li><strong>Active Subscribers:</strong> Play all songs <strong>without advertisements</strong> + <strong>can download</strong> songs.</li>
              <li><strong>Expired Subscribers:</strong> Continue playing songs with advertisements, but <strong>downloading is disabled</strong>.</li>
            </ul>
          </div>
          <button
            type="button"
            disabled={isAdMode || isSaving}
            onClick={() => handleSwitchMode('ADVERTISEMENT')}
            style={{
              width: '100%',
              padding: '13px',
              borderRadius: '10px',
              border: 'none',
              fontWeight: 800,
              fontSize: '14px',
              cursor: isAdMode ? 'default' : 'pointer',
              background: isAdMode ? '#10b981' : '#0f172a',
              color: '#fff',
              opacity: isSaving ? 0.7 : 1
            }}
          >
            {isAdMode ? 'Advertisement Mode is Currently Active' : 'Switch to Advertisement Mode'}
          </button>
        </div>

        {/* Mode 2: Subscription Mode */}
        <div style={{
          background: '#fff',
          borderRadius: '16px',
          padding: '24px',
          border: isSubMode ? '3px solid #ea580c' : '2px solid #e2e8f0',
          boxShadow: isSubMode ? '0 10px 28px rgba(234, 88, 12, 0.16)' : '0 4px 12px rgba(0,0,0,0.04)',
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'space-between'
        }}>
          <div>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 800, color: '#0f172a' }}>
                  Mode 2: Subscription Mode
                </h3>
              </div>
              <span style={{
                padding: '4px 12px',
                borderRadius: '999px',
                fontSize: '11px',
                fontWeight: 800,
                background: isSubMode ? '#ffedd5' : '#f1f5f9',
                color: isSubMode ? '#9a3412' : '#64748b'
              }}>
                {isSubMode ? 'ACTIVE' : 'INACTIVE'}
              </span>
            </div>
            <ul style={{ margin: '0 0 18px 0', paddingLeft: '20px', color: '#334155', fontSize: '13.5px', lineHeight: 1.7 }}>
              <li><strong>Free Users:</strong> <strong>Cannot play</strong> songs and <strong>cannot download</strong> songs until subscribed.</li>
              <li><strong>Active Subscribers:</strong> Play all available songs <strong>without advertisements</strong> + <strong>can download</strong> songs.</li>
              <li><strong>Expired Subscribers:</strong> <strong>Cannot play or download</strong> songs until their subscription is renewed.</li>
            </ul>
          </div>
          <button
            type="button"
            disabled={isSubMode || isSaving}
            onClick={() => handleSwitchMode('SUBSCRIPTION')}
            style={{
              width: '100%',
              padding: '13px',
              borderRadius: '10px',
              border: 'none',
              fontWeight: 800,
              fontSize: '14px',
              cursor: isSubMode ? 'default' : 'pointer',
              background: isSubMode ? '#ea580c' : '#0f172a',
              color: '#fff',
              opacity: isSaving ? 0.7 : 1
            }}
          >
            {isSubMode ? 'Subscription Mode is Currently Active' : 'Switch to Subscription Mode'}
          </button>
        </div>

        {/* Mode 3: All Free Mode */}
        <div style={{
          background: '#fff',
          borderRadius: '16px',
          padding: '24px',
          border: isFreeMode ? '3px solid #2563eb' : '2px solid #e2e8f0',
          boxShadow: isFreeMode ? '0 10px 28px rgba(37, 99, 235, 0.16)' : '0 4px 12px rgba(0,0,0,0.04)',
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'space-between'
        }}>
          <div>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 800, color: '#0f172a' }}>
                  Mode 3: All Free Mode
                </h3>
              </div>
              <span style={{
                padding: '4px 12px',
                borderRadius: '999px',
                fontSize: '11px',
                fontWeight: 800,
                background: isFreeMode ? '#dbeafe' : '#f1f5f9',
                color: isFreeMode ? '#1e40af' : '#64748b'
              }}>
                {isFreeMode ? 'ACTIVE' : 'INACTIVE'}
              </span>
            </div>
            <ul style={{ margin: '0 0 18px 0', paddingLeft: '20px', color: '#334155', fontSize: '13.5px', lineHeight: 1.7 }}>
              <li><strong>Free Users:</strong> Play all songs <strong>without advertisements</strong> + <strong>can download</strong> songs for free.</li>
              <li><strong>Active Subscribers:</strong> Play all songs <strong>without advertisements</strong> + <strong>can download</strong> songs.</li>
              <li><strong>Expired Subscribers:</strong> Play all songs <strong>without advertisements</strong> + <strong>can download</strong> songs.</li>
              <li><strong>Plan &amp; Stripe Buttons:</strong> <strong>Disabled for all users</strong> while All Free Mode is active.</li>
            </ul>
          </div>
          <button
            type="button"
            disabled={isFreeMode || isSaving}
            onClick={() => handleSwitchMode('FREE')}
            style={{
              width: '100%',
              padding: '13px',
              borderRadius: '10px',
              border: 'none',
              fontWeight: 800,
              fontSize: '14px',
              cursor: isFreeMode ? 'default' : 'pointer',
              background: isFreeMode ? '#2563eb' : '#0f172a',
              color: '#fff',
              opacity: isSaving ? 0.7 : 1
            }}
          >
            {isFreeMode ? 'All Free Mode is Currently Active' : 'Switch to All Free Mode'}
          </button>
        </div>

        {/* Card 4: 3-Month Free Trial (On Login) Enable / Disable */}
        <div style={{
          background: '#fff',
          borderRadius: '16px',
          padding: '24px',
          border: isFreeTrialEnabled ? '3px solid #7c3aed' : '2px solid #e2e8f0',
          boxShadow: isFreeTrialEnabled ? '0 10px 28px rgba(124, 58, 237, 0.16)' : '0 4px 12px rgba(0,0,0,0.04)',
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'space-between'
        }}>
          <div>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 800, color: '#0f172a' }}>
                  3-Month Free Trial
                </h3>
              </div>
              <span style={{
                padding: '4px 12px',
                borderRadius: '999px',
                fontSize: '11px',
                fontWeight: 800,
                background: isFreeTrialEnabled ? '#ede9fe' : '#fee2e2',
                color: isFreeTrialEnabled ? '#5b21b6' : '#991b1b'
              }}>
                {isFreeTrialEnabled ? 'ENABLED' : 'DISABLED'}
              </span>
            </div>
            <ul style={{ margin: '0 0 18px 0', paddingLeft: '20px', color: '#334155', fontSize: '13.5px', lineHeight: 1.7 }}>
              <li><strong>When Enabled:</strong> All users get <strong>3 Months (90 Days) Free</strong> on login (ad-free playback + downloads).</li>
              <li><strong>After 3 Months:</strong> Automatically switches to <strong>whichever Mode is selected by Admin</strong> (Mode 1, 2, or 3).</li>
              <li><strong>When Disabled:</strong> Free trial is turned off immediately and all free users follow the selected Mode.</li>
            </ul>
          </div>
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '10px' }}>
            <button
              type="button"
              disabled={isFreeTrialEnabled || isSaving}
              onClick={() => handleToggleSetting('free_trial_enabled', true)}
              style={{
                padding: '13px 10px',
                borderRadius: '10px',
                border: 'none',
                fontWeight: 800,
                fontSize: '13.5px',
                cursor: isFreeTrialEnabled ? 'default' : 'pointer',
                background: isFreeTrialEnabled ? '#7c3aed' : '#0f172a',
                color: '#fff',
                opacity: isSaving ? 0.7 : 1
              }}
            >
              {isFreeTrialEnabled ? 'Enabled' : 'Enable Trial'}
            </button>
            <button
              type="button"
              disabled={!isFreeTrialEnabled || isSaving}
              onClick={() => handleToggleSetting('free_trial_enabled', false)}
              style={{
                padding: '13px 10px',
                borderRadius: '10px',
                border: 'none',
                fontWeight: 800,
                fontSize: '13.5px',
                cursor: !isFreeTrialEnabled ? 'default' : 'pointer',
                background: !isFreeTrialEnabled ? '#ef4444' : '#475569',
                color: '#fff',
                opacity: isSaving ? 0.7 : 1
              }}
            >
              {!isFreeTrialEnabled ? 'Disabled' : 'Disable Trial'}
            </button>
          </div>
        </div>
      </div>

      {/* 2. Global Toggles + Support Contact Settings */}
      <div style={{
        background: '#fff',
        borderRadius: '16px',
        padding: '22px 26px',
        border: '1px solid #e2e8f0',
        display: 'grid',
        gridTemplateColumns: 'repeat(auto-fit, minmax(300px, 1fr))',
        gap: '24px'
      }}>
        <div>
          <h4 style={{ margin: '0 0 14px 0', fontSize: '16px', fontWeight: 800, color: '#0f172a' }}>
            Real-Time Controls & Permission Matrix
          </h4>

          <div style={{ display: 'flex', flexDirection: 'column', gap: '12px', marginBottom: '18px' }}>
            <div style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              padding: '12px 16px',
              background: '#f8fafc',
              borderRadius: '10px',
              border: '1px solid #e2e8f0'
            }}>
              <div>
                <div style={{ fontWeight: 700, fontSize: '14px', color: '#0f172a' }}>Enable Google Advertisements</div>
                <div style={{ fontSize: '12px', color: '#64748b' }}>
                  {isAdMode
                    ? 'Automatically enabled for free & expired users while Advertisement Mode is active'
                    : 'Only active when Mode 1: Advertisement Mode is selected'}
                </div>
              </div>
              <button
                type="button"
                disabled={!isAdMode || isSaving}
                onClick={() => handleToggleSetting('advertisements_enabled', true)}
                style={{
                  padding: '8px 16px',
                  borderRadius: '999px',
                  border: 'none',
                  fontWeight: 800,
                  fontSize: '12px',
                  cursor: isAdMode ? 'default' : 'not-allowed',
                  background: isAdMode ? '#10b981' : '#94a3b8',
                  color: '#fff'
                }}
              >
                {isAdMode ? 'GOOGLE ADS ENABLED' : 'DISABLED'}
              </button>
            </div>

            <div style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              padding: '12px 16px',
              background: '#f8fafc',
              borderRadius: '10px',
              border: '1px solid #e2e8f0',
              opacity: isFreeMode ? 0.65 : 1
            }}>
              <div>
                <div style={{ fontWeight: 700, fontSize: '14px', color: '#0f172a' }}>Allow Subscription Requests</div>
                <div style={{ fontSize: '12px', color: '#64748b' }}>
                  {isFreeMode
                    ? 'Automatically disabled for all users while All Free Mode is active'
                    : 'Allow users to request or purchase Premium subscriptions'}
                </div>
              </div>
              <button
                type="button"
                disabled={isFreeMode || isSaving}
                onClick={() => handleToggleSetting('subscription_enabled', !data?.subscription_enabled)}
                style={{
                  padding: '8px 16px',
                  borderRadius: '999px',
                  border: 'none',
                  fontWeight: 800,
                  fontSize: '12px',
                  cursor: isFreeMode ? 'not-allowed' : 'pointer',
                  background: (!isFreeMode && data?.subscription_enabled) ? '#6366f1' : '#94a3b8',
                  color: '#fff'
                }}
              >
                {isFreeMode ? 'DISABLED (FREE MODE)' : (data?.subscription_enabled ? 'ENABLED' : 'DISABLED')}
              </button>
            </div>

            <div style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              padding: '12px 16px',
              background: '#eff6ff',
              borderRadius: '10px',
              border: '1px solid #bfdbfe'
            }}>
              <div>
                <div style={{ fontWeight: 700, fontSize: '14px', color: '#1e3a8a' }}>3-Month Free Trial on Login (90 Days)</div>
                <div style={{ fontSize: '12px', color: '#3b82f6' }}>
                  All users get 3 months free on login; after 3 months, the Admin&apos;s selected mode applies automatically
                </div>
              </div>
              <button
                type="button"
                onClick={() => handleToggleSetting('free_trial_enabled', !(data?.free_trial_enabled !== false))}
                style={{
                  padding: '8px 16px',
                  borderRadius: '999px',
                  border: 'none',
                  fontWeight: 800,
                  fontSize: '12px',
                  cursor: 'pointer',
                  background: (data?.free_trial_enabled !== false) ? '#2563eb' : '#94a3b8',
                  color: '#fff'
                }}
              >
                {(data?.free_trial_enabled !== false) ? 'ENABLED (90 DAYS)' : 'DISABLED'}
              </button>
            </div>

            <div style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              padding: '12px 16px',
              background: '#f5f3ff',
              borderRadius: '10px',
              border: '1px solid #ddd6fe',
              opacity: isFreeMode ? 0.65 : 1
            }}>
              <div>
                <div style={{ fontWeight: 700, fontSize: '14px', color: '#4c1d95' }}>
                  Stripe Online Payments ({data?.stripe_mode === 'live' ? 'LIVE MODE' : (data?.stripe_mode === 'test' ? 'TEST KEY MODE' : 'SANDBOX CHECKOUT')})
                </div>
                <div style={{ fontSize: '12px', color: '#6d28d9' }}>
                  {isFreeMode
                    ? 'Automatically disabled for all users while All Free Mode is active'
                    : 'Allow users to pay & activate Premium instantly via Stripe Checkout in the mobile app'}
                </div>
              </div>
              <div style={{ display: 'flex', gap: '8px', alignItems: 'center', flexWrap: 'wrap' }}>
                {onOpenPaymentGateway && (
                  <button
                    type="button"
                    onClick={onOpenPaymentGateway}
                    style={{
                      padding: '8px 14px',
                      borderRadius: '999px',
                      border: '1px solid #635bff',
                      background: '#fff',
                      color: '#4f46e5',
                      fontWeight: 800,
                      fontSize: '12px',
                      cursor: 'pointer'
                    }}
                  >
                    Configure API Keys →
                  </button>
                )}
                <button
                  type="button"
                  disabled={isFreeMode || isSaving}
                  onClick={() => handleToggleSetting('stripe_enabled', !(data?.stripe_enabled !== false))}
                  style={{
                    padding: '8px 16px',
                    borderRadius: '999px',
                    border: 'none',
                    fontWeight: 800,
                    fontSize: '12px',
                    cursor: isFreeMode ? 'not-allowed' : 'pointer',
                    background: (!isFreeMode && data?.stripe_enabled !== false) ? '#635bff' : '#94a3b8',
                    color: '#fff'
                  }}
                >
                  {isFreeMode ? 'DISABLED (FREE MODE)' : ((data?.stripe_enabled !== false) ? 'STRIPE ENABLED' : 'DISABLED')}
                </button>
              </div>
            </div>

            {/* 1st Release vs 2nd Release Payment Gateway & App Update Prompt Control */}
            <div style={{
              padding: '14px 16px',
              background: data?.payment_gateway_enabled ? '#ecfdf5' : '#fffbeb',
              borderRadius: '10px',
              border: data?.payment_gateway_enabled ? '1px solid #6ee7b7' : '1px solid #fde68a'
            }}>
              <div style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                gap: '12px',
                flexWrap: 'wrap'
              }}>
                <div>
                  <div style={{ fontWeight: 800, fontSize: '14px', color: data?.payment_gateway_enabled ? '#065f46' : '#92400e' }}>
                    In-App Payment Gateway Option ({data?.payment_gateway_enabled ? '2ND RELEASE • PAYMENT LIVE' : '1ST RELEASE • NO PAYMENT GATEWAY'})
                  </div>
                  <div style={{ fontSize: '12px', color: data?.payment_gateway_enabled ? '#047857' : '#b45309', marginTop: '2px' }}>
                    {data?.payment_gateway_enabled
                      ? 'Enabled: 2nd-release apps open real Payment Gateway; older 1st-release apps prompt user to Update App.'
                      : 'Disabled for 1st Release: Subscribe buttons stay visible in Ad/Sub Mode; clicking prompts Update (if newer build set) or "Payment is not integrated yet".'}
                  </div>
                </div>
                <button
                  type="button"
                  disabled={isSaving}
                  onClick={() => handleToggleSetting('payment_gateway_enabled', !data?.payment_gateway_enabled)}
                  style={{
                    padding: '8px 16px',
                    borderRadius: '999px',
                    border: 'none',
                    fontWeight: 800,
                    fontSize: '12px',
                    cursor: 'pointer',
                    background: data?.payment_gateway_enabled ? '#10b981' : '#d97706',
                    color: '#fff'
                  }}
                >
                  {data?.payment_gateway_enabled ? 'PAYMENT OPTION: ENABLED' : 'PAYMENT OPTION: DISABLED (1ST RELEASE)'}
                </button>
              </div>

              <div style={{
                marginTop: '12px',
                paddingTop: '12px',
                borderTop: '1px dashed rgba(0,0,0,0.12)',
                display: 'grid',
                gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))',
                gap: '8px',
                alignItems: 'end'
              }}>
                <div>
                  <label style={{ display: 'block', fontSize: '11px', fontWeight: 700, color: '#475569', marginBottom: '3px' }}>
                    Latest Android Build #
                  </label>
                  <input
                    type="number"
                    min="1"
                    value={settingsForm.latest_android_build_number}
                    onChange={e => setSettingsForm(prev => ({ ...prev, latest_android_build_number: e.target.value }))}
                    style={{ width: '100%', padding: '7px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '12.5px' }}
                  />
                </div>
                <div>
                  <label style={{ display: 'block', fontSize: '11px', fontWeight: 700, color: '#475569', marginBottom: '3px' }}>
                    Latest iOS Build #
                  </label>
                  <input
                    type="number"
                    min="1"
                    value={settingsForm.latest_ios_build_number}
                    onChange={e => setSettingsForm(prev => ({ ...prev, latest_ios_build_number: e.target.value }))}
                    style={{ width: '100%', padding: '7px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '12.5px' }}
                  />
                </div>
                <div>
                  <label style={{ display: 'block', fontSize: '11px', fontWeight: 700, color: '#475569', marginBottom: '3px' }}>
                    Play Store URL (Optional)
                  </label>
                  <input
                    type="text"
                    placeholder="https://play.google.com/store/apps/..."
                    value={settingsForm.play_store_url}
                    onChange={e => setSettingsForm(prev => ({ ...prev, play_store_url: e.target.value }))}
                    style={{ width: '100%', padding: '7px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '12.5px' }}
                  />
                </div>
                <div>
                  <label style={{ display: 'block', fontSize: '11px', fontWeight: 700, color: '#475569', marginBottom: '3px' }}>
                    App Store URL (Optional)
                  </label>
                  <input
                    type="text"
                    placeholder="https://apps.apple.com/app/..."
                    value={settingsForm.app_store_url}
                    onChange={e => setSettingsForm(prev => ({ ...prev, app_store_url: e.target.value }))}
                    style={{ width: '100%', padding: '7px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '12.5px' }}
                  />
                </div>
                <button
                  type="button"
                  disabled={isSaving}
                  onClick={async () => {
                    setIsSaving(true);
                    try {
                      await api.put('/admin/monetization/mode', {
                        latest_android_build_number: Number(settingsForm.latest_android_build_number) || 37,
                        latest_ios_build_number: Number(settingsForm.latest_ios_build_number) || 37,
                        play_store_url: settingsForm.play_store_url,
                        app_store_url: settingsForm.app_store_url
                      });
                      showToast('Store build numbers & update links saved!');
                      await fetchOverview();
                    } catch (err) {
                      showToast(err.response?.data?.message || 'Failed to save update settings', true);
                    } finally {
                      setIsSaving(false);
                    }
                  }}
                  style={{
                    padding: '8px 14px',
                    borderRadius: '8px',
                    border: 'none',
                    fontWeight: 800,
                    fontSize: '12px',
                    cursor: 'pointer',
                    background: '#0f172a',
                    color: '#fff'
                  }}
                >
                  Save Release Info
                </button>
              </div>
            </div>
          </div>

          {/* Live Permission Matrix Table */}
          <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '12px' }}>
            <thead>
              <tr style={{ background: '#f1f5f9', textAlign: 'left' }}>
                <th style={{ padding: '8px 10px', borderRadius: '6px 0 0 6px' }}>User State</th>
                <th style={{ padding: '8px 10px', background: isAdMode ? '#d1fae5' : undefined }}>Advertisement Mode</th>
                <th style={{ padding: '8px 10px', background: isSubMode ? '#ffedd5' : undefined }}>Subscription Mode</th>
                <th style={{ padding: '8px 10px', borderRadius: '0 6px 6px 0', background: isFreeMode ? '#dbeafe' : undefined }}>All Free Mode</th>
              </tr>
            </thead>
            <tbody>
              <tr style={{ borderBottom: '1px solid #f1f5f9', background: '#f8fafc' }}>
                <td style={{ padding: '8px 10px', fontWeight: 700, color: '#2563eb' }}>3-Month Login Trial</td>
                <td style={{ padding: '8px 10px', color: '#059669', fontWeight: 700 }}>Play without Ads + Download</td>
                <td style={{ padding: '8px 10px', color: '#059669', fontWeight: 700 }}>Play without Ads + Download</td>
                <td style={{ padding: '8px 10px', color: '#059669', fontWeight: 700 }}>Play without Ads + Download</td>
              </tr>
              <tr style={{ borderBottom: '1px solid #f1f5f9' }}>
                <td style={{ padding: '8px 10px', fontWeight: 700 }}>Free User (After 3M)</td>
                <td style={{ padding: '8px 10px' }}>Play {data?.advertisements_enabled ? 'with Ads' : '(Ads Off)'}, No Download</td>
                <td style={{ padding: '8px 10px', color: '#dc2626', fontWeight: 700 }}>No Access</td>
                <td style={{ padding: '8px 10px', color: '#059669', fontWeight: 700 }}>Play without Ads + Download</td>
              </tr>
              <tr style={{ borderBottom: '1px solid #f1f5f9' }}>
                <td style={{ padding: '8px 10px', fontWeight: 700, color: '#059669' }}>Active Subscriber</td>
                <td style={{ padding: '8px 10px', color: '#059669', fontWeight: 700 }}>Play without Ads + Download</td>
                <td style={{ padding: '8px 10px', color: '#059669', fontWeight: 700 }}>Play without Ads + Download</td>
                <td style={{ padding: '8px 10px', color: '#059669', fontWeight: 700 }}>Play without Ads + Download</td>
              </tr>
              <tr>
                <td style={{ padding: '8px 10px', fontWeight: 700, color: '#d97706' }}>Expired (After 3M / Sub)</td>
                <td style={{ padding: '8px 10px' }}>Play {data?.advertisements_enabled ? 'with Ads' : '(Ads Off)'}, No Download</td>
                <td style={{ padding: '8px 10px', color: '#dc2626', fontWeight: 700 }}>No Access</td>
                <td style={{ padding: '8px 10px', color: '#059669', fontWeight: 700 }}>Play without Ads + Download</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      {/* 3. Sub-Navigation Tabs */}
      <div style={{ display: 'flex', gap: '10px', flexWrap: 'wrap', borderBottom: '2px solid #e2e8f0', paddingBottom: '10px' }}>
        {[
          { id: 'users', label: `Free & Premium Users (${allUsers.length})` },
          { id: 'plans', label: `Country Package Pricing (${(data?.country_price_matrix || []).length || 16})` },
          { id: 'subscriptions', label: `Stripe Subscriptions (${allSubscriptions.length})` },
          { id: 'history', label: `Payment & Activation History` }
        ].map(t => (
          <button
            key={t.id}
            type="button"
            onClick={() => setSubTab(t.id)}
            style={{
              padding: '10px 18px',
              borderRadius: '10px',
              border: 'none',
              fontWeight: 800,
              fontSize: '13px',
              cursor: 'pointer',
              background: subTab === t.id ? '#0f172a' : '#f1f5f9',
              color: subTab === t.id ? '#fff' : '#475569'
            }}
          >
            {t.label}
          </button>
        ))}
      </div>

      {/* SUB-TAB 1: USERS (AUTOMATIC SUBSCRIPTION STATUS) */}
      {subTab === 'users' && (
        <div style={{ background: '#fff', borderRadius: '16px', padding: '22px', border: '1px solid #e2e8f0' }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '12px', marginBottom: '16px' }}>
            <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
              {[
                { id: 'all', label: `All Users (${allUsers.length})` },
                { id: 'active', label: `Premium Active (${stats.activeSubscribers || 0})` },
                { id: 'free', label: `Free Users (${stats.freeUsers || 0})` },
                { id: 'expired', label: `Expired / Cancelled (${stats.expiredSubscribers || 0})` }
              ].map(f => (
                <button
                  key={f.id}
                  type="button"
                  onClick={() => setUserFilter(f.id)}
                  style={{
                    padding: '7px 14px',
                    borderRadius: '999px',
                    border: userFilter === f.id ? '2px solid #2563eb' : '1px solid #cbd5e1',
                    background: userFilter === f.id ? '#eff6ff' : '#fff',
                    color: userFilter === f.id ? '#1d4ed8' : '#475569',
                    fontWeight: 700,
                    fontSize: '12px',
                    cursor: 'pointer'
                  }}
                >
                  {f.label}
                </button>
              ))}
            </div>

            <input
              type="text"
              placeholder="Search user name, email, phone, or ID..."
              value={userSearch}
              onChange={e => setUserSearch(e.target.value)}
              style={{
                padding: '9px 14px',
                borderRadius: '10px',
                border: '1px solid #cbd5e1',
                minWidth: '280px',
                fontSize: '13px'
              }}
            />
          </div>

          <div style={{ overflowX: 'auto' }}>
            <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
              <thead>
                <tr style={{ background: '#f8fafc', textAlign: 'left', borderBottom: '2px solid #e2e8f0' }}>
                  <th style={{ padding: '12px' }}>User ID</th>
                  <th style={{ padding: '12px' }}>User Details</th>
                  <th style={{ padding: '12px' }}>Subscription Status</th>
                  <th style={{ padding: '12px' }}>Active Package & Amount</th>
                  <th style={{ padding: '12px' }}>Expiry Date</th>
                  <th style={{ padding: '12px' }}>Current Mode</th>
                  <th style={{ padding: '12px' }}>Automatic Activation Source</th>
                  <th style={{ padding: '12px' }}>Actions</th>
                </tr>
              </thead>
              <tbody>
                {filteredUsers.map(u => {
                  const status = u.effectiveSubscriptionStatus || 'free';
                  const isActive = status === 'active';
                  const isExpired = status === 'expired' || status === 'cancelled';
                  const provider = u.latestPaymentProvider || '';
                  const isUserTrial = Boolean(u.isFreeTrial) || (isActive && provider === 'free_trial');
                  const trialDaysLeft = u.freeTrialDaysRemaining || 90;
                  const cycle = String(u.latestBillingCycle || '').toLowerCase();
                  const packageLabel = isUserTrial
                    ? '3-Month Trial Package'
                    : (cycle === 'yearly'
                      ? 'Yearly Package (Premium Yearly)'
                      : (cycle === 'monthly' ? 'Monthly Package (Premium Monthly)' : (u.latestPlanName || '—')));
                  const amountLabel = isUserTrial
                    ? '£0.00 (Free Trial)'
                    : (u.latestFormattedAmount
                      ? `${u.latestFormattedAmount} (${u.latestCurrency || 'GBP'})`
                      : '—');

                  return (
                    <tr key={u.id} style={{ borderBottom: '1px solid #f1f5f9' }}>
                      <td style={{ padding: '12px', fontWeight: 700, color: '#475569' }}>#{u.id}</td>
                      <td style={{ padding: '12px' }}>
                        <div style={{ fontWeight: 700, color: '#0f172a' }}>{u.userName || 'Unnamed User'}</div>
                        <div style={{ fontSize: '12px', color: '#64748b' }}>
                          {u.userEmail || u.userMobile || 'No contact info'}
                        </div>
                      </td>
                      <td style={{ padding: '12px' }}>
                        <span style={{
                          padding: '4px 10px',
                          borderRadius: '999px',
                          fontSize: '11px',
                          fontWeight: 800,
                          textTransform: 'uppercase',
                          background: isActive ? '#d1fae5' : isExpired ? '#fef3c7' : '#f1f5f9',
                          color: isActive ? '#065f46' : isExpired ? '#92400e' : '#475569'
                        }}>
                          {isActive
                            ? 'Active Subscriber'
                            : isExpired
                              ? `${status}`
                              : 'Free User'}
                        </span>
                      </td>
                      <td style={{ padding: '12px' }}>
                        {isUserTrial ? (
                          <div>
                            <div style={{ fontWeight: 800, color: '#0f172a', fontSize: '12.5px' }}>
                              Free User • Expires in {trialDaysLeft} Days
                            </div>
                            <div style={{ fontWeight: 700, color: '#2563eb', fontSize: '12px', marginTop: '2px' }}>
                              90-Day Login Free Trial (£0)
                            </div>
                          </div>
                        ) : (isActive || isExpired) && u.latestPlanName ? (
                          <div>
                            <div style={{ fontWeight: 800, color: '#0f172a', fontSize: '12.5px' }}>
                              {packageLabel}
                            </div>
                            <div style={{ fontWeight: 700, color: '#059669', fontSize: '12px', marginTop: '2px' }}>
                              Amount: {amountLabel}
                            </div>
                          </div>
                        ) : (
                          <span style={{ color: '#94a3b8', fontSize: '12px' }}>No Package (£0)</span>
                        )}
                      </td>
                      <td style={{ padding: '12px', color: '#475569', fontSize: '12px' }}>
                        {u.subscription_expiry_date
                          ? new Date(u.subscription_expiry_date).toLocaleString()
                          : '—'}
                      </td>
                      <td style={{ padding: '12px', fontSize: '12px' }}>
                        {isUserTrial ? (
                          <span style={{
                            display: 'inline-block',
                            padding: '4px 10px',
                            borderRadius: '6px',
                            background: '#ede9fe',
                            color: '#6d28d9',
                            fontWeight: 800,
                            fontSize: '11.5px'
                          }}>
                            3-Month Trial ({trialDaysLeft} Days Left)
                          </span>
                        ) : isActive ? (
                          <span style={{
                            display: 'inline-block',
                            padding: '4px 10px',
                            borderRadius: '6px',
                            background: '#d1fae5',
                            color: '#065f46',
                            fontWeight: 800,
                            fontSize: '11.5px'
                          }}>
                            Sub Mode ({u.latestPlanName || 'Active Subscriber'})
                          </span>
                        ) : isFreeMode ? (
                          <span style={{
                            display: 'inline-block',
                            padding: '4px 10px',
                            borderRadius: '6px',
                            background: '#d1fae5',
                            color: '#047857',
                            fontWeight: 800,
                            fontSize: '11.5px'
                          }}>
                            All Free Mode
                          </span>
                        ) : isSubMode ? (
                          <span style={{
                            display: 'inline-block',
                            padding: '4px 10px',
                            borderRadius: '6px',
                            background: '#fee2e2',
                            color: '#b91c1c',
                            fontWeight: 800,
                            fontSize: '11.5px'
                          }}>
                            Sub Mode
                          </span>
                        ) : (
                          <span style={{
                            display: 'inline-block',
                            padding: '4px 10px',
                            borderRadius: '6px',
                            background: '#dbeafe',
                            color: '#1d4ed8',
                            fontWeight: 800,
                            fontSize: '11.5px'
                          }}>
                            Ad Mode
                          </span>
                        )}
                      </td>
                      <td style={{ padding: '12px' }}>
                        {isUserTrial ? (
                          <span style={{
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: '6px',
                            padding: '5px 12px',
                            borderRadius: '999px',
                            fontSize: '11.5px',
                            fontWeight: 800,
                            background: '#dbeafe',
                            color: '#1d4ed8'
                          }}>
                            Auto 3-Month Login Trial ({trialDaysLeft}d left)
                          </span>
                        ) : isActive ? (
                          <span style={{
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: '6px',
                            padding: '5px 12px',
                            borderRadius: '999px',
                            fontSize: '11.5px',
                            fontWeight: 800,
                            background: '#ede9fe',
                            color: '#5b21b6'
                          }}>
                            {`Auto-Enabled via Stripe (${u.latestPlanName || 'Premium'})`}
                          </span>
                        ) : (
                          <span style={{
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: '6px',
                            padding: '5px 12px',
                            borderRadius: '999px',
                            fontSize: '11.5px',
                            fontWeight: 700,
                            background: '#f1f5f9',
                            color: '#64748b'
                          }}>
                            Auto-Enables When User Pays via Stripe
                          </span>
                        )}
                      </td>
                      <td style={{ padding: '12px' }}>
                        {isActive ? (
                          <button
                            type="button"
                            disabled={isSaving}
                            onClick={() => handleUserSubscriptionAction(u.id, 'expire')}
                            title="Switch off and end this user's active subscription"
                            style={{
                              display: 'inline-flex',
                              alignItems: 'center',
                              gap: '7px',
                              padding: '6px 12px',
                              borderRadius: '999px',
                              border: '1px solid #f59e0b',
                              background: '#fffbeb',
                              color: '#b45309',
                              fontWeight: 800,
                              fontSize: '11.5px',
                              cursor: 'pointer',
                              whiteSpace: 'nowrap'
                            }}
                          >
                            <span
                              style={{
                                display: 'inline-flex',
                                alignItems: 'center',
                                width: '26px',
                                height: '15px',
                                borderRadius: '999px',
                                background: '#10b981',
                                padding: '2px',
                                justifyContent: 'flex-end',
                                transition: 'all 0.2s ease'
                              }}
                            >
                              <span
                                style={{
                                  width: '11px',
                                  height: '11px',
                                  borderRadius: '50%',
                                  background: '#ffffff'
                                }}
                              />
                            </span>
                            End Subscription
                          </button>
                        ) : (
                          <span style={{ color: '#cbd5e1', fontSize: '12px' }}>—</span>
                        )}
                      </td>
                    </tr>
                  );
                })}
                {filteredUsers.length === 0 && (
                  <tr>
                    <td colSpan={8} style={{ padding: '24px', textAlign: 'center', color: '#94a3b8' }}>
                      No matching users found.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* SUB-TAB 2: COUNTRY PACKAGE PRICING (MONTHLY & YEARLY PER COUNTRY) */}
      {subTab === 'plans' && (
        <div style={{ background: '#fff', borderRadius: '16px', padding: '22px', border: '1px solid #e2e8f0' }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '12px', marginBottom: '16px' }}>
            <div>
              <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 800, color: '#0f172a' }}>
                Country-Wise Package Pricing (Monthly & Yearly)
              </h3>
              <p style={{ margin: '4px 0 0 0', fontSize: '13px', color: '#64748b' }}>
                Add or edit Monthly and Yearly subscription prices for each country. Users in the mobile app see the price configured for their registered country code.
              </p>
            </div>
            <button
              type="button"
              onClick={() => setShowAddCountryModal(prev => !prev)}
              style={{
                padding: '11px 20px',
                borderRadius: '10px',
                border: 'none',
                background: showAddCountryModal ? '#475569' : '#635bff',
                color: '#fff',
                fontWeight: 800,
                fontSize: '13.5px',
                cursor: 'pointer'
              }}
            >
              {showAddCountryModal ? '✕ Close Add Form' : '+ Add Country Package'}
            </button>
          </div>

          {showAddCountryModal && (
            <form
              onSubmit={handleAddCountryPackage}
              style={{
                background: '#f8fafc',
                border: '1px solid #cbd5e1',
                borderRadius: '14px',
                padding: '18px',
                marginBottom: '20px'
              }}
            >
              <div style={{ fontWeight: 800, fontSize: '14.5px', color: '#0f172a', marginBottom: '12px' }}>
                Add / Update Country Package Cost
              </div>
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))', gap: '12px', alignItems: 'end' }}>
                <div>
                  <label style={{ display: 'block', fontSize: '11.5px', fontWeight: 800, color: '#475569', marginBottom: '5px' }}>
                    SELECT PRESET COUNTRY
                  </label>
                  <select
                    value={newCountryForm.countryCode}
                    onChange={e => {
                      const code = e.target.value;
                      const found = COUNTRY_PRESETS.find(c => c.countryCode === code);
                      if (found) {
                        const existing = countryPricesForm[code];
                        setNewCountryForm({
                          countryCode: found.countryCode,
                          countryName: found.countryName,
                          dialCode: found.dialCode,
                          currency: found.currency,
                          symbol: found.symbol,
                          monthlyPrice: String(existing?.monthlyPrice ?? found.monthlyPrice),
                          yearlyPrice: String(existing?.yearlyPrice ?? found.yearlyPrice)
                        });
                      } else {
                        setNewCountryForm(prev => ({ ...prev, countryCode: code }));
                      }
                    }}
                    style={{ width: '100%', padding: '9px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontWeight: 700, fontSize: '13px' }}
                  >
                    {COUNTRY_PRESETS.map(c => (
                      <option key={c.countryCode} value={c.countryCode}>
                        {c.countryName} ({c.countryCode}) — {c.dialCode} ({c.currency})
                      </option>
                    ))}
                  </select>
                </div>

                <div>
                  <label style={{ display: 'block', fontSize: '11.5px', fontWeight: 800, color: '#475569', marginBottom: '5px' }}>
                    COUNTRY NAME
                  </label>
                  <input
                    type="text"
                    required
                    value={newCountryForm.countryName}
                    onChange={e => setNewCountryForm(prev => ({ ...prev, countryName: e.target.value }))}
                    style={{ width: '100%', padding: '9px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontWeight: 700, fontSize: '13px', boxSizing: 'border-box' }}
                  />
                </div>

                <div>
                  <label style={{ display: 'block', fontSize: '11.5px', fontWeight: 800, color: '#475569', marginBottom: '5px' }}>
                    DIAL CODE & CURRENCY
                  </label>
                  <div style={{ display: 'flex', gap: '6px' }}>
                    <input
                      type="text"
                      placeholder="+91"
                      value={newCountryForm.dialCode}
                      onChange={e => setNewCountryForm(prev => ({ ...prev, dialCode: e.target.value }))}
                      style={{ width: '50%', padding: '9px 8px', borderRadius: '8px', border: '1px solid #cbd5e1', fontWeight: 700, fontSize: '13px', boxSizing: 'border-box' }}
                    />
                    <input
                      type="text"
                      placeholder="INR"
                      value={newCountryForm.currency}
                      onChange={e => setNewCountryForm(prev => ({ ...prev, currency: e.target.value.toUpperCase() }))}
                      style={{ width: '50%', padding: '9px 8px', borderRadius: '8px', border: '1px solid #cbd5e1', fontWeight: 700, fontSize: '13px', boxSizing: 'border-box' }}
                    />
                  </div>
                </div>

                <div>
                  <label style={{ display: 'block', fontSize: '11.5px', fontWeight: 800, color: '#475569', marginBottom: '5px' }}>
                    MONTHLY PRICE ({newCountryForm.symbol.trim()})
                  </label>
                  <input
                    type="number"
                    step="0.01"
                    min="0.5"
                    required
                    value={newCountryForm.monthlyPrice}
                    onChange={e => setNewCountryForm(prev => ({ ...prev, monthlyPrice: e.target.value }))}
                    style={{ width: '100%', padding: '9px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontWeight: 800, fontSize: '13.5px', boxSizing: 'border-box' }}
                  />
                </div>

                <div>
                  <label style={{ display: 'block', fontSize: '11.5px', fontWeight: 800, color: '#475569', marginBottom: '5px' }}>
                    YEARLY PRICE ({newCountryForm.symbol.trim()})
                  </label>
                  <input
                    type="number"
                    step="0.01"
                    min="0.5"
                    required
                    value={newCountryForm.yearlyPrice}
                    onChange={e => setNewCountryForm(prev => ({ ...prev, yearlyPrice: e.target.value }))}
                    style={{ width: '100%', padding: '9px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontWeight: 800, fontSize: '13.5px', boxSizing: 'border-box' }}
                  />
                </div>

                <div>
                  <button
                    type="submit"
                    disabled={isSaving}
                    style={{
                      width: '100%',
                      padding: '10px 16px',
                      borderRadius: '8px',
                      border: 'none',
                      background: '#10b981',
                      color: '#fff',
                      fontWeight: 800,
                      fontSize: '13px',
                      cursor: 'pointer'
                    }}
                  >
                    {isSaving ? 'Adding...' : '+ Add Country'}
                  </button>
                </div>
              </div>
            </form>
          )}

          <div style={{ overflowX: 'auto' }}>
            <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
              <thead>
                <tr style={{ background: '#f8fafc', textAlign: 'left', borderBottom: '2px solid #e2e8f0' }}>
                  <th style={{ padding: '12px' }}>Country</th>
                  <th style={{ padding: '12px' }}>Dial Code</th>
                  <th style={{ padding: '12px' }}>Currency</th>
                  <th style={{ padding: '12px' }}>Monthly Package Price</th>
                  <th style={{ padding: '12px' }}>Yearly Package Price</th>
                  <th style={{ padding: '12px' }}>Mobile App Display Preview</th>
                  <th style={{ padding: '12px', textAlign: 'right' }}>Actions</th>
                </tr>
              </thead>
              <tbody>
                {(data?.country_price_matrix || []).map(item => {
                  const currentEntry = countryPricesForm[item.countryCode] || {
                    ...item,
                    monthlyPrice: item.monthlyPrice,
                    yearlyPrice: item.yearlyPrice
                  };
                  const isRowChanged =
                    Number(currentEntry.monthlyPrice) !== Number(item.monthlyPrice) ||
                    Number(currentEntry.yearlyPrice) !== Number(item.yearlyPrice);
                  return (
                    <tr key={item.countryCode} style={{ borderBottom: '1px solid #f1f5f9' }}>
                      <td style={{ padding: '12px', fontWeight: 800, color: '#0f172a' }}>
                        {item.countryName} ({item.countryCode})
                      </td>
                      <td style={{ padding: '12px', fontWeight: 700, color: '#475569' }}>
                        {item.dialCode || '—'}
                      </td>
                      <td style={{ padding: '12px' }}>
                        <span style={{
                          padding: '4px 10px',
                          borderRadius: '6px',
                          background: '#f1f5f9',
                          color: '#0f172a',
                          fontWeight: 800,
                          fontSize: '12px'
                        }}>
                          {item.currency} ({item.symbol.trim()})
                        </span>
                      </td>
                      <td style={{ padding: '12px', maxWidth: '180px' }}>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                          <span style={{ fontWeight: 800, color: '#475569', minWidth: '28px' }}>{item.symbol}</span>
                          <input
                            type="number"
                            step="0.01"
                            min="0.5"
                            value={currentEntry.monthlyPrice ?? ''}
                            onChange={e => {
                              const val = e.target.value;
                              setCountryPricesForm(prev => ({
                                ...prev,
                                [item.countryCode]: {
                                  ...currentEntry,
                                  monthlyPrice: val
                                }
                              }));
                            }}
                            style={{
                              width: '110px',
                              padding: '8px 10px',
                              borderRadius: '8px',
                              border: '1px solid #cbd5e1',
                              fontWeight: 800,
                              fontSize: '13.5px'
                            }}
                          />
                        </div>
                      </td>
                      <td style={{ padding: '12px', maxWidth: '180px' }}>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '6px' }}>
                          <span style={{ fontWeight: 800, color: '#475569', minWidth: '28px' }}>{item.symbol}</span>
                          <input
                            type="number"
                            step="0.01"
                            min="0.5"
                            value={currentEntry.yearlyPrice ?? ''}
                            onChange={e => {
                              const val = e.target.value;
                              setCountryPricesForm(prev => ({
                                ...prev,
                                [item.countryCode]: {
                                  ...currentEntry,
                                  yearlyPrice: val
                                }
                              }));
                            }}
                            style={{
                              width: '110px',
                              padding: '8px 10px',
                              borderRadius: '8px',
                              border: '1px solid #cbd5e1',
                              fontWeight: 800,
                              fontSize: '13.5px'
                            }}
                          />
                        </div>
                      </td>
                      <td style={{ padding: '12px', fontWeight: 700, color: '#059669' }}>
                        Monthly: {item.symbol}{currentEntry.monthlyPrice || 0} • Yearly: {item.symbol}{currentEntry.yearlyPrice || 0}
                      </td>
                      <td style={{ padding: '12px', textAlign: 'right', whiteSpace: 'nowrap' }}>
                        {isRowChanged && (
                          <button
                            type="button"
                            disabled={isSaving}
                            onClick={() => saveCountryPricesMap(countryPricesForm, `Saved ${item.countryName} (${item.countryCode}) package prices!`)}
                            style={{
                              padding: '6px 12px',
                              borderRadius: '6px',
                              border: 'none',
                              background: '#10b981',
                              color: '#fff',
                              fontWeight: 800,
                              fontSize: '12px',
                              cursor: 'pointer',
                              marginRight: '6px'
                            }}
                          >
                            Save
                          </button>
                        )}
                        <button
                          type="button"
                          disabled={isSaving}
                          onClick={() => handleDeleteCountryPackage(item.countryCode, item.countryName)}
                          style={{
                            padding: '6px 12px',
                            borderRadius: '6px',
                            border: '1px solid #fecaca',
                            background: '#fef2f2',
                            color: '#dc2626',
                            fontWeight: 700,
                            fontSize: '12px',
                            cursor: 'pointer'
                          }}
                        >
                          Remove
                        </button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* SUB-TAB 3: STRIPE SUBSCRIPTIONS */}
      {subTab === 'subscriptions' && (
        <div style={{ background: '#fff', borderRadius: '16px', padding: '22px', border: '1px solid #e2e8f0' }}>
          <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', marginBottom: '16px' }}>
            {[
              { id: 'all', label: `All (${allSubscriptions.length})` },
              { id: 'active', label: `Active (${stats.activeSubscriptionsCount || 0})` },
              { id: 'pending', label: `Awaiting Stripe Checkout (${pendingRequests.length})` },
              { id: 'expired', label: `Expired (${stats.expiredSubscriptionsCount || 0})` },
              { id: 'cancelled', label: `Cancelled (${stats.cancelledSubscriptionsCount || 0})` }
            ].map(f => (
              <button
                key={f.id}
                type="button"
                onClick={() => setSubStatusFilter(f.id)}
                style={{
                  padding: '7px 14px',
                  borderRadius: '999px',
                  border: subStatusFilter === f.id ? '2px solid #0f172a' : '1px solid #cbd5e1',
                  background: subStatusFilter === f.id ? '#0f172a' : '#fff',
                  color: subStatusFilter === f.id ? '#fff' : '#475569',
                  fontWeight: 700,
                  fontSize: '12px',
                  cursor: 'pointer'
                }}
              >
                {f.label}
              </button>
            ))}
          </div>

          <div style={{ overflowX: 'auto' }}>
            <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
              <thead>
                <tr style={{ background: '#f8fafc', textAlign: 'left', borderBottom: '2px solid #e2e8f0' }}>
                  <th style={{ padding: '10px' }}>ID</th>
                  <th style={{ padding: '10px' }}>User</th>
                  <th style={{ padding: '10px' }}>Plan</th>
                  <th style={{ padding: '10px' }}>Status</th>
                  <th style={{ padding: '10px' }}>Start / Expiry</th>
                  <th style={{ padding: '10px' }}>Automatic Payment Verification</th>
                </tr>
              </thead>
              <tbody>
                {filteredSubscriptions.map(sub => (
                  <tr key={sub.id} style={{ borderBottom: '1px solid #f1f5f9' }}>
                    <td style={{ padding: '10px', fontWeight: 700 }}>#{sub.id}</td>
                    <td style={{ padding: '10px' }}>
                      <div style={{ fontWeight: 700 }}>{sub.user?.userName || `User #${sub.userId}`}</div>
                      <div style={{ fontSize: '11.5px', color: '#64748b' }}>{sub.user?.userEmail || sub.user?.userMobile || ''}</div>
                    </td>
                    <td style={{ padding: '10px' }}>
                      <div style={{ fontWeight: 700 }}>{sub.planName}</div>
                      <div style={{ fontSize: '11.5px', color: '#64748b' }}>
                        {sub.currency === 'INR' ? '₹' : sub.currency === 'USD' ? '$' : sub.currency === 'EUR' ? '€' : '£'}{sub.price} ({sub.currency || 'GBP'} • {sub.billingCycle})
                      </div>
                    </td>
                    <td style={{ padding: '10px' }}>
                      <span style={{
                        padding: '3px 10px',
                        borderRadius: '999px',
                        fontSize: '11px',
                        fontWeight: 800,
                        textTransform: 'uppercase',
                        background: sub.status === 'active' ? '#d1fae5' : sub.status === 'pending' ? '#fef3c7' : '#fee2e2',
                        color: sub.status === 'active' ? '#065f46' : sub.status === 'pending' ? '#92400e' : '#991b1b'
                      }}>
                        {sub.status}
                      </span>
                    </td>
                    <td style={{ padding: '10px', fontSize: '12px', color: '#475569' }}>
                      <div>Start: {sub.startDate ? new Date(sub.startDate).toLocaleDateString() : '—'}</div>
                      <div>Expires: {sub.expiryDate ? new Date(sub.expiryDate).toLocaleString() : '—'}</div>
                    </td>
                    <td style={{ padding: '10px', fontSize: '12px' }}>
                      <div style={{ fontWeight: 700, color: sub.status === 'active' ? '#5b21b6' : '#64748b' }}>
                        {sub.paymentProvider === 'stripe' ? 'Automatic via Stripe' : sub.paymentProvider}
                      </div>
                      <div style={{ fontSize: '11px', fontFamily: 'monospace', color: '#64748b' }}>
                        {sub.orderId || '—'}
                      </div>
                    </td>
                  </tr>
                ))}
                {filteredSubscriptions.length === 0 && (
                  <tr>
                    <td colSpan={6} style={{ padding: '24px', textAlign: 'center', color: '#94a3b8' }}>
                      No subscription records found.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* SUB-TAB 4: PURCHASE & ACTIVATION HISTORY */}
      {subTab === 'history' && (
        <div style={{ background: '#fff', borderRadius: '16px', padding: '22px', border: '1px solid #e2e8f0' }}>
          <h3 style={{ margin: '0 0 14px 0', fontSize: '17px', fontWeight: 800 }}>
            Subscription Purchase & Support Activation History
          </h3>
          <div style={{ overflowX: 'auto' }}>
            <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '13px' }}>
              <thead>
                <tr style={{ background: '#f8fafc', textAlign: 'left', borderBottom: '2px solid #e2e8f0' }}>
                  <th style={{ padding: '10px' }}>Order / Ref ID</th>
                  <th style={{ padding: '10px' }}>User</th>
                  <th style={{ padding: '10px' }}>Plan & Price</th>
                  <th style={{ padding: '10px' }}>Source</th>
                  <th style={{ padding: '10px' }}>Verification</th>
                  <th style={{ padding: '10px' }}>Notes</th>
                  <th style={{ padding: '10px' }}>Date</th>
                </tr>
              </thead>
              <tbody>
                {allSubscriptions.map(sub => (
                  <tr key={sub.id} style={{ borderBottom: '1px solid #f1f5f9' }}>
                    <td style={{ padding: '10px', fontFamily: 'monospace', fontSize: '12px' }}>
                      {sub.orderId || `SUB-${sub.id}`}
                    </td>
                    <td style={{ padding: '10px' }}>
                      {sub.user?.userName || `User #${sub.userId}`}
                    </td>
                    <td style={{ padding: '10px', fontWeight: 700 }}>
                      {sub.planName} • {sub.currency === 'INR' ? '₹' : sub.currency === 'USD' ? '$' : sub.currency === 'EUR' ? '€' : '£'}{sub.price} ({sub.currency || 'GBP'})
                    </td>
                    <td style={{ padding: '10px', fontSize: '12px' }}>
                      {sub.paymentProvider}
                    </td>
                    <td style={{ padding: '10px' }}>
                      <span style={{
                        padding: '2px 8px',
                        borderRadius: '999px',
                        fontSize: '11px',
                        fontWeight: 700,
                        background: sub.verificationStatus === 'verified' ? '#dcfce7' : sub.verificationStatus === 'pending' ? '#fef3c7' : '#fee2e2',
                        color: sub.verificationStatus === 'verified' ? '#166534' : sub.verificationStatus === 'pending' ? '#92400e' : '#991b1b'
                      }}>
                        {sub.verificationStatus}
                      </span>
                    </td>
                    <td style={{ padding: '10px', fontSize: '12px', color: '#475569' }}>
                      {sub.notes || '—'}
                    </td>
                    <td style={{ padding: '10px', fontSize: '12px', color: '#64748b' }}>
                      {sub.createdAt ? new Date(sub.createdAt).toLocaleString() : '—'}
                    </td>
                  </tr>
                ))}
                {allSubscriptions.length === 0 && (
                  <tr>
                    <td colSpan={7} style={{ padding: '24px', textAlign: 'center', color: '#94a3b8' }}>
                      No purchase history entries yet.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </div>
  );
}
