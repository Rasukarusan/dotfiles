"""aws-architecture-diagram スキルの XML ルール・スタイルガイドに沿って draw.io XML を組み立てる部品。
番号の説明は凡例のサイドバーに出さず、番号バッジのツールチップに出す (図の幅を取らないため)。"""
from xml.sax.saxutils import escape, quoteattr

cells = []
badges = []  # (n, x, y): write() でツールチップ付きのセルにする
steps_by_n = {}

PTS = "points=[[0,0,0],[0.25,0,0],[0.5,0,0],[0.75,0,0],[1,0,0],[0,1,0],[0.25,1,0],[0.5,1,0],[0.75,1,0],[1,1,0],[0,0.25,0],[0,0.5,0],[0,0.75,0],[1,0.25,0],[1,0.5,0],[1,0.75,0]];"
CAT = {
    "compute": ("#FFF2E8", "#ED7100"),
    "integration": ("#FCE4EC", "#E7157B"),
    "security": ("#FFEBEE", "#DD344C"),
    "mgmt": ("#FCE4EC", "#E7157B"),
    "network": ("#EDE7F6", "#8C4FFF"),
}
GROUP_PTS = "points=[[0,0],[0.25,0],[0.5,0],[0.75,0],[1,0],[1,0.25],[1,0.5],[1,0.75],[1,1],[0.75,1],[0.5,1],[0.25,1],[0,1],[0,0.75],[0,0.5],[0,0.25]];"
BADGE_STYLE = ("rounded=1;whiteSpace=wrap;html=1;fillColor=#007CBD;strokeColor=default;fontColor=#FFFFFF;fontStyle=1;fontSize=16;"
               "fontFamily=Helvetica;shadow=1;glass=0;strokeWidth=2;align=center;verticalAlign=middle;labelBackgroundColor=none;")


def _geo(x, y, w, h, alt=None):
    inner = f'<mxRectangle x="{x}" y="{y}" width="{alt[0]}" height="{alt[1]}" as="alternateBounds" />' if alt else ""
    return f'<mxGeometry x="{x}" y="{y}" width="{w}" height="{h}" as="geometry">{inner}</mxGeometry>'


def cell(id, value, style, x=None, y=None, w=None, h=None, parent="1", extra="", alt=None):
    cells.append(f'<mxCell id="{id}" value={quoteattr(value)} style={quoteattr(style)} vertex="1" parent="{parent}" {extra}>{_geo(x, y, w, h, alt)}</mxCell>')


def label(name, *subs):
    v = escape(name)
    for s in subs:
        v += "<div><i>" + escape(s) + "</i></div>"
    return v


def service(id, category_label, cat, x, y, shape, name, subs, resource=True, existing=False, future=False):
    tint, stroke = CAT[cat]
    dash = "dashed=1;dashPattern=6 4;" if existing else ("dashed=1;dashPattern=2 3;" if future else "")
    if existing:
        tint, stroke_c = "#F5F5F5", "#666666"
    elif future:
        tint, stroke_c = "#FFFFFF", "#999999"
        stroke = "#B0B0B0"
    else:
        stroke_c = stroke
    cell(f"grp-{id}", category_label,
         f"fillColor={tint};strokeColor={stroke_c};rounded=1;whiteSpace=wrap;html=1;verticalAlign=top;fontStyle=1;fontSize=12;fontColor={stroke_c};fontFamily=Helvetica;container=1;collapsible=0;shadow=1;strokeWidth=1.5;{dash}",
         x, y, 120, 120)
    if resource:
        st = (f"sketch=0;{PTS}outlineConnect=0;fontColor=#232F3E;fillColor={stroke};strokeColor=#ffffff;dashed=0;"
              f"verticalLabelPosition=bottom;verticalAlign=top;align=center;html=1;fontSize=10;fontStyle=0;aspect=fixed;"
              f"shape=mxgraph.aws4.resourceIcon;resIcon=mxgraph.aws4.{shape};fontFamily=Helvetica;shadow=1;")
    else:
        st = (f"sketch=0;outlineConnect=0;fontColor=#232F3E;gradientColor=none;fillColor={stroke};strokeColor=none;dashed=0;"
              f"verticalLabelPosition=bottom;verticalAlign=top;align=center;html=1;fontSize=10;fontStyle=0;aspect=fixed;"
              f"pointerEvents=1;shape=mxgraph.aws4.{shape};fontFamily=Helvetica;")
    cell(id, label(name, *subs), st, 36, 30, 48, 48, parent=f"grp-{id}")


