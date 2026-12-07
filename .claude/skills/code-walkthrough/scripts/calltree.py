#!/usr/bin/env python3
"""Call trees for walkthrough pages: verify every frame against the repo, then render it.

Format source: gen-doc STYLE.md section 3a. A `calltree` object is:

    {"chain": "A → B → C",
     "frames": [{"d": 0, "call": "f(x)", "file": "src/a.py", "line": 12, "note": "...",
                 "block": 3, "see": "page.html#b4" | "→ step 2", "stop": false, "not_reached": false,
                 "name": "override", "loose": false}]}

`file` is optional and inherits the previous frame's file. Shared by build_pages.py and build_overview.py.
"""
import html
import re

CSS = """<style>
.ctchain{margin:10px 0;font-size:13.5px}
.ctchain code{font-size:13px;padding:.25em .5em}
details.ctfull{background:var(--card,#fff);border:1px solid var(--line,#d0d7de);border-radius:10px;margin:12px 0;padding:8px 14px}
details.ctfull>summary{cursor:pointer;font-weight:600}
pre.ctree{margin:10px 0 4px;overflow-x:auto;white-space:pre;font:12.5px/1.55 var(--mono,monospace);color:var(--text,#24292f)}
pre.ctree a{text-decoration:none;color:var(--accent,var(--test,#2f6fde))}
pre.ctree a:hover{text-decoration:underline}
pre.ctree .loc,pre.ctree .loc a{color:var(--muted,#57606a)}
pre.ctree .note{color:var(--muted,#57606a);font-family:-apple-system,"Segoe UI",Roboto,sans-serif;font-size:12.5px}
pre.ctree .stop{color:#cf222e;font-weight:700}
pre.ctree .nr{opacity:.6;font-style:italic}
</style>"""

_CALLEE = re.compile(r'([A-Za-z_]\w*)\s*\(')
_IDENT = re.compile(r'[A-Za-z_]\w*')


def call_name(frame):
    """The identifier that must appear on the cited line: `name`, else the callee before the first '(', else the first identifier."""
    if frame.get('name'):
        return frame['name']
    m = _CALLEE.search(frame['call']) or _IDENT.search(frame['call'])
    return m.group(1) if m and m.lastindex else (m.group(0) if m else '')


def _span(line):
    s, _, e = str(line).partition('-')
    return int(s), int(e or s)


def resolve(frames):
    """Yield (frame, file, start, end), applying file inheritance. Raises ValueError on a missing file or line."""
    prev = None
    for i, f in enumerate(frames, 1):
        file = f.get('file') or prev
        if not file or f.get('line') in (None, ''):
            raise ValueError(f'frame {i} ({f.get("call", "")!r}) needs a file and a line')
        s, e = _span(f['line'])
        yield f, file, s, e
        prev = file


def verify(ct, read_lines, where, blocks=None):
    """Return a list of error strings. `read_lines(file)` -> list of lines or None; `blocks` -> [(file, start, end)] (1-based order)."""
    errors = []
    try:
        resolved = list(resolve(ct['frames']))
    except ValueError as exc:
        return [f'{where}: calltree: {exc}']
    for i, (f, file, s, e) in enumerate(resolved, 1):
        tag = f'{where}: calltree frame {i} {f["call"][:40]!r} at {file}:{f["line"]}'
        src = read_lines(file)
        if src is None:
            errors.append(f'{tag}: file not found')
            continue
        if not (1 <= s <= e <= len(src)):
            errors.append(f'{tag}: line outside file (len {len(src)})')
            continue
        name = call_name(f)
        if not name or not any(name in ln for ln in src[s - 1:e]):
            errors.append(f'{tag}: {name!r} does not appear on the cited line(s)')
        if f.get('block') is not None:
            k = int(f['block'])
            if blocks is None:
                errors.append(f'{tag}: block {k} given but this tree has no code blocks')
            elif not 1 <= k <= len(blocks):
                errors.append(f'{tag}: block {k} does not exist ({len(blocks)} blocks)')
            elif not f.get('loose'):
                bf, bs, be = blocks[k - 1]
                if bf != file or not (bs <= s and e <= be):
                    errors.append(f'{tag}: not inside block #{k} ({bf}:{bs}-{be}); fix the block or mark the frame "loose"')
    return errors


def _prefixes(frames):
    """Tree-drawing prefix for every frame (depth 0 = root, no connector)."""
    out, last = [], []
    for i, f in enumerate(frames):
        d = int(f['d'])
        is_last = True
        for g in frames[i + 1:]:
            if int(g['d']) < d:
                break
            if int(g['d']) == d:
                is_last = False
                break
        last = last[:max(d - 1, 0)]
        if d == 0:
            out.append('')
            continue
        out.append(''.join('   ' if l else '│  ' for l in last) + ('└─ ' if is_last else '├─ '))
        last.append(is_last)
    return out


def _see(see, base=''):
    if see.startswith('→'):
        return html.escape(see)
    m = re.match(r'(?:.*/)?([\w-]+)\.html#b(\d+)$', see)
    label = f'{m.group(1)} #{m.group(2)}' if m else see
    return f'<a href="{html.escape(base + see)}">→ {html.escape(label)}</a>'


def render(ct, github='', commit='', block_href=lambda k: f'#b{k}', title='Full call tree', show_chain=True):
    """Return HTML: the style block, the visible chain, and the collapsed full tree."""
    frames = ct['frames']
    pre = _prefixes(frames)
    rows, prev_file = [], None
    for (f, file, s, e), p in zip(resolve(frames), pre):
        call = html.escape(f['call'])
        if f.get('not_reached'):
            call = f'<span class="nr">(not reached) {call}</span>'
        if f.get('block') is not None:
            call = f'<a href="{block_href(int(f["block"]))}" title="Open block #{f["block"]}">{call}</a>'
        text_len = len(p) + len(f['call']) + (len('(not reached) ') if f.get('not_reached') else 0)
        shown = f'{file}:{f["line"]}' if file != prev_file else f':{f["line"]}'
        prev_file = file
        loc = html.escape(shown)
        if github:
            rng = f'L{s}' if s == e else f'L{s}-L{e}'
            loc = f'<a href="{html.escape(github)}/blob/{commit}/{html.escape(file)}#{rng}" target="_blank" rel="noopener">{loc}</a>'
        tail = ''
        if f.get('note'):
            tail += f'   <span class="note">{html.escape(f["note"])}</span>'
        if f.get('see'):
            tail += '   ' + _see(f['see'])
        if f.get('stop'):
            tail += '   <span class="stop">◀</span>'
        rows.append((p, call, text_len, f'<span class="loc">{loc}</span>', tail))
    width = max(r[2] for r in rows)
    lines = [p + c + ' ' * (width - n + 3) + loc + tail for p, c, n, loc, tail in rows]
    out = [CSS]
    if show_chain and ct.get('chain'):
        out.append(f'<div class="ctchain"><strong>Call chain</strong> <code>{html.escape(ct["chain"])}</code></div>')
    out.append(f'<details class="ctfull"><summary>{html.escape(title)}</summary>'
               f'<pre class="ctree">{chr(10).join(lines)}</pre></details>')
    return '\n'.join(out)
