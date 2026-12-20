// The sample Quill. A small copy of the app's own behaviour over made-up notes:
// no microphone, no sound, nothing sent, and everything is gone on reload.
(function () {
  var app = document.querySelector('.app'); if (!app) return;
  var D = JSON.parse(document.getElementById('quill-data').textContent), C = D.copy, I = D.icons, COLORS = D.colors;
  var still = matchMedia('(prefers-reduced-motion: reduce)').matches, hover = matchMedia('(hover: hover)').matches;
  var $ = function (s, r) { return (r || app).querySelector(s); }, $$ = function (s, r) { return Array.prototype.slice.call((r || app).querySelectorAll(s)); };
  var list = $('.list'), top = $('.sidetop'), pane = $('.pane'), rec = $('.rec'), layer = $('.layer'), bulk = $('.bulk');
  var esc = function (s) { return String(s).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); };
  var fill = function (s) { var a = [].slice.call(arguments, 1), i = 0; return s.replace(/%@|%d/g, function () { return a[i++]; }); };
  var mmss = function (s) { return Math.floor(s / 60) + ':' + ('0' + Math.floor(s % 60)).slice(-2); };
  var tell = function (d) { document.dispatchEvent(new CustomEvent('quill', { detail: d })); }, step = function (d) { document.dispatchEvent(new CustomEvent('quill-step', { detail: d })); };
  var copyOf = function (x) { return JSON.parse(JSON.stringify(x)); };
  var notes = D.notes, gone = [], S = { open: notes[0].id, sel: null, find: false, q: '', source: 'mic', mic: 0, model: { mac: 1, ios: 0 }, clean: true, sums: true, cal: false, cloud: true, vol: 0.8, live: null, side: 'new' }, made = 0, player = null, toastTimer, undo = null;
  var touch = function () { return app.classList.contains('phone') || app.classList.contains('tablet'); }, phone = function () { return app.classList.contains('phone'); }, os = function () { return touch() ? 'ios' : 'mac'; };
  var byId = function (id) { return notes.find(function (n) { return n.id === id; }); }, cur = function () { return byId(S.open); };
  var text = function (n) { return n.turns.map(function (t) { return t.text; }).join(' ').trim(); }, shown = function (n) { return n.sp && !n.sp.hidden; };
  var who = function (n, id) { return n.sp.list.find(function (s) { return s.id === id; }); }, nameOf = function (s) { return s.name || fill(C.speakerN, s.id + 1); };
  var btn = function (act, icon, label, more) { return '<button type="button" data-do="' + act + '" title="' + esc(label) + '" aria-label="' + esc(label) + '"' + (more || '') + '>' + I[icon] + '</button>'; };
  var edits = function (path) { return ' contenteditable="true" spellcheck="false" data-edit="' + path + '"'; };

  // Redrawing replaces what has the focus: it goes to the same control, or the nearest one left.
  function mark(e) { if (!e || !app.contains(e) || !e.dataset) return null; var d = e.dataset, s = d.edit ? '[data-edit="' + d.edit + '"]' : d.do ? '[data-do="' + d.do + '"]' + ['note', 'i', 'tab', 'side', 'sp'].map(function (k) { return d[k] == null ? '' : '[data-' + k + '="' + d[k] + '"]'; }).join('') : e.matches('.field input') ? '.field input' : null; return s && { s: s, at: d.edit ? caretAt(e) : null }; }
  function caretAt(e) { var s = getSelection(); if (!s.rangeCount || !e.contains(s.anchorNode)) return null; var r = s.getRangeAt(0).cloneRange(); r.selectNodeContents(e); r.setEnd(s.anchorNode, s.anchorOffset); return r.toString().length; }
  function back(m) {
    if (!m || (document.activeElement && document.activeElement !== document.body)) return; var ok = function (e) { return e && !e.disabled && e.getClientRects().length && getComputedStyle(e).visibility !== 'hidden'; };
    var e = [m.s, '.pane .tools button:not(:disabled)', '.pane .card button', '.trashmany:not(:disabled)', '.row[aria-current=true]', '.row', '.rec'].reduce(function (f, s) { return f || $$(s).filter(ok)[0]; }, null); if (!e) return; e.focus({ preventScroll: true });
    if (m.at != null && e.dataset.edit) { var w = document.createTreeWalker(e, 4), n, left = m.at; while ((n = w.nextNode())) { if (left <= n.length) { getSelection().collapse(n, left); break; } left -= n.length; } }
  }
  function holding(fn) { return function () { var m = layer.hidden && mark(document.activeElement); fn.apply(null, arguments); if (m) back(m); }; }

  // ---- The list
  function matches() { var q = S.q.trim().toLowerCase(); return notes.filter(function (n) { return !q || (n.title + ' ' + n.date + ' ' + text(n) + ' ' + (n.sum ? [n.sum.over].concat(n.sum.keys, n.sum.todos.map(function (t) { return t.t + ' ' + t.w + ' ' + t.u; })).join(' ') : '')).toLowerCase().indexOf(q) >= 0; }); }
  function drawTop() {
    var t = touch(), h = t ? '' : '<span class="lights" aria-hidden="true"><i></i><i></i><i></i></span><div class="acts">' + btn('find', 'find', C.find, ' class="ic find' + (S.q ? ' lit' : '') + '"' + (S.sel ? ' disabled' : '')) + btn('import', 'add', C.import, ' class="ic add"' + (S.sel || S.live ? ' disabled' : '')) + '<button type="button" class="cap" data-do="select">' + (S.sel ? (S.sel.length ? C.cancel : C.done) : C.select) + '</button></div>';
    if (S.sel) { var all = matches().filter(free), full = all.length && all.every(function (n) { return S.sel.indexOf(n.id) >= 0; }); h += '<div class="line"><b class="count">' + fill(C.nSelected, S.sel.length) + '</b><button type="button" class="cap" data-do="all">' + (full ? C.none : C.all) + '</button>' + (t ? '<button type="button" class="cap" data-do="select">' + (S.sel.length ? C.cancel : C.done) + '</button>' : '') + '</div>'; }
    else if (S.find) h += '<div class="line"><label class="field">' + I.find + '<input type="text" placeholder="' + esc(C.find) + '" aria-label="' + esc(C.find) + '" value="' + esc(S.q) + '">' + '<button type="button" data-do="clear" aria-label="' + esc(C.clear) + '"' + (S.q ? '' : ' hidden') + '>' + I.x + '</button></label>' + (t ? '<button type="button" class="cap" data-do="find">' + C.cancel + '</button>' : '') + '</div>';
    else {
      var m = S.model[os()], label = m < 0 ? C.off : D.models[os()][m];
      h += '<div class="line">' + (t ? '' : '<button type="button" class="pick in" data-do="source" aria-label="' + esc(C.source) + '"><span class="mic">' + (S.source !== 'system' ? I.mic : '') + (S.source === 'both' ? '<small>+</small>' : '') + (S.source !== 'mic' ? I.laptop : '') + '</span>' + I.chev + '</button>') + '<button type="button" class="pick mod" data-do="model" aria-label="' + esc(C.method + ', ' + label) + '"' + (S.live || notes.some(function (n) { return n.work && n.work.kind === 'transcribe'; }) ? ' disabled' : '') + '>' + I.wave + '<span>' + esc(label) + '</span>' + I.chev + '</button>' + (t ? btn('select', 'sel', C.select, ' class="tap"') + btn('find', 'big', C.find, ' class="tap"') + btn('settings', 'gear', C.settings, ' class="tap"') : '') + '</div>';
    }
    top.innerHTML = h;
  }
  function free(n) { return !n.work && !(S.live && S.live.id === n.id); }
  function rowHTML(n) {
    var live = S.live && S.live.id === n.id, on = S.sel ? S.sel.indexOf(n.id) >= 0 : n.id === S.open, pre = live ? C.recording : n.work && n.work.kind !== 'sum' && n.work.kind !== 'who' ? n.work.title : n.only ? C.audio : text(n);
    return '<li><button type="button" class="row' + (live ? ' live' : n.work ? ' busy' : '') + '" data-do="row" data-note="' + n.id + '" aria-current="' + on + '"' + (S.sel && !free(n) ? ' disabled' : '') + '>' + (S.sel ? '<span class="mark' + (on ? ' on' : '') + '"></span>' : '') + '<span class="m"><time>' + esc(n.date) + '</time>' + (n.only && !live && !n.work ? '<em>' + C.only + '</em>' : '') + (n.sum ? '<em>' + C.sum + '</em>' : '') + '<i class="dot"></i>' + (live ? '<span class="run">' + mmss((Date.now() - S.live.start) / 1000) + '</span>' : '') + '</span><b>' + esc(n.title || n.date) + '</b><span class="pre">' + esc(pre) + '</span></button></li>';
  }
  function drawList() {
    var m = matches(), at = list.scrollTop;
    list.innerHTML = notes.length ? m.length ? m.map(rowHTML).join('') : '<li class="nothing">' + I.big + '<span>' + C.noResults + '</span></li>' : '<li class="nothing"><span>' + C.noneYet + '</span></li>'; list.scrollTop = at;
    app.classList.toggle('selecting', !!S.sel); rec.hidden = !!S.sel; rec.classList.toggle('on', !!S.live); rec.setAttribute('aria-label', S.live ? C.stop : C.rec);
    bulk.hidden = !(S.sel && phone()); if (S.sel) bulk.innerHTML = trashMany();
  }
  var trashMany = function () { return '<button type="button" class="trashmany" data-do="deletemany"' + (S.sel.length ? '' : ' disabled') + '>' + I.trash + (S.sel.length === 1 ? C.delNote : fill(C.delNotes, S.sel.length)) + '</button>'; };

  // ---- The note
  function tools(n) {
    var k = n.work && n.work.kind, sumTab = n.tab === 'summary', off = n.work ? ' disabled' : '', h;
    if (n.cand) return '';
    h = k ? btn('stopwork', 'stop', { transcribe: C.xTranscribe, again: C.xAgain, sum: C.xSum, who: C.xWho }[k], ' class="stopwork"') : sumTab ? btn('resum', 'retry', C.resum, ' class="retry"') : btn('retry', 'retry', n.only ? C.transcribe : C.retry, ' class="retry' + (n.only ? ' ring' : '') + '"');
    h += '<u></u>' + btn('copy', 'copy', C.copy, n.only || k === 'transcribe' || (sumTab && !n.sum) ? ' disabled' : '') + btn('save', 'save', C.save, k === 'transcribe' ? ' disabled' : '');
    if (!sumTab && !n.sum && k !== 'sum' && S.sums) h += btn('sum', 'spark', C.makeSum, ' class="spark' + (n.fresh && !k ? ' ring' : '') + '"' + (n.only ? ' disabled' : off));
    if (!sumTab) h += btn('people', 'people', C.who, ' class="people"' + (n.only ? ' disabled' : off));
    return '<div class="tools">' + h + '<u></u>' + btn('trash', 'trash', C.trash, ' class="del"' + off) + '</div>';
  }
  function workHTML(n, over) { var w = n.work; return '<div class="work' + (over ? ' over' : '') + '" role="status"><b>' + esc(w.title) + '</b>' + (w.pct == null ? '' : '<span><i><u style="width:' + w.pct + '%"></u></i><small>' + w.pct + '%</small></span>') + '</div>'; }
  function turnHTML(n, t, i) { var s = who(n, t.who); return '<div class="turn" data-s="' + t.s + '" style="--c:' + COLORS[s.color] + '"><div class="w"><button type="button" class="who" data-do="name" data-sp="' + s.id + '">' + esc(nameOf(s)) + '</button><time>' + mmss(t.s) + '</time></div><p' + edits('turn.' + i) + '>' + esc(t.text) + '</p></div>'; }
  function sumHTML(n, s, ro) {
    var ed = function (p) { return ro ? '' : edits(p); }, g = [];
    g.push('<h3>' + C.heads[0] + '</h3><div' + ed('sum.over') + '>' + esc(s.over) + '</div>');
    g.push('<h3>' + C.heads[1] + '</h3><ul>' + s.keys.map(function (k, i) { return '<li><span' + ed('sum.key.' + i) + '>' + esc(k) + '</span></li>'; }).join('') + (ro ? '' : '<li class="new"><button type="button" data-do="addkey">' + C.newItem + '</button></li>') + '</ul>');
    g.push('<h3>' + C.heads[2] + '</h3>' + s.todos.map(function (t, i) { return '<div class="check"><button type="button" class="tick" data-do="tick" data-i="' + i + '" aria-pressed="' + !!t.done + '" aria-label="' + esc(t.t) + '"' + (ro ? ' disabled' : '') + '></button><span><b' + ed('sum.todo.' + i) + '>' + esc(t.t) + '</b>' + (t.w || t.u ? '<small>' + esc(t.w) + (t.w && t.u ? '<u>·</u>' : '') + esc(t.u) + '</small>' : '') + '</span></div>'; }).join('') + (ro ? '' : '<div class="check new"><i></i><button type="button" data-do="addtodo">' + C.newTask + '</button></div>'));
    return g.join('');
  }
  // Words that differ between two texts, marked the way the app marks them.
  function marks(a, b) {
    var x = a.split(' '), y = b.split(' '), L = [], i, j; for (i = x.length; i >= 0; i--) { L[i] = []; for (j = y.length; j >= 0; j--) L[i][j] = i === x.length || j === y.length ? 0 : x[i] === y[j] ? 1 + L[i + 1][j + 1] : Math.max(L[i + 1][j], L[i][j + 1]); }
    var p = [], q = [], was = false, count = 0; i = j = 0; var m = function (w) { return '<mark>' + esc(w) + '</mark>'; };
    while (i < x.length || j < y.length) { if (i < x.length && j < y.length && x[i] === y[j]) { p.push(esc(x[i++])); q.push(esc(y[j++])); was = false; } else { if (!was) count++; was = true; if (j >= y.length || (i < x.length && L[i + 1][j] >= L[i][j + 1])) p.push(m(x[i++])); else q.push(m(y[j++])); } }
    return { a: p.join(' ').replace(/<\/mark> <mark>/g, ' '), b: q.join(' ').replace(/<\/mark> <mark>/g, ' '), count: count };
  }
  function compareHTML(n) {
    var sum = n.cand.kind === 'sum', c = sum ? C.cmpSum : C.cmpText, count = 0, a = '', b = '';
    if (sum) { a = sumHTML(n, n.sum, true); b = sumHTML(n, n.cand.sum, true); }
    else n.turns.forEach(function (t, i) {
      var d = marks(t.text, n.cand.turns[i]), s = shown(n) && who(n, t.who), head = s ? '<div class="w" style="--c:' + COLORS[s.color] + '"><span class="who">' + esc(nameOf(s)) + '</span><time>' + mmss(t.s) + '</time></div>' : ''; count += d.count; a += head + '<p>' + d.a + '</p>'; b += head + '<p>' + d.b + '</p>';
    });
    var card = function (k, title, act, body, label) { return '<section class="card' + (S.side === k ? ' shown' : '') + '"><header><b>' + title + '</b><button type="button" data-do="' + act + '">' + label + '</button></header><div class="' + (sum ? 'sum' : 'cmp') + '">' + body + '</div></section>'; };
    return '<div class="compare"><p class="ask"><b>' + c[0] + '</b>' + (count ? '<span>' + (count === 1 ? C.change1 : fill(C.changes, count)) + '</span>' : '') + '</p><div class="sides" role="group"><button type="button" data-do="side" data-side="old" aria-pressed="' + (S.side === 'old') + '">' + c[1] + '</button><button type="button" data-do="side" data-side="new" aria-pressed="' + (S.side === 'new') + '">' + c[2] + '</button></div><div class="cards">' + card('old', c[1], 'keep', a, c[3]) + card('new', c[2], 'use', b, c[4]) + '</div><button type="button" class="take" data-do="' + (S.side === 'new' ? 'use' : 'keep') + '">' + (S.side === 'new' ? c[4] : c[3]) + '</button></div>';
  }
  function bodyHTML(n) {
    var k = n.work && n.work.kind, live = S.live && S.live.id === n.id;
    if (live) return '<div class="idle"><i>' + I.bigmic + '</i><b>' + C.recNow + ' · <span class="run">' + mmss((Date.now() - S.live.start) / 1000) + '</span></b><span>' + (S.model[os()] < 0 ? C.afterOff : C.after) + '</span></div><div class="phonebar">' + C.recNow + '<time class="run">' + mmss((Date.now() - S.live.start) / 1000) + '</time><button type="button" class="halt" data-do="rec" aria-label="' + esc(C.stop) + '"></button></div>';
    if (k === 'transcribe') return '<div class="mid">' + workHTML(n) + '</div>';
    if (n.only) return '<div class="idle kept"><i>' + I.bigwave + '</i><b>' + C.audio + '</b><span>' + C.kept + '</span></div>';
    if (n.cand && (n.cand.kind === 'sum') === (n.tab === 'summary')) return compareHTML(n);
    if (n.tab === 'summary') return k === 'sum' && !n.sum ? '<div class="mid">' + workHTML(n) + '</div>' : '<div class="body sum" role="tabpanel">' + sumHTML(n, n.sum) + '</div>' + (k === 'sum' ? '<div class="veil">' + workHTML(n, true) + '</div>' : '');
    var veil = k === 'again' || k === 'who' ? '<div class="veil">' + workHTML(n, true) + '</div>' : '';
    if (shown(n)) {
      var chips = n.sp.list.map(function (s) { var mine = 0; n.turns.forEach(function (t, i) { if (t.who === s.id) mine += (n.turns[i + 1] ? n.turns[i + 1].s : n.sec) - t.s; }); return '<button type="button" data-do="name" data-sp="' + s.id + '" style="--c:' + COLORS[s.color] + '">' + esc(nameOf(s)) + '<small>' + mmss(mine) + '</small></button>'; }).join('');
      return '<div class="chips">' + chips + btn('editwho', 'pencil', C.editWho, ' class="edit"') + '</div><div class="body turns" role="tabpanel">' + n.turns.map(function (t, i) { return turnHTML(n, t, i); }).join('') + '</div>' + veil;
    }
    return '<div class="body plain" role="tabpanel">' + n.turns.map(function (t, i) { return '<p' + edits('turn.' + i) + '>' + esc(t.text) + '</p>'; }).join('') + '</div>' + veil;
  }
  function drawNote() {
    var n = cur(), old = $('.body', pane), y = old && pane.dataset.note === S.open + (n && n.tab) ? old.scrollTop : 0;
    if (S.sel && !phone()) { pane.innerHTML = '<div class="idle many"><i>' + I.sel + '</i><b>' + (S.sel.length ? S.sel.length === 1 ? C.one : fill(C.many, S.sel.length) : C.noSel) + '</b>' + trashMany() + '</div>'; return; }
    if (!n) { pane.innerHTML = '<div class="idle none"><i>' + (notes.length ? I.doc : I.bigwave) + '</i><b>' + (notes.length ? C.choose : C.noRec) + '</b><span>' + (notes.length ? C.chooseMore : C.noRecMore) + '</span></div>'; return; }
    var live = S.live && S.live.id === n.id, tabbed = n.sum || (n.work && n.work.kind === 'sum'); if (!tabbed) n.tab = 'text';
    var tags = (live ? S.model[os()] < 0 : n.only) ? [C.only] : n.tags;
    var typing = $('.title:focus', pane), html = '<article data-id="' + n.id + '" class="' + (n.only ? 'only' : '') + '"><div class="head"><p class="meta"><time>' + esc(n.meta) + '</time>' + tags.map(function (x) { return '<span class="' + (x.indexOf('NO') ? 'on' : '') + '">' + x + '</span>'; }).join('<span>·</span>') + '</p><h2 class="title"' + edits('title') + ' data-ph="' + esc(n.date) + '">' + esc(n.title) + '</h2>' + (live ? '' : '<div class="audio"><button type="button" class="play" data-do="play" aria-label="' + esc(C.play) + '">' + (player && player.n === n ? I.pause : I.play) + '</button><div class="wave" aria-hidden="true"></div><span class="clock">' + mmss(n.at || 0) + ' / ' + mmss(n.sec) + '</span>' + btn('volume', S.vol ? 'vol' : 'mute', C.volume, ' class="vol"') + '</div>') + '</div>' +
      (tabbed ? '<div class="tabs" role="tablist" data-on="' + n.tab + '">' + ['text', 'summary'].map(function (k, i) { var spin = n.tab !== k && n.work && (n.work.kind === 'sum') === (k === 'summary'), dot = n.tab !== k && n.cand && (n.cand.kind === 'sum') === (k === 'summary'); return '<button type="button" role="tab" data-do="tab" data-tab="' + k + '" aria-selected="' + (n.tab === k) + '" tabindex="' + (n.tab === k ? 0 : -1) + '">' + C.tabs[i] + (spin ? '<i class="spin"></i>' : dot ? '<i class="wait"></i>' : '') + '</button>'; }).join('') + '</div>' : '') + bodyHTML(n) + (live ? '' : tools(n)) + '</article>';
    if (typing && typing.closest('article').dataset.id === n.id) {
      var box = document.createElement('div'), was = typing.closest('article'), head = was.firstElementChild; box.innerHTML = html; var next = box.firstElementChild, top2 = next.firstElementChild; was.className = next.className;
      head.firstElementChild.replaceWith(top2.firstElementChild); while (typing.nextElementSibling) typing.nextElementSibling.remove(); while (top2.children.length > 1) head.appendChild(top2.children[1]); while (head.nextElementSibling) head.nextElementSibling.remove(); while (next.children.length > 1) was.appendChild(next.children[1]);
    } else pane.innerHTML = html;
    pane.dataset.note = S.open + n.tab; var b = $('.body', pane); if (b) b.scrollTop = y; wave(n);
  }
  drawTop = holding(drawTop); drawList = holding(drawList); drawNote = holding(drawNote);
  function draw() { var m = layer.hidden && mark(document.activeElement); drawTop(); drawList(); drawNote(); if (m) back(m); }

  // One-point bars, three points apart, as the app draws them.
  function wave(n) {
    var box = $('.wave', pane); if (!box || !n) return; var w = box.clientWidth; if (!w) return;
    var at = (n.at || 0) / n.sec, c = Math.floor((w + 2) / 3), gap = (w - c) / (c - 1), seed = n.seed, grey = '', blue = '';
    for (var i = 0; i < c; i++) { var x = i / c * 60 + seed * 9, level = (0.28 + 0.72 * Math.pow(Math.sin(x * 0.55 + seed), 2)) * (0.3 + 0.7 * Math.abs(Math.sin(x * 2.3) * Math.cos(x * 0.9 + seed))), h = Math.max(2, Math.min(40, level * 42)), d = 'M' + (i * (1 + gap) + 0.5).toFixed(2) + ' ' + (22 - h / 2).toFixed(1) + 'v' + h.toFixed(1); if (i / c < at) blue += d; else grey += d; }
    box.innerHTML = '<svg viewBox="0 0 ' + w + ' 44" aria-hidden="true"><path class="rest" d="' + grey + '"/><path class="heard" d="' + blue + '"/></svg>';
  }
  function showAt(n) {
    if (cur() !== n) return; var c = $('.clock', pane); if (c) c.textContent = mmss(n.at) + ' / ' + mmss(n.sec); wave(n); var now = null;
    $$('.turn', pane).forEach(function (t) { t.classList.remove('now'); if (+t.dataset.s <= n.at) now = t; }); if (now && player && n.at < n.sec) now.classList.add('now');
  }
  function stopPlay() { if (!player) return; clearInterval(player.timer); tell('pause'); player = null; var b = $('.play', pane); if (b) { b.innerHTML = I.play; b.setAttribute('aria-label', C.play); } $$('.turn.now', pane).forEach(function (t) { t.classList.remove('now'); }); }
  function play(n) {
    if (player) return stopPlay(); if ((n.at || 0) >= n.sec) n.at = 0; var last = Date.now(), b = $('.play', pane); player = { n: n }; tell('play'); b.innerHTML = I.pause; b.setAttribute('aria-label', C.pause);
    player.timer = setInterval(function () { var now = Date.now(), was = n.at || 0; n.at = Math.min(n.sec, was + Math.max(0, now - last) / 1000); last = now; showAt(n); if (n.at >= n.sec) stopPlay(); }, 50);
  }

  // ---- Toasts, menus, questions, and sheets
  function toast(t, back) { var el = $('.toast'); undo = back || null; el.innerHTML = esc(t) + (back ? '<button type="button" data-do="undo">' + C.undo + '</button>' : ''); el.classList.add('on'); clearTimeout(toastTimer); toastTimer = setTimeout(function () { el.classList.remove('on'); }, back ? 5000 : 1800); }
  var from = null, spot0 = null;
  function shut() { layer.back = null; if (layer.hidden) return; layer.hidden = true; layer.innerHTML = ''; layer.className = 'layer'; if (from && from.isConnected) from.focus({ preventScroll: true }); back(spot0); from = spot0 = null; }
  function raise(kind, html) { if (layer.hidden) { from = document.activeElement; spot0 = mark(from); } layer.hidden = false; layer.className = 'layer ' + kind; layer.innerHTML = html; }
  function place(anchor, above) {
    var box = layer.firstElementChild, a = app.getBoundingClientRect(), r = anchor.getBoundingClientRect(), W = parseFloat(getComputedStyle(app).width), H = parseFloat(getComputedStyle(app).height), k = a.width / W, b = box.getBoundingClientRect(), w = b.width / k, h = b.height / k;
    var x = Math.max(8, Math.min(W - w - 8, (r.left - a.left) / k + (above ? (r.width / k - w) / 2 : 0))), y = above ? (r.top - a.top) / k - h - 8 : (r.bottom - a.top) / k + 5; if (y + h > H - 8) y = (r.top - a.top) / k - h - 6; box.style.left = x + 'px'; box.style.top = Math.max(8, y) + 'px';
  }
  var menuActs = [];
  function menu(anchor, groups, above) {
    menuActs = []; var spot = { getBoundingClientRect: (function (r) { return function () { return r; }; })(anchor.getBoundingClientRect()) };
    raise('menus', '<div class="menu" role="menu">' + groups.map(function (g) { return '<div>' + (g.head ? '<p>' + esc(g.head) + '</p>' : '') + g.items.map(function (i) { menuActs.push(i); return '<button type="button" role="menuitem" data-do="menuitem" data-i="' + (menuActs.length - 1) + '"' + (i.off ? ' disabled' : '') + '><i>' + (i.on ? I.tick : '') + '</i>' + esc(i.t) + (i.sub ? '<em>›</em>' : '') + '</button>'; }).join('') + '</div>'; }).join('') + '</div>'); layer.spot = spot; layer.above = above; place(spot, above);
    var f = $('button:not(:disabled)', layer); if (f) f.focus({ preventScroll: true });
  }
  function ask(title, message, buttons) { menuActs = buttons.concat([{ t: C.cancel, go: function () {} }]); raise('asks', '<div class="askbox" role="alertdialog" aria-label="' + esc(title) + '"><img src="/assets/icon-180.png" alt="" width="52" height="52"><b>' + esc(title) + '</b><p>' + esc(message) + '</p>' + menuActs.map(function (b, i) { return '<button type="button" data-do="menuitem" data-i="' + i + '" class="' + (b.bad ? 'bad' : '') + '">' + esc(b.t) + '</button>'; }).join('') + '</div>'); $('button:last-child', layer).focus({ preventScroll: true }); }
  function sheet(html, cls) { raise('sheets ' + (cls || ''), '<div class="sheetbox" role="dialog" aria-modal="true">' + html + '</div>'); var f = $('button:not(:disabled), input, a', layer); if (f) f.focus({ preventScroll: true }); }

  // ---- Recording, transcribing, summing up
  function later(n, fn, ms) { n.timers = (n.timers || []).concat(setTimeout(fn, ms)); }
  function halt(n) { (n.timers || []).forEach(clearTimeout); n.timers = []; n.work = null; }
  function refresh(n) { drawList(); drawTop(); if (S.open === n.id) drawNote(); }
  function work(n, kind, stages, speed, done) {
    var at = stages ? 0 : null, now = function () { return stages ? stages.filter(function (s) { return at >= s[0]; }).pop()[1] : null; }; n.work = { kind: kind, title: now(), pct: at }; refresh(n);
    (function on() {
      var was = n.work.title; n.work.pct = at; n.work.title = now(); var box = S.open === n.id && $('.work', pane);
      if (was !== n.work.title) refresh(n); else if (box) { $('u', box).style.width = at + '%'; $('small', box).textContent = at + '%'; }
      if (at < 99) { at = Math.min(99, at + 2 + Math.floor(Math.random() * 6)); later(n, on, speed); } else later(n, function () { n.work = null; done(); refresh(n); }, 240);
    })();
  }
  // Who really spoke, kept apart from what the person corrects.
  function heard(n) { n.turns.forEach(function (t) { t.orig = t.who; }); }
  // What to try next is said only about the note on screen, and not over a recording.
  function hint(n, name) { if (S.open === n.id && !S.live) step(name); }
  function newNote(src) { var n = copyOf(src); n.id = 'new-' + (++made); n.seed = 4 + made * 3; heard(n); notes.unshift(n); list.scrollTop = 0; return n; }
  function record() {
    app.classList.add('tried'); stopPlay(); S.sel = null; S.find = false; S.q = ''; var n = newNote(D.fresh[made % D.fresh.length]); n.only = true; S.open = n.id; S.live = { id: n.id, start: Date.now() }; app.classList.add('open'); rec.classList.remove('hint'); tell('start'); step('recording'); draw();
    S.live.tick = setInterval(function () { $$('.run').forEach(function (t) { t.textContent = mmss((Date.now() - S.live.start) / 1000); }); }, 250); S.live.end = setTimeout(finish, 12000);
  }
  function finish() {
    var l = S.live; if (!l) return; clearInterval(l.tick); clearTimeout(l.end); S.live = null; tell('stop'); var n = byId(l.id); n.sec = Math.max(1, Math.round((Date.now() - l.start) / 1000)); spread(n);
    if (S.model[os()] < 0) { draw(); step('kept'); } else transcribe(n);
  }
  function spread(n) { var all = n.turns.reduce(function (s, t) { return s + t.text.length; }, 0), at = 0; n.turns.forEach(function (t) { t.s = Math.floor(at / all * n.sec); at += t.text.length; }); }
  function transcribe(n) { n.only = false; n.fresh = true; step('transcribing'); work(n, 'transcribe', S.clean ? [[0, C.transcribing], [60, C.cleaning]] : [[0, C.transcribing]], 130, function () { hint(n, S.sums ? 'written' : 'plain'); }); }
  function again(n) {
    work(n, 'again', S.clean ? [[0, C.again], [60, C.cleaning]] : [[0, C.again]], 90, function () {
      var next = n.turns.map(function (t) { return (n.alt || []).reduce(function (s, p) { return s.replace(p[0], p[1]); }, t.text); });
      if (next.every(function (x, i) { return x === n.turns[i].text; })) { toast(C.sameText); return; } n.cand = { kind: 'text', turns: next }; S.side = 'new'; hint(n, 'compare');
    });
  }
  function sumUp(n, compare) {
    n.fresh = false; n.tab = 'summary'; n.work = { kind: 'sum', title: n.sum ? C.resumming : C.summing }; step('summing'); refresh(n);
    later(n, function () { n.work = null; var s = copyOf(n.sum0); if (compare) { n.cand = { kind: 'sum', sum: s }; S.side = 'new'; hint(n, 'compare'); } else { if (n.sum) toast(C.sameSum); n.sum = n.sum || s; hint(n, 'summed'); } refresh(n); }, 2800);
  }
  function findWho(n) { if (n.tab !== 'text') n.tab = 'text'; step('who'); work(n, 'who', [[0, C.finding]], 70, function () { var ids = []; n.turns.forEach(function (t) { t.who = t.orig; if (ids.indexOf(t.who) < 0) ids.push(t.who); }); n.sp = { list: ids.map(function (i) { return { id: i, name: '', color: i }; }) }; hint(n, 'named'); }); }
  function change(n, message, fn) { var before = copyOf({ sp: n.sp, turns: n.turns }); fn(); var used = n.turns.map(function (t) { return t.who; }); n.sp.list = n.sp.list.filter(function (s) { return used.indexOf(s.id) >= 0; }); toast(message, function () { n.sp = before.sp; n.turns = before.turns; refresh(n); }); refresh(n); }

  // ---- Speakers
  function nameBox(n, id, anchor) {
    var s = who(n, id), c = s.color; raise('menus', '<form class="namer"><div><button type="button" class="swatch" data-do="palette" aria-label="' + esc(C.color) + '" style="--c:' + COLORS[c] + '"></button><input type="text" aria-label="' + esc(C.name) + '" value="' + esc(s.name) + '" placeholder="' + esc(fill(C.speakerN, s.id + 1)) + '" maxlength="30" autocomplete="off"></div><div class="palette" hidden>' + COLORS.map(function (x, i) { return '<button type="button" data-do="color" data-i="' + i + '" style="--c:' + x + '" aria-pressed="' + (i === c) + '" aria-label="' + esc(C.color) + ' ' + (i + 1) + '"></button>'; }).join('') + '</div><div class="ends"><button type="button" data-do="shut">' + C.cancel + '</button><button type="submit" class="go">' + C.saveName + '</button></div></form>');
    var form = layer.firstElementChild; form.dataset.c = c; place(anchor); var f = $('input', form); f.focus({ preventScroll: true }); f.select();
    form.onsubmit = function (e) { e.preventDefault(); var name = f.value.trim(), col = +form.dataset.c, back = layer.back; shut(); if (name !== s.name || col !== s.color) change(n, name === s.name ? C.recolored : C.renamed, function () { var t = who(n, id); t.name = name; t.color = col; }); if (back) manage(n); };
  }
  function manage(n) { sheet('<h4>' + C.editWho + '</h4><p>' + C.editMore + '</p><div class="people">' + n.sp.list.map(function (s) { var t = n.turns.filter(function (x) { return x.who === s.id; }).length; return '<div style="--c:' + COLORS[s.color] + '"><i></i><span><b>' + esc(nameOf(s)) + '</b><small>' + fill(C.turns, t) + '</small></span><button type="button" data-do="whomenu" data-sp="' + s.id + '" aria-label="' + esc(fill(C.moreFor, nameOf(s))) + '">' + I.dots + '</button></div>'; }).join('') + '</div><div class="ends"><button type="button" class="go" data-do="shut">' + C.done + '</button></div>'); layer.back = null; }
  function whoMenu(n, id, anchor) {
    var s = who(n, id), others = n.sp.list.filter(function (x) { return x.id !== id; }), count = n.turns.filter(function (t) { return t.who === id; }).length;
    menu(anchor, [{ items: [{ t: C.rename, keep: 1, go: function () { nameBox(n, id, layer.spot); layer.back = true; } }, { t: C.merge, sub: 1, keep: 1, off: !others.length, go: function () { menu(layer.spot, [{ head: C.merge, items: others.map(function (o) { return { t: nameOf(o), go: function () { change(n, fill(C.merged, nameOf(s), nameOf(o)), function () { n.turns.forEach(function (t) { if (t.who === id) t.who = o.id; }); }); manage(n); } }; }) }]); } }, { t: C.split, off: count < 2, keep: 1, go: function () { splitter(n, id); } }] }]);
  }
  function splitter(n, id) {
    var s = who(n, id), mine = n.turns.map(function (t, i) { return [t, i]; }).filter(function (x) { return x[0].who === id; }), moved = {};
    function drawIt() { var c = Object.keys(moved).length; sheet('<h4>' + esc(fill(C.splitTitle, nameOf(s))) + '</h4><p>' + fill(C.splitMore, c, mine.length) + '</p><div class="split">' + mine.map(function (x) { return '<div><time>' + mmss(x[0].s) + '</time><span>' + esc(x[0].text) + '</span><div class="two"><button type="button" data-do="move" data-i="' + x[1] + '" data-to="" aria-pressed="' + !moved[x[1]] + '">' + esc(nameOf(s)) + '</button><button type="button" data-do="move" data-i="' + x[1] + '" data-to="1" aria-pressed="' + !!moved[x[1]] + '">' + C.newWho + '</button></div></div>'; }).join('') + '</div><div class="ends apart"><button type="button" data-do="shut">' + C.cancel + '</button><button type="button" class="go" data-do="split"' + (c && c < mine.length ? '' : ' disabled') + '>' + C.splitGo + '</button></div>', 'wide'); }
    drawIt(); acts.move = function (b) { if (b.dataset.to) moved[b.dataset.i] = 1; else delete moved[b.dataset.i]; var i = b.dataset.i, to = b.dataset.to; drawIt(); $('[data-i="' + i + '"][data-to="' + to + '"]', layer).focus({ preventScroll: true }); };
    acts.split = function () { shut(); change(n, C.changedWho, function () { var next = Math.max.apply(null, n.sp.list.map(function (x) { return x.id; })) + 1, taken = n.sp.list.map(function (x) { return x.color; }), col = 0; while (taken.indexOf(col) >= 0 && col < COLORS.length - 1) col++; n.sp.list.push({ id: next, name: '', color: col }); Object.keys(moved).forEach(function (i) { n.turns[i].who = next; }); }); };
  }

  // ---- Deleting, saving, importing
  function drop(ids) { ids.forEach(function (id) { var n = byId(id), at = notes.indexOf(n); halt(n); n.cand = null; gone.unshift(n); notes.splice(at, 1); if (S.open === id) { S.open = !phone() && notes.length ? (notes[at] || notes[at - 1]).id : null; app.classList.remove('open'); } }); stopPlay(); S.sel = null; step('deleted'); draw(); }
  function words(n, kind, md, named) {
    if (kind === 'summary') { var s = n.sum, h = function (x) { return (md ? '## ' : '') + x; }; return (md ? '# ' : '') + (n.title || n.date) + '\n\n' + [h(C.heads[0]), s.over, '', h(C.heads[1])].concat(s.keys.map(function (k) { return '- ' + k; }), ['', h(C.heads[2])], s.todos.map(function (t) { return '- ' + (md ? '[' + (t.done ? 'x' : ' ') + '] ' : '') + t.t + (t.w || t.u ? ' (' + [t.w, t.u].filter(Boolean).join(', ') + ')' : ''); })).join('\n') + '\n'; }
    return n.turns.map(function (t) { return (named && shown(n) ? (md ? '**' : '') + nameOf(who(n, t.who)) + (md ? '**' : '') + ' (' + mmss(t.s) + ')\n' : '') + t.text; }).join('\n\n') + '\n';
  }
  function saveBox(n) {
    var v = { text: !n.only, names: !!shown(n), summary: !!n.sum, md: false, name: n.title || n.date };
    var clean = function () { return v.name.replace(/[\/\\:*?"<>|]/g, '-').trim() || 'Quill Recording'; }, files = function () { var x = v.md ? '.md' : '.txt'; return (v.text ? [clean() + x] : []).concat(v.summary ? [clean() + '-summary' + x] : []); };
    var row = function (k, t, off) { return '<button type="button" class="opt' + (k === 'names' ? ' inner' : '') + '" role="checkbox" data-do="opt" data-k="' + k + '" aria-checked="' + !!v[k] + '"' + (off ? ' disabled' : '') + '><i class="tick" aria-pressed="' + !!v[k] + '"></i>' + t + '</button>'; };
    function drawIt() {
      sheet('<h4>' + C.save + '</h4><p>' + C.saveMore + '</p><h5>' + C.items + '</h5>' + row('text', C.textFile, n.only) + (shown(n) ? row('names', C.withNames, !v.text) : '') + (n.sum ? row('summary', C.tabs[1]) : '') + row('audio', C.audioFile, true) + '<small class="why">' + C.noSound + '</small><h5>' + C.format + '</h5><div class="two wide"><button type="button" data-do="fmt" data-md="" aria-pressed="' + !v.md + '">' + C.plain + '</button><button type="button" data-do="fmt" data-md="1" aria-pressed="' + v.md + '">' + C.markdown + '</button></div><h5>' + C.fileName + '</h5><input type="text" class="text" aria-label="' + esc(C.fileName) + '" value="' + esc(v.name) + '"><small class="why files">' + esc(files().join('  ')) + '</small><div class="ends"><button type="button" data-do="shut">' + C.cancel + '</button><button type="button" class="go" data-do="savefiles"' + (files().length ? '' : ' disabled') + '>' + C.saveGo + '</button></div>');
      $('.text', layer).oninput = function () { v.name = this.value; $('.files', layer).textContent = files().join('  '); };
    }
    drawIt(); acts.opt = function (b) { var k = b.dataset.k; v[k] = !v[k]; drawIt(); $('[data-k=' + k + ']', layer).focus({ preventScroll: true }); }; acts.fmt = function (b) { v.md = !!b.dataset.md; drawIt(); $('[data-md="' + (v.md ? 1 : '') + '"]', layer).focus({ preventScroll: true }); };
    acts.savefiles = function () { var f = files(), k = [].concat(v.text ? 'text' : [], v.summary ? 'summary' : []); f.forEach(function (name, i) { var a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([words(n, k[i], v.md, v.names)], { type: 'text/plain;charset=utf-8' })); a.download = name; setTimeout(function () { a.click(); URL.revokeObjectURL(a.href); }, i * 250); }); shut(); toast(f.length > 1 ? C.saved2 : v.text ? C.savedText : C.savedSum); };
  }
  function importer() {
    var f = null, m = S.model.mac < 0 ? 1 : S.model.mac;
    (function panel() { sheet('<p>' + C.pickFile + '</p><div class="files">' + D.files.map(function (x, i) { return '<button type="button" data-do="file" data-i="' + i + '" aria-pressed="' + (f === i) + '">' + I.sound + '<span>' + esc(x.file) + '</span><small>' + mmss(x.sec) + '</small></button>'; }).join('') + '</div><div class="ends"><button type="button" data-do="shut">' + C.cancel + '</button><button type="button" class="go" data-do="pickfile"' + (f == null ? ' disabled' : '') + '>' + C.pick + '</button></div>'); acts.file = function (b) { f = +b.dataset.i; panel(); $('[aria-pressed=true]', layer).focus({ preventScroll: true }); }; })();
    var method = function () { sheet('<h4>' + C.import + '</h4><p>' + esc(D.files[f].file) + '</p><h5>' + C.method + '</h5><small class="why">' + C.here.mac + '</small>' + D.models.mac.map(function (x, i) { return '<button type="button" class="opt" role="radio" data-do="how" data-i="' + i + '" aria-checked="' + (i === m) + '"><i class="tick" aria-pressed="' + (i === m) + '"></i>' + esc(x) + '</button>'; }).join('') + '<div class="ends apart"><button type="button" data-do="shut">' + C.cancel + '</button><button type="button" class="go" data-do="runimport">' + C.transcribe + '</button></div>', 'narrow'); };
    acts.pickfile = method; acts.how = function (b) { m = +b.dataset.i; method(); $('[aria-checked=true]', layer).focus({ preventScroll: true }); };
    acts.runimport = function () { stopPlay(); shut(); var n = newNote(D.files[f]); spread(n); S.open = n.id; app.classList.add('open'); S.q = ''; S.find = false; draw(); transcribe(n); };
  }

  // ---- Settings, on a phone and a tablet
  function settings(page) {
    var sw = function (k, t) { return '<button type="button" class="cell" role="switch" data-do="switch" data-k="' + k + '" aria-checked="' + S[k] + '"><span>' + t + '</span><i class="sw"></i></button>'; }, go = function (p, t, v) { return '<button type="button" class="cell" data-do="page" data-p="' + p + '"><span>' + t + '</span><em>' + (v || '') + '</em>' + I.next + '</button>'; }, group = function (t, h) { return (t ? '<h5>' + t + '</h5>' : '') + '<div class="cells">' + h + '</div>'; }, h = '', P = C.pages;
    if (!page) h = group(P.notes, go('models', P.models)) + group(P.links, go('cal', P.cal, S.cal ? P.on : P.off)) + group(P.sync, go('cloud', 'iCloud', S.cloud ? P.on : P.off)) + group('', go('gone', P.gone, gone.length || '')) + group(P.app, go('about', P.about, D.version));
    if (page === 'models') h = group(P.model, '<button type="button" class="cell" data-do="setmodel" data-i="-1"><span>' + C.off + '</span>' + (S.model.ios < 0 ? I.tick : '') + '</button>' + D.models.ios.map(function (m, i) { return '<button type="button" class="cell" data-do="setmodel" data-i="' + i + '"><span>' + esc(m) + '</span>' + (S.model.ios === i ? I.tick : '') + '</button>'; }).join('')) + group('', sw('clean', P.clean)) + group('', sw('sums', P.sums));
    if (page === 'cal') h = group('', sw('cal', P.cal)) + '<small class="why">' + P.calMore + '</small>';
    if (page === 'cloud') h = group('', sw('cloud', P.cloud)) + '<small class="why">' + P.cloudMore + '</small>';
    if (page === 'gone') h = gone.length ? group('', gone.map(function (n, i) { return '<div class="cell"><span><b>' + esc(n.title || n.date) + '</b><small>' + P.days + '</small></span><button type="button" data-do="restore" data-i="' + i + '">' + P.restore + '</button></div>'; }).join('')) : '<p class="empty">' + P.goneNone + '</p>';
    if (page === 'about') h = group('', '<div class="cell"><span>' + P.version + '</span><em>' + D.version + '</em></div><a class="cell" href="' + D.privacy + '"><span>' + P.privacy + '</span>' + I.next + '</a><a class="cell" href="' + D.support + '"><span>' + P.support + '</span>' + I.next + '</a>');
    sheet('<header>' + (page ? '<button type="button" data-do="page" data-p="" aria-label="' + esc(C.settings) + '">' + I.back + '</button>' : '<i></i>') + '<b>' + (page ? { models: P.models, cal: P.cal, cloud: 'iCloud', gone: P.gone, about: P.about }[page] : C.settings) + '</b><button type="button" data-do="shut">' + C.done + '</button></header><div class="pagebody">' + h + '</div>', 'settings'); layer.page = page || ''; $('header button', layer).focus({ preventScroll: true });
  }

  // ---- What every button does
  var acts = {
    row: function (b) { var id = b.dataset.note; if (S.sel) { var i = S.sel.indexOf(id); if (i < 0) S.sel.push(id); else S.sel.splice(i, 1); draw(); return refocus('[data-note="' + id + '"]'); } if (id !== S.open) stopPlay(); S.open = id; app.classList.add('open'); drawList(); drawNote(); refocus('[data-note="' + id + '"]'); },
    back: function () { if (S.live) return; stopPlay(); app.classList.remove('open'); draw(); },
    rec: function () { if (S.live) finish(); else record(); },
    tab: function (b) { cur().tab = b.dataset.tab; drawNote(); refocus('[role=tab][aria-selected=true]'); },
    play: function () { play(cur()); },
    copy: function () { var n = cur(), t = words(n, n.tab === 'summary' ? 'summary' : 'text', false, true).trim(); if (navigator.clipboard) navigator.clipboard.writeText(t).then(function () { toast(C.copied); }, function () {}); },
    retry: function () { var n = cur(); if (n.only) transcribe(n); else again(n); },
    sum: function () { sumUp(cur()); },
    resum: function () { var n = cur(); if (n.sum.edited) ask(C.resumAsk, C.resumMore, [{ t: C.resumGo, go: function () { sumUp(n, true); } }]); else sumUp(n); },
    stopwork: function () { var n = cur(), k = n.work.kind; halt(n); if (k === 'transcribe') n.only = true; draw(); step('tip'); },
    keep: function () { var n = cur(); n.cand = null; refresh(n); step('tip'); },
    use: function () { var n = cur(), c = n.cand; n.cand = null; if (c.kind === 'sum') n.sum = c.sum; else n.turns.forEach(function (t, i) { t.text = c.turns[i]; }); refresh(n); step('tip'); },
    side: function (b) { S.side = b.dataset.side; drawNote(); },
    people: function (b) { var n = cur(); if (!n.sp) return findWho(n); menu(b, [{ items: [{ t: C.editWhoMenu, off: n.sp.hidden, keep: 1, go: function () { manage(n); } }, { t: C.findAgain, keep: 1, go: function () { ask(C.againAsk, C.againMore, [{ t: C.againGo, bad: 1, go: function () { n.sp.hidden = false; findWho(n); } }]); } }] }, { items: [{ t: n.sp.hidden ? C.showWho : C.hideWho, go: function () { n.sp.hidden = !n.sp.hidden; drawNote(); } }, { t: C.delWho, keep: 1, go: function () { ask(C.delWhoAsk, C.delWhoMore, [{ t: C.del, bad: 1, go: function () { n.sp = null; drawNote(); } }]); } }] }], true); },
    editwho: function () { manage(cur()); }, name: function (b) { nameBox(cur(), +b.dataset.sp, b); }, whomenu: function (b) { whoMenu(cur(), +b.dataset.sp, b); },
    palette: function () { var p = $('.palette', layer); p.hidden = !p.hidden; }, color: function (b) { var f = $('.namer', layer); f.dataset.c = b.dataset.i; $('.swatch', f).style.setProperty('--c', COLORS[b.dataset.i]); $('.palette', f).hidden = true; $('input', f).focus(); },
    trash: function () { var n = cur(); if (n.sum) ask(C.whatDel, C.allMore, [{ t: C.sumOnly, go: function () { var s = n.sum; n.sum = null; n.tab = 'text'; draw(); toast(C.sumGone, function () { n.sum = s; draw(); }); } }, { t: C.whole, bad: 1, go: function () { drop([n.id]); } }]); else ask(C.delAsk, C.delMore, [{ t: C.del, bad: 1, go: function () { drop([n.id]); } }]); },
    deletemany: function () { var ids = S.sel.slice(); ask(ids.length === 1 ? C.delAsk : fill(C.delAskN, ids.length), ids.length === 1 ? C.delMore : C.delMoreN, [{ t: C.del, bad: 1, go: function () { drop(ids); } }]); },
    save: function () { saveBox(cur()); }, 'import': importer, settings: function () { settings(); }, page: function (b) { settings(b.dataset.p); },
    'switch': function (b) { var k = b.dataset.k; S[k] = !S[k]; settings(layer.page); $('[data-k=' + k + ']', layer).focus({ preventScroll: true }); draw(); }, setmodel: function (b) { S.model.ios = +b.dataset.i; settings('models'); draw(); }, restore: function (b) { var n = gone.splice(+b.dataset.i, 1)[0]; notes.push(n); notes.sort(function (x, y) { return y.order - x.order; }); settings('gone'); draw(); },
    volume: function (b) { raise('menus', '<div class="volume">' + I.vol0 + '<input type="range" min="0" max="1" step="0.01" value="' + S.vol + '" aria-label="' + esc(C.volume) + '">' + I.vol + '</div>'); place(b); var r = $('input', layer); r.oninput = function () { S.vol = +r.value; var v = $('.vol', pane); if (v) v.innerHTML = S.vol ? I.vol : I.mute; }; r.focus({ preventScroll: true }); },
    find: function () { if (S.find) { S.find = false; S.q = ''; } else S.find = true; drawTop(); drawList(); if (S.find) $('.field input').focus({ preventScroll: true }); },
    clear: function () { S.q = ''; drawTop(); drawList(); $('.field input').focus({ preventScroll: true }); },
    select: function () { if (S.live) return; S.sel = S.sel ? null : []; S.find = false; S.q = ''; stopPlay(); draw(); },
    all: function () { var a = matches().filter(free).map(function (n) { return n.id; }); S.sel = a.every(function (i) { return S.sel.indexOf(i) >= 0; }) ? [] : a; draw(); },
    source: function (b) { var set = function (k) { return function () { S.source = k; drawTop(); }; }; menu(b, [{ head: C.source, items: [['mic', C.sources[0]], ['system', C.sources[1]], ['both', C.sources[2]]].map(function (x) { return { t: x[1], on: S.source === x[0], go: set(x[0]) }; }) }, { head: C.sources[0], items: D.mics.map(function (m, i) { return { t: m, on: S.mic === i, off: !!S.live, go: function () { S.mic = i; } }; }) }]); },
    model: function (b) { var k = os(), set = function (i) { return function () { S.model[k] = i; drawTop(); }; }; menu(b, [{ items: [{ t: C.off, on: S.model[k] < 0, go: set(-1) }] }, { head: C.cloud, items: D.models.cloud.map(function (m) { return { t: m, off: 1 }; }) }, { head: C.here[k], items: D.models[k].map(function (m, i) { return { t: m, on: S.model[k] === i, go: set(i) }; }) }]); },
    menuitem: function (b) { var i = menuActs[+b.dataset.i]; if (!i.keep) shut(); i.go(); }, shut: shut, undo: function () { var u = undo; undo = null; $('.toast').classList.remove('on'); if (u) u(); },
    tick: function (b) { var n = cur(), t = n.sum.todos[+b.dataset.i]; t.done = !t.done; b.setAttribute('aria-pressed', t.done); },
    addkey: function () { var n = cur(); n.sum.keys.push(''); n.sum.edited = true; drawNote(); caret('sum.key.' + (n.sum.keys.length - 1)); }, addtodo: function () { var n = cur(); n.sum.todos.push({ t: '', w: '', u: '' }); n.sum.edited = true; drawNote(); caret('sum.todo.' + (n.sum.todos.length - 1)); }
  };
  function refocus(s) { var b = $(s); if (b) b.focus({ preventScroll: true }); }
  function caret(p) { refocus('[data-edit="' + p + '"]'); }
  app.addEventListener('click', function (e) {
    if (e.target === layer) return shut(); var w = e.target.closest('.wave'); if (w) { var r = w.getBoundingClientRect(), n = cur(); n.at = Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)) * n.sec; return showAt(n); }
    var b = e.target.closest('[data-do]'); if (!b || b.disabled) return; var m = mark(b); acts[b.dataset.do](b); if (!/^add/.test(b.dataset.do)) prune(); if (layer.hidden) back(m);
  });
  function prune() { var n = cur(); if (!n || !n.sum) return; var all = n.sum.keys.length + n.sum.todos.length; n.sum.keys = n.sum.keys.filter(function (x) { return x.trim(); }); n.sum.todos = n.sum.todos.filter(function (x) { return x.t.trim(); }); if (n.sum.keys.length + n.sum.todos.length !== all) drawNote(); }
  // Text is typed straight into the note, as in the app.
  app.addEventListener('input', function (e) {
    if (e.target.closest('.field')) { S.q = e.target.value; $('[data-do=clear]').hidden = !S.q; return drawList(); }
    var p = e.target.dataset.edit; if (!p) return; var n = cur(), v = e.target.innerText.replace(/\n+$/, ''), k = p.split('.');
    if (p === 'title') n.title = v.replace(/\s+/g, ' ').trim(); else if (k[0] === 'turn') n.turns[k[1]].text = v; else { n.sum.edited = true; if (k[1] === 'over') n.sum.over = v; if (k[1] === 'key') n.sum.keys[k[2]] = v; if (k[1] === 'todo') n.sum.todos[k[2]].t = v; } if (!v) e.target.textContent = ''; drawList();
  });
  app.addEventListener('focusout', function (e) { var p = e.target.dataset && e.target.dataset.edit, to = e.relatedTarget; if (!p || !/^sum\.(key|todo)/.test(p) || (to && to.closest && to.closest('[data-do]'))) return; setTimeout(function () { if (!$('[data-edit]:focus', pane)) prune(); }, 0); });
  app.addEventListener('paste', function (e) { if (!e.target.closest('[data-edit]')) return; e.preventDefault(); document.execCommand('insertText', false, e.clipboardData.getData('text/plain')); });
  app.addEventListener('keydown', function (e) {
    if (e.isComposing) return; var p = e.target.dataset && e.target.dataset.edit, k = e.key;
    if (k === 'Escape') { if (!layer.hidden) { e.preventDefault(); return shut(); } if (S.find) return acts.find(); if (S.sel) return acts.select(); if (p) e.target.blur(); return; }
    if (k === 'Enter' && p && p.indexOf('turn')) { e.preventDefault(); if (/^sum\.key/.test(p) && e.target.textContent.trim()) acts.addkey(); else if (/^sum\.todo/.test(p) && e.target.textContent.trim()) acts.addtodo(); else e.target.blur(); return; }
    if (e.target.closest('[role=tab]') && (k === 'ArrowLeft' || k === 'ArrowRight')) { e.preventDefault(); return acts.tab({ dataset: { tab: cur().tab === 'text' ? 'summary' : 'text' } }); }
    if (!layer.hidden && (k === 'ArrowDown' || k === 'ArrowUp') && e.target.closest('.menu, .askbox')) { e.preventDefault(); var a = $$('button:not(:disabled)', layer), i = a.indexOf(document.activeElement); a[(i + (k === 'ArrowDown' ? 1 : a.length - 1)) % a.length].focus(); }
    if (!layer.hidden && k === 'Tab') { var f = $$('button:not(:disabled), input, a', layer).filter(function (x) { return x.getClientRects().length; }), j = f.indexOf(document.activeElement); if (e.shiftKey ? j <= 0 : j === f.length - 1) { e.preventDefault(); f[e.shiftKey ? f.length - 1 : 0].focus(); } }
  });
  list.addEventListener('scroll', function () { top.classList.toggle('over', list.scrollTop > 4); });
  notes.forEach(function (n, i) { n.seed = i + 1; n.tab = 'text'; heard(n); });
  draw(); if ('ResizeObserver' in window) new ResizeObserver(function () { wave(cur()); }).observe(app); if (!still) rec.classList.add('hint');
  window.Quill = {
    refresh: function () { shut(); draw(); }, stop: function () { if (S.live) finish(); stopPlay(); }, close: function () { app.classList.remove('open'); },
    // From the watch: the recording alone, until someone asks for the text.
    arrive: function (sec) { S.q = ''; S.find = false; var n = newNote(D.fresh[made % D.fresh.length]); n.only = true; n.sec = sec; spread(n); S.open = n.id; S.sel = null; draw(); }, state: function () { return { open: S.open, notes: notes, gone: gone.length, live: !!S.live }; }
  };
})();
