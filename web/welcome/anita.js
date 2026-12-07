'use strict';

// Anita on the landing page.
//
// She answers from anita-guide.md, the same guide the in-app assistant reads
// from the backend knowledge base. Visitors here are not signed in, so this
// does not call the AI API: it looks the question up in the guide, and when
// nothing matches she says so instead of guessing.
(function () {
  var root = document.querySelector('[data-anita]');
  if (!root) return;

  var GUIDE_URL = 'anita-guide.md';
  var ICON = '../assets/assets/images/anita_ai/anita_icon.png';
  var SUPPORT_EMAIL = 'bagsakani.official@gmail.com';
  var TEASER_KEY = 'bagsakani.landing.anitaTeaser';
  var MIN_SCORE = 3;

  // Words that say nothing about the topic (English and Filipino).
  var STOP = {};
  ('a an the is are am was do does did i my me we our you your to of in on for and or it its can could ' +
   'will would should what how where who when why which with be been have has there this that at from ' +
   'about if so any some get got want need please tell know po ba ang ng sa si mga ko mo na ako ka kayo ' +
   'ito yung yan may meron ano paano pwede puwede lang din rin naman kung')
    .split(' ').forEach(function (w) { STOP[w] = true; });

  function norm(text) {
    return String(text).toLowerCase()
      .normalize('NFD').replace(/[̀-ͯ]/g, '')
      .replace(/[^a-z0-9]+/g, ' ').trim();
  }
  function words(text) {
    return norm(text).split(' ').filter(function (w) { return w && !STOP[w]; });
  }

  // ---------------------------------------------------------------------
  // The guide: "## Question", "Keywords: a, b", optional "Chip: label", answer
  // ---------------------------------------------------------------------
  function parseGuide(markdown) {
    var text = markdown.replace(/\r\n/g, '\n').replace(/^---\n[\s\S]*?\n---\n/, '');
    var entries = [];
    var current = null;
    text.split('\n').forEach(function (line) {
      var heading = /^##\s+(.+)$/.exec(line);
      if (heading) {
        current = { q: heading[1].trim(), keywords: [], chip: '', faq: 0, lines: [] };
        entries.push(current);
        return;
      }
      if (!current) return;
      var keywords = /^Keywords:\s*(.*)$/i.exec(line);
      if (keywords) {
        current.keywords = keywords[1].split(',').map(norm).filter(Boolean);
        return;
      }
      var chip = /^Chip:\s*(.*)$/i.exec(line);
      if (chip) { current.chip = chip[1].trim(); return; }
      var faqOrder = /^FAQ:\s*(\d+)/i.exec(line);
      if (faqOrder) { current.faq = Number(faqOrder[1]); return; }
      current.lines.push(line);
    });
    entries.forEach(function (entry) { entry.titleWords = words(entry.q); });
    return entries;
  }

  var guide = fetch(GUIDE_URL)
    .then(function (response) {
      if (!response.ok) throw new Error('guide ' + response.status);
      return response.text();
    })
    .then(parseGuide);

  function score(entry, padded, tokens) {
    var total = 0;
    // With the filler words dropped, "delete my account" still finds "delete account".
    var stripped = ' ' + tokens.join(' ') + ' ';
    entry.keywords.forEach(function (keyword) {
      if (keyword.indexOf(' ') !== -1) {
        var phrase = ' ' + keyword + ' ';
        if (padded.indexOf(phrase) !== -1 || stripped.indexOf(phrase) !== -1) total += 5;
        return;
      }
      var hit = tokens.some(function (token) {
        if (token === keyword) return true;
        // "sellers" finds "seller", "refunds" finds "refund".
        return token.length >= 4 && keyword.length >= 4 &&
          (token.indexOf(keyword) === 0 || keyword.indexOf(token) === 0);
      });
      if (hit) total += 3;
    });
    tokens.forEach(function (token) {
      if (entry.titleWords.indexOf(token) !== -1) total += 1;
    });
    return total;
  }

  function find(entries, question) {
    var padded = ' ' + norm(question) + ' ';
    var tokens = words(question);
    var ranked = entries
      .map(function (entry) { return { entry: entry, score: score(entry, padded, tokens) }; })
      .filter(function (r) { return r.score >= MIN_SCORE; })
      .sort(function (a, b) { return b.score - a.score; });
    return {
      entry: ranked.length ? ranked[0].entry : null,
      related: ranked.slice(1, 3).map(function (r) { return r.entry; })
    };
  }

  // ---------------------------------------------------------------------
  // Rendering (DOM nodes only, the guide text is never used as HTML)
  // ---------------------------------------------------------------------
  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text) node.textContent = text;
    return node;
  }

  function inline(parent, text) {
    var pattern = /\*\*(.+?)\*\*|([A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,})/gi;
    var last = 0;
    var match;
    while ((match = pattern.exec(text))) {
      if (match.index > last) parent.appendChild(document.createTextNode(text.slice(last, match.index)));
      if (match[1]) {
        inline(parent.appendChild(el('strong')), match[1]);
      } else {
        var link = el('a', '', match[2]);
        link.href = 'mailto:' + match[2];
        parent.appendChild(link);
      }
      last = pattern.lastIndex;
    }
    if (last < text.length) parent.appendChild(document.createTextNode(text.slice(last)));
  }

  function rich(lines) {
    var box = el('div', 'rich');
    var list = null;
    var paragraph = [];
    function flush() {
      if (!paragraph.length) return;
      inline(box.appendChild(el('p')), paragraph.join(' '));
      paragraph = [];
    }
    lines.forEach(function (line) {
      var item = /^\s*(-|\d+\.)\s+(.*)$/.exec(line);
      if (item) {
        flush();
        var tag = item[1] === '-' ? 'UL' : 'OL';
        if (!list || list.tagName !== tag) list = box.appendChild(document.createElement(tag));
        inline(list.appendChild(el('li')), item[2]);
      } else if (!line.trim()) {
        flush();
        list = null;
      } else {
        list = null;
        paragraph.push(line.trim());
      }
    });
    flush();
    return box;
  }

  function text(message) { return rich([message]); }

  // ---------------------------------------------------------------------
  // FAQ section: the questions marked "FAQ: n" in the same guide, in that order
  // ---------------------------------------------------------------------
  var faq = document.querySelector('[data-faq]');
  if (faq) {
    guide.then(function (entries) {
      faq.textContent = '';
      entries.filter(function (entry) { return entry.faq; })
        .sort(function (a, b) { return a.faq - b.faq; })
        .forEach(function (entry) {
        var details = faq.appendChild(el('details'));
        details.appendChild(el('summary', '', entry.q));
        details.appendChild(rich(entry.lines));
      });
    }).catch(function () {
      faq.textContent = '';
      faq.appendChild(text('The answers could not be loaded. Please check your connection, or email ' + SUPPORT_EMAIL + '.'));
    });
  }

  // ---------------------------------------------------------------------
  // Chat
  // ---------------------------------------------------------------------
  var panel = root.querySelector('[data-anita-panel]');
  var log = root.querySelector('[data-anita-log]');
  var form = root.querySelector('[data-anita-form]');
  var input = form.querySelector('input');
  var fab = root.querySelector('[data-anita-toggle]');
  var teaser = root.querySelector('[data-anita-teaser]');
  var started = false;

  function scrollToEnd() { log.scrollTop = log.scrollHeight; }

  function addBot(content) {
    var row = log.appendChild(el('div', 'msg msg-bot'));
    var avatar = row.appendChild(el('img', 'msg-avatar'));
    avatar.src = ICON; avatar.alt = ''; avatar.width = 30; avatar.height = 30;
    row.appendChild(el('div', 'bubble')).appendChild(content);
    scrollToEnd();
    return row;
  }

  function addUser(message) {
    log.appendChild(el('div', 'msg msg-user')).appendChild(el('div', 'bubble', message));
    scrollToEnd();
  }

  function addChips(label, entries) {
    if (!entries.length) return;
    var box = log.appendChild(el('div', 'chips'));
    if (label) box.appendChild(el('p', 'chips-label', label));
    entries.forEach(function (entry) {
      var button = box.appendChild(el('button', 'ask-chip', entry.chip || entry.q));
      button.type = 'button';
      button.addEventListener('click', function () { ask(entry.q, entry); });
    });
    scrollToEnd();
  }

  function withChips(entries) { return entries.filter(function (entry) { return entry.chip; }); }

  function start() {
    if (started) return;
    started = true;
    var hello = el('div', 'rich');
    inline(hello.appendChild(el('p')), 'Hi po! Ako si **Anita** 👋');
    inline(hello.appendChild(el('p')),
      'I can answer your questions about BagsakAni so you don’t have to read everything. Type a question, or pick one below.');
    addBot(hello);
    guide.then(function (entries) {
      addChips('You can ask me about:', withChips(entries));
    }).catch(function () {});
  }

  function reply(result, entries) {
    if (result.entry) {
      addBot(rich(result.entry.lines));
      addChips('Related:', result.related);
      return;
    }
    addBot(text('Pasensya na, I don’t have that in my guide yet, and I’d rather not guess. ' +
      'Try one of the topics below, or email ' + SUPPORT_EMAIL + '.'));
    addChips('', withChips(entries));
  }

  function smallTalk(question) {
    var q = ' ' + norm(question) + ' ';
    if (/ (hi|hello|hey|kumusta|kamusta|musta|good morning|good afternoon|good evening|magandang \w+) /.test(q) &&
        words(question).length <= 3) {
      return 'Hello po! Ask me anything about BagsakAni: prices, how to start, how to pay, or how to sell your harvest.';
    }
    if (/ (thanks|thank you|salamat|ty) /.test(q)) {
      return 'Walang anuman! Just ask if you have another question.';
    }
    return '';
  }

  function ask(question, entry) {
    question = String(question).trim();
    if (!question) return;
    addUser(question);
    var typing = addBot(el('span', 'typing'));
    typing.querySelector('.typing').setAttribute('aria-label', 'Anita is thinking');
    for (var i = 0; i < 3; i++) typing.querySelector('.typing').appendChild(el('i'));

    var wait = new Promise(function (resolve) { setTimeout(resolve, 380); });
    Promise.all([guide, wait]).then(function (values) {
      var entries = values[0];
      typing.remove();
      var chat = entry ? '' : smallTalk(question);
      if (chat) { addBot(text(chat)); return; }
      reply(entry ? { entry: entry, related: [] } : find(entries, question), entries);
    }).catch(function () {
      typing.remove();
      addBot(text('I could not load my guide right now. Please check your connection and try again, or email ' + SUPPORT_EMAIL + '.'));
    });
  }

  function hideTeaser(remember) {
    teaser.hidden = true;
    if (remember) { try { sessionStorage.setItem(TEASER_KEY, '1'); } catch (e) { /* storage blocked */ } }
  }

  function open() {
    if (!panel.hidden) return;
    hideTeaser(true);
    panel.hidden = false;
    root.classList.add('is-open');
    fab.setAttribute('aria-expanded', 'true');
    fab.setAttribute('aria-label', 'Close chat with Anita');
    start();
    scrollToEnd();
    // On touch screens, focusing the field would pop the keyboard over the answers.
    var touch = window.matchMedia && window.matchMedia('(pointer: coarse)').matches;
    (touch ? root.querySelector('[data-anita-close]') : input).focus();
  }

  function close() {
    if (panel.hidden) return;
    panel.hidden = true;
    root.classList.remove('is-open');
    fab.setAttribute('aria-expanded', 'false');
    fab.setAttribute('aria-label', 'Ask Anita');
    fab.focus();
  }

  fab.addEventListener('click', function () { if (panel.hidden) open(); else close(); });
  root.querySelector('[data-anita-close]').addEventListener('click', close);
  root.querySelector('[data-anita-dismiss]').addEventListener('click', function () { hideTeaser(true); });
  form.addEventListener('submit', function (event) {
    event.preventDefault();
    var question = input.value;
    input.value = '';
    ask(question);
  });
  document.addEventListener('keydown', function (event) {
    if (event.key === 'Escape' && !panel.hidden && root.contains(document.activeElement)) close();
  });

  // "Ask Anita" buttons anywhere on the page; data-anita-ask also sends a question.
  document.addEventListener('click', function (event) {
    var trigger = event.target.closest('[data-anita-open]');
    if (!trigger) return;
    var question = trigger.getAttribute('data-anita-ask');
    open();
    if (question) ask(question);
  });

  // A short hello after the page settles, once per visit.
  var dismissed = false;
  try { dismissed = sessionStorage.getItem(TEASER_KEY) === '1'; } catch (e) { /* storage blocked */ }
  if (!dismissed) {
    setTimeout(function () { if (panel.hidden) teaser.hidden = false; }, 2500);
  }
})();
