(() => {
  const root = document.documentElement;

  /* Mobile menu */
  const menu = document.querySelector('.site-menu');
  if (menu) {
    const header = menu.closest('.site-header');
    /* While the full-screen sheet is open the rest of the page is hidden behind it, so it is
       taken out of the tab order and the accessibility tree (inert). Focus then stays on the
       header (menu links and the call-to-action button) instead of wandering into content nobody can see. */
    const setInert = on => {
      [...document.body.children].forEach(el => {
        if (el === header || /^(SCRIPT|STYLE|LINK|TEMPLATE)$/.test(el.tagName)) return;
        el.toggleAttribute('inert', on);
      });
    };
    const close = () => { menu.open = false; setInert(false); };
    menu.addEventListener('toggle', () => setInert(menu.open));
    menu.addEventListener('click', event => {
      if (event.target.closest('a')) close();
    });
    document.addEventListener('click', event => {
      if (menu.open && !menu.contains(event.target)) close();
    });
    document.addEventListener('keydown', event => {
      if (event.key === 'Escape' && menu.open) {
        close();
        menu.querySelector('summary').focus();
      }
    });
    /* The menu only exists below 1161px. If the window grows past that (rotating a tablet,
       resizing a desktop window) with the sheet open, close it so nothing stays locked or inert. */
    const wide = window.matchMedia('(min-width: 1161px)');
    const onWide = event => { if (event.matches && menu.open) close(); };
    if (wide.addEventListener) wide.addEventListener('change', onWide); else if (wide.addListener) wide.addListener(onWide);
    /* back/forward cache: never come back to a page with a half-open sheet */
    window.addEventListener('pageshow', event => { if (event.persisted && menu.open) close(); });
  }

  /* Consent card: tell the stylesheet how much of the viewport bottom it covers, so keyboard
     focus is scrolled clear of it (html { scroll-padding-bottom: var(--consent-h) }). */
  const banner = document.getElementById('analytics-consent');
  if (banner) {
    const sync = () => {
      let covered = 0;
      if (!banner.hidden) {
        const top = banner.getBoundingClientRect().top;
        covered = Math.max(0, Math.ceil(window.innerHeight - top) + 8);
      }
      root.style.setProperty('--consent-h', covered + 'px');
    };
    if ('ResizeObserver' in window) new ResizeObserver(sync).observe(banner);
    window.addEventListener('resize', sync);
    new MutationObserver(sync).observe(banner, { attributes: true, attributeFilter: ['hidden'] });
    sync();
  }
})();
