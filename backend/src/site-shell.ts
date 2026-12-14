import { APP_LINKS } from './seo/config'

// Fonts are self-hosted (web/fonts): loading them from Google Fonts would send every
// visitor's IP address to Google without consent.
export const SITE_HEAD = `<link rel="icon" href="/icon-96.png" sizes="96x96" type="image/png">
  <link rel="apple-touch-icon" href="/apple-touch-icon.png">
  <link rel="stylesheet" href="/fonts/fonts.css">
  <link rel="stylesheet" href="/site.css"><script src="/consent.js" defer></script><script src="/site.js" defer></script>`

const links = [
  ['features', '/#features', 'Features'],
  ['map', '/map', 'Map'],
  ['london', '/uk/london/public-toilets', 'London'],
  ['california', '/us/california/public-toilets', 'California'],
  ['new-york', '/us/new-york/public-toilets', 'New York'],
  ['privacy', '/privacy', 'Privacy'],
  ['terms', '/terms', 'Terms'],
  ['support', '/support', 'Support'],
] as const

const svg = (viewBox: string, body: string) => `<svg class="brand-icon" viewBox="${viewBox}" fill="currentColor" aria-hidden="true">${body}</svg>`
const outline = (body: string) => `<svg class="brand-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${body}</svg>`

export const BRAND_ICONS = {
  apple: svg('0 0 24 28', '<path d="M20.08 14.84c-.03-3.22 2.63-4.77 2.75-4.84-1.5-2.19-3.83-2.49-4.65-2.52-1.97-.2-3.870 1.17-4.870 1.17-1.010 0-2.560-1.140-4.210-1.110-2.150.03-4.140 1.250-5.250 3.160-2.250 3.900-.580 9.660 1.610 12.820 1.070 1.540 2.340 3.270 4.010 3.210 1.620-.070 2.230-1.040 4.190-1.040 1.950 0 2.510 1.040 4.220.990 1.740-.030 2.830-1.570 3.890-3.120 1.230-1.790 1.730-3.520 1.760-3.610-.040-.020-3.420-1.310-3.450-5.110zM16.8 5.18c.89-1.080 1.490-2.570 1.330-4.070-1.280.050-2.840.850-3.760 1.930-.820.950-1.550 2.480-1.360 3.940 1.430.110 2.890-.730 3.790-1.800z"/>'),
  googlePlay: svg('0 0 24 26', '<path d="M3.27 1.44C2.94 1.78 2.75 2.31 2.75 3v20c0 .69.19 1.22.52 1.56l.07.07L14.5 13.57v-.14L3.34 1.37l-.07.07zM18.21 17.28l-3.71-3.71v-.14l3.71-3.71.08.05 4.39 2.49c1.25.71 1.25 1.87 0 2.58l-4.39 2.49-.08-.05zM18.29 17.23L14.5 13.5 3.27 24.56c.41.43 1.09.49 1.85.06l13.170-7.390M18.29 9.77L5.12 2.38c-.76-.43-1.44-.37-1.85.06L14.5 13.5l3.79-3.73z"/>'),
  discord: svg('0 0 24 24', '<path d="M20.317 4.37a19.79 19.79 0 0 0-4.885-1.515.074.074 0 0 0-.079.037c-.21.375-.444.865-.608 1.25a18.27 18.27 0 0 0-5.487 0 12.64 12.64 0 0 0-.617-1.25.077.077 0 0 0-.079-.037A19.74 19.74 0 0 0 3.677 4.37a.07.07 0 0 0-.032.028C.533 9.046-.32 13.58.099 18.058a.082.082 0 0 0 .031.056 19.9 19.9 0 0 0 5.993 3.03.078.078 0 0 0 .084-.028 14.1 14.1 0 0 0 1.226-1.994.076.076 0 0 0-.041-.106 13.1 13.1 0 0 1-1.872-.892.077.077 0 0 1-.008-.128c.126-.094.252-.192.372-.291a.074.074 0 0 1 .078-.01c3.928 1.793 8.18 1.793 12.062 0a.074.074 0 0 1 .078.009c.12.1.246.198.373.292a.077.077 0 0 1-.006.127 12.3 12.3 0 0 1-1.873.892.077.077 0 0 0-.041.107c.36.698.772 1.362 1.225 1.993a.076.076 0 0 0 .084.029 19.84 19.84 0 0 0 6.002-3.03.077.077 0 0 0 .032-.054c.5-5.177-.838-9.674-3.549-13.66a.061.061 0 0 0-.031-.03zM8.02 15.331c-1.183 0-2.157-1.086-2.157-2.42 0-1.333.956-2.418 2.157-2.418 1.21 0 2.176 1.095 2.157 2.419 0 1.333-.956 2.419-2.157 2.419zm7.975 0c-1.183 0-2.157-1.086-2.157-2.42 0-1.333.955-2.418 2.157-2.418 1.21 0 2.176 1.095 2.157 2.419 0 1.333-.946 2.419-2.157 2.419z"/>'),
  instagram: outline('<rect x="2.5" y="2.5" width="19" height="19" rx="5.5"/><circle cx="12" cy="12" r="4.25"/><circle cx="17.6" cy="6.4" r="1.1" fill="currentColor" stroke="none"/>'),
  coffee: outline('<path d="M4 4.5h14.5l-.6 3H4.6z"/><path d="M5.5 7.5l1.6 12.2a1.5 1.5 0 0 0 1.5 1.3h5.3a1.5 1.5 0 0 0 1.5-1.3L17 7.5"/><path d="M6.2 12.5h10.1"/>'),
}

