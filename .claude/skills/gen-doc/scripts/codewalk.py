#!/usr/bin/env python3
"""Render annotated source walkthrough blocks as one HTML fragment.

Usage: codewalk.py SPEC.json --repo REPO --commit SHA [-o OUT.html] [--github URL]

SPEC.json:
  {"blocks": [{"id": "w1", "title": "html", "file": "path/in/repo",
               "ranges": [[a, b], ...],
               "notes": [{"at": line | [a, b], "text": "html"}],
               "caption": "html (optional)"}]}

Code is always read from `git show SHA:file`; it is never typed into the spec.
Output: a <style> block (classes prefixed cw-) then, per block, an <h3 id>,
a caption and a <div class="cw"> grid. Narrow screens: note under its line.
At >=1600px: note in a right column spanning its lines.
"""
import argparse
import html
import json
import os
import subprocess
import sys

E = html.escape
MARKS = "①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳"

CSS = """<style>
.cw{display:grid;grid-template-columns:auto 1fr;grid-auto-flow:row;background:var(--surface-2);border-radius:8px;padding:10px 0;margin:4px 0 22px;overflow-x:auto;font-size:12.5px;line-height:1.5}
.cw .cw-g{grid-column:1;font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;color:var(--text-muted);text-align:right;padding:0 .4em 0 .8em;white-space:nowrap;user-select:none}
.cw .cw-g .cw-m{display:inline-block;width:1.3em;text-align:center;color:var(--series-1);font-size:1.1em}
.cw .cw-c{grid-column:2;font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;white-space:pre;tab-size:4;padding-right:1.2em;color:var(--text-primary)}
.cw .cw-hl{background:var(--hl)}
.cw .cw-gap{color:var(--text-muted)}
.cw .cw-n{display:block;grid-column:1 / -1;font-family:system-ui,-apple-system,"Segoe UI",sans-serif;font-size:13px;line-height:1.45;color:var(--text-secondary);border-left:3px solid var(--series-1);background:var(--surface-1);margin:2px 12px 8px 4.2em;padding:6px 10px}
.cw .cw-n .cw-m{color:var(--series-1);font-weight:700}
.cw .cw-n code{font-size:12px}
p.cw-cap{margin:14px 0 4px;font-size:14px;color:var(--text-secondary)}
@media (min-width:1600px){
 .cw{grid-template-columns:auto max-content minmax(260px,1fr);width:min(calc(50vw + 290px),1200px);max-width:none}
 .cw .cw-n{grid-column:3;grid-row:var(--r) / span var(--s);margin:0;padding:2px 14px 6px 10px;align-self:start;border-left:1px solid var(--border)}
}
</style>"""


def die(msg):
    sys.stderr.write("codewalk: error: %s\n" % msg)
    sys.exit(1)


def read_file(repo, sha, path):
    r = subprocess.run(["git", "-C", repo, "show", "%s:%s" % (sha, path)],
                       capture_output=True)
    if r.returncode != 0:
        die("cannot read %s at %s: %s" % (path, sha, r.stderr.decode(errors="replace").strip()))
    return r.stdout.decode("utf-8", errors="replace").split("\n")


def norm_at(at, where):
    if isinstance(at, int):
        return at, at
    if isinstance(at, list) and len(at) == 2 and all(isinstance(x, int) for x in at) and at[0] <= at[1]:
        return at[0], at[1]
    die("%s: bad note anchor %r" % (where, at))


