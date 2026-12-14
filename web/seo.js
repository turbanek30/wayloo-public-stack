(() => {
  'use strict';
  const dataElement = document.getElementById('seo-data');
  if (!dataElement) return;
  const data = JSON.parse(dataElement.textContent);
  const hostname = value => { try { return new URL(value).hostname; } catch { return ''; } };
  const params = new URLSearchParams(location.search);
  const cleanPath = value => /^\/[a-z]{2}\/[a-z0-9-]+\/[a-z0-9/-]+$|^\/toilet\/[a-z0-9-]+$/.test(value || '') ? value : '';
  let measurement = null;
  const pending = new Set();
  const analyticsAllowed = () => Boolean(data.telemetryAppId && window.loocationConsent?.allowsAnalytics());
  function stopMeasurement() {
    measurement = null;
    pending.forEach(controller => controller.abort());
    pending.clear();
    try {
      sessionStorage.removeItem('loocation.seo.visit');
      sessionStorage.removeItem('loocation.seo.attribution');
    } catch { /* Restricted storage must not affect the map. */ }
  }
  function startMeasurement() {
    // All attribution access, storage and identity creation happen after opt-in.
    const referrer = hostname(document.referrer);
    const now = Date.now();
    let attribution = { landing: data.path, referrer,
      source: (params.get('utm_source') || (/google\./.test(referrer) ? 'google' : referrer || 'direct')).slice(0, 80),
      medium: (params.get('utm_medium') || (/google\./.test(referrer) ? 'organic' : referrer ? 'referral' : 'direct')).slice(0, 40) };
    try {
      const saved = JSON.parse(sessionStorage.getItem('loocation.seo.attribution') || 'null');
      const savedIsCurrent = saved?.savedAt > now - 30 * 60 * 1000;
      if (savedIsCurrent && (data.pageType === 'map' || (!params.has('utm_source') && referrer === hostname(location.origin)))) attribution = saved;
      if (data.pageType === 'map') {
        attribution.landing = cleanPath(params.get('seo_landing')) || cleanPath(attribution.landing);
        data.location = attribution.landing.startsWith('/toilet/') ? 'toilet' : attribution.landing.split('/').slice(1, 3).join('/') || 'map';
      }
      sessionStorage.setItem('loocation.seo.attribution', JSON.stringify({ ...attribution, savedAt: now }));
    } catch { /* Storage restrictions do not affect navigation or the map. */ }
    let session = crypto.randomUUID();
    let expiresAt = now + 30 * 60 * 1000;
    try {
      const visit = JSON.parse(sessionStorage.getItem('loocation.seo.visit') || 'null');
      if (visit?.expiresAt > now && /^[a-f0-9-]{36}$/.test(visit.id)) { session = visit.id; expiresAt = visit.expiresAt; }
      else sessionStorage.setItem('loocation.seo.visit', JSON.stringify({ id: session, expiresAt }));
    } catch { /* Fall back to a per-page visit. */ }
    const anonymousUser = crypto.subtle.digest('SHA-256', new TextEncoder().encode(session)).then(buffer =>
      [...new Uint8Array(buffer)].map(byte => byte.toString(16).padStart(2, '0')).join(''));
    return { attribution, session, anonymousUser, expiresAt };
  }
  async function signal(type, extra = {}) {
    if (!analyticsAllowed()) { stopMeasurement(); return; }
    if (!measurement || measurement.expiresAt <= Date.now()) measurement = startMeasurement();
    const active = measurement;
    const { attribution, session } = active;
    const payload = { page_type: data.pageType, location: data.location, path: data.path,
      landing_page: attribution.landing, source: attribution.source, medium: attribution.medium,
      referrer_host: attribution.referrer, ...extra };
    window.dispatchEvent(new CustomEvent('loocation:seo-event', { detail: { type, payload } }));
    let controller;
    try {
      const clientUser = await active.anonymousUser;
      // A withdrawal while hashing must also cancel the pending signal.
      if (!analyticsAllowed()) { stopMeasurement(); return; }
      if (measurement !== active) return;
      controller = new AbortController();
      pending.add(controller);
      await fetch('https://nom.telemetrydeck.com/v2/', { method: 'POST', keepalive: true, signal: controller.signal,
        headers: { 'Content-Type': 'application/json' }, body: JSON.stringify([{
          appID: data.telemetryAppId, clientUser, sessionID: session,
          type, telemetryClientVersion: 'LooCationWeb 1.0', payload,
          isTestMode: location.origin !== data.origin
        }]) });
    } catch { /* Analytics failures never block a useful action. */ }
    finally { if (controller) pending.delete(controller); }
  }
  window.loocationSEO = { signal };
  function consentChanged() {
    if (!analyticsAllowed()) stopMeasurement();
    else if (!measurement) signal(data.pageType === 'map' ? 'seo.map_view' : 'seo.page_view');
  }
  window.addEventListener('loocation:consent-change', consentChanged);
  consentChanged();
  document.addEventListener('click', event => {
    const action = event.target instanceof Element ? event.target.closest('[data-seo-event]') : null;
    if (action) signal(action.dataset.seoEvent);
  });
  const button = document.getElementById('load-map');
  button?.addEventListener('click', async () => {
    button.disabled = true;
    button.textContent = 'Loading map…';
    try {
      const style = document.createElement('link');
      style.rel = 'stylesheet'; style.href = '/vendor/leaflet/leaflet.css';
      style.integrity = 'sha256-p4NxAoJBhIIN+hmNHrzRCf9tD/miZyoHS5obTRR9BMY='; style.crossOrigin = '';
      document.head.appendChild(style);
      await new Promise((resolve, reject) => {
        const script = document.createElement('script');
        script.src = '/vendor/leaflet/leaflet.js';
        script.integrity = 'sha256-20nQCchB9co0qIjJZRGuk2/Z9VM+kNiyxNV1lvTlZBo='; script.crossOrigin = '';
        script.onload = resolve; script.onerror = reject; document.head.appendChild(script);
      });
      document.getElementById('seo-map').replaceChildren();
      const map = L.map('seo-map').setView([data.lat, data.lng], data.zoom);
      L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
        attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors | Restroom data: OSM (ODbL) and open data, <a href="/terms#data-sources">sources</a>', maxZoom: 19
      }).addTo(map);
      data.toilets.forEach(toilet => {
        const link = document.createElement('a');
        link.href = `#${toilet.anchor}`; link.textContent = toilet.name;
        link.dataset.seoEvent = 'seo.toilet_result_click';
        L.marker([toilet.lat, toilet.lng]).addTo(map).bindPopup(link);
      });
      if (data.toilets.length > 1) map.fitBounds(data.toilets.map(t => [t.lat, t.lng]), { padding: [25, 25], maxZoom: data.zoom });
      map.on('dragend zoomend', () => signal('seo.map_interaction'));
      button.textContent = 'Map loaded'; signal('seo.map_load');
    } catch {
      button.disabled = false; button.textContent = 'Retry loading map';
      document.getElementById('seo-map').textContent = 'The map could not load. The toilet list and directions below are still available.';
    }
  });
})();
