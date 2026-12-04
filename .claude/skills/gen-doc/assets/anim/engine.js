/* Chaptered SVG animation engine: player + shared drawing helpers.
   Every scene is a pure function draw(t) -> SVG string, so scrubbing and stepping are exact. */
var MV = (function () {
  'use strict';
  var root = document.getElementById('mv');
  if (!root) return null;

  /* ---------------- math helpers ---------------- */
  var H = {};
  H.clamp = function (v, a, b) { return v < a ? a : v > b ? b : v; };
  H.lerp = function (a, b, p) { return a + (b - a) * p; };
  H.ease = function (p) { p = H.clamp(p, 0, 1); return p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2; };
  H.seg = function (t, a, b) { return H.clamp((t - a) / (b - a), 0, 1); };      // linear 0..1 over [a,b]
  H.eseg = function (t, a, b) { return H.ease(H.seg(t, a, b)); };              // eased 0..1 over [a,b]
  H.fade = function (t, a, d) { return H.seg(t, a, a + (d || 0.4)); };         // opacity ramp starting at a
  var f = function (n) { return Math.round(n * 10) / 10; };
  H.f = f;
  H.esc = function (s) { return String(s).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); };

  /* ---------------- SVG string helpers ----------------
     o = extra attribute string, e.g. 'opacity="0.5"'.  Text classes: t (primary), m (secondary), mu (muted),
     mono, to (accent 2), tb (accent 1), tw (white with dark halo).  Shape classes: box, box2, cell, hl, focus, ln, lnd, req, dat,
     fo, fb, c0..c3 (fills), sc0..sc3 (strokes), wash, pulse (w0..w3 / sw0..sw3 are aliases). */
  H.R = function (x, y, w, h, cls, o, rx) {
    return '<rect class="' + (cls || 'box') + '" x="' + f(x) + '" y="' + f(y) + '" width="' + f(Math.max(0, w)) + '" height="' + f(Math.max(0, h)) + '" rx="' + (rx === undefined ? 3 : rx) + '" ' + (o || '') + '/>';
  };
  // T(x, y, str, {s: size, a: 'start'|'middle'|'end', c: 'm t mono', w: weight, o: extra attrs})
  H.T = function (x, y, s, opt) {
    opt = opt || {};
    return '<text class="' + (opt.c || 'm') + '" x="' + f(x) + '" y="' + f(y) + '" font-size="' + (opt.s || 12) + '" text-anchor="' + (opt.a || 'start') + '"' +
      (opt.w ? ' font-weight="' + opt.w + '"' : '') + ' ' + (opt.o || '') + '>' + H.esc(s) + '</text>';
  };
  // arrow marker: 'o' orange, 'b' blue, 'g' gray
  H.L = function (x1, y1, x2, y2, cls, mk, o) {
    return '<line class="' + (cls || 'ln') + '" x1="' + f(x1) + '" y1="' + f(y1) + '" x2="' + f(x2) + '" y2="' + f(y2) + '"' + (mk ? ' marker-end="url(#mv-a' + mk + ')"' : '') + ' ' + (o || '') + '/>';
  };
  H.P = function (d, cls, mk, o) { return '<path class="' + (cls || 'ln') + '" d="' + d + '"' + (mk ? ' marker-end="url(#mv-a' + mk + ')"' : '') + ' ' + (o || '') + '/>'; };
  H.C = function (cx, cy, r, cls, o) { return '<circle class="' + (cls || 'fo') + '" cx="' + f(cx) + '" cy="' + f(cy) + '" r="' + f(r) + '" ' + (o || '') + '/>'; };
  H.G = function (inner, o) { return '<g ' + (o || '') + '>' + inner + '</g>'; };
  H.op = function (a) { return 'opacity="' + f(H.clamp(a, 0, 1) * 100) / 100 + '"'; };
  // rounded label: box with centered text
  H.badge = function (x, y, w, h, s, opt) {
    opt = opt || {};
    return H.R(x, y, w, h, opt.bc || 'box', opt.o, 6) + H.T(x + w / 2, y + h / 2 + (opt.s || 12) * 0.36, s, { s: opt.s || 12, a: 'middle', c: opt.c || 't', w: opt.w || 600, o: opt.o });
  };
  // point on a quadratic arc from (x1,y1) to (x2,y2) lifted by `lift` px at the middle, p in 0..1
  H.arc = function (x1, y1, x2, y2, lift, p) {
    return { x: H.lerp(x1, x2, p), y: H.lerp(y1, y2, p) - Math.sin(Math.PI * p) * lift };
  };

  /* ---------------- matrix copy kit ----------------
     A source matrix and a destination matrix, both made of cols x rows cells, where a copy moves one
     source column to one destination column (rows keep their index). Use it for DMA, async loads, gathers.
     cfg.src = {x, y, cols, rows, cw, ch, title, colLabel(i), rowLabel(i)}
     cfg.dst = same, plus groupCols (columns per group), groupLabel(g), subLabel(i) (label under column i).
     Returns {src, dst, srcCell(c,r), dstCell(c,r), drawSrc(opt), drawDst(opt), fly(...), landedRows(p)}. */
  H.kit = function (cfg) {
    var S = cfg.src, D = cfg.dst, kit = { src: S, dst: D };
    S.cw = S.cw || 20; S.ch = S.ch || 13; D.cw = D.cw || S.cw; D.ch = D.ch || S.ch;
    D.rows = D.rows || S.rows;
    kit.srcCell = function (c, r) { return { x: S.x + c * S.cw, y: S.y + r * S.ch }; };
    kit.dstCell = function (c, r) { return { x: D.x + c * D.cw, y: D.y + r * D.ch }; };
    function every(rows) { return Math.max(1, Math.ceil(rows / 6)); }
    // opt.fill(c) -> class or null for a whole column; opt.cellFill(c, r) overrides per cell;
    // opt.labels (default true); opt.op (group opacity); opt.title (string, or false to hide)
    kit.drawSrc = function (opt) {
      opt = opt || {};
      var s = '', c, r, cls, p;
      for (c = 0; c < S.cols; c++) for (r = 0; r < S.rows; r++) {
        cls = (opt.cellFill && opt.cellFill(c, r)) || (opt.fill && opt.fill(c)) || 'cell';
        p = kit.srcCell(c, r);
        s += H.R(p.x, p.y, S.cw, S.ch, cls, '', 0);
      }
      s += H.R(S.x, S.y, S.cols * S.cw, S.rows * S.ch, 'ln', 'fill="none"', 0);
      if (opt.labels !== false) {
        if (S.colLabel) for (c = 0; c < S.cols; c++) s += H.T(S.x + c * S.cw + S.cw / 2, S.y - 5, S.colLabel(c), { s: 9.5, a: 'middle', c: 'mu' });
        if (S.rowLabel) for (r = 0; r < S.rows; r += every(S.rows)) s += H.T(S.x - 5, S.y + r * S.ch + S.ch * 0.75, S.rowLabel(r), { s: 9.5, a: 'end', c: 'mu' });
      }
      var ti = opt.title !== undefined ? opt.title : S.title;
      if (ti) s += H.T(S.x, S.y - 22, ti, { s: 12.5, c: 't', w: 600 });
      return H.G(s, opt.op !== undefined ? H.op(opt.op) : '');
    };
    // opt.fill(c) -> class or null; opt.rows(c) -> rows filled (0..rows, fractional ok) with class opt.fill(c);
    // opt.cellFill(c, r) overrides per cell; opt.labels, opt.op, opt.title as for drawSrc
    kit.drawDst = function (opt) {
      opt = opt || {};
      var s = '', c, r, p, g, sl, n, cls;
      for (c = 0; c < D.cols; c++) {
        n = opt.rows ? opt.rows(c) : D.rows;
        cls = opt.fill ? opt.fill(c) : null;
        for (r = 0; r < D.rows; r++) {
          p = kit.dstCell(c, r);
          s += H.R(p.x, p.y, D.cw, D.ch, (opt.cellFill && opt.cellFill(c, r)) || ((cls && r < n) ? cls : 'cell'), '', 0);
        }
      }
      var gc = D.groupCols || D.cols, ng = Math.ceil(D.cols / gc);
      for (g = 0; g < ng; g++) {
        var x = D.x + g * gc * D.cw, w = Math.min(gc, D.cols - g * gc) * D.cw;
        s += H.R(x, D.y, w, D.rows * D.ch, 'ln', 'fill="none" stroke-width="1.6"', 0);
        if (opt.labels !== false && D.groupLabel) s += H.T(x + w / 2, D.y - 5, D.groupLabel(g), { s: 9.5, a: 'middle', c: 'mu' });
      }
      if (opt.labels !== false && D.subLabel) for (c = 0; c < D.cols; c++) s += H.T(D.x + c * D.cw + D.cw / 2, D.y + D.rows * D.ch + 11, D.subLabel(c), { s: 9, a: 'middle', c: 'mu' });
      var ti = opt.title !== undefined ? opt.title : D.title;
      if (ti) s += H.T(D.x, D.y - 22, ti, { s: 12.5, c: 't', w: 600 });
      return H.G(s, opt.op !== undefined ? H.op(opt.op) : '');
    };
    // Source column srcCol in flight to destination column dstCol, p in 0..1. Rows travel with a small
    // stagger so the copy reads as one fetch per row. cls = fill class (e.g. 'c1'); lift = arc height in px.
    function rowQ(p, r, rows) { return H.ease(H.clamp(p * 1.35 - r * (0.35 / Math.max(rows, 1)), 0, 1)); }
    kit.fly = function (srcCol, dstCol, p, cls, lift) {
      var s = '', r;
      lift = lift === undefined ? 50 : lift;
      for (r = 0; r < S.rows; r++) {
        var q = rowQ(p, r, S.rows);
        if (q <= 0 || q >= 1) continue;
        var a = kit.srcCell(srcCol, r), b = kit.dstCell(dstCol, r);
        var pt = H.arc(a.x, a.y, b.x, b.y, lift, q);
        s += H.R(pt.x, pt.y, S.cw, S.ch - 1, cls || 'c0', 'stroke="none"', 1);
      }
      return s;
    };
    // number of rows of a flying column that have landed (matches fly's stagger)
    kit.landedRows = function (p) {
      var n = 0;
      for (var r = 0; r < S.rows; r++) if (p * 1.35 - r * (0.35 / Math.max(S.rows, 1)) >= 1) n++;
      return n;
    };
    return kit;
  };

  /* ---------------- code panel helper ----------------
     lines: array of strings. A leading '>' highlights the line. {{x}} renders x as a value annotation,
     //... at the end renders as a comment. */
  H.code = function (lines) {
    return lines.map(function (ln) {
      var hl = ln.charAt(0) === '>';
      if (hl) ln = ln.slice(1);
      var cm = '', i = ln.indexOf('//');
      if (i >= 0) { cm = ln.slice(i); ln = ln.slice(0, i); }
      var body = H.esc(ln).replace(/\{\{(.*?)\}\}/g, '<span class="v">$1</span>');
      if (cm) body += '<span class="cm">' + H.esc(cm).replace(/\{\{(.*?)\}\}/g, '<span class="v">$1</span>') + '</span>';
      return '<span class="ln' + (hl ? ' hl' : '') + '">' + (body || ' ') + '</span>';
    }).join('');
  };

  /* ---------------- parameter chips ----------------
     MV.chips([[id, label], ...]) declares the chips; a step's chips: [id, ...] lights them up. */
  var CHIPS = [];
  function chips(list) { CHIPS = list || []; }

  /* ---------------- scene registry + player ---------------- */
  var scenes = [], total = 0;
  // sc = {id, title, persp: one of the widget's point-of-view names, dur, steps: [{t, say, code, chips}], draw(t)}
  // A step's code/chips carry forward to later steps of the scene when omitted.
  function scene(sc) { scenes.push(sc); }

  var g, svg, sayEl, codeEl, chipEls = {}, chapBtns = [], perspEls, playBtn, scrub, clock, speedSel;
  var T = 0, playing = false, last = 0, dragging = false, lastKey = '';

  function locate(t) {
    var acc = 0;
    for (var i = 0; i < scenes.length; i++) {
      if (t < acc + scenes[i].dur || i === scenes.length - 1) return { i: i, t: H.clamp(t - acc, 0, scenes[i].dur), base: acc };
      acc += scenes[i].dur;
    }
  }
  function stepIndex(sc, t) { var k = 0; for (var j = 0; j < sc.steps.length; j++) if (sc.steps[j].t <= t + 1e-6) k = j; return k; }
  function resolved(sc, k, field) { for (var j = k; j >= 0; j--) if (sc.steps[j][field] !== undefined) return sc.steps[j][field]; return field === 'chips' ? [] : ''; }

  function render() {
    var L = locate(T), sc = scenes[L.i];
    var out;
    try { out = sc.draw(L.t); } catch (e) { out = H.T(20, 30, 'draw error: ' + e.message, { c: 't' }); if (window.console) console.error(e); }
    g.innerHTML = out;
    var k = stepIndex(sc, L.t), key = L.i + ':' + k;
    if (key !== lastKey) {
      lastKey = key;
      sayEl.innerHTML = '<strong>' + (L.i + 1) + '.' + (k + 1) + '</strong> ' + resolved(sc, k, 'say');
      var code = resolved(sc, k, 'code');
      codeEl.innerHTML = Array.isArray(code) ? H.code(code) : code;
      var on = resolved(sc, k, 'chips');
      CHIPS.forEach(function (c) { chipEls[c[0]].className = on.indexOf(c[0]) >= 0 ? 'on' : ''; });
      chapBtns.forEach(function (b, j) { b.className = j === L.i ? 'on' : ''; b.setAttribute('aria-selected', j === L.i); });
      perspEls.forEach(function (b) { b.className = b.getAttribute('data-p') === sc.persp ? 'on' : ''; });
    }
    if (!dragging) scrub.value = Math.round(1000 * T / total);
    clock.textContent = 'Chapter ' + (L.i + 1) + '/' + scenes.length + ' · ' + L.t.toFixed(1) + ' / ' + sc.dur.toFixed(0) + ' s';
  }
  function setT(t) { T = H.clamp(t, 0, total); render(); }
  function setPlaying(p) {
    playing = p && T < total;
    playBtn.innerHTML = playing ? '&#10074;&#10074;' : '&#9654;';
    playBtn.setAttribute('aria-label', playing ? 'Pause' : 'Play');
    if (playing) { last = performance.now(); requestAnimationFrame(tick); }
  }
  function tick(now) {
    if (!playing) return;
    var dt = Math.min(0.1, (now - last) / 1000); last = now;
    T += dt * parseFloat(speedSel.value);
    if (T >= total) { T = total; render(); setPlaying(false); return; }
    render();
    requestAnimationFrame(tick);
  }
  function stepStarts() {
    var a = [], acc = 0;
    scenes.forEach(function (sc) { sc.steps.forEach(function (st) { a.push(acc + st.t); }); acc += sc.dur; });
    return a;
  }
  function jump(dir) {
    var a = stepStarts(), i;
    if (dir > 0) { for (i = 0; i < a.length; i++) if (a[i] > T + 0.05) return setT(a[i] + 0.001); setT(total); }
    else { for (i = a.length - 1; i >= 0; i--) if (a[i] < T - 0.3) return setT(a[i] + 0.001); setT(0); }
  }

  function start() {
    total = scenes.reduce(function (s, sc) { return s + sc.dur; }, 0);
    g = root.querySelector('#mvG'); svg = root.querySelector('#mvSvg');
    sayEl = root.querySelector('.mv-say'); codeEl = root.querySelector('.mv-code');
    playBtn = root.querySelector('.mv-play'); scrub = root.querySelector('.mv-scrub');
    clock = root.querySelector('.mv-clock'); speedSel = root.querySelector('.mv-speed');
    perspEls = Array.prototype.slice.call(root.querySelectorAll('.mv-persp b'));
    var chipBox = root.querySelector('.mv-chips');
    if (!CHIPS.length) chipBox.style.display = 'none';
    CHIPS.forEach(function (c) { var e = document.createElement('span'); e.textContent = c[1]; chipBox.appendChild(e); chipEls[c[0]] = e; });
    var bar = root.querySelector('.mv-chap'), acc = 0;
    scenes.forEach(function (sc, i) {
      var b = document.createElement('button'); b.type = 'button'; b.setAttribute('role', 'tab');
      b.textContent = (i + 1) + '. ' + sc.title;
      var at = acc; b.addEventListener('click', function () { setT(at + 0.001); });
      bar.appendChild(b); chapBtns.push(b); acc += sc.dur;
    });
    root.querySelector('[data-a=play]').addEventListener('click', function () { if (T >= total) T = 0; setPlaying(!playing); });
    root.querySelector('[data-a=prev]').addEventListener('click', function () { setPlaying(false); jump(-1); });
    root.querySelector('[data-a=next]').addEventListener('click', function () { setPlaying(false); jump(1); });
    scrub.addEventListener('input', function () { dragging = true; setT(total * scrub.value / 1000); });
    scrub.addEventListener('change', function () { dragging = false; });
    root.addEventListener('keydown', function (e) {
      if (e.target.tagName === 'SELECT' || e.target.tagName === 'INPUT') return;
      if (e.key === ' ') { e.preventDefault(); if (T >= total) T = 0; setPlaying(!playing); }
      else if (e.key === 'ArrowRight') { e.preventDefault(); setPlaying(false); jump(1); }
      else if (e.key === 'ArrowLeft') { e.preventDefault(); setPlaying(false); jump(-1); }
    });
    // test hook: ?mv=<scene id or 1-based index>:<seconds into that scene>
    var m = /[?&]mv=([\w-]+):([\d.]+)/.exec(location.search);
    if (m) {
      var ci = 0, base = 0;
      for (var q = 0; q < scenes.length; q++) if (scenes[q].id === m[1]) ci = q;
      if (/^\d+$/.test(m[1])) ci = H.clamp(parseInt(m[1], 10) - 1, 0, scenes.length - 1);
      for (var j = 0; j < ci; j++) base += scenes[j].dur;
      setT(base + parseFloat(m[2]));
      return;
    }
    setT(0.001);
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (!reduce && 'IntersectionObserver' in window) {
      var io = new IntersectionObserver(function (ents) {
        ents.forEach(function (en) { if (en.isIntersecting && en.intersectionRatio > 0.5) { io.disconnect(); setPlaying(true); } });
      }, { threshold: [0.5] });
      io.observe(svg);
    }
  }
  return { H: H, scene: scene, chips: chips, start: start };
})();
var H = MV && MV.H;