def edge(id, src, tgt, text=None, exit=None, entry=None, pts=(), dashed=False, lx=0, ly=-12, future=False):
    st = "edgeStyle=orthogonalEdgeStyle;html=1;endArrow=block;elbow=vertical;startArrow=none;endFill=1;rounded=0;fontFamily=Helvetica;"
    st += "strokeColor=#999999;dashed=1;dashPattern=2 3;" if future else "strokeColor=#545B64;"
    if dashed:
        st += "dashed=1;"
    if exit:
        st += f"exitX={exit[0]};exitY={exit[1]};exitDx=0;exitDy=0;"
    if entry:
        st += f"entryX={entry[0]};entryY={entry[1]};entryDx=0;entryDy=0;"
    arr = ""
    if pts:
        arr = '<Array as="points">' + "".join(f'<mxPoint x="{px}" y="{py}" />' for px, py in pts) + "</Array>"
    cells.append(f'<mxCell id="{id}" style={quoteattr(st)} edge="1" parent="1" source="{src}" target="{tgt}"><mxGeometry relative="1" as="geometry">{arr}</mxGeometry></mxCell>')
    if text:
        cells.append(
            f'<mxCell id="{id}-label" value={quoteattr(text)} style="edgeLabel;html=1;align=center;verticalAlign=middle;resizable=0;points=[];fontSize=11;fontFamily=Helvetica;labelBackgroundColor=none;" connectable="0" vertex="1" parent="{id}">'
            f'<mxGeometry relative="1" x="{lx}" y="{ly}" as="geometry"><mxPoint as="offset" /></mxGeometry></mxCell>')


def badge(n, x, y):
    badges.append((n, x, y))


def text(id, value, x, y, w, h, size=12, color=None, align="left", bold=False, parent="1"):
    st = f"text;html=1;whiteSpace=wrap;strokeColor=none;fillColor=none;align={align};verticalAlign=top;fontSize={size};fontFamily=Helvetica;"
    if color:
        st += f"fontColor={color};"
    if bold:
        st += "fontStyle=1;"
    cell(id, value, st, x, y, w, h, parent=parent)


def group(id, value, kind, x, y, w, h, dashed=False):
    icons = {"account": ("group_account", "#CD2264"), "vpc": ("group_vpc2", "#8C4FFF"), "private": ("group_private_subnet", "#147EBA")}
    gr, col = icons[kind]
    fill = {"account": "none", "vpc": "light-dark(#8C4FFF0D,#8C4FFF0D)", "private": "light-dark(#147EBA0D,#147EBA0D)"}[kind]
    st = (f"{GROUP_PTS}outlineConnect=0;gradientColor=none;html=1;whiteSpace=wrap;fontSize=14;fontStyle=1;shape=mxgraph.aws4.group;"
          f"grIcon=mxgraph.aws4.{gr};strokeColor={col};fillColor={fill};fillStyle=auto;verticalAlign=top;align=left;spacingLeft=30;"
          f"fontColor={col};dashed={1 if dashed else 0};container=0;pointerEvents=0;collapsible=0;recursiveResize=0;fontFamily=Helvetica;")
    cell(id, value, st, x, y, w, h)


def title(main, sub, width=1440):
    cell("title-group", "", "group;fontFamily=Helvetica;", 50, 30, width, 83, extra='connectable="0"')
    cell("title-text", main, "text;html=1;resizable=1;points=[];autosize=1;align=left;verticalAlign=top;spacingTop=-4;fontSize=30;fontStyle=1;fontFamily=Helvetica;", 0, 0, width - 300, 42, parent="title-group")
    cell("subtitle-text", sub, "text;html=1;resizable=0;points=[];autosize=1;align=left;verticalAlign=top;spacingTop=-4;fontSize=16;fontFamily=Helvetica;", 5, 40, width - 100, 25, parent="title-group")
    cell("title-separator", "", "line;strokeWidth=2;html=1;fontSize=14;strokeColor=#FF9900;fontFamily=Helvetica;", 5, 70, width - 10, 10, parent="title-group")


def legend(steps, note_title, note, x, y, w, h):
    """番号の説明はバッジのツールチップにだけ出す。補足 (apply の順など) は図の中の枠に置く。"""
    for i, (t, desc) in enumerate(steps, start=1):
        steps_by_n[i] = (t, desc)
    cell("legend-note-box", "", "rounded=1;whiteSpace=wrap;html=1;fillColor=light-dark(#F5F5F5,#29393B);fillStyle=auto;strokeColor=#666666;dashed=1;", x, y, w, h)
    text("legend-note", f"<b>{escape(note_title)}</b><br>{note}", x + 10, y + 8, w - 20, h - 16, size=11)


def _badge_cells():
    out = []
    for n, x, y in badges:
        t, desc = steps_by_n.get(n, ("", ""))
        out.append(f'<UserObject id="step-{n}" label="{n}" tooltip={quoteattr(f"{n}. {t}" + chr(10) + desc)}>'
                   f'<mxCell style={quoteattr(BADGE_STYLE)} vertex="1" parent="1">{_geo(x, y, 28, 28)}</mxCell></UserObject>')
    return out


def write(out, pw, ph):
    body = cells + _badge_cells()
    xml = ('<mxfile host="Electron" version="29.6.1">\n  <diagram name="Page-1" id="diagram-1">\n'
           f'    <mxGraphModel dx="{pw}" dy="{ph}" grid="0" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="{pw}" pageHeight="{ph}" math="0" shadow="0">\n'
           '      <root>\n        <mxCell id="0" />\n        <mxCell id="1" parent="0" />\n        ' + "\n        ".join(body)
           + "\n      </root>\n    </mxGraphModel>\n  </diagram>\n</mxfile>\n")
    open(out, "w", encoding="utf-8").write(xml)
    print(out, len(body), "cells")
