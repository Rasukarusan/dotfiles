"""draw.io XML をローカルで簡易描画した HTML にする。
AWS アイコンは色付きの四角と名前で代用する。番号バッジにホバーすると説明を出す。"""
import re
import sys
import html
import xml.etree.ElementTree as ET

src, out = sys.argv[1], sys.argv[2]
root = ET.parse(src).getroot()

cells, tips = {}, {}
for el in root.iter():
    if el.tag == "UserObject":
        c = el.find("mxCell")
        c.set("id", el.get("id"))
        c.set("value", el.get("label", ""))
        cells[el.get("id")] = c
        tips[el.get("id")] = el.get("tooltip", "")
    elif el.tag == "mxCell" and el.get("id"):
        cells[el.get("id")] = el


def style(c):
    d = {}
    for kv in (c.get("style") or "").split(";"):
        if "=" in kv:
            k, v = kv.split("=", 1)
            d[k] = v
        elif kv:
            d[kv] = "1"
    return d


def color(v, default):
    if not v or v == "none":
        return default
    m = re.match(r"light-dark\(([^,]+),", v)
    return m.group(1) if m else ("#333333" if v == "default" else v)


def geo(c):
    g = c.find("mxGeometry")
    return {k: float(g.get(k, 0)) for k in ("x", "y", "width", "height")}


def absxy(cid):
    x = y = 0.0
    c = cells[cid]
    while c is not None and c.get("vertex") == "1":
        g = geo(c)
        x += g["x"]
        y += g["y"]
        c = cells.get(c.get("parent"))
    return x, y


def lines(value):
    v = re.sub(r"<(br|/?div)\s*/?>", "\n", value or "")
    v = re.sub(r"<[^>]+>", "", v)
    return [html.unescape(s) for s in v.split("\n") if s.strip()]


def wrap(s, width_px, size):
    per = max(4, int(width_px / (size * 0.62)))
    out_, cur, n = [], "", 0
    for ch in s:
        w = 2 if ord(ch) > 0x2E80 else 1
        if n + w > per:
            out_.append(cur)
            cur, n = "", 0
        cur += ch
        n += w
    if cur:
        out_.append(cur)
    return out_


svg, edges = [], []
W = H = 0.0
for cid, c in cells.items():
    if c.get("vertex") == "1" and c.get("parent") == "1":
        g = geo(c)
        alt = c.find("mxGeometry/mxRectangle")
        h = float(alt.get("height")) if alt is not None else g["height"]
        W = max(W, g["x"] + g["width"] + 30)
        H = max(H, g["y"] + h + 30)

for cid, c in cells.items():
    if c.get("edge") == "1":
        edges.append(c)
        continue
    if c.get("vertex") != "1" or cells.get(c.get("parent"), c).get("edge") == "1":
        continue
    s = style(c)
    g = geo(c)
    x, y = absxy(cid)
    w, h = g["width"], g["height"]
    val = c.get("value") or ""
    size = float(s.get("fontSize", 12))
    bold = 'font-weight="bold"' if s.get("fontStyle") == "1" else ""
    if cid in tips:
        svg.append(f'<g class="badge" tabindex="0" data-tip="{html.escape(tips[cid])}">'
                   f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="5" fill="#007CBD" stroke="#333" stroke-width="2"/>'
                   f'<text x="{x+w/2}" y="{y+h/2+5.5}" font-size="16" font-weight="bold" fill="#fff" text-anchor="middle">{html.escape(val)}</text></g>')
        continue
    if s.get("group") == "1" or s.get("line") == "1":
        if s.get("line") == "1":
            svg.append(f'<line x1="{x}" y1="{y+h/2}" x2="{x+w}" y2="{y+h/2}" stroke="{color(s.get("strokeColor"),"#000")}" stroke-width="2"/>')
        continue
    if s.get("text") == "1":
        ty = y + size
        for ln in lines(val):
            for part in wrap(ln, w, size):
                svg.append(f'<text x="{x}" y="{ty}" font-size="{size}" {bold} fill="{color(s.get("fontColor"),"#16191F")}">{html.escape(part)}</text>')
                ty += size * 1.35
        continue
    shape = s.get("shape", "")
    if s.get("resIcon") or (shape.startswith("mxgraph.aws4.") and shape != "mxgraph.aws4.group"):
        name = (s.get("resIcon") or shape).replace("mxgraph.aws4.", "")
        svg.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="4" fill="{color(s.get("fillColor"),"#999")}"/>')
        svg.append(f'<text x="{x+w/2}" y="{y+h/2+3}" font-size="7" fill="#fff" text-anchor="middle">{html.escape(name[:12])}</text>')
        ty = y + h + 12
        for i, ln in enumerate(lines(val)):
            for part in wrap(ln, 150, 10):
                it = ' font-style="italic"' if i else ""
                svg.append(f'<text x="{x+w/2}" y="{ty}" font-size="10" text-anchor="middle"{it} fill="#232F3E">{html.escape(part)}</text>')
                ty += 12
        continue
    fill = color(s.get("fillColor"), "none")
    stroke = color(s.get("strokeColor"), "#666")
    dash = ""
    if s.get("dashed") == "1":
        dash = f' stroke-dasharray="{s.get("dashPattern", "6 4")}"'
    rx = 8 if s.get("rounded") == "1" else 0
    svg.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" stroke="{stroke}" stroke-width="{s.get("strokeWidth", "1")}"{dash}/>')
    if val:
        fc = color(s.get("fontColor"), "#333")
        grp = "mxgraph.aws4.group" in shape
        tx, anchor = (x + 30, "start") if grp else (x + w / 2, "middle")
        svg.append(f'<text x="{tx}" y="{y+size+4}" font-size="{size}" {bold} fill="{fc}" text-anchor="{anchor}">{html.escape(lines(val)[0])}</text>')


