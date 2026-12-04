/* Scene 1: uses the matrix copy kit. A 4 x 8 source matrix is copied column by column into 2 groups of 2. */
(function () {
  var kit = H.kit({
    src: { x: 70, y: 90, cols: 4, rows: 8, cw: 40, ch: 20, title: 'Source buffer: 4 columns x 8 rows',
           colLabel: function (i) { return 'c' + i; }, rowLabel: function (i) { return 'r' + i; } },
    dst: { x: 560, y: 90, cols: 4, rows: 8, cw: 40, ch: 20, title: 'Destination: 2 groups x 2 slots', groupCols: 2,
           groupLabel: function (g) { return 'group ' + g; }, subLabel: function (i) { return 's' + (i % 2); } }
  });
  var CODE = function (hl) {
    var L = ['for (c = 0; c < {{4}}; ++c)', '  copy_column(src, c, dst, {{c}});  // one fetch per row', '// column c lands in group c / 2, slot c % 2'];
    return L.map(function (s, i) { return hl.indexOf(i) >= 0 ? '>' + s : s; });
  };
  var STAG = 3;   // seconds per column
  MV.scene({
    id: 'copy', title: 'Copy columns', persp: 'Source', dur: 14,
    steps: [
      { t: 0, say: 'The source buffer is a matrix of <code>src_cols = 4</code> columns and <code>src_rows = 8</code> rows.', code: CODE([]), chips: ['cols', 'rows'] },
      { t: 2, say: 'Each column is copied as one unit. Its 8 rows fly together, a little staggered.', code: CODE([0, 1]), chips: ['cols'] },
      { t: 8, say: 'Columns 0 and 1 fill group 0. Columns 2 and 3 fill group 1.', code: CODE([2]), chips: ['groups'] }
    ],
    draw: function (t) {
      var s = '', c, cls = ['c0', 'c1', 'c2', 'c3'];
      var u = t - 2;   // time since the first copy
      var done = function (c) { return u >= c * STAG + STAG * 0.75; };
      s += kit.drawSrc({ fill: function (c) { return (u >= 0 && u >= c * STAG && !done(c)) ? 'hl' : (done(c) ? 'wash' : null); } });
      s += kit.drawDst({ fill: function (c) { return done(c) ? cls[c] : null; } });
      s += H.T(450, 190, '8 rows per column', { s: 11, a: 'middle', c: 'mu', o: H.op(H.fade(t, 0.3, 0.6) * (1 - H.fade(t, 2, 0.4))) });
      for (c = 0; c < 4; c++) {
        var p = H.seg(u - c * STAG, 0, STAG * 0.75);
        if (u >= 0 && p > 0 && p < 1) s += kit.fly(c, c, p, cls[c], 25);
      }
      return s;
    }
  });
})();
