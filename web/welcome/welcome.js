'use strict';

(function () {
  // ---------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------
  var CONFIG = {
    // The Flutter PWA lives one level up (the site root). "#/" is the app's
    // home route; a non-empty hash also tells index.html to skip the landing.
    appPath: '../#/',
    // Used for the QR code when this page is opened from localhost, so the
    // code always points somewhere a phone can reach.
    deployedOrigin: 'https://bagsakani.onrender.com',
    // Native app downloads. Leave empty until there is a real, published
    // download location; the buttons only appear for non-empty values.
    native: {
      androidUrl: '',
      iosUrl: ''
    }
  };
  var SEEN_KEY = 'bagsakani.landing.seen';

  // ---------------------------------------------------------------------
  // Device detection
  // ---------------------------------------------------------------------
  var ua = navigator.userAgent || '';
  var isIOS = /iPad|iPhone|iPod/.test(ua) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  var isAndroid = /Android/i.test(ua);
  var isMobile = !!(navigator.userAgentData && navigator.userAgentData.mobile) ||
    isIOS || isAndroid || /Mobi|Tablet/i.test(ua);
  var isStandalone = window.matchMedia('(display-mode: standalone)').matches ||
    navigator.standalone === true;

  var appUrl = new URL(CONFIG.appPath, location.href).href;

  // Opened as the installed app: there is nothing to choose, go straight in.
  if (isStandalone) {
    location.replace(appUrl);
    return;
  }

  function landingUrlForPhones() {
    var local = /^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname);
    var base = local ? CONFIG.deployedOrigin + '/welcome/' : new URL('./', location.href).href;
    return base + '#mobile';
  }

  function goWeb() {
    try { localStorage.setItem(SEEN_KEY, '1'); } catch (e) { /* private mode */ }
    location.href = appUrl;
  }

  // ---------------------------------------------------------------------
  // PWA install prompt (Chrome, Edge, Samsung Internet, ...)
  // ---------------------------------------------------------------------
  var deferredPrompt = null;
  var installed = false;

  window.addEventListener('beforeinstallprompt', function (event) {
    event.preventDefault();
    deferredPrompt = event;
    renderSheet();
  });
  window.addEventListener('appinstalled', function () {
    deferredPrompt = null;
    installed = true;
    renderSheet();
  });

  function install() {
    if (!deferredPrompt) return;
    var prompt = deferredPrompt;
    deferredPrompt = null;
    prompt.prompt();
    prompt.userChoice.then(function (choice) {
      if (choice && choice.outcome === 'accepted') installed = true;
      renderSheet();
    }).catch(function () { renderSheet(); });
  }

  // The app's offline service worker (scope "/") also makes this page
  // installable on the first visit. Registering it again is a no-op.
  if ('serviceWorker' in navigator) {
    window.addEventListener('load', function () {
      navigator.serviceWorker.register('../bagsakani_sw.js').catch(function () {});
    });
  }

  // ---------------------------------------------------------------------
  // Primary / secondary buttons depend on the device
  // ---------------------------------------------------------------------
  document.querySelectorAll('[data-cta]').forEach(function (row) {
    var web = row.querySelector('[data-action="web"]');
    var mobile = row.querySelector('[data-action="mobile"]');
    var primary = isMobile ? mobile : web;
    primary.classList.add('is-primary');
    if (isMobile) row.insertBefore(mobile, web);
  });
  var note = document.querySelector('[data-cta-note]');
  if (note && isMobile) {
    note.textContent = 'Install BagsakAni on your phone for the full app experience, or keep using it right here in your browser.';
  }

  // ---------------------------------------------------------------------
  // "Continue on Mobile" sheet
  // ---------------------------------------------------------------------
  var backdrop = document.querySelector('[data-sheet]');
  var sheet = backdrop.querySelector('.sheet');
  var lastFocus = null;
  var qrDrawn = false;

  function show(el, visible) { if (el) el.hidden = !visible; }

  function renderSheet() {
    var desktopView = backdrop.querySelector('[data-view="desktop"]');
    var mobileView = backdrop.querySelector('[data-view="mobile"]');
    show(desktopView, !isMobile);
    show(mobileView, isMobile);

    if (!isMobile) {
      if (!qrDrawn && window.BagsakQR) {
        var target = landingUrlForPhones();
        var display = target.replace(/#mobile$/, '');
        backdrop.querySelector('[data-qr]').innerHTML =
          window.BagsakQR.toSvg(target, { dark: '#0D1712', label: 'QR code for ' + display });
        var link = backdrop.querySelector('[data-app-link]');
        link.href = display;
        link.textContent = display.replace(/^https?:\/\//, '');
        qrDrawn = true;
      }
      show(desktopView.querySelector('[data-install]'), !!deferredPrompt && !installed);
    } else {
      var state = installed ? 'installed'
        : deferredPrompt ? 'installable'
        : isIOS ? 'ios'
        : 'manual';
      mobileView.querySelectorAll('[data-state]').forEach(function (el) {
        show(el, el.getAttribute('data-state') === state);
      });
      var webBtn = mobileView.querySelector('.sheet-actions [data-action="web"]');
      webBtn.innerHTML = installed ? 'Open BagsakAni now <span aria-hidden="true">&rarr;</span>' : 'Continue in the browser';
      webBtn.classList.toggle('btn-light', installed);
    }

    // Native downloads, only when a real link has been configured.
    var nativeBox = backdrop.querySelector('[data-native]');
    nativeBox.innerHTML = '';
    var links = [];
    if (CONFIG.native.androidUrl && (isAndroid || !isMobile)) links.push(['Download the Android app', CONFIG.native.androidUrl]);
    if (CONFIG.native.iosUrl && (isIOS || !isMobile)) links.push(['Download on the App Store', CONFIG.native.iosUrl]);
    links.forEach(function (l) {
      var a = document.createElement('a');
      a.className = 'btn';
      a.href = l[1];
      a.rel = 'noopener';
      a.textContent = l[0];
      nativeBox.appendChild(a);
    });
    show(nativeBox, links.length > 0 && isMobile);
    if (!isMobile && links.length) {
      var actions = backdrop.querySelector('[data-view="desktop"] .sheet-actions');
      links.forEach(function (l) {
        if (actions.querySelector('a[href="' + l[1] + '"]')) return;
        var a = document.createElement('a');
        a.className = 'btn'; a.href = l[1]; a.rel = 'noopener'; a.textContent = l[0];
        actions.appendChild(a);
      });
    }
  }

  function openSheet() {
    lastFocus = document.activeElement;
    renderSheet();
    backdrop.hidden = false;
    document.body.style.overflow = 'hidden';
    backdrop.querySelector('[data-close]').focus();
  }

  function closeSheet() {
    backdrop.hidden = true;
    document.body.style.overflow = '';
    if (location.hash === '#mobile') history.replaceState(null, '', location.pathname + location.search);
    if (lastFocus && lastFocus.focus) lastFocus.focus();
  }

  backdrop.addEventListener('click', function (event) { if (event.target === backdrop) closeSheet(); });
  backdrop.querySelector('[data-close]').addEventListener('click', closeSheet);
  backdrop.querySelectorAll('[data-install]').forEach(function (b) { b.addEventListener('click', install); });
  document.addEventListener('keydown', function (event) {
    if (backdrop.hidden) return;
    if (event.key === 'Escape') closeSheet();
    if (event.key === 'Tab') {
      var focusable = Array.prototype.filter.call(
        sheet.querySelectorAll('button, a[href]'),
        function (el) { return el.offsetParent !== null; });
      if (!focusable.length) return;
      var first = focusable[0], last = focusable[focusable.length - 1];
      if (event.shiftKey && document.activeElement === first) { last.focus(); event.preventDefault(); }
      else if (!event.shiftKey && document.activeElement === last) { first.focus(); event.preventDefault(); }
    }
  });

  // ---------------------------------------------------------------------
  // Button wiring
  // ---------------------------------------------------------------------
  document.addEventListener('click', function (event) {
    var btn = event.target.closest('[data-action]');
    if (!btn) return;
    var action = btn.getAttribute('data-action');
    if (action === 'primary') action = isMobile ? 'mobile' : 'web';
    closeMenu();
    if (action === 'web') goWeb();
    else if (action === 'mobile') openSheet();
  });

  // Arriving from the desktop QR code: show the phone options right away.
  if (location.hash === '#mobile' && isMobile) openSheet();

  // ---------------------------------------------------------------------
  // Mobile navigation menu
  // ---------------------------------------------------------------------
  var toggle = document.querySelector('.nav-toggle');
  var menu = document.getElementById('nav-links');
  function closeMenu() {
    menu.classList.remove('open');
    toggle.setAttribute('aria-expanded', 'false');
    toggle.setAttribute('aria-label', 'Open menu');
  }
  toggle.addEventListener('click', function () {
    var open = !menu.classList.contains('open');
    menu.classList.toggle('open', open);
    toggle.setAttribute('aria-expanded', String(open));
    toggle.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
  });
  menu.querySelectorAll('a').forEach(function (a) { a.addEventListener('click', closeMenu); });

  // ---------------------------------------------------------------------
  // Reveal animations and footer year
  // ---------------------------------------------------------------------
  var year = document.querySelector('[data-year]');
  if (year) year.textContent = new Date().getFullYear();

  var revealEls = document.querySelectorAll('.reveal, .section-head, .features li, .steps li, .about, .final-cta');
  document.querySelectorAll('.section-head, .features li, .steps li, .about, .final-cta')
    .forEach(function (el) { el.classList.add('reveal'); });
  if ('IntersectionObserver' in window) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) { entry.target.classList.add('in'); io.unobserve(entry.target); }
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
    revealEls.forEach(function (el) { io.observe(el); });
  } else {
    revealEls.forEach(function (el) { el.classList.add('in'); });
  }
})();