const escapeAttribute =(value: string) => value.replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]!))
const brand = `<a class="site-brand" href="/" aria-label="WayLoo home"><img src="/icon-64.png" alt="" width="32" height="32"><span class="site-brand__text">Way<span>Loo</span></span></a>`

export function renderSiteHeader(active = '', action?: { href: string; label: string; event?: string }, overlay = false): string {
  const navLinks = links.map(([key, href, label]) => `<a href="${href}"${active === key ? ' aria-current="page"' : ''}>${label}</a>`).join('')
  const cta = action || { href: '/#download', label: 'Get the app' }
  return `<header class="site-header${overlay ? ' site-header--overlay' : ''}" id="nav">
  <div class="site-header__inner">${brand}<div class="site-header__actions">
    <nav class="site-nav" aria-label="Main navigation">${navLinks}</nav>
    <details class="site-menu"><summary>Menu</summary><nav aria-label="Mobile navigation">${navLinks}<a href="/delete-account"${active === 'delete-account' ? ' aria-current="page"' : ''}>Account deletion</a></nav></details>
    <a class="site-button" href="${escapeAttribute(cta.href)}"${cta.event ? ` data-seo-event="${escapeAttribute(cta.event)}"` : ''}>${escapeAttribute(cta.label)}</a>
  </div></div>
</header>`
}

export function renderStoreLinks(): string {
  return `<div class="store-links" aria-label="Download WayLoo">
    <a class="store-link" href="${APP_LINKS.appStore}" target="_blank" rel="noopener noreferrer" data-seo-event="seo.app_store_click">${BRAND_ICONS.apple}<span>App Store</span><span class="store-link__platform">iOS</span></a>
    <a class="store-link" href="${APP_LINKS.googlePlay}" target="_blank" rel="noopener noreferrer" data-seo-event="seo.google_play_click">${BRAND_ICONS.googlePlay}<span>Google Play</span><span class="store-link__platform">Android</span></a>
  </div>`
}

