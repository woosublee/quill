// The three things to try further down. Nothing here listens, saves, or sends.
// Each can be worked by hand or by scrolling (scroll.js calls window.QuillTry).
(function () {
  var still = matchMedia('(prefers-reduced-motion: reduce)').matches, all = function (s, r) { return Array.prototype.slice.call(r.querySelectorAll(s)); };

  // Who said what: find the speakers, then name them.
  var who = document.querySelector('.who-demo'), go = who.querySelector('.find-who'), word = go.querySelector('span'), find = word.textContent, rows = all('[data-who]', who), names = all('input', who), timers = [];
  function named(i, name) { rows.forEach(function (r) { if (r.dataset.who === String(i) && r.querySelector('b').textContent !== name) { r.querySelector('b').textContent = name; r.classList.remove('named'); void r.offsetWidth; r.classList.add('named'); } }); }
  // `known` turns have their speaker, out of all of them.
  function stage(at, known) {
    who.dataset.at = at; word.textContent = at === 'busy' ? go.dataset.busy : find; go.setAttribute('aria-disabled', at !== 'plain');
    rows.forEach(function (r, i) { r.classList.toggle('known', i < known); }); names.forEach(function (n, i) { n.parentNode.classList.toggle('known', rows.some(function (r, k) { return k < known && r.dataset.who === String(i); })); n.disabled = !n.parentNode.classList.contains('known'); });
  }
  go.addEventListener('click', function () {
    if (who.dataset.at !== 'plain') return; stage('busy', 0);
    timers = rows.map(function (r, i) { return setTimeout(function () { stage('done', i + 1); }, still ? 0 : 1500 + i * 220); });
  });
  who.addEventListener('input', function (e) { if (e.target.dataset.n == null) return; e.target.dataset.mine = '1'; named(e.target.dataset.n, e.target.value.trim() || e.target.defaultValue); owner(e.target.dataset.n, e.target.value.trim()); });
  // The summary further down gives its to-dos to whoever was named here.
  var egs = who.dataset.names.split('|'), owners = all('[data-owner]', document);
  function owner(i, name) { owners.forEach(function (o) { if (o.dataset.owner === String(i)) o.textContent = name || egs[i]; }); }
  who.addEventListener('keydown', function (e) { if (e.key !== 'Enter' || e.isComposing || !e.target.matches('input')) return; e.preventDefault(); var next = names[names.indexOf(e.target) + 1]; if (next) { next.focus({ preventScroll: true }); next.select(); } else e.target.blur(); });
  // Types the names in, one after another, leaving any that someone typed.
  function type(letters) {
    names.forEach(function (n, i) {
      var full = egs[i], had = Math.max(0, Math.min(full.length, letters)); letters -= full.length; if (n.dataset.mine || document.activeElement === n) return;
      var v = had ? full.slice(0, had) : n.defaultValue; n.value = v; n.parentNode.classList.toggle('typing', had > 0 && had < full.length); named(i, v);
    });
  }
  stage('plain', 0);

  // As spoken, and tidied.
  var said = document.querySelector('.said-demo'); said.addEventListener('change', function (e) { said.dataset.as = e.target.value; });

  // What Quill does: pieces of the app, each played from 0 to 1.
  var show = document.querySelector('.show'), box = document.querySelector('.sumup'), asks = document.querySelector('.asks'), knows = document.querySelector('.knows'), heads = all('.names2 button', show), acts = all('.sc', show), now = -1, run = 0;
  all('.rwave i', show).forEach(function (b, i) { b.style.setProperty('--h', (4 + 46 * Math.abs(Math.sin(i * 1.43) * Math.cos(i * 0.51 + 0.4))).toFixed(1) + 'px'); b.style.setProperty('--i', i); });
  function play(i, p) {
    if (i !== now) { now = i; heads.forEach(function (h, k) { h.setAttribute('aria-expanded', k === i); h.parentNode.classList.toggle('on', k === i); }); acts.forEach(function (a, k) { a.classList.toggle('on', k === i); a.classList.toggle('past', k < i); }); }
    pose(acts[i], p);
  }
  function pose(a, p) {
    a.style.setProperty('--p', p.toFixed(4));
    all('[data-at]', a).forEach(function (e) { e.classList.toggle('in', p >= +e.dataset.at && !(e.dataset.out && p >= +e.dataset.out)); });
    all('[data-cut]', a).forEach(function (e) { e.classList.toggle('cut', p >= +e.dataset.cut); }); all('[data-lit]', a).forEach(function (e) { e.classList.toggle('lit', p >= +e.dataset.lit); });
    all('[data-type]', a).forEach(function (e) { var s = e.dataset.type; e.textContent = s.slice(0, Math.round(Math.min(1, p / (+e.dataset.span || 0.4)) * s.length)); });
    all('[data-pct]', a).forEach(function (e) { var v = Math.min(99, Math.round(p / 0.62 * 100)); e.textContent = v + '%'; e.previousElementSibling.firstChild.style.width = v + '%'; });
    all('[data-pick]', a).forEach(function (e) { e.classList.toggle('in', +e.dataset.pick === Math.min(2, Math.floor(p * 3))); }); all('[data-clock]', a).forEach(function (e) { e.textContent = '0:' + ('0' + Math.floor(p * 42)).slice(-2); });
  }
  // Pressed by hand, it plays by itself.
  function roll(i) { cancelAnimationFrame(run); if (still) return play(i, 1); var from = performance.now(); (function go(t) { var p = Math.min(1, Math.max(0, t - from) / 2600); play(i, p); if (p < 1) run = requestAnimationFrame(go); })(from); }
  heads.forEach(function (h, i) { h.addEventListener('click', function () { roll(i); }); }); play(0, still ? 1 : 0); [box, asks, knows].forEach(function (b) { pose(b, still ? 1 : 0); });
  box.addEventListener('click', function (e) { var b = e.target.closest('.box'); if (b) b.setAttribute('aria-pressed', b.getAttribute('aria-pressed') !== 'true'); });
  // An address the first site had: it opens the calendar's own act.
  function named2() { if (location.hash === '#calendar') roll(2); }
  addEventListener('hashchange', named2); named2();
  // The sound that gathers into the icon at the end.
  all('.gather i', document).forEach(function (b, i, a) { var v = Math.abs(Math.sin(i * 1.31) * Math.cos(i * 0.47 + 0.6)); b.style.setProperty('--x', i - (a.length - 1) / 2); b.style.height = (5 + v * 112).toFixed(1) + 'px'; });

  // Dictation: hold the key, let go, and the words land where the cursor is.
  var desk = document.querySelector('.desk'), key = desk.querySelector('.fn'), out = desk.querySelector('.typed-in'), tip = desk.querySelector('.desk-tip'), first = tip.textContent, lines = JSON.parse(desk.dataset.lines), at = 0, from = 0, busy = 0, bars = all('.pill i', desk), beat;
  function phase(p) {
    desk.dataset.at = p; clearInterval(beat); bars.forEach(function (b) { b.style.height = ''; });
    if (p === 'talk' && !still) beat = setInterval(function () { bars.forEach(function (b, i) { b.style.height = 3 + Math.random() * (i % 3 ? 11 : 16) + 'px'; }); }, 90);
  }
  function text(n) { while (out.children.length > n) out.lastChild.remove(); while (out.children.length < n) { var s = document.createElement('span'); s.textContent = (out.children.length ? ' ' : '') + lines[out.children.length]; out.appendChild(s); } at = n; }
  function down() { if (from || busy) return; from = Date.now(); if (at === lines.length) text(0); phase('talk'); tip.textContent = tip.dataset.talk; }
  function up() {
    if (!from) return; var held = Date.now() - from; from = 0; if (held < 350) { phase(''); tip.textContent = tip.dataset.short; return; }
    phase('write'); tip.textContent = tip.dataset.write; busy = setTimeout(function () { busy = 0; text(at + 1); phase(''); tip.textContent = at === lines.length ? tip.dataset.end : tip.dataset.again; }, 900);
  }
  key.addEventListener('pointerdown', function (e) { if (e.button) return; try { key.setPointerCapture(e.pointerId); } catch (x) {} down(); });
  ['pointerup', 'pointercancel', 'lostpointercapture', 'blur'].forEach(function (n) { key.addEventListener(n, up); });
  key.addEventListener('contextmenu', function (e) { e.preventDefault(); });
  key.addEventListener('keydown', function (e) { if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); if (!e.repeat) down(); } });
  key.addEventListener('keyup', function (e) { if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); up(); } });

  window.QuillTry = {
    who: function (s, known) { timers.forEach(clearTimeout); timers = []; stage(s, known); }, name: type, letters: egs.join('').length, turns: rows.length, lines: lines.length, show: function (i, p) { cancelAnimationFrame(run); play(i, p); }, acts: acts.length, sum: function (p) { pose(box, p); }, ask: function (p) { pose(asks, p); }, ai: function (p) { pose(knows, p); },
    // Not while someone is holding the key themselves.
    desk: function (p, n) { if (from || busy) return false; phase(p); text(n); tip.textContent = p ? tip.dataset[p] : n ? n === lines.length ? tip.dataset.end : tip.dataset.again : first; return true; }
  };
})();
