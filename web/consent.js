(() => {
  'use strict';
  const key = 'wayloo.analytics.consent';
  const version = 1;
  const banner = document.getElementById('analytics-consent');
  const status = document.getElementById('analytics-consent-status');
  const settings = [...document.querySelectorAll('[data-consent-settings]')];
  let memoryOnly = false;
  let returnFocus = null;

  function valid(value) {
    return value?.version === version && typeof value.analytics === 'boolean'
      && Number.isFinite(value.updatedAt) && value.updatedAt <= Date.now()
      && Number.isFinite(value.expiresAt) && value.expiresAt > Date.now();
  }
  function savedChoice() {
    try {
      const saved = JSON.parse(localStorage.getItem(key) || 'null');
      return valid(saved) ? saved : null;
    } catch { return null; }
  }
  let choice = savedChoice();
  function currentChoice() {
    if (!memoryOnly) choice = savedChoice();
    return valid(choice) ? choice : null;
  }
  function allowsAnalytics() {
    return currentChoice()?.analytics === true && navigator.doNotTrack !== '1'
      && navigator.globalPrivacyControl !== true;
  }
  function clearAnalytics() {
    try {
      sessionStorage.removeItem('loocation.seo.visit');
      sessionStorage.removeItem('loocation.seo.attribution');
    } catch { /* Restricted storage must not affect the website. */ }
  }
  function updateStatus() {
    if (!status) return;
    status.textContent = navigator.doNotTrack === '1' || navigator.globalPrivacyControl === true
      ? 'Analytics is off because of your browser privacy preference.'
      : currentChoice() ? `Analytics is currently ${allowsAnalytics() ? 'allowed' : 'off'}.` : '';
  }
  function notify() {
    const analytics = allowsAnalytics();
    if (!analytics) clearAnalytics();
    updateStatus();
    window.dispatchEvent(new CustomEvent('loocation:consent-change', { detail: { analytics } }));
  }
  function choose(analytics) {
    const now = new Date();
    const expiry = new Date(now);
    expiry.setMonth(expiry.getMonth() + 6);
    choice = { version, analytics, updatedAt: now.getTime(), expiresAt: expiry.getTime() };
    try { localStorage.setItem(key, JSON.stringify(choice)); memoryOnly = false; }
    catch { memoryOnly = true; /* Remember only for this page if storage is unavailable. */ }
    if (banner) banner.hidden = true;
    notify();
    if (returnFocus?.isConnected) returnFocus.focus();
    returnFocus = null;
  }

  window.loocationConsent = { allowsAnalytics };
  banner?.querySelector('[data-consent-allow]')?.addEventListener('click', () => choose(true));
  banner?.querySelector('[data-consent-reject]')?.addEventListener('click', () => choose(false));
  settings.forEach(button => {
    button.hidden = false;
    button.addEventListener('click', () => {
      if (!banner) return;
      returnFocus = button;
      updateStatus();
      banner.hidden = false;
      banner.querySelector('[data-consent-reject]')?.focus();
    });
  });
  function refresh() {
    if (banner) banner.hidden = Boolean(currentChoice());
    notify();
  }
  window.addEventListener('storage', event => {
    if (event.key === key || event.key === null) { memoryOnly = false; refresh(); }
  });
  window.addEventListener('focus', refresh);
  document.addEventListener('visibilitychange', () => { if (!document.hidden) refresh(); });
  refresh();
})();
