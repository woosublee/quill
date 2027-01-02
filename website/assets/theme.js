// Light or dark: the system's choice until the button is pressed, then this browser remembers it.
(function () {
  var root = document.documentElement, dark = matchMedia('(prefers-color-scheme: dark)'), b = document.querySelector('.theme');
  var kept = function () { try { return localStorage.getItem('theme'); } catch (e) { return null; } };
  function set(t) { root.dataset.theme = t; b.setAttribute('aria-label', t === 'dark' ? b.dataset.light : b.dataset.dark); b.title = b.getAttribute('aria-label'); document.dispatchEvent(new Event('theme')); }
  b.addEventListener('click', function () { var t = root.dataset.theme === 'dark' ? 'light' : 'dark'; try { localStorage.setItem('theme', t); } catch (e) {} if (document.startViewTransition && !matchMedia('(prefers-reduced-motion: reduce)').matches) document.startViewTransition(function () { set(t); }); else set(t); });
  dark.addEventListener('change', function () { if (!kept()) set(dark.matches ? 'dark' : 'light'); }); set(root.dataset.theme || 'light');
})();
