# Chaptered SVG animation kit

A player for step-by-step SVG animations (data movement, pipelines, queues). Each chapter is a
scene; the player gives chapters, a scrubber, step buttons, left/right arrows, space to pause,
auto-play on scroll-in, and reduced-motion support. Output is a fragment for a doc body.

## Files
`engine.js` player + helpers, `widget.html` markup, `style.css` styles, `build.py` assembler,
`demo/` a two-scene example (`anim.json`, `s1.js` kit scene, `s2.js` custom-layout scene).

## Config (`anim.json`)
`{title, sub, svg_title, viewbox: "0 0 900 440", persp: ["Name", ...], chips: [[id, label], ...]}`.
`persp` names are the point-of-view pills; a scene's `persp` must equal one of them.
`chips` are parameter chips (`id` is referenced from steps; `label` is shown, e.g. `depth = 4`).

## Scene contract
```js
MV.scene({ id: 'x', title: 'Chapter name', persp: 'Name', dur: 12,   // dur in seconds
  steps: [{ t: 0, say: 'HTML narration', code: ['>highlighted {{value}}  // note'], chips: ['id'] }],
  draw: function (t) { return '<svg markup string>'; } });          // pure function of t
```
`code` and `chips` carry forward to later steps when omitted. `draw(t)` must keep no state:
scrubbing calls it with any `t` in `[0, dur]`. Scene files are plain ES5 and see `H` and `MV`.

## Helpers (`H`)
- Math: `clamp`, `lerp`, `ease`, `seg(t,a,b)`, `eseg(t,a,b)`, `fade(t,a,d)`, `arc(x1,y1,x2,y2,lift,p)`, `f`, `esc`.
- SVG: `R(x,y,w,h,cls,attrs,rx)`, `T(x,y,str,{s,a,c,w,o})`, `L(x1,y1,x2,y2,cls,marker,attrs)`,
  `P(d,cls,marker,attrs)`, `C(cx,cy,r,cls,attrs)`, `G(inner,attrs)`, `op(a)`, `badge(x,y,w,h,str,opt)`.
  Markers: `'o'`, `'b'`, `'g'`. Text classes: `t m mu mono to tb tw` (`tw` has a dark halo).
  Shape classes: `box box2 cell hl focus ln lnd req dat fo fb wash pulse`, fills `c0..c3`, strokes `sc0..sc3`
  (`w0..w3`/`sw0..sw3` are aliases).
- `H.code(lines)`: see below.
- Matrix copy kit: `var kit = H.kit({src: {x,y,cols,rows,cw,ch,title,colLabel(i),rowLabel(i)},
  dst: {x,y,cols,rows,cw,ch,title,groupCols,groupLabel(g),subLabel(i)}})`. Source column to destination
  column copy (DMA, async load, gather). Methods: `kit.drawSrc(opt)`, `kit.drawDst(opt)`
  (`opt`: `fill(col)`, `cellFill(col,row)`, `rows(col)` dst only, `labels`, `op`, `title`),
  `kit.fly(srcCol, dstCol, p, cls, lift)`, `kit.landedRows(p)`, `kit.srcCell(c,r)`, `kit.dstCell(c,r)`.
  Build the kit once per scene file, outside `draw`.

## `H.code` syntax
A leading `>` highlights the line, `{{x}}` renders `x` as a live value, `// text` is a comment (values
allowed inside it). The panel is rebuilt only when the step changes.

## Build
```
python3 build.py --config anim.json --scenes s1.js s2.js --out fragment.html [--test test.html]
```
Paste `fragment.html` into the doc body. `--test` wraps it with gen-doc's `build_html.py` for a
standalone page. The build refuses any scene or engine text containing `</script`.

## Screenshots and checks
Freeze a frame with `test.html?mv=<scene id or 1-based index>:<seconds into scene>`. Run under bash:
```
timeout 60 chromium --headless --no-sandbox --disable-gpu --hide-scrollbars --window-size=1000,1100 \
  --virtual-time-budget=1500 [--force-dark-mode --blink-settings=preferredColorScheme=0] \
  --screenshot=out.png "file://$PWD/test.html?mv=copy:5"
```
Take 3 frames per scene, light and dark, and look at them for overlapping text. Catch runtime errors
(the player prints `draw error: ...` into the SVG instead of crashing):
```
timeout 60 chromium --headless --no-sandbox --disable-gpu --virtual-time-budget=1500 \
  --dump-dom "file://$PWD/test.html?mv=copy:5" | grep '>draw error'
```
Zero matches (grep exit 1) is a pass. Do this for every scene at several `t`.

## Budget and style
- About 1500 SVG elements per frame at most; `draw` runs every animation frame.
- Fonts at least 9.5 viewBox units; nothing faster than about 0.4 s for a meaningful move.
- Use `var(--series-N)` colours inline if a class is missing, so light and dark both work.