export function renderMapDownload(): string {
  return `<!-- APP DOWNLOAD -->${renderStoreLinks()}<a class="coffee-link" href="${APP_LINKS.buyMeACoffee}" target="_blank" rel="noopener noreferrer" data-seo-event="seo.support_click">${BRAND_ICONS.coffee} Buy Me a Coffee ↗</a><!-- /APP DOWNLOAD -->`
}

// `support: false` leaves Buy Me a Coffee out. The legal and support pages are opened from inside
// the iOS app, where a link to a payment outside the App Store breaks review guideline 3.1.1.
export function renderSiteFooter(proof = '', { support = true }: { support?: boolean } = {}): string {
  return `<footer class="site-footer"><div class="site-footer__inner">
  <div class="site-footer__cta">
    <div><h2>Take WayLoo with you.</h2><p>Find nearby restrooms, use filters and add your own discoveries. Get the app for free.</p>${renderStoreLinks()}</div>
    ${support ? `<div class="site-footer__support"><h2>Help keep WayLoo growing.</h2><p>Enjoy using WayLoo? Support its development with a coffee.</p><a class="coffee-link" href="${APP_LINKS.buyMeACoffee}" target="_blank" rel="noopener noreferrer" data-seo-event="seo.support_click">${BRAND_ICONS.coffee} Buy Me a Coffee <span aria-hidden="true">↗</span></a></div>` : ''}
  </div>
  <div class="site-footer__top">${brand}<div class="site-footer__columns">
    <div><h2 class="site-footer__title">Product</h2><ul><li><a href="/#features">Features</a></li><li><a href="/map">Map</a></li><li><a href="/uk/london/public-toilets">Public toilets in London</a></li><li><a href="/us/california/public-toilets">Public restrooms in California</a></li><li><a href="/us/new-york/public-toilets">Public restrooms in New York City</a></li><li><a href="${APP_LINKS.appStore}" target="_blank" rel="noopener noreferrer">${BRAND_ICONS.apple}App Store</a></li><li><a href="${APP_LINKS.googlePlay}" target="_blank" rel="noopener noreferrer">${BRAND_ICONS.googlePlay}Google Play</a></li></ul></div>
    <div><h2 class="site-footer__title">Legal</h2><ul><li><a href="/privacy">Privacy Policy</a></li><li><button type="button" class="consent-settings" data-consent-settings hidden>Analytics settings</button></li><li><a href="/terms">Terms of Service</a></li><li><a href="/delete-account">Account Deletion</a></li></ul></div>
    <div><h2 class="site-footer__title">Connect</h2><ul><li><a href="/support">Support &amp; Contact</a></li><li><a href="https://discord.gg/RwuWtgNA" target="_blank" rel="noopener noreferrer">${BRAND_ICONS.discord}Discord</a></li><li><a href="https://instagram.com/urinomapa" target="_blank" rel="noopener noreferrer">${BRAND_ICONS.instagram}Instagram</a></li>${support ? `<li><a href="${APP_LINKS.buyMeACoffee}" target="_blank" rel="noopener noreferrer" data-seo-event="seo.support_click">${BRAND_ICONS.coffee}Buy Me a Coffee</a></li>` : ''}</ul></div>
  </div></div>
  <div class="site-footer__bottom"><p class="site-footer__copy">© 2026 WayLoo · Tadeáš Urbánek</p>${proof}</div>
</div></footer>
<section id="analytics-consent" class="consent-banner" aria-labelledby="analytics-consent-title" hidden>
  <h2 id="analytics-consent-title">Your analytics choice</h2>
  <p>With your permission, WayLoo uses TelemetryDeck to measure page visits and actions so we can improve the website. You can use the map without analytics and change your choice anytime.</p>
  <a class="consent-privacy" href="/privacy#website-analytics">Privacy &amp; storage details</a>
  <p id="analytics-consent-status" class="consent-status" role="status"></p>
  <div class="consent-actions"><button type="button" data-consent-reject>Reject analytics</button><button type="button" data-consent-allow>Allow analytics</button></div>
</section>`
}
