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
  // Set for this browser tab only, so reloading inside the app does not
  // bounce back here; a new visit (new tab or window) shows the landing again.
  var CONTINUED_KEY = 'bagsakani.landing.continued';
  var THEME_KEY = 'bagsakani.landing.theme';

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
    try { sessionStorage.setItem(CONTINUED_KEY, '1'); } catch (e) { /* storage blocked */ }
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
  // Light / dark theme (initial value is set in index.html before paint)
  // ---------------------------------------------------------------------
  var themeBtn = document.querySelector('[data-theme-toggle]');
  var themeMeta = document.querySelector('meta[name="theme-color"]');
  function applyTheme(theme, save) {
    document.documentElement.setAttribute('data-theme', theme);
    themeMeta.setAttribute('content', theme === 'light' ? '#F8FAF8' : '#0D1712');
    themeBtn.setAttribute('aria-label', theme === 'light' ? 'Switch to dark mode' : 'Switch to light mode');
    if (save) { try { localStorage.setItem(THEME_KEY, theme); } catch (e) {} }
  }
  applyTheme(document.documentElement.getAttribute('data-theme') || 'dark', false);
  themeBtn.addEventListener('click', function () {
    applyTheme(document.documentElement.getAttribute('data-theme') === 'light' ? 'dark' : 'light', true);
  });
  // Follow the device setting until the visitor picks one themselves.
  if (window.matchMedia) {
    var mq = window.matchMedia('(prefers-color-scheme: light)');
    var follow = function (e) {
      var saved = null;
      try { saved = localStorage.getItem(THEME_KEY); } catch (err) {}
      if (!saved) applyTheme(e.matches ? 'light' : 'dark', false);
    };
    if (mq.addEventListener) mq.addEventListener('change', follow);
    else if (mq.addListener) mq.addListener(follow);
  }

  // ---------------------------------------------------------------------
  // Tabs (device showcase, farmers / buyers steps)
  // ---------------------------------------------------------------------
  document.querySelectorAll('[data-tabs]').forEach(function (group) {
    var tabs = group.querySelectorAll('[data-tab]');
    var panels = group.querySelectorAll('[data-panel]');
    function select(name) {
      tabs.forEach(function (tab) {
        var on = tab.getAttribute('data-tab') === name;
        tab.setAttribute('aria-selected', String(on));
        tab.tabIndex = on ? 0 : -1;
      });
      panels.forEach(function (panel) { panel.hidden = panel.getAttribute('data-panel') !== name; });
    }
    tabs.forEach(function (tab, index) {
      tab.tabIndex = tab.getAttribute('aria-selected') === 'true' ? 0 : -1;
      tab.addEventListener('click', function () { select(tab.getAttribute('data-tab')); });
      tab.addEventListener('keydown', function (event) {
        if (event.key !== 'ArrowRight' && event.key !== 'ArrowLeft') return;
        var next = tabs[(index + (event.key === 'ArrowRight' ? 1 : tabs.length - 1)) % tabs.length];
        select(next.getAttribute('data-tab'));
        next.focus();
      });
    });
  });

  // ---------------------------------------------------------------------
  // Commission calculator. The rate is the data-rate attribute on the fees
  // section in index.html: change that one number if the commission changes.
  // ---------------------------------------------------------------------
  var fees = document.querySelector('[data-fees]');
  if (fees) {
    var rate = Number(fees.getAttribute('data-rate')) || 0;
    var peso = function (amount) {
      var sign = amount < 0 ? '\u2212' : '';
      return sign + '\u20B1' + Math.abs(amount).toLocaleString('en-PH', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    };
    document.querySelectorAll('[data-rate-text]').forEach(function (el) { el.textContent = rate + '%'; });
    var keep = fees.querySelector('[data-keep-text]');
    if (keep && rate > 0) keep.textContent = 'The remaining ' + (100 - rate) + '%';
    var saleInput = fees.querySelector('#sale');
    var render = function () {
      var gross = Math.max(0, Number(saleInput.value) || 0);
      var fee = Math.round(gross * rate) / 100;
      fees.querySelector('[data-out="gross"]').textContent = peso(gross);
      fees.querySelector('[data-out="fee"]').textContent = peso(fee);
      fees.querySelector('[data-out="net"]').textContent = peso(gross - fee);
    };
    saleInput.addEventListener('input', render);
    render();
    // Keep the sample statement consistent with the same rate.
    var soaFee = document.querySelector('[data-soa-fee]');
    if (soaFee) {
      var sampleFee = Math.round(8450 * rate) / 100;
      soaFee.textContent = peso(sampleFee);
      document.querySelector('[data-soa-net]').textContent = peso(8450 - 250 - sampleFee);
    }
  }

  // ---------------------------------------------------------------------
  // Reveal animations and footer year
  // ---------------------------------------------------------------------
  var year = document.querySelector('[data-year]');
  if (year) year.textContent = new Date().getFullYear();

  document.querySelectorAll('.section-head, .features li, .about, .final-cta, .stats dl, .meet, .plans > li, .plans-note, .faq, .inside, .activate, .fees, .statement')
    .forEach(function (el) { el.classList.add('reveal'); });
  var revealEls = document.querySelectorAll('.reveal');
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
