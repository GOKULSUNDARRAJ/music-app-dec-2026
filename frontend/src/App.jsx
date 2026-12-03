import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import api, { setAuthToken } from './api';
import MonetizationSettings from './MonetizationSettings';
import PaymentGatewayAdmin from './PaymentGatewayAdmin';
import ListenTogetherAdmin from './ListenTogetherAdmin';

const TABS = ['Dashboard', 'Release Config', 'Monetization', 'Payment Gateway', 'Listen Together', 'Sections', 'Categories', 'AI Playlist', 'All Songs', 'Advanced Bulk', 'Attributes', 'Lyrics', 'Menu', 'Users', 'Ads'];
const formatEntityId = (prefix, id) => `${prefix}_${String(id).padStart(3, '0')}`;

function DualScrollContainer({ children, className = "table-container", style = {}, minWidth = 1600 }) {
  const topRef = useRef(null);
  const bottomRef = useRef(null);
  const bottomTrackRef = useRef(null);
  const [scrollWidth, setScrollWidth] = useState(minWidth);
  const [canScroll, setCanScroll] = useState(true);
  const [floatingStyle, setFloatingStyle] = useState({ isFloating: false, left: 0, width: '100%' });
  const isSyncing = useRef(false);

  const updateDimensionsAndPosition = useCallback(() => {
    if (!bottomRef.current) return;
    const el = bottomRef.current;
    const sw = el.scrollWidth;
    const cw = el.clientWidth;
    setScrollWidth(sw);
    const overflowing = sw > cw;
    setCanScroll(overflowing);

    if (overflowing) {
      const rect = el.getBoundingClientRect();
      const viewportHeight = window.innerHeight || document.documentElement.clientHeight;
      // Is table visible in viewport, and is its bottom below the viewport?
      const isVisible = rect.top < viewportHeight && rect.bottom > 80;
      const isBottomBelowScreen = rect.bottom > viewportHeight;
      const shouldFloat = isVisible && isBottomBelowScreen;

      setFloatingStyle({
        isFloating: shouldFloat,
        left: Math.max(0, rect.left),
        width: Math.min(window.innerWidth, rect.width)
      });
    } else {
      setFloatingStyle(prev => ({ ...prev, isFloating: false }));
    }

    // Sync scroll positions
    if (!isSyncing.current) {
      const currentScrollLeft = el.scrollLeft;
      if (topRef.current && Math.abs(topRef.current.scrollLeft - currentScrollLeft) > 1) {
        topRef.current.scrollLeft = currentScrollLeft;
      }
      if (bottomTrackRef.current && Math.abs(bottomTrackRef.current.scrollLeft - currentScrollLeft) > 1) {
        bottomTrackRef.current.scrollLeft = currentScrollLeft;
      }
    }
  }, []);

  useEffect(() => {
    updateDimensionsAndPosition();
    const el = bottomRef.current;
    if (!el) return;

    let ro;
    if (typeof ResizeObserver !== 'undefined') {
      ro = new ResizeObserver(() => {
        updateDimensionsAndPosition();
      });
      ro.observe(el);
      if (el.firstElementChild) {
        ro.observe(el.firstElementChild);
      }
    }

    window.addEventListener('resize', updateDimensionsAndPosition);
    window.addEventListener('scroll', updateDimensionsAndPosition, { passive: true });

    return () => {
      if (ro) ro.disconnect();
      window.removeEventListener('resize', updateDimensionsAndPosition);
      window.removeEventListener('scroll', updateDimensionsAndPosition);
    };
  }, [updateDimensionsAndPosition, children]);

  const syncScroll = (sourceLeft, sourceEl) => {
    if (isSyncing.current) return;
    isSyncing.current = true;

    if (bottomRef.current && bottomRef.current !== sourceEl) {
      bottomRef.current.scrollLeft = sourceLeft;
    }
    if (topRef.current && topRef.current !== sourceEl) {
      topRef.current.scrollLeft = sourceLeft;
    }
    if (bottomTrackRef.current && bottomTrackRef.current !== sourceEl) {
      bottomTrackRef.current.scrollLeft = sourceLeft;
    }

    requestAnimationFrame(() => {
      isSyncing.current = false;
    });
  };

  const handleTopScroll = (e) => {
    syncScroll(e.target.scrollLeft, e.target);
  };

  const handleTableScroll = (e) => {
    syncScroll(e.target.scrollLeft, e.target);
  };

  const handleBottomTrackScroll = (e) => {
    syncScroll(e.target.scrollLeft, e.target);
  };

  const scrollToEnd = () => {
    if (bottomRef.current) {
      const maxScroll = bottomRef.current.scrollWidth - bottomRef.current.clientWidth;
      bottomRef.current.scrollTo({ left: maxScroll, behavior: 'smooth' });
    }
  };

  const scrollToStart = () => {
    if (bottomRef.current) {
      bottomRef.current.scrollTo({ left: 0, behavior: 'smooth' });
    }
  };

  const scrollLeftStep = () => {
    if (bottomRef.current) {
      const newLeft = Math.max(0, bottomRef.current.scrollLeft - 350);
      bottomRef.current.scrollTo({ left: newLeft, behavior: 'smooth' });
    }
  };

  const scrollRightStep = () => {
    if (bottomRef.current) {
      const maxScroll = bottomRef.current.scrollWidth - bottomRef.current.clientWidth;
      const newLeft = Math.min(maxScroll, bottomRef.current.scrollLeft + 350);
      bottomRef.current.scrollTo({ left: newLeft, behavior: 'smooth' });
    }
  };

  const scrollToTableTop = () => {
    window.scrollTo({ top: 0, behavior: 'smooth' });
    if (document.documentElement) document.documentElement.scrollTo({ top: 0, behavior: 'smooth' });
    if (document.body) document.body.scrollTo({ top: 0, behavior: 'smooth' });
  };

  const scrollToTableBottom = () => {
    const scrollHeight = Math.max(
      document.documentElement?.scrollHeight || 0,
      document.body?.scrollHeight || 0,
      window.innerHeight
    );
    window.scrollTo({ top: scrollHeight, behavior: 'smooth' });
    if (document.documentElement) document.documentElement.scrollTo({ top: scrollHeight, behavior: 'smooth' });
    if (document.body) document.body.scrollTo({ top: scrollHeight, behavior: 'smooth' });
  };

  const scrollStepUp = () => {
    window.scrollBy({ top: -500, behavior: 'smooth' });
  };

  const scrollStepDown = () => {
    window.scrollBy({ top: 500, behavior: 'smooth' });
  };

  const renderNavButtons = () => (
    <div style={{ display: 'flex', alignItems: 'center', gap: '5px', flexWrap: 'wrap' }}>
      <button
        type="button"
        className="scroll-nav-btn"
        onClick={scrollToStart}
        title="Scroll horizontally to start (Title, Cover)"
        style={{
          padding: '3px 8px',
          fontSize: '11px',
          fontWeight: '700',
          background: '#e0e7ff',
          color: '#4338ca',
          border: '1px solid #c7d2fe',
          borderRadius: '5px',
          cursor: 'pointer',
          lineHeight: '16px',
          display: 'flex',
          alignItems: 'center',
          gap: '3px'
        }}
      >
        <span>⏮</span> Start
      </button>
      <button
        type="button"
        className="scroll-nav-btn"
        onClick={scrollLeftStep}
        title="Scroll left"
        style={{
          padding: '3px 8px',
          fontSize: '11px',
          fontWeight: '700',
          background: '#f1f5f9',
          color: '#334155',
          border: '1px solid #cbd5e1',
          borderRadius: '5px',
          cursor: 'pointer',
          lineHeight: '16px'
        }}
      >
        ◀
      </button>
      <button
        type="button"
        className="scroll-nav-btn"
        onClick={scrollRightStep}
        title="Scroll right"
        style={{
          padding: '3px 8px',
          fontSize: '11px',
          fontWeight: '700',
          background: '#f1f5f9',
          color: '#334155',
          border: '1px solid #cbd5e1',
          borderRadius: '5px',
          cursor: 'pointer',
          lineHeight: '16px'
        }}
      >
        ▶
      </button>
      <button
        type="button"
        className="scroll-nav-btn"
        onClick={scrollToEnd}
        title="Scroll horizontally to end (Category, Year, Actions)"
        style={{
          padding: '3px 10px',
          fontSize: '11px',
          fontWeight: '700',
          background: '#6366f1',
          color: '#ffffff',
          border: '1px solid #4f46e5',
          borderRadius: '5px',
          cursor: 'pointer',
          lineHeight: '16px',
          display: 'flex',
          alignItems: 'center',
          gap: '3px',
          boxShadow: '0 2px 4px rgba(99, 102, 241, 0.25)'
        }}
      >
        End <span>⏭</span>
      </button>
    </div>
  );

  return (
    <div style={{ width: '100%', marginBottom: '20px', position: 'relative' }}>
      {/* Top horizontal scrollbar */}
      {canScroll && (
        <div
          style={{
            position: 'sticky',
            top: 0,
            zIndex: 15,
            background: '#fff',
            paddingTop: '4px',
            paddingBottom: '6px'
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '5px', padding: '0 2px' }}>
            <span style={{ fontSize: '11px', fontWeight: '700', color: '#4338ca', display: 'flex', alignItems: 'center', gap: '4px' }}>
              <span>↔</span> Horizontal Scroll (Top)
            </span>
            {renderNavButtons()}
          </div>
          <div
            ref={topRef}
            onScroll={handleTopScroll}
            className="top-scrollbar-container"
            style={{
              overflowX: 'auto',
              overflowY: 'hidden',
              width: '100%',
              height: '14px',
              background: '#f8fafc',
              border: '1px solid #e2e8f0',
              borderRadius: '6px'
            }}
            title="Scroll horizontally (Top)"
          >
            <div style={{ width: `${scrollWidth}px`, height: '1px' }} />
          </div>
        </div>
      )}

      {/* Main bottom scrollable table container */}
      <div
        ref={bottomRef}
        onScroll={handleTableScroll}
        className={`${className} hide-native-scrollbar`}
        style={{
          overflowX: 'auto',
          scrollbarWidth: 'none',
          msOverflowStyle: 'none',
          marginTop: 0,
          marginBottom: 0,
          ...style
        }}
      >
        {children}
      </div>

      {/* Bottom horizontal scrollbar - Floating when table bottom is offscreen, docked when at table bottom */}
      {canScroll && (
        <div
          style={
            floatingStyle.isFloating
              ? {
                  position: 'fixed',
                  bottom: 0,
                  left: `${floatingStyle.left}px`,
                  width: `${floatingStyle.width}px`,
                  zIndex: 999,
                  background: 'rgba(255, 255, 255, 0.96)',
                  backdropFilter: 'blur(8px)',
                  WebkitBackdropFilter: 'blur(8px)',
                  padding: '6px 14px 8px 14px',
                  boxShadow: '0 -4px 16px rgba(0, 0, 0, 0.12)',
                  borderTop: '2px solid #cbd5e1',
                  borderRadius: '8px 8px 0 0',
                  boxSizing: 'border-box'
                }
              : {
                  width: '100%',
                  marginTop: '8px',
                  padding: '2px 0'
                }
          }
        >
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '5px', padding: '0 2px' }}>
            <span style={{ fontSize: '11px', fontWeight: '700', color: '#4338ca', display: 'flex', alignItems: 'center', gap: '4px' }}>
              <span>↔</span> Horizontal Scroll (Bottom)
            </span>
            {renderNavButtons()}
          </div>
          <div
            ref={bottomTrackRef}
            onScroll={handleBottomTrackScroll}
            className="top-scrollbar-container"
            style={{
              overflowX: 'auto',
              overflowY: 'hidden',
              width: '100%',
              height: '14px',
              background: '#f8fafc',
              border: '1px solid #e2e8f0',
              borderRadius: '6px'
            }}
            title="Scroll horizontally (Bottom)"
          >
            <div style={{ width: `${scrollWidth}px`, height: '1px' }} />
          </div>
        </div>
      )}

      {/* Floating Vertical Navigation Dock on the right */}
      <div
        style={{
          position: 'fixed',
          right: '18px',
          top: '50%',
          transform: 'translateY(-50%)',
          zIndex: 1000,
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          gap: '8px',
          background: 'rgba(255, 255, 255, 0.96)',
          backdropFilter: 'blur(8px)',
          WebkitBackdropFilter: 'blur(8px)',
          padding: '10px 8px',
          borderRadius: '28px',
          boxShadow: '0 6px 24px rgba(0, 0, 0, 0.18)',
          border: '1px solid #cbd5e1'
        }}
      >
        <button
          type="button"
          className="scroll-nav-btn"
          onClick={scrollToTableTop}
          title="Scroll to Top of Page"
          style={{
            width: '42px',
            height: '42px',
            padding: 0,
            borderRadius: '50%',
            background: '#6366f1',
            color: '#fff',
            border: 'none',
            cursor: 'pointer',
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            boxShadow: '0 3px 8px rgba(99, 102, 241, 0.35)',
            boxSizing: 'border-box'
          }}
        >
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#ffffff" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', pointerEvents: 'none' }}>
            <polyline points="17 11 12 6 7 11"></polyline>
            <polyline points="17 18 12 13 7 18"></polyline>
          </svg>
          <span style={{ fontSize: '9px', marginTop: '1px', textTransform: 'uppercase', fontWeight: 800, color: '#ffffff' }}>Top</span>
        </button>

        <button
          type="button"
          className="scroll-nav-btn"
          onClick={scrollStepUp}
          title="Scroll Up"
          style={{
            width: '36px',
            height: '36px',
            padding: 0,
            borderRadius: '50%',
            background: '#ffffff',
            color: '#1e293b',
            border: '2px solid #94a3b8',
            cursor: 'pointer',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            boxShadow: '0 2px 5px rgba(0,0,0,0.08)',
            boxSizing: 'border-box'
          }}
        >
          <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="#1e293b" strokeWidth="3.2" strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', pointerEvents: 'none' }}>
            <polyline points="18 15 12 9 6 15"></polyline>
          </svg>
        </button>

        <button
          type="button"
          className="scroll-nav-btn"
          onClick={scrollStepDown}
          title="Scroll Down"
          style={{
            width: '36px',
            height: '36px',
            padding: 0,
            borderRadius: '50%',
            background: '#ffffff',
            color: '#1e293b',
            border: '2px solid #94a3b8',
            cursor: 'pointer',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            boxShadow: '0 2px 5px rgba(0,0,0,0.08)',
            boxSizing: 'border-box'
          }}
        >
          <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="#1e293b" strokeWidth="3.2" strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', pointerEvents: 'none' }}>
            <polyline points="6 9 12 15 18 9"></polyline>
          </svg>
        </button>

        <button
          type="button"
          className="scroll-nav-btn"
          onClick={scrollToTableBottom}
          title="Scroll to Bottom of Page"
          style={{
            width: '42px',
            height: '42px',
            padding: 0,
            borderRadius: '50%',
            background: '#4338ca',
            color: '#fff',
            border: 'none',
            cursor: 'pointer',
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            boxShadow: '0 3px 8px rgba(67, 56, 202, 0.35)',
            boxSizing: 'border-box'
          }}
        >
          <span style={{ fontSize: '9px', marginBottom: '1px', textTransform: 'uppercase', fontWeight: 800, color: '#ffffff' }}>Down</span>
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#ffffff" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', pointerEvents: 'none' }}>
            <polyline points="7 13 12 18 17 13"></polyline>
            <polyline points="7 6 12 11 17 6"></polyline>
          </svg>
        </button>
      </div>
    </div>
  );
}

function VerticalScrollNavDock() {
  const scrollToTop = () => {
    window.scrollTo({ top: 0, behavior: 'smooth' });
  };

  const scrollToBottom = () => {
    const scrollHeight = Math.max(
      document.documentElement?.scrollHeight || 0,
      document.body?.scrollHeight || 0,
      window.innerHeight
    );
    window.scrollTo({ top: scrollHeight, behavior: 'smooth' });
  };

  const scrollStepUp = () => {
    window.scrollBy({ top: -500, behavior: 'smooth' });
  };

  const scrollStepDown = () => {
    window.scrollBy({ top: 500, behavior: 'smooth' });
  };

  return (
    <div
      style={{
        position: 'fixed',
        right: '18px',
        top: '50%',
        transform: 'translateY(-50%)',
        zIndex: 1000,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        gap: '8px',
        background: 'rgba(255, 255, 255, 0.96)',
        backdropFilter: 'blur(8px)',
        WebkitBackdropFilter: 'blur(8px)',
        padding: '10px 8px',
        borderRadius: '28px',
        boxShadow: '0 6px 24px rgba(0, 0, 0, 0.18)',
        border: '1px solid #cbd5e1'
      }}
    >
      <button
        type="button"
        className="scroll-nav-btn"
        onClick={scrollToTop}
        title="Scroll to Top of Page"
        style={{
          width: '42px',
          height: '42px',
          padding: 0,
          borderRadius: '50%',
          background: '#6366f1',
          color: '#fff',
          border: 'none',
          cursor: 'pointer',
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          justifyContent: 'center',
          boxShadow: '0 3px 8px rgba(99, 102, 241, 0.35)',
          boxSizing: 'border-box'
        }}
      >
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#ffffff" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', pointerEvents: 'none' }}>
          <polyline points="17 11 12 6 7 11"></polyline>
          <polyline points="17 18 12 13 7 18"></polyline>
        </svg>
        <span style={{ fontSize: '9px', marginTop: '1px', textTransform: 'uppercase', fontWeight: 800, color: '#ffffff' }}>Top</span>
      </button>

      <button
        type="button"
        className="scroll-nav-btn"
        onClick={scrollStepUp}
        title="Scroll Up"
        style={{
          width: '36px',
          height: '36px',
          padding: 0,
          borderRadius: '50%',
          background: '#ffffff',
          color: '#1e293b',
          border: '2px solid #94a3b8',
          cursor: 'pointer',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          boxShadow: '0 2px 5px rgba(0,0,0,0.08)',
          boxSizing: 'border-box'
        }}
      >
        <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="#1e293b" strokeWidth="3.2" strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', pointerEvents: 'none' }}>
          <polyline points="18 15 12 9 6 15"></polyline>
        </svg>
      </button>

      <button
        type="button"
        className="scroll-nav-btn"
        onClick={scrollStepDown}
        title="Scroll Down"
        style={{
          width: '36px',
          height: '36px',
          padding: 0,
          borderRadius: '50%',
          background: '#ffffff',
          color: '#1e293b',
          border: '2px solid #94a3b8',
          cursor: 'pointer',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          boxShadow: '0 2px 5px rgba(0,0,0,0.08)',
          boxSizing: 'border-box'
        }}
      >
        <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="#1e293b" strokeWidth="3.2" strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', pointerEvents: 'none' }}>
          <polyline points="6 9 12 15 18 9"></polyline>
        </svg>
      </button>

      <button
        type="button"
        className="scroll-nav-btn"
        onClick={scrollToBottom}
        title="Scroll to Bottom of Page"
        style={{
          width: '42px',
          height: '42px',
          padding: 0,
          borderRadius: '50%',
          background: '#4338ca',
          color: '#fff',
          border: 'none',
          cursor: 'pointer',
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          justifyContent: 'center',
          boxShadow: '0 3px 8px rgba(67, 56, 202, 0.35)',
          boxSizing: 'border-box'
        }}
      >
        <span style={{ fontSize: '9px', marginBottom: '1px', textTransform: 'uppercase', fontWeight: 800, color: '#ffffff' }}>Down</span>
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#ffffff" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', pointerEvents: 'none' }}>
          <polyline points="7 13 12 18 17 13"></polyline>
          <polyline points="7 6 12 11 17 6"></polyline>
        </svg>
      </button>
    </div>
  );
}

function ScrollPaginationSentinel({ hasMore, isLoadingMore, onLoadMore, shownCount, totalCount, itemLabel = 'items' }) {
  const sentinelRef = useRef(null);
  const onLoadMoreRef = useRef(onLoadMore);

  useEffect(() => {
    onLoadMoreRef.current = onLoadMore;
  }, [onLoadMore]);

  useEffect(() => {
    if (!hasMore) return;

    const checkWindowScroll = () => {
      const scrollBottom = window.innerHeight + window.scrollY;
      const docHeight = Math.max(
        document.documentElement?.scrollHeight || 0,
        document.body?.scrollHeight || 0
      );
      if (docHeight - scrollBottom <= 650) {
        if (onLoadMoreRef.current) onLoadMoreRef.current();
      }
    };

    let observer;
    if (typeof IntersectionObserver !== 'undefined' && sentinelRef.current) {
      observer = new IntersectionObserver(
        (entries) => {
          if (entries[0]?.isIntersecting && onLoadMoreRef.current) {
            onLoadMoreRef.current();
          }
        },
        { root: null, rootMargin: '500px 0px', threshold: 0 }
      );
      observer.observe(sentinelRef.current);
    }

    window.addEventListener('scroll', checkWindowScroll, { passive: true });
    window.addEventListener('resize', checkWindowScroll, { passive: true });

    return () => {
      if (observer) observer.disconnect();
      window.removeEventListener('scroll', checkWindowScroll);
      window.removeEventListener('resize', checkWindowScroll);
    };
  }, [hasMore, shownCount, isLoadingMore]);

  if (shownCount === 0 && !isLoadingMore) return null;

  return (
    <div
      ref={sentinelRef}
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        justifyContent: 'center',
        padding: '20px 16px',
        marginTop: '12px',
        color: '#64748b',
        fontSize: '13px',
        fontWeight: 600,
        gap: '10px'
      }}
    >
      {isLoadingMore ? (
        <div style={{ display: 'inline-flex', alignItems: 'center', gap: '10px', background: '#eef2ff', color: '#4338ca', padding: '8px 18px', borderRadius: '20px', border: '1px solid #c7d2fe' }}>
          <span
            style={{
              width: '16px',
              height: '16px',
              border: '2.5px solid #4338ca',
              borderTopColor: 'transparent',
              borderRadius: '50%',
              display: 'inline-block',
              animation: 'spin 0.8s linear infinite'
            }}
          />
          <span>Loading more {itemLabel}... ({shownCount} of {totalCount})</span>
        </div>
      ) : hasMore ? (
        <button
          type="button"
          onClick={() => onLoadMore && onLoadMore()}
          style={{
            background: '#f8fafc',
            color: '#4338ca',
            border: '1px solid #cbd5e1',
            padding: '8px 20px',
            borderRadius: '20px',
            fontSize: '13px',
            fontWeight: 600,
            cursor: 'pointer'
          }}
        >
          Showing {shownCount} of {totalCount} {itemLabel} — Scroll down or click to load more
        </button>
      ) : (
        <span style={{ color: '#94a3b8', fontSize: '12px' }}>
          Showing all {shownCount} {itemLabel}
        </span>
      )}
    </div>
  );
}

function Login({ onSuccess }) {
  const [form, setForm] = useState({ username: 'admin', password: 'admin123' });
  const [error, setError] = useState('');

  const handleSubmit = async (e) => {
    e.preventDefault();
    setError('');
    try {
      const { data } = await api.post('/admin/login', form);
      const token = data?.response?.access_token || data?.token;
      if (!token) {
        throw new Error('No access token in response');
      }
      setAuthToken(token);
      onSuccess();
    } catch (err) {
      setError(err.response?.data?.message || 'Login failed');
    }
  };

  return (
    <div className="centered">
      <form className="card form" onSubmit={handleSubmit}>
        <h2>Admin Login</h2>
        <input
          placeholder="Username"
          value={form.username}
          onChange={(e) => setForm((p) => ({ ...p, username: e.target.value }))}
        />
        <input
          type="password"
          placeholder="Password"
          value={form.password}
          onChange={(e) => setForm((p) => ({ ...p, password: e.target.value }))}
        />
        {error && <p className="error">{error}</p>}
        <button type="submit">Login</button>
      </form>
    </div>
  );
}

function App() {
  const [isLoggedIn, setIsLoggedIn] = useState(Boolean(localStorage.getItem('adminToken')));
  const [activeTab, setActiveTab] = useState('Dashboard');
  const [contentTypes, setContentTypes] = useState([]);
  const [contentType, setContentType] = useState('');
  const [refreshKey, setRefreshKey] = useState(0);
  const [songToEdit, setSongToEdit] = useState(null);
  const [initialSectionFilter, setInitialSectionFilter] = useState('');
  const [initialFormSection, setInitialFormSection] = useState('');

  const onDataChange = () => setRefreshKey((p) => p + 1);

  useEffect(() => {
    if (isLoggedIn) {
      api.get('/admin/menu?menuType=top').then(res => {
        if (res.data && res.data.length > 0) {
          const types = res.data.map(m => ({
            value: m.menuName.toLowerCase().replace(/[^a-z0-9]/g, ''),
            label: m.menuName
          }));
          setContentTypes(types);
          setContentType(prev => {
            if (!prev || !types.some(t => t.value === prev)) {
              return types[0].value;
            }
            return prev;
          });
        }
      }).catch(console.error);
    }
  }, [isLoggedIn, refreshKey]);

  if (!isLoggedIn) {
    return <Login onSuccess={() => setIsLoggedIn(true)} />;
  }

  return (
    <div className="layout">
      <aside className="sidebar">
        <h1>Music Admin</h1>
        {TABS.map((tab) => (
          <button
            key={tab}
            className={activeTab === tab ? 'active' : ''}
            onClick={() => setActiveTab(tab)}
          >
            <span style={{ fontSize: '1.2rem' }}>
              {tab === 'Dashboard' && '📊'}
              {tab === 'Release Config' && '🛡️'}
              {tab === 'Monetization' && '💰'}
              {tab === 'Payment Gateway' && '💳'}
              {tab === 'Sections' && '🗂️'}
              {tab === 'Categories' && '📂'}
              {tab === 'Listen Together' && '🎧'}
              {tab === 'AI Playlist' && '✨'}
              {tab === 'Songs' && '🎵'}
              {tab === 'All Songs' && '🎶'}
              {tab === 'Bulk Songs' && '🚀'}
              {tab === 'Advanced Bulk' && '🛸'}
              {tab === 'Attributes' && '🏷️'}
              {tab === 'Lyrics' && '🎤'}
              {tab === 'Menu' && '🍔'}
              {tab === 'Users' && '👥'}
              {tab === 'Ads' && '📢'}
            </span>
            {tab}
          </button>
        ))}
        <button
          className="logout"
          onClick={() => {
            setAuthToken(null);
            setIsLoggedIn(false);
          }}
        >
          Logout
        </button>
      </aside>
      <main className="content">
        {['Dashboard', 'Sections', 'Categories'].includes(activeTab) && (
          <div className="toolbar content-type-toolbar" style={{ display: 'flex', gap: '10px', alignItems: 'center', marginBottom: '32px' }}>
            <div style={{ display: 'flex', gap: '8px', background: '#000', padding: '12px 16px', borderRadius: '30px', overflowX: 'auto' }}>
              {contentTypes.map((type) => (
                <button
                  key={type.value}
                  onClick={() => setContentType(type.value)}
                  style={{
                    background: contentType === type.value ? '#ef4444' : '#333',
                    color: '#fff',
                    border: 'none',
                    borderRadius: '20px',
                    padding: '8px 24px',
                    fontWeight: 'bold',
                    cursor: 'pointer',
                    transition: 'background 0.2s',
                    boxShadow: 'none',
                    transform: 'none'
                  }}
                >
                  {type.label}
                </button>
              ))}
            </div>
          </div>
        )}
        {['Sections', 'Categories'].includes(activeTab) && (
          <div className="toolbar content-type-toolbar">
            <small>Working on {contentType.toUpperCase()} content</small>
          </div>
        )}
        {activeTab === 'Dashboard' && <Dashboard refreshKey={refreshKey} contentType={contentType} onDataChange={onDataChange} onOpenReleaseConfig={() => setActiveTab('Release Config')} />}
        {activeTab === 'Release Config' && <AppReleaseConfig onDataChange={onDataChange} />}
        {activeTab === 'Monetization' && <MonetizationSettings onDataChange={onDataChange} onOpenPaymentGateway={() => setActiveTab('Payment Gateway')} />}
        {activeTab === 'Payment Gateway' && <PaymentGatewayAdmin onDataChange={onDataChange} onOpenMonetization={() => setActiveTab('Monetization')} />}
        {activeTab === 'Listen Together' && <ListenTogetherAdmin onDataChange={onDataChange} />}
        {activeTab === 'Sections' && <Sections onDataChange={onDataChange} contentType={contentType} onViewCategories={(sid) => { setInitialSectionFilter(sid); setInitialFormSection(''); setActiveTab('Categories'); }} />}
        {activeTab === 'Categories' && <Categories onDataChange={onDataChange} contentType={contentType} initialSectionFilter={initialSectionFilter} clearInitialSectionFilter={() => setInitialSectionFilter('')} initialFormSection={initialFormSection} />}
        {activeTab === 'AI Playlist' && <AiPlaylistGenerator onDataChange={onDataChange} contentType={contentType} contentTypes={contentTypes} onOpenCategories={() => setActiveTab('Categories')} />}
        {activeTab === 'Songs' && <Songs onDataChange={onDataChange} contentType={contentType} initialEditSong={songToEdit} clearEditSong={() => setSongToEdit(null)} />}
        {activeTab === 'Bulk Songs' && <BulkSongs onDataChange={onDataChange} contentType={contentType} onEditRequest={(s) => { setSongToEdit(s); setActiveTab('Songs'); }} />}
        {activeTab === 'All Songs' && <AllSongsTab onDataChange={onDataChange} contentType={contentType} />}
        {activeTab === 'Advanced Bulk' && <AdvancedBulkSongs onDataChange={onDataChange} contentType={contentType} onEditRequest={(s) => { setSongToEdit(s); setActiveTab('Songs'); }} />}
        {activeTab === 'Attributes' && <AttributesManager onDataChange={onDataChange} />}
        {activeTab === 'Lyrics' && <LyricsManager onDataChange={onDataChange} />}
        {activeTab === 'Menu' && <MenuManager onDataChange={onDataChange} />}
        {activeTab === 'Users' && <Users onDataChange={onDataChange} />}
        {activeTab === 'Ads' && <AdsManager />}

      </main>
    </div>
  );
}

function Dashboard({ refreshKey, contentType, onDataChange, onOpenReleaseConfig }) {
  const [counts, setCounts] = useState({ sections: 0, categories: 0, songs: 0, users: 0 });
  const [nestedData, setNestedData] = useState({ sections: [] });
  const [selectedCategory, setSelectedCategory] = useState(null);
  const [assignSectionId, setAssignSectionId] = useState(null);
  const [assignSongCategoryId, setAssignSongCategoryId] = useState(null);
  const [releaseSummary, setReleaseSummary] = useState(null);

  useEffect(() => {
    api.get('/admin/dashboard').then((res) => setCounts(res.data));
    api.get('/admin/release-config').then((res) => setReleaseSummary(res.data)).catch(() => {});
  }, [refreshKey]);

  useEffect(() => {
    if (!contentType) return;
    api.get(`/content/${contentType}`).then((res) => {
      setNestedData(res.data);
      // If a category is currently open, update its reference with the newly fetched data
      setSelectedCategory(prev => {
        if (!prev) return null;
        for (const section of (res.data.sections || [])) {
          const updatedCat = section.categories?.find(c => c.categoryId === prev.categoryId);
          if (updatedCat) return updatedCat;
        }
        return prev;
      });
    });
  }, [contentType, refreshKey]);

  const statCards = [
    { label: 'Sections', value: counts.sections, icon: '🗂️', color: '#6366f1' },
    { label: 'Categories', value: counts.categories, icon: '📂', color: '#8b5cf6' },
    { label: 'Songs', value: counts.songs, icon: '🎵', color: '#ec4899' },
    { label: 'Users', value: counts.users || 0, icon: '👥', color: '#14b8a6' },
  ];

  return (
    <div>
      {assignSectionId ? (
        <AssignCategoryView 
          sectionId={assignSectionId} 
          contentType={contentType} 
          onBack={() => setAssignSectionId(null)} 
          onAssigned={() => { setAssignSectionId(null); onDataChange(); }} 
        />
      ) : assignSongCategoryId ? (
        <AssignSongView 
          categoryId={assignSongCategoryId} 
          contentType={contentType} 
          onBack={() => setAssignSongCategoryId(null)} 
          onAssigned={() => { setAssignSongCategoryId(null); onDataChange(); }} 
        />
      ) : selectedCategory ? (
        <CategoryDetailView category={selectedCategory} onBack={() => setSelectedCategory(null)} onAddSong={() => setAssignSongCategoryId(selectedCategory.categoryId)} />
      ) : (
        <>
          {/* Dashboard title removed per user request */}

      {/* App Release Configuration Quick Banner */}
      {releaseSummary && (
        <div
          style={{
            background: releaseSummary.isPlayStoreMode
              ? 'linear-gradient(135deg, #064e3b 0%, #047857 100%)'
              : 'linear-gradient(135deg, #1e1b4b 0%, #312e81 100%)',
            color: '#fff',
            borderRadius: '16px',
            padding: '18px 24px',
            marginBottom: '24px',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            flexWrap: 'wrap',
            gap: '16px',
            boxShadow: '0 8px 24px rgba(0,0,0,0.12)'
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: '14px' }}>
            <div style={{
              width: '46px',
              height: '46px',
              borderRadius: '12px',
              background: 'rgba(255,255,255,0.15)',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              fontSize: '24px'
            }}>
              {releaseSummary.isPlayStoreMode ? '🛡️' : '🧪'}
            </div>
            <div>
              <div style={{ display: 'flex', alignItems: 'center', gap: '10px', flexWrap: 'wrap' }}>
                <span style={{ fontSize: '16px', fontWeight: 800 }}>
                  App Release Configuration: {releaseSummary.isPlayStoreMode ? 'Play Store Release Mode' : 'Pre-Release Mode'}
                </span>
                <span style={{
                  fontSize: '11px',
                  fontWeight: 800,
                  padding: '3px 10px',
                  borderRadius: '999px',
                  background: releaseSummary.isPlayStoreMode ? '#10b981' : '#6366f1',
                  color: '#fff'
                }}>
                  {releaseSummary.isPlayStoreMode
                    ? `ONLY ${releaseSummary.licensedSongs?.length || 0} LICENSED SONGS VISIBLE`
                    : `ALL ${releaseSummary.totalCatalogSongs || counts.songs} SONGS VISIBLE`}
                </span>
              </div>
              <div style={{ fontSize: '13px', color: 'rgba(255,255,255,0.82)', marginTop: '4px' }}>
                {releaseSummary.isPlayStoreMode
                  ? 'Google Play Store mode is active. All unlicensed songs are hidden from users dynamically.'
                  : 'Testing mode is active. All songs in the catalog are currently displayed to users.'}
              </div>
            </div>
          </div>
          {onOpenReleaseConfig && (
            <button
              type="button"
              onClick={onOpenReleaseConfig}
              style={{
                background: '#fff',
                color: '#0f172a',
                border: 'none',
                borderRadius: '10px',
                padding: '10px 18px',
                fontWeight: 700,
                fontSize: '13px',
                cursor: 'pointer',
                boxShadow: '0 2px 8px rgba(0,0,0,0.15)'
              }}
            >
              ⚙️ Manage Release Mode & 10 Licensed Songs
            </button>
          )}
        </div>
      )}

      {/* Stat Cards */}
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit,minmax(200px,1fr))', gap: 20, marginBottom: 40 }}>
        {statCards.map(s => (
          <div key={s.label} style={{
            background: '#fff',
            borderRadius: 16,
            padding: '24px 28px',
            boxShadow: '0 4px 24px rgba(0,0,0,0.07)',
            display: 'flex',
            alignItems: 'center',
            gap: 18,
            border: `2px solid ${s.color}18`,
            transition: 'transform 0.2s,box-shadow 0.2s',
          }}
            onMouseEnter={e => { e.currentTarget.style.transform = 'translateY(-3px)'; e.currentTarget.style.boxShadow = `0 12px 32px ${s.color}22`; }}
            onMouseLeave={e => { e.currentTarget.style.transform = 'translateY(0)'; e.currentTarget.style.boxShadow = '0 4px 24px rgba(0,0,0,0.07)'; }}
          >
            <div style={{ width: 52, height: 52, borderRadius: 14, background: `${s.color}18`, display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: 26 }}>{s.icon}</div>
            <div>
              <div style={{ fontSize: 32, fontWeight: 800, color: s.color, lineHeight: 1 }}>{s.value}</div>
              <div style={{ fontSize: 13, fontWeight: 600, color: '#64748b', marginTop: 4 }}>{s.label}</div>
            </div>
          </div>
        ))}
      </div>

      {/* Content Structure Grid */}
      <div>
        <h3 style={{ fontWeight: 700, fontSize: '1.25rem', marginBottom: 8, color: '#1e293b' }}>
          {contentType ? contentType.toUpperCase() : 'ALL'} Content Structure
        </h3>

        {(nestedData.sections || []).length === 0 ? (
          <p className="muted">No sections found for this content type.</p>
        ) : (
          (nestedData.sections || []).map((section) => (
            <div key={section.sectionId} style={{ marginBottom: 48 }}>
              {/* Section header */}
              <div style={{ display: 'flex', alignItems: 'center', gap: 12, marginBottom: 20 }}>
                <div style={{ width: 4, height: 28, borderRadius: 4, background: 'linear-gradient(180deg,#6366f1,#a855f7)' }} />
                <span style={{ fontWeight: 700, fontSize: '1.1rem', color: '#1e293b' }}>{section.sectionTitle}</span>
              </div>

              {/* Categories as media cards */}
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill,minmax(180px,1fr))', gap: 24, paddingLeft: 16 }}>
                {(section.categories || []).map((category) => (
                  <CategoryCard key={category.categoryId} category={category} onSelect={() => setSelectedCategory(category)} />
                ))}
                
                {/* Add Category Button Card */}
                <div
                  onClick={() => setAssignSectionId(section.sectionId)}
                  style={{
                    cursor: 'pointer', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center',
                    background: '#f8fafc', borderRadius: 14, border: '2px dashed #cbd5e1',
                    aspectRatio: '1/1', transition: 'all 0.2s', color: '#64748b',
                    height: 'auto'
                  }}
                  onMouseEnter={e => { e.currentTarget.style.background = '#f1f5f9'; e.currentTarget.style.borderColor = '#94a3b8'; e.currentTarget.style.color = '#475569'; }}
                  onMouseLeave={e => { e.currentTarget.style.background = '#f8fafc'; e.currentTarget.style.borderColor = '#cbd5e1'; e.currentTarget.style.color = '#64748b'; }}
                >
                  <div style={{ fontSize: 32, marginBottom: 8, fontWeight: 300 }}>+</div>
                  <div style={{ fontWeight: 600, fontSize: 14 }}>Add Category</div>
                </div>
              </div>
            </div>
          ))
        )}
      </div>
        </>
      )}
    </div>
  );
}

function CategoryCard({ category, onSelect }) {
  const [hovered, setHovered] = useState(false);
  const songCount = (category.songs || []).length;
  const imgSrc = category.categoryImage || (category.songs?.[0]?.imageUrl) || null;

  return (
    <>
      {/* Card */}
      <div
        style={{ cursor: 'pointer', display: 'flex', flexDirection: 'column' }}
        onMouseEnter={() => setHovered(true)}
        onMouseLeave={() => setHovered(false)}
        onClick={onSelect}
      >
        {/* Image wrapper */}
        <div style={{ position: 'relative', width: '100%', aspectRatio: '1/1', borderRadius: 14, overflow: 'hidden', boxShadow: hovered ? '0 12px 32px rgba(0,0,0,0.15)' : '0 4px 12px rgba(0,0,0,0.08)', transition: 'all 0.3s ease' }}>
          <img src={imgSrc || 'https://via.placeholder.com/300?text=No+Image'} alt={category.categoryName} style={{ width: '100%', height: '100%', objectFit: 'cover', transform: hovered ? 'scale(1.05)' : 'scale(1)', transition: 'transform 0.5s ease' }} />

          {/* Hover overlay */}
          <div style={{
            position: 'absolute', inset: 0,
            background: 'linear-gradient(to top, rgba(0,0,0,0.85) 0%, rgba(0,0,0,0.3) 60%, transparent 100%)',
            opacity: hovered ? 1 : 0, transition: 'opacity 0.3s ease',
            display: 'flex', flexDirection: 'column', justifyContent: 'flex-end', padding: 12,
          }}>
            <div style={{ color: '#fff', fontSize: 18, fontWeight: 700, textAlign: 'center', marginBottom: 6 }}>
              👁️ View Songs
            </div>
          </div>

          {/* Song count pill */}
          <div style={{
            position: 'absolute', top: 10, right: 10,
            background: 'rgba(0,0,0,0.55)', backdropFilter: 'blur(6px)',
            color: '#fff', fontSize: 11, fontWeight: 700,
            padding: '3px 8px', borderRadius: 20,
          }}>
            {songCount} songs
          </div>
        </div>

        {/* Info below image */}
        <div style={{ paddingTop: 10 }}>
          <div style={{ fontWeight: 700, fontSize: 14, color: '#1e293b', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', marginBottom: 4 }}>
            {category.categoryName}
          </div>
        </div>
      </div>
    </>
  );
}

function CategoryDetailView({ category, onBack, onAddSong }) {
  const songCount = (category.songs || []).length;
  const imgSrc = category.categoryImage || (category.songs?.[0]?.imageUrl) || null;

  return (
    <div style={{ background: '#fff', borderRadius: 20, overflow: 'hidden', boxShadow: '0 4px 24px rgba(0,0,0,0.05)', display: 'flex', flexDirection: 'column', minHeight: '100%' }}>
      {/* Header */}
      <div style={{
        display: 'flex', alignItems: 'center', gap: 20,
        padding: '30px 40px',
        background: 'linear-gradient(135deg,#0f172a,#1e1b4b)',
      }}>
        <button
          onClick={onBack}
          style={{ background: 'rgba(255,255,255,0.1)', color: '#fff', border: 'none', borderRadius: 12, padding: '12px 18px', fontWeight: 700, fontSize: 16, cursor: 'pointer', display: 'flex', alignItems: 'center', gap: 8, transition: 'background 0.2s' }}
          onMouseEnter={e => e.currentTarget.style.background = 'rgba(255,255,255,0.2)'}
          onMouseLeave={e => e.currentTarget.style.background = 'rgba(255,255,255,0.1)'}
        >
          <span>←</span> Back
        </button>
        {imgSrc && (
          <img src={imgSrc} alt={category.categoryName}
            style={{ width: 100, height: 100, borderRadius: 16, objectFit: 'cover', flexShrink: 0, boxShadow: '0 8px 24px rgba(0,0,0,0.4)' }}
            onError={e => { e.target.style.display = 'none'; }}
          />
        )}
        <div style={{ flex: 1, minWidth: 0 }}>
          <div style={{ fontWeight: 800, fontSize: '2.5rem', color: '#fff', marginBottom: 8 }}>
            {category.categoryName}
          </div>
          <div style={{ display: 'flex', gap: 12, alignItems: 'center' }}>
            <span style={{ fontSize: 14, color: '#94a3b8', fontWeight: 600 }}>{songCount} songs</span>
          </div>
        </div>
        <div style={{ marginLeft: 'auto' }}>
          <button 
            onClick={onAddSong}
            style={{ background: '#ec4899', color: '#fff', border: 'none', padding: '12px 24px', borderRadius: 12, fontWeight: 800, cursor: 'pointer', transition: 'all 0.2s', boxShadow: '0 8px 24px rgba(236,72,153,0.4)', fontSize: '1.1rem' }}
            onMouseEnter={e => e.currentTarget.style.transform = 'translateY(-2px)'}
            onMouseLeave={e => e.currentTarget.style.transform = 'translateY(0)'}
          >
            + Add Song
          </button>
        </div>
      </div>

      {/* Song List */}
      <div style={{ flex: 1, padding: 20 }}>
        {(category.songs || []).length === 0 ? (
          <div style={{ padding: 60, textAlign: 'center', color: '#94a3b8', fontSize: 18 }}>No songs found in this category</div>
        ) : (
          <div style={{ display: 'grid', gap: 8 }}>
            {(category.songs || []).map((song, idx) => (
              <div key={song.songId} style={{
                display: 'flex', alignItems: 'center', gap: 16,
                padding: '16px 24px',
                borderRadius: 12,
                border: '1px solid #f1f5f9',
                transition: 'all 0.2s',
                cursor: 'default',
              }}
                onMouseEnter={e => { e.currentTarget.style.background = '#f8fafc'; e.currentTarget.style.borderColor = '#e2e8f0'; }}
                onMouseLeave={e => { e.currentTarget.style.background = 'transparent'; e.currentTarget.style.borderColor = '#f1f5f9'; }}
              >
                {/* Track number */}
                <div style={{ width: 32, textAlign: 'center', fontWeight: 700, fontSize: 15, color: '#cbd5e1', flexShrink: 0 }}>
                  {idx + 1}
                </div>

                {/* Album art thumbnail */}
                <div style={{ width: 56, height: 56, borderRadius: 10, overflow: 'hidden', background: '#1e293b', flexShrink: 0 }}>
                  {song.imageUrl ? (
                    <img src={song.imageUrl} alt={song.audioName}
                      style={{ width: '100%', height: '100%', objectFit: 'cover' }}
                      onError={e => { e.target.style.display = 'none'; }}
                    />
                  ) : (
                    <div style={{ width: '100%', height: '100%', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: 24 }}>🎵</div>
                  )}
                </div>

                {/* Song info */}
                <div style={{ flex: 1, minWidth: 0 }}>
                  <div style={{ fontWeight: 700, fontSize: 16, color: '#1e293b', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                    {song.audioName}
                  </div>
                  <div style={{ fontSize: 14, color: '#64748b', marginTop: 4 }}>
                    {song.duration || 'Unknown Duration'}
                  </div>
                </div>

                {/* Song ID badge */}
                <span style={{ fontFamily: 'monospace', fontSize: 12, fontWeight: 700, background: '#f1f5f9', color: '#475569', padding: '6px 12px', borderRadius: 8, flexShrink: 0 }}>
                  {song.songId}
                </span>
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

function AssignCategoryView({ sectionId, contentType, onBack, onAssigned }) {
  const [categories, setCategories] = useState([]);
  const [search, setSearch] = useState('');
  const [selectedIds, setSelectedIds] = useState(new Set());
  const [loading, setLoading] = useState(false);
  const [isInitialLoading, setIsInitialLoading] = useState(true);
  const [visibleCount, setVisibleCount] = useState(36);

  useEffect(() => {
    setIsInitialLoading(true);
    api.get(`/admin/categories?contentType=${contentType}&sectionId=unassigned`)
      .then(res => setCategories(res.data))
      .catch(err => console.error(err))
      .finally(() => setIsInitialLoading(false));
  }, [contentType]);

  useEffect(() => {
    setVisibleCount(36);
  }, [search, contentType]);

  const toggleSelect = (id) => {
    const newSet = new Set(selectedIds);
    if (newSet.has(id)) newSet.delete(id);
    else newSet.add(id);
    setSelectedIds(newSet);
  };

  const handleAssign = async () => {
    if (selectedIds.size === 0) return;
    setLoading(true);
    try {
      const rawSectionId = parseInt(String(sectionId).replace(/\D/g, ''), 10);
      await Promise.all(
        Array.from(selectedIds).map(id => {
          const fd = new FormData();
          fd.append('sectionId', rawSectionId);
          return api.put(`/admin/category/${id}`, fd, { headers: { 'Content-Type': 'multipart/form-data' } });
        })
      );
      onAssigned();
    } catch (err) {
      console.error(err);
      alert('Failed to assign some categories.');
    } finally {
      setLoading(false);
    }
  };

  const filtered = useMemo(
    () => categories.filter(c => c.categoryName.toLowerCase().includes(search.toLowerCase())),
    [categories, search]
  );
  const displayed = filtered.slice(0, visibleCount);

  return (
    <div style={{ background: '#fff', borderRadius: 20, padding: 30, boxShadow: '0 4px 24px rgba(0,0,0,0.05)' }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 20, marginBottom: 30 }}>
        <button onClick={onBack} style={{ background: '#f1f5f9', color: '#1e293b', border: 'none', padding: '10px 16px', borderRadius: 10, cursor: 'pointer', fontWeight: 600 }}>← Back</button>
        <h2 style={{ margin: 0, fontSize: '1.8rem' }}>Assign Categories to Section <span style={{ color: '#6366f1' }}>{sectionId}</span></h2>
        <div style={{ marginLeft: 'auto' }}>
          <button 
            onClick={handleAssign} 
            disabled={selectedIds.size === 0 || loading}
            style={{ background: '#6366f1', color: '#fff', border: 'none', padding: '10px 20px', borderRadius: 10, fontWeight: 700, cursor: selectedIds.size > 0 ? 'pointer' : 'not-allowed', opacity: selectedIds.size > 0 ? 1 : 0.5, transition: 'all 0.2s' }}
          >
            {loading ? 'Assigning...' : `Assign Selected (${selectedIds.size})`}
          </button>
        </div>
      </div>

      <input 
        type="text" 
        placeholder="🔍 Search unassigned categories..." 
        value={search} 
        onChange={e => setSearch(e.target.value)} 
        style={{ width: '100%', padding: '14px 20px', fontSize: 16, borderRadius: 12, border: '2px solid #e2e8f0', marginBottom: 16, outline: 'none' }}
      />

      {!isInitialLoading && filtered.length > 0 && (
        <div style={{ marginBottom: 16, fontSize: 13, fontWeight: 600, color: '#475569' }}>
          Showing <strong style={{ color: '#4338ca' }}>{displayed.length}</strong> of <strong>{filtered.length}</strong> categories
        </div>
      )}

      {isInitialLoading ? (
        <p className="muted" style={{ textAlign: 'center', marginTop: 40, fontSize: 16 }}>Loading categories...</p>
      ) : categories.length === 0 ? (
        <p className="muted" style={{ textAlign: 'center', marginTop: 40, fontSize: 18 }}>No unassigned categories available. Create some in the Categories tab first!</p>
      ) : filtered.length === 0 ? (
        <p className="muted" style={{ textAlign: 'center', marginTop: 40, fontSize: 16 }}>No categories match your search.</p>
      ) : (
        <>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(200px, 1fr))', gap: 20 }}>
            {displayed.map(cat => {
              const isSelected = selectedIds.has(cat.id);
              return (
                <div 
                  key={cat.id} 
                  onClick={() => toggleSelect(cat.id)}
                  style={{
                    cursor: 'pointer', borderRadius: 16, overflow: 'hidden', background: '#f8fafc',
                    border: `3px solid ${isSelected ? '#6366f1' : 'transparent'}`,
                    transition: 'all 0.2s', position: 'relative'
                  }}
                >
                  <img src={cat.categoryImage || 'https://via.placeholder.com/300?text=No+Image'} loading="lazy" style={{ width: '100%', aspectRatio: '1/1', objectFit: 'cover' }} onError={e => { e.target.style.display = 'none'; }} />
                  <div style={{ padding: '12px 16px' }}>
                    <div style={{ fontWeight: 700, color: '#1e293b', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis', fontSize: 15 }}>{cat.categoryName}</div>
                  </div>
                  {isSelected && (
                    <div style={{ position: 'absolute', top: 10, right: 10, background: '#6366f1', color: '#fff', width: 28, height: 28, borderRadius: '50%', display: 'flex', alignItems: 'center', justifyContent: 'center', fontWeight: 'bold', boxShadow: '0 4px 12px rgba(99,102,241,0.5)' }}>✓</div>
                  )}
                </div>
              );
            })}
          </div>
          <ScrollPaginationSentinel
            hasMore={visibleCount < filtered.length}
            isLoadingMore={false}
            onLoadMore={() => setVisibleCount(prev => Math.min(filtered.length, prev + 36))}
            shownCount={displayed.length}
            totalCount={filtered.length}
            itemLabel="categories"
          />
        </>
      )}
    </div>
  );
}

function AssignSongView({ categoryId, contentType, onBack, onAssigned }) {
  const [songs, setSongs] = useState([]);
  const [attributes, setAttributes] = useState([]);
  const [search, setSearch] = useState('');
  const [selectedIds, setSelectedIds] = useState(new Set());
  const [loading, setLoading] = useState(false);
  const [isInitialLoading, setIsInitialLoading] = useState(true);
  const [visibleCount, setVisibleCount] = useState(48);

  // Filter states
  const [filterActorName, setFilterActorName] = useState('');
  const [filterHeroineName, setFilterHeroineName] = useState('');
  const [filterSingerName, setFilterSingerName] = useState('');
  const [filterMovieName, setFilterMovieName] = useState('');
  const [filterMusicDirector, setFilterMusicDirector] = useState('');
  const [filterReleaseYear, setFilterReleaseYear] = useState('');
  const [filterGenre, setFilterGenre] = useState('');

  useEffect(() => {
    api.get('/admin/attributes').then(res => setAttributes(res.data)).catch(console.error);
  }, []);

  useEffect(() => {
    setIsInitialLoading(true);
    api.get(`/admin/songs`)
      .then(res => {
        const preSelected = new Set();
        const rawCategoryId = parseInt(String(categoryId).replace(/\D/g, ''), 10);
        res.data.forEach(s => {
          const inJunction = s.categories?.some(c => String(c.id) === String(rawCategoryId));
          const inPrimary = String(s.categoryId) === String(rawCategoryId);
          if (inJunction || inPrimary) preSelected.add(s.id);
        });
        
        // Sort only once initially
        const sortedData = res.data.sort((a, b) => {
          const aSelected = preSelected.has(a.id) ? 1 : 0;
          const bSelected = preSelected.has(b.id) ? 1 : 0;
          return bSelected - aSelected;
        });

        setSongs(sortedData);
        setSelectedIds(preSelected);
      })
      .catch(err => console.error(err))
      .finally(() => setIsInitialLoading(false));
  }, [contentType, categoryId]);

  useEffect(() => {
    setVisibleCount(48);
  }, [search, filterActorName, filterHeroineName, filterSingerName, filterMovieName, filterMusicDirector, filterReleaseYear, filterGenre]);

  const toggleSelect = (id) => {
    const newSet = new Set(selectedIds);
    if (newSet.has(id)) newSet.delete(id);
    else newSet.add(id);
    setSelectedIds(newSet);
  };

  const handleAssign = async () => {
    setLoading(true);
    try {
      const rawCategoryId = parseInt(String(categoryId).replace(/\D/g, ''), 10);
      await api.put(`/admin/category/${rawCategoryId}/songs`, { 
        selectedSongIds: Array.from(selectedIds) 
      });
      onAssigned();
    } catch (err) {
      console.error(err);
      alert('Failed to assign songs.');
    } finally {
      setLoading(false);
    }
  };

  const filtered = useMemo(() => songs.filter(s => {
    const matchesSearch = s.audioName.toLowerCase().includes(search.toLowerCase()) || (s.songId && s.songId.toLowerCase().includes(search.toLowerCase()));
    if (!matchesSearch) return false;
    if (filterActorName && s.actorName !== filterActorName) return false;
    if (filterHeroineName && s.heroineName !== filterHeroineName) return false;
    if (filterSingerName && s.singerName !== filterSingerName) return false;
    if (filterMovieName && s.movieName !== filterMovieName) return false;
    if (filterMusicDirector && s.musicDirector !== filterMusicDirector) return false;
    if (filterReleaseYear && s.releaseYear !== filterReleaseYear) return false;
    if (filterGenre && s.genre !== filterGenre) return false;
    return true;
  }), [songs, search, filterActorName, filterHeroineName, filterSingerName, filterMovieName, filterMusicDirector, filterReleaseYear, filterGenre]);

  const displayed = filtered.slice(0, visibleCount);

  return (
    <div style={{ background: '#fff', borderRadius: 20, padding: 30, boxShadow: '0 4px 24px rgba(0,0,0,0.05)' }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 20, marginBottom: 30 }}>
        <button onClick={onBack} style={{ background: '#f1f5f9', color: '#1e293b', border: 'none', padding: '10px 16px', borderRadius: 10, cursor: 'pointer', fontWeight: 600 }}>← Back</button>
        <h2 style={{ margin: 0, fontSize: '1.8rem' }}>Assign Songs to Category</h2>
        <div style={{ marginLeft: 'auto' }}>
          <button 
            onClick={handleAssign} 
            disabled={loading}
            style={{ background: '#ec4899', color: '#fff', border: 'none', padding: '10px 20px', borderRadius: 10, fontWeight: 700, cursor: loading ? 'not-allowed' : 'pointer', opacity: loading ? 0.5 : 1, transition: 'all 0.2s' }}
          >
            {loading ? 'Saving...' : `Save Assignments (${selectedIds.size})`}
          </button>
        </div>
      </div>

      <input 
        type="text" 
        placeholder="🔍 Search available songs by name or ID..." 
        value={search} 
        onChange={e => setSearch(e.target.value)} 
        style={{ width: '100%', padding: '14px 20px', fontSize: 16, borderRadius: 12, border: '2px solid #e2e8f0', marginBottom: 20, outline: 'none' }}
      />

      {/* Metadata Filters */}
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))', gap: 16, marginBottom: 20 }}>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Actor Name</label>
          <select value={filterActorName} onChange={e => setFilterActorName(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">Select Actor</option>
            {attributes.filter(a => a.type === 'Actor').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Heroine Name</label>
          <select value={filterHeroineName} onChange={e => setFilterHeroineName(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">Select Heroine</option>
            {attributes.filter(a => a.type === 'Heroine').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Singer Name</label>
          <select value={filterSingerName} onChange={e => setFilterSingerName(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">Select Singer</option>
            {attributes.filter(a => a.type === 'Singer').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Movie Name</label>
          <select value={filterMovieName} onChange={e => setFilterMovieName(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">Select Movie</option>
            {attributes.filter(a => a.type === 'Movie').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Music Director</label>
          <select value={filterMusicDirector} onChange={e => setFilterMusicDirector(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">Select Director</option>
            {attributes.filter(a => a.type === 'MusicDirector').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Release Year</label>
          <select value={filterReleaseYear} onChange={e => setFilterReleaseYear(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">Select Year</option>
            {Array.from({length: 40}, (_, i) => new Date().getFullYear() - i).map(year => (
              <option key={year} value={year}>{year}</option>
            ))}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Genre</label>
          <select value={filterGenre} onChange={e => setFilterGenre(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">Select Genre</option>
            {attributes.filter(a => a.type === 'Genre').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
          </select>
        </div>
      </div>

      {!isInitialLoading && filtered.length > 0 && (
        <div style={{ marginBottom: 16, fontSize: 13, fontWeight: 600, color: '#475569' }}>
          Showing <strong style={{ color: '#4338ca' }}>{displayed.length}</strong> of <strong>{filtered.length}</strong> songs
        </div>
      )}

      {isInitialLoading ? (
        <p className="muted" style={{ textAlign: 'center', marginTop: 40, fontSize: 16 }}>Loading songs...</p>
      ) : songs.length === 0 ? (
        <p className="muted" style={{ textAlign: 'center', marginTop: 40, fontSize: 18 }}>No available songs available. Create some in the Songs tab first!</p>
      ) : filtered.length === 0 ? (
        <p className="muted" style={{ textAlign: 'center', marginTop: 40, fontSize: 16 }}>No songs match your search.</p>
      ) : (
        <>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(280px, 1fr))', gap: 20 }}>
            {displayed.map(song => {
              const isSelected = selectedIds.has(song.id);
              return (
                <div 
                  key={song.id} 
                  onClick={() => toggleSelect(song.id)}
                  style={{
                    cursor: 'pointer', borderRadius: 16, overflow: 'hidden', background: '#f8fafc',
                    border: `3px solid ${isSelected ? '#ec4899' : 'transparent'}`,
                    transition: 'all 0.2s', position: 'relative', display: 'flex', alignItems: 'center', padding: 12, gap: 12
                  }}
                >
                  <div style={{ width: 48, height: 48, borderRadius: 8, background: '#1e293b', flexShrink: 0, overflow: 'hidden' }}>
                    {song.imageUrl ? (
                      <img src={song.imageUrl} alt={song.audioName} loading="lazy" style={{ width: '100%', height: '100%', objectFit: 'cover' }} onError={e => { e.target.style.display = 'none'; }} />
                    ) : (
                      <div style={{ width: '100%', height: '100%', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: 20 }}>🎵</div>
                    )}
                  </div>
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <div style={{ fontWeight: 700, color: '#1e293b', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis', fontSize: 15 }}>{song.audioName}</div>
                    <div style={{ fontSize: 12, color: '#64748b', marginTop: 4 }}>ID: {song.songId}</div>
                  </div>
                  {isSelected && (
                    <div style={{ background: '#ec4899', color: '#fff', width: 24, height: 24, borderRadius: '50%', display: 'flex', alignItems: 'center', justifyContent: 'center', fontWeight: 'bold', flexShrink: 0 }}>✓</div>
                  )}
                </div>
              );
            })}
          </div>
          <ScrollPaginationSentinel
            hasMore={visibleCount < filtered.length}
            isLoadingMore={false}
            onLoadMore={() => setVisibleCount(prev => Math.min(filtered.length, prev + 48))}
            shownCount={displayed.length}
            totalCount={filtered.length}
            itemLabel="songs"
          />
        </>
      )}
    </div>
  );
}



function Sections({ onDataChange, contentType, onViewCategories }) {
  const [items, setItems] = useState([]);
  const [isAiModalOpen, setIsAiModalOpen] = useState(false);
  const [form, setForm] = useState({ sectionTitle: '', layoutType: 1, spanCount: 1, contentType });
  const [editingId, setEditingId] = useState(null);

  const load = async () => {
    try {
      const { data } = await api.get(`/admin/sections?contentType=${contentType}`);
      setItems(data);
    } catch (err) {
      console.error('Failed to load sections:', err);
      alert('Failed to load sections. Check console for details.');
    }
  };

  useEffect(() => {
    load();
    setForm((prev) => ({ ...prev, contentType }));
    setEditingId(null);
  }, [contentType]);

  const submit = async (e) => {
    e.preventDefault();
    const payload = { ...form, contentType };
    if (editingId) {
      await api.put(`/admin/section/${editingId}`, payload);
    } else {
      await api.post('/admin/section', payload);
    }
    setForm({ sectionTitle: '', layoutType: 1, spanCount: 1, contentType });
    setEditingId(null);
    await load();
    onDataChange();
  };

  const remove = async (id) => {
    await api.delete(`/admin/section/${id}`);
    await load();
    onDataChange();
  };

  return (
    <div>
      <div style={{ display: 'flex', alignItems: 'center', gap: '14px', marginBottom: '20px' }}>
        <h2 style={{ margin: 0 }}>Sections</h2>
        <span style={{
          fontSize: '14px',
          fontWeight: 700,
          background: '#e0e7ff',
          color: '#4338ca',
          padding: '4px 14px',
          borderRadius: '20px'
        }}>
          Total: {items.length}
        </span>
      </div>
      <EntityPage
        title={null}
        form={form}
        setForm={setForm}
        editingId={editingId}
        setEditingId={setEditingId}
        onSubmit={submit}
        items={items}
        onEdit={(item) => {
          setEditingId(item.id);
          setForm({
            sectionTitle: item.sectionTitle,
            layoutType: item.layoutType,
            spanCount: item.spanCount
          });
        }}
        onDelete={remove}
        customActions={[
          {
            label: 'Categories',
            style: { background: '#4bc0c0', color: 'white' },
            onClick: (item) => onViewCategories(String(item.id))
          }
        ]}
        fields={[
          { key: 'sectionTitle', label: 'Section Title' },
          { key: 'layoutType', label: 'Layout Type', type: 'number' },
          { key: 'spanCount', label: 'Span Count', type: 'number' }
        ]}
        columns={['sectionId', 'sectionTitle', 'layoutType', 'spanCount', 'contentType']}
        rowTransform={(item) => ({
          ...item,
          sectionId: item.sectionId || formatEntityId('sec', item.id)
        })}
      />
    </div>
  );
}


const DEFAULT_AI_THEMES = [
  { id: 'rajini', label: '🕶️ SUPERSTAR RAJINI HITS' },
  { id: 'vijay', label: '🔥 THALAPATHY VIJAY HITS' },
  { id: 'suriya', label: '🦁 SURIYA HITS' },
  { id: 'ajith', label: '👑 THALA AJITH HITS' },
  { id: 'dhanush', label: '🎤 DHANUSH HITS' },
  { id: 'sivakarthikeyan', label: '🌟 SIVAKARTHIKEYAN HITS' },
  { id: 'anirudh', label: '⚡ ANIRUDH RAVICHANDER HITS' },
  { id: 'rahman_90s', label: '🎹 90S AR RAHMAN EVERGREEN' },
  { id: 'yuvan_sad', label: '💔 YUVAN MELODIES & SAD' },
  { id: 'ilayaraja', label: '🎻 ILAIYARAAJA CLASSICS' },
  { id: 'harris', label: '🎸 HARRIS JAYARAJ MELODIES' },
  { id: 'kuthu', label: '💃 LATEST DANCE TAMIL & KUTHU' },
  { id: 'melody', label: '❤️ HAPPY VIBES & LOVE TAMIL' },
  { id: 'workout', label: '💪 TAMIL WORKOUT MASS BEATS' },
  { id: 'devotional', label: '🌅 MORNING BHAKTI TAMIL' },
  { id: 'gaana_folk', label: '🥁 CHENNAI GAANA & FOLK' }
];

function AiPlaylistGenerator({ onDataChange, contentType, contentTypes = [], onClose, isModal = false, onOpenCategories }) {
  // Top Level Mode: 'single' (Single Studio) | 'scheduler' (Auto-Publisher & Scheduler)
  const [activeMode, setActiveMode] = useState('scheduler');

  const targetTabs = Array.isArray(contentTypes) && contentTypes.length > 0
    ? contentTypes
    : [
        { value: 'all', label: 'All' },
        { value: 'artist', label: 'Artist' },
        { value: 'divotional', label: 'Divotional' },
        { value: 'mixsongs', label: 'mix songs' }
      ];

  const PRESET_CHIPS = [
    { label: '🕶️ Superstar Rajini Hits', prompt: 'Superstar Rajinikanth mass evergreen hits' },
    { label: '🔥 Thalapathy Vijay Mass', prompt: 'Thalapathy Vijay mass dance melody hits' },
    { label: '🦁 Suriya Hits', prompt: 'Suriya evergreen romantic mass hits' },
    { label: '👑 Thala Ajith Hits', prompt: 'Ajith Kumar mass stylish evergreen hits' },
    { label: '🎤 Dhanush Hits', prompt: 'Dhanush local mass & soulful melody hits' },
    { label: '⚡ Romantic Anirudh', prompt: 'Anirudh Ravichander mass & romantic hits' },
    { label: '🎹 90s AR Rahman', prompt: '90s AR Rahman evergreen soulful melodies' },
    { label: '💔 Late Night Yuvan', prompt: 'Yuvan Shankar Raja sad heartbreak love melodies' },
    { label: '🎻 Ilaiyaraaja Classics', prompt: 'Ilaiyaraaja 80s 90s timeless classical melody hits' },
    { label: '💃 Latest Dance Tamil', prompt: 'Tamil kuthu fast beat party dance songs' },
    { label: '❤️ Happy Vibes Tamil', prompt: 'Tamil soulful romantic love melody songs' }
  ];

  // Single Studio States
  const [prompt, setPrompt] = useState('Superstar Rajinikanth mass evergreen hits');
  const [trackCount, setTrackCount] = useState(20);
  const [sectionId, setSectionId] = useState(contentType || 'all');
  const [sections, setSections] = useState([]);
  const [isCurating, setIsCurating] = useState(false);
  const [curatedSongs, setCuratedSongs] = useState([]);
  const [playlistTitle, setPlaylistTitle] = useState('');
  const [playlistVibe, setPlaylistVibe] = useState('mass');

  const [coverMode, setCoverMode] = useState('ai');
  const [showBanner, setShowBanner] = useState(true);
  const [customImageUrl, setCustomImageUrl] = useState('');
  const [isPublishing, setIsPublishing] = useState(false);
  const [publishSuccess, setPublishSuccess] = useState(null);

  const [searchSongQuery, setSearchSongQuery] = useState('');
  const [songSearchResults, setSongSearchResults] = useState([]);

  const canvasRef = useRef(null);

  // Batch & Scheduler States
  const [batchCount, setBatchCount] = useState(3);
  const [batchCoverStyle, setBatchCoverStyle] = useState('ai'); // 'collage' | 'ai' | 'both'
  const [aiGeneratedCoverUrl, setAiGeneratedCoverUrl] = useState('');
  const [isGeneratingAiCover, setIsGeneratingAiCover] = useState(false);
  const [availableThemes, setAvailableThemes] = useState(DEFAULT_AI_THEMES);
  const [selectedThemes, setSelectedThemes] = useState(DEFAULT_AI_THEMES.map(t => t.id));
  const themesLoadedRef = useRef(false);
  const [schedulerConfig, setSchedulerConfig] = useState({
    enabled: false,
    scheduleMode: 'recurring', // 'recurring' | 'once'
    targetDateTime: '', // 'YYYY-MM-DDTHH:mm'
    intervalHours: 12,
    scheduledTime: '08:00',
    batchCount: 2,
    coverStyle: 'ai', // 'collage' | 'ai' | 'both'
    selectedThemes: [],
    sectionId: null,
    tracksPerPlaylist: 20,
    lastRunAt: null,
    nextRunAt: null,
    totalGeneratedCount: 0
  });
  const toLocalDatetimeInput = (dateObj) => {
    if (!dateObj) return '';
    const d = new Date(dateObj);
    if (isNaN(d.getTime())) return '';
    const pad = (n) => String(n).padStart(2, '0');
    const year = d.getFullYear();
    const month = pad(d.getMonth() + 1);
    const day = pad(d.getDate());
    const hours = pad(d.getHours());
    const mins = pad(d.getMinutes());
    return `${year}-${month}-${day}T${hours}:${mins}`;
  };

  const [isBatchRunning, setIsBatchRunning] = useState(false);
  const [batchResults, setBatchResults] = useState(null);
  const [isSavingSchedule, setIsSavingSchedule] = useState(false);
  const [scheduleSuccessMsg, setScheduleSuccessMsg] = useState('');
  const [schedulerHistory, setSchedulerHistory] = useState([]);
  const [isLoadingSchedulerData, setIsLoadingSchedulerData] = useState(false);
  const [viewingPlaylist, setViewingPlaylist] = useState(null);
  const [playlistSongsLoading, setPlaylistSongsLoading] = useState(false);
  const [playingPreviewId, setPlayingPreviewId] = useState(null);
  const audioPreviewRef = useRef(null);

  const handleOpenPlaylistSongs = async (playlist) => {
    setViewingPlaylist({ ...playlist, songs: [] });
    setPlaylistSongsLoading(true);
    try {
      const { data } = await api.get('/admin/category/' + playlist.id + '/songs');
      setViewingPlaylist({
        ...playlist,
        ...data.category,
        songs: data.songs || []
      });
    } catch (err) {
      console.error('Failed to load playlist songs:', err);
      alert('Failed to load tracks: ' + (err.response?.data?.message || err.message));
    } finally {
      setPlaylistSongsLoading(false);
    }
  };

  const handleDeletePlaylist = async (playlist, e) => {
    if (e) e.stopPropagation();
    if (!window.confirm(`Are you sure you want to delete playlist "${playlist.categoryName}"?\nThis will remove it from the mobile app and server.`)) {
      return;
    }
    try {
      await api.delete('/admin/ai-playlist/' + playlist.id);
      setSchedulerHistory(prev => prev.filter(p => p.id !== playlist.id));
      if (batchResults) {
        setBatchResults(prev => prev ? prev.filter(p => p.id !== playlist.id) : null);
      }
      if (viewingPlaylist && viewingPlaylist.id === playlist.id) {
        if (audioPreviewRef.current) audioPreviewRef.current.pause();
        setPlayingPreviewId(null);
        setViewingPlaylist(null);
      }
      if (onDataChange) onDataChange();
    } catch (err) {
      console.error('Delete failed:', err);
      alert('Failed to delete playlist: ' + (err.response?.data?.message || err.message));
    }
  };

  const handleDeleteQueue = async () => {
    if (!window.confirm('Are you sure you want to delete and clear this scheduled publish queue?')) {
      return;
    }
    try {
      const payload = {
        ...schedulerConfig,
        enabled: false,
        targetDateTime: '',
        targetDateTimeIso: null,
        nextRunAt: null
      };
      const { data } = await api.put('/admin/ai-playlist/schedule-config', payload);
      setSchedulerConfig(prev => ({
        ...prev,
        ...data.config,
        enabled: false,
        targetDateTime: '',
        nextRunAt: null
      }));
      setScheduleSuccessMsg('Scheduled queue deleted and cleared successfully.');
      setTimeout(() => setScheduleSuccessMsg(''), 4000);
    } catch (err) {
      console.error('Failed to delete queue:', err);
      alert('Failed to delete queue: ' + (err.response?.data?.message || err.message));
    }
  };

  const handlePublishQueueNow = async () => {
    if (isBatchRunning) return;
    setIsBatchRunning(true);
    setBatchResults(null);
    try {
      const countToPublish = Number(schedulerConfig.batchCount || batchCount || 2);
      const themesToUse = Array.isArray(schedulerConfig.selectedThemes) && schedulerConfig.selectedThemes.length > 0
        ? schedulerConfig.selectedThemes
        : (selectedThemes.length > 0 ? selectedThemes : availableThemes.map(t => t.id));
      const secIdToUse = schedulerConfig.sectionId || sectionId || 'all';
      const tracksToUse = Number(schedulerConfig.tracksPerPlaylist || trackCount || 20);
      const coverStyleToUse = schedulerConfig.coverStyle || batchCoverStyle || 'collage';

      const { data } = await api.post('/admin/ai-playlist/batch-generate', {
        count: countToPublish,
        selectedThemes: themesToUse,
        sectionId: secIdToUse,
        tracksPerPlaylist: tracksToUse,
        coverStyle: coverStyleToUse
      });

      setBatchResults(data.playlists || []);
      if (onDataChange) onDataChange();

      // Once published, immediately remove from queue!
      const payload = {
        ...schedulerConfig,
        enabled: false,
        targetDateTime: '',
        targetDateTimeIso: null,
        nextRunAt: null
      };
      const { data: updatedCfg } = await api.put('/admin/ai-playlist/schedule-config', payload);
      setSchedulerConfig(prev => ({
        ...prev,
        ...updatedCfg.config,
        enabled: false,
        targetDateTime: '',
        nextRunAt: null
      }));

      loadSchedulerData();
    } catch (err) {
      console.error('Publish queue failed:', err);
      alert('Failed to publish queue: ' + (err.response?.data?.message || err.message));
    } finally {
      setIsBatchRunning(false);
    }
  };

  const togglePreviewAudio = (song) => {
    if (!song.audioUrl) return alert('No audio file available for this song');
    if (playingPreviewId === song.id) {
      if (audioPreviewRef.current) {
        audioPreviewRef.current.pause();
      }
      setPlayingPreviewId(null);
    } else {
      if (audioPreviewRef.current) {
        audioPreviewRef.current.pause();
      }
      const audio = new Audio(song.audioUrl);
      audioPreviewRef.current = audio;
      setPlayingPreviewId(song.id);
      audio.play().catch(e => console.error('Audio play error:', e));
      audio.onended = () => setPlayingPreviewId(null);
    }
  };

  // Load sections
  useEffect(() => {
    api.get('/admin/sections?contentType=' + contentType)
      .then(res => {
        const secs = res.data || [];
        setSections(secs);
      })
      .catch(console.error);
  }, [contentType]);

  // Load Scheduler Data when switching to 'scheduler' mode
  const loadSchedulerData = useCallback(async () => {
    setIsLoadingSchedulerData(true);
    try {
      const [{ data: cfgData }, { data: histData }] = await Promise.all([
        api.get('/admin/ai-playlist/schedule-config'),
        api.get('/admin/ai-playlist/history')
      ]);

      if (cfgData.config) {
        let initialTarget = cfgData.config.targetDateTime || '';
        if (!initialTarget && cfgData.config.nextRunAt) {
          initialTarget = toLocalDatetimeInput(cfgData.config.nextRunAt);
        } else if (!initialTarget) {
          const defDate = new Date(Date.now() + 2 * 60 * 60 * 1000);
          defDate.setMinutes(0, 0, 0);
          initialTarget = toLocalDatetimeInput(defDate);
        }
        setSchedulerConfig({
          scheduleMode: 'recurring',
          coverStyle: 'ai',
          ...cfgData.config,
          targetDateTime: initialTarget
        });
        if (cfgData.config.sectionId) {
          setSectionId(String(cfgData.config.sectionId));
        }

        // Only initialize selectedThemes once from saved server config
        if (!themesLoadedRef.current) {
          themesLoadedRef.current = true;
          if (Array.isArray(cfgData.config.selectedThemes) && cfgData.config.selectedThemes.length > 0) {
            const normalized = cfgData.config.selectedThemes.flatMap(id =>
              id === 'rajini_vijay' ? ['rajini', 'vijay'] : [id]
            );
            setSelectedThemes([...new Set(normalized)]);
          }
        }
      }
      if (Array.isArray(cfgData.availableThemes) && cfgData.availableThemes.length > 0) {
        setAvailableThemes(cfgData.availableThemes);
      }
      if (Array.isArray(histData.history)) {
        setSchedulerHistory(histData.history);
      }
    } catch (err) {
      console.error('Failed to load scheduler data:', err);
    } finally {
      setIsLoadingSchedulerData(false);
    }
  }, []);

  useEffect(() => {
    if (activeMode === 'scheduler') {
      loadSchedulerData();
    }
  }, [activeMode, loadSchedulerData]);

  // Single Studio: Curate
  const handleCurate = async (customPrompt) => {
    const p = (customPrompt !== undefined ? customPrompt : prompt).trim();
    if (!p) return alert('Please enter a theme or prompt for the playlist');

    setIsCurating(true);
    setPublishSuccess(null);
    try {
      const { data } = await api.post('/admin/ai-playlist/curate', {
        prompt: p,
        limit: Number(trackCount)
      });
      if (data.songs && data.songs.length > 0) {
        setCuratedSongs(data.songs);
        setPlaylistTitle(data.suggestedTitle || (p + ' Playlist'));
        setPlaylistVibe(data.suggestedVibe || 'mix');
      } else {
        alert('No matching songs found in database for this theme. Try a different prompt!');
      }
    } catch (err) {
      console.error('Curate failed:', err);
      alert('Failed to curate playlist: ' + (err.response?.data?.message || err.message));
    } finally {
      setIsCurating(false);
    }
  };

  // Canvas rendering
  useEffect(() => {
    if (activeMode !== 'single' || coverMode === 'custom') return;
    renderCanvasCover();
  }, [curatedSongs, coverMode, playlistTitle, showBanner, activeMode]);

  const renderCanvasCover = () => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    const size = 600;
    canvas.width = size;
    canvas.height = size;

    if (coverMode === 'poster') {
      const grad = ctx.createLinearGradient(0, 0, size, size);
      grad.addColorStop(0, '#4f46e5');
      grad.addColorStop(0.5, '#7c3aed');
      grad.addColorStop(1, '#db2777');
      ctx.fillStyle = grad;
      ctx.fillRect(0, 0, size, size);

      ctx.strokeStyle = 'rgba(255,255,255,0.15)';
      ctx.lineWidth = 4;
      for (let r = 50; r <= 220; r += 35) {
        ctx.beginPath();
        ctx.arc(size / 2, size / 2, r, 0, Math.PI * 2);
        ctx.stroke();
      }

      ctx.fillStyle = '#0f172a';
      ctx.beginPath();
      ctx.arc(size / 2, size / 2, 60, 0, Math.PI * 2);
      ctx.fill();

      ctx.fillStyle = '#6366f1';
      ctx.beginPath();
      ctx.arc(size / 2, size / 2, 18, 0, Math.PI * 2);
      ctx.fill();

      ctx.font = 'bold 16px system-ui, sans-serif';
      ctx.fillStyle = 'rgba(255,255,255,0.85)';
      ctx.textAlign = 'center';
      ctx.fillText('⚡ ARUVI AI CURATED', size / 2, 70);

      const titleGrad = ctx.createLinearGradient(0, size - 170, 0, size);
      titleGrad.addColorStop(0, 'rgba(0,0,0,0)');
      titleGrad.addColorStop(1, 'rgba(0,0,0,0.9)');
      ctx.fillStyle = titleGrad;
      ctx.fillRect(0, size - 170, size, 170);

      ctx.font = 'bold 30px system-ui, sans-serif';
      ctx.fillStyle = '#ffffff';
      const truncated = playlistTitle.length > 25 ? playlistTitle.slice(0, 23) + '...' : (playlistTitle || 'AI Playlist');
      ctx.fillText(truncated, size / 2, size - 70);

      ctx.font = '600 15px system-ui, sans-serif';
      ctx.fillStyle = '#a5b4fc';
      ctx.fillText(`${curatedSongs.length} Tracks • High Fidelity Beat`, size / 2, size - 35);
      return;
    }

    // 2x2 Collage Mode (Default)
    ctx.fillStyle = '#0f172a';
    ctx.fillRect(0, 0, size, size);

    const songsWithCovers = curatedSongs.filter(s => s.imageUrl && s.imageUrl.trim());
    if (songsWithCovers.length === 0) {
      ctx.fillStyle = '#1e1b4b';
      ctx.fillRect(0, 0, size, size);
      ctx.font = 'bold 24px system-ui, sans-serif';
      ctx.fillStyle = '#a5b4fc';
      ctx.textAlign = 'center';
      ctx.fillText(playlistTitle || 'AI Playlist', size / 2, size / 2);
      return;
    }

    const loadImage = (url) => {
      return new Promise(resolve => {
        const img = new Image();
        img.crossOrigin = 'anonymous';
        img.onload = () => resolve(img);
        img.onerror = () => resolve(null);
        img.src = url;
      });
    };

    const topCovers = songsWithCovers.slice(0, 4);
    Promise.all(topCovers.map(s => loadImage(s.imageUrl))).then(images => {
      const valid = images.filter(Boolean);
      ctx.textAlign = 'left';

      if (valid.length >= 4) {
        ctx.drawImage(valid[0], 0, 0, 300, 300);
        ctx.drawImage(valid[1], 300, 0, 300, 300);
        ctx.drawImage(valid[2], 0, 300, 300, 300);
        ctx.drawImage(valid[3], 300, 300, 300, 300);

        ctx.strokeStyle = 'rgba(0,0,0,0.35)';
        ctx.lineWidth = 3;
        ctx.beginPath();
        ctx.moveTo(300, 0); ctx.lineTo(300, 600);
        ctx.moveTo(0, 300); ctx.lineTo(600, 300);
        ctx.stroke();
      } else if (valid.length >= 2) {
        ctx.drawImage(valid[0], 0, 0, 300, 600);
        ctx.drawImage(valid[1], 300, 0, 300, 600);
        ctx.strokeStyle = 'rgba(0,0,0,0.35)';
        ctx.lineWidth = 3;
        ctx.beginPath();
        ctx.moveTo(300, 0); ctx.lineTo(300, 600);
        ctx.stroke();
      } else if (valid.length === 1) {
        ctx.drawImage(valid[0], 0, 0, 600, 600);
      }

      if (showBanner && playlistTitle) {
        const bannerGrad = ctx.createLinearGradient(0, size - 150, 0, size);
        bannerGrad.addColorStop(0, 'rgba(0, 0, 0, 0)');
        bannerGrad.addColorStop(0.3, 'rgba(15, 23, 42, 0.7)');
        bannerGrad.addColorStop(1, 'rgba(15, 23, 42, 0.95)');
        ctx.fillStyle = bannerGrad;
        ctx.fillRect(0, size - 150, size, 150);

        ctx.font = 'bold 13px system-ui, sans-serif';
        ctx.fillStyle = '#818cf8';
        ctx.fillText('ARUVI MUSIC • AI PLAYLIST', 24, size - 75);

        ctx.font = 'bold 26px system-ui, sans-serif';
        ctx.fillStyle = '#ffffff';
        const displayTitle = playlistTitle.length > 28 ? playlistTitle.slice(0, 26) + '...' : playlistTitle;
        ctx.fillText(displayTitle, 24, size - 42);
      }
    });
  };

  const moveSong = (index, direction) => {
    const targetIdx = index + direction;
    if (targetIdx < 0 || targetIdx >= curatedSongs.length) return;
    const newSongs = [...curatedSongs];
    const temp = newSongs[index];
    newSongs[index] = newSongs[targetIdx];
    newSongs[targetIdx] = temp;
    setCuratedSongs(newSongs);
  };

  const removeSong = (id) => {
    setCuratedSongs(prev => prev.filter(s => s.id !== id));
  };

  const handleSearchSong = async (query) => {
    setSearchSongQuery(query);
    if (!query || query.length < 2) {
      setSongSearchResults([]);
      return;
    }
    try {
      const { data } = await api.get('/admin/songs?page=1&limit=6&search=' + encodeURIComponent(query));
      setSongSearchResults(Array.isArray(data.items) ? data.items : []);
    } catch (err) {
      console.error(err);
    }
  };

  const handleAddSong = (song) => {
    if (curatedSongs.some(s => s.id === song.id)) {
      alert('This song is already in the playlist!');
      return;
    }
    setCuratedSongs(prev => [song, ...prev]);
    setSearchSongQuery('');
    setSongSearchResults([]);
  };

  const handleGenerateSingleAiCover = async () => {
    setIsGeneratingAiCover(true);
    try {
      const { data } = await api.post('/admin/ai-playlist/generate-cover', {
        prompt: prompt || playlistVibe || playlistTitle,
        title: playlistTitle || 'AI Playlist',
        showBanner
      });
      if (data && data.imageUrl) {
        setAiGeneratedCoverUrl(data.imageUrl);
      }
    } catch (err) {
      console.error('AI Cover generation failed:', err);
      alert('Failed to generate AI cover: ' + (err.response?.data?.message || err.message));
    } finally {
      setIsGeneratingAiCover(false);
    }
  };

  const handlePublish = async () => {
    if (!playlistTitle.trim()) return alert('Please enter a playlist name');
    if (curatedSongs.length === 0) return alert('Please curate songs first');

    setIsPublishing(true);
    setPublishSuccess(null);

    try {
      let finalCoverImage = '';
      if (coverMode === 'custom' && customImageUrl) {
        finalCoverImage = customImageUrl;
      } else if (coverMode === 'ai') {
        if (aiGeneratedCoverUrl) {
          finalCoverImage = aiGeneratedCoverUrl;
        } else {
          const { data: genData } = await api.post('/admin/ai-playlist/generate-cover', {
            prompt: prompt || playlistVibe || playlistTitle,
            title: playlistTitle.trim(),
            showBanner
          });
          finalCoverImage = genData?.imageUrl || '';
        }
      } else if (canvasRef.current) {
        finalCoverImage = canvasRef.current.toDataURL('image/jpeg', 0.92);
      }

      const payload = {
        categoryName: playlistTitle.trim(),
        sectionId: sectionId ? Number(sectionId) : null,
        adapterType: 1,
        vibe: playlistVibe,
        selectedSongIds: curatedSongs.map(s => s.id),
        coverImage: finalCoverImage
      };

      const { data } = await api.post('/admin/ai-playlist/create', payload);

      setPublishSuccess({
        category: data.category,
        songCount: data.songCount
      });

      if (onDataChange) onDataChange();
    } catch (err) {
      console.error('Publish failed:', err);
      alert('Failed to create playlist: ' + (err.response?.data?.message || err.message));
    } finally {
      setIsPublishing(false);
    }
  };

  // Batch Generation Action ("Publish Now")
  const handleRunBatchNow = async () => {
    if (selectedThemes.length === 0) {
      return alert('Please select at least one theme for the batch');
    }
    setIsBatchRunning(true);
    setBatchResults(null);
    try {
      const { data } = await api.post('/admin/ai-playlist/batch-generate', {
        count: Number(batchCount),
        selectedThemes,
        sectionId: sectionId || 'all',
        tracksPerPlaylist: Number(trackCount),
        coverStyle: batchCoverStyle
      });

      setBatchResults(data.playlists || []);
      if (onDataChange) onDataChange();
      loadSchedulerData();
    } catch (err) {
      console.error('Batch generation failed:', err);
      alert('Batch generation failed: ' + (err.response?.data?.message || err.message));
    } finally {
      setIsBatchRunning(false);
    }
  };

  // Save Schedule Config
  const handleSaveScheduleConfig = async () => {
    setIsSavingSchedule(true);
    setScheduleSuccessMsg('');
    try {
      const payload = {
        ...schedulerConfig,
        coverStyle: schedulerConfig.coverStyle || 'collage',
        selectedThemes,
        sectionId: sectionId || 'all',
        tracksPerPlaylist: Number(trackCount),
        targetDateTime: schedulerConfig.targetDateTime,
        targetDateTimeIso: schedulerConfig.targetDateTime ? new Date(schedulerConfig.targetDateTime).toISOString() : null
      };

      const { data } = await api.put('/admin/ai-playlist/schedule-config', payload);
      setSchedulerConfig(prev => ({
        ...prev,
        ...data.config,
        targetDateTime: data.config.targetDateTime || prev.targetDateTime
      }));
      setScheduleSuccessMsg('Schedule settings saved successfully!');
      setTimeout(() => setScheduleSuccessMsg(''), 4000);
      loadSchedulerData();
    } catch (err) {
      console.error('Save schedule failed:', err);
      alert('Failed to save schedule settings: ' + (err.response?.data?.message || err.message));
    } finally {
      setIsSavingSchedule(false);
    }
  };

  const collageSongs = curatedSongs.filter(s => s.imageUrl && s.imageUrl.trim()).slice(0, 4);

  return (
    <div style={{ background: '#fff', borderRadius: isModal ? 20 : 24, padding: isModal ? '28px 32px' : 32, boxShadow: isModal ? 'none' : '0 4px 24px rgba(0,0,0,0.05)' }}>
      {/* Top Header */}
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', borderBottom: '1px solid #f1f5f9', paddingBottom: '18px', marginBottom: '20px' }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: '14px' }}>
          <div style={{ width: '42px', height: '42px', borderRadius: '12px', background: 'linear-gradient(135deg, #6366f1 0%, #8b5cf6 50%, #d946ef 100%)', display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#fff', fontSize: '20px', boxShadow: '0 4px 12px rgba(99,102,241,0.35)' }}>
            ✨
          </div>
          <div>
            <h2 style={{ margin: 0, fontSize: '22px', fontWeight: 800, color: '#0f172a' }}>AI Playlist Command Center</h2>
            <p style={{ margin: '2px 0 0', fontSize: '13px', color: '#64748b' }}>
              Instant batch curation, automated scheduled publishing, AI-generated cover artwork & high-res 2x2 song collages
            </p>
          </div>
        </div>
        {isModal && onClose && (
          <button 
            type="button" 
            onClick={onClose}
            style={{ background: '#f1f5f9', border: 'none', width: '36px', height: '36px', borderRadius: '50%', cursor: 'pointer', fontSize: '18px', color: '#64748b', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
          >
            ✕
          </button>
        )}
      </div>

      {/* Mode Switcher Tabs */}
      <div style={{ display: 'flex', gap: '10px', marginBottom: '24px' }}>
        <button
          type="button"
          onClick={() => setActiveMode('scheduler')}
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: '8px',
            padding: '10px 20px',
            borderRadius: '12px',
            border: activeMode === 'scheduler' ? '2px solid #6366f1' : '1px solid #e2e8f0',
            background: activeMode === 'scheduler' ? '#faf5ff' : '#fff',
            color: activeMode === 'scheduler' ? '#7c3aed' : '#64748b',
            fontSize: '14px',
            fontWeight: 700,
            cursor: 'pointer',
            transition: 'all 0.2s ease'
          }}
        >
          <span>⏰ Auto-Publisher & Batch Scheduler</span>
          {schedulerConfig.enabled && (
            <span style={{ fontSize: '10px', background: '#10b981', color: '#fff', padding: '2px 6px', borderRadius: '10px' }}>
              Active
            </span>
          )}
        </button>
      </div>

      {/* ========================================================================= */}
      {/* MODE 1: SINGLE PLAYLIST STUDIO                                            */}
      {/* ========================================================================= */}
      {activeMode === 'single' && (
        <div>
          {/* Success Banner */}
          {publishSuccess && (
            <div style={{ background: '#ecfdf5', border: '1px solid #a7f3d0', borderRadius: '14px', padding: '16px 20px', marginBottom: '24px', display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: '12px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
                <span style={{ fontSize: '24px' }}>🎉</span>
                <div>
                  <div style={{ fontWeight: 700, color: '#065f46', fontSize: '15px' }}>
                    Playlist "{publishSuccess.category?.categoryName}" Published Successfully!
                  </div>
                  <div style={{ fontSize: '13px', color: '#047857' }}>
                    {publishSuccess.songCount} songs added. Live across mobile, web, and TV apps.
                  </div>
                </div>
              </div>
              <div style={{ display: 'flex', gap: '8px' }}>
                {onOpenCategories && (
                  <button 
                    type="button" 
                    onClick={onOpenCategories}
                    style={{ background: '#059669', color: '#fff', border: 'none', padding: '8px 16px', borderRadius: '8px', fontWeight: 600, cursor: 'pointer' }}
                  >
                    View in Categories
                  </button>
                )}
                {isModal && onClose && (
                  <button 
                    type="button" 
                    onClick={onClose}
                    style={{ background: '#d1fae5', color: '#065f46', border: 'none', padding: '8px 16px', borderRadius: '8px', fontWeight: 600, cursor: 'pointer' }}
                  >
                    Close
                  </button>
                )}
              </div>
            </div>
          )}

          {/* Prompt & Presets Box */}
          <div style={{ background: '#f8fafc', border: '1px solid #e2e8f0', borderRadius: '16px', padding: '20px', marginBottom: '28px' }}>
            <div style={{ marginBottom: '12px' }}>
              <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', textTransform: 'uppercase', marginBottom: '6px' }}>
                Enter Playlist Theme or Mood
              </label>
              <div style={{ display: 'flex', gap: '10px' }}>
                <input 
                  type="text" 
                  placeholder='e.g. "Tamil Kuthu fast beat party songs" or "90s AR Rahman evergreen melodies"...'
                  value={prompt}
                  onChange={e => setPrompt(e.target.value)}
                  onKeyDown={e => { if (e.key === 'Enter') handleCurate(); }}
                  style={{ flex: 1, padding: '12px 18px', fontSize: '15px', borderRadius: '10px', border: '2px solid #cbd5e1', outline: 'none' }}
                />
                <button
                  type="button"
                  onClick={() => handleCurate()}
                  disabled={isCurating}
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: '8px',
                    background: isCurating ? '#94a3b8' : 'linear-gradient(135deg, #4f46e5 0%, #7c3aed 100%)',
                    color: '#fff',
                    border: 'none',
                    padding: '0 24px',
                    borderRadius: '10px',
                    fontSize: '15px',
                    fontWeight: 700,
                    cursor: isCurating ? 'not-allowed' : 'pointer',
                    boxShadow: '0 4px 14px rgba(79, 70, 229, 0.3)',
                    whiteSpace: 'nowrap'
                  }}
                >
                  {isCurating ? (
                    <>
                      <span className="spinner" style={{ display: 'inline-block', width: '16px', height: '16px', border: '2px solid #fff', borderTopColor: 'transparent', borderRadius: '50%', animation: 'spin 0.8s linear infinite' }} />
                      <span>Curating...</span>
                    </>
                  ) : (
                    <>
                      <span>⚡ Curate Tracklist</span>
                    </>
                  )}
                </button>
              </div>
            </div>

            <div>
              <span style={{ fontSize: '12px', fontWeight: 600, color: '#64748b', marginRight: '8px' }}>Popular Presets:</span>
              <div style={{ display: 'inline-flex', flexWrap: 'wrap', gap: '6px', marginTop: '6px' }}>
                {PRESET_CHIPS.map(chip => (
                  <button
                    key={chip.label}
                    type="button"
                    onClick={() => {
                      setPrompt(chip.prompt);
                      handleCurate(chip.prompt);
                    }}
                    style={{
                      fontSize: '12px',
                      fontWeight: 600,
                      background: prompt === chip.prompt ? '#e0e7ff' : '#fff',
                      color: prompt === chip.prompt ? '#4338ca' : '#475569',
                      border: prompt === chip.prompt ? '1px solid #818cf8' : '1px solid #cbd5e1',
                      borderRadius: '20px',
                      padding: '5px 12px',
                      cursor: 'pointer',
                      transition: 'all 0.15s ease'
                    }}
                  >
                    {chip.label}
                  </button>
                ))}
              </div>
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))', gap: '16px', marginTop: '16px', paddingTop: '16px', borderTop: '1px solid #e2e8f0' }}>
              <div>
                <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#64748b', marginBottom: '4px', textTransform: 'uppercase' }}>Target Section</label>
                <select 
                  value={sectionId} 
                  onChange={e => setSectionId(e.target.value)}
                  style={{ width: '100%', padding: '9px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', background: '#fff' }}
                >
                  <option value="">Unassigned (None)</option>
                  {sections.map(s => (
                    <option key={s.id} value={s.id}>{s.sectionTitle}</option>
                  ))}
                </select>
              </div>
              <div>
                <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#64748b', marginBottom: '4px', textTransform: 'uppercase' }}>Track Count</label>
                <select 
                  value={trackCount} 
                  onChange={e => {
                    const val = Number(e.target.value);
                    setTrackCount(val);
                    if (curatedSongs.length > 0) handleCurate(prompt);
                  }}
                  style={{ width: '100%', padding: '9px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', background: '#fff' }}
                >
                  <option value={10}>10 Songs</option>
                  <option value={15}>15 Songs</option>
                  <option value={20}>20 Songs (Standard)</option>
                  <option value={25}>25 Songs</option>
                  <option value={30}>30 Songs</option>
                </select>
              </div>
            </div>
          </div>

          {/* Curated Tracklist & Cover Studio */}
          {curatedSongs.length > 0 && (
            <div style={{ display: 'grid', gridTemplateColumns: 'minmax(0, 1.4fr) minmax(320px, 1fr)', gap: '28px', alignItems: 'start' }}>
              {/* Left Column: Song List */}
              <div>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '14px' }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                    <h3 style={{ margin: 0, fontSize: '16px', fontWeight: 700, color: '#0f172a' }}>
                      Curated Tracklist ({curatedSongs.length} songs)
                    </h3>
                    <span style={{ fontSize: '12px', fontWeight: 700, background: '#dbeafe', color: '#1e40af', padding: '2px 8px', borderRadius: '12px' }}>
                      Top 4 Make 2x2 Collage
                    </span>
                  </div>
                  <button
                    type="button"
                    onClick={() => handleCurate()}
                    style={{ fontSize: '12px', padding: '4px 10px', background: '#f1f5f9', border: '1px solid #cbd5e1', borderRadius: '6px', cursor: 'pointer', color: '#475569', fontWeight: 600 }}
                  >
                    🔄 Refresh Songs
                  </button>
                </div>

                <div style={{ marginBottom: '12px', position: 'relative' }}>
                  <input
                    type="text"
                    placeholder="+ Add another song from database..."
                    value={searchSongQuery}
                    onChange={e => handleSearchSong(e.target.value)}
                    style={{ width: '100%', padding: '8px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '13px' }}
                  />
                  {songSearchResults.length > 0 && (
                    <div style={{ position: 'absolute', top: '100%', left: 0, right: 0, background: '#fff', border: '1px solid #cbd5e1', borderRadius: '8px', boxShadow: '0 10px 25px rgba(0,0,0,0.1)', zIndex: 10, marginTop: '4px', maxHeight: '200px', overflowY: 'auto' }}>
                      {songSearchResults.map(song => (
                        <div
                          key={song.id}
                          onClick={() => handleAddSong(song)}
                          style={{ padding: '8px 12px', borderBottom: '1px solid #f1f5f9', display: 'flex', alignItems: 'center', justifyContent: 'space-between', cursor: 'pointer' }}
                        >
                          <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                            {song.imageUrl ? (
                              <img src={song.imageUrl} alt="" style={{ width: '28px', height: '28px', borderRadius: '4px', objectFit: 'cover' }} />
                            ) : (
                              <div style={{ width: '28px', height: '28px', borderRadius: '4px', background: '#eee' }} />
                            )}
                            <span style={{ fontSize: '13px', fontWeight: 600 }}>{song.audioName}</span>
                            <span style={{ fontSize: '12px', color: '#64748b' }}>({song.movieName || 'Single'})</span>
                          </div>
                          <span style={{ fontSize: '12px', color: '#4f46e5', fontWeight: 700 }}>+ Add</span>
                        </div>
                      ))}
                    </div>
                  )}
                </div>

                <div style={{ maxHeight: '520px', overflowY: 'auto', border: '1px solid #e2e8f0', borderRadius: '12px', background: '#fff' }}>
                  {curatedSongs.map((song, idx) => {
                    const collageIndex = collageSongs.findIndex(cs => cs.id === song.id);
                    const isCollageCover = collageIndex !== -1;
                    const quadrantLabels = ['Q1: Top-Left', 'Q2: Top-Right', 'Q3: Bottom-Left', 'Q4: Bottom-Right'];

                    return (
                      <div 
                        key={song.id}
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'space-between',
                          padding: '10px 14px',
                          borderBottom: '1px solid #f1f5f9',
                          background: isCollageCover ? '#f8faff' : '#fff',
                          transition: 'background 0.15s ease'
                        }}
                      >
                        <div style={{ display: 'flex', alignItems: 'center', gap: '10px', minWidth: 0, flex: 1 }}>
                          <span style={{ fontSize: '12px', fontWeight: 700, color: '#94a3b8', width: '22px' }}>
                            {idx + 1}
                          </span>
                          {song.imageUrl ? (
                            <img 
                              src={song.imageUrl} 
                              alt="" 
                              style={{ width: '40px', height: '40px', borderRadius: '6px', objectFit: 'cover', flexShrink: 0, border: isCollageCover ? '2px solid #6366f1' : '1px solid #e2e8f0' }} 
                            />
                          ) : (
                            <div style={{ width: '40px', height: '40px', borderRadius: '6px', background: '#f1f5f9', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: '10px', color: '#94a3b8', flexShrink: 0 }}>
                              No Art
                            </div>
                          )}
                          <div style={{ minWidth: 0 }}>
                            <div style={{ fontSize: '13px', fontWeight: 600, color: '#0f172a', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                              {song.audioName}
                            </div>
                            <div style={{ fontSize: '11px', color: '#64748b', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                              {song.movieName || 'Movie'} • {song.musicDirector || song.singerName || 'Tamil'}
                            </div>
                          </div>
                        </div>

                        <div style={{ display: 'flex', alignItems: 'center', gap: '8px', marginLeft: '10px', flexShrink: 0 }}>
                          {isCollageCover && (
                            <span style={{ fontSize: '10px', fontWeight: 700, background: '#e0e7ff', color: '#4338ca', padding: '2px 6px', borderRadius: '6px', whiteSpace: 'nowrap' }}>
                              {quadrantLabels[collageIndex]}
                            </span>
                          )}
                          <div style={{ display: 'flex', gap: '2px' }}>
                            <button
                              type="button"
                              onClick={() => moveSong(idx, -1)}
                              disabled={idx === 0}
                              style={{ padding: '3px 6px', fontSize: '11px', background: '#f1f5f9', border: '1px solid #cbd5e1', borderRadius: '4px', cursor: idx === 0 ? 'not-allowed' : 'pointer', color: '#475569' }}
                              title="Move Up (Puts into 2x2 collage)"
                            >
                              ▲
                            </button>
                            <button
                              type="button"
                              onClick={() => moveSong(idx, 1)}
                              disabled={idx === curatedSongs.length - 1}
                              style={{ padding: '3px 6px', fontSize: '11px', background: '#f1f5f9', border: '1px solid #cbd5e1', borderRadius: '4px', cursor: idx === curatedSongs.length - 1 ? 'not-allowed' : 'pointer', color: '#475569' }}
                              title="Move Down"
                            >
                              ▼
                            </button>
                          </div>
                          <button
                            type="button"
                            onClick={() => removeSong(song.id)}
                            style={{ padding: '3px 7px', fontSize: '11px', background: '#fee2e2', border: '1px solid #fca5a5', borderRadius: '4px', cursor: 'pointer', color: '#b91c1c' }}
                            title="Remove from playlist"
                          >
                            ✕
                          </button>
                        </div>
                      </div>
                    );
                  })}
                </div>
              </div>

              {/* Right Column: Cover & Details */}
              <div style={{ background: '#f8fafc', border: '1px solid #e2e8f0', borderRadius: '16px', padding: '20px' }}>
                <h3 style={{ margin: '0 0 14px', fontSize: '16px', fontWeight: 700, color: '#0f172a' }}>
                  Cover Art & Details
                </h3>

                <div style={{ display: 'flex', gap: '6px', background: '#e2e8f0', padding: '4px', borderRadius: '10px', marginBottom: '16px' }}>
                  <button
                    type="button"
                    onClick={() => setCoverMode('collage')}
                    style={{
                      flex: 1,
                      padding: '6px 10px',
                      borderRadius: '8px',
                      border: 'none',
                      fontSize: '12px',
                      fontWeight: 700,
                      background: coverMode === 'collage' ? '#fff' : 'transparent',
                      color: coverMode === 'collage' ? '#4338ca' : '#475569',
                      cursor: 'pointer'
                    }}
                  >
                    🖼️ 2x2 Collage
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      setCoverMode('ai');
                      if (!aiGeneratedCoverUrl && !isGeneratingAiCover) {
                        handleGenerateSingleAiCover();
                      }
                    }}
                    style={{
                      flex: 1,
                      padding: '6px 10px',
                      borderRadius: '8px',
                      border: 'none',
                      fontSize: '12px',
                      fontWeight: 700,
                      background: coverMode === 'ai' ? '#fff' : 'transparent',
                      color: coverMode === 'ai' ? '#7c3aed' : '#475569',
                      cursor: 'pointer'
                    }}
                  >
                    🎨 AI Image
                  </button>
                  <button
                    type="button"
                    onClick={() => setCoverMode('custom')}
                    style={{
                      flex: 1,
                      padding: '6px 10px',
                      borderRadius: '8px',
                      border: 'none',
                      fontSize: '12px',
                      fontWeight: 700,
                      background: coverMode === 'custom' ? '#fff' : 'transparent',
                      color: coverMode === 'custom' ? '#4338ca' : '#475569',
                      cursor: 'pointer'
                    }}
                  >
                    Custom URL
                  </button>
                </div>

                <div style={{ textAlign: 'center', marginBottom: '16px' }}>
                  {coverMode === 'custom' ? (
                    <div>
                      <input
                        type="text"
                        placeholder="Paste image URL (https://...)"
                        value={customImageUrl}
                        onChange={e => setCustomImageUrl(e.target.value)}
                        style={{ width: '100%', padding: '10px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', marginBottom: '10px', fontSize: '13px' }}
                      />
                      {customImageUrl ? (
                        <img 
                          src={customImageUrl} 
                          alt="Custom Preview" 
                          style={{ width: '260px', height: '260px', borderRadius: '12px', objectFit: 'cover', boxShadow: '0 10px 25px rgba(0,0,0,0.1)' }} 
                        />
                      ) : (
                        <div style={{ width: '260px', height: '260px', margin: '0 auto', background: '#eee', borderRadius: '12px', display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#94a3b8' }}>
                          Enter Image URL
                        </div>
                      )}
                    </div>
                  ) : coverMode === 'ai' ? (
                    <div style={{ display: 'inline-block' }}>
                      {isGeneratingAiCover ? (
                        <div style={{ width: '260px', height: '260px', borderRadius: '12px', background: 'linear-gradient(135deg, #1e1b4b 0%, #312e81 100%)', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', color: '#e0e7ff', gap: '12px', boxShadow: '0 12px 30px rgba(0,0,0,0.15)' }}>
                          <span className="spinner" style={{ display: 'inline-block', width: '28px', height: '28px', border: '3px solid #a5b4fc', borderTopColor: 'transparent', borderRadius: '50%', animation: 'spin 0.8s linear infinite' }} />
                          <span style={{ fontSize: '13px', fontWeight: 700 }}>Generating AI Cover Art...</span>
                        </div>
                      ) : aiGeneratedCoverUrl ? (
                        <img
                          src={aiGeneratedCoverUrl}
                          alt="AI Cover Preview"
                          style={{ width: '260px', height: '260px', borderRadius: '12px', objectFit: 'cover', display: 'block', boxShadow: '0 12px 30px rgba(0,0,0,0.15)' }}
                        />
                      ) : (
                        <div style={{ width: '260px', height: '260px', borderRadius: '12px', background: '#f1f5f9', display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#64748b', fontSize: '13px', fontWeight: 600 }}>
                          Click below to generate AI artwork
                        </div>
                      )}
                      <button
                        type="button"
                        onClick={handleGenerateSingleAiCover}
                        disabled={isGeneratingAiCover}
                        style={{ marginTop: '10px', padding: '7px 14px', borderRadius: '8px', border: '1px solid #c4b5fd', background: '#f5f3ff', color: '#6d28d9', fontSize: '12px', fontWeight: 700, cursor: isGeneratingAiCover ? 'not-allowed' : 'pointer' }}
                      >
                        {isGeneratingAiCover ? 'Generating...' : '✨ Regenerate AI Cover'}
                      </button>
                    </div>
                  ) : (
                    <div style={{ display: 'inline-block', position: 'relative' }}>
                      <canvas 
                        ref={canvasRef} 
                        style={{ width: '260px', height: '260px', borderRadius: '12px', boxShadow: '0 12px 30px rgba(0,0,0,0.15)', display: 'block' }} 
                      />
                      {coverMode === 'collage' && (
                        <div style={{ marginTop: '10px', display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '8px' }}>
                          <label style={{ fontSize: '12px', fontWeight: 600, color: '#475569', cursor: 'pointer', display: 'flex', alignItems: 'center', gap: '6px' }}>
                            <input 
                              type="checkbox" 
                              checked={showBanner} 
                              onChange={e => setShowBanner(e.target.checked)} 
                            />
                            Overlay Sleek Title Banner
                          </label>
                        </div>
                      )}
                    </div>
                  )}
                </div>

                <div style={{ display: 'flex', flexDirection: 'column', gap: '12px', marginBottom: '20px' }}>
                  <div>
                    <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', marginBottom: '4px' }}>
                      Playlist Name (Album Title)
                    </label>
                    <input 
                      type="text"
                      value={playlistTitle}
                      onChange={e => setPlaylistTitle(e.target.value)}
                      placeholder="e.g. Tamil Kuthu Party Hits 2026"
                      style={{ width: '100%', padding: '10px 14px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '14px', fontWeight: 600 }}
                    />
                  </div>

                  <div>
                    <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', marginBottom: '4px' }}>
                      Vibe Tag
                    </label>
                    <input 
                      type="text"
                      value={playlistVibe}
                      onChange={e => setPlaylistVibe(e.target.value)}
                      placeholder="e.g. kuthu, dance, party"
                      style={{ width: '100%', padding: '8px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '13px' }}
                    />
                  </div>
                </div>

                <div style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}>
                  <button
                    type="button"
                    onClick={handlePublish}
                    disabled={isPublishing}
                    style={{
                      width: '100%',
                      padding: '13px',
                      borderRadius: '10px',
                      border: 'none',
                      background: isPublishing ? '#94a3b8' : 'linear-gradient(135deg, #10b981 0%, #059669 100%)',
                      color: '#fff',
                      fontSize: '15px',
                      fontWeight: 700,
                      cursor: isPublishing ? 'not-allowed' : 'pointer',
                      boxShadow: '0 4px 14px rgba(16, 185, 129, 0.35)',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      gap: '8px'
                    }}
                  >
                    {isPublishing ? (
                      <>
                        <span className="spinner" style={{ display: 'inline-block', width: '16px', height: '16px', border: '2px solid #fff', borderTopColor: 'transparent', borderRadius: '50%', animation: 'spin 0.8s linear infinite' }} />
                        <span>Publishing Playlist...</span>
                      </>
                    ) : (
                      <>
                        <span>🚀 Save & Publish Playlist</span>
                      </>
                    )}
                  </button>

                  {isModal && onClose && (
                    <button
                      type="button"
                      onClick={onClose}
                      style={{
                        width: '100%',
                        padding: '10px',
                        borderRadius: '8px',
                        border: '1px solid #cbd5e1',
                        background: '#fff',
                        color: '#64748b',
                        fontSize: '13px',
                        fontWeight: 600,
                        cursor: 'pointer'
                      }}
                    >
                      Cancel
                    </button>
                  )}
                </div>
              </div>
            </div>
          )}
        </div>
      )}

      {/* ========================================================================= */}
      {/* MODE 2: AUTO-PUBLISHER & BATCH SCHEDULER                                  */}
      {/* ========================================================================= */}
      {activeMode === 'scheduler' && (
        <div>
          {isLoadingSchedulerData ? (
            <div style={{ textAlign: 'center', padding: '50px 20px', color: '#64748b' }}>
              <div className="spinner" style={{ display: 'inline-block', width: '28px', height: '28px', border: '3px solid #6366f1', borderTopColor: 'transparent', borderRadius: '50%', animation: 'spin 0.8s linear infinite', marginBottom: '10px' }} />
              <div>Loading scheduler configuration...</div>
            </div>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '28px' }}>
              
              {/* Batch Success Feedback */}
              {batchResults && (
                <div style={{ background: '#ecfdf5', border: '1px solid #a7f3d0', borderRadius: '16px', padding: '20px' }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '10px', marginBottom: '14px' }}>
                    <span style={{ fontSize: '24px' }}>🎉</span>
                    <h3 style={{ margin: 0, fontSize: '17px', color: '#065f46', fontWeight: 800 }}>
                      Successfully Generated & Published {batchResults.length} Playlists!
                    </h3>
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: '14px' }}>
                    {batchResults.map(p => (
                      <div key={p.id} style={{ background: '#fff', borderRadius: '12px', padding: '12px', border: '1px solid #d1fae5', display: 'flex', alignItems: 'center', gap: '12px' }}>
                        <img 
                        src={p.categoryImage} 
                        alt="" 
                        onError={(e) => {
                          e.currentTarget.onerror = null;
                          e.currentTarget.src = "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='56' height='56' viewBox='0 0 56 56'><rect width='56' height='56' rx='8' fill='%236366f1'/><text x='50%' y='52%' dominant-baseline='middle' text-anchor='middle' font-size='24' fill='white'>🎵</text></svg>";
                        }}
                        style={{ width: '56px', height: '56px', borderRadius: '8px', objectFit: 'cover', background: '#f8fafc' }} 
                      />
                        <div style={{ minWidth: 0 }}>
                          <div style={{ fontSize: '13px', fontWeight: 700, color: '#065f46', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>{p.categoryName}</div>
                          <div style={{ fontSize: '11px', color: '#059669', fontWeight: 600 }}>{p.songCount} songs • {p.vibe}</div>
                        </div>
                      </div>
                    ))}
                  </div>
                </div>
              )}

              {/* CARD 1: Instant Batch Generator */}
              <div style={{ background: 'linear-gradient(135deg, #f8fafc 0%, #f1f5f9 100%)', border: '1px solid #cbd5e1', borderRadius: '18px', padding: '24px' }}>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '16px', flexWrap: 'wrap', gap: '10px' }}>
                  <div>
                    <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 800, color: '#0f172a', display: 'flex', alignItems: 'center', gap: '8px' }}>
                      <span>⚡ Instant Batch Generation</span>
                    </h3>
                    <p style={{ margin: '4px 0 0', fontSize: '13px', color: '#64748b' }}>
                      Choose how many playlists to create right now — select AI Generated Cover Art, 2x2 Song Collage, or Both!
                    </p>
                  </div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                    <span style={{ fontSize: '13px', fontWeight: 700, color: '#334155' }}>Quantity to Publish:</span>
                    <select
                      value={batchCount}
                      onChange={e => setBatchCount(Number(e.target.value))}
                      style={{ padding: '8px 14px', borderRadius: '10px', border: '2px solid #6366f1', background: '#fff', fontWeight: 700, color: '#4338ca', fontSize: '14px' }}
                    >
                      <option value={1}>1 Playlist</option>
                      <option value={2}>2 Playlists</option>
                      <option value={3}>3 Playlists</option>
                      <option value={4}>4 Playlists</option>
                      <option value={5}>5 Playlists</option>
                      <option value={8}>8 Playlists</option>
                      <option value={10}>10 Playlists</option>
                      <option value={15}>15 Playlists</option>
                      <option value={20}>20 Playlists</option>
                    </select>
                  </div>
                </div>

                {/* Theme Selector */}
                <div style={{ marginBottom: '18px' }}>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '8px' }}>
                    <label style={{ fontSize: '12px', fontWeight: 700, color: '#475569', textTransform: 'uppercase' }}>
                      Types / Themes to Draw From ({selectedThemes.length} selected):
                    </label>
                    <div style={{ display: 'flex', gap: '8px' }}>
                      <button
                        type="button"
                        onClick={() => {
                          const allThemeIds = (availableThemes && availableThemes.length > 0 ? availableThemes : DEFAULT_AI_THEMES).map(t => t.id);
                          setSelectedThemes(allThemeIds);
                        }}
                        style={{
                          fontSize: '12px',
                          background: '#eff6ff',
                          color: '#1d4ed8',
                          border: '1px solid #93c5fd',
                          borderRadius: '8px',
                          padding: '5px 14px',
                          cursor: 'pointer',
                          fontWeight: 700,
                          display: 'inline-flex',
                          alignItems: 'center',
                          gap: '4px',
                          transition: 'all 0.15s ease',
                          userSelect: 'none'
                        }}
                        onMouseEnter={e => { e.currentTarget.style.background = '#dbeafe'; }}
                        onMouseLeave={e => { e.currentTarget.style.background = '#eff6ff'; }}
                      >
                        <span>✓ Select All</span>
                      </button>
                      <button
                        type="button"
                        onClick={() => {
                          setSelectedThemes([]);
                        }}
                        style={{
                          fontSize: '12px',
                          background: '#f8fafc',
                          color: '#475569',
                          border: '1px solid #cbd5e1',
                          borderRadius: '8px',
                          padding: '5px 14px',
                          cursor: 'pointer',
                          fontWeight: 700,
                          display: 'inline-flex',
                          alignItems: 'center',
                          gap: '4px',
                          transition: 'all 0.15s ease',
                          userSelect: 'none'
                        }}
                        onMouseEnter={e => { e.currentTarget.style.background = '#f1f5f9'; }}
                        onMouseLeave={e => { e.currentTarget.style.background = '#f8fafc'; }}
                      >
                        <span>✕ Clear All</span>
                      </button>
                    </div>
                  </div>

                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: '8px' }}>
                    {availableThemes.map(theme => {
                      const isChecked = selectedThemes.includes(theme.id);
                      return (
                        <label
                          key={theme.id}
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: '8px',
                            padding: '8px 12px',
                            borderRadius: '10px',
                            background: isChecked ? '#eff6ff' : '#fff',
                            border: isChecked ? '1px solid #93c5fd' : '1px solid #e2e8f0',
                            fontSize: '13px',
                            fontWeight: isChecked ? 700 : 500,
                            color: isChecked ? '#1d4ed8' : '#334155',
                            cursor: 'pointer',
                            userSelect: 'none',
                            transition: 'all 0.15s ease'
                          }}
                        >
                          <input
                            type="checkbox"
                            checked={isChecked}
                            onChange={() => {
                              setSelectedThemes(prev =>
                                isChecked ? prev.filter(id => id !== theme.id) : [...prev, theme.id]
                              );
                            }}
                          />
                          <span>{theme.label}</span>
                        </label>
                      );
                    })}
                  </div>
                </div>

                {/* Cover Image Option Selector for Instant Batch */}
                <div style={{ marginBottom: '16px', padding: '12px 16px', background: '#fff', borderRadius: '12px', border: '1px solid #e2e8f0', display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: '12px' }}>
                  <div>
                    <div style={{ fontSize: '12px', fontWeight: 800, color: '#1e293b', textTransform: 'uppercase' }}>
                      🎨 Cover Image Option
                    </div>
                    <div style={{ fontSize: '11px', color: '#64748b', marginTop: '2px' }}>
                      {batchCoverStyle === 'ai'
                        ? 'AI generates custom theme artwork for every playlist cover'
                        : batchCoverStyle === 'both'
                        ? 'Alternates AI-generated cover artwork and 2x2 song collages across the batch'
                        : 'Combines the top 4 curated song covers into a 2x2 collage'}
                    </div>
                  </div>
                  <div style={{ display: 'inline-flex', gap: '6px', background: '#f1f5f9', padding: '4px', borderRadius: '10px', flexWrap: 'wrap' }}>
                    {[
                      { id: 'collage', label: '🖼️ 2x2 Collage' },
                      { id: 'ai', label: '🎨 AI Generated Image' },
                      { id: 'both', label: '✨ Both (AI + Collage)' }
                    ].map(opt => {
                      const active = batchCoverStyle === opt.id;
                      return (
                        <button
                          key={opt.id}
                          type="button"
                          onClick={() => setBatchCoverStyle(opt.id)}
                          style={{
                            padding: '7px 14px',
                            borderRadius: '8px',
                            border: active ? '1.5px solid #6366f1' : '1px solid transparent',
                            background: active ? '#eef2ff' : 'transparent',
                            color: active ? '#4338ca' : '#475569',
                            fontSize: '12px',
                            fontWeight: 700,
                            cursor: 'pointer',
                            transition: 'all 0.15s ease'
                          }}
                        >
                          {opt.label}
                        </button>
                      );
                    })}
                  </div>
                </div>

                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: '16px', paddingTop: '16px', borderTop: '1px solid #e2e8f0' }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '16px' }}>
                    <div>
                      <span style={{ fontSize: '12px', fontWeight: 600, color: '#64748b' }}>Target Section: </span>
                      <select 
                        value={sectionId || 'all'} 
                        onChange={e => {
                          setSectionId(e.target.value);
                          setSchedulerConfig(prev => ({ ...prev, sectionId: e.target.value }));
                        }}
                        style={{ padding: '6px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '13px', fontWeight: 700, color: '#0f172a' }}
                      >
                        {targetTabs.map(t => (
                          <option key={t.value} value={t.value}>{t.label}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <span style={{ fontSize: '12px', fontWeight: 600, color: '#64748b' }}>Songs/Playlist: </span>
                      <select 
                        value={trackCount} 
                        onChange={e => setTrackCount(Number(e.target.value))}
                        style={{ padding: '6px 10px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '13px' }}
                      >
                        <option value={15}>15 Songs</option>
                        <option value={20}>20 Songs</option>
                        <option value={25}>25 Songs</option>
                      </select>
                    </div>
                  </div>

                  <button
                    type="button"
                    onClick={handleRunBatchNow}
                    disabled={isBatchRunning}
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: '8px',
                      background: isBatchRunning ? '#94a3b8' : 'linear-gradient(135deg, #6366f1 0%, #8b5cf6 50%, #d946ef 100%)',
                      color: '#fff',
                      border: 'none',
                      padding: '12px 26px',
                      borderRadius: '12px',
                      fontSize: '15px',
                      fontWeight: 800,
                      cursor: isBatchRunning ? 'not-allowed' : 'pointer',
                      boxShadow: '0 4px 16px rgba(99, 102, 241, 0.35)',
                      transition: 'all 0.2s ease'
                    }}
                  >
                    {isBatchRunning ? (
                      <>
                        <span className="spinner" style={{ display: 'inline-block', width: '16px', height: '16px', border: '2px solid #fff', borderTopColor: 'transparent', borderRadius: '50%', animation: 'spin 0.8s linear infinite' }} />
                        <span>
                          Generating {batchCount} Playlists ({batchCoverStyle === 'ai' ? 'AI Covers' : batchCoverStyle === 'both' ? 'AI + Collages' : '2x2 Collages'})...
                        </span>
                      </>
                    ) : (
                      <>
                        <span>🚀 Generate & Publish {batchCount} Playlists Now</span>
                      </>
                    )}
                  </button>
                </div>
              </div>

              {/* SCHEDULED PUBLISH QUEUE (Shows only active pending releases; hides once published) */}
              {Boolean(schedulerConfig.enabled && schedulerConfig.targetDateTime && (schedulerConfig.scheduleMode !== 'once' || new Date(schedulerConfig.targetDateTime).getTime() >= Date.now() - 60000)) && (
                <div style={{
                  background: schedulerConfig.enabled ? 'linear-gradient(135deg, #f5f3ff 0%, #ede9fe 100%)' : '#f8fafc',
                  border: schedulerConfig.enabled ? '1.5px solid #a78bfa' : '1px solid #cbd5e1',
                  borderRadius: '16px',
                  padding: '20px 24px',
                  marginBottom: '22px',
                  boxShadow: '0 4px 16px rgba(124, 58, 237, 0.08)'
                }}>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: '12px', marginBottom: '14px' }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
                      <span style={{ fontSize: '26px' }}>{schedulerConfig.enabled ? '⏳' : '⏸️'}</span>
                      <div>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                          <h4 style={{ margin: 0, fontSize: '16px', fontWeight: 800, color: '#1e1b4b' }}>
                            Scheduled Publish Queue
                          </h4>
                          <span style={{
                            fontSize: '11px',
                            fontWeight: 800,
                            padding: '3px 10px',
                            borderRadius: '20px',
                            background: schedulerConfig.enabled ? '#10b981' : '#94a3b8',
                            color: '#fff'
                          }}>
                            {schedulerConfig.enabled ? '🟢 QUEUED & SCHEDULED' : '⚪ QUEUE PAUSED'}
                          </span>
                        </div>
                        <p style={{ margin: '3px 0 0', fontSize: '12px', color: '#6b21a8' }}>
                          {schedulerConfig.enabled
                            ? 'Server is scheduled to generate & publish fresh playlists at the target date and time.'
                            : 'Auto-publishing is paused. Toggle enable below or click Publish Queue Now to run.'}
                        </p>
                      </div>
                    </div>

                    <div style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
                      <button
                        type="button"
                        onClick={handleDeleteQueue}
                        style={{
                          display: 'inline-flex',
                          alignItems: 'center',
                          gap: '6px',
                          background: '#fee2e2',
                          color: '#dc2626',
                          border: '1px solid #fca5a5',
                          padding: '9px 16px',
                          borderRadius: '8px',
                          fontSize: '12px',
                          fontWeight: 700,
                          cursor: 'pointer',
                          transition: 'all 0.15s ease'
                        }}
                        onMouseEnter={e => { e.currentTarget.style.background = '#dc2626'; e.currentTarget.style.color = '#fff'; }}
                        onMouseLeave={e => { e.currentTarget.style.background = '#fee2e2'; e.currentTarget.style.color = '#dc2626'; }}
                      >
                        <span>🗑️ Delete Queue</span>
                      </button>

                      <button
                        type="button"
                        onClick={handlePublishQueueNow}
                        disabled={isBatchRunning}
                        style={{
                          display: 'inline-flex',
                          alignItems: 'center',
                          gap: '6px',
                          background: 'linear-gradient(135deg, #7c3aed 0%, #6366f1 100%)',
                          color: '#fff',
                          border: 'none',
                          padding: '9px 16px',
                          borderRadius: '8px',
                          fontSize: '12px',
                          fontWeight: 700,
                          cursor: isBatchRunning ? 'not-allowed' : 'pointer',
                          boxShadow: '0 2px 8px rgba(124, 58, 237, 0.3)'
                        }}
                      >
                        <span>⚡ Publish Queue Now</span>
                      </button>
                    </div>
                  </div>

                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))', gap: '12px', background: '#fff', padding: '14px 18px', borderRadius: '12px', border: '1px solid #e9d5ff' }}>
                    <div>
                      <div style={{ fontSize: '11px', color: '#64748b', fontWeight: 700, textTransform: 'uppercase' }}>Target Release Date & Time</div>
                      <div style={{ fontSize: '14px', fontWeight: 800, color: '#0f172a', marginTop: '2px' }}>
                        {new Date(schedulerConfig.targetDateTime).toLocaleString(undefined, { weekday: 'short', month: 'short', day: 'numeric', year: 'numeric', hour: '2-digit', minute: '2-digit' })}
                      </div>
                    </div>

                    <div>
                      <div style={{ fontSize: '11px', color: '#64748b', fontWeight: 700, textTransform: 'uppercase' }}>Playlists to Publish</div>
                      <div style={{ fontSize: '14px', fontWeight: 800, color: '#6d28d9', marginTop: '2px' }}>
                        {schedulerConfig.batchCount} Playlists
                      </div>
                    </div>

                    <div>
                      <div style={{ fontSize: '11px', color: '#64748b', fontWeight: 700, textTransform: 'uppercase' }}>Schedule Mode</div>
                      <div style={{ fontSize: '14px', fontWeight: 800, color: '#0f172a', marginTop: '2px' }}>
                        {schedulerConfig.scheduleMode === 'once' ? '📅 One-Time Release' : `🔄 Every ${schedulerConfig.intervalHours} Hours`}
                      </div>
                    </div>

                    <div>
                      <div style={{ fontSize: '11px', color: '#64748b', fontWeight: 700, textTransform: 'uppercase' }}>Target Section</div>
                      <div style={{ fontSize: '14px', fontWeight: 800, color: '#0f172a', marginTop: '2px' }}>
                        {targetTabs.find(t => String(t.value) === String(schedulerConfig.sectionId || sectionId))?.label || sections.find(s => String(s.id) === String(schedulerConfig.sectionId))?.sectionTitle || 'All'}
                      </div>
                    </div>

                    <div>
                      <div style={{ fontSize: '11px', color: '#64748b', fontWeight: 700, textTransform: 'uppercase' }}>Cover Image Mode</div>
                      <div style={{ fontSize: '14px', fontWeight: 800, color: '#7c3aed', marginTop: '2px' }}>
                        {(schedulerConfig.coverStyle || 'collage') === 'ai'
                          ? '🎨 AI Generated Image'
                          : schedulerConfig.coverStyle === 'both'
                          ? '✨ Both (AI + Collage)'
                          : '🖼️ 2x2 Song Collage'}
                      </div>
                    </div>
                  </div>
                </div>
              )}

              {/* CARD 2: Automated Background Scheduler (Select Date, Time & Quantity) */}
              <div style={{ background: '#fff', border: '1px solid #e2e8f0', borderRadius: '18px', padding: '24px', boxShadow: '0 4px 16px rgba(0,0,0,0.03)' }}>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '18px', flexWrap: 'wrap', gap: '12px' }}>
                  <div>
                    <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 800, color: '#0f172a', display: 'flex', alignItems: 'center', gap: '8px' }}>
                      <span>⏰ Automated Playlist Scheduler & Publisher</span>
                    </h3>
                    <p style={{ margin: '4px 0 0', fontSize: '13px', color: '#64748b' }}>
                      Pick an exact Date & Time and how many playlists to publish automatically in the background.
                    </p>
                  </div>
                  {/* Master Switch */}
                  <label style={{ display: 'inline-flex', alignItems: 'center', gap: '10px', background: schedulerConfig.enabled ? '#ecfdf5' : '#f1f5f9', border: schedulerConfig.enabled ? '1px solid #10b981' : '1px solid #cbd5e1', padding: '8px 16px', borderRadius: '30px', cursor: 'pointer' }}>
                    <input
                      type="checkbox"
                      checked={schedulerConfig.enabled}
                      onChange={e => setSchedulerConfig(prev => ({ ...prev, enabled: e.target.checked }))}
                    />
                    <span style={{ fontSize: '13px', fontWeight: 700, color: schedulerConfig.enabled ? '#065f46' : '#64748b' }}>
                      {schedulerConfig.enabled ? '🟢 Auto-Publishing Enabled' : '⚪ Auto-Publishing Paused'}
                    </span>
                  </label>
                </div>

                {scheduleSuccessMsg && (
                  <div style={{ background: '#ecfdf5', color: '#065f46', border: '1px solid #a7f3d0', padding: '10px 16px', borderRadius: '8px', fontSize: '13px', fontWeight: 600, marginBottom: '16px' }}>
                    ✓ {scheduleSuccessMsg}
                  </div>
                )}

                {/* Schedule Mode Selector */}
                <div style={{ display: 'flex', gap: '10px', marginBottom: '18px', flexWrap: 'wrap' }}>
                  <button
                    type="button"
                    onClick={() => setSchedulerConfig(prev => ({ ...prev, scheduleMode: 'recurring' }))}
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: '8px',
                      padding: '8px 16px',
                      borderRadius: '10px',
                      border: schedulerConfig.scheduleMode !== 'once' ? '2px solid #6366f1' : '1px solid #cbd5e1',
                      background: schedulerConfig.scheduleMode !== 'once' ? '#eff6ff' : '#fff',
                      color: schedulerConfig.scheduleMode !== 'once' ? '#4f46e5' : '#64748b',
                      fontSize: '13px',
                      fontWeight: 700,
                      cursor: 'pointer'
                    }}
                  >
                    <span>🔄 Recurring Schedule (Repeat Regularly)</span>
                  </button>

                  <button
                    type="button"
                    onClick={() => setSchedulerConfig(prev => ({ ...prev, scheduleMode: 'once' }))}
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: '8px',
                      padding: '8px 16px',
                      borderRadius: '10px',
                      border: schedulerConfig.scheduleMode === 'once' ? '2px solid #6366f1' : '1px solid #cbd5e1',
                      background: schedulerConfig.scheduleMode === 'once' ? '#faf5ff' : '#fff',
                      color: schedulerConfig.scheduleMode === 'once' ? '#7c3aed' : '#64748b',
                      fontSize: '13px',
                      fontWeight: 700,
                      cursor: 'pointer'
                    }}
                  >
                    <span>📅 Exact Date & Time (One-Time Publish)</span>
                  </button>
                </div>

                {/* Scheduling Parameters Grid */}
                <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(240px, 1fr))', gap: '18px', marginBottom: '20px', background: '#f8fafc', padding: '20px', borderRadius: '14px', border: '1px solid #e2e8f0' }}>
                  {/* Date & Time Picker */}
                  <div>
                    <label style={{ display: 'block', fontSize: '12px', fontWeight: 800, color: '#1e293b', textTransform: 'uppercase', marginBottom: '6px' }}>
                      📅 {schedulerConfig.scheduleMode === 'once' ? 'Target Date & Time (One-Time)' : 'Starting Date & Time'}
                    </label>
                    <input
                      type="datetime-local"
                      value={schedulerConfig.targetDateTime || ''}
                      onChange={e => setSchedulerConfig(prev => ({ ...prev, targetDateTime: e.target.value }))}
                      style={{ width: '100%', padding: '9px 12px', borderRadius: '8px', border: '2px solid #6366f1', background: '#fff', fontSize: '13px', fontWeight: 700, color: '#312e81', outline: 'none' }}
                    />
                    <div style={{ fontSize: '11px', color: '#6366f1', marginTop: '6px', fontWeight: 600 }}>
                      {schedulerConfig.targetDateTime ? (
                        <>🎯 Release at: {new Date(schedulerConfig.targetDateTime).toLocaleString(undefined, { weekday: 'short', year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' })}</>
                      ) : (
                        <>Pick any date and time for automatic publishing</>
                      )}
                    </div>
                  </div>

                  {/* Mode specific option: Interval or One-time indicator */}
                  {schedulerConfig.scheduleMode !== 'once' ? (
                    <div>
                      <label style={{ display: 'block', fontSize: '12px', fontWeight: 800, color: '#1e293b', textTransform: 'uppercase', marginBottom: '6px' }}>
                        🔄 Repeat Every (Interval)
                      </label>
                      <select
                        value={schedulerConfig.intervalHours}
                        onChange={e => setSchedulerConfig(prev => ({ ...prev, intervalHours: Number(e.target.value) }))}
                        style={{ width: '100%', padding: '10px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', background: '#fff', fontSize: '13px', fontWeight: 600 }}
                      >
                        <option value={3}>Every 3 Hours (8 runs/day)</option>
                        <option value={6}>Every 6 Hours (4 runs/day)</option>
                        <option value={12}>Every 12 Hours (2 runs/day)</option>
                        <option value={24}>Every 24 Hours (Daily once)</option>
                        <option value={48}>Every 2 Days</option>
                        <option value={168}>Every 7 Days (Weekly)</option>
                      </select>
                      <div style={{ fontSize: '11px', color: '#64748b', marginTop: '6px' }}>
                        Repeats automatically every {schedulerConfig.intervalHours}h after starting date/time
                      </div>
                    </div>
                  ) : (
                    <div>
                      <label style={{ display: 'block', fontSize: '12px', fontWeight: 800, color: '#1e293b', textTransform: 'uppercase', marginBottom: '6px' }}>
                        ⚡ Release Behavior
                      </label>
                      <div style={{ padding: '10px 12px', background: '#eff6ff', borderRadius: '8px', border: '1px solid #bfdbfe', fontSize: '12px', color: '#1e40af', fontWeight: 600 }}>
                        ✓ Runs once at the exact chosen date & time, then marks complete automatically.
                      </div>
                    </div>
                  )}

                  {/* Quantity to publish at that time */}
                  <div>
                    <label style={{ display: 'block', fontSize: '12px', fontWeight: 800, color: '#1e293b', textTransform: 'uppercase', marginBottom: '6px' }}>
                      🔢 Playlists to Publish That Time
                    </label>
                    <select
                      value={schedulerConfig.batchCount}
                      onChange={e => setSchedulerConfig(prev => ({ ...prev, batchCount: Number(e.target.value) }))}
                      style={{ width: '100%', padding: '10px 12px', borderRadius: '8px', border: '2px solid #6366f1', background: '#fff', fontWeight: 700, color: '#4338ca', fontSize: '13px' }}
                    >
                      <option value={1}>1 Playlist</option>
                      <option value={2}>2 Playlists (Recommended)</option>
                      <option value={3}>3 Playlists</option>
                      <option value={4}>4 Playlists</option>
                      <option value={5}>5 Playlists</option>
                      <option value={8}>8 Playlists</option>
                      <option value={10}>10 Playlists</option>
                      <option value={15}>15 Playlists</option>
                      <option value={20}>20 Playlists</option>
                    </select>
                    <div style={{ fontSize: '11px', color: '#64748b', marginTop: '6px' }}>
                      {(schedulerConfig.coverStyle || 'collage') === 'ai'
                        ? 'Server generates AI cover art & adds songs to each'
                        : schedulerConfig.coverStyle === 'both'
                        ? 'Server mixes AI cover art & 2x2 collages for each run'
                        : 'Server creates 2x2 collages & adds songs to each'}
                    </div>
                  </div>

                  {/* Cover Image Style for Automated Scheduler */}
                  <div>
                    <label style={{ display: 'block', fontSize: '12px', fontWeight: 800, color: '#1e293b', textTransform: 'uppercase', marginBottom: '6px' }}>
                      🎨 Cover Image Option
                    </label>
                    <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
                      <div style={{ display: 'flex', gap: '6px', background: '#e2e8f0', padding: '4px', borderRadius: '10px' }}>
                        {[
                          { id: 'collage', label: '🖼️ 2x2 Collage' },
                          { id: 'ai', label: '🎨 AI Image' },
                          { id: 'both', label: '✨ Both' }
                        ].map(opt => {
                          const currentStyle = schedulerConfig.coverStyle || 'collage';
                          const active = currentStyle === opt.id;
                          return (
                            <button
                              key={opt.id}
                              type="button"
                              onClick={() => setSchedulerConfig(prev => ({ ...prev, coverStyle: opt.id }))}
                              style={{
                                flex: 1,
                                padding: '7px 8px',
                                borderRadius: '8px',
                                border: active ? '1.5px solid #6366f1' : '1px solid transparent',
                                background: active ? '#fff' : 'transparent',
                                color: active ? '#4338ca' : '#475569',
                                fontSize: '12px',
                                fontWeight: 700,
                                cursor: 'pointer',
                                transition: 'all 0.15s ease',
                                whiteSpace: 'nowrap'
                              }}
                            >
                              {opt.label}
                            </button>
                          );
                        })}
                      </div>
                      <div style={{ fontSize: '11px', color: '#6366f1', fontWeight: 600 }}>
                        {(schedulerConfig.coverStyle || 'collage') === 'ai'
                          ? '✨ Uses AI to generate custom playlist cover images'
                          : schedulerConfig.coverStyle === 'both'
                          ? '✨ Publishes both AI-generated covers & 2x2 collages'
                          : '🖼️ Uses top 4 song covers in a 2x2 grid collage'}
                      </div>
                    </div>
                  </div>
                </div>

                {/* Status Bar & Action */}
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: '14px', borderTop: '1px solid #f1f5f9', paddingTop: '16px' }}>
                  <div style={{ display: 'flex', gap: '20px', flexWrap: 'wrap', fontSize: '13px' }}>
                    <div>
                      <span style={{ color: '#64748b' }}>Next Run: </span>
                      <strong style={{ color: schedulerConfig.enabled ? '#059669' : '#64748b' }}>
                        {schedulerConfig.nextRunAt ? new Date(schedulerConfig.nextRunAt).toLocaleString() : (schedulerConfig.targetDateTime ? new Date(schedulerConfig.targetDateTime).toLocaleString() : 'Pending Save')}
                      </strong>
                    </div>
                    <div>
                      <span style={{ color: '#64748b' }}>Last Run: </span>
                      <strong style={{ color: '#0f172a' }}>
                        {schedulerConfig.lastRunAt ? new Date(schedulerConfig.lastRunAt).toLocaleString() : 'Never'}
                      </strong>
                    </div>
                    <div>
                      <span style={{ color: '#64748b' }}>Total Auto-Published: </span>
                      <strong style={{ color: '#4338ca' }}>{schedulerConfig.totalGeneratedCount || 0} playlists</strong>
                    </div>
                  </div>

                  <button
                    type="button"
                    onClick={handleSaveScheduleConfig}
                    disabled={isSavingSchedule}
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: '8px',
                      background: 'linear-gradient(135deg, #0f172a 0%, #1e293b 100%)',
                      color: '#fff',
                      border: 'none',
                      padding: '12px 24px',
                      borderRadius: '10px',
                      fontSize: '13px',
                      fontWeight: 700,
                      cursor: isSavingSchedule ? 'not-allowed' : 'pointer',
                      boxShadow: '0 4px 14px rgba(15, 23, 42, 0.25)'
                    }}
                  >
                    {isSavingSchedule ? 'Saving Settings...' : '💾 Save & Activate Schedule'}
                  </button>
                </div>
              </div>

              {/* CARD 3: Recent Auto-Published History */}
              {schedulerHistory.length > 0 && (
                <div>
                  <h3 style={{ margin: '0 0 14px', fontSize: '16px', fontWeight: 800, color: '#0f172a' }}>
                    Recent Auto-Published Playlists ({schedulerHistory.length})
                  </h3>
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(280px, 1fr))', gap: '14px' }}>
                    {schedulerHistory.slice(0, 12).map((item, idx) => (
                      <div 
                        key={idx} 
                        onClick={() => handleOpenPlaylistSongs(item)}
                        style={{ 
                          background: '#fff', 
                          border: '1px solid #e2e8f0', 
                          borderRadius: '12px', 
                          padding: '12px', 
                          display: 'flex', 
                          alignItems: 'center', 
                          gap: '12px', 
                          boxShadow: '0 2px 8px rgba(0,0,0,0.03)',
                          cursor: 'pointer',
                          transition: 'all 0.18s ease',
                          position: 'relative'
                        }}
                        onMouseEnter={e => {
                          e.currentTarget.style.transform = 'translateY(-2px)';
                          e.currentTarget.style.borderColor = '#818cf8';
                          e.currentTarget.style.boxShadow = '0 6px 16px rgba(99,102,241,0.15)';
                        }}
                        onMouseLeave={e => {
                          e.currentTarget.style.transform = 'translateY(0)';
                          e.currentTarget.style.borderColor = '#e2e8f0';
                          e.currentTarget.style.boxShadow = '0 2px 8px rgba(0,0,0,0.03)';
                        }}
                      >
                        <img 
                          src={item.categoryImage} 
                          alt="" 
                          onError={(e) => {
                            e.currentTarget.onerror = null;
                            e.currentTarget.src = "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='60' height='60' viewBox='0 0 60 60'><rect width='60' height='60' rx='8' fill='%236366f1'/><text x='50%' y='52%' dominant-baseline='middle' text-anchor='middle' font-size='26' fill='white'>🎵</text></svg>";
                          }}
                          style={{ width: '60px', height: '60px', borderRadius: '8px', objectFit: 'cover', flexShrink: 0, border: '1px solid #e2e8f0', background: '#f8fafc' }} 
                        />
                        <div style={{ minWidth: 0, flex: 1 }}>
                          <div style={{ fontSize: '13px', fontWeight: 700, color: '#0f172a', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                            {item.categoryName}
                          </div>
                          <div style={{ fontSize: '11px', color: '#64748b', marginTop: '2px', display: 'flex', alignItems: 'center', gap: '6px', flexWrap: 'wrap' }}>
                            <span>{item.songCount} songs • {item.vibe}</span>
                            {item.coverStyle === 'ai' && (
                              <span style={{ fontSize: '10px', background: '#f5f3ff', color: '#7c3aed', padding: '1px 6px', borderRadius: '4px', fontWeight: 700 }}>
                                🎨 AI Art
                              </span>
                            )}
                            <span style={{ fontSize: '10px', background: '#eff6ff', color: '#2563eb', padding: '1px 6px', borderRadius: '4px', fontWeight: 700 }}>
                              👁️ View Songs
                            </span>
                          </div>
                          <div style={{ fontSize: '10px', color: '#94a3b8', marginTop: '2px' }}>
                            {new Date(item.publishedAt).toLocaleString()}
                          </div>
                        </div>
                        <button
                          type="button"
                          title="Delete Playlist"
                          onClick={(e) => handleDeletePlaylist(item, e)}
                          style={{
                            background: '#fee2e2',
                            color: '#dc2626',
                            border: 'none',
                            width: '32px',
                            height: '32px',
                            borderRadius: '8px',
                            cursor: 'pointer',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            fontSize: '13px',
                            flexShrink: 0,
                            transition: 'all 0.15s ease'
                          }}
                          onMouseEnter={e => { e.currentTarget.style.background = '#dc2626'; e.currentTarget.style.color = '#fff'; }}
                          onMouseLeave={e => { e.currentTarget.style.background = '#fee2e2'; e.currentTarget.style.color = '#dc2626'; }}
                        >
                          🗑️
                        </button>
                      </div>
                    ))}
                  </div>
                </div>
              )}

            </div>
          )}
        </div>
      )}

      {/* ========================================================================= */}
      {/* PLAYLIST SONGS MODAL / DRAWER                                            */}
      {/* ========================================================================= */}
      {viewingPlaylist && (
        <div style={{
          position: 'fixed',
          top: 0,
          left: 0,
          right: 0,
          bottom: 0,
          backgroundColor: 'rgba(15, 23, 42, 0.65)',
          backdropFilter: 'blur(4px)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          zIndex: 99999,
          padding: '20px'
        }}>
          <div style={{
            background: '#fff',
            borderRadius: '20px',
            width: '100%',
            maxWidth: '680px',
            maxHeight: '85vh',
            display: 'flex',
            flexDirection: 'column',
            boxShadow: '0 20px 40px rgba(0,0,0,0.25)',
            overflow: 'hidden'
          }}>
            {/* Modal Header */}
            <div style={{
              padding: '20px 24px',
              borderBottom: '1px solid #e2e8f0',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              background: 'linear-gradient(135deg, #f8fafc 0%, #f1f5f9 100%)'
            }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '14px', minWidth: 0 }}>
                <img 
                  src={viewingPlaylist.categoryImage} 
                  alt="" 
                  onError={(e) => {
                    e.currentTarget.onerror = null;
                    e.currentTarget.src = "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='60' height='60' viewBox='0 0 60 60'><rect width='60' height='60' rx='8' fill='%236366f1'/><text x='50%' y='52%' dominant-baseline='middle' text-anchor='middle' font-size='26' fill='white'>🎵</text></svg>";
                  }}
                  style={{ width: '56px', height: '56px', borderRadius: '10px', objectFit: 'cover', border: '1px solid #cbd5e1' }}
                />
                <div style={{ minWidth: 0 }}>
                  <h3 style={{ margin: 0, fontSize: '17px', fontWeight: 800, color: '#0f172a', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                    {viewingPlaylist.categoryName}
                  </h3>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '8px', marginTop: '4px', flexWrap: 'wrap' }}>
                    <span style={{ fontSize: '12px', color: '#6366f1', fontWeight: 700 }}>
                      🎵 {viewingPlaylist.songs ? viewingPlaylist.songs.length : (viewingPlaylist.songCount || 0)} Songs
                    </span>
                    {viewingPlaylist.vibe && (
                      <span style={{ fontSize: '11px', background: '#ede9fe', color: '#7c3aed', padding: '1px 8px', borderRadius: '6px', fontWeight: 600 }}>
                        {viewingPlaylist.vibe}
                      </span>
                    )}
                  </div>
                </div>
              </div>

              <button
                type="button"
                onClick={() => {
                  if (audioPreviewRef.current) audioPreviewRef.current.pause();
                  setPlayingPreviewId(null);
                  setViewingPlaylist(null);
                }}
                style={{
                  background: '#e2e8f0',
                  border: 'none',
                  width: '34px',
                  height: '34px',
                  borderRadius: '50%',
                  cursor: 'pointer',
                  fontSize: '16px',
                  color: '#475569',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center'
                }}
              >
                ✕
              </button>
            </div>

            {/* Modal Body / Tracklist */}
            <div style={{ padding: '16px 24px', overflowY: 'auto', flex: 1 }}>
              {playlistSongsLoading ? (
                <div style={{ textAlign: 'center', padding: '40px 0', color: '#64748b' }}>
                  <div className="spinner" style={{ display: 'inline-block', width: '28px', height: '28px', border: '3px solid #6366f1', borderTopColor: 'transparent', borderRadius: '50%', animation: 'spin 0.8s linear infinite' }} />
                  <div style={{ marginTop: '12px', fontSize: '14px', fontWeight: 600 }}>Loading playlist tracklist...</div>
                </div>
              ) : viewingPlaylist.songs && viewingPlaylist.songs.length > 0 ? (
                <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
                  {viewingPlaylist.songs.map((song, index) => {
                    const isPlaying = playingPreviewId === song.id;
                    return (
                      <div
                        key={song.id || index}
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          gap: '12px',
                          padding: '10px 14px',
                          borderRadius: '10px',
                          background: isPlaying ? '#f5f3ff' : '#f8fafc',
                          border: isPlaying ? '1px solid #c4b5fd' : '1px solid #f1f5f9',
                          transition: 'all 0.15s ease'
                        }}
                      >
                        <span style={{ fontSize: '12px', fontWeight: 700, color: '#94a3b8', width: '22px', textAlign: 'center' }}>
                          {index + 1}
                        </span>

                        <img 
                          src={song.imageUrl} 
                          alt="" 
                          onError={(e) => {
                            e.currentTarget.onerror = null;
                            e.currentTarget.src = "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='44' height='44' viewBox='0 0 44 44'><rect width='44' height='44' rx='6' fill='%23e0e7ff'/><text x='50%' y='52%' dominant-baseline='middle' text-anchor='middle' font-size='18' fill='%236366f1'>🎵</text></svg>";
                          }}
                          style={{ width: '42px', height: '42px', borderRadius: '6px', objectFit: 'cover', flexShrink: 0 }}
                        />

                        <div style={{ flex: 1, minWidth: 0 }}>
                          <div style={{ fontSize: '13px', fontWeight: 700, color: '#0f172a', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                            {song.audioName}
                          </div>
                          <div style={{ fontSize: '11px', color: '#64748b', marginTop: '2px', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                            {[song.movieName, song.singerName || song.musicDirector].filter(Boolean).join(' • ')}
                          </div>
                        </div>

                        {song.audioUrl && (
                          <button
                            type="button"
                            onClick={() => togglePreviewAudio(song)}
                            style={{
                              background: isPlaying ? '#7c3aed' : '#eff6ff',
                              color: isPlaying ? '#fff' : '#4f46e5',
                              border: 'none',
                              padding: '6px 12px',
                              borderRadius: '8px',
                              fontSize: '12px',
                              fontWeight: 700,
                              cursor: 'pointer',
                              display: 'flex',
                              alignItems: 'center',
                              gap: '4px'
                            }}
                          >
                            <span>{isPlaying ? '⏸️ Stop' : '▶️ Play'}</span>
                          </button>
                        )}
                      </div>
                    );
                  })}
                </div>
              ) : (
                <div style={{ textAlign: 'center', padding: '40px 0', color: '#64748b' }}>
                  <span style={{ fontSize: '32px' }}>🎵</span>
                  <div style={{ marginTop: '8px', fontSize: '14px', fontWeight: 600 }}>No songs found in this playlist</div>
                </div>
              )}
            </div>

            {/* Modal Footer */}
            <div style={{ padding: '14px 24px', borderTop: '1px solid #f1f5f9', display: 'flex', justifyContent: 'space-between', alignItems: 'center', background: '#fafafa' }}>
              <button
                type="button"
                onClick={(e) => handleDeletePlaylist(viewingPlaylist, e)}
                style={{
                  background: '#fff',
                  color: '#dc2626',
                  border: '1.5px solid #fca5a5',
                  padding: '8px 16px',
                  borderRadius: '8px',
                  fontSize: '13px',
                  fontWeight: 700,
                  cursor: 'pointer',
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: '6px',
                  transition: 'all 0.15s ease'
                }}
                onMouseEnter={e => { e.currentTarget.style.background = '#fee2e2'; }}
                onMouseLeave={e => { e.currentTarget.style.background = '#fff'; }}
              >
                <span>🗑️ Delete Playlist</span>
              </button>

              <button
                type="button"
                onClick={() => {
                  if (audioPreviewRef.current) audioPreviewRef.current.pause();
                  setPlayingPreviewId(null);
                  setViewingPlaylist(null);
                }}
                style={{
                  background: '#0f172a',
                  color: '#fff',
                  border: 'none',
                  padding: '9px 20px',
                  borderRadius: '8px',
                  fontSize: '13px',
                  fontWeight: 700,
                  cursor: 'pointer'
                }}
              >
                Close Tracklist
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
function Categories({ onDataChange, contentType, initialSectionFilter, clearInitialSectionFilter, initialFormSection }) {
  const PAGE_SIZE = 36;
  const [items, setItems] = useState([]);
  const [allLegacyItems, setAllLegacyItems] = useState(null);
  const [visibleCount, setVisibleCount] = useState(PAGE_SIZE);
  const [totalCount, setTotalCount] = useState(0);
  const [unfilteredTotal, setUnfilteredTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [hasMore, setHasMore] = useState(false);
  const [isLoading, setIsLoading] = useState(true);
  const [isLoadingMore, setIsLoadingMore] = useState(false);
  const [sections, setSections] = useState([]);
  const [sectionFilter, setSectionFilter] = useState('');
  const [form, setForm] = useState({ categoryName: '', categoryImage: '', imageFile: null, adapterType: 1, sectionId: '' });
  const [editingId, setEditingId] = useState(null);
  const [selectedCategory, setSelectedCategory] = useState(null);
  const [searchQuery, setSearchQuery] = useState('');
  const [debouncedSearch, setDebouncedSearch] = useState('');
  const loadingMoreRef = useRef(false);
  const requestIdRef = useRef(0);

  useEffect(() => {
    const timer = setTimeout(() => {
      setDebouncedSearch(searchQuery);
    }, 250);
    return () => clearTimeout(timer);
  }, [searchQuery]);

  useEffect(() => {
    api.get(`/admin/sections?contentType=${contentType}`)
      .then(res => setSections(res.data || []))
      .catch(err => console.error('Failed to load sections:', err));
  }, [contentType]);

  const loadCategoriesPage = useCallback(async (targetPage = 1, append = false) => {
    const reqId = ++requestIdRef.current;
    if (append) {
      setIsLoadingMore(true);
      loadingMoreRef.current = true;
    } else {
      setIsLoading(true);
    }

    try {
      const params = {
        contentType: contentType || undefined,
        sectionId: sectionFilter || undefined,
        search: debouncedSearch.trim() || undefined,
        page: targetPage,
        limit: PAGE_SIZE
      };
      const { data } = await api.get('/admin/categories', { params });
      if (reqId !== requestIdRef.current) return;

      if (Array.isArray(data)) {
        // Fallback if backend returned full array
        setAllLegacyItems(data);
        setVisibleCount(PAGE_SIZE);
      } else if (data && Array.isArray(data.items)) {
        setAllLegacyItems(null);
        setItems(prev => {
          if (!append) return data.items;
          const existingIds = new Set(prev.map(i => i.id));
          const newItems = data.items.filter(i => !existingIds.has(i.id));
          return [...prev, ...newItems];
        });
        setTotalCount(data.total ?? data.items.length);
        setUnfilteredTotal(data.unfilteredTotal ?? data.total ?? data.items.length);
        setPage(data.page || targetPage);
        setHasMore(Boolean(data.hasMore));
      }
    } catch (err) {
      console.error('Failed to load categories:', err);
    } finally {
      if (reqId === requestIdRef.current) {
        setIsLoading(false);
      }
      setIsLoadingMore(false);
      loadingMoreRef.current = false;
    }
  }, [contentType, sectionFilter, debouncedSearch]);

  useEffect(() => {
    loadCategoriesPage(1, false);
  }, [loadCategoriesPage]);

  const handleLoadMoreCategories = useCallback(() => {
    if (allLegacyItems !== null) {
      setVisibleCount(prev => prev + PAGE_SIZE);
      return;
    }
    if (isLoading || isLoadingMore || loadingMoreRef.current || !hasMore) return;
    loadCategoriesPage(page + 1, true);
  }, [allLegacyItems, isLoading, isLoadingMore, hasMore, page, loadCategoriesPage]);

  useEffect(() => {
    if (initialSectionFilter && initialSectionFilter !== sectionFilter) {
      setSectionFilter(initialSectionFilter);
      if (clearInitialSectionFilter) clearInitialSectionFilter();
    }
  }, [initialSectionFilter]);

  useEffect(() => {
    if (initialFormSection) {
      setForm(prev => ({ ...prev, sectionId: String(initialFormSection) }));
    }
  }, [initialFormSection]);

  useEffect(() => {
    if (!initialSectionFilter) setSectionFilter('');
    if (!initialFormSection) setForm((prev) => ({ ...prev, sectionId: '' }));
    setEditingId(null);
  }, [contentType]);

  const submit = async (e) => {
    e.preventDefault();
    
    const formData = new FormData();
    formData.append('categoryName', form.categoryName);
    formData.append('adapterType', form.adapterType);
    formData.append('sectionId', form.sectionId);
    if (form.categoryImage) formData.append('categoryImage', form.categoryImage);
    if (form.imageFile) formData.append('image', form.imageFile);

    try {
      if (editingId) {
        await api.put(`/admin/category/${editingId}`, formData, { headers: { 'Content-Type': 'multipart/form-data' } });
      } else {
        await api.post('/admin/category', formData, { headers: { 'Content-Type': 'multipart/form-data' } });
      }
      setForm({ categoryName: '', categoryImage: '', imageFile: null, adapterType: 1, sectionId: '' });
      setEditingId(null);
      await loadCategoriesPage(1, false);
      onDataChange();
    } catch (err) {
      console.error(err);
      alert(err.response?.data?.message || 'Failed to save category');
    }
  };

  if (selectedCategory) {
    return (
      <CategorySongsManager 
        category={selectedCategory} 
        onBack={() => setSelectedCategory(null)} 
        contentType={contentType} 
        onDataChange={onDataChange} 
      />
    );
  }

  const legacyFiltered = allLegacyItems
    ? allLegacyItems.filter(item => item.categoryName.toLowerCase().includes(searchQuery.toLowerCase()))
    : null;

  const displayedItems = legacyFiltered ? legacyFiltered.slice(0, visibleCount) : items;
  const effectiveTotal = legacyFiltered ? legacyFiltered.length : totalCount;
  const effectiveUnfilteredTotal = legacyFiltered ? allLegacyItems.length : unfilteredTotal;
  const effectiveHasMore = legacyFiltered ? visibleCount < legacyFiltered.length : hasMore;

  return (
    <div>
      <div style={{ display: 'flex', alignItems: 'center', gap: '14px', marginBottom: '16px' }}>
        <h2 style={{ margin: 0 }}>Categories</h2>
        <span style={{
          fontSize: '14px',
          fontWeight: 700,
          background: '#e0e7ff',
          color: '#4338ca',
          padding: '4px 14px',
          borderRadius: '20px',
          display: 'inline-flex',
          alignItems: 'center',
          gap: '6px'
        }}>
          <span>Total:</span>
          <span>
            {isLoading && effectiveTotal === 0
              ? '...'
              : effectiveTotal !== effectiveUnfilteredTotal
                ? `${effectiveTotal} of ${effectiveUnfilteredTotal}`
                : effectiveTotal}
          </span>
        </span>
      </div>
      <div className="toolbar" style={{ margin: '20px 0', display: 'flex', gap: '20px', flexWrap: 'wrap' }}>
        <div>
          <label>Filter by section:</label>
          <select value={sectionFilter} onChange={(e) => setSectionFilter(e.target.value)} style={{ marginLeft: '10px', padding: '6px' }}>
            <option value="">All</option>
            <option value="unassigned">Unassigned (None)</option>
            {sections.map((s) => (
              <option key={s.id} value={s.id}>{s.sectionTitle}</option>
            ))}
          </select>
        </div>
        <div style={{ flex: 1, minWidth: '200px' }}>
          <input 
            type="text" 
            placeholder="Search categories by name..." 
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            style={{ width: '100%', padding: '8px 12px', borderRadius: '8px', border: '1px solid #ccc' }}
          />
        </div>
      </div>
      {/* Form Section */}
      <div className="card form" style={{ marginBottom: '30px' }}>
        <form className="inline" onSubmit={submit}>
          <div>
            <label>Category Name</label>
            <input type="text" value={form.categoryName} onChange={(e) => setForm(p => ({ ...p, categoryName: e.target.value }))} required />
          </div>
          <div>
            <label>Category Image</label>
            <div style={{ display: 'flex', gap: '10px' }}>
              <input type="file" accept="image/*" onChange={(e) => setForm(p => ({ ...p, imageFile: e.target.files[0] }))} style={{ flex: 1 }} />
              <input type="text" placeholder="Or Image URL" value={form.categoryImage} onChange={(e) => setForm(p => ({ ...p, categoryImage: e.target.value }))} style={{ flex: 1 }} />
            </div>
          </div>
          <div>
            <label>Adapter Type</label>
            <input type="number" value={form.adapterType} onChange={(e) => setForm(p => ({ ...p, adapterType: Number(e.target.value) }))} required />
          </div>
          <div>
            <label>Section</label>
            <select value={form.sectionId || ''} onChange={(e) => setForm(p => ({ ...p, sectionId: e.target.value }))}>
              <option value="">Unassigned (None)</option>
              {sections.map((s) => (
                <option key={s.id} value={String(s.id)}>{s.sectionTitle}</option>
              ))}
            </select>
          </div>
          <div className="actions" style={{ alignItems: 'flex-end', display: 'flex', gap: '10px' }}>
            <button type="submit">{editingId ? 'Update' : 'Add'}</button>
            {editingId && <button type="button" onClick={() => { setEditingId(null); setForm({ categoryName: '', categoryImage: '', imageFile: null, adapterType: 1, sectionId: '' }); }}>Cancel</button>}
          </div>
        </form>
      </div>

      {/* Grid Section */}
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '16px', marginTop: '10px', flexWrap: 'wrap', gap: '10px' }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
          <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 700, color: '#1e293b' }}>
            Categories
          </h3>
          <span style={{ fontSize: '13px', fontWeight: 600, background: '#f1f5f9', color: '#475569', padding: '4px 12px', borderRadius: '12px' }}>
            Showing <strong style={{ color: '#4338ca' }}>{displayedItems.length}</strong> of <strong>{effectiveTotal}</strong> {effectiveTotal === 1 ? 'category' : 'categories'}
          </span>
        </div>
        {effectiveTotal !== effectiveUnfilteredTotal && (
          <span style={{ fontSize: '13px', color: '#64748b' }}>
            (Filtered from {effectiveUnfilteredTotal} total)
          </span>
        )}
      </div>

      {isLoading && displayedItems.length === 0 ? (
        <div style={{ textAlign: 'center', padding: '50px 20px', color: '#64748b' }}>
          <div
            style={{
              width: '28px',
              height: '28px',
              border: '3px solid #6366f1',
              borderTopColor: 'transparent',
              borderRadius: '50%',
              display: 'inline-block',
              animation: 'spin 0.8s linear infinite',
              marginBottom: '10px'
            }}
          />
          <div style={{ fontWeight: 600 }}>Loading categories...</div>
        </div>
      ) : displayedItems.length === 0 ? (
        <p className="muted" style={{ textAlign: 'center', marginTop: '40px' }}>No categories found.</p>
      ) : (
        <>
          <div className="media-grid">
            {displayedItems.map((item) => {
              const section = sections.find(s => s.id === item.sectionId);
              return (
                <div className="media-card" key={item.id}>
                  <div className="media-card-img-wrapper">
                    <img src={item.categoryImage || 'https://via.placeholder.com/300?text=No+Image'} alt={item.categoryName} loading="lazy" decoding="async" className="media-card-img" />
                    <div className="media-card-overlay">
                      <button onClick={(e) => {
                        e.stopPropagation();
                        setEditingId(item.id);
                        setForm({
                          categoryName: item.categoryName,
                          categoryImage: item.categoryImage || '',
                          imageFile: null,
                          adapterType: item.adapterType,
                          sectionId: item.sectionId ? String(item.sectionId) : (initialFormSection ? String(initialFormSection) : '')
                        });
                        window.scrollTo({ top: 0, behavior: 'smooth' });
                      }}>Edit</button>
                      <button style={{ background: '#ec4899', color: '#fff' }} onClick={(e) => {
                        e.stopPropagation();
                        setSelectedCategory(item);
                      }}>+ Add Song</button>
                      <button className="danger-btn" onClick={async (e) => {
                        e.stopPropagation();
                        if (window.confirm('Delete category?')) {
                          await api.delete(`/admin/category/${item.id}`);
                          setItems(prev => prev.filter(c => c.id !== item.id));
                          setTotalCount(prev => Math.max(0, prev - 1));
                          setUnfilteredTotal(prev => Math.max(0, prev - 1));
                          if (allLegacyItems) {
                            setAllLegacyItems(prev => prev ? prev.filter(c => c.id !== item.id) : prev);
                          }
                          onDataChange();
                        }
                      }}>Delete</button>
                    </div>
                  </div>
                  <div className="media-card-info">
                    <h3 className="media-card-title">{item.categoryName}</h3>
                    <p className="media-card-subtitle">{section ? section.sectionTitle : 'Unassigned (No Section)'}</p>
                  </div>
                </div>
              );
            })}
          </div>

          <ScrollPaginationSentinel
            hasMore={effectiveHasMore}
            isLoadingMore={isLoadingMore}
            onLoadMore={handleLoadMoreCategories}
            shownCount={displayedItems.length}
            totalCount={effectiveTotal}
            itemLabel="categories"
          />
        </>
      )}

      <VerticalScrollNavDock />
    </div>
  );
}

function CategorySongsManager({ category, onBack, contentType, onDataChange }) {
  const [songs, setSongs] = useState([]);
  const [selectedSongIds, setSelectedSongIds] = useState([]);
  const [searchQuery, setSearchQuery] = useState('');
  const [isSaving, setIsSaving] = useState(false);
  const [isLoadingSongs, setIsLoadingSongs] = useState(true);
  const [visibleCount, setVisibleCount] = useState(50);

  // Metadata Filter State
  const [attributes, setAttributes] = useState([]);
  const [filterActor, setFilterActor] = useState('');
  const [filterHeroine, setFilterHeroine] = useState('');
  const [filterSinger, setFilterSinger] = useState('');
  const [filterMovie, setFilterMovie] = useState('');
  const [filterMusicDirector, setFilterMusicDirector] = useState('');
  const [filterReleaseYear, setFilterReleaseYear] = useState('');
  const [filterGenre, setFilterGenre] = useState('');
  const [filterAssignment, setFilterAssignment] = useState('all');

  useEffect(() => {
    api.get('/admin/attributes').then(res => setAttributes(res.data)).catch(console.error);
  }, []);

  useEffect(() => {
    setVisibleCount(50);
  }, [searchQuery, filterActor, filterHeroine, filterSinger, filterMovie, filterMusicDirector, filterReleaseYear, filterGenre, filterAssignment]);

  const checkIsThisCategory = (s) => {
    if (String(s.categoryId) === String(category.id)) return true;
    if (Array.isArray(s.categories) && s.categories.some(c => String(c.id) === String(category.id))) return true;
    return false;
  };

  const checkIsOtherCategory = (s) => {
    if (checkIsThisCategory(s)) return false;
    if (s.categoryId && String(s.categoryId) !== String(category.id)) return true;
    if (Array.isArray(s.categories) && s.categories.some(c => String(c.id) !== String(category.id))) return true;
    return false;
  };

  const checkIsUnassigned = (s) => {
    return !checkIsThisCategory(s) && !checkIsOtherCategory(s);
  };

  const getOtherCategoryNames = (s) => {
    const names = [];
    if (s.category?.categoryName && String(s.categoryId) !== String(category.id)) {
      names.push(s.category.categoryName);
    }
    if (Array.isArray(s.categories)) {
      s.categories.forEach(c => {
        if (String(c.id) !== String(category.id) && c.categoryName && !names.includes(c.categoryName)) {
          names.push(c.categoryName);
        }
      });
    }
    if (names.length === 0 && s.categoryName && !checkIsThisCategory(s)) {
      names.push(s.categoryName);
    }
    return names.join(', ');
  };

  useEffect(() => {
    const loadSongs = async () => {
      setIsLoadingSongs(true);
      try {
        const { data } = await api.get('/admin/songs');
        // Pre-select songs that already belong to this category (primary or junction)
        const preSelected = data.filter(s => {
          const inJunction = s.categories?.some(c => String(c.id) === String(category.id));
          const inPrimary = String(s.categoryId) === String(category.id);
          return inJunction || inPrimary;
        }).map(s => s.id);
        const preSelectedSet = new Set(preSelected);
        
        // Sort to show preselected at top
        const sortedData = [...data].sort((a, b) => {
          const aSelected = preSelectedSet.has(a.id) ? 1 : 0;
          const bSelected = preSelectedSet.has(b.id) ? 1 : 0;
          return bSelected - aSelected;
        });
        
        setSongs(sortedData);
        setSelectedSongIds(preSelected);
      } catch (err) {
        console.error('Failed to load songs:', err);
        alert('Failed to load songs');
      } finally {
        setIsLoadingSongs(false);
      }
    };
    loadSongs();
  }, [category.id]);

  const toggleSong = (songId) => {
    setSelectedSongIds(prev => 
      prev.includes(songId) ? prev.filter(id => id !== songId) : [...prev, songId]
    );
  };

  const handleSave = async () => {
    setIsSaving(true);
    try {
      await api.put(`/admin/category/${category.id}/songs`, { selectedSongIds });
      alert('Category songs updated successfully!');
      onDataChange();
      onBack();
    } catch (err) {
      console.error(err);
      alert(err.response?.data?.message || 'Failed to update category songs');
    } finally {
      setIsSaving(false);
    }
  };

  const counts = useMemo(() => {
    let unassigned = 0;
    let thisCat = 0;
    let otherCat = 0;
    songs.forEach(s => {
      if (checkIsThisCategory(s)) thisCat++;
      else if (checkIsOtherCategory(s)) otherCat++;
      else unassigned++;
    });
    return {
      all: songs.length,
      unassigned,
      thisCategory: thisCat,
      otherCategory: otherCat,
      assigned: thisCat + otherCat
    };
  }, [songs, category.id]);

  const buildAttributeOnlyOptions = (attrTypes) => {
    const seen = new Set();
    const list = [];
    attributes
      .filter(a => attrTypes.includes(a.type))
      .forEach(a => {
        const trimmed = String(a.name || '').trim();
        if (!trimmed) return;
        const key = trimmed.toLowerCase();
        if (!seen.has(key)) {
          seen.add(key);
          list.push(trimmed);
        }
      });
    return list;
  };

  const actorOptions = useMemo(() => buildAttributeOnlyOptions(['Actor']), [attributes]);
  const heroineOptions = useMemo(() => buildAttributeOnlyOptions(['Heroine']), [attributes]);
  const singerOptions = useMemo(() => buildAttributeOnlyOptions(['Singer']), [attributes]);
  const movieOptions = useMemo(() => buildAttributeOnlyOptions(['Movie']), [attributes]);
  const directorOptions = useMemo(() => buildAttributeOnlyOptions(['MusicDirector', 'Music Director']), [attributes]);
  const genreOptions = useMemo(() => buildAttributeOnlyOptions(['Genre']), [attributes]);

  const yearOptions = useMemo(() => {
    const yearSet = new Set();
    const currentYear = new Date().getFullYear();
    for (let i = 0; i < 45; i++) {
      yearSet.add(String(currentYear - i));
    }
    songs.forEach(s => {
      const yr = String(s.releaseYear || '').trim();
      if (/^\d{4}$/.test(yr)) yearSet.add(yr);
    });
    return Array.from(yearSet).sort((a, b) => Number(b) - Number(a));
  }, [songs]);

  const matchesFieldFilter = (rawVal, filterVal, splitCommas = true) => {
    if (!filterVal) return true;
    const target = filterVal.trim().toLowerCase();
    const str = String(rawVal || '').trim();
    if (!str) return false;
    if (str.toLowerCase() === target) return true;
    if (splitCommas) {
      return str.split(',').some(part => part.trim().toLowerCase() === target);
    }
    return false;
  };

  const filteredSongs = useMemo(() => songs.filter(s => {
    if (searchQuery) {
      const q = searchQuery.toLowerCase().trim();
      const hay = [s.audioName, s.movieName, s.singerName, s.musicDirector, s.actorName]
        .filter(Boolean)
        .join(' ')
        .toLowerCase();
      if (!hay.includes(q)) return false;
    }
    if (!matchesFieldFilter(s.actorName, filterActor, true)) return false;
    if (!matchesFieldFilter(s.heroineName, filterHeroine, true)) return false;
    if (!matchesFieldFilter(s.singerName, filterSinger, true)) return false;
    if (!matchesFieldFilter(s.movieName, filterMovie, false)) return false;
    if (!matchesFieldFilter(s.musicDirector, filterMusicDirector, true)) return false;
    if (filterReleaseYear && String(s.releaseYear || '').trim() !== filterReleaseYear) return false;
    if (!matchesFieldFilter(s.genre, filterGenre, true)) return false;

    if (filterAssignment === 'unassigned') {
      if (!checkIsUnassigned(s)) return false;
    } else if (filterAssignment === 'thisCategory') {
      if (!checkIsThisCategory(s)) return false;
    } else if (filterAssignment === 'otherCategory') {
      if (!checkIsOtherCategory(s)) return false;
    } else if (filterAssignment === 'assigned') {
      if (checkIsUnassigned(s)) return false;
    }
    return true;
  }), [songs, searchQuery, filterActor, filterHeroine, filterSinger, filterMovie, filterMusicDirector, filterReleaseYear, filterGenre, filterAssignment, category.id]);

  const displayedSongs = filteredSongs.slice(0, visibleCount);

  return (
    <div>
      <div style={{ display: 'flex', alignItems: 'center', gap: '15px', marginBottom: '20px' }}>
        <button onClick={onBack} style={{ padding: '8px 16px', background: '#e2e8f0', border: 'none', borderRadius: '8px', cursor: 'pointer', fontWeight: 'bold' }}>&larr; Back</button>
        <h2 style={{ margin: 0 }}>Assign Songs: <span style={{ color: 'var(--primary)' }}>{category.categoryName}</span></h2>
      </div>

      <div className="card" style={{ marginBottom: '20px', display: 'flex', gap: '20px', alignItems: 'center' }}>
        <input 
          type="text" 
          placeholder="Search all uploaded songs..." 
          value={searchQuery}
          onChange={e => setSearchQuery(e.target.value)}
          style={{ flex: 1, padding: '12px', borderRadius: '8px', border: '1px solid #cbd5e1' }}
        />
        <button onClick={handleSave} disabled={isSaving} style={{ padding: '12px 24px', background: 'var(--primary)', color: 'white', border: 'none', borderRadius: '8px', cursor: 'pointer', fontWeight: 'bold', minWidth: '150px' }}>
          {isSaving ? 'Saving...' : 'Save Songs to Category'}
        </button>
      </div>

      <div className="card" style={{ marginBottom: '20px', background: '#f8fafc', border: '1px solid #e2e8f0', boxShadow: 'none' }}>
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))', gap: '15px' }}>
          <div>
            <label style={{ fontSize: '12px', fontWeight: 'bold', color: '#64748b', textTransform: 'uppercase' }}>Actor Name</label>
            <select value={filterActor} onChange={e => setFilterActor(e.target.value)} style={{ width: '100%', padding: '10px', marginTop: '5px' }}>
              <option value="">All Actors</option>
              {actorOptions.map(name => <option key={name} value={name}>{name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ fontSize: '12px', fontWeight: 'bold', color: '#64748b', textTransform: 'uppercase' }}>Heroine Name</label>
            <select value={filterHeroine} onChange={e => setFilterHeroine(e.target.value)} style={{ width: '100%', padding: '10px', marginTop: '5px' }}>
              <option value="">All Heroines</option>
              {heroineOptions.map(name => <option key={name} value={name}>{name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ fontSize: '12px', fontWeight: 'bold', color: '#64748b', textTransform: 'uppercase' }}>Singer Name</label>
            <select value={filterSinger} onChange={e => setFilterSinger(e.target.value)} style={{ width: '100%', padding: '10px', marginTop: '5px' }}>
              <option value="">All Singers</option>
              {singerOptions.map(name => <option key={name} value={name}>{name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ fontSize: '12px', fontWeight: 'bold', color: '#64748b', textTransform: 'uppercase' }}>Movie Name</label>
            <select value={filterMovie} onChange={e => setFilterMovie(e.target.value)} style={{ width: '100%', padding: '10px', marginTop: '5px' }}>
              <option value="">All Movies</option>
              {movieOptions.map(name => <option key={name} value={name}>{name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ fontSize: '12px', fontWeight: 'bold', color: '#64748b', textTransform: 'uppercase' }}>Music Director</label>
            <select value={filterMusicDirector} onChange={e => setFilterMusicDirector(e.target.value)} style={{ width: '100%', padding: '10px', marginTop: '5px' }}>
              <option value="">All Directors</option>
              {directorOptions.map(name => <option key={name} value={name}>{name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ fontSize: '12px', fontWeight: 'bold', color: '#64748b', textTransform: 'uppercase' }}>Release Year</label>
            <select value={filterReleaseYear} onChange={e => setFilterReleaseYear(e.target.value)} style={{ width: '100%', padding: '10px', marginTop: '5px' }}>
              <option value="">All Years</option>
              {yearOptions.map(y => <option key={y} value={y}>{y}</option>)}
            </select>
          </div>
          <div>
            <label style={{ fontSize: '12px', fontWeight: 'bold', color: '#64748b', textTransform: 'uppercase' }}>Genre</label>
            <select value={filterGenre} onChange={e => setFilterGenre(e.target.value)} style={{ width: '100%', padding: '10px', marginTop: '5px' }}>
              <option value="">All Genres</option>
              {genreOptions.map(name => <option key={name} value={name}>{name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ fontSize: '12px', fontWeight: 'bold', color: '#64748b', textTransform: 'uppercase' }}>Assignment Status</label>
            <select value={filterAssignment} onChange={e => setFilterAssignment(e.target.value)} style={{ width: '100%', padding: '10px', marginTop: '5px', borderColor: filterAssignment !== 'all' ? 'var(--primary)' : '#cbd5e1' }}>
              <option value="all">All Songs ({counts.all})</option>
              <option value="unassigned">Not Assigned Only ({counts.unassigned})</option>
              <option value="thisCategory">This Category ({counts.thisCategory})</option>
              <option value="otherCategory">Assigned to Other Categories ({counts.otherCategory})</option>
              <option value="assigned">All Assigned ({counts.assigned})</option>
            </select>
          </div>
        </div>
      </div>

      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '15px', flexWrap: 'wrap', gap: '10px' }}>
        <div style={{ display: 'flex', gap: '8px', alignItems: 'center', flexWrap: 'wrap' }}>
          <span style={{ fontSize: '13px', fontWeight: 'bold', color: '#64748b', marginRight: '4px' }}>Quick Filter:</span>
          {[
            { id: 'all', label: `All Songs (${counts.all})` },
            { id: 'unassigned', label: `Not Assigned (${counts.unassigned})` },
            { id: 'thisCategory', label: `This Category (${counts.thisCategory})` },
            { id: 'otherCategory', label: `Other Categories (${counts.otherCategory})` },
            { id: 'assigned', label: `Assigned (${counts.assigned})` }
          ].map(pill => (
            <button
              key={pill.id}
              type="button"
              onClick={() => setFilterAssignment(pill.id)}
              style={{
                padding: '6px 14px',
                borderRadius: '20px',
                border: '1px solid ' + (filterAssignment === pill.id ? 'var(--primary)' : '#cbd5e1'),
                background: filterAssignment === pill.id ? 'var(--primary)' : '#fff',
                color: filterAssignment === pill.id ? '#fff' : '#334155',
                fontWeight: filterAssignment === pill.id ? 'bold' : '500',
                fontSize: '12px',
                cursor: 'pointer',
                boxShadow: filterAssignment === pill.id ? '0 2px 6px rgba(0,0,0,0.1)' : 'none'
              }}
            >
              {pill.label}
            </button>
          ))}
        </div>
        <div style={{ display: 'flex', gap: '10px', alignItems: 'center' }}>
          <span style={{ fontSize: '13px', color: '#64748b' }}>
            Showing <strong style={{ color: '#4338ca' }}>{displayedSongs.length}</strong> of <strong>{filteredSongs.length}</strong> songs | <strong>{selectedSongIds.length}</strong> selected for this category
          </span>
          {filteredSongs.length > 0 && (
            <button
              type="button"
              onClick={() => {
                const filteredIds = filteredSongs.map(s => s.id);
                const allSelected = filteredIds.every(id => selectedSongIds.includes(id));
                if (allSelected) {
                  setSelectedSongIds(prev => prev.filter(id => !filteredIds.includes(id)));
                } else {
                  setSelectedSongIds(prev => Array.from(new Set([...prev, ...filteredIds])));
                }
              }}
              style={{ padding: '6px 12px', fontSize: '12px', background: '#e2e8f0', border: 'none', borderRadius: '6px', cursor: 'pointer', fontWeight: 600 }}
            >
              {filteredSongs.every(s => selectedSongIds.includes(s.id)) ? 'Deselect Filtered' : 'Select All Filtered'}
            </button>
          )}
        </div>
      </div>

      <DualScrollContainer
        minWidth={700}
        style={{ border: '1px solid #eee', borderRadius: '8px' }}
      >
        <table className="table">
          <thead>
            <tr>
              <th style={{ width: '50px', textAlign: 'center' }}>Select</th>
              <th>Song ID</th>
              <th>Audio Name</th>
              <th>Image</th>
              <th>Category / Assignment Status</th>
            </tr>
          </thead>
          <tbody>
            {isLoadingSongs ? (
              <tr><td colSpan="5" style={{ textAlign: 'center', padding: '30px' }} className="muted">Loading songs...</td></tr>
            ) : filteredSongs.length === 0 ? (
              <tr><td colSpan="5" style={{ textAlign: 'center', padding: '20px' }} className="muted">No songs found for current filters.</td></tr>
            ) : (
              displayedSongs.map(song => {
                const isSelected = selectedSongIds.includes(song.id);
                const isThis = checkIsThisCategory(song);
                const isOther = checkIsOtherCategory(song);
                const otherNames = getOtherCategoryNames(song);

                return (
                  <tr key={song.id} style={{ background: isSelected ? '#f0f9ff' : 'transparent', cursor: 'pointer' }} onClick={() => toggleSong(song.id)}>
                    <td style={{ textAlign: 'center' }} onClick={(e) => e.stopPropagation()}>
                      <input 
                        type="checkbox" 
                        checked={isSelected}
                        onChange={() => toggleSong(song.id)}
                        style={{ transform: 'scale(1.3)', cursor: 'pointer' }}
                      />
                    </td>
                    <td><span className="id-badge">{song.songId || song.id}</span></td>
                    <td style={{ fontWeight: isSelected ? 'bold' : 'normal' }}>{song.audioName}</td>
                    <td>
                      {song.imageUrl && <img src={song.imageUrl} loading="lazy" alt="" style={{ width: '40px', height: '40px', objectFit: 'cover', borderRadius: '4px' }} />}
                    </td>
                    <td>
                      {(() => {
                        if (isThis) {
                          return (
                            <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
                              <span style={{ 
                                display: 'inline-flex', 
                                alignItems: 'center', 
                                gap: '4px',
                                background: '#dcfce7', 
                                color: '#166534', 
                                padding: '4px 8px', 
                                borderRadius: '6px', 
                                fontWeight: 600, 
                                fontSize: '12px' 
                              }}>
                                ✓ Assigned (This Category)
                              </span>
                              {!isSelected && (
                                <span style={{ fontSize: '11px', color: '#dc2626', fontWeight: 600 }}>
                                  ⚠ Unchecked (Will be removed on save)
                                </span>
                              )}
                            </div>
                          );
                        }

                        if (isOther) {
                          return (
                            <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
                              <span style={{ 
                                display: 'inline-flex', 
                                alignItems: 'center', 
                                gap: '4px',
                                background: '#fef3c7', 
                                color: '#92400e', 
                                padding: '4px 8px', 
                                borderRadius: '6px', 
                                fontWeight: 600, 
                                fontSize: '12px' 
                              }}>
                                Assigned: {otherNames || (song.categoryId ? `Category #${song.categoryId}` : 'Other Category')}
                              </span>
                              {isSelected && (
                                <span style={{ fontSize: '11px', color: '#2563eb', fontWeight: 600 }}>
                                  + Selected (Will be added to this category)
                                </span>
                              )}
                            </div>
                          );
                        }

                        return (
                          <div style={{ display: 'flex', flexDirection: 'column', gap: '3px' }}>
                            <span style={{ 
                              display: 'inline-flex', 
                              alignItems: 'center', 
                              gap: '4px',
                              background: '#f1f5f9', 
                              color: '#64748b', 
                              padding: '4px 8px', 
                              borderRadius: '6px', 
                              fontWeight: 600, 
                              fontSize: '12px' 
                            }}>
                              Not Assigned
                            </span>
                            {isSelected && (
                              <span style={{ fontSize: '11px', color: '#2563eb', fontWeight: 600 }}>
                                + Selected (Will be added to this category)
                              </span>
                            )}
                          </div>
                        );
                      })()}
                    </td>
                  </tr>
                );
              })
            )}
          </tbody>
        </table>
      </DualScrollContainer>

      {!isLoadingSongs && filteredSongs.length > 0 && (
        <ScrollPaginationSentinel
          hasMore={visibleCount < filteredSongs.length}
          isLoadingMore={false}
          onLoadMore={() => setVisibleCount(prev => Math.min(filteredSongs.length, prev + 50))}
          shownCount={displayedSongs.length}
          totalCount={filteredSongs.length}
          itemLabel="songs"
        />
      )}
    </div>
  );
}

function Songs({ onDataChange, contentType, initialEditSong, clearEditSong }) {
  const [items, setItems] = useState([]);
  const [categories, setCategories] = useState([]);
  const [categoryFilter, setCategoryFilter] = useState('');
  const [form, setForm] = useState({ audioName: '', audioUrl: '', imageUrl: '', categoryId: '' });
  const [editingId, setEditingId] = useState(null);

  useEffect(() => {
    if (initialEditSong) {
      setEditingId(initialEditSong.id);
      setForm({
        audioName: initialEditSong.audioName,
        audioUrl: initialEditSong.audioUrl,
        imageUrl: initialEditSong.imageUrl || '',
        categoryId: String(initialEditSong.categoryId)
      });
      clearEditSong();
    }
  }, [initialEditSong, clearEditSong]);

  const [isSearchOpen, setIsSearchOpen] = useState(false);
  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState([]);

  const load = async () => {
    try {
      const [{ data: songs }, { data: cats }] = await Promise.all([
        api.get(`/admin/songs?contentType=${contentType}${categoryFilter ? `&categoryId=${categoryFilter}` : ''}`),
        api.get(`/admin/categories?contentType=${contentType}`)
      ]);
      setItems(songs);
      setCategories(cats);
    } catch (err) {
      console.error('Failed to load songs/categories:', err);
      alert('Failed to load data. Check console for details.');
    }
  };

  useEffect(() => {
    load();
  }, [categoryFilter, contentType]);

  useEffect(() => {
    setCategoryFilter('');
    setForm((prev) => ({ ...prev, categoryId: '' }));
    setEditingId(null);
  }, [contentType]);

  const submit = async (e) => {
    e.preventDefault();
    try {
      const payload = { 
        ...form, 
        categoryId: form.categoryIds && form.categoryIds.length > 0 ? Number(form.categoryIds[0]) : null,
        categoryIds: form.categoryIds ? form.categoryIds.map(Number) : []
      };
      if (editingId) {
        await api.put(`/admin/song/${editingId}`, payload);
      } else {
        await api.post('/admin/song', payload);
      }
      setForm({ audioName: '', audioUrl: '', imageUrl: '', categoryIds: [] });
      setEditingId(null);
      await load();
      onDataChange();
    } catch (err) {
      alert(err.response?.data?.message || 'Error submitting form');
    }
  };

  const handleFetchMetadata = async (url) => {
    if (!url) return alert('Enter a URL first');
    try {
      const { data } = await api.get(`/admin/fetch-metadata?url=${encodeURIComponent(url)}`);
      setForm(p => ({ ...p, audioName: data.title || p.audioName, imageUrl: data.imageUrl || p.imageUrl }));
    } catch (e) {
      alert('Failed to fetch metadata');
    }
  };

  const handleSearch = async (query) => {
    setSearchQuery(query);
    if (query.length < 2) {
      setSearchResults([]);
      return;
    }
    try {
      const { data } = await api.get(`/search?q=${encodeURIComponent(query)}`);
      setSearchResults(data.songs || []);
    } catch (err) {
      console.error('Search failed:', err);
    }
  };

  const handleSelectSearchedSong = (song) => {
    setForm({
      audioName: song.audioName,
      audioUrl: song.audioUrl,
      imageUrl: song.imageUrl || '',
      categoryId: form.categoryId // Keep current category
    });
    setIsSearchOpen(false);
  };

  return (
    <div>
      <h2>Songs</h2>
      <div className="toolbar" style={{ margin: '20px 0' }}>
        <label>Filter by category:</label>
        <select value={categoryFilter} onChange={(e) => setCategoryFilter(e.target.value)}>
          <option value="">All</option>
          <option value="unassigned">Not Assigned</option>
          {categories.map((c) => (
            <option key={c.id} value={c.id}>{c.categoryName}</option>
          ))}
        </select>
      </div>

      <div className="card form">
        <form className="inline" onSubmit={submit}>
          <div>
            <label>Audio URL</label>
            <input 
              type="text" 
              value={form.audioUrl} 
              onChange={(e) => setForm((p) => ({ ...p, audioUrl: e.target.value }))} 
              onBlur={(e) => {
                if (e.target.value && e.target.value.startsWith('http')) {
                  handleFetchMetadata(e.target.value);
                }
              }}
              required 
            />
          </div>
          <div>
            <label>Audio Name</label>
            <input type="text" value={form.audioName} onChange={(e) => setForm((p) => ({ ...p, audioName: e.target.value }))} required />
          </div>
          <div>
            <label>Image URL</label>
            <input type="text" value={form.imageUrl} onChange={(e) => setForm((p) => ({ ...p, imageUrl: e.target.value }))} />
          </div>
          <div>
            <label>Categories (Hold Ctrl/Cmd to select multiple)</label>
            <select
              multiple
              style={{ minHeight: '100px' }}
              value={form.categoryIds || []}
              onChange={(e) => {
                const options = e.target.options;
                const value = [];
                for (let i = 0, l = options.length; i < l; i++) {
                  if (options[i].selected) {
                    value.push(options[i].value);
                  }
                }
                setForm((p) => ({ ...p, categoryIds: value }));
              }}
              required
            >
              {categories.map((c) => (
                <option key={c.id} value={c.id}>{c.categoryName}</option>
              ))}
            </select>
          </div>
          <div className="actions" style={{ alignItems: 'flex-end', display: 'flex', gap: '10px' }}>
            <button type="submit">{editingId ? 'Update' : 'Add'}</button>
            {editingId && <button type="button" onClick={() => { setEditingId(null); setForm({ audioName: '', audioUrl: '', imageUrl: '', categoryIds: [] }); }}>Cancel</button>}
          </div>
        </form>
      </div>


      <div className="table-container" style={{ marginTop: '20px' }}>
        <table className="table">
          <thead>
            <tr>
              <th>songId</th>
              <th>audioName</th>
              <th>audioUrl</th>
              <th>imageUrl</th>
              <th>categoryIdFormatted</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {items.map((item) => (
              <tr key={item.id}>
                <td><span className="id-badge">{item.songId || formatEntityId('song', item.id)}</span></td>
                <td>{item.audioName}</td>
                <td>{item.audioUrl}</td>
                <td>{item.imageUrl}</td>
                <td>
                  {item.categories && item.categories.length > 0 
                    ? item.categories.map(c => <span key={c.id} className="id-badge" style={{marginRight: 4, background: '#dbeafe', color: '#1d4ed8'}}>{c.categoryName || `cat_${String(c.id).padStart(3, '0')}`}</span>) 
                    : item.categoryName ? (
                      <span className="id-badge" style={{ background: '#dbeafe', color: '#1d4ed8' }}>{item.categoryName}</span>
                    ) : item.categoryId ? (
                      <span className="id-badge" style={{ background: '#dbeafe', color: '#1d4ed8' }}>{categories.find(c => String(c.id) === String(item.categoryId))?.categoryName || item.categoryIdFormatted || `cat_${String(item.categoryId).padStart(3, '0')}`}</span>
                    ) : (
                      <span className="id-badge" style={{ background: '#f1f5f9', color: '#64748b' }}>Not Assigned</span>
                    )
                  }
                </td>
                <td>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    <button onClick={() => {
                      setEditingId(item.id);
                      setForm({
                        audioName: item.audioName,
                        audioUrl: item.audioUrl,
                        imageUrl: item.imageUrl || '',
                        categoryIds: item.categories ? item.categories.map(c => String(c.id)) : (item.categoryId ? [String(item.categoryId)] : [])
                      });
                    }}>Edit</button>
                    <button className="danger" onClick={async () => {
                      await api.delete(`/admin/song/${item.id}`);
                      await load();
                      onDataChange();
                    }}>Delete</button>
                  </div>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function BulkSongs({ onDataChange, contentType, onEditRequest }) {
  const [categories, setCategories] = useState([]);
  const [rows, setRows] = useState([{ id: Date.now(), audioName: '', audioUrl: '', imageUrl: '', categoryId: '' }]);
  const [isSearchOpen, setIsSearchOpen] = useState(false);
  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState([]);
  const [targetIdx, setTargetIdx] = useState(null);

  // File Upload State
  const [uploadCategoryId, setUploadCategoryId] = useState('');
  const [selectedFiles, setSelectedFiles] = useState([]);
  const [isUploading, setIsUploading] = useState(false);
  const [uploadImageUrl, setUploadImageUrl] = useState('');
  const [existingSongs, setExistingSongs] = useState([]);

  // Smart Sync State
  const [smartAudioFiles, setSmartAudioFiles] = useState([]);
  const [smartImageFiles, setSmartImageFiles] = useState([]);
  const [matchedPairs, setMatchedPairs] = useState([]);
  const [smartCategoryId, setSmartCategoryId] = useState('');

  const loadExisting = async (catId) => {
    if (!catId) return setExistingSongs([]);
    try {
      const { data } = await api.get(`/admin/songs?contentType=${contentType}&categoryId=${catId}`);
      setExistingSongs(data);
    } catch (err) {
      console.error('Failed to load existing songs', err);
    }
  };

  useEffect(() => {
    loadExisting(uploadCategoryId || smartCategoryId);
  }, [uploadCategoryId, smartCategoryId, contentType]);

  useEffect(() => {
    const pairs = [];
    const audioArray = Array.from(smartAudioFiles);
    const imageArray = Array.from(smartImageFiles);

    audioArray.forEach(audio => {
      const audioBase = audio.name.replace(/\.[^/.]+$/, "").trim().toLowerCase();
      const imageMatch = imageArray.find(img => img.name.replace(/\.[^/.]+$/, "").trim().toLowerCase() === audioBase);
      pairs.push({
        id: Math.random(),
        audio,
        image: imageMatch || null,
        name: audio.name.replace(/\.[^/.]+$/, "").trim() // Keep original casing for title
      });
    });
    setMatchedPairs(pairs);
  }, [smartAudioFiles, smartImageFiles]);

  useEffect(() => {
    api.get(`/admin/categories?contentType=${contentType}`).then(res => setCategories(res.data));
  }, [contentType]);

  const handleFetch = async (url, idx) => {
    if (!url) return;
    const { data } = await api.get(`/admin/fetch-metadata?url=${encodeURIComponent(url)}`);
    setRows(prev => prev.map((r, i) => i === idx ? { ...r, audioName: data.title || r.audioName, imageUrl: data.imageUrl || r.imageUrl } : r));
  };

  const handleSearch = async (q) => {
    setSearchQuery(q);
    if (q.length < 2) return setSearchResults([]);
    const { data } = await api.get(`/search?q=${encodeURIComponent(q)}`);
    setSearchResults(data.songs || []);
  };

  const useSong = (song) => {
    setRows(prev => prev.map((r, i) => i === targetIdx ? { ...r, audioName: song.audioName, audioUrl: song.audioUrl, imageUrl: song.imageUrl || '' } : r));
    setIsSearchOpen(false);
  };

  const submitUrls = async () => {
    try {
      const payload = rows.filter(r => r.audioUrl && r.audioName && r.categoryId).map(r => ({ ...r, categoryId: Number(r.categoryId) }));
      if (payload.length === 0) return alert('Please fill at least one song completely');
      await api.post('/admin/song/bulk', { songs: payload });
      setRows([{ id: Date.now(), audioName: '', audioUrl: '', imageUrl: '', categoryId: '' }]);
      onDataChange();
      alert('Bulk URL upload successful!');
    } catch (e) {
      alert(e.response?.data?.message || 'Error uploading');
    }
  };

  const [bulkFileRows, setBulkFileRows] = useState([{ id: Date.now(), audioFile: null, imageFile: null, audioName: '', categoryId: '' }]);

  const handleBulkFileUpload = async () => {
    const validRows = bulkFileRows.filter(r => r.audioFile && r.categoryId);
    if (validRows.length === 0) return alert('Please select at least one audio file and category');

    setIsUploading(true);
    let successCount = 0;

    for (const row of validRows) {
      const formData = new FormData();
      formData.append('categoryId', row.categoryId);
      formData.append('audioName', row.audioName || row.audioFile.name.replace(/\.[^/.]+$/, ""));
      formData.append('files', row.audioFile); // Audio
      if (row.imageFile) {
        formData.append('files', row.imageFile); // Image
      }

      try {
        await api.post('/admin/song/upload', formData, {
          headers: { 'Content-Type': 'multipart/form-data' }
        });
        successCount++;
      } catch (err) {
        console.error('Failed to upload row', row.id, err);
      }
    }

    setBulkFileRows([{ id: Date.now(), audioFile: null, imageFile: null, audioName: '', categoryId: '' }]);
    onDataChange();
    await loadExisting(uploadCategoryId);
    setIsUploading(false);
    alert(`Successfully uploaded ${successCount} songs!`);
  };

  const handleSmartUpload = async () => {
    if (!smartCategoryId) return alert('Select a category');
    if (matchedPairs.length === 0) return alert('No matched pairs to upload');

    setIsUploading(true);
    let successCount = 0;
    let failCount = 0;

    for (const pair of matchedPairs) {
      const formData = new FormData();
      formData.append('categoryId', smartCategoryId);
      formData.append('audioName', pair.name);
      formData.append('files', pair.audio);
      if (pair.image) formData.append('files', pair.image);

      try {
        await api.post('/admin/song/upload', formData, { headers: { 'Content-Type': 'multipart/form-data' } });
        successCount++;
      } catch (err) {
        console.error('Failed smart upload', pair.name, err);
        failCount++;
      }
    }

    setSmartAudioFiles([]);
    setSmartImageFiles([]);
    setMatchedPairs([]);
    onDataChange();
    setIsUploading(false);
    if (failCount > 0) {
      alert(`Sync Complete: ${successCount} successful, ${failCount} failed. Check console for details.`);
    } else {
      alert(`Smart Sync Complete: ${successCount} songs uploaded!`);
    }
  };

  const handleFileUpload = async (e) => {
    e.preventDefault();
    if (!uploadCategoryId) return alert('Please select a category');
    if (selectedFiles.length === 0) return alert('Please select files to upload');

    setIsUploading(true);
    const formData = new FormData();
    formData.append('categoryId', uploadCategoryId);
    formData.append('imageUrl', uploadImageUrl);
    for (let i = 0; i < selectedFiles.length; i++) {
      formData.append('files', selectedFiles[i]);
    }

    try {
      await api.post('/admin/song/upload', formData, {
        headers: { 'Content-Type': 'multipart/form-data' }
      });
      setSelectedFiles([]);
      setUploadCategoryId('');
      setUploadImageUrl('');
      onDataChange();
      await loadExisting(uploadCategoryId);
      alert('Files uploaded successfully!');
    } catch (err) {
      alert(err.response?.data?.message || 'Upload failed');
    } finally {
      setIsUploading(false);
    }
  };

  return (
    <div className="bulk-page">
      {/* Section 1: Smart Bulk Sync (Auto-Match) */}
      <section style={{ marginBottom: '30px' }}>
        <div className="card" style={{ background: 'linear-gradient(135deg, #f8faff 0%, #ffffff 100%)', border: '1px solid #e2e8f0' }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '10px' }}>
            <h2>🚀 Smart Bulk Sync (Auto-Match Files)</h2>
            <p className="muted">Pair audio and images automatically by filename.</p>
          </div>
          
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: '20px', marginBottom: '20px' }}>
            <div>
              <label>1. Target Category</label>
              <select value={smartCategoryId} onChange={e => setSmartCategoryId(e.target.value)} style={{ width: '100%', padding: '10px' }}>
                <option value="">Select Category</option>
                {categories.map(c => <option key={c.id} value={c.id}>{c.categoryName}</option>)}
              </select>
            </div>
            <div>
              <label>2. Select Audio Files</label>
              <input type="file" multiple accept="audio/*" onChange={e => setSmartAudioFiles(e.target.files)} style={{ width: '100%' }} />
            </div>
            <div>
              <label>3. Select Image Files</label>
              <input type="file" multiple accept="image/*" onChange={e => setSmartImageFiles(e.target.files)} style={{ width: '100%' }} />
            </div>
          </div>

          {matchedPairs.length > 0 && (
            <div className="table-container" style={{ maxHeight: '300px', overflowY: 'auto', border: '1px solid #eee', borderRadius: '8px', marginBottom: '20px' }}>
              <table className="table small">
                <thead>
                  <tr>
                    <th>Audio File</th>
                    <th>Matched Image</th>
                    <th>Final Name</th>
                  </tr>
                </thead>
                <tbody>
                  {matchedPairs.map(p => (
                    <tr key={p.id}>
                      <td>{p.audio.name}</td>
                      <td>{p.image ? <span style={{ color: 'green' }}>✅ {p.image.name}</span> : smartImageFiles.length > 0 ? <span style={{ color: '#dc2626', fontWeight: 600 }}>❌ Image not equal</span> : <span style={{ color: '#64748b' }}>No image</span>}</td>
                      <td><input value={p.name} onChange={e => setMatchedPairs(prev => prev.map(item => item.id === p.id ? { ...item, name: e.target.value } : item))} style={{ width: '100%', padding: '4px' }} /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}

          <button className="primary" onClick={handleSmartUpload} disabled={isUploading} style={{ width: '100%', padding: '15px', fontWeight: '600' }}>
            {isUploading ? 'Syncing...' : `Sync and Upload ${matchedPairs.length} Songs`}
          </button>
        </div>
      </section>

      {/* Section 2: Existing Songs Preview */}
      {(smartCategoryId || uploadCategoryId) && (
        <section style={{ marginTop: '30px' }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '15px' }}>
            <h2>Existing Songs in Selected Category</h2>
            <span className="id-badge">{existingSongs.length} Songs</span>
          </div>
          <div className="table-container card">
            <table className="table">
              <thead>
                <tr>
                  <th>songId</th>
                  <th>audioName</th>
                  <th>audioUrl</th>
                  <th>imageUrl</th>
                  <th>catId</th>
                  <th>Actions</th>
                </tr>
              </thead>
              <tbody>
                {existingSongs.length === 0 ? (
                  <tr><td colSpan="6" className="muted" style={{ textAlign: 'center', padding: '20px' }}>No songs found in this category</td></tr>
                ) : (
                  existingSongs.map(s => (
                    <tr key={s.id}>
                      <td><span className="id-badge">{s.songId || formatEntityId('song', s.id)}</span></td>
                      <td>{s.audioName}</td>
                      <td style={{ fontSize: '0.8rem', opacity: 0.7 }}>{s.audioUrl}</td>
                      <td style={{ fontSize: '0.8rem', opacity: 0.7 }}>{s.imageUrl}</td>
                      <td><span className="id-badge">{s.categoryIdFormatted || formatEntityId('cat', s.categoryId)}</span></td>
                      <td>
                        <div style={{ display: 'flex', gap: '8px' }}>
                          <button className="small" onClick={() => onEditRequest(s)}>Edit</button>
                          <button className="danger small" onClick={async () => {
                            if (window.confirm(`Delete ${s.audioName}?`)) {
                              await api.delete(`/admin/song/${s.id}`);
                              await loadExisting(smartCategoryId || uploadCategoryId);
                              onDataChange();
                            }
                          }}>Delete</button>
                        </div>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </section>
      )}

      {isSearchOpen && (
        <div className="modal-overlay" style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, backgroundColor: 'rgba(0,0,0,0.5)', display: 'flex', justifyContent: 'center', alignItems: 'center', zIndex: 100 }}>
          <div className="card" style={{ width: '500px', maxHeight: '80vh', overflowY: 'auto' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <h3>Search & Select</h3>
              <button onClick={() => setIsSearchOpen(false)}>Close</button>
            </div>
            <input type="text" placeholder="Search library..." value={searchQuery} onChange={e => handleSearch(e.target.value)} style={{ width: '100%', margin: '10px 0' }} />
            <div className="search-results">
              {searchResults.map(s => (
                <div key={s.songId} style={{ display: 'flex', justifyContent: 'space-between', padding: '10px', borderBottom: '1px solid #eee' }}>
                  <span>{s.audioName}</span>
                  <button type="button" onClick={() => useSong(s)}>Pick</button>
                </div>
              ))}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function MenuManager({ onDataChange }) {
  const [items, setItems] = useState([]);
  const [menuTypeFilter, setMenuTypeFilter] = useState('top');
  const [form, setForm] = useState({
    menuType: 'top',
    menuName: '',
    menuStatusId: 1,
    menuStatus: 'Active',
    menuActiveIcon: '',
    menuInActiveIcon: '',
    sortOrder: 1
  });
  const [editingId, setEditingId] = useState(null);

  const load = async () => {
    const { data } = await api.get(`/admin/menu?menuType=${menuTypeFilter}`);
    setItems(data);
  };

  useEffect(() => {
    load();
    setEditingId(null);
    setForm((prev) => ({ ...prev, menuType: menuTypeFilter }));
  }, [menuTypeFilter]);

  const submit = async (e) => {
    e.preventDefault();
    const payload = {
      ...form,
      menuStatusId: Number(form.menuStatusId),
      sortOrder: Number(form.sortOrder),
      menuType: menuTypeFilter
    };

    if (editingId) {
      await api.put(`/admin/menu/${editingId}`, payload);
    } else {
      await api.post('/admin/menu', payload);
    }

    setForm({
      menuType: menuTypeFilter,
      menuName: '',
      menuStatusId: 1,
      menuStatus: 'Active',
      menuActiveIcon: '',
      menuInActiveIcon: '',
      sortOrder: 1
    });
    setEditingId(null);
    await load();
    onDataChange();
  };

  const remove = async (id) => {
    await api.delete(`/admin/menu/${id}`);
    await load();
    onDataChange();
  };

  return (
    <div>
      <h2>Menu Management</h2>
      <div className="toolbar" style={{ margin: '20px 0' }}>
        <label>Menu type:</label>
        <select value={menuTypeFilter} onChange={(e) => setMenuTypeFilter(e.target.value)}>
          <option value="top">Top Menu</option>
          <option value="bottom">Bottom Menu</option>
        </select>
      </div>
      <EntityPage
        title={null}
        form={form}
        setForm={setForm}
        editingId={editingId}
        setEditingId={setEditingId}
        onSubmit={submit}
        items={items}
        onEdit={(item) => {
          setEditingId(item.id);
          setForm({
            menuType: item.menuType,
            menuName: item.menuName,
            menuStatusId: item.menuStatusId,
            menuStatus: item.menuStatus,
            menuActiveIcon: item.menuActiveIcon,
            menuInActiveIcon: item.menuInActiveIcon,
            sortOrder: item.sortOrder
          });
        }}
        onDelete={remove}
        fields={[
          { key: 'menuName', label: 'Menu Name' },
          { key: 'menuStatusId', label: 'Status ID', type: 'number' },
          { key: 'menuStatus', label: 'Status' },
          { key: 'menuActiveIcon', label: 'Active Icon URL' },
          { key: 'menuInActiveIcon', label: 'Inactive Icon URL' },
          { key: 'sortOrder', label: 'Sort Order', type: 'number' }
        ]}
        columns={['id', 'menuType', 'menuName', 'menuStatusId', 'menuStatus', 'sortOrder']}
      />
    </div>
  );
}

function EntityPage({
  title,
  form,
  setForm,
  editingId,
  setEditingId,
  onSubmit,
  items,
  onEdit,
  onDelete,
  fields,
  columns,
  rowTransform,
  customActions
}) {
  const titleText = useMemo(() => (editingId ? 'Update' : 'Add'), [editingId]);
  const isIdColumn = (columnName) => columnName.endsWith('Id') || columnName.endsWith('Formatted');

  const handleFileChange = async (key, file) => {
    if (!file) return;
    const formData = new FormData();
    formData.append('file', file);
    try {
      const { data } = await api.post('/admin/upload', formData);
      setForm(p => ({ ...p, [key]: data.url }));
    } catch (e) {
      alert('Upload failed');
    }
  };

  return (
    <div>
      {title && <h2>{title}</h2>}
      <form className="card form inline" onSubmit={onSubmit}>
        {fields.map((field) => (
          <div key={field.key}>
            <label>{field.label}</label>
            {field.type === 'select' ? (
              <select
                value={form[field.key]}
                onChange={(e) => setForm((p) => ({ ...p, [field.key]: e.target.value }))}
                required
              >
                <option value="">Select</option>
                {field.options.map((option) => (
                  <option key={option.value} value={option.value}>
                    {option.label}
                  </option>
                ))}
              </select>
            ) : (
              <div style={{ display: 'flex', gap: '5px' }}>
                <input
                  type={field.type || 'text'}
                  value={form[field.key]}
                  onChange={(e) => setForm((p) => ({ ...p, [field.key]: e.target.value }))}
                  required={field.required !== false}
                  style={{ flex: 1 }}
                />
                {field.allowUpload && (
                  <>
                    <input
                      type="file"
                      id={`file-${field.key}`}
                      style={{ display: 'none' }}
                      accept="image/*"
                      onChange={(e) => handleFileChange(field.key, e.target.files[0])}
                    />
                    <button 
                      type="button" 
                      className="small" 
                      onClick={() => document.getElementById(`file-${field.key}`).click()}
                      title="Upload Image"
                    >
                      📁
                    </button>
                  </>
                )}
              </div>
            )}
          </div>
        ))}
        <div className="actions">
          <button type="submit">{titleText}</button>
          {editingId && (
            <button
              type="button"
              onClick={() => {
                setEditingId(null);
                const reset = {};
                fields.forEach((f) => {
                  reset[f.key] = f.type === 'number' ? 1 : '';
                });
                setForm((p) => ({ ...p, ...reset }));
              }}
            >
              Cancel
            </button>
          )}
        </div>
      </form>
      <div className="table-container">
        <table className="table">
          <thead>
            <tr>
              {columns.map((col) => (
                <th key={col}>{col}</th>
              ))}
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {items.map((item, index) => {
              const row = rowTransform ? rowTransform(item, index) : item;
              return (
              <tr key={item.id}>
                {columns.map((col) => (
                  <td key={col}>
                    {isIdColumn(col) ? <span className="id-badge">{row[col]}</span> : row[col]}
                  </td>
                ))}
                <td>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    {customActions && customActions.map((action, i) => (
                      <button key={i} className={action.className || ''} style={action.style || {}} onClick={() => action.onClick(item)}>
                        {action.label}
                      </button>
                    ))}
                    <button onClick={() => onEdit(item)}>Edit</button>
                    <button className="danger" onClick={() => onDelete(item.id)}>Delete</button>
                  </div>
                </td>
              </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function Users({ onDataChange }) {
  const [items, setItems] = useState([]);
  const [statusMsg, setStatusMsg] = useState('');
  const [userFilter, setUserFilter] = useState('all'); // 'all' | 'active' | 'free' | 'expired'
  const [userSearch, setUserSearch] = useState('');

  const load = async () => {
    const { data } = await api.get('/admin/users');
    setItems(data);
  };

  useEffect(() => {
    load();
  }, []);

  const remove = async (id) => {
    if (window.confirm('Are you sure you want to delete this user?')) {
      await api.delete(`/admin/user/${id}`);
      await load();
      onDataChange();
    }
  };

  const handleSubAction = async (userId, action, billingCycle = 'monthly') => {
    try {
      const res = await api.post(`/admin/monetization/users/${userId}/subscription`, {
        action,
        billingCycle
      });
      setStatusMsg(res.data?.message || 'Subscription updated!');
      setTimeout(() => setStatusMsg(''), 4000);
      await load();
      if (onDataChange) onDataChange();
    } catch (err) {
      alert(err.response?.data?.message || 'Failed to update subscription');
    }
  };

  const activeSubscribersCount = items.filter((u) => (u.effectiveSubscriptionStatus || u.subscription_status || 'free') === 'active').length;
  const expiredSubscribersCount = items.filter((u) => ['expired', 'cancelled'].includes(u.effectiveSubscriptionStatus || u.subscription_status || 'free')).length;
  const freeUsersCount = items.filter((u) => (u.effectiveSubscriptionStatus || u.subscription_status || 'free') === 'free').length;

  const filteredItems = items.filter((u) => {
    const status = u.effectiveSubscriptionStatus || u.subscription_status || 'free';
    if (userFilter === 'active' && status !== 'active') return false;
    if (userFilter === 'free' && status !== 'free') return false;
    if (userFilter === 'expired' && status !== 'expired' && status !== 'cancelled') return false;

    if (userSearch.trim()) {
      const q = userSearch.trim().toLowerCase();
      const name = (u.userName || '').toLowerCase();
      const email = (u.userEmail || '').toLowerCase();
      const mobile = (u.userMobile || '').toLowerCase();
      const idStr = String(u.id || '');
      return name.includes(q) || email.includes(q) || mobile.includes(q) || idStr.includes(q);
    }
    return true;
  });

  return (
    <div>
      <h2>User & Subscription Management</h2>
      {statusMsg && (
        <div style={{ background: '#ecfdf5', border: '1px solid #10b981', color: '#065f46', padding: '12px 16px', borderRadius: '10px', marginBottom: '14px', fontWeight: 700 }}>
          ✅ {statusMsg}
        </div>
      )}
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '12px', marginBottom: '16px' }}>
        <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
          {[
            { id: 'all', label: `All Users (${items.length})` },
            { id: 'active', label: `Premium Active (${activeSubscribersCount})` },
            { id: 'free', label: `Free Users (${freeUsersCount})` },
            { id: 'expired', label: `Expired / Cancelled (${expiredSubscribersCount})` }
          ].map((f) => (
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
          onChange={(e) => setUserSearch(e.target.value)}
          style={{
            padding: '9px 14px',
            borderRadius: '10px',
            border: '1px solid #cbd5e1',
            minWidth: '280px',
            fontSize: '13px'
          }}
        />
      </div>
      <table className="table">
        <thead>
          <tr>
            <th>User ID</th>
            <th>User Details</th>
            <th>Subscription Status</th>
            <th>Active Package & Amount</th>
            <th>Expiry Date</th>
            <th>Current Mode</th>
            <th>Automatic Activation Source</th>
            <th>Actions</th>
          </tr>
        </thead>
        <tbody>
          {filteredItems.map((user) => {
            const status = user.effectiveSubscriptionStatus || user.subscription_status || 'free';
            const isActive = status === 'active';
            const isExpired = status === 'expired' || status === 'cancelled';
            const isUserTrial = Boolean(user.isFreeTrial);
            const trialDaysLeft = user.freeTrialDaysRemaining || 90;
            const cycle = String(user.latestBillingCycle || '').toLowerCase();
            const packageLabel = cycle === 'yearly'
              ? 'Yearly Package (Premium Yearly)'
              : (cycle === 'monthly' ? 'Monthly Package (Premium Monthly)' : (user.latestPlanName || '—'));
            const amountLabel = user.latestFormattedAmount
              ? `${user.latestFormattedAmount} (${user.latestCurrency || 'GBP'})`
              : '—';

            return (
              <tr key={user.id}>
                <td style={{ fontWeight: 700, color: '#475569' }}>#{user.id}</td>
                <td>
                  <div style={{ fontWeight: 700, color: '#0f172a' }}>{user.userName || 'Unnamed User'}</div>
                  <div style={{ fontSize: '12px', color: '#64748b' }}>
                    {user.userEmail || user.userMobile || 'No contact info'}
                  </div>
                </td>
                <td>
                  <span style={{
                    padding: '4px 10px',
                    borderRadius: '999px',
                    fontSize: '11px',
                    fontWeight: 800,
                    textTransform: 'uppercase',
                    background: isActive ? '#d1fae5' : isExpired ? '#fef3c7' : '#f1f5f9',
                    color: isActive ? '#065f46' : isExpired ? '#92400e' : '#475569'
                  }}>
                    {isActive ? 'ACTIVE SUBSCRIBER' : isExpired ? `${status}` : 'FREE USER'}
                  </span>
                </td>
                <td>
                  {isUserTrial ? (
                    <div>
                      <div style={{ fontWeight: 800, color: '#0f172a', fontSize: '12.5px' }}>
                        Free User • Expires in {trialDaysLeft} Days
                      </div>
                      <div style={{ fontWeight: 700, color: '#2563eb', fontSize: '12px', marginTop: '2px' }}>
                        90-Day Login Free Trial (£0)
                      </div>
                    </div>
                  ) : (isActive || isExpired) && user.latestPlanName ? (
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
                <td style={{ color: '#475569', fontSize: '12px' }}>
                  {user.subscription_expiry_date
                    ? new Date(user.subscription_expiry_date).toLocaleString()
                    : '—'}
                </td>
                <td>
                  <span style={{
                    display: 'inline-block',
                    padding: '4px 10px',
                    borderRadius: '6px',
                    background: isUserTrial ? '#ede9fe' : isActive ? '#d1fae5' : '#fee2e2',
                    color: isUserTrial ? '#6d28d9' : isActive ? '#065f46' : '#b91c1c',
                    fontWeight: 800,
                    fontSize: '11.5px'
                  }}>
                    {user.currentUserMode || (isActive ? 'Sub Mode (Active)' : 'Sub Mode')}
                  </span>
                </td>
                <td>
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
                      {`Auto-Enabled via Stripe (${user.latestPlanName || 'Premium'})`}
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
                <td>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '8px', flexWrap: 'nowrap' }}>
                    <button className="danger" onClick={() => remove(user.id)}>Delete</button>
                    {isActive && (
                      <button
                        type="button"
                        onClick={() => handleSubAction(user.id, 'expire')}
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
                    )}
                  </div>
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}

function LyricsManager() {
  const [songs, setSongs] = useState([]);
  const [selectedSong, setSelectedSong] = useState(null);
  const [lyrics, setLyrics] = useState('');
  const [search, setSearch] = useState('');
  const [saving, setSaving] = useState(false);
  const [saved, setSaved] = useState(false);
  const [loading, setLoading] = useState(false);

  // Load all songs
  const loadSongs = async () => {
    setLoading(true);
    try {
      const { data } = await api.get('/admin/songs');
      setSongs(data || []);
    } catch (err) {
      alert('Failed to load songs');
    }
    setLoading(false);
  };

  useEffect(() => { loadSongs(); }, []);

  const filteredSongs = songs.filter(s =>
    s.audioName?.toLowerCase().includes(search.toLowerCase())
  );

  const selectSong = (song) => {
    setSelectedSong(song);
    setLyrics(song.lyrics || '');
    setSaved(false);
  };

  const saveLyrics = async () => {
    if (!selectedSong) return;
    setSaving(true);
    setSaved(false);
    try {
      await api.put(`/admin/song/${selectedSong.id}/lyrics`, { lyrics });
      setSaved(true);
      // Update local list
      setSongs(prev => prev.map(s => s.id === selectedSong.id ? { ...s, lyrics } : s));
      setSelectedSong(prev => ({ ...prev, lyrics }));
      setTimeout(() => setSaved(false), 3000);
    } catch (err) {
      alert('Failed to save lyrics');
    }
    setSaving(false);
  };

  const clearLyrics = async () => {
    if (!selectedSong || !window.confirm('Remove lyrics for this song?')) return;
    await api.put(`/admin/song/${selectedSong.id}/lyrics`, { lyrics: '' });
    setLyrics('');
    setSongs(prev => prev.map(s => s.id === selectedSong.id ? { ...s, lyrics: null } : s));
    setSelectedSong(prev => ({ ...prev, lyrics: null }));
  };

  const lineCount = lyrics.trim().split('\n').filter(l => l.trim()).length;

  return (
    <div style={{ display: 'flex', gap: '24px', height: 'calc(100vh - 140px)' }}>

      {/* Left Panel: Song List */}
      <div style={{ width: '320px', flexShrink: 0, display: 'flex', flexDirection: 'column', gap: '12px' }}>
        <h2 style={{ margin: 0 }}>🎤 Lyrics Manager</h2>
        <input
          placeholder="🔍 Search songs..."
          value={search}
          onChange={e => setSearch(e.target.value)}
          style={{ padding: '8px 12px', borderRadius: '8px', border: '1px solid #333', background: '#1a1a2e', color: '#fff', fontSize: '14px' }}
        />
        <div style={{ overflowY: 'auto', flex: 1, display: 'flex', flexDirection: 'column', gap: '6px' }}>
          {loading && <p className="muted">Loading songs...</p>}
          {filteredSongs.map(song => (
            <div
              key={song.id}
              onClick={() => selectSong(song)}
              style={{
                padding: '10px 14px',
                borderRadius: '8px',
                cursor: 'pointer',
                background: selectedSong?.id === song.id ? '#2d1b69' : '#1a1a2e',
                border: selectedSong?.id === song.id ? '1px solid #7c3aed' : '1px solid #2a2a4a',
                display: 'flex',
                alignItems: 'center',
                gap: '10px',
                transition: 'all 0.15s'
              }}
            >
              {song.imageUrl && (
                <img src={song.imageUrl} alt="" style={{ width: 36, height: 36, borderRadius: 6, objectFit: 'cover', flexShrink: 0 }} />
              )}
              <div style={{ flex: 1, minWidth: 0 }}>
                <div style={{ fontWeight: 600, fontSize: '13px', color: '#fff', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                  {song.audioName}
                </div>
                <div style={{ fontSize: '11px', color: song.lyrics ? '#a78bfa' : '#666', marginTop: 2 }}>
                  {song.lyrics ? '✓ Has lyrics' : 'No lyrics yet'}
                </div>
              </div>
            </div>
          ))}
          {!loading && filteredSongs.length === 0 && (
            <p className="muted">No songs found</p>
          )}
        </div>
      </div>

      {/* Right Panel: Lyrics Editor */}
      <div style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: '12px' }}>
        {!selectedSong ? (
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', flex: 1, flexDirection: 'column', gap: '12px', opacity: 0.4 }}>
            <span style={{ fontSize: '48px' }}>🎵</span>
            <p>Select a song from the left to edit its lyrics</p>
          </div>
        ) : (
          <>
            {/* Song Header */}
            <div style={{ display: 'flex', alignItems: 'center', gap: '14px', padding: '14px 16px', background: '#1a1a2e', borderRadius: '10px', border: '1px solid #2a2a4a' }}>
              {selectedSong.imageUrl && (
                <img src={selectedSong.imageUrl} alt="" style={{ width: 52, height: 52, borderRadius: 8, objectFit: 'cover' }} />
              )}
              <div>
                <div style={{ fontWeight: 700, fontSize: '16px', color: '#fff' }}>{selectedSong.audioName}</div>
                <div style={{ fontSize: '12px', color: '#888', marginTop: 4 }}>
                  ID: {formatEntityId('song', selectedSong.id)} &nbsp;·&nbsp; {lineCount} lines
                </div>
              </div>
              <div style={{ marginLeft: 'auto', display: 'flex', gap: '8px' }}>
                {selectedSong.lyrics && (
                  <button onClick={clearLyrics} style={{ background: 'transparent', border: '1px solid #ef4444', color: '#ef4444', borderRadius: 6, padding: '6px 12px', cursor: 'pointer', fontSize: '13px' }}>
                    🗑 Clear
                  </button>
                )}
                <button
                  onClick={saveLyrics}
                  disabled={saving}
                  style={{ background: saved ? '#16a34a' : '#7c3aed', border: 'none', color: '#fff', borderRadius: 6, padding: '6px 20px', cursor: 'pointer', fontWeight: 600, fontSize: '13px', transition: 'background 0.2s' }}
                >
                  {saving ? 'Saving...' : saved ? '✓ Saved!' : '💾 Save Lyrics'}
                </button>
              </div>
            </div>

            {/* Instructions */}
            <div style={{ padding: '10px 14px', background: '#0d1117', borderRadius: '8px', border: '1px solid #1e3a5f', fontSize: '12px', color: '#6b9ac7' }}>
              💡 Enter each lyric line on a new line. The app will auto-highlight each line as the song plays.
              Use blank lines to add spacing between verses.
            </div>

            {/* Lyrics Textarea */}
            <textarea
              value={lyrics}
              onChange={e => { setLyrics(e.target.value); setSaved(false); }}
              placeholder={"Enter lyrics here...\n\nExample:\nIdhazhin oru oram sirithaai anbae\nNijamaai ithu pothum sirippaai anbae\n\nSollu nee i love you\nNee thaan en kurinji poo"}
              style={{
                flex: 1,
                padding: '16px',
                borderRadius: '10px',
                border: '1px solid #2a2a4a',
                background: '#0d1117',
                color: '#e2e8f0',
                fontSize: '15px',
                lineHeight: '1.8',
                fontFamily: 'monospace',
                resize: 'none',
                outline: 'none'
              }}
              onFocus={e => e.target.style.borderColor = '#7c3aed'}
              onBlur={e => e.target.style.borderColor = '#2a2a4a'}
            />

            {/* Live Preview */}
            {lyrics.trim() && (
              <div style={{ maxHeight: '160px', overflowY: 'auto', padding: '12px 16px', background: '#0d1117', borderRadius: '8px', border: '1px solid #2a2a4a' }}>
                <div style={{ fontSize: '11px', color: '#666', marginBottom: '8px', fontWeight: 600, letterSpacing: '1px' }}>PREVIEW (as seen in app)</div>
                {lyrics.split('\n').map((line, i) => (
                  <div key={i} style={{
                    fontSize: i === 2 ? '15px' : '13px',
                    color: i === 2 ? '#a78bfa' : line.trim() ? '#888' : 'transparent',
                    fontWeight: i === 2 ? 700 : 400,
                    lineHeight: '1.8',
                    marginBottom: line.trim() ? 0 : '4px'
                  }}>
                    {line || '\u00a0'}
                  </div>
                ))}
              </div>
            )}
          </>
        )}
      </div>
    </div>
  );
}

function AdsManager() {
  const [googleAdsEnabled, setGoogleAdsEnabled] = useState(true);
  const [isLoadingSettings, setIsLoadingSettings] = useState(false);
  const [isSavingSettings, setIsSavingSettings] = useState(false);
  const [settingSuccessMsg, setSettingSuccessMsg] = useState('');
  const [ads, setAds] = useState([]);
  const [form, setForm] = useState({ adTitle: '', adType: 'audio', redirectUrl: '', mediaFile: null, imageFile: null });
  const [isUploading, setIsUploading] = useState(false);

  const loadAds = async () => {
    try {
      const { data } = await api.get('/ad/admin');
      setAds(data);
    } catch (err) {
      console.error(err);
    }
  };

  const loadSettings = async () => {
    try {
      setIsLoadingSettings(true);
      const { data } = await api.get('/ad/admin/settings');
      if (data && typeof data.googleAdsEnabled === 'boolean') {
        setGoogleAdsEnabled(data.googleAdsEnabled);
      }
    } catch (err) {
      console.error('Failed to load ad settings', err);
    } finally {
      setIsLoadingSettings(false);
    }
  };

  const handleToggleGoogleAds = async (newValue) => {
    setIsSavingSettings(true);
    setSettingSuccessMsg('');
    try {
      const { data } = await api.put('/ad/admin/settings', { googleAdsEnabled: newValue });
      setGoogleAdsEnabled(data.googleAdsEnabled);
      setSettingSuccessMsg(data.googleAdsEnabled ? 'Google Ads enabled successfully!' : 'Google Ads disabled successfully!');
      setTimeout(() => setSettingSuccessMsg(''), 4000);
    } catch (err) {
      alert(err.response?.data?.message || 'Failed to update Google Ads setting');
    } finally {
      setIsSavingSettings(false);
    }
  };

  useEffect(() => {
    loadAds();
    loadSettings();
  }, []);

  const handleSubmit = async (e) => {
    e.preventDefault();
    if (!form.mediaFile) return alert('Please select a media file (Audio/Video).');

    setIsUploading(true);
    const formData = new FormData();
    formData.append('adTitle', form.adTitle);
    formData.append('adType', form.adType);
    if (form.redirectUrl) formData.append('redirectUrl', form.redirectUrl);
    formData.append('media', form.mediaFile);
    if (form.imageFile) formData.append('image', form.imageFile);

    try {
      await api.post('/ad/admin', formData, { headers: { 'Content-Type': 'multipart/form-data' } });
      setForm({ adTitle: '', adType: 'audio', redirectUrl: '', mediaFile: null, imageFile: null });
      await loadAds();
      alert('Ad uploaded successfully!');
    } catch (err) {
      alert(err.response?.data?.message || 'Error uploading ad');
    }
    setIsUploading(false);
  };

  const deleteAd = async (id) => {
    if (!window.confirm('Delete this ad?')) return;
    await api.delete(`/ad/admin/${id}`);
    await loadAds();
  };

  return (
    <div>
      <h2>Advertisements</h2>
      <div className="card form">
        <form onSubmit={handleSubmit} className="inline">
          <div>
            <label>Ad Title</label>
            <input type="text" value={form.adTitle} onChange={(e) => setForm(p => ({...p, adTitle: e.target.value}))} required />
          </div>
          <div>
            <label>Ad Type</label>
            <select value={form.adType} onChange={(e) => setForm(p => ({...p, adType: e.target.value}))}>
              <option value="audio">Audio Ad (MP3)</option>
              <option value="video">Video Ad (MP4)</option>
            </select>
          </div>
          <div>
            <label>Redirect URL (Optional)</label>
            <input type="text" value={form.redirectUrl} onChange={(e) => setForm(p => ({...p, redirectUrl: e.target.value}))} />
          </div>
          <div>
            <label>{form.adType === 'video' ? 'Video File' : 'Audio File'}</label>
            <input type="file" accept={form.adType === 'video' ? "video/*" : "audio/*"} onChange={(e) => setForm(p => ({...p, mediaFile: e.target.files[0]}))} required />
          </div>
          {form.adType === 'audio' && (
            <div>
              <label>Cover Image (Optional)</label>
              <input type="file" accept="image/*" onChange={(e) => setForm(p => ({...p, imageFile: e.target.files[0]}))} />
            </div>
          )}
          <div className="actions" style={{ alignItems: 'flex-end', display: 'flex' }}>
            <button type="submit" disabled={isUploading}>{isUploading ? 'Uploading...' : 'Upload Ad'}</button>
          </div>
        </form>
      </div>

      <div className="table-container" style={{ marginTop: '20px' }}>
        <table className="table">
          <thead>
            <tr>
              <th>ID</th>
              <th>Preview</th>
              <th>Title</th>
              <th>Type</th>
              <th>Media Link</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {ads.map(ad => (
              <tr key={ad.id}>
                <td><span className="id-badge">ad_{String(ad.id).padStart(3, '0')}</span></td>
                <td>
                  {ad.imageUrl ? (
                    <img src={ad.imageUrl} alt="Ad" style={{width: 50, height: 50, objectFit: 'cover', borderRadius: 4}} />
                  ) : ad.adType === 'video' ? (
                    <div style={{width: 50, height: 50, background: '#222', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: 10, borderRadius: 4}}>VIDEO</div>
                  ) : (
                    <div style={{width: 50, height: 50, background: '#222', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: 10, borderRadius: 4}}>AUDIO</div>
                  )}
                </td>
                <td>{ad.adTitle}</td>
                <td><span className="id-badge" style={{background: ad.adType === 'video' ? '#e11d48' : '#7c3aed'}}>{ad.adType.toUpperCase()}</span></td>
                <td>
                  <a href={ad.mediaUrl} target="_blank" rel="noreferrer" style={{color: '#a78bfa'}}>View Media</a>
                </td>
                <td>
                  <button className="btn-danger" onClick={() => deleteAd(ad.id)}>Delete</button>
                </td>
              </tr>
            ))}
            {ads.length === 0 && (
              <tr><td colSpan="6" style={{textAlign: 'center', padding: '20px'}}>No advertisements found</td></tr>
            )}
          </tbody>
        </table>
      </div>

      {/* Google Mobile Ads (AdMob) Configuration Card */}
      <div className="card" style={{ marginTop: '24px', padding: '24px', background: '#fff', borderRadius: '12px', boxShadow: '0 1px 3px 0 rgb(0 0 0 / 0.1)', border: '1px solid #e2e8f0' }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: '16px' }}>
          <div style={{ maxWidth: '650px' }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: '12px', marginBottom: '8px' }}>
              <div style={{
                width: '38px',
                height: '38px',
                borderRadius: '8px',
                backgroundColor: googleAdsEnabled ? '#ecfdf5' : '#fef2f2',
                color: googleAdsEnabled ? '#059669' : '#dc2626',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                fontSize: '20px'
              }}>
                📢
              </div>
              <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 600, color: '#1e293b' }}>
                Google Mobile Ads (AdMob)
              </h3>
              <span style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: '6px',
                padding: '4px 12px',
                borderRadius: '9999px',
                fontSize: '12px',
                fontWeight: 600,
                backgroundColor: googleAdsEnabled ? '#dcfce7' : '#fee2e2',
                color: googleAdsEnabled ? '#15803d' : '#b91c1c'
              }}>
                <span style={{
                  width: '8px',
                  height: '8px',
                  borderRadius: '50%',
                  backgroundColor: googleAdsEnabled ? '#22c55e' : '#ef4444'
                }} />
                {googleAdsEnabled ? 'ENABLED' : 'DISABLED'}
              </span>
            </div>
            <p style={{ margin: '0 0 8px 0', fontSize: '14px', color: '#64748b', lineHeight: '1.5' }}>
              Enable or disable Google Mobile Ads (Interstitial ads) on the mobile apps. When <strong>Disabled</strong>, the mobile app will completely skip loading and displaying Google Ads.
            </p>
            <p style={{ margin: 0, fontSize: '12px', color: '#94a3b8' }}>
              * Custom uploaded ads in the table above will continue to be controlled independently.
            </p>
          </div>

          <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-end', gap: '8px' }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
              <span style={{ fontSize: '14px', fontWeight: 600, color: googleAdsEnabled ? '#059669' : '#64748b' }}>
                {googleAdsEnabled ? 'Active' : 'Disabled'}
              </span>
              <button
                type="button"
                onClick={() => handleToggleGoogleAds(!googleAdsEnabled)}
                disabled={isSavingSettings || isLoadingSettings}
                style={{
                  position: 'relative',
                  width: '58px',
                  height: '32px',
                  borderRadius: '16px',
                  backgroundColor: googleAdsEnabled ? '#22c55e' : '#cbd5e1',
                  border: 'none',
                  cursor: (isSavingSettings || isLoadingSettings) ? 'not-allowed' : 'pointer',
                  transition: 'background-color 0.2s ease',
                  padding: '3px',
                  display: 'flex',
                  alignItems: 'center',
                  outline: 'none',
                  boxShadow: 'inset 0 1px 3px rgba(0,0,0,0.1)'
                }}
                title={googleAdsEnabled ? "Click to Disable Google Ads" : "Click to Enable Google Ads"}
              >
                <div style={{
                  width: '26px',
                  height: '26px',
                  borderRadius: '50%',
                  backgroundColor: '#ffffff',
                  boxShadow: '0 2px 4px rgba(0,0,0,0.2)',
                  transform: googleAdsEnabled ? 'translateX(26px)' : 'translateX(0px)',
                  transition: 'transform 0.2s ease',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  fontSize: '12px',
                  fontWeight: 700,
                  color: googleAdsEnabled ? '#15803d' : '#64748b'
                }}>
                  {isSavingSettings ? '...' : (googleAdsEnabled ? '✓' : '✕')}
                </div>
              </button>
            </div>

            {settingSuccessMsg && (
              <span style={{ fontSize: '13px', color: '#16a34a', fontWeight: 500 }}>
                ✓ {settingSuccessMsg}
              </span>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}

export default App;

function AppReleaseConfig({ onDataChange }) {
  const [config, setConfig] = useState({
    mode: 'pre_release',
    isPlayStoreMode: false,
    licensedSongIds: [],
    licensedSongs: [],
    totalCatalogSongs: 0
  });
  const [isLoading, setIsLoading] = useState(true);
  const [isSavingMode, setIsSavingMode] = useState(false);
  const [isSavingList, setIsSavingList] = useState(false);
  const [statusMsg, setStatusMsg] = useState('');
  const [errorMsg, setErrorMsg] = useState('');

  // Audio preview state
  const [playingSongId, setPlayingSongId] = useState(null);
  const audioRef = useRef(null);

  // Upload new licensed song state
  const [uploadForm, setUploadForm] = useState({
    audioName: '',
    singerName: '',
    musicDirector: '',
    movieName: 'Aruvi Licensed Originals',
    genre: 'Original',
    releaseYear: String(new Date().getFullYear()),
    audioFile: null,
    imageFile: null
  });
  const [isUploadingSong, setIsUploadingSong] = useState(false);

  // Catalog search & add state
  const [catalogSearch, setCatalogSearch] = useState('');
  const [catalogResults, setCatalogResults] = useState([]);
  const [isSearchingCatalog, setIsSearchingCatalog] = useState(false);

  // Inline edit song metadata state
  const [editingSongId, setEditingSongId] = useState(null);
  const [editSongForm, setEditSongForm] = useState({
    audioName: '',
    singerName: '',
    musicDirector: '',
    genre: '',
    imageUrl: ''
  });

  const showToast = (msg, isError = false) => {
    if (isError) {
      setErrorMsg(msg);
      setStatusMsg('');
    } else {
      setStatusMsg(msg);
      setErrorMsg('');
    }
    setTimeout(() => {
      setStatusMsg('');
      setErrorMsg('');
    }, 4500);
  };

  const loadReleaseConfig = useCallback(async () => {
    setIsLoading(true);
    try {
      const { data } = await api.get('/admin/release-config');
      setConfig({
        mode: data.mode || 'pre_release',
        isPlayStoreMode: Boolean(data.isPlayStoreMode),
        licensedSongIds: data.licensedSongIds || [],
        licensedSongs: data.licensedSongs || [],
        totalCatalogSongs: data.totalCatalogSongs || 0
      });
    } catch (err) {
      console.error('Failed to load release config:', err);
      showToast(err.response?.data?.message || 'Failed to load App Release Configuration', true);
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    loadReleaseConfig();
    return () => {
      if (audioRef.current) {
        audioRef.current.pause();
      }
    };
  }, [loadReleaseConfig]);

  const handleSwitchMode = async (targetMode) => {
    if (targetMode === config.mode || isSavingMode) return;
    setIsSavingMode(true);
    try {
      const { data } = await api.put('/admin/release-config', { mode: targetMode });
      setConfig({
        mode: data.mode,
        isPlayStoreMode: Boolean(data.isPlayStoreMode),
        licensedSongIds: data.licensedSongIds || [],
        licensedSongs: data.licensedSongs || [],
        totalCatalogSongs: data.totalCatalogSongs || config.totalCatalogSongs
      });
      showToast(
        targetMode === 'play_store_release'
          ? `Switched to Play Store Release Mode! Only ${data.licensedSongs?.length || 0} licensed songs are now visible to users.`
          : `Switched to Pre-Release Mode! All ${data.totalCatalogSongs || ''} catalog songs are now visible for testing.`
      );
      if (onDataChange) onDataChange();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to switch release mode', true);
    } finally {
      setIsSavingMode(false);
    }
  };

  const updateLicensedSongIds = async (newIds, successMessage = 'Licensed songs list updated!') => {
    setIsSavingList(true);
    try {
      const { data } = await api.put('/admin/release-config', { licensedSongIds: newIds });
      setConfig({
        mode: data.mode,
        isPlayStoreMode: Boolean(data.isPlayStoreMode),
        licensedSongIds: data.licensedSongIds || [],
        licensedSongs: data.licensedSongs || [],
        totalCatalogSongs: data.totalCatalogSongs || config.totalCatalogSongs
      });
      showToast(successMessage);
      if (onDataChange) onDataChange();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to update licensed songs', true);
    } finally {
      setIsSavingList(false);
    }
  };

  const handleRemoveLicensedSong = (songId, songName) => {
    const nextIds = config.licensedSongIds.filter(id => id !== songId);
    updateLicensedSongIds(nextIds, `Removed "${songName}" from licensed songs.`);
  };

  const handleMoveLicensedSong = (index, direction) => {
    const nextIds = [...config.licensedSongIds];
    const targetIndex = index + direction;
    if (targetIndex < 0 || targetIndex >= nextIds.length) return;
    const temp = nextIds[index];
    nextIds[index] = nextIds[targetIndex];
    nextIds[targetIndex] = temp;
    updateLicensedSongIds(nextIds, 'Reordered licensed songs.');
  };

  const handleRestoreDefaults = async () => {
    if (!window.confirm('Restore the default 10 licensed songs?')) return;
    setIsSavingList(true);
    try {
      const { data } = await api.post('/admin/release-config/reset-defaults');
      setConfig({
        mode: data.mode,
        isPlayStoreMode: Boolean(data.isPlayStoreMode),
        licensedSongIds: data.licensedSongIds || [],
        licensedSongs: data.licensedSongs || [],
        totalCatalogSongs: data.totalCatalogSongs || config.totalCatalogSongs
      });
      showToast('Restored the default 10 licensed songs!');
      if (onDataChange) onDataChange();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to restore default licensed songs', true);
    } finally {
      setIsSavingList(false);
    }
  };

  const togglePlaySong = (song) => {
    if (!song.audioUrl) return;
    if (playingSongId === song.id) {
      if (audioRef.current) audioRef.current.pause();
      setPlayingSongId(null);
    } else {
      if (audioRef.current) audioRef.current.pause();
      const audio = new Audio(song.audioUrl);
      audioRef.current = audio;
      setPlayingSongId(song.id);
      audio.play().catch(err => {
        console.error('Playback failed:', err);
        showToast('Could not play audio preview', true);
        setPlayingSongId(null);
      });
      audio.onended = () => setPlayingSongId(null);
    }
  };

  const handleUploadLicensedSong = async (e) => {
    e.preventDefault();
    if (!uploadForm.audioFile) {
      showToast('Please select an MP3/audio file to upload', true);
      return;
    }

    setIsUploadingSong(true);
    try {
      const fd = new FormData();
      fd.append('files', uploadForm.audioFile);
      if (uploadForm.imageFile) {
        fd.append('files', uploadForm.imageFile);
      }
      if (uploadForm.audioName.trim()) fd.append('audioName', uploadForm.audioName.trim());
      if (uploadForm.singerName.trim()) fd.append('singerName', uploadForm.singerName.trim());
      if (uploadForm.musicDirector.trim()) fd.append('musicDirector', uploadForm.musicDirector.trim());
      if (uploadForm.movieName.trim()) fd.append('movieName', uploadForm.movieName.trim());
      if (uploadForm.genre.trim()) fd.append('genre', uploadForm.genre.trim());
      if (uploadForm.releaseYear.trim()) fd.append('releaseYear', uploadForm.releaseYear.trim());

      const { data } = await api.post('/admin/release-config/upload-song', fd, {
        headers: { 'Content-Type': 'multipart/form-data' }
      });

      setConfig({
        mode: data.mode,
        isPlayStoreMode: Boolean(data.isPlayStoreMode),
        licensedSongIds: data.licensedSongIds || [],
        licensedSongs: data.licensedSongs || [],
        totalCatalogSongs: data.totalCatalogSongs || config.totalCatalogSongs
      });
      setUploadForm({
        audioName: '',
        singerName: '',
        musicDirector: '',
        movieName: 'Aruvi Licensed Originals',
        genre: 'Original',
        releaseYear: String(new Date().getFullYear()),
        audioFile: null,
        imageFile: null
      });
      showToast(data.message || 'Licensed song uploaded and added!');
      if (onDataChange) onDataChange();
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to upload licensed song', true);
    } finally {
      setIsUploadingSong(false);
    }
  };

  const handleSearchCatalog = async (query) => {
    setCatalogSearch(query);
    if (!query || query.trim().length < 2) {
      setCatalogResults([]);
      return;
    }
    setIsSearchingCatalog(true);
    try {
      const { data } = await api.get('/admin/songs', {
        params: { page: 1, limit: 25, search: query.trim() }
      });
      const items = Array.isArray(data) ? data : (data.items || []);
      setCatalogResults(items);
    } catch (err) {
      console.error('Failed to search catalog:', err);
    } finally {
      setIsSearchingCatalog(false);
    }
  };

  const handleStartEditSong = (song) => {
    setEditingSongId(song.id);
    setEditSongForm({
      audioName: song.audioName || '',
      singerName: song.singerName || '',
      musicDirector: song.musicDirector || '',
      genre: song.genre || '',
      imageUrl: song.imageUrl || ''
    });
  };

  const handleSaveEditSong = async (song) => {
    try {
      await api.put(`/admin/song/${song.id}`, {
        audioName: editSongForm.audioName,
        audioUrl: song.audioUrl,
        imageUrl: editSongForm.imageUrl,
        categoryId: song.categoryId,
        singerName: editSongForm.singerName,
        musicDirector: editSongForm.musicDirector,
        genre: editSongForm.genre,
        movieName: song.movieName,
        actorName: song.actorName,
        releaseYear: song.releaseYear
      });
      setEditingSongId(null);
      await loadReleaseConfig();
      showToast(`Updated metadata for "${editSongForm.audioName}"`);
    } catch (err) {
      showToast(err.response?.data?.message || 'Failed to update song details', true);
    }
  };

  const licensedSet = new Set(config.licensedSongIds);

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '24px', paddingBottom: '40px' }}>
      {/* Header Banner */}
      <div style={{
        background: 'linear-gradient(135deg, #0f172a 0%, #1e1b4b 100%)',
        borderRadius: '20px',
        padding: '28px 32px',
        color: '#fff',
        boxShadow: '0 10px 30px rgba(15, 23, 42, 0.2)',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        flexWrap: 'wrap',
        gap: '20px'
      }}>
        <div>
          <div style={{ display: 'flex', alignItems: 'center', gap: '12px', marginBottom: '8px', flexWrap: 'wrap' }}>
            <span style={{ fontSize: '28px' }}>🛡️</span>
            <h2 style={{ margin: 0, fontSize: '24px', fontWeight: 800, color: '#fff' }}>
              App Release Configuration
            </h2>
            <span style={{
              padding: '5px 14px',
              borderRadius: '999px',
              fontSize: '12px',
              fontWeight: 800,
              background: config.isPlayStoreMode ? '#10b981' : '#6366f1',
              color: '#fff',
              letterSpacing: '0.4px'
            }}>
              {config.isPlayStoreMode ? 'PLAY STORE RELEASE MODE ACTIVE' : 'PRE-RELEASE MODE ACTIVE'}
            </span>
          </div>
          <p style={{ margin: 0, color: '#cbd5e1', fontSize: '14px', maxWidth: '760px', lineHeight: 1.5 }}>
            Switch between <strong>Pre-Release Mode</strong> (all catalog songs for testing) and <strong>Play Store Release Mode</strong> (only your 10 licensed songs) dynamically. Changes apply immediately across all mobile and TV apps without requiring a new APK build.
          </p>
        </div>

        <div style={{
          background: 'rgba(255,255,255,0.08)',
          border: '1px solid rgba(255,255,255,0.15)',
          borderRadius: '14px',
          padding: '14px 20px',
          textAlign: 'right'
        }}>
          <div style={{ fontSize: '11px', textTransform: 'uppercase', letterSpacing: '0.8px', color: '#94a3b8', fontWeight: 700 }}>
            Currently Visible to Users
          </div>
          <div style={{ fontSize: '24px', fontWeight: 800, color: config.isPlayStoreMode ? '#34d399' : '#818cf8', marginTop: '2px' }}>
            {config.isPlayStoreMode
              ? `${config.licensedSongs.length} Licensed Songs`
              : `All ${config.totalCatalogSongs} Songs`}
          </div>
        </div>
      </div>

      {/* Status / Error Toast */}
      {(statusMsg || errorMsg) && (
        <div style={{
          padding: '14px 20px',
          borderRadius: '12px',
          background: errorMsg ? '#fef2f2' : '#ecfdf5',
          border: `1.5px solid ${errorMsg ? '#fca5a5' : '#6ee7b7'}`,
          color: errorMsg ? '#b91c1c' : '#065f46',
          fontWeight: 700,
          fontSize: '14px',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between'
        }}>
          <span>{errorMsg ? `❌ ${errorMsg}` : `✅ ${statusMsg}`}</span>
          <button
            type="button"
            onClick={() => { setStatusMsg(''); setErrorMsg(''); }}
            style={{ background: 'transparent', border: 'none', cursor: 'pointer', fontWeight: 800, color: 'inherit' }}
          >
            ✕
          </button>
        </div>
      )}

      {/* Two Mode Cards */}
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(360px, 1fr))', gap: '20px' }}>
        {/* Option 1: Pre-Release Mode */}
        <div
          onClick={() => handleSwitchMode('pre_release')}
          style={{
            background: '#fff',
            borderRadius: '18px',
            padding: '26px',
            border: !config.isPlayStoreMode ? '3px solid #6366f1' : '1.5px solid #e2e8f0',
            boxShadow: !config.isPlayStoreMode ? '0 12px 30px rgba(99, 102, 241, 0.15)' : '0 2px 10px rgba(0,0,0,0.04)',
            cursor: isSavingMode ? 'wait' : 'pointer',
            transition: 'all 0.2s ease',
            position: 'relative',
            display: 'flex',
            flexDirection: 'column',
            justifyContent: 'space-between'
          }}
        >
          <div>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '14px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
                <div style={{
                  width: '48px',
                  height: '48px',
                  borderRadius: '12px',
                  background: !config.isPlayStoreMode ? '#e0e7ff' : '#f1f5f9',
                  color: !config.isPlayStoreMode ? '#4338ca' : '#64748b',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  fontSize: '24px'
                }}>
                  🧪
                </div>
                <div>
                  <div style={{ fontSize: '12px', fontWeight: 800, color: '#6366f1', textTransform: 'uppercase' }}>
                    Option 1
                  </div>
                  <h3 style={{ margin: 0, fontSize: '19px', fontWeight: 800, color: '#0f172a' }}>
                    Pre-Release Mode
                  </h3>
                </div>
              </div>

              <span style={{
                padding: '6px 14px',
                borderRadius: '999px',
                fontSize: '12px',
                fontWeight: 800,
                background: !config.isPlayStoreMode ? '#dcfce7' : '#f1f5f9',
                color: !config.isPlayStoreMode ? '#15803d' : '#64748b'
              }}>
                {!config.isPlayStoreMode ? '● ACTIVE' : 'INACTIVE'}
              </span>
            </div>

            <p style={{ margin: '0 0 16px', fontSize: '14px', color: '#334155', lineHeight: 1.6 }}>
              Before publishing on the Google Play Store, display <strong>all available songs ({config.totalCatalogSongs} songs)</strong> for testing.
            </p>

            <div style={{ background: '#f8fafc', borderRadius: '12px', padding: '12px 16px', fontSize: '13px', color: '#475569', marginBottom: '20px' }}>
              <div style={{ marginBottom: '6px' }}>✓ Full catalog of {config.totalCatalogSongs} songs & playlists enabled</div>
              <div style={{ marginBottom: '6px' }}>✓ All movie albums, artists, and AI playlists visible</div>
              <div>✓ Applies dynamically without rebuilding APK</div>
            </div>
          </div>

          <button
            type="button"
            disabled={!config.isPlayStoreMode || isSavingMode}
            onClick={(e) => {
              e.stopPropagation();
              handleSwitchMode('pre_release');
            }}
            style={{
              width: '100%',
              padding: '13px',
              borderRadius: '12px',
              border: 'none',
              fontWeight: 800,
              fontSize: '14px',
              cursor: !config.isPlayStoreMode ? 'default' : 'pointer',
              background: !config.isPlayStoreMode ? '#6366f1' : '#f1f5f9',
              color: !config.isPlayStoreMode ? '#fff' : '#0f172a',
              transition: 'all 0.2s'
            }}
          >
            {!config.isPlayStoreMode ? '✓ Pre-Release Mode is Active' : (isSavingMode ? 'Switching...' : 'Switch to Pre-Release Mode')}
          </button>
        </div>

        {/* Option 2: Play Store Release Mode */}
        <div
          onClick={() => handleSwitchMode('play_store_release')}
          style={{
            background: '#fff',
            borderRadius: '18px',
            padding: '26px',
            border: config.isPlayStoreMode ? '3px solid #10b981' : '1.5px solid #e2e8f0',
            boxShadow: config.isPlayStoreMode ? '0 12px 30px rgba(16, 185, 129, 0.18)' : '0 2px 10px rgba(0,0,0,0.04)',
            cursor: isSavingMode ? 'wait' : 'pointer',
            transition: 'all 0.2s ease',
            position: 'relative',
            display: 'flex',
            flexDirection: 'column',
            justifyContent: 'space-between'
          }}
        >
          <div>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '14px' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
                <div style={{
                  width: '48px',
                  height: '48px',
                  borderRadius: '12px',
                  background: config.isPlayStoreMode ? '#d1fae5' : '#f1f5f9',
                  color: config.isPlayStoreMode ? '#059669' : '#64748b',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  fontSize: '24px'
                }}>
                  ▶️
                </div>
                <div>
                  <div style={{ fontSize: '12px', fontWeight: 800, color: '#059669', textTransform: 'uppercase' }}>
                    Option 2
                  </div>
                  <h3 style={{ margin: 0, fontSize: '19px', fontWeight: 800, color: '#0f172a' }}>
                    Play Store Release Mode
                  </h3>
                </div>
              </div>

              <span style={{
                padding: '6px 14px',
                borderRadius: '999px',
                fontSize: '12px',
                fontWeight: 800,
                background: config.isPlayStoreMode ? '#dcfce7' : '#f1f5f9',
                color: config.isPlayStoreMode ? '#15803d' : '#64748b'
              }}>
                {config.isPlayStoreMode ? '● ACTIVE' : 'INACTIVE'}
              </span>
            </div>

            <p style={{ margin: '0 0 16px', fontSize: '14px', color: '#334155', lineHeight: 1.6 }}>
              After publishing on the Google Play Store, display <strong>only the {config.licensedSongs.length || 10} songs for which we have obtained licenses</strong>. Hide all other songs from users.
            </p>

            <div style={{ background: '#f0fdf4', borderRadius: '12px', padding: '12px 16px', fontSize: '13px', color: '#065f46', marginBottom: '20px' }}>
              <div style={{ marginBottom: '6px' }}>✓ Displays strictly the {config.licensedSongs.length} licensed songs configured below</div>
              <div style={{ marginBottom: '6px' }}>✓ Hides all unlicensed songs across Home, Search, Categories & Vibe</div>
              <div>✓ Applies dynamically without rebuilding APK</div>
            </div>
          </div>

          <button
            type="button"
            disabled={config.isPlayStoreMode || isSavingMode}
            onClick={(e) => {
              e.stopPropagation();
              handleSwitchMode('play_store_release');
            }}
            style={{
              width: '100%',
              padding: '13px',
              borderRadius: '12px',
              border: 'none',
              fontWeight: 800,
              fontSize: '14px',
              cursor: config.isPlayStoreMode ? 'default' : 'pointer',
              background: config.isPlayStoreMode ? '#10b981' : '#0f172a',
              color: '#fff',
              transition: 'all 0.2s'
            }}
          >
            {config.isPlayStoreMode ? '✓ Play Store Release Mode is Active' : (isSavingMode ? 'Switching...' : 'Activate Play Store Release Mode')}
          </button>
        </div>
      </div>

      {/* Manage the 10 Licensed Songs Section */}
      <div style={{
        background: '#fff',
        borderRadius: '18px',
        padding: '26px',
        border: '1px solid #e2e8f0',
        boxShadow: '0 4px 16px rgba(0,0,0,0.04)'
      }}>
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: '14px', marginBottom: '20px' }}>
          <div>
            <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
              <h3 style={{ margin: 0, fontSize: '20px', fontWeight: 800, color: '#0f172a' }}>
                🎵 Manage Licensed Songs
              </h3>
              <span style={{
                padding: '4px 12px',
                borderRadius: '999px',
                fontSize: '13px',
                fontWeight: 800,
                background: config.licensedSongs.length === 10 ? '#dcfce7' : '#e0e7ff',
                color: config.licensedSongs.length === 10 ? '#15803d' : '#4338ca'
              }}>
                {config.licensedSongs.length} / 10 Licensed Songs
              </span>
            </div>
            <p style={{ margin: '4px 0 0', fontSize: '13px', color: '#64748b' }}>
              These songs are the only tracks shown to users when <strong>Play Store Release Mode</strong> is active. You can preview, reorder, edit metadata, upload new licensed MP3s, or pick songs from the catalog.
            </p>
          </div>

          <button
            type="button"
            onClick={handleRestoreDefaults}
            disabled={isSavingList}
            style={{
              background: '#f8fafc',
              color: '#334155',
              border: '1px solid #cbd5e1',
              borderRadius: '10px',
              padding: '9px 16px',
              fontSize: '13px',
              fontWeight: 700,
              cursor: 'pointer'
            }}
          >
            🔄 Restore Default 10 Licensed Songs
          </button>
        </div>

        {isLoading ? (
          <div style={{ padding: '40px', textAlign: 'center', color: '#64748b' }}>
            Loading licensed songs...
          </div>
        ) : config.licensedSongs.length === 0 ? (
          <div style={{ padding: '40px', textAlign: 'center', background: '#f8fafc', borderRadius: '12px', color: '#64748b' }}>
            No licensed songs selected. Click <strong>Restore Default 10 Licensed Songs</strong> or add songs below.
          </div>
        ) : (
          <div className="table-container" style={{ border: '1px solid #e2e8f0', borderRadius: '12px', overflow: 'hidden' }}>
            <table className="table" style={{ margin: 0 }}>
              <thead>
                <tr style={{ background: '#f8fafc' }}>
                  <th style={{ width: '50px' }}>#</th>
                  <th style={{ width: '70px' }}>Cover</th>
                  <th>Song Title</th>
                  <th>Artist / Composer</th>
                  <th>Genre</th>
                  <th>Song ID</th>
                  <th>Preview</th>
                  <th style={{ textAlign: 'right' }}>Actions</th>
                </tr>
              </thead>
              <tbody>
                {config.licensedSongs.map((song, idx) => {
                  const isPlaying = playingSongId === song.id;
                  const isEditing = editingSongId === song.id;
                  return (
                    <tr key={song.id} style={{ background: isPlaying ? '#f0fdf4' : '#fff' }}>
                      <td style={{ fontWeight: 800, color: '#64748b' }}>{idx + 1}</td>
                      <td>
                        <img
                          src={song.imageUrl || 'https://via.placeholder.com/50?text=MP3'}
                          alt={song.audioName}
                          style={{ width: '46px', height: '46px', borderRadius: '8px', objectFit: 'cover', border: '1px solid #e2e8f0' }}
                          onError={e => { e.currentTarget.src = 'https://via.placeholder.com/50?text=MP3'; }}
                        />
                      </td>
                      <td>
                        {isEditing ? (
                          <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
                            <input
                              type="text"
                              value={editSongForm.audioName}
                              onChange={e => setEditSongForm(p => ({ ...p, audioName: e.target.value }))}
                              placeholder="Song Title"
                              style={{ padding: '6px 8px', borderRadius: '6px', border: '1px solid #cbd5e1', fontSize: '13px' }}
                            />
                            <input
                              type="text"
                              value={editSongForm.imageUrl}
                              onChange={e => setEditSongForm(p => ({ ...p, imageUrl: e.target.value }))}
                              placeholder="Cover Image URL"
                              style={{ padding: '5px 8px', borderRadius: '6px', border: '1px solid #cbd5e1', fontSize: '11px' }}
                            />
                          </div>
                        ) : (
                          <div>
                            <div style={{ fontWeight: 700, color: '#0f172a', fontSize: '14px' }}>{song.audioName}</div>
                            <div style={{ fontSize: '11px', color: '#64748b' }}>{song.movieName || 'Licensed Original'}</div>
                          </div>
                        )}
                      </td>
                      <td>
                        {isEditing ? (
                          <input
                            type="text"
                            value={editSongForm.singerName}
                            onChange={e => setEditSongForm(p => ({ ...p, singerName: e.target.value, musicDirector: e.target.value }))}
                            placeholder="Artist / Composer"
                            style={{ padding: '6px 8px', borderRadius: '6px', border: '1px solid #cbd5e1', fontSize: '13px', width: '140px' }}
                          />
                        ) : (
                          <span style={{ fontSize: '13px', color: '#334155', fontWeight: 600 }}>
                            {song.singerName || song.musicDirector || 'Licensed Artist'}
                          </span>
                        )}
                      </td>
                      <td>
                        {isEditing ? (
                          <input
                            type="text"
                            value={editSongForm.genre}
                            onChange={e => setEditSongForm(p => ({ ...p, genre: e.target.value }))}
                            placeholder="Genre"
                            style={{ padding: '6px 8px', borderRadius: '6px', border: '1px solid #cbd5e1', fontSize: '13px', width: '100px' }}
                          />
                        ) : (
                          <span className="id-badge" style={{ background: '#ede9fe', color: '#6d28d9' }}>
                            {song.genre || 'Original'}
                          </span>
                        )}
                      </td>
                      <td>
                        <span className="id-badge">{song.songId || formatEntityId('song', song.id)}</span>
                      </td>
                      <td>
                        <button
                          type="button"
                          onClick={() => togglePlaySong(song)}
                          style={{
                            background: isPlaying ? '#10b981' : '#eff6ff',
                            color: isPlaying ? '#fff' : '#1d4ed8',
                            border: 'none',
                            borderRadius: '8px',
                            padding: '6px 12px',
                            fontSize: '12px',
                            fontWeight: 700,
                            cursor: 'pointer'
                          }}
                        >
                          {isPlaying ? '⏸ Pause' : '▶ Play'}
                        </button>
                      </td>
                      <td style={{ textAlign: 'right' }}>
                        <div style={{ display: 'inline-flex', alignItems: 'center', gap: '6px' }}>
                          {isEditing ? (
                            <>
                              <button
                                type="button"
                                onClick={() => handleSaveEditSong(song)}
                                style={{ background: '#10b981', color: '#fff', border: 'none', borderRadius: '6px', padding: '5px 10px', fontSize: '12px', fontWeight: 700, cursor: 'pointer' }}
                              >
                                Save
                              </button>
                              <button
                                type="button"
                                onClick={() => setEditingSongId(null)}
                                style={{ background: '#f1f5f9', color: '#475569', border: 'none', borderRadius: '6px', padding: '5px 10px', fontSize: '12px', fontWeight: 700, cursor: 'pointer' }}
                              >
                                Cancel
                              </button>
                            </>
                          ) : (
                            <>
                              <button
                                type="button"
                                onClick={() => handleMoveLicensedSong(idx, -1)}
                                disabled={idx === 0 || isSavingList}
                                title="Move Up"
                                style={{ padding: '4px 8px', background: '#f8fafc', color: '#334155', border: '1px solid #cbd5e1', borderRadius: '6px', cursor: idx === 0 ? 'not-allowed' : 'pointer', fontSize: '11px' }}
                              >
                                ▲
                              </button>
                              <button
                                type="button"
                                onClick={() => handleMoveLicensedSong(idx, 1)}
                                disabled={idx === config.licensedSongs.length - 1 || isSavingList}
                                title="Move Down"
                                style={{ padding: '4px 8px', background: '#f8fafc', color: '#334155', border: '1px solid #cbd5e1', borderRadius: '6px', cursor: idx === config.licensedSongs.length - 1 ? 'not-allowed' : 'pointer', fontSize: '11px' }}
                              >
                                ▼
                              </button>
                              <button
                                type="button"
                                onClick={() => handleStartEditSong(song)}
                                style={{ padding: '5px 10px', background: '#f1f5f9', color: '#0f172a', border: '1px solid #cbd5e1', borderRadius: '6px', cursor: 'pointer', fontSize: '12px', fontWeight: 600 }}
                              >
                                Edit
                              </button>
                              <button
                                type="button"
                                onClick={() => handleRemoveLicensedSong(song.id, song.audioName)}
                                disabled={isSavingList}
                                style={{ padding: '5px 10px', background: '#fee2e2', color: '#b91c1c', border: '1px solid #fca5a5', borderRadius: '6px', cursor: 'pointer', fontSize: '12px', fontWeight: 700 }}
                              >
                                Remove
                              </button>
                            </>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* Bottom 2 Columns: Upload New Licensed Song + Search & Select from Catalog */}
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(360px, 1fr))', gap: '20px' }}>
        {/* Column 1: Upload New Licensed MP3 */}
        <div style={{
          background: '#fff',
          borderRadius: '18px',
          padding: '24px',
          border: '1px solid #e2e8f0',
          boxShadow: '0 4px 16px rgba(0,0,0,0.04)'
        }}>
          <h3 style={{ margin: '0 0 6px', fontSize: '17px', fontWeight: 800, color: '#0f172a' }}>
            ⬆️ Upload New Licensed Song (MP3)
          </h3>
          <p style={{ margin: '0 0 16px', fontSize: '13px', color: '#64748b' }}>
            Upload a licensed audio file directly and automatically add it to the licensed songs list.
          </p>

          <form onSubmit={handleUploadLicensedSong} style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '12px' }}>
              <div>
                <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', marginBottom: '4px' }}>
                  Song Title
                </label>
                <input
                  type="text"
                  placeholder="Auto-filled from filename if empty"
                  value={uploadForm.audioName}
                  onChange={e => setUploadForm(p => ({ ...p, audioName: e.target.value }))}
                  style={{ width: '100%', padding: '9px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '13px' }}
                />
              </div>
              <div>
                <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', marginBottom: '4px' }}>
                  Artist / Composer
                </label>
                <input
                  type="text"
                  placeholder="e.g. Alex Grohl"
                  value={uploadForm.singerName}
                  onChange={e => setUploadForm(p => ({ ...p, singerName: e.target.value, musicDirector: e.target.value }))}
                  style={{ width: '100%', padding: '9px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '13px' }}
                />
              </div>
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '12px' }}>
              <div>
                <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', marginBottom: '4px' }}>
                  Genre
                </label>
                <input
                  type="text"
                  placeholder="e.g. Cinematic, Upbeat, Rock"
                  value={uploadForm.genre}
                  onChange={e => setUploadForm(p => ({ ...p, genre: e.target.value }))}
                  style={{ width: '100%', padding: '9px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '13px' }}
                />
              </div>
              <div>
                <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', marginBottom: '4px' }}>
                  Album / Collection
                </label>
                <input
                  type="text"
                  value={uploadForm.movieName}
                  onChange={e => setUploadForm(p => ({ ...p, movieName: e.target.value }))}
                  style={{ width: '100%', padding: '9px 12px', borderRadius: '8px', border: '1px solid #cbd5e1', fontSize: '13px' }}
                />
              </div>
            </div>

            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '12px' }}>
              <div>
                <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', marginBottom: '4px' }}>
                  MP3 Audio File *
                </label>
                <input
                  type="file"
                  accept="audio/*"
                  onChange={e => {
                    const file = e.target.files?.[0] || null;
                    setUploadForm(p => ({
                      ...p,
                      audioFile: file,
                      audioName: p.audioName || (file ? file.name.replace(/\.[^/.]+$/, '').replace(/[-_]+/g, ' ') : '')
                    }));
                  }}
                  required
                  style={{ fontSize: '12px', width: '100%' }}
                />
              </div>
              <div>
                <label style={{ display: 'block', fontSize: '12px', fontWeight: 700, color: '#475569', marginBottom: '4px' }}>
                  Cover Image (Optional)
                </label>
                <input
                  type="file"
                  accept="image/*"
                  onChange={e => setUploadForm(p => ({ ...p, imageFile: e.target.files?.[0] || null }))}
                  style={{ fontSize: '12px', width: '100%' }}
                />
              </div>
            </div>

            <button
              type="submit"
              disabled={isUploadingSong}
              style={{
                marginTop: '6px',
                padding: '12px',
                borderRadius: '10px',
                border: 'none',
                background: isUploadingSong ? '#94a3b8' : '#4f46e5',
                color: '#fff',
                fontWeight: 700,
                fontSize: '14px',
                cursor: isUploadingSong ? 'not-allowed' : 'pointer'
              }}
            >
              {isUploadingSong ? 'Uploading & Adding...' : '+ Upload & Add to Licensed Songs'}
            </button>
          </form>
        </div>

        {/* Column 2: Search & Pick Existing Songs from Catalog */}
        <div style={{
          background: '#fff',
          borderRadius: '18px',
          padding: '24px',
          border: '1px solid #e2e8f0',
          boxShadow: '0 4px 16px rgba(0,0,0,0.04)',
          display: 'flex',
          flexDirection: 'column'
        }}>
          <h3 style={{ margin: '0 0 6px', fontSize: '17px', fontWeight: 800, color: '#0f172a' }}>
            🔍 Add / Remove Songs from Catalog
          </h3>
          <p style={{ margin: '0 0 14px', fontSize: '13px', color: '#64748b' }}>
            Search any song in your {config.totalCatalogSongs}-song catalog to include or exclude it from Play Store Release Mode.
          </p>

          <input
            type="text"
            placeholder="Search catalog by song title, artist, movie, or ID..."
            value={catalogSearch}
            onChange={e => handleSearchCatalog(e.target.value)}
            style={{
              width: '100%',
              padding: '10px 14px',
              borderRadius: '10px',
              border: '1.5px solid #cbd5e1',
              fontSize: '13px',
              marginBottom: '12px'
            }}
          />

          <div style={{ flex: 1, maxHeight: '250px', overflowY: 'auto', border: '1px solid #f1f5f9', borderRadius: '10px', padding: '6px' }}>
            {isSearchingCatalog ? (
              <div style={{ padding: '20px', textAlign: 'center', color: '#64748b', fontSize: '13px' }}>
                Searching catalog...
              </div>
            ) : catalogResults.length === 0 ? (
              <div style={{ padding: '20px', textAlign: 'center', color: '#94a3b8', fontSize: '13px' }}>
                {catalogSearch.trim().length < 2
                  ? 'Type at least 2 characters to search songs...'
                  : 'No matching songs found'}
              </div>
            ) : (
              catalogResults.map(song => {
                const isAlreadyLicensed = licensedSet.has(song.id);
                return (
                  <div
                    key={song.id}
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      padding: '8px 10px',
                      borderBottom: '1px solid #f8fafc',
                      gap: '10px'
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: '10px', minWidth: 0 }}>
                      <img
                        src={song.imageUrl || 'https://via.placeholder.com/40?text=MP3'}
                        alt=""
                        style={{ width: '36px', height: '36px', borderRadius: '6px', objectFit: 'cover', flexShrink: 0 }}
                        onError={e => { e.currentTarget.src = 'https://via.placeholder.com/40?text=MP3'; }}
                      />
                      <div style={{ minWidth: 0 }}>
                        <div style={{ fontSize: '13px', fontWeight: 700, color: '#0f172a', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                          {song.audioName}
                        </div>
                        <div style={{ fontSize: '11px', color: '#64748b', whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                          {song.singerName || song.movieName || `song_${song.id}`}
                        </div>
                      </div>
                    </div>

                    <button
                      type="button"
                      disabled={isSavingList}
                      onClick={() => {
                        if (isAlreadyLicensed) {
                          handleRemoveLicensedSong(song.id, song.audioName);
                        } else {
                          updateLicensedSongIds(
                            [...config.licensedSongIds, song.id],
                            `Added "${song.audioName}" to licensed songs.`
                          );
                        }
                      }}
                      style={{
                        padding: '6px 12px',
                        borderRadius: '8px',
                        border: 'none',
                        fontSize: '12px',
                        fontWeight: 700,
                        cursor: 'pointer',
                        flexShrink: 0,
                        background: isAlreadyLicensed ? '#fee2e2' : '#dcfce7',
                        color: isAlreadyLicensed ? '#b91c1c' : '#15803d'
                      }}
                    >
                      {isAlreadyLicensed ? 'Remove' : '+ Add to Licensed'}
                    </button>
                  </div>
                );
              })
            )}
          </div>
        </div>
      </div>
    </div>
  );
}

function AllSongsTab({ onDataChange, contentType }) {
  const PAGE_SIZE = 50;

  const [songs, setSongs] = useState([]);
  const [categories, setCategories] = useState([]);
  const [attributes, setAttributes] = useState([]);
  const [filterOptions, setFilterOptions] = useState({
    actors: [],
    heroines: [],
    singers: [],
    movies: [],
    directors: [],
    years: [],
    genres: []
  });

  const [totalSongs, setTotalSongs] = useState(0);
  const [unfilteredTotal, setUnfilteredTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [hasMore, setHasMore] = useState(false);
  const [isLoading, setIsLoading] = useState(true);
  const [isLoadingMore, setIsLoadingMore] = useState(false);

  const [search, setSearch] = useState('');
  const [debouncedSearch, setDebouncedSearch] = useState('');

  const [filterActorName, setFilterActorName] = useState('');
  const [filterHeroineName, setFilterHeroineName] = useState('');
  const [filterSingerName, setFilterSingerName] = useState('');
  const [filterMovieName, setFilterMovieName] = useState('');
  const [filterMusicDirector, setFilterMusicDirector] = useState('');
  const [filterReleaseYear, setFilterReleaseYear] = useState('');
  const [filterGenre, setFilterGenre] = useState('');
  const [filterCategoryId, setFilterCategoryId] = useState('');

  const [editingSong, setEditingSong] = useState(null);
  const [editingRowId, setEditingRowId] = useState(null);
  const [editFormData, setEditFormData] = useState({});

  const requestIdRef = useRef(0);
  const loadingMoreRef = useRef(false);

  // Debounce search input
  useEffect(() => {
    const timer = setTimeout(() => {
      setDebouncedSearch(search);
    }, 300);
    return () => clearTimeout(timer);
  }, [search]);

  // Load categories and attributes for dropdowns
  useEffect(() => {
    api.get('/admin/categories')
      .then(res => {
        if (Array.isArray(res.data)) {
          setCategories(res.data);
        } else if (res.data?.items) {
          setCategories(res.data.items);
        }
      })
      .catch(console.error);

    api.get('/admin/attributes')
      .then(res => setAttributes(Array.isArray(res.data) ? res.data : []))
      .catch(console.error);
  }, []);

  const hasActiveFilter = Boolean(
    debouncedSearch.trim() ||
    filterActorName ||
    filterHeroineName ||
    filterSingerName ||
    filterMovieName ||
    filterMusicDirector ||
    filterReleaseYear ||
    filterGenre ||
    filterCategoryId
  );

  const clearAllFilters = () => {
    setSearch('');
    setDebouncedSearch('');
    setFilterActorName('');
    setFilterHeroineName('');
    setFilterSingerName('');
    setFilterMovieName('');
    setFilterMusicDirector('');
    setFilterReleaseYear('');
    setFilterGenre('');
    setFilterCategoryId('');
  };

  const loadSongsPage = useCallback(async (targetPage = 1, append = false) => {
    const reqId = ++requestIdRef.current;
    if (append) {
      setIsLoadingMore(true);
      loadingMoreRef.current = true;
    } else {
      setIsLoading(true);
    }

    try {
      const params = {
        page: targetPage,
        limit: PAGE_SIZE,
        contentType: (contentType && contentType !== 'all') ? contentType : undefined,
        search: debouncedSearch.trim() || undefined,
        actorName: filterActorName || undefined,
        heroineName: filterHeroineName || undefined,
        singerName: filterSingerName || undefined,
        movieName: filterMovieName || undefined,
        musicDirector: filterMusicDirector || undefined,
        releaseYear: filterReleaseYear || undefined,
        genre: filterGenre || undefined,
        categoryId: filterCategoryId || undefined
      };

      if (targetPage === 1) {
        params.includeFilters = 'true';
      }

      const { data } = await api.get('/admin/songs', { params });
      if (reqId !== requestIdRef.current) return;

      if (Array.isArray(data)) {
        setSongs(data);
        setTotalSongs(data.length);
        setUnfilteredTotal(data.length);
        setPage(1);
        setHasMore(false);
      } else if (data && Array.isArray(data.items)) {
        setSongs(prev => {
          if (!append) return data.items;
          const existingIds = new Set(prev.map(s => s.id));
          const newItems = data.items.filter(s => !existingIds.has(s.id));
          return [...prev, ...newItems];
        });
        setTotalSongs(data.total ?? data.items.length);
        setUnfilteredTotal(data.unfilteredTotal ?? data.total ?? data.items.length);
        setPage(data.page || targetPage);
        setHasMore(Boolean(data.hasMore));

        if (data.filterOptions) {
          setFilterOptions(data.filterOptions);
        }
      }
    } catch (err) {
      console.error('Failed to load songs:', err);
    } finally {
      if (reqId === requestIdRef.current) {
        setIsLoading(false);
      }
      setIsLoadingMore(false);
      loadingMoreRef.current = false;
    }
  }, [
    contentType,
    debouncedSearch,
    filterActorName,
    filterHeroineName,
    filterSingerName,
    filterMovieName,
    filterMusicDirector,
    filterReleaseYear,
    filterGenre,
    filterCategoryId
  ]);

  useEffect(() => {
    loadSongsPage(1, false);
  }, [loadSongsPage]);

  const handleLoadMoreSongs = useCallback(() => {
    if (isLoading || isLoadingMore || loadingMoreRef.current || !hasMore) return;
    loadSongsPage(page + 1, true);
  }, [isLoading, isLoadingMore, hasMore, page, loadSongsPage]);

  const startEditingRow = (song) => {
    setEditingRowId(song.id);
    setEditFormData({ ...song });
  };

  const saveEditedRow = async (songId) => {
    try {
      await api.put(`/admin/song/${songId}`, editFormData);
      setSongs(prev => prev.map(s => s.id === songId ? { ...s, ...editFormData } : s));
      setEditingRowId(null);
      if (onDataChange) onDataChange();
    } catch (err) {
      console.error(err);
      alert('Failed to update song: ' + (err.response?.data?.message || err.message));
    }
  };

  const deleteSong = async (song) => {
    if (!window.confirm(`Delete ${song.audioName}?`)) return;
    try {
      await api.delete(`/admin/song/${song.id}`);
      setSongs(prev => prev.filter(s => s.id !== song.id));
      setTotalSongs(prev => Math.max(0, prev - 1));
      setUnfilteredTotal(prev => Math.max(0, prev - 1));
      if (onDataChange) onDataChange();
    } catch (err) {
      console.error(err);
      alert('Failed to delete: ' + (err.response?.data?.message || err.message));
    }
  };

  const uniqueActors = (filterOptions.actors && filterOptions.actors.length > 0)
    ? filterOptions.actors
    : Array.from(new Set(songs.map(s => s.actorName).filter(Boolean))).sort();

  const uniqueHeroines = (filterOptions.heroines && filterOptions.heroines.length > 0)
    ? filterOptions.heroines
    : Array.from(new Set(songs.map(s => s.heroineName).filter(Boolean))).sort();

  const uniqueSingers = (filterOptions.singers && filterOptions.singers.length > 0)
    ? filterOptions.singers
    : Array.from(new Set(songs.map(s => s.singerName).filter(Boolean))).sort();

  const uniqueMovies = (filterOptions.movies && filterOptions.movies.length > 0)
    ? filterOptions.movies
    : Array.from(new Set(songs.map(s => s.movieName).filter(Boolean))).sort();

  const uniqueDirectors = (filterOptions.directors && filterOptions.directors.length > 0)
    ? filterOptions.directors
    : Array.from(new Set(songs.map(s => s.musicDirector).filter(Boolean))).sort();

  const uniqueYears = (filterOptions.years && filterOptions.years.length > 0)
    ? filterOptions.years
    : Array.from(new Set(songs.map(s => String(s.releaseYear)).filter(y => y && y !== 'null' && y !== 'undefined'))).sort((a, b) => b - a);

  const uniqueGenres = (filterOptions.genres && filterOptions.genres.length > 0)
    ? filterOptions.genres
    : Array.from(new Set(songs.map(s => s.genre).filter(Boolean))).sort();

  return (
    <div style={{ background: '#fff', borderRadius: 20, padding: 30, boxShadow: '0 4px 24px rgba(0,0,0,0.05)' }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: '15px', marginBottom: 20 }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: '14px' }}>
          <h2 style={{ margin: 0 }}>All Songs Database</h2>
          <span style={{
            fontSize: '14px',
            fontWeight: 700,
            background: '#e0e7ff',
            color: '#4338ca',
            padding: '4px 14px',
            borderRadius: '20px',
            display: 'inline-flex',
            alignItems: 'center',
            gap: '6px'
          }}>
            <span>Total Songs:</span>
            <span>{hasActiveFilter ? `${totalSongs} of ${unfilteredTotal}` : totalSongs}</span>
          </span>
        </div>
      </div>
      <input 
        type="text" 
        placeholder="🔍 Search by title, ID, movie, actor, singer, director, year, genre..." 
        value={search} 
        onChange={e => setSearch(e.target.value)} 
        style={{ width: '100%', padding: '14px 20px', fontSize: 16, borderRadius: 12, border: '2px solid #e2e8f0', marginBottom: 20, outline: 'none' }}
      />
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))', gap: 16, marginBottom: 30 }}>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Actor Name</label>
          <select value={filterActorName} onChange={e => setFilterActorName(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">All Actors</option>
            {uniqueActors.map(name => <option key={name} value={name}>{name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Heroine Name</label>
          <select value={filterHeroineName} onChange={e => setFilterHeroineName(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">All Heroines</option>
            {uniqueHeroines.map(name => <option key={name} value={name}>{name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Singer Name</label>
          <select value={filterSingerName} onChange={e => setFilterSingerName(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">All Singers</option>
            {uniqueSingers.map(name => <option key={name} value={name}>{name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Movie Name</label>
          <select value={filterMovieName} onChange={e => setFilterMovieName(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">All Movies</option>
            {uniqueMovies.map(name => <option key={name} value={name}>{name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Music Director</label>
          <select value={filterMusicDirector} onChange={e => setFilterMusicDirector(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">All Directors</option>
            {uniqueDirectors.map(name => <option key={name} value={name}>{name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Release Year</label>
          <select value={filterReleaseYear} onChange={e => setFilterReleaseYear(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">All Years</option>
            {uniqueYears.map(year => <option key={year} value={year}>{year}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Genre</label>
          <select value={filterGenre} onChange={e => setFilterGenre(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">All Genres</option>
            {uniqueGenres.map(name => <option key={name} value={name}>{name}</option>)}
          </select>
        </div>
        <div>
          <label style={{ display: 'block', fontSize: 12, fontWeight: 700, color: '#64748b', marginBottom: 4, textTransform: 'uppercase' }}>Category</label>
          <select value={filterCategoryId} onChange={e => setFilterCategoryId(e.target.value)} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0', background: '#f8fafc' }}>
            <option value="">All Categories</option>
            <option value="unassigned">Not Assigned Only</option>
            <option value="assigned">All Assigned Songs</option>
            {categories.map(c => <option key={c.id} value={c.id}>{c.categoryName}</option>)}
          </select>
        </div>
      </div>

      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 14, padding: '0 4px', flexWrap: 'wrap', gap: 10 }}>
        <span style={{ fontSize: 14, fontWeight: 600, color: '#334155' }}>
          Showing <strong style={{ color: '#4338ca' }}>{songs.length}</strong> of <strong style={{ color: '#0f172a' }}>{totalSongs}</strong> {totalSongs === 1 ? 'song' : 'songs'}
          {hasActiveFilter && <span style={{ color: '#64748b', fontWeight: 400 }}> (filtered from {unfilteredTotal} total)</span>}
        </span>
        {hasActiveFilter && (
          <button 
            type="button" 
            onClick={clearAllFilters}
            style={{ fontSize: 12, padding: '5px 12px', background: '#f1f5f9', border: '1px solid #cbd5e1', borderRadius: 6, cursor: 'pointer', color: '#475569', fontWeight: 600 }}
          >
            Clear Filters
          </button>
        )}
      </div>

      <DualScrollContainer style={{ border: '1px solid #eee', borderRadius: '8px' }}>
        <table className="table small" style={{ minWidth: '1600px' }}>
          <thead>
            <tr>
              <th style={{ width: '40px' }}>#</th>
              <th style={{ width: '60px' }}>Cover</th>
              <th style={{ width: '200px' }}>Title</th>
              <th>Actor</th>
              <th>Heroine</th>
              <th>Singer</th>
              <th>Movie</th>
              <th>Director</th>
              <th>Genre</th>
              <th>Category</th>
              <th style={{ width: '100px' }}>Year</th>
              <th style={{ width: '100px' }}>Action</th>
            </tr>
          </thead>
          <tbody>
            {isLoading && songs.length === 0 ? (
              <tr>
                <td colSpan="12" style={{ textAlign: 'center', padding: '40px', color: '#6366f1', fontWeight: 600 }}>
                  <div style={{ display: 'inline-flex', alignItems: 'center', gap: '10px' }}>
                    <span className="spinner" style={{ display: 'inline-block', width: '18px', height: '18px', border: '2px solid #e0e7ff', borderTopColor: '#6366f1', borderRadius: '50%', animation: 'spin 0.8s linear infinite' }}></span>
                    <span>Loading songs database...</span>
                  </div>
                </td>
              </tr>
            ) : songs.length === 0 ? (
              <tr>
                <td colSpan="12" style={{ textAlign: 'center', padding: '30px', color: '#64748b' }}>
                  No songs found matching your search and filter criteria.
                </td>
              </tr>
            ) : (
              songs.map((s, idx) => {
                const isEditing = s.id === editingRowId;
                return (
                  <tr key={s.id}>
                    <td>{idx + 1}</td>
                    <td>
                      <div style={{ display: 'flex', flexDirection: 'column', gap: '4px', alignItems: 'center' }}>
                        {isEditing ? (
                          <>
                            {editFormData.imageUrl ? (
                              <img 
                                src={editFormData.imageUrl} 
                                alt="Cover" 
                                loading="lazy"
                                decoding="async"
                                style={{ width: '40px', height: '40px', objectFit: 'cover', borderRadius: '4px' }} 
                              />
                            ) : (
                              <div style={{ width: '40px', height: '40px', backgroundColor: '#eee', borderRadius: '4px', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: '10px', color: '#999' }}>None</div>
                            )}
                            <input 
                              type="file" 
                              accept="image/*" 
                              id={`file-input-${s.id}`}
                              style={{ width: '130px', fontSize: '11px' }} 
                              onChange={async (e) => {
                                const file = e.target.files[0];
                                if (!file) return;
                                const formData = new FormData();
                                formData.append('file', file);
                                try {
                                  const { data } = await api.post('/admin/upload', formData);
                                  setEditFormData(prev => ({ ...prev, imageUrl: data.url }));
                                } catch (err) {
                                  alert('Failed to upload image: ' + (err.response?.data?.message || err.message));
                                }
                              }}
                            />
                          </>
                        ) : (
                          s.imageUrl ? (
                            <img 
                              src={s.imageUrl} 
                              alt="Cover" 
                              loading="lazy"
                              decoding="async"
                              style={{ width: '40px', height: '40px', objectFit: 'cover', borderRadius: '4px' }} 
                            />
                          ) : (
                            <div style={{ width: '40px', height: '40px', backgroundColor: '#eee', borderRadius: '4px', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: '10px', color: '#999' }}>None</div>
                          )
                        )}
                      </div>
                    </td>
                    <td>
                      {isEditing ? (
                        <input 
                          value={editFormData.audioName || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, audioName: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }} 
                        />
                      ) : (
                        <span style={{ fontWeight: '500' }}>{s.audioName}</span>
                      )}
                    </td>
                    <td>
                      {isEditing ? (
                        <input 
                          list="db-actors-list"
                          value={editFormData.actorName || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, actorName: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Actor..."
                        />
                      ) : (
                        s.actorName || '-'
                      )}
                    </td>
                    <td>
                      {isEditing ? (
                        <input 
                          list="db-heroines-list"
                          value={editFormData.heroineName || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, heroineName: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Heroine..."
                        />
                      ) : (
                        s.heroineName || '-'
                      )}
                    </td>
                    <td>
                      {isEditing ? (
                        <input 
                          list="db-singers-list"
                          value={editFormData.singerName || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, singerName: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Singer..."
                        />
                      ) : (
                        s.singerName || '-'
                      )}
                    </td>
                    <td>
                      {isEditing ? (
                        <input 
                          list="db-movies-list"
                          value={editFormData.movieName || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, movieName: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Movie..."
                        />
                      ) : (
                        s.movieName || '-'
                      )}
                    </td>
                    <td>
                      {isEditing ? (
                        <input 
                          list="db-directors-list"
                          value={editFormData.musicDirector || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, musicDirector: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Director..."
                        />
                      ) : (
                        s.musicDirector || '-'
                      )}
                    </td>
                    <td>
                      {isEditing ? (
                        <input 
                          list="db-genres-list"
                          value={editFormData.genre || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, genre: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Genre..."
                        />
                      ) : (
                        s.genre || '-'
                      )}
                    </td>
                    <td>
                      {isEditing ? (
                        <select 
                          value={editFormData.categoryId || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, categoryId: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                        >
                          <option value="">None (Not Assigned)</option>
                          {categories.map(c => <option key={c.id} value={c.id}>{c.categoryName}</option>)}
                        </select>
                      ) : (
                        (() => {
                          const catName = s.categoryName || (Array.isArray(s.categories) && s.categories.length > 0 ? s.categories.map(c => c.categoryName).filter(Boolean).join(', ') : null) || categories.find(c => String(c.id) === String(s.categoryId))?.categoryName;
                          if (catName) {
                            return (
                              <span style={{ background: '#dbeafe', color: '#1d4ed8', padding: '4px 8px', borderRadius: '4px', fontWeight: 600, fontSize: '12px', display: 'inline-block' }}>
                                {catName}
                              </span>
                            );
                          }
                          return (
                            <span style={{ background: '#f1f5f9', color: '#64748b', padding: '4px 8px', borderRadius: '4px', fontSize: '12px', display: 'inline-block' }}>
                              Not Assigned
                            </span>
                          );
                        })()
                      )}
                    </td>
                    <td>
                      {isEditing ? (
                        <input 
                          list="db-years-list"
                          value={editFormData.releaseYear || ''} 
                          onChange={e => setEditFormData(prev => ({ ...prev, releaseYear: e.target.value }))}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Year..."
                        />
                      ) : (
                        s.releaseYear || '-'
                      )}
                    </td>
                    <td>
                      <div style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
                        {isEditing ? (
                          <>
                            <button 
                              className="primary small" 
                              onClick={() => saveEditedRow(s.id)}
                            >
                              Update
                            </button>
                            <button 
                              className="secondary small" 
                              onClick={() => setEditingRowId(null)}
                            >
                              Cancel
                            </button>
                          </>
                        ) : (
                          <>
                            <button 
                              className="secondary small" 
                              onClick={() => startEditingRow(s)}
                            >
                              Edit
                            </button>
                            <button 
                              className="danger small" 
                              onClick={() => deleteSong(s)}
                            >
                              Delete
                            </button>
                          </>
                        )}
                      </div>
                    </td>
                  </tr>
                );
              })
            )}
          </tbody>
        </table>
      </DualScrollContainer>

      <ScrollPaginationSentinel
        hasMore={hasMore}
        isLoadingMore={isLoadingMore}
        onLoadMore={handleLoadMoreSongs}
        shownCount={songs.length}
        totalCount={totalSongs}
        itemLabel="songs"
      />

      <VerticalScrollNavDock />

      {editingSong && (
        <EditSongModal 
          song={editingSong} 
          attributes={attributes} 
          onClose={() => setEditingSong(null)} 
          onSave={async (updatedData) => {
            try {
              await api.put(`/admin/song/${editingSong.id}`, updatedData);
              setSongs(prev => prev.map(s => s.id === editingSong.id ? { ...s, ...updatedData } : s));
              setEditingSong(null);
              if (onDataChange) onDataChange();
            } catch (err) {
              alert('Failed to update song: ' + (err.response?.data?.message || err.message));
            }
          }} 
        />
      )}

      <datalist id="db-actors-list">
        {(filterOptions.actors && filterOptions.actors.length > 0 ? filterOptions.actors : attributes.filter(a => a.type === 'Actor').map(a => a.name)).map(name => (
          <option key={name} value={name} />
        ))}
      </datalist>
      <datalist id="db-heroines-list">
        {(filterOptions.heroines && filterOptions.heroines.length > 0 ? filterOptions.heroines : attributes.filter(a => a.type === 'Heroine').map(a => a.name)).map(name => (
          <option key={name} value={name} />
        ))}
      </datalist>
      <datalist id="db-singers-list">
        {(filterOptions.singers && filterOptions.singers.length > 0 ? filterOptions.singers : attributes.filter(a => a.type === 'Singer').map(a => a.name)).map(name => (
          <option key={name} value={name} />
        ))}
      </datalist>
      <datalist id="db-movies-list">
        {(filterOptions.movies && filterOptions.movies.length > 0 ? filterOptions.movies : attributes.filter(a => a.type === 'Movie').map(a => a.name)).map(name => (
          <option key={name} value={name} />
        ))}
      </datalist>
      <datalist id="db-directors-list">
        {(filterOptions.directors && filterOptions.directors.length > 0 ? filterOptions.directors : attributes.filter(a => a.type === 'MusicDirector').map(a => a.name)).map(name => (
          <option key={name} value={name} />
        ))}
      </datalist>
      <datalist id="db-genres-list">
        {(filterOptions.genres && filterOptions.genres.length > 0 ? filterOptions.genres : attributes.filter(a => a.type === 'Genre').map(a => a.name)).map(name => (
          <option key={name} value={name} />
        ))}
      </datalist>
      <datalist id="db-years-list">
        {Array.from({length: 40}, (_, i) => new Date().getFullYear() - i).map(year => (
          <option key={year} value={year} />
        ))}
      </datalist>
    </div>
  );
}

function EditSongModal({ song, attributes, onClose, onSave }) {
  const [form, setForm] = useState({
    audioName: song.audioName || '',
    audioUrl: song.audioUrl || '',
    imageUrl: song.imageUrl || '',
    categoryId: song.categoryId || '',
    actorName: song.actorName || '',
    heroineName: song.heroineName || '',
    singerName: song.singerName || '',
    movieName: song.movieName || '',
    musicDirector: song.musicDirector || '',
    releaseYear: song.releaseYear || '',
    genre: song.genre || ''
  });

  return (
    <div className="modal-overlay" style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, backgroundColor: 'rgba(0,0,0,0.6)', display: 'flex', justifyContent: 'center', alignItems: 'center', zIndex: 1000 }}>
      <div className="modal-content" style={{ background: '#fff', borderRadius: 16, padding: 30, width: '100%', maxWidth: 700, maxHeight: '90vh', overflowY: 'auto' }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 20 }}>
          <h2 style={{ margin: 0 }}>Edit Song</h2>
          <button onClick={onClose} style={{ background: 'transparent', border: 'none', fontSize: 24, cursor: 'pointer' }}>×</button>
        </div>
        
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 16 }}>
          <div style={{ gridColumn: 'span 2' }}>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Audio Name</label>
            <input value={form.audioName} onChange={e => setForm(p => ({...p, audioName: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }} />
          </div>
          <div style={{ gridColumn: 'span 2' }}>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Audio URL</label>
            <input value={form.audioUrl} onChange={e => setForm(p => ({...p, audioUrl: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }} />
          </div>
          <div style={{ gridColumn: 'span 2' }}>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Image URL</label>
            <input value={form.imageUrl} onChange={e => setForm(p => ({...p, imageUrl: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }} />
          </div>
          
          <div>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Actor</label>
            <select value={form.actorName} onChange={e => setForm(p => ({...p, actorName: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }}>
              <option value="">None</option>
              {attributes.filter(a => a.type === 'Actor').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Heroine</label>
            <select value={form.heroineName} onChange={e => setForm(p => ({...p, heroineName: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }}>
              <option value="">None</option>
              {attributes.filter(a => a.type === 'Heroine').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Singer</label>
            <select value={form.singerName} onChange={e => setForm(p => ({...p, singerName: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }}>
              <option value="">None</option>
              {attributes.filter(a => a.type === 'Singer').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Movie</label>
            <select value={form.movieName} onChange={e => setForm(p => ({...p, movieName: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }}>
              <option value="">None</option>
              {attributes.filter(a => a.type === 'Movie').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Director</label>
            <select value={form.musicDirector} onChange={e => setForm(p => ({...p, musicDirector: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }}>
              <option value="">None</option>
              {attributes.filter(a => a.type === 'MusicDirector').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
            </select>
          </div>
          <div>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Release Year</label>
            <select value={form.releaseYear} onChange={e => setForm(p => ({...p, releaseYear: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }}>
              <option value="">None</option>
              {Array.from({length: 40}, (_, i) => new Date().getFullYear() - i).map(year => (
                <option key={year} value={year}>{year}</option>
              ))}
            </select>
          </div>
          <div>
            <label style={{ display: 'block', marginBottom: 4, fontWeight: 600 }}>Genre</label>
            <select value={form.genre} onChange={e => setForm(p => ({...p, genre: e.target.value}))} style={{ width: '100%', padding: '10px 14px', borderRadius: 8, border: '1px solid #e2e8f0' }}>
              <option value="">None</option>
              {attributes.filter(a => a.type === 'Genre').map(a => <option key={a.id} value={a.name}>{a.name}</option>)}
            </select>
          </div>
        </div>

        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 12, marginTop: 30 }}>
          <button onClick={onClose} style={{ background: '#f1f5f9', color: '#1e293b', border: 'none', padding: '10px 20px', borderRadius: 8, fontWeight: 600, cursor: 'pointer' }}>Cancel</button>
          <button onClick={() => onSave(form)} style={{ background: '#6366f1', color: '#fff', border: 'none', padding: '10px 24px', borderRadius: 8, fontWeight: 600, cursor: 'pointer' }}>Save Changes</button>
        </div>
      </div>
    </div>
  );
}

function AttributesManager({ onDataChange }) {
  const [items, setItems] = useState([]);
  const [form, setForm] = useState({ type: 'Actor', name: '' });
  
  const types = ['Actor', 'Heroine', 'Singer', 'Movie', 'MusicDirector', 'Genre'];

  const load = async () => {
    try {
      const { data } = await api.get('/admin/attributes');
      setItems(data);
    } catch (err) {
      console.error(err);
    }
  };

  useEffect(() => {
    load();
  }, []);

  const submit = async (e) => {
    e.preventDefault();
    try {
      await api.post('/admin/attribute', form);
      setForm({ ...form, name: '' });
      await load();
      onDataChange();
    } catch (err) {
      alert(err.response?.data?.message || 'Failed to add attribute');
    }
  };

  const remove = async (id) => {
    try {
      await api.delete(`/admin/attribute/${id}`);
      await load();
      onDataChange();
    } catch (err) {
      console.error(err);
    }
  };

  return (
    <div>
      <h2>Manage Predefined Song Attributes</h2>
      <p className="muted">Add predefined names that will show up as dropdowns when uploading songs.</p>
      
      <form className="card form inline" onSubmit={submit} style={{ display: 'flex', gap: '10px', alignItems: 'flex-end', maxWidth: '600px' }}>
        <div style={{ flex: 1 }}>
          <label>Type</label>
          <select value={form.type} onChange={(e) => setForm({ ...form, type: e.target.value })} style={{ width: '100%', padding: '10px' }}>
            {types.map(t => <option key={t} value={t}>{t}</option>)}
          </select>
        </div>
        <div style={{ flex: 2 }}>
          <label>Name</label>
          <input 
            type="text" 
            value={form.name} 
            onChange={(e) => setForm({ ...form, name: e.target.value })} 
            placeholder="e.g. Vijay"
            style={{ width: '100%', padding: '10px' }}
            required
          />
        </div>
        <button type="submit" style={{ padding: '10px 20px', height: '40px' }}>Add</button>
      </form>

      <div className="table-container" style={{ marginTop: '30px' }}>
        <table className="table">
          <thead>
            <tr>
              <th>ID</th>
              <th>Type</th>
              <th>Name</th>
              <th>Action</th>
            </tr>
          </thead>
          <tbody>
            {items.filter(item => item.type === form.type).map((item) => (
              <tr key={item.id}>
                <td>{item.id}</td>
                <td><span className="id-badge">{item.type}</span></td>
                <td>{item.name}</td>
                <td>
                  <button className="danger small" onClick={() => remove(item.id)}>Delete</button>
                </td>
              </tr>
            ))}
            {items.filter(item => item.type === form.type).length === 0 && (
              <tr><td colSpan="4" style={{ textAlign: 'center', color: '#64748b' }}>No attributes of type "{form.type}" found.</td></tr>
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}

function AdvancedBulkSongs({ onDataChange, contentType, onEditRequest }) {
  const [categories, setCategories] = useState([]);
  const [existingSongs, setExistingSongs] = useState([]);
  
  // Smart Sync State
  const [smartAudioFiles, setSmartAudioFiles] = useState([]);
  const [smartImageFiles, setSmartImageFiles] = useState([]);
  const [matchedPairs, setMatchedPairs] = useState([]);
  const [smartCategoryId, setSmartCategoryId] = useState('');
  const [isUploading, setIsUploading] = useState(false);
  const [defaultCoverImage, setDefaultCoverImage] = useState(null);
  const [uploadProgress, setUploadProgress] = useState({
    active: false,
    currentIndex: 0,
    totalCount: 0,
    currentSongName: '',
    songPercent: 0,
    totalPercent: 0
  });

  const audioInputRef = useRef(null);
  const imageInputRef = useRef(null);
  const defaultCoverInputRef = useRef(null);

  const handleCancelAudio = () => {
    setSmartAudioFiles([]);
    setMatchedPairs([]);
    if (audioInputRef.current) audioInputRef.current.value = '';
  };

  const handleCancelImages = () => {
    setSmartImageFiles([]);
    if (imageInputRef.current) imageInputRef.current.value = '';
  };

  const handleCancelDefaultCover = () => {
    setDefaultCoverImage(null);
    if (defaultCoverInputRef.current) defaultCoverInputRef.current.value = '';
  };

  // Metadata State
  const [attributes, setAttributes] = useState([]);
  const [smartActorName, setSmartActorName] = useState('');
  const [smartHeroineName, setSmartHeroineName] = useState('');
  const [smartSingerName, setSmartSingerName] = useState('');
  const [smartMovieName, setSmartMovieName] = useState('');
  const [smartMusicDirector, setSmartMusicDirector] = useState('');
  const [smartReleaseYear, setSmartReleaseYear] = useState('');
  const [smartGenre, setSmartGenre] = useState('');

  const cleanName = (fileName) => {
    if (!fileName) return '';
    return fileName
      .replace(/\.[^/.]+$/, "")
      .trim()
      .toLowerCase();
  };

  const normalizeForCompare = (fileName) => {
    if (!fileName) return '';
    return cleanName(fileName)
      .replace(/[-_]/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();
  };

  const isNameEqual = (name1, name2) => {
    if (!name1 || !name2) return false;
    const c1 = cleanName(name1);
    const c2 = cleanName(name2);
    if (c1 === c2) return true;
    const n1 = normalizeForCompare(name1);
    const n2 = normalizeForCompare(name2);
    return n1 === n2;
  };

  const unmatchedUploadedImages = useMemo(() => {
    if (!smartAudioFiles || smartAudioFiles.length === 0 || !smartImageFiles || smartImageFiles.length === 0) return [];
    const audioArr = Array.from(smartAudioFiles);
    const imageArr = Array.from(smartImageFiles);
    // Only Step 2 (smartImageFiles) requires name equality; Step 3 (Default Cover) does not need name match
    return imageArr.filter(img => !audioArr.some(a => isNameEqual(img.name, a.name)));
  }, [smartAudioFiles, smartImageFiles]);

  const loadExisting = async () => {
    try {
      const { data } = await api.get(`/admin/songs?contentType=${contentType}`);
      setExistingSongs(data.slice(0, 50)); // Show top 50 recently added
    } catch (err) {
      console.error('Failed to load existing songs', err);
    }
  };

  useEffect(() => {
    api.get(`/admin/categories?contentType=${contentType}`).then(res => setCategories(res.data));
    api.get('/admin/attributes').then(res => setAttributes(res.data)).catch(console.error);
    loadExisting();
  }, [contentType]);

  // Helper: extract embedded cover art from an audio file using inline binary parsing
  const extractCoverArt = (file) => {
    return new Promise((resolve) => {
      const reader = new FileReader();
      reader.onload = function(e) {
        const buffer = e.target.result;
        const view = new DataView(buffer);
        
        // Check for ID3v2 header "ID3"
        if (buffer.byteLength < 10 || 
            view.getUint8(0) !== 0x49 || 
            view.getUint8(1) !== 0x44 || 
            view.getUint8(2) !== 0x33) {
          resolve(null);
          return;
        }

        const sizeBytes = [view.getUint8(6), view.getUint8(7), view.getUint8(8), view.getUint8(9)];
        const tagSize = (sizeBytes[0] << 21) | (sizeBytes[1] << 14) | (sizeBytes[2] << 7) | sizeBytes[3];
        const totalSize = Math.min(tagSize + 10, buffer.byteLength);

        let offset = 10;
        const version = view.getUint8(3);

        while (offset < totalSize - 10) {
          let frameID = "";
          for (let i = 0; i < 4; i++) {
            frameID += String.fromCharCode(view.getUint8(offset + i));
          }

          let frameSize = 0;
          if (version === 4) {
            frameSize = (view.getUint8(offset + 4) << 21) |
                        (view.getUint8(offset + 5) << 14) |
                        (view.getUint8(offset + 6) << 7) |
                        view.getUint8(offset + 7);
          } else {
            frameSize = (view.getUint8(offset + 4) << 24) |
                        (view.getUint8(offset + 5) << 16) |
                        (view.getUint8(offset + 6) << 8) |
                        view.getUint8(offset + 7);
          }

          if (frameSize <= 0 || offset + 10 + frameSize > totalSize) {
            break;
          }

          if (frameID === "APIC") {
            const frameOffset = offset + 10;
            const textEncoding = view.getUint8(frameOffset);
            
            let mimeTypeOffset = frameOffset + 1;
            let mimeType = "";
            while (mimeTypeOffset < frameOffset + frameSize) {
              const charCode = view.getUint8(mimeTypeOffset);
              if (charCode === 0) break;
              mimeType += String.fromCharCode(charCode);
              mimeTypeOffset++;
            }
            
            let descOffset = mimeTypeOffset + 2;
            if (textEncoding === 1 || textEncoding === 2) {
              while (descOffset < frameOffset + frameSize - 1) {
                if (view.getUint8(descOffset) === 0 && view.getUint8(descOffset + 1) === 0) {
                  descOffset += 2;
                  break;
                }
                descOffset += 2;
              }
            } else {
              while (descOffset < frameOffset + frameSize) {
                if (view.getUint8(descOffset) === 0) {
                  descOffset += 1;
                  break;
                }
                descOffset++;
              }
            }

            const pictureDataOffset = descOffset;
            const pictureDataSize = frameOffset + frameSize - pictureDataOffset;

            if (pictureDataSize > 0) {
              const pictureData = new Uint8Array(buffer, pictureDataOffset, pictureDataSize);
              const blob = new Blob([pictureData], { type: mimeType || 'image/jpeg' });
              const imageFile = new File([blob], `${file.name.replace(/\.[^/.]+$/, "")}.jpg`, { type: mimeType || 'image/jpeg' });
              resolve(imageFile);
              return;
            }
          }

          offset += 10 + frameSize;
        }
        resolve(null);
      };
      reader.onerror = () => resolve(null);
      const slice = file.slice(0, 3 * 1024 * 1024);
      reader.readAsArrayBuffer(slice);
    });
  };

  useEffect(() => {
    const audioArray = Array.from(smartAudioFiles);
    const imageArray = Array.from(smartImageFiles);
    if (audioArray.length === 0) { setMatchedPairs([]); return; }

    let cancelled = false;

    const build = async () => {
      const pairs = [];
      for (const audio of audioArray) {
        // 1. Direct equality match from Step 2 (smartImageFiles)
        const exactMatch = imageArray.find(img => isNameEqual(img.name, audio.name));

        let finalImage = null;
        let imageType = 'none'; // 'matched' | 'defaultCover' | 'audioCover' | 'none'

        if (exactMatch) {
          finalImage = exactMatch;
          imageType = 'matched';
        } else if (defaultCoverImage) {
          // 2. Default cover image from Step 3 does NOT require name match ("for defaut iamge dont want name")
          finalImage = defaultCoverImage;
          imageType = 'defaultCover';
        } else {
          // 3. Fallback to embedded audio cover art
          try {
            const embedded = await extractCoverArt(audio);
            if (embedded) {
              finalImage = embedded;
              imageType = 'audioCover';
            }
          } catch (e) {
            // ignore
          }
        }

        pairs.push({
          id: Math.random(),
          audio,
          image: finalImage,
          imageType,
          name: audio.name.replace(/\.[^/.]+$/, "").trim(),
          actorName: smartActorName || '',
          heroineName: smartHeroineName || '',
          singerName: smartSingerName || '',
          movieName: smartMovieName || '',
          musicDirector: smartMusicDirector || '',
          releaseYear: smartReleaseYear || '',
          genre: smartGenre || '',
          categoryId: smartCategoryId || '',
          selected: true,
          status: 'idle',
          progress: 0,
          errorMessage: ''
        });
      }

      if (!cancelled) {
        setMatchedPairs(prevPairs => {
          return pairs.map(p => {
            const existing = prevPairs.find(old => old.audio === p.audio || old.name === p.name);
            if (existing) {
              const isManual = existing.imageType?.startsWith('manual');
              return {
                ...p,
                id: existing.id,
                name: existing.name || p.name,
                actorName: existing.actorName || p.actorName,
                heroineName: existing.heroineName || p.heroineName,
                singerName: existing.singerName || p.singerName,
                movieName: existing.movieName || p.movieName,
                musicDirector: existing.musicDirector || p.musicDirector,
                releaseYear: existing.releaseYear || p.releaseYear,
                genre: existing.genre || p.genre,
                categoryId: existing.categoryId || p.categoryId,
                image: isManual ? existing.image : p.image,
                imageType: isManual ? existing.imageType : p.imageType,
                selected: existing.selected !== undefined ? existing.selected : true,
                status: existing.status || 'idle',
                progress: existing.progress || 0,
                errorMessage: existing.errorMessage || ''
              };
            }
            return p;
          });
        });
      }
    };

    build();
    return () => { cancelled = true; };
  }, [smartAudioFiles, smartImageFiles, defaultCoverImage]);

  const handleSmartUpload = async () => {
    const pairsToUpload = matchedPairs.filter(p => p.selected !== false);
    if (pairsToUpload.length === 0) return alert('No songs selected to upload. Please check at least one song.');
    
    const missingMovie = pairsToUpload.some(p => !(p.movieName || smartMovieName));
    if (missingMovie) {
      return alert('Movie Name is required for all songs.');
    }

    if (unmatchedUploadedImages.length > 0) {
      const proceed = window.confirm(
        `⚠️ Image Not Equal Notice:\n\n` +
        `The following uploaded image(s) do not match any audio file and will NOT be uploaded:\n` +
        unmatchedUploadedImages.map(img => `• ${img.name}`).join('\n') +
        `\n\nClick OK to upload songs, or click Cancel to fix the image file names.`
      );
      if (!proceed) return;
    }

    setIsUploading(true);
    setUploadProgress({
      active: true,
      currentIndex: 1,
      totalCount: pairsToUpload.length,
      currentSongName: pairsToUpload[0].name,
      songPercent: 0,
      totalPercent: 0
    });

    let successCount = 0;
    let failCount = 0;
    let lastErrorMsg = '';

    for (let i = 0; i < pairsToUpload.length; i++) {
      const pair = pairsToUpload[i];
      
      setMatchedPairs(prev => prev.map(p => p.id === pair.id ? { ...p, status: 'uploading', progress: 0 } : p));
      setUploadProgress(prev => ({
        ...prev,
        currentIndex: i + 1,
        currentSongName: pair.name,
        songPercent: 0,
        totalPercent: Math.round((i / pairsToUpload.length) * 100)
      }));

      const formData = new FormData();
      const catId = pair.categoryId || smartCategoryId;
      if (catId) formData.append('categoryId', catId);
      formData.append('audioName', pair.name);
      formData.append('files', pair.audio);
      if (pair.image && pair.imageType !== 'manual_not_equal') {
        formData.append('files', pair.image);
      }

      const act = pair.actorName || smartActorName;
      if (act) formData.append('actorName', act);
      const her = pair.heroineName || smartHeroineName;
      if (her) formData.append('heroineName', her);
      const sin = pair.singerName || smartSingerName;
      if (sin) formData.append('singerName', sin);
      const mov = pair.movieName || smartMovieName;
      if (mov) formData.append('movieName', mov);
      const dir = pair.musicDirector || smartMusicDirector;
      if (dir) formData.append('musicDirector', dir);
      const yr = pair.releaseYear || smartReleaseYear;
      if (yr) formData.append('releaseYear', yr);
      const gen = pair.genre || smartGenre;
      if (gen) formData.append('genre', gen);

      try {
        await api.post('/admin/song/upload', formData, {
          headers: { 'Content-Type': 'multipart/form-data' },
          onUploadProgress: (progressEvent) => {
            const percent = progressEvent.total
              ? Math.min(99, Math.round((progressEvent.loaded * 100) / progressEvent.total))
              : 50;
            setMatchedPairs(prev => prev.map(p => p.id === pair.id ? { ...p, progress: percent } : p));
            setUploadProgress(prev => {
              const overall = Math.round(((i + (percent / 100)) / pairsToUpload.length) * 100);
              return {
                ...prev,
                songPercent: percent,
                totalPercent: Math.min(99, overall)
              };
            });
          }
        });

        successCount++;
        setMatchedPairs(prev => prev.map(p => p.id === pair.id ? { ...p, status: 'success', progress: 100 } : p));
      } catch (err) {
        console.error('Failed smart upload', pair.name, err);
        failCount++;
        lastErrorMsg = err.response?.data?.message || err.message || 'Unknown error';
        setMatchedPairs(prev => prev.map(p => p.id === pair.id ? { ...p, status: 'error', errorMessage: lastErrorMsg } : p));
      }
    }

    setUploadProgress(prev => ({ ...prev, songPercent: 100, totalPercent: 100 }));
    onDataChange();
    await loadExisting();
    setIsUploading(false);

    setTimeout(() => {
      if (failCount === 0) {
        setUploadProgress({ active: false, currentIndex: 0, totalCount: 0, currentSongName: '', songPercent: 0, totalPercent: 0 });
        setSmartAudioFiles([]);
        setSmartImageFiles([]);
        setMatchedPairs([]);
        if (audioInputRef.current) audioInputRef.current.value = '';
        if (imageInputRef.current) imageInputRef.current.value = '';
        if (defaultCoverInputRef.current) defaultCoverInputRef.current.value = '';
        setDefaultCoverImage(null);
        alert(`Advanced Sync Complete: ${successCount} song(s) uploaded successfully!`);
      } else {
        alert(`Sync Complete: ${successCount} successful, ${failCount} failed. Error: ${lastErrorMsg}`);
      }
    }, 800);
  };

  const updateMatchedPairField = (id, fieldName, value) => {
    setMatchedPairs(prev => prev.map(item => item.id === id ? { ...item, [fieldName]: value } : item));
  };

  const handleGlobalChange = (fieldName, value) => {
    if (fieldName === 'actorName') setSmartActorName(value);
    if (fieldName === 'heroineName') setSmartHeroineName(value);
    if (fieldName === 'singerName') setSmartSingerName(value);
    if (fieldName === 'movieName') setSmartMovieName(value);
    if (fieldName === 'musicDirector') setSmartMusicDirector(value);
    if (fieldName === 'releaseYear') setSmartReleaseYear(value);
    if (fieldName === 'genre') setSmartGenre(value);
    if (fieldName === 'categoryId') setSmartCategoryId(value);

    setMatchedPairs(prev => prev.map(item => ({ ...item, [fieldName]: value })));
  };

  return (
    <div className="bulk-page">
        <section style={{ marginBottom: '30px' }}>
          <div className="card" style={{ background: 'linear-gradient(135deg, #f0f4ff 0%, #ffffff 100%)', border: '1px solid #c2d2e0' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '10px' }}>
              <h2>🛸 Advanced Bulk Sync (Auto-Match + Metadata)</h2>
            <p className="muted">Upload bulk files and assign actors, singers, etc., to all of them.</p>
          </div>
          
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, minmax(0, 1fr))', gap: '20px', marginBottom: '20px' }}>
            <div style={{ minWidth: 0 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '4px' }}>
                <label style={{ margin: 0 }}>1. Select Audio Files</label>
                {smartAudioFiles && smartAudioFiles.length > 0 && (
                  <span style={{ fontSize: '11px', color: '#64748b' }}>({smartAudioFiles.length} selected)</span>
                )}
              </div>
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', minWidth: 0 }}>
                <input 
                  ref={audioInputRef} 
                  type="file" 
                  multiple 
                  accept="audio/*" 
                  onChange={e => setSmartAudioFiles(e.target.files)} 
                  style={{ flex: 1, minWidth: 0, width: '100%' }} 
                />
                <button 
                  type="button" 
                  onClick={handleCancelAudio}
                  disabled={!smartAudioFiles || smartAudioFiles.length === 0}
                  style={{
                    background: (!smartAudioFiles || smartAudioFiles.length === 0) ? '#f1f5f9' : '#fee2e2',
                    color: (!smartAudioFiles || smartAudioFiles.length === 0) ? '#94a3b8' : '#ef4444',
                    border: '1px solid',
                    borderColor: (!smartAudioFiles || smartAudioFiles.length === 0) ? '#e2e8f0' : '#fca5a5',
                    padding: '8px 12px',
                    borderRadius: '6px',
                    cursor: (!smartAudioFiles || smartAudioFiles.length === 0) ? 'not-allowed' : 'pointer',
                    fontWeight: 700,
                    fontSize: '12px',
                    whiteSpace: 'nowrap',
                    flexShrink: 0,
                    transition: 'all 0.2s'
                  }}
                  title="Cancel selected audio files"
                >
                  ✕ Cancel
                </button>
              </div>
            </div>
            <div style={{ minWidth: 0 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '4px' }}>
                <label style={{ margin: 0 }}>2. Select Image Files (Optional)</label>
                {smartImageFiles && smartImageFiles.length > 0 && (
                  <span style={{ fontSize: '11px', color: '#64748b' }}>({smartImageFiles.length} selected)</span>
                )}
              </div>
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', minWidth: 0 }}>
                <input 
                  ref={imageInputRef} 
                  type="file" 
                  multiple 
                  accept="image/*" 
                  onChange={e => setSmartImageFiles(e.target.files)} 
                  style={{ flex: 1, minWidth: 0, width: '100%' }} 
                />
                <button 
                  type="button" 
                  onClick={handleCancelImages}
                  disabled={!smartImageFiles || smartImageFiles.length === 0}
                  style={{
                    background: (!smartImageFiles || smartImageFiles.length === 0) ? '#f1f5f9' : '#fee2e2',
                    color: (!smartImageFiles || smartImageFiles.length === 0) ? '#94a3b8' : '#ef4444',
                    border: '1px solid',
                    borderColor: (!smartImageFiles || smartImageFiles.length === 0) ? '#e2e8f0' : '#fca5a5',
                    padding: '8px 12px',
                    borderRadius: '6px',
                    cursor: (!smartImageFiles || smartImageFiles.length === 0) ? 'not-allowed' : 'pointer',
                    fontWeight: 700,
                    fontSize: '12px',
                    whiteSpace: 'nowrap',
                    flexShrink: 0,
                    transition: 'all 0.2s'
                  }}
                  title="Cancel selected image files"
                >
                  ✕ Cancel
                </button>
              </div>
              {unmatchedUploadedImages.length > 0 && (
                <div style={{ marginTop: '6px' }}>
                  {unmatchedUploadedImages.map((img, idx) => (
                    <div key={idx} style={{ color: '#dc2626', fontSize: '11px', fontWeight: 600, display: 'flex', alignItems: 'center', gap: '4px' }}>
                      <span>❌</span>
                      <span>Image not equal: <code>{img.name}</code> (no audio matches this image)</span>
                    </div>
                  ))}
                </div>
              )}
            </div>
            <div style={{ minWidth: 0 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '4px' }}>
                <label style={{ margin: 0 }}>3. Default Cover Image (Optional)</label>
                {defaultCoverImage && (
                  <span style={{ fontSize: '11px', color: '#10b981', fontWeight: 600 }}>Selected</span>
                )}
              </div>
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', minWidth: 0 }}>
                {defaultCoverImage && (
                  <img src={URL.createObjectURL(defaultCoverImage)} alt="Default" style={{ width: '36px', height: '36px', objectFit: 'cover', borderRadius: '6px', border: '1px solid #cbd5e1', flexShrink: 0 }} />
                )}
                <input 
                  ref={defaultCoverInputRef} 
                  type="file" 
                  accept="image/*" 
                  onChange={e => { const f = e.target.files[0]; setDefaultCoverImage(f || null); }} 
                  style={{ flex: 1, minWidth: 0, width: '100%' }} 
                />
                <button 
                  type="button" 
                  onClick={handleCancelDefaultCover}
                  disabled={!defaultCoverImage}
                  style={{
                    background: !defaultCoverImage ? '#f1f5f9' : '#fee2e2',
                    color: !defaultCoverImage ? '#94a3b8' : '#ef4444',
                    border: '1px solid',
                    borderColor: !defaultCoverImage ? '#e2e8f0' : '#fca5a5',
                    padding: '8px 12px',
                    borderRadius: '6px',
                    cursor: !defaultCoverImage ? 'not-allowed' : 'pointer',
                    fontWeight: 700,
                    fontSize: '12px',
                    whiteSpace: 'nowrap',
                    flexShrink: 0,
                    transition: 'all 0.2s'
                  }}
                  title="Cancel default cover image"
                >
                  ✕ Cancel
                </button>
              </div>
            </div>
          </div>
          
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, minmax(0, 1fr))', gap: '20px', marginBottom: '20px' }}>
            <div style={{ minWidth: 0 }}>
              <label>Actor Name (Optional)</label>
              <input 
                list="bulk-actors-list"
                value={smartActorName} 
                onChange={e => handleGlobalChange('actorName', e.target.value)} 
                style={{ width: '100%', padding: '10px', borderRadius: '4px', border: '1px solid #ccc', boxSizing: 'border-box' }}
                placeholder="Type or select Actor..."
              />
            </div>
            <div style={{ minWidth: 0 }}>
              <label>Heroine Name (Optional)</label>
              <input 
                list="bulk-heroines-list"
                value={smartHeroineName} 
                onChange={e => handleGlobalChange('heroineName', e.target.value)} 
                style={{ width: '100%', padding: '10px', borderRadius: '4px', border: '1px solid #ccc', boxSizing: 'border-box' }}
                placeholder="Type or select Heroine..."
              />
            </div>
            <div style={{ minWidth: 0 }}>
              <label>Singer Name (Optional)</label>
              <input 
                list="bulk-singers-list"
                value={smartSingerName} 
                onChange={e => handleGlobalChange('singerName', e.target.value)} 
                style={{ width: '100%', padding: '10px', borderRadius: '4px', border: '1px solid #ccc', boxSizing: 'border-box' }}
                placeholder="Type or select Singer..."
              />
            </div>
            <div style={{ minWidth: 0 }}>
              <label>Category (Optional)</label>
              <select value={smartCategoryId} onChange={e => handleGlobalChange('categoryId', e.target.value)} style={{ width: '100%', padding: '10px', borderRadius: '4px', border: '1px solid #ccc', boxSizing: 'border-box' }}>
                <option value="">Select Category</option>
                {categories.map(c => <option key={c.id} value={c.id}>{c.categoryName}</option>)}
              </select>
            </div>
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, minmax(0, 1fr))', gap: '20px', marginBottom: '20px' }}>
            <div style={{ minWidth: 0 }}>
              <label>Movie Name (Required)</label>
              <input 
                list="bulk-movies-list"
                value={smartMovieName} 
                onChange={e => handleGlobalChange('movieName', e.target.value)} 
                style={{ width: '100%', padding: '10px', borderRadius: '4px', border: '1px solid #ccc', boxSizing: 'border-box' }}
                placeholder="Type or select Movie..."
              />
            </div>
            <div style={{ minWidth: 0 }}>
              <label>Music Director (Optional)</label>
              <input 
                list="bulk-directors-list"
                value={smartMusicDirector} 
                onChange={e => handleGlobalChange('musicDirector', e.target.value)} 
                style={{ width: '100%', padding: '10px', borderRadius: '4px', border: '1px solid #ccc', boxSizing: 'border-box' }}
                placeholder="Type or select Director..."
              />
            </div>
            <div style={{ minWidth: 0 }}>
              <label>Release Year (Optional)</label>
              <input 
                list="bulk-years-list"
                value={smartReleaseYear} 
                onChange={e => handleGlobalChange('releaseYear', e.target.value)} 
                style={{ width: '100%', padding: '10px', borderRadius: '4px', border: '1px solid #ccc', boxSizing: 'border-box' }}
                placeholder="Type or select Year..."
              />
            </div>
            <div style={{ minWidth: 0 }}>
              <label>Genre (Optional)</label>
              <input 
                list="bulk-genres-list"
                value={smartGenre} 
                onChange={e => handleGlobalChange('genre', e.target.value)} 
                style={{ width: '100%', padding: '10px', borderRadius: '4px', border: '1px solid #ccc', boxSizing: 'border-box' }}
                placeholder="Type or select Genre..."
              />
            </div>
          </div>

          {matchedPairs.length > 0 && (
            <div>
              {unmatchedUploadedImages.length > 0 && (
                <div style={{
                  background: '#fef2f2',
                  border: '1px solid #f87171',
                  borderLeft: '5px solid #dc2626',
                  borderRadius: '8px',
                  padding: '12px 16px',
                  marginBottom: '16px',
                  boxShadow: '0 1px 3px rgba(220, 38, 38, 0.1)'
                }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '8px', marginBottom: '6px' }}>
                    <span style={{ fontSize: '18px' }}>❌</span>
                    <strong style={{ color: '#991b1b', fontSize: '14px' }}>
                      Image Not Equal: Uploaded image does not match any audio file
                    </strong>
                  </div>
                  <div style={{ fontSize: '12px', color: '#b91c1c' }}>
                    <span>The following uploaded image has no matching audio file:</span>
                    <div style={{ display: 'flex', flexWrap: 'wrap', gap: '6px', marginTop: '6px' }}>
                      {unmatchedUploadedImages.map((img, idx) => (
                        <span key={idx} style={{ background: '#fee2e2', border: '1px solid #fca5a5', padding: '3px 8px', borderRadius: '4px', fontFamily: 'monospace', fontWeight: 700, color: '#991b1b' }}>
                          ❌ {img.name}
                        </span>
                      ))}
                    </div>
                  </div>
                </div>
              )}

              <DualScrollContainer minWidth={1800} style={{ border: '1px solid #eee', borderRadius: '8px' }}>
                <table className="table small" style={{ minWidth: '1800px' }}>
                  <thead>
                    <tr>
                      <th style={{ width: '110px', textAlign: 'center' }}>
                        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '6px' }}>
                          <input 
                            type="checkbox"
                            checked={matchedPairs.length > 0 && matchedPairs.every(p => p.selected !== false)}
                            onChange={(e) => {
                              const val = e.target.checked;
                              setMatchedPairs(prev => prev.map(p => ({ ...p, selected: val })));
                            }}
                            disabled={isUploading}
                            style={{ transform: 'scale(1.25)', cursor: isUploading ? 'not-allowed' : 'pointer' }}
                            title="Check / Uncheck all songs"
                          />
                          <span style={{ fontSize: '12px', fontWeight: 'bold' }}>Check</span>
                        </div>
                      </th>
                      <th>Audio File</th>
                      <th style={{ width: '240px' }}>Matched Image</th>
                      <th style={{ width: '220px' }}>Title</th>
                      <th>Actor</th>
                      <th>Heroine</th>
                      <th>Singer</th>
                      <th>Movie <span style={{color: 'red'}}>*</span></th>
                      <th>Director</th>
                      <th>Genre</th>
                      <th>Category</th>
                      <th style={{ width: '110px' }}>Year</th>
                      <th style={{ width: '80px' }}>Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {matchedPairs.map(p => (
                      <tr key={p.id}>
                        <td style={{ textAlign: 'center', verticalAlign: 'middle' }}>
                          {(() => {
                            if (p.status === 'uploading') {
                              return (
                                <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: '4px' }}>
                                  <div style={{ display: 'flex', alignItems: 'center', gap: '5px' }}>
                                    <span style={{ 
                                      width: '14px', 
                                      height: '14px', 
                                      border: '2px solid #3b82f6', 
                                      borderTopColor: 'transparent', 
                                      borderRadius: '50%', 
                                      display: 'inline-block', 
                                      animation: 'spin 0.8s linear infinite' 
                                    }} />
                                    <span style={{ fontSize: '11px', fontWeight: 'bold', color: '#2563eb' }}>{p.progress || 0}%</span>
                                  </div>
                                  <div style={{ width: '70px', height: '5px', background: '#e2e8f0', borderRadius: '3px', overflow: 'hidden' }}>
                                    <div style={{ width: `${p.progress || 0}%`, height: '100%', background: '#3b82f6', transition: 'width 0.2s ease' }} />
                                  </div>
                                </div>
                              );
                            }

                            if (p.status === 'success') {
                              return (
                                <span style={{ 
                                  display: 'inline-flex', 
                                  alignItems: 'center', 
                                  gap: '4px', 
                                  background: '#dcfce7', 
                                  color: '#166534', 
                                  padding: '4px 8px', 
                                  borderRadius: '6px', 
                                  fontWeight: 700, 
                                  fontSize: '12px' 
                                }}>
                                  ✓ Uploaded
                                </span>
                              );
                            }

                            if (p.status === 'error') {
                              return (
                                <span style={{ 
                                  display: 'inline-flex', 
                                  alignItems: 'center', 
                                  gap: '4px', 
                                  background: '#fee2e2', 
                                  color: '#dc2626', 
                                  padding: '4px 8px', 
                                  borderRadius: '6px', 
                                  fontWeight: 700, 
                                  fontSize: '12px' 
                                }} title={p.errorMessage}>
                                  ❌ Failed
                                </span>
                              );
                            }

                            return (
                              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '6px' }}>
                                <input 
                                  type="checkbox" 
                                  checked={p.selected !== false}
                                  onChange={(e) => updateMatchedPairField(p.id, 'selected', e.target.checked)}
                                  disabled={isUploading}
                                  style={{ transform: 'scale(1.3)', cursor: isUploading ? 'not-allowed' : 'pointer' }}
                                  title="Check to upload this song"
                                />
                                <span style={{ fontSize: '11px', color: p.selected !== false ? '#10b981' : '#94a3b8', fontWeight: 600 }}>
                                  {p.selected !== false ? '✓' : '—'}
                                </span>
                              </div>
                            );
                          })()}
                        </td>
                        <td>{p.audio.name}</td>
                        <td>
                          <div style={{ display: 'flex', flexDirection: 'column', gap: '6px', minWidth: '170px' }}>
                            {p.imageType === 'matched' && p.image && (
                              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', padding: '4px 6px', background: '#ecfdf5', borderRadius: '6px', border: '1px solid #a7f3d0' }}>
                                <img 
                                  src={URL.createObjectURL(p.image)} 
                                  alt="Preview" 
                                  style={{ 
                                    width: '38px', 
                                    height: '38px', 
                                    objectFit: 'cover', 
                                    borderRadius: '4px', 
                                    border: '1px solid #10b981',
                                    flexShrink: 0
                                  }} 
                                />
                                <div style={{ display: 'flex', flexDirection: 'column', minWidth: 0 }}>
                                  <span 
                                    style={{ 
                                      color: '#065f46', 
                                      fontSize: '11px', 
                                      fontWeight: 'bold', 
                                      maxWidth: '130px', 
                                      overflow: 'hidden', 
                                      textOverflow: 'ellipsis', 
                                      whiteSpace: 'nowrap' 
                                    }} 
                                    title={p.image.name}
                                  >
                                    {p.image.name}
                                  </span>
                                  <span style={{ fontSize: '10px', color: '#059669', fontWeight: 700 }}>✓ Equal Match</span>
                                </div>
                              </div>
                            )}

                            {p.imageType === 'audioCover' && p.image && (
                              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', padding: '4px 6px', background: '#f0fdf4', borderRadius: '6px', border: '1px solid #bbf7d0' }}>
                                <img 
                                  src={URL.createObjectURL(p.image)} 
                                  alt="Audio Cover" 
                                  style={{ 
                                    width: '38px', 
                                    height: '38px', 
                                    objectFit: 'cover', 
                                    borderRadius: '4px', 
                                    border: '1px solid #059669',
                                    flexShrink: 0
                                  }} 
                                />
                                <div style={{ display: 'flex', flexDirection: 'column', minWidth: 0 }}>
                                  <span 
                                    style={{ 
                                      color: '#065f46', 
                                      fontSize: '11px', 
                                      fontWeight: 'bold', 
                                      maxWidth: '130px', 
                                      overflow: 'hidden', 
                                      textOverflow: 'ellipsis', 
                                      whiteSpace: 'nowrap' 
                                    }} 
                                    title={p.image.name}
                                  >
                                    {p.image.name}
                                  </span>
                                  <span style={{ fontSize: '10px', color: '#059669', fontWeight: 700 }}>🎧 Audio Cover</span>
                                </div>
                              </div>
                            )}

                            {p.imageType === 'defaultCover' && p.image && (
                              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', padding: '4px 6px', background: '#eef2ff', borderRadius: '6px', border: '1px solid #c7d2fe' }}>
                                <img 
                                  src={URL.createObjectURL(p.image)} 
                                  alt="Default Cover" 
                                  style={{ 
                                    width: '38px', 
                                    height: '38px', 
                                    objectFit: 'cover', 
                                    borderRadius: '4px', 
                                    border: '1px solid #6366f1',
                                    flexShrink: 0
                                  }} 
                                />
                                <div style={{ display: 'flex', flexDirection: 'column', minWidth: 0 }}>
                                  <span 
                                    style={{ 
                                      color: '#4338ca', 
                                      fontSize: '11px', 
                                      fontWeight: 'bold', 
                                      maxWidth: '130px', 
                                      overflow: 'hidden', 
                                      textOverflow: 'ellipsis', 
                                      whiteSpace: 'nowrap' 
                                    }} 
                                    title={p.image.name}
                                  >
                                    {p.image.name}
                                  </span>
                                  <span style={{ fontSize: '10px', color: '#6366f1', fontWeight: 700 }}>🖼️ Default Cover</span>
                                </div>
                              </div>
                            )}

                            {p.imageType === 'manual' && p.image && (
                              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', padding: '4px 6px', background: '#ecfdf5', borderRadius: '6px', border: '1px solid #a7f3d0' }}>
                                <img 
                                  src={URL.createObjectURL(p.image)} 
                                  alt="Selected" 
                                  style={{ 
                                    width: '38px', 
                                    height: '38px', 
                                    objectFit: 'cover', 
                                    borderRadius: '4px', 
                                    border: '1px solid #10b981',
                                    flexShrink: 0
                                  }} 
                                />
                                <div style={{ display: 'flex', flexDirection: 'column', minWidth: 0 }}>
                                  <span 
                                    style={{ 
                                      color: '#065f46', 
                                      fontSize: '11px', 
                                      fontWeight: 'bold', 
                                      maxWidth: '130px', 
                                      overflow: 'hidden', 
                                      textOverflow: 'ellipsis', 
                                      whiteSpace: 'nowrap' 
                                    }} 
                                    title={p.image.name}
                                  >
                                    {p.image.name}
                                  </span>
                                  <span style={{ fontSize: '10px', color: '#059669', fontWeight: 700 }}>✓ Selected</span>
                                </div>
                              </div>
                            )}

                            {(!p.image || p.imageType === 'none') && (
                              <div style={{ display: 'flex', alignItems: 'center', gap: '8px', padding: '4px 6px' }}>
                                <div style={{ width: '36px', height: '36px', backgroundColor: '#f1f5f9', borderRadius: '4px', display: 'flex', alignItems: 'center', justifyContent: 'center', fontSize: '10px', color: '#94a3b8', border: '1px dashed #cbd5e1', flexShrink: 0 }}>None</div>
                                <span style={{ color: '#64748b', fontSize: '11px' }}>No cover</span>
                              </div>
                            )}

                            <input 
                              type="file" 
                              accept="image/*" 
                              style={{ fontSize: '11px', maxWidth: '160px' }}
                              onChange={(e) => {
                                const file = e.target.files[0];
                                if (file) {
                                  setMatchedPairs(prev => prev.map(item => item.id === p.id ? {
                                    ...item,
                                    image: file,
                                    imageType: 'manual'
                                  } : item));
                                }
                              }}
                            />
                          </div>
                        </td>
                      <td>
                        <input 
                          value={p.name} 
                          onChange={e => updateMatchedPairField(p.id, 'name', e.target.value)} 
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }} 
                        />
                      </td>
                      <td>
                        <input 
                          list="bulk-actors-list"
                          value={p.actorName || ''} 
                          onChange={e => updateMatchedPairField(p.id, 'actorName', e.target.value)}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Actor..."
                        />
                      </td>
                      <td>
                        <input 
                          list="bulk-heroines-list"
                          value={p.heroineName || ''} 
                          onChange={e => updateMatchedPairField(p.id, 'heroineName', e.target.value)}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Heroine..."
                        />
                      </td>
                      <td>
                        <input 
                          list="bulk-singers-list"
                          value={p.singerName || ''} 
                          onChange={e => updateMatchedPairField(p.id, 'singerName', e.target.value)}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Singer..."
                        />
                      </td>
                      <td>
                        <input 
                          list="bulk-movies-list"
                          value={p.movieName || ''} 
                          onChange={e => updateMatchedPairField(p.id, 'movieName', e.target.value)}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Movie..."
                        />
                      </td>
                      <td>
                        <input 
                          list="bulk-directors-list"
                          value={p.musicDirector || ''} 
                          onChange={e => updateMatchedPairField(p.id, 'musicDirector', e.target.value)}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Director..."
                        />
                      </td>
                      <td>
                        <input 
                          list="bulk-genres-list"
                          value={p.genre || ''} 
                          onChange={e => updateMatchedPairField(p.id, 'genre', e.target.value)}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Genre..."
                        />
                      </td>
                      <td>
                        <select 
                          value={p.categoryId || ''} 
                          onChange={e => updateMatchedPairField(p.id, 'categoryId', e.target.value)}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                        >
                          <option value="">None (Global)</option>
                          {categories.map(c => <option key={c.id} value={c.id}>{c.categoryName}</option>)}
                        </select>
                      </td>
                      <td>
                        <input 
                          list="bulk-years-list"
                          value={p.releaseYear || ''} 
                          onChange={e => updateMatchedPairField(p.id, 'releaseYear', e.target.value)}
                          style={{ width: '100%', padding: '6px', border: '1px solid #ccc', borderRadius: '4px' }}
                          placeholder="Year..."
                        />
                      </td>
                      <td>
                        <button 
                          className="danger small" 
                          onClick={() => setMatchedPairs(prev => prev.filter(item => item.id !== p.id))}
                        >
                          Remove
                        </button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </DualScrollContainer>
          </div>
        )}

            {uploadProgress.active && (
              <div style={{
                background: '#eff6ff',
                border: '1px solid #bfdbfe',
                borderLeft: '5px solid #3b82f6',
                borderRadius: '10px',
                padding: '16px 20px',
                marginBottom: '15px',
                boxShadow: '0 4px 12px rgba(59, 130, 246, 0.12)'
              }}>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '8px' }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                    <span style={{ 
                      width: '18px', 
                      height: '18px', 
                      border: '3px solid #3b82f6', 
                      borderTopColor: 'transparent', 
                      borderRadius: '50%', 
                      display: 'inline-block', 
                      animation: 'spin 0.8s linear infinite' 
                    }} />
                    <div>
                      <strong style={{ color: '#1e40af', fontSize: '14px' }}>
                        Uploading Song {uploadProgress.currentIndex} of {uploadProgress.totalCount}:
                      </strong>
                      <span style={{ color: '#2563eb', marginLeft: '6px', fontWeight: 700, fontSize: '14px' }}>
                        {uploadProgress.currentSongName}
                      </span>
                    </div>
                  </div>
                  <div style={{ fontSize: '16px', fontWeight: 'bold', color: '#1d4ed8' }}>
                    {uploadProgress.songPercent}%
                  </div>
                </div>

                <div style={{ width: '100%', height: '10px', background: '#dbeafe', borderRadius: '5px', overflow: 'hidden', marginBottom: '8px' }}>
                  <div style={{ 
                    width: `${uploadProgress.songPercent}%`, 
                    height: '100%', 
                    background: 'linear-gradient(90deg, #3b82f6 0%, #1d4ed8 100%)', 
                    borderRadius: '5px',
                    transition: 'width 0.2s ease'
                  }} />
                </div>

                <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: '12px', color: '#475569' }}>
                  <span>Overall Upload Progress: <strong style={{ color: '#1d4ed8' }}>{uploadProgress.totalPercent}%</strong></span>
                  <span>{uploadProgress.currentIndex} / {uploadProgress.totalCount} songs</span>
                </div>
              </div>
            )}

            <button 
              className="primary" 
              onClick={handleSmartUpload} 
              disabled={isUploading || matchedPairs.filter(p => p.selected !== false).length === 0} 
              style={{ 
                width: '100%', 
                padding: '16px', 
                fontWeight: '700', 
                fontSize: '15px',
                background: isUploading ? '#3b82f6' : 'var(--primary)',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                gap: '10px'
              }}
            >
              {isUploading ? (
                <>
                  <span style={{ 
                    width: '18px', 
                    height: '18px', 
                    border: '3px solid #ffffff', 
                    borderTopColor: 'transparent', 
                    borderRadius: '50%', 
                    display: 'inline-block', 
                    animation: 'spin 0.8s linear infinite' 
                  }} />
                  <span>Uploading {uploadProgress.currentIndex} of {uploadProgress.totalCount}: {uploadProgress.currentSongName} ({uploadProgress.songPercent}%)</span>
                </>
              ) : (
                `Sync and Upload ${matchedPairs.filter(p => p.selected !== false).length} Songs`
              )}
            </button>
          </div>
        </section>

        <datalist id="bulk-actors-list">
          {attributes.filter(a => a.type === 'Actor').map(a => <option key={a.id} value={a.name} />)}
        </datalist>
        <datalist id="bulk-heroines-list">
          {attributes.filter(a => a.type === 'Heroine').map(a => <option key={a.id} value={a.name} />)}
        </datalist>
        <datalist id="bulk-singers-list">
          {attributes.filter(a => a.type === 'Singer').map(a => <option key={a.id} value={a.name} />)}
        </datalist>
        <datalist id="bulk-movies-list">
          {attributes.filter(a => a.type === 'Movie').map(a => <option key={a.id} value={a.name} />)}
        </datalist>
        <datalist id="bulk-directors-list">
          {attributes.filter(a => a.type === 'MusicDirector').map(a => <option key={a.id} value={a.name} />)}
        </datalist>
        <datalist id="bulk-genres-list">
          {attributes.filter(a => a.type === 'Genre').map(a => <option key={a.id} value={a.name} />)}
        </datalist>
        <datalist id="bulk-years-list">
          {Array.from({length: 40}, (_, i) => new Date().getFullYear() - i).map(year => (
            <option key={year} value={year} />
          ))}
        </datalist>
      </div>
  );
}
