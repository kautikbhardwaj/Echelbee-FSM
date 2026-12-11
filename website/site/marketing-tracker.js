/*
 * Ech El Bee privacy-aware marketing tracker.
 * First-party conversion attribution starts only after analytics consent. The
 * site's existing CookieAdmin-controlled Google tag owns GA4 page views.
 * Page URLs are limited to public paths and safe campaign tags; form contents are
 * never inspected or sent to either analytics destination.
 */
(() => {
  if (window.__ebMarketingTrackerLoaded) return;
  window.__ebMarketingTrackerLoaded = true;

  // Share the visitor ID already used by the site's first-party pageview tracker.
  const visitorKey = 'eb_analytics_visitor_id';
  const attributionKey = 'eb_marketing_attribution';
  let active = false;
  let visitorId = '';
  let attribution = {};
  let consentPoll = null;
  let consentPollsLeft = 0;

  const cookie = name => {
    const item = document.cookie.split('; ').find(row => row.startsWith(name + '='));
    if (!item) return '';
    try { return decodeURIComponent(item.slice(name.length + 1)); } catch (_) { return item.slice(name.length + 1); }
  };
  const consentState = () => {
    try {
      const value = JSON.parse(cookie('cookieadmin_consent') || 'null');
      if (!value || typeof value !== 'object') return 'unknown';
      if (value.reject === true || value.reject === 'true') return 'denied';
      if (value.accept === true || value.accept === 'true' || value.analytics === true || value.analytics === 'true') return 'granted';
      return 'denied';
    } catch (_) { return 'unknown'; }
  };
  const safeText = (value, limit) => String(value || '').replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, limit);
  const pagePath = () => window.location.pathname.slice(0, 490) || '/';
  const cleanReferrer = () => {
    try {
      const host = document.referrer ? new URL(document.referrer).hostname : '';
      return /(^|\.)echelbee\.in$/i.test(host) ? '' : host.slice(0, 250);
    } catch (_) { return ''; }
  };
  const cleanCampaign = (name, value) => {
    const limit = name === 'utm_source' || name === 'utm_medium' ? 120 : 180;
    const clean = safeText(value, limit);
    if (!clean || /@|\b\d{9,}\b/.test(clean)) return '';
    return /^[a-z0-9._%+\-/ ]+$/i.test(clean) ? clean : '';
  };
  const readAttribution = () => {
    const params = new URLSearchParams(window.location.search);
    const names = ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term'];
    const current = {};
    names.forEach(name => {
      if (params.has(name)) {
        const value = cleanCampaign(name, params.get(name));
        if (value) current[name] = value;
      }
    });
    try {
      const saved = JSON.parse(sessionStorage.getItem(attributionKey) || '{}');
      const merged = Object.assign({}, saved, current);
      if (Object.keys(current).length) sessionStorage.setItem(attributionKey, JSON.stringify(merged));
      return merged;
    } catch (_) { return current; }
  };
  const safePageLocation = () => {
    const url = new URL(window.location.href);
    const safeParams = new URLSearchParams();
    ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term'].forEach(name => {
      if (attribution[name]) safeParams.set(name, attribution[name]);
    });
    return url.origin + pagePath() + (safeParams.size ? '?' + safeParams.toString() : '');
  };
  const getVisitorId = () => {
    let value = localStorage.getItem(visitorKey) || '';
    if (!/^[a-f0-9-]{36}$/i.test(value)) {
      value = window.crypto && crypto.randomUUID ? crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, c => {
        const r = Math.random() * 16 | 0;
        return (c === 'x' ? r : (r & 3 | 8)).toString(16);
      });
      localStorage.setItem(visitorKey, value);
    }
    document.cookie = visitorKey + '=' + encodeURIComponent(value) + '; Path=/; Max-Age=15552000; SameSite=Lax' + (location.protocol === 'https:' ? '; Secure' : '');
    return value;
  };
  const clearVisitorData = () => {
    localStorage.removeItem(visitorKey);
    sessionStorage.removeItem(attributionKey);
    document.cookie = visitorKey + '=; Path=/; Max-Age=0; SameSite=Lax' + (location.protocol === 'https:' ? '; Secure' : '');
  };
  const post = payload => {
    if (!active) return Promise.resolve();
    return fetch('/track.php', {
      method: 'POST', credentials: 'same-origin', keepalive: true,
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(Object.assign({ visitorId, page: pagePath(), referrer: cleanReferrer() }, attribution, payload))
    }).catch(() => {});
  };
  const sendGa = (name, params = {}) => {
    if (!active || typeof window.gtag !== 'function') return;
    window.gtag('event', name, params);
  };
  const removeGoogleCookies = () => {
    const names = document.cookie.split(';').map(part => part.trim().split('=')[0]).filter(name => /^_ga(?:_|$)/.test(name));
    const domains = ['', location.hostname, '.' + location.hostname, '.echelbee.in'];
    names.forEach(name => domains.forEach(domain => {
      document.cookie = name + '=; Path=/; Max-Age=0; SameSite=Lax' + (domain ? '; Domain=' + domain : '') + (location.protocol === 'https:' ? '; Secure' : '');
    }));
  };
  const stopTracking = () => {
    if (active) {
      active = false;
      if (typeof window.gtag === 'function') window.gtag('consent', 'update', { analytics_storage: 'denied' });
      const script = document.getElementById('eb-ga4-script');
      if (script) script.remove();
      removeGoogleCookies();
    }
    visitorId = '';
    attribution = {};
    clearVisitorData();
  };
  const attachAttribution = form => {
    if (!active || !(form instanceof HTMLFormElement)) return;
    const values = Object.assign({ eb_page: pagePath(), eb_referrer: cleanReferrer() }, attribution);
    Object.keys(values).forEach(key => {
      const name = key.startsWith('utm_') ? 'eb_' + key : key;
      let input = form.querySelector('input[name="' + name + '"]');
      if (!input) {
        input = document.createElement('input');
        input.type = 'hidden'; input.name = name;
        form.appendChild(input);
      }
      input.value = safeText(values[key], 250);
    });
  };
  const startTracking = () => {
    if (active) return;
    active = true;
    visitorId = getVisitorId();
    attribution = readAttribution();
    // The existing first-party pageview script records the visit once. This
    // script records conversion actions and attaches attribution to forms.
    document.querySelectorAll('form').forEach(attachAttribution);
  };
  const syncConsent = () => {
    const state = consentState();
    if (state === 'granted') startTracking();
    else if (state === 'denied') stopTracking();
    if (state !== 'unknown' && consentPoll) {
      clearInterval(consentPoll);
      consentPoll = null;
    }
  };
  const watchConsent = () => {
    if (consentPoll) clearInterval(consentPoll);
    consentPollsLeft = 120;
    consentPoll = setInterval(() => {
      syncConsent();
      consentPollsLeft -= 1;
      if (consentPollsLeft <= 0 && consentPoll) {
        clearInterval(consentPoll);
        consentPoll = null;
      }
    }, 500);
  };

  document.querySelectorAll('form').forEach(attachAttribution);
  document.addEventListener('submit', event => attachAttribution(event.target), true);
  document.addEventListener('click', event => {
    // CookieAdmin writes its consent cookie after button actions; check after it settles.
    watchConsent();
    [0, 150, 500, 1200].forEach(delay => window.setTimeout(syncConsent, delay));
    if (!active) return;
    const control = event.target.closest('a[href],button[data-marketing-event]');
    if (!control) return;
    const href = (control.getAttribute('href') || '').trim().toLowerCase();
    let eventType = control.getAttribute('data-marketing-event') || '';
    if (!eventType && href.startsWith('tel:')) eventType = 'phone_click';
    else if (!eventType && (/wa\.me|whatsapp\.com/.test(href))) eventType = 'whatsapp_click';
    else if (!eventType && href.startsWith('mailto:')) eventType = 'email_click';
    else if (!eventType && (/contact|quote|enquir|service-call/.test(href))) eventType = 'cta_click';
    if (['phone_click', 'whatsapp_click', 'email_click', 'cta_click'].includes(eventType)) {
      post({ eventType });
      sendGa(eventType, { page_location: safePageLocation() });
    }
  }, true);
  document.addEventListener('visibilitychange', syncConsent);
  window.addEventListener('pageshow', syncConsent);
  syncConsent();
  if (consentState() === 'unknown') watchConsent();
})();
