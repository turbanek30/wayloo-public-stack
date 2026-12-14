(() => {
  'use strict';
  const params = new URLSearchParams(location.search);
  const landing = params.get('seo_landing') || '';
  const back = document.querySelector('.nav-back');
  if (back && /^\/(?:[a-z]{2}\/[a-z0-9-]+(?:\/[a-z0-9-]+)+|toilet\/[a-z0-9-]+)$/.test(landing)) {
    back.href = landing;
    back.textContent = '← Back to results';
  }
  const number = (name, fallback, min, max) => {
    const value = params.has(name) ? Number(params.get(name)) : NaN;
    return Number.isFinite(value) && value >= min && value <= max ? value : fallback;
  };
  const map = L.map('map').setView([number('lat', 20, -85, 85), number('lng', 0, -180, 180)], number('zoom', 2, 2, 19));
  L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
    attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors | Restroom data: OSM (ODbL) and open data, <a href="/terms#data-sources">sources</a>', maxZoom: 19
  }).addTo(map);
  const markers = L.layerGroup().addTo(map);
  let controller, timer, generation = 0;
  async function loadToilets() {
    controller?.abort(); controller = new AbortController();
    const current = ++generation;
    const bounds = map.getBounds();
    const query = new URLSearchParams({ minLat: Math.max(-90, bounds.getSouth()).toFixed(5),
      maxLat: Math.min(90, bounds.getNorth()).toFixed(5), minLng: Math.max(-180, bounds.getWest()).toFixed(5),
      maxLng: Math.min(180, bounds.getEast()).toFixed(5), zoom: String(map.getZoom()) });
    try {
      const response = await fetch(`/map-data?${query}`, { signal: controller.signal });
      if (!response.ok) throw new Error('Map data unavailable');
      const payload = await response.json();
      if (current !== generation) return;
      document.getElementById('map-data-notice')?.remove();
      markers.clearLayers();
      payload.features.forEach(feature => {
        if (feature.kind === 'cluster') {
          // A teal badge with the number of toilets in it (styled in map.css), keyboard-focusable, zooms in on click.
          const count = Number(feature.count) || 0;
          const badge = document.createElement('span');
          badge.textContent = count >= 10000 ? `${Math.round(count / 1000)}k` : count >= 1000 ? `${(count / 1000).toFixed(1).replace(/\.0$/, '')}k` : String(count);
          const size = count >= 1000 ? 48 : 40;
          L.marker([feature.lat, feature.lng], { icon: L.divIcon({ className: 'map-cluster', html: badge, iconSize: [size, size] }), title: `${count} toilets. Zoom in.` })
            .addTo(markers).on('click', () => map.setView([feature.lat, feature.lng], Math.min(19, map.getZoom() + 2)));
          return;
        }
        const toilet = feature.toilet;
        const popup = document.createElement('div');
        const title = document.createElement('strong'); title.textContent = toilet.name || 'Public toilet'; popup.appendChild(title);
        const fee = document.createElement('p'); fee.textContent = toilet.price || 'Fee not confirmed'; popup.appendChild(fee);
        const directions = document.createElement('a'); directions.textContent = 'Get directions';
        directions.href = `https://www.google.com/maps/dir/?api=1&destination=${Number(feature.lat)},${Number(feature.lng)}&travelmode=walking`;
        directions.target = '_blank'; directions.rel = 'noopener noreferrer'; directions.dataset.seoEvent = 'seo.directions_click'; popup.appendChild(directions);
        L.marker([feature.lat, feature.lng]).addTo(markers).bindPopup(popup).on('click', () => window.loocationSEO?.signal('seo.toilet_result_click'));
      });
    } catch (error) {
      if (error.name !== 'AbortError') {
        console.warn('Map data could not load', error);
        let notice = document.getElementById('map-data-notice');
        if (!notice) { notice = document.createElement('div'); notice.id = 'map-data-notice'; notice.setAttribute('role', 'status'); document.getElementById('map').appendChild(notice); }
        notice.textContent = 'Toilet data could not load. Move the map to retry.';
        notice.style.cssText = 'position:absolute;bottom:25px;left:10px;z-index:1000;background:white;padding:12px;border-radius:8px';
      }
    }
  }
  map.on('moveend', () => { clearTimeout(timer); timer = setTimeout(loadToilets, 250); window.loocationSEO?.signal('seo.map_interaction'); });
  loadToilets();
})();