def port(cid, fx, fy):
    x, y = absxy(cid)
    g = geo(cells[cid])
    return x + g["width"] * fx, y + g["height"] * fy


for e in edges:
    s = style(e)
    sx, sy = port(e.get("source"), float(s.get("exitX", 0.5)), float(s.get("exitY", 0.5)))
    tx, ty = port(e.get("target"), float(s.get("entryX", 0.5)), float(s.get("entryY", 0.5)))
    pts = [(sx, sy)] + [(float(p.get("x")), float(p.get("y"))) for p in e.iter("mxPoint") if p.get("as") is None] + [(tx, ty)]
    dash = f' stroke-dasharray="{s.get("dashPattern", "6 4")}"' if s.get("dashed") == "1" else ""
    col = color(s.get("strokeColor"), "#545B64")
    svg.append(f'<polyline points="{" ".join(f"{a},{b}" for a, b in pts)}" fill="none" stroke="{col}" stroke-width="1.5" marker-end="url(#arrow)"{dash}/>')
    lab = next((c for c in cells.values() if c.get("parent") == e.get("id")), None)
    if lab is not None:
        lg = lab.find("mxGeometry")
        mid = len(pts) // 2
        (ax, ay), (bx, by) = pts[mid - 1], pts[mid]
        mx, my = (ax + bx) / 2, (ay + by) / 2 + float(lg.get("y", 0))
        svg.append(f'<text x="{mx}" y="{my}" font-size="11" text-anchor="middle" fill="#16191F">{html.escape(lab.get("value"))}</text>')

page_title = lines(cells["title-text"].get("value"))[0] if "title-text" in cells else "構成図"
doc = f"""<!DOCTYPE html>
<html lang="ja"><head><meta charset="utf-8"><title>{html.escape(page_title)}</title>
<style>
  body {{ margin: 0; background: #fff; font-family: Helvetica, "Hiragino Sans", sans-serif; color: #16191F; }}
  .stage {{ position: relative; width: {W}px; height: {H}px; }}
  .badge {{ cursor: help; outline: none; }}
  .badge:hover rect, .badge:focus rect {{ stroke: #FF9900; stroke-width: 3; }}
  .tip {{ position: fixed; z-index: 10; max-width: 340px; padding: 10px 12px; background: #232F3E; color: #fff; border-radius: 6px;
         font-size: 13px; line-height: 1.55; box-shadow: 0 4px 14px rgba(0,0,0,.25); pointer-events: none; display: none; }}
  .tip b {{ display: block; margin-bottom: 4px; }}
</style></head><body>
<div class="stage">
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" font-family="Helvetica, 'Hiragino Sans', sans-serif">
<defs><marker id="arrow" viewBox="0 0 10 10" refX="10" refY="5" markerWidth="8" markerHeight="8" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="#545B64"/></marker></defs>
{"".join(svg)}
</svg>
</div>
<div class="tip" role="tooltip"></div>
<script>
  const tip = document.querySelector(".tip");
  function show(el) {{
    const [head, ...rest] = el.dataset.tip.split("\\n");
    tip.innerHTML = "";
    const b = document.createElement("b"); b.textContent = head; tip.appendChild(b);
    tip.appendChild(document.createTextNode(rest.join(" ")));
    tip.style.display = "block";
    const r = el.getBoundingClientRect(), t = tip.getBoundingClientRect();
    let left = r.right + 10, top = r.top - 4;
    if (left + t.width > innerWidth - 8) left = r.left - t.width - 10;
    if (top + t.height > innerHeight - 8) top = innerHeight - t.height - 8;
    tip.style.left = left + "px"; tip.style.top = Math.max(8, top) + "px";
  }}
  function hide() {{ tip.style.display = "none"; }}
  document.querySelectorAll(".badge").forEach(el => {{
    el.addEventListener("mouseenter", () => show(el));
    el.addEventListener("mouseleave", hide);
    el.addEventListener("focus", () => show(el));
    el.addEventListener("blur", hide);
  }});
  addEventListener("scroll", hide, {{ passive: true }});
</script>
</body></html>
"""
open(out, "w", encoding="utf-8").write(doc)
print(out)
