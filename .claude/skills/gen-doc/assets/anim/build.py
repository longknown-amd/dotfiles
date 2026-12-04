#!/usr/bin/env python3
"""Build a chaptered SVG animation fragment for gen-doc.

  build.py --config anim.json --scenes s1.js s2.js ... --out fragment.html [--test test.html]

anim.json: {"title", "sub", "svg_title", "viewbox": "0 0 900 440", "persp": ["Name", ...],
            "chips": [["id", "label"], ...]}
The fragment (style + widget + engine + scenes) is pasted into a doc body; --test also writes a
standalone page wrapped by gen-doc's build_html.py, for screenshots.
"""
import argparse, html, json, os, subprocess, sys

D = os.path.dirname(os.path.abspath(__file__))
BUILD_HTML = os.path.expanduser("~/.claude/skills/gen-doc/scripts/build_html.py")


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def check(name, text):
    if "</script" in text.lower():
        sys.exit("error: %s contains '</script' and would end the inline script" % name)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", required=True)
    ap.add_argument("--scenes", nargs="+", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--test", help="also write a standalone test page here")
    a = ap.parse_args()

    cfg = json.loads(read(a.config))
    for k in ("title", "sub", "svg_title", "viewbox", "persp"):
        if k not in cfg:
            sys.exit("error: %s missing from %s" % (k, a.config))
    chips = cfg.get("chips", [])

    engine = read(os.path.join(D, "engine.js"))
    check("engine.js", engine)
    scenes = []
    for p in a.scenes:
        t = read(p)
        check(p, t)
        scenes.append(t)
    js = ("(function(){\n" + engine + "\nif(MV){\nMV.chips(" + json.dumps(chips).replace("</", "<\\/") + ");\n"
          + "\n".join(scenes) + "\nMV.start();}\n})();")

    persp = "".join('<b data-p="%s">%s</b>' % (html.escape(p, quote=True), html.escape(p)) for p in cfg["persp"])
    widget = read(os.path.join(D, "widget.html"))
    for k, v in (("{{TITLE}}", cfg["title"]), ("{{SUB}}", cfg["sub"]),
                 ("{{SVG_TITLE}}", html.escape(cfg["svg_title"], quote=True)),
                 ("{{VIEWBOX}}", html.escape(cfg["viewbox"], quote=True)), ("{{PERSP}}", persp)):
        widget = widget.replace(k, v)
    frag = "<style>\n" + read(os.path.join(D, "style.css")) + "</style>\n" + widget.replace("/*MVJS*/", js)
    with open(a.out, "w", encoding="utf-8") as fh:
        fh.write(frag)
    print("ok: %d scenes, %d bytes of JS -> %s" % (len(scenes), len(js), a.out))

    if a.test:
        body = a.test + ".body.tmp"
        with open(body, "w", encoding="utf-8") as fh:
            fh.write('<h1>Animation test page</h1>\n<p class="meta"><span>test</span></p>\n' + frag)
        subprocess.run([sys.executable, BUILD_HTML, body, a.test, "--doc-type", "explanation",
                        "--title", "animation test"], check=True, stdout=subprocess.DEVNULL)
        os.remove(body)
        print("ok: test page -> " + a.test)


main()
