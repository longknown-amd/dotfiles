/* Scene 2: custom layout with the plain helpers. A producer pushes items into a queue of 3 slots; a consumer drains them. */
(function () {
  var N = 3, SX = 200, SW = 120, SH = 60, GAP = 30;
  var slotX = function (i) { return SX + i * (SW + GAP); };
  var CODE = function (hl) {
    var L = ['push(q, item);   // blocks when {{count == 3}}', 'item = pop(q);    // blocks when {{count == 0}}', '// head: {{next to pop}}  tail: {{next to push}}'];
    return L.map(function (s, i) { return hl.indexOf(i) >= 0 ? '>' + s : s; });
  };
  MV.scene({
    id: 'queue', title: 'Queue', persp: 'Producer', dur: 12,
    steps: [
      { t: 0, say: 'A queue with <code>queue_depth = 3</code> slots sits between a producer and a consumer.', code: CODE([]), chips: ['depth'] },
      { t: 1.5, say: 'The producer pushes one item every 1.5 s into the next free slot.', code: CODE([0]) },
      { t: 7, say: 'The consumer pops the oldest item. A popped slot is free again.', code: CODE([1, 2]), chips: ['depth'] }
    ],
    draw: function (t) {
      var s = '', i, k, cls = ['c0', 'c1', 'c2', 'c3', 'c1'];
      s += H.T(40, 150, 'Producer', { s: 13, c: 't', w: 600 }) + H.badge(40, 175, 100, 60, 'push', { c: 't' });
      s += H.T(860, 150, 'Consumer', { s: 13, c: 't', w: 600, a: 'end' }) + H.badge(760, 175, 100, 60, 'pop', { c: 't' });
      s += H.L(140, 205, SX - 8, 205, 'req', 'o') + H.L(SX + N * SW + (N - 1) * GAP + 8, 205, 758, 205, 'dat', 'b');
      for (i = 0; i < N; i++) s += H.R(slotX(i), 175, SW, SH, 'box2') + H.T(slotX(i) + SW / 2, 258, 'slot ' + i, { s: 10, a: 'middle', c: 'mu' });
      // item k is pushed at 1.5 + 1.5k and popped at 7 + 1.5k (items 0..4); it sits in slot k % 3
      for (k = 0; k < 5; k++) {
        var tin = 1.5 + 1.5 * k, tout = 7 + 1.5 * k;
        if (t < tin - 0.8 || t > tout + 0.8) continue;
        var x = slotX(k % N) + 10, a = H.eseg(t, tin - 0.8, tin), b = H.eseg(t, tout, tout + 0.8);
        var pt = H.arc(60, 190, x, 190, 40, a);
        var px = b > 0 ? H.lerp(x, 780, b) : pt.x, py = b > 0 ? 190 : pt.y;
        s += H.R(px, py, SW - 20, SH - 30, cls[k], '', 4) + H.T(px + (SW - 20) / 2, py + 20, 'item ' + k, { s: 12, a: 'middle', c: 'tw', w: 600 });
      }
      var cnt = 0;
      for (k = 0; k < 5; k++) { if (t >= 1.5 + 1.5 * k) cnt++; if (t >= 7 + 1.5 * k) cnt--; }
      s += H.T(450, 310, 'items in queue: ' + cnt + ' / ' + N, { s: 14, a: 'middle', c: 't', w: 600 });
      s += H.T(450, 332, cnt === N ? 'full: the producer would wait' : cnt === 0 ? 'empty: the consumer would wait' : 'in between', { s: 11, a: 'middle', c: 'mu' });
      return s;
    }
  });
})();
