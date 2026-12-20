// Eight scenes stop in the window and play as you scroll, forwards and back, with
// a moment to look at the start and the end. A scene too tall for the window
// doesn't stop: it is worked by hand, as everything is with Reduce Motion.
(function () {
  // Turned on or off while the page is open, the page starts over with it.
  var motion = matchMedia('(prefers-reduced-motion: reduce)'); motion.addEventListener('change', function () { location.reload(); }); if (motion.matches) return;
  // The room keeps the space the sheet grows into, so nothing beside it moves.
  var T = window.QuillTry, room = document.querySelector('.room'), hero = document.querySelector('.hero'), shore = document.querySelector('.shore'), said = document.querySelector('.said-demo'), who = document.querySelector('.who-demo'), desk = document.querySelector('.desk');
  var cuts = said.querySelectorAll('.quote s'), radios = said.querySelectorAll('input'), queued = false, wide = 0, clamp = function (v) { return Math.max(0, Math.min(1, v)); }, part = function (q, a, b) { return clamp((q - a) / (b - a)); };
  document.documentElement.classList.add('moves');

  var lastWho = '', lastDesk = '', gather = document.querySelector('.gather');
  var scenes = [
    { el: document.getElementById('who'), long: 3.4, end: 0.94, play: function (q) {
      var known = Math.ceil(part(q, 0.30, 0.64) * T.turns - 0.001), s = q < 0.13 ? 'plain' : known < 1 ? 'busy' : 'done', letters = Math.round(part(q, 0.68, 0.86) * T.letters), k = s + known + '/' + letters;
      if (k === lastWho) return; if (s + known !== lastWho.split('/')[0]) T.who(s, known); T.name(letters); lastWho = k;
    } },
    { el: said, long: 3.2, end: 0.92, play: function (q) {
      var all = true; cuts.forEach(function (c, i) { var t = part(q, 0.16 + i * 0.2, 0.16 + (i + 1) * 0.2); c.style.setProperty('--cut', clamp(t * 1.6).toFixed(3)); var gone = t > 0.84; c.classList.toggle('out', gone); if (!gone) all = false; });
      radios[all ? 1 : 0].checked = true;
    } },
    { el: document.getElementById('dictation'), long: 3.8, end: 0.94, play: function (q) {
      // Each sentence: the key goes down, comes up, and the words land.
      var n = T.lines, each = 0.74 / n, t = (q - 0.12) / each, i = Math.max(0, Math.min(n, Math.floor(t))), f = t - i, p = t < 0 || i === n ? '' : f < 0.5 ? 'talk' : f < 0.66 ? 'write' : '', c = t < 0 ? 0 : i === n ? n : f < 0.66 ? i : i + 1, k = p + c;
      if (k !== lastDesk && T.desk(p, c)) lastDesk = k;
    } },
    { el: document.getElementById('data'), long: 6.4, end: 0.97, play: function (q) {
      // Each act finishes a little before the next one comes in.
      var t = part(q, 0.02, 0.99) * T.acts, i = Math.min(T.acts - 1, Math.floor(t)); T.show(i, clamp((t - i) / 0.78));
    } },
    { el: document.getElementById('summary'), long: 3.8, end: 0.95, play: function (q) { T.sum(part(q, 0.04, 0.9)); } },
    // The downloads are there all along; only the sound above them moves.
    { el: document.getElementById('get'), long: 2.9, end: 0.9, play: function (q) { gathered(part(q, 0.05, 0.82)); } },
    { el: document.getElementById('ask'), long: 3.2, end: 0.95, play: function (q) { T.ask(part(q, 0.08, 0.86)); } },
    { el: document.getElementById('ai'), long: 4.6, end: 0.95, play: function (q) { T.ai(part(q, 0.07, 0.9)); } }
  ];
  // A scene that no longer stops goes back to being worked by hand, from its start.
  function hands() {
    if (scenes[0].on !== scenes[0].was && !scenes[0].on) { T.who('plain', 0); T.name(0); lastWho = ''; }
    if (scenes[1].on !== scenes[1].was) { if (!scenes[1].on) cuts.forEach(function (c) { c.classList.remove('out'); c.style.removeProperty('--cut'); }); said.dataset.as = scenes[1].on || radios[0].checked ? 'said' : 'tidy'; }
    if (scenes[2].on !== scenes[2].was && !scenes[2].on) { T.desk('', 0); lastDesk = ''; }
    scenes.forEach(function (s) { s.was = s.on; });
  }
  function gathered(v) { gather.style.setProperty('--j', (v * v * (3 - 2 * v)).toFixed(4)); }
  // A scene stops only where all of it fits, at its fullest. The heights stay while
  // it is measured: a page that got shorter for a moment would lose the reader's place.
  function fit() {
    wide = innerWidth; var H = document.documentElement.clientHeight, at = who.dataset.at; room.style.minHeight = '';
    who.classList.add('full'); var tall = Math.ceil(who.getBoundingClientRect().height); who.classList.remove('full'); room.style.minHeight = tall + 'px';
    var held = scenes.filter(function (s) { var r = s.el.getBoundingClientRect(); return s.on && r.top <= 1 && r.bottom >= innerHeight - 1; })[0], q = held && -held.el.getBoundingClientRect().top / Math.max(1, held.el.offsetHeight - (fit.seen || innerHeight));
    scenes.forEach(function (s) { s.el.classList.remove('stops'); s.on = s.el.querySelector('.stick').firstElementChild.offsetHeight <= H - 24; s.el.classList.toggle('stops', s.on); s.el.style.height = s.on ? Math.round(s.long * H) + 'px' : ''; });
    hands();
    if (held && held.on) { var b = held.el.getBoundingClientRect(), want = scrollY + b.top + (held.el.offsetHeight - innerHeight) * clamp(q); if (Math.abs(want - scrollY) > 2) scrollTo({ top: want, behavior: 'instant' }); } fit.seen = innerHeight;
    if (!scenes[0].on) room.style.minHeight = '';
  }
  function run() {
    queued = false; var H = innerHeight, p = clamp(scrollY / Math.max(1, hero.offsetHeight));
    shore.style.transform = p ? 'translateY(' + (p * 46).toFixed(1) + 'px) scale(' + (1 - p * 0.07).toFixed(4) + ')' : '';
    scenes.forEach(function (s, i) { var r = s.el.getBoundingClientRect(), q; if (!s.on) { if (i > 2 && i !== 5 && !s.hand) { var m = s.el.getBoundingClientRect(); s.play(part(H * 0.45 - m.top, 0, m.height * 0.8)); } return; } q = clamp(-r.top / Math.max(1, r.height - H)); s.q = q; s.play(q); });
    if (!scenes[5].on) { var G = gather.getBoundingClientRect(); gathered(part(H - G.top, G.height * 0.9, Math.min(H * 0.72, H - G.top + document.documentElement.scrollHeight - H - scrollY - 30))); }
    var d = desk.parentNode.parentNode.parentNode.getBoundingClientRect(); desk.style.setProperty('--in', (1 - Math.pow(1 - part(H - d.top, 0, H * 0.95), 3)).toFixed(4));
  }
  function ask() { if (!queued) { queued = true; requestAnimationFrame(run); } }
  function to(s, q) { var r = s.el.getBoundingClientRect(); scrollTo({ top: scrollY + r.top + (r.height - innerHeight) * q, behavior: 'smooth' }); }
  // The download button scrolls down to the downloads, slowing as it arrives so their
  // sound is seen coming together. Any touch of the page takes over.
  var gliding = 0;
  function halt() { cancelAnimationFrame(gliding); gliding = 0; }
  function glide(s) {
    halt(); var from = scrollY, began = performance.now(), r = s.el.getBoundingClientRect(), goal = Math.min(from + r.top + (s.on ? (r.height - innerHeight) * s.end : 0), document.documentElement.scrollHeight - innerHeight);
    gliding = requestAnimationFrame(function step(now) {
      var t = clamp((now - began) / 1600), k = t < 0.4 ? 6.25 * t * t * t : 1 - 0.6 * Math.pow((1 - t) / 0.6, 3);
      scrollTo({ top: from + (goal - from) * k, behavior: 'instant' }); gliding = t < 1 ? requestAnimationFrame(step) : 0;
    });
  }
  ['wheel', 'touchstart', 'pointerdown', 'keydown', 'popstate'].forEach(function (n) { addEventListener(n, halt, { passive: true }); });
  document.querySelector('header .go').addEventListener('click', function (e) {
    if (e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    e.preventDefault(); if (location.hash !== '#get') history.pushState(null, '', '#get'); scenes[5].el.focus({ preventScroll: true }); glide(scenes[5]);
  });
  // The switch and the button go where scrolling would.
  said.addEventListener('change', function (e) { if (!scenes[1].on) return; e.stopImmediatePropagation(); to(scenes[1], e.target.value === 'tidy' ? scenes[1].end : 0.02); }, true);
  who.addEventListener('click', function (e) { if (!scenes[0].on || !e.target.closest('.find-who')) return; e.stopPropagation(); if (who.dataset.at === 'plain') to(scenes[0], 0.9); }, true);
  // A name goes to its own act; where the scene doesn't stop, it just plays.
  document.querySelector('.names2').addEventListener('click', function (e) { var b = e.target.closest('button'), s = scenes[3]; if (!b) return; if (!s.on) { s.hand = true; return; } e.stopPropagation(); var i = [].indexOf.call(document.querySelectorAll('.names2 button'), b); to(s, 0.02 + 0.97 * (i + 0.74) / T.acts); }, true);
  addEventListener('scroll', ask, { passive: true }); addEventListener('resize', function () { if (innerWidth !== wide || Math.abs(innerHeight - fit.h) > 140) { fit.h = innerHeight; fit(); } ask(); });
  fit.h = innerHeight; fit(); run(); if (document.fonts) document.fonts.ready.then(function () { fit(); run(); }); addEventListener('load', function () { fit(); run(); });
  window.QuillScenes = scenes;
})();