def render_block(blk, repo, sha, full_sha, github):
    bid = blk.get("id") or die("block without id")
    where = "block %s" % bid
    path = blk.get("file") or die("%s: missing file" % where)
    lines = read_file(repo, sha, path)
    if lines and lines[-1] == "":
        lines.pop()
    ranges = [tuple(r) for r in blk.get("ranges", [])]
    if not ranges:
        die("%s: no ranges" % where)
    shown = set()
    for a, b in ranges:
        if not (1 <= a <= b <= len(lines)):
            die("%s: range %d-%d outside file (%d lines)" % (where, a, b, len(lines)))
        shown.update(range(a, b + 1))

    notes = []
    for nt in blk.get("notes", []):
        a, b = norm_at(nt.get("at"), where)
        for n in range(a, b + 1):
            if n not in shown:
                die("%s: note at %s anchors line %d which is not shown" % (where, nt["at"], n))
        if not lines[a - 1].strip():
            die("%s: note at %s is anchored on blank line %d" % (where, nt["at"], a))
        notes.append((a, b, nt.get("text", "")))
    notes.sort()
    for (a1, b1, _), (a2, b2, _) in zip(notes, notes[1:]):
        if a2 <= b1:
            die("%s: notes overlap (%d-%d and %d-%d)" % (where, a1, b1, a2, b2))

    # dedent by common leading whitespace of non-blank shown lines
    leads = [lines[n - 1][:len(lines[n - 1]) - len(lines[n - 1].lstrip())]
             for n in sorted(shown) if lines[n - 1].strip()]
    ind = len(os.path.commonprefix(leads)) if leads else 0

    # rows: (lineno or None for gap, text)
    rows = []
    for ci, (a, b) in enumerate(ranges):
        if ci:
            rows.append((None, "…"))
        for n in range(a, b + 1):
            rows.append((n, lines[n - 1][ind:] if lines[n - 1].strip() else ""))
    row_of = {n: i for i, (n, _) in enumerate(rows) if n is not None}

    start_of = {a: k for k, (a, b, _) in enumerate(notes)}
    covered = {}
    for k, (a, b, _) in enumerate(notes):
        for n in range(a, b + 1):
            covered[n] = k
    mark = lambda k: MARKS[k] if k < len(MARKS) else "(%d)" % (k + 1)

    cells = []
    for i, (n, t) in enumerate(rows):
        if n is None:
            cells.append('<span class="cw-g"> </span><span class="cw-c verbatim cw-gap">…</span>')
            continue
        k = covered.get(n)
        hl = " cw-hl" if k is not None else ""
        m = ""
        if k is not None and start_of.get(n) == k:
            m = mark(k)
        gut = '%d<span class="cw-m">%s</span>' % (n, m or " ")
        cells.append('<span class="cw-g%s">%s</span><span class="cw-c verbatim%s">%s</span>'
                     % (hl, gut, hl, E(t) or " "))
        if k is not None and n == notes[k][1]:
            a, b, text = notes[k]
            r0 = row_of[a]
            r1 = row_of[notes[k + 1][0]] if k + 1 < len(notes) else len(rows)
            r1 = max(r1, row_of[b] + 1)
            cells.append('<span class="cw-n" style="--r:%d;--s:%d"><span class="cw-m">%s</span> %s</span>'
                         % (r0 + 1, r1 - r0, mark(k), text))

    # caption
    segs = []
    for a, b in ranges:
        lab = "%d" % a if a == b else "%d-%d" % (a, b)
        if github:
            frag = "#L%d" % a if a == b else "#L%d-L%d" % (a, b)
            segs.append('<a href="%s/blob/%s/%s%s">%s</a>' % (E(github.rstrip("/")), full_sha, E(path), frag, lab))
        else:
            segs.append(lab)
    cap = '<code>%s</code>:%s @ <code>%s</code>' % (E(path), ", ".join(segs), E(full_sha[:8]))
    if blk.get("caption"):
        cap += " — " + blk["caption"]
    return ('<h3 id="%s">%s</h3>\n<p class="cw-cap">%s</p>\n'
            '<div class="cw" role="group" aria-label="annotated source">%s</div>\n'
            % (E(bid, quote=True), blk.get("title", ""), cap, "".join(cells)))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("spec")
    ap.add_argument("--repo", required=True)
    ap.add_argument("--commit", required=True)
    ap.add_argument("-o", "--output")
    ap.add_argument("--github", help="repo URL, e.g. https://github.com/ORG/REPO")
    a = ap.parse_args()
    try:
        with open(a.spec) as f:
            spec = json.load(f)
    except (OSError, ValueError) as e:
        die("cannot load spec: %s" % e)
    r = subprocess.run(["git", "-C", a.repo, "rev-parse", "--verify", a.commit + "^{commit}"],
                       capture_output=True, text=True)
    if r.returncode:
        die("unknown commit %s in %s" % (a.commit, a.repo))
    full = r.stdout.strip()
    ids = [b.get("id") for b in spec.get("blocks", [])]
    if len(set(ids)) != len(ids):
        die("duplicate block ids")
    out = CSS + "\n" + "".join(render_block(b, a.repo, full, full, a.github) for b in spec.get("blocks", []))
    if a.output:
        with open(a.output, "w") as f:
            f.write(out)
    else:
        sys.stdout.write(out)


if __name__ == "__main__":
    main()
