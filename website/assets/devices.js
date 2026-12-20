// Choosing a device changes the window, the hint above it, and the downloads.
(function () {
  var dev = document.querySelector('.dev'), shore = dev.parentNode, app = dev.querySelector('.app'), bar = document.querySelector('.devs'), pill = bar.querySelector('i');
  var tabs = Array.prototype.slice.call(bar.querySelectorAll('[role=radio]')), hint = document.querySelector('.hintline'), still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  var LOOK = { computer: 'dev mac' + (/Windows/.test(navigator.userAgent) ? ' win' : ''), tablet: 'dev pad', phone: 'dev tel', watch: 'dev wrist' }, current = '', timer, wide = 0, w = { on: false };
  var mmss = function (s) { return Math.floor(s / 60) + ':' + ('0' + Math.floor(s % 60)).slice(-2); };
  var tell = function (what) { document.dispatchEvent(new CustomEvent('quill', { detail: what })); };
  function say(key) { hint.textContent = hint.dataset[key]; }
  function slide() { var t = tabs.find(function (t) { return t.dataset.dev === current; }); pill.style.width = t.offsetWidth + 'px'; pill.style.transform = 'translateX(' + t.offsetLeft + 'px)'; }
  // Every device keeps its real proportions; only its scale follows the page.
  function scale() {
    var x = innerWidth, y = innerHeight, fit = function (lo, v, hi) { return Math.max(lo, Math.min(hi, v)); };
    var z = { computer: Math.min((x - 28) / 1100, fit(0.84, (y - 290) / 720, 1)), tablet: Math.min((x - 48) / 1180, fit(0.7, (y - 350) / 840, 0.82)), phone: x < 640 ? Math.min(0.84, (x - 50) / 402) : fit(0.68, (y - 350) / 892, 0.84), watch: 1 }[current];
    dev.style.setProperty('--z', z.toFixed(4));
  }
  function wear(id) {
    dev.className = LOOK[id]; dev.dataset.look = id;
    app.classList.toggle('phone', id === 'phone'); app.classList.toggle('tablet', id === 'tablet'); app.classList.toggle('touch', id === 'phone' || id === 'tablet'); scale(); window.Quill.refresh();
  }
  function choose(id, quiet) {
    if (id === current) return; var first = !current; current = id; window.Quill.stop(); watchStop(false);
    tabs.forEach(function (t) { var on = t.dataset.dev === id; t.setAttribute('aria-checked', on); t.tabIndex = on ? 0 : -1; }); slide();
    document.querySelectorAll('.get > *').forEach(function (g) { g.classList.toggle('on', g.dataset.for.split(' ').indexOf(id) >= 0); });
    if (!quiet) say(id === 'watch' ? 'watch' : 'tip');
    clearTimeout(timer);
    if (first || still) { wear(id); return; }
    shore.classList.add('swap');
    timer = setTimeout(function () { wear(id); if (!quiet) window.Quill.close(); requestAnimationFrame(function () { requestAnimationFrame(function () { shore.classList.remove('swap'); }); }); }, 200);
  }
  var watch = dev.querySelector('.watch'), btn = watch.querySelector('.wbtn');
  function watchStart() {
    w.on = true; w.start = Date.now(); watch.classList.add('on'); btn.setAttribute('aria-label', btn.dataset.stop); tell('start'); say('recording'); watch.querySelector('time').textContent = '0:00';
    w.tick = setInterval(function () { watch.querySelector('time').textContent = mmss((Date.now() - w.start) / 1000); }, 250); w.end = setTimeout(function () { watchStop(true); }, 9000);
  }
  // What was recorded is kept at once, whatever is pressed next; only the walk over to the phone waits.
  function watchStop(send) {
    if (!w.on) return; w.on = false; clearInterval(w.tick); clearTimeout(w.end); watch.classList.remove('on'); btn.setAttribute('aria-label', btn.dataset.start); tell('stop');
    window.Quill.arrive(Math.max(1, Math.round((Date.now() - w.start) / 1000))); if (!send) return; say('sending');
    setTimeout(function () { if (current !== 'watch' || w.on) return; choose('phone', true); setTimeout(function () { window.Quill.close(); say('sent'); }, 260); }, 1300);
  }
  document.addEventListener('quill-step', function (e) { say(e.detail); });
  btn.addEventListener('click', function () { if (w.on) watchStop(true); else watchStart(); });
  bar.addEventListener('click', function (e) { var b = e.target.closest('[role=radio]'); if (b) choose(b.dataset.dev); });
  bar.addEventListener('keydown', function (e) { var step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key]; if (!step) return; e.preventDefault(); var t = tabs[(tabs.findIndex(function (x) { return x.dataset.dev === current; }) + step + tabs.length) % tabs.length]; choose(t.dataset.dev); t.focus(); });
  addEventListener('resize', function () { slide(); if (innerWidth !== wide) { wide = innerWidth; scale(); } });
  var u = navigator.userAgent, touch = navigator.maxTouchPoints > 1, own = /iPad/.test(u) || (/Macintosh/.test(u) && touch) || (/Android/.test(u) && !/Mobile/.test(u)) ? 'tablet' : /Android|iPhone|iPod/.test(u) || innerWidth < 640 ? 'phone' : 'computer';
  wide = innerWidth; choose(own); if (document.fonts) document.fonts.ready.then(slide);
})();
