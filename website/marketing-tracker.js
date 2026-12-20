/*
 * Ech El Bee consent-aware site marketing tracker.
 * Records anonymous page and contact events only after Analytics consent.
 * Add ?ebMarketingDebug=1 to a page to show a temporary delivery status panel.
 */
(() => {
  if (window.__ebMarketingTrackerLoaded) return;
  window.__ebMarketingTrackerLoaded = true;

  const visitorKey = 'eb_marketing_visitor_id';
  const attributionKey = 'eb_marketing_attribution';
  const debugEnabled = new URLSearchParams(window.location.search).get('ebMarketingDebug') === '1';
  const debugStorageKey = 'eb_marketing_tracker_debug';
  let started = false;
  let listenersAttached = false;
  let visitorId = '';
  let attribution = {};
  let debugPanel = null;

  const cookie = name => {
    const item = document.cookie.split('; ').find(row => row.startsWith(name + '='));
    if (!item) return '';
    try { return decodeURIComponent(item.slice(name.length + 1)); } catch (_) { return item.slice(name.length + 1); }
  };
  const analyticsAllowed = () => {
    try {
      const value = JSON.parse(cookie('cookieadmin_consent') || 'null');
      return !!value && value.reject !== true && value.reject !== 'true' &&
        (value.accept === true || value.accept === 'true' || value.analytics === true || value.analytics === 'true');
    } catch (_) { return false; }
  };
  const safeText = (value, limit) => String(value || '').replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, limit);
  const pagePath = () => window.location.pathname.slice(0, 490) || '/';
  const cleanReferrer = () => {
    try {
      const host = document.referrer ? new URL(document.referrer).hostname : '';
      return /(^|\.)echelbee\.in$/i.test(host) ? '' : host.slice(0, 250);
    } catch (_) { return ''; }
  };
  const readAttribution = () => {
    const params = new URLSearchParams(window.location.search);
    const names = ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term'];
    const current = {};
    names.forEach(name => { if (params.has(name)) current[name] = safeText(params.get(name), name === 'utm_campaign' || name === 'utm_content' || name === 'utm_term' ? 180 : 120); });
    try {
      const saved = JSON.parse(sessionStorage.getItem(attributionKey) || '{}');
      const merged = Object.assign({}, saved, current);
      if (Object.keys(current).length) sessionStorage.setItem(attributionKey, JSON.stringify(merged));
      return merged;
    } catch (_) { return current; }
  };
  const id = () => {
    let value = '';
    try { value = localStorage.getItem(visitorKey) || ''; } catch (_) { /* use an in-memory ID */ }
    if (!/^[a-f0-9-]{36}$/i.test(value)) {
      value = window.crypto && crypto.randomUUID ? crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, c => {
        const r = Math.random() * 16 | 0;
        return (c === 'x' ? r : (r & 3 | 8)).toString(16);
      });
      try { localStorage.setItem(visitorKey, value); } catch (_) { /* session continues without persistent storage */ }
    }
    document.cookie = visitorKey + '=' + encodeURIComponent(value) + '; Path=/; Max-Age=15552000; SameSite=Lax' + (location.protocol === 'https:' ? '; Secure' : '');
    return value;
  };
  const clearId = () => {
    try { localStorage.removeItem(visitorKey); } catch (_) { /* storage may be disabled */ }
    try { sessionStorage.removeItem(attributionKey); } catch (_) { /* storage may be disabled */ }
    document.cookie = visitorKey + '=; Path=/; Max-Age=0; SameSite=Lax' + (location.protocol === 'https:' ? '; Secure' : '');
  };
  const debugText = (state, code) => {
    if (state === 'consent-required') return 'Waiting for Analytics consent. No visit is counted yet.';
    if (state === 'consent-denied') return 'Analytics consent is off. No visit was sent.';
    if (state === 'sending') return 'Consent is active. Sending pageview…';
    if (state === 'recorded') return 'Pageview received by the website server.';
    if (state === 'server-ignored') return 'The server did not accept this pageview (HTTP ' + code + ').';
    if (state === 'http-error') return 'The server could not save this pageview (HTTP ' + code + ').';
    if (state === 'invalid-response') return 'The server response did not confirm that the pageview was saved.';
    if (state === 'network-error') return 'The browser could not reach the tracking endpoint.';
    return 'Checking website tracking…';
  };
  const ensureDebugPanel = () => {
    if (!debugEnabled || debugPanel || !document.body) return;
    debugPanel = document.createElement('div');
    debugPanel.setAttribute('role', 'status');
    debugPanel.setAttribute('aria-live', 'polite');
    Object.assign(debugPanel.style, {
      position: 'fixed', right: '12px', bottom: '12px', zIndex: '2147483647',
      maxWidth: 'min(420px, calc(100vw - 24px))', padding: '12px 16px',
      borderRadius: '12px', background: '#172522', color: '#fff',
      boxShadow: '0 8px 28px rgba(0,0,0,.28)', font: '14px/1.45 system-ui, sans-serif'
    });
    document.body.appendChild(debugPanel);
  };
  const report = (state, code = null) => {
    const result = { state, code, at: new Date().toISOString() };
    window.__ebMarketingTrackerStatus = result;
    if (debugEnabled) {
      try { sessionStorage.setItem(debugStorageKey, JSON.stringify(result)); } catch (_) { /* debug display remains in memory */ }
      ensureDebugPanel();
      if (debugPanel) debugPanel.textContent = 'Ech El Bee tracking check · ' + debugText(state, code);
    }
    if (['server-ignored', 'http-error', 'invalid-response', 'network-error'].includes(state)) {
      console.warn('[Ech El Bee tracker] pageview was not confirmed', { state, status: code });
    }
  };

  const post = async payload => {
    if (!analyticsAllowed()) {
      report('consent-denied');
      return;
    }
    try {
      const response = await fetch('/track.php', {
        method: 'POST', credentials: 'same-origin', keepalive: true,
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(Object.assign({ visitorId, page: pagePath(), referrer: cleanReferrer() }, attribution, payload))
      });
      if (response.status === 204) { report('server-ignored', response.status); return; }
      if (!response.ok) { report('http-error', response.status); return; }
      const data = await response.json().catch(() => null);
      if (!data || data.ok !== true) { report('invalid-response', response.status); return; }
      report('recorded', response.status);
    } catch (_) {
      report('network-error');
    }
  };

  // Count only accepted website enquiries. Read just the form category and the
  // server's success flag; customer fields and message text never enter analytics.
  const installLeadTracking = () => {
    if (window.__ebLeadFetchTracking || typeof window.fetch !== 'function') return;
    window.__ebLeadFetchTracking = true;
    const originalFetch = window.fetch.bind(window);
    window.fetch = async function (input, init) {
      const response = await originalFetch(input, init);
      try {
        const url = new URL(typeof input === 'string' || input instanceof URL ? input : input.url, location.href);
        const method = String((init && init.method) || (input && input.method) || 'GET').toUpperCase();
        const body = init && init.body;
        if (url.origin !== location.origin || !/\/send_email\.php$/i.test(url.pathname) || method !== 'POST' || !body) return response;
        let formType = '';
        if (body instanceof FormData) formType = String(body.get('form_type') || '').toLowerCase();
        else if (body instanceof URLSearchParams) formType = String(body.get('form_type') || '').toLowerCase();
        else return response;
        response.clone().json().then(result => {
          if (!analyticsAllowed() || !result || result.success !== true) return;
          const eventType = formType === 'service_call' ? 'service_lead' : 'contact_lead';
          post({ eventType });
          if (typeof window.gtag === 'function') {
            window.gtag('event', 'generate_lead', {
              page_location: location.origin + pagePath(),
              lead_type: eventType === 'service_lead' ? 'service_request' : 'contact'
            });
          }
        }).catch(() => {});
      } catch (_) { /* preserve the original form response */ }
      return response;
    };
  };

  const attachAttribution = form => {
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
  const handleSubmit = event => {
    if (analyticsAllowed() && event.target instanceof HTMLFormElement) attachAttribution(event.target);
  };
  const handleClick = event => {
    if (!analyticsAllowed() || !event.target || typeof event.target.closest !== 'function') return;
    const control = event.target.closest('a[href],button[data-marketing-event]');
    if (!control) return;
    const href = (control.getAttribute('href') || '').trim().toLowerCase();
    let eventType = control.getAttribute('data-marketing-event') || '';
    if (!eventType && href.startsWith('tel:')) eventType = 'phone_click';
    else if (!eventType && (/wa\.me|whatsapp\.com/.test(href))) eventType = 'whatsapp_click';
    else if (!eventType && href.startsWith('mailto:')) eventType = 'email_click';
    else if (!eventType && (/contact|quote|enquir|service-call/.test(href))) eventType = 'cta_click';
    if (['phone_click','whatsapp_click','email_click','cta_click'].includes(eventType)) post({ eventType });
  };
  const start = () => {
    if (!analyticsAllowed()) { clearId(); report('consent-required'); return; }
    if (started) return;
    started = true;
    installLeadTracking();
    visitorId = id();
    attribution = readAttribution();
    if (!listenersAttached) {
      document.querySelectorAll('form').forEach(attachAttribution);
      document.addEventListener('submit', handleSubmit, true);
      document.addEventListener('click', handleClick, true);
      listenersAttached = true;
    }
    report('sending');
    post({});
  };
  const consentSaved = () => {
    if (analyticsAllowed()) start();
    else {
      started = false;
      visitorId = '';
      attribution = {};
      clearId();
      report('consent-denied');
    }
  };

  // CookieAdmin saves consent without necessarily reloading the current page.
  // Wrap its save callback so a first-page visit starts as soon as consent is saved.
  const saveConsent = window.cookieadmin_save_consent_cookie;
  if (typeof saveConsent === 'function' && !saveConsent.__ebMarketingWrapped) {
    const wrapped = function (...args) {
      const result = saveConsent.apply(this, args);
      consentSaved();
      return result;
    };
    wrapped.__ebMarketingWrapped = true;
    window.cookieadmin_save_consent_cookie = wrapped;
  }
  window.addEventListener('cookieadmin_consent_chng', consentSaved);
  start();
})();
