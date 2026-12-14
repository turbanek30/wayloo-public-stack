/* WayLoo homepage: tiny progressive enhancement. Content is fully visible without this file:
   every hidden "before" state in home.css and site.css is scoped to html.js, and this is the
   only place that class is ever set. If the file is blocked, or throws, the class is not set
   (or is taken straight back off) and the page and header stay solid and readable. */
(function () {
  'use strict';
  var root = document.documentElement;
  var canObserve = 'IntersectionObserver' in window;
  var calm = !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);

  try {
    if (canObserve) root.classList.add('js');
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', safeReady);
    else safeReady();
  } catch (error) {
    root.classList.remove('js');
  }

  function safeReady() {
    try { ready(); } catch (error) {
      root.classList.remove('js');
      [].forEach.call(document.querySelectorAll('.reveal'), function (el) { el.classList.add('is-in'); });
    }
  }

  function ready() {
    var header = document.getElementById('nav');
    var hero = document.querySelector('.hero');

    /* Header: transparent over the night hero, frosted dark after the first scroll,
       frosted sand once the hero is behind it. */
    if (header) {
      var ticking = false;
      var update = function () {
        ticking = false;
        header.classList.toggle('site-header--scrolled', window.scrollY > 24);
        if (hero) {
          var past = hero.getBoundingClientRect().bottom <= header.offsetHeight;
          header.classList.toggle('site-header--on-light', past);
        }
      };
      window.addEventListener('scroll', function () {
        if (!ticking) { ticking = true; window.requestAnimationFrame(update); }
      }, { passive: true });
      window.addEventListener('resize', update);
      update();
    }

    /* Keyboard focus reveals a block for good (the stylesheet also shows it instantly while it has
       focus), so tabbing into a section that has not scrolled into view yet never lands on
       something that is still transparent, and it does not fade out again when focus moves on. */
    document.addEventListener('focusin', function (event) {
      var block = event.target && event.target.closest ? event.target.closest('.reveal') : null;
      if (block) block.classList.add('is-in');
    });

    /* One reveal gesture, once per element, with an 80ms stagger among siblings.
       With reduced motion the stylesheet never hides anything, so there is nothing to do. */
    var items = [].slice.call(document.querySelectorAll('.reveal'));
    if (!items.length) return;
    if (!canObserve || calm) { items.forEach(function (el) { el.classList.add('is-in'); }); return; }
    items.forEach(function (el) {
      var n = 0, sib = el.previousElementSibling;
      while (sib && n < 4) { if (sib.classList.contains('reveal')) n++; sib = sib.previousElementSibling; }
      el.style.setProperty('--d', n);
    });
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) { entry.target.classList.add('is-in'); io.unobserve(entry.target); }
      });
    }, { threshold: 0.12, rootMargin: '0px 0px -6% 0px' });
    items.forEach(function (el) { io.observe(el); });
  }
})();
