// A recording, seen from outside the window: one-point bars as in the app, at the
// loudness of made-up speech. While it records, sound leaves the window on both sides.
(function () {
  var canvas = document.getElementById('line'), hero = canvas.parentNode, dev = document.querySelector('.dev'), g = canvas.getContext('2d');
  var still = matchMedia('(prefers-reduced-motion: reduce)').matches, PITCH = 5, TALL = 176, RATE = 23;
  var w = 0, h = 0, mid = 0, left = 0, right = 0, px = -999, py = -999, lift = 0, raf = 0, seen = true, last = 0, ink = '20 24 30', surge = 0, at = 0, to = 0;
  // Loudness the way talking has it: phrases of quick, uneven syllables that start
  // strong and trail off, with short breaths and now and then a longer pause between.
  function voice(seed) {
    var s = seed, r = function () { s = (s + 0x6D2B79F5) | 0; var t = Math.imul(s ^ s >>> 15, 1 | s); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
    var queue = [], loud = 1;
    return function () {
      if (!queue.length) {
        var n = 2 + Math.floor(r() * 7), k, i; loud = 0.62 + r() * 0.38;
        for (k = 0; k < n; k++) {
          var fall = 1 - 0.45 * Math.pow(k / n, 1.6), peak = loud * fall * (r() < 0.2 ? 0.24 + r() * 0.2 : 0.42 + 0.58 * Math.sqrt(r())), len = 1 + Math.floor(r() * r() * 5);
          queue.push(peak * (0.45 + r() * 0.35)); for (i = 0; i < len; i++) queue.push(peak * Math.pow(0.8, i) * (0.74 + r() * 0.3)); if (r() < 0.7) queue.push(peak * (0.06 + r() * 0.16)); if (r() < 0.12) queue.push(0.03 + r() * 0.04, 0.03 + r() * 0.04);
        }
        var rest = r() < 0.22 ? 12 + r() * 12 : 4 + r() * 6; if (r() < 0.4) queue.push(0.07 + r() * 0.06, 0.09 + r() * 0.06, 0.05); while (rest-- > 0) queue.push(0.012 + r() * 0.022);
      }
      return Math.min(1, queue.shift());
    };
  }
  var tape = [], say = voice(11); while (tape.length < 1400) tape.push(say());
  var take = null, playing = false, on = 0;   // what is being heard now: its levels, newest last, and how far it has come
  function bar(x, v, a, red) { var b = Math.max(2, v * TALL); g.fillStyle = red ? 'rgb(255 59 48 / ' + a.toFixed(3) + ')' : 'rgb(' + ink + ' / ' + a.toFixed(3) + ')'; g.beginPath(); g.roundRect(x - 0.75, mid - b / 2, 1.5, b, 0.75); g.fill(); }
  function size() {
    var a = hero.getBoundingClientRect(), b = dev.parentNode.getBoundingClientRect(), d = dev.getBoundingClientRect(), r = Math.min(devicePixelRatio || 1, 2);
    mid = b.top - a.top + b.height * 0.5; left = d.left - a.left; right = d.right - a.left; if (a.width === w && a.height === h) return;
    w = a.width; h = a.height; canvas.width = Math.round(w * r); canvas.height = Math.round(h * r); g.setTransform(r, 0, 0, r, 0, 0);
  }
  function frame(now) {
    raf = 0; if (!seen || document.hidden) { last = 0; return; } size(); var dt = last ? Math.min(0.1, (now - last) / 1000) : 0; last = now; g.clearRect(0, 0, w, h);
    if (take && take.live) { take.pos += dt * RATE; while (take.levels.length < Math.floor(take.pos) + 1) take.levels.push(take.say()); }
    on += ((take && take.live ? 1 : 0) - on) * Math.min(1, dt * (take && take.live ? 9 : 2.2)); if (on < 0.004 && take && !take.live) { take = null; on = 0; }
    at += (to - at) * Math.min(1, dt * 9); surge *= Math.pow(0.02, dt); lift += ((py > mid - 260 && py < mid + 260 ? 1 : 0) - lift) * Math.min(1, dt * 7);
    var frac = take ? take.pos - Math.floor(take.pos) : 0, reach = take ? (take.pos + 1) * PITCH : 0, shift = at / PITCH, slip = (shift - Math.floor(shift)) * PITCH, i, side, k;
    for (i = -1; i * PITCH < w + PITCH; i++) {
      var x = i * PITCH + 0.5 - slip, off = x < left ? left - x : x > right ? x - right : 0; if (!off) continue; if (take && on > 0.5 && off < reach) continue;
      var v = tape[(i + Math.floor(shift) + 2800) % 1400] * 0.5 * (1 + surge * 0.8), d = (x - px) / 92; v += Math.exp(-d * d) * lift * (0.16 + 0.5 * tape[(i * 7 + 2801) % 1400]); v *= 1 - on; bar(x, v, 0.15 + 0.32 * Math.min(1, v * 1.7));
    }
    if (take) for (side = -1; side < 2; side += 2) for (k = 0; k < take.levels.length; k++) {
      var far = (k + frac) * PITCH, X = side < 0 ? left - far : right + far; if (X < -2 || X > w + 2) break; if (far < 1) continue;
      var q = take.levels[take.levels.length - 1 - k], edge = Math.min(1, far / 10), fade = 0.9 - 0.55 * far / (side < 0 ? left || 1 : w - right || 1); bar(X, q * edge, Math.max(0.1, fade) * (0.45 + 0.55 * Math.min(1, q * 1.5)) * on, take.red);
    }
    var busy = (take && (take.live || on > 0.004)) || Math.abs(to - at) > 0.2 || surge > 0.01 || Math.abs(lift - (py > -900 ? lift : 0)) > 0.01; if ((busy || lift > 0.01) && !still) raf = requestAnimationFrame(frame); else last = 0;
  }
  function wake() { if (!raf) raf = requestAnimationFrame(frame); }
  function tint() { ink = getComputedStyle(document.documentElement).getPropertyValue('--wave').trim() || ink; wake(); }
  hero.addEventListener('pointermove', function (e) { if (still || e.pointerType === 'touch') return; var a = hero.getBoundingClientRect(); px = e.clientX - a.left; py = e.clientY - a.top; wake(); }, { passive: true });
  hero.addEventListener('pointerleave', function () { py = -999; wake(); });
  // Scrolling winds the tape, and winding it fast makes it louder.
  addEventListener('scroll', function () { if (still) return; var y = scrollY * 0.45; surge = Math.min(1, surge + Math.abs(y - to) / 260); to = y; wake(); }, { passive: true });
  document.addEventListener('quill', function (e) { var d = e.detail; if (still) return; if (d === 'play' || d === 'pause') playing = d === 'play';
    // A recording is what is seen, even while another note plays; the note is back once it stops.
    var recording = take && take.live && take.red, hear = function (red) { take = { live: true, red: red, levels: [], pos: 0, say: voice(Date.now() & 65535) }; };
    if (d === 'start') hear(true); else if (d === 'play' && !recording) hear(false); else if (d === 'stop' && take) { take.live = false; if (playing) hear(false); } else if (d === 'pause' && take && !take.red) take.live = false; wake(); });
  document.addEventListener('theme', tint); document.addEventListener('visibilitychange', wake);
  if ('IntersectionObserver' in window) new IntersectionObserver(function (e) { seen = e[0].isIntersecting; wake(); }).observe(hero);
  if ('ResizeObserver' in window) { var ro = new ResizeObserver(wake); ro.observe(hero); ro.observe(dev); }
  window.QuillWave = { now: function () { return take && take.live ? take.red ? 'recording' : 'playing' : ''; }, sample: function (seed, n) { var f = voice(seed), o = []; while (o.length < n) o.push(f()); return o; }, levels: function () { return take ? take.levels.slice() : []; } }; size(); tint();
})();
