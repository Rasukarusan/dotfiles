"""draw.io XML の構造 (ID の重複・親・矢印の両端) と、AWS4 のアイコン名が一覧にあるかを確かめる。"""
from pathlib import Path
import json, re, sys, xml.etree.ElementTree as ET
s = json.dumps(json.load(open(Path(__file__).resolve().parent.parent / "third_party" / "awslabs" / "aws4-shapes.json", encoding="utf-8")))
root = ET.parse(sys.argv[1]).getroot(); ids = {}; errs = []; tips = 0
inner = {id(u.find('mxCell')) for u in root.iter('UserObject')}
for el in root.iter():
    if id(el) in inner: continue
    if el.tag == 'UserObject':
        c = el.find('mxCell'); c.set('id', el.get('id')); tips += bool(el.get('tooltip', '').strip())
    elif el.tag != 'mxCell' or not el.get('id'):
        continue
    else:
        c = el
    if c.get('id') in ids: errs.append('dup ' + c.get('id'))
    ids[c.get('id')] = c
for c in ids.values():
    if c.get('parent') and c.get('parent') not in ids: errs.append('parent ' + c.get('id'))
    if c.get('edge') == '1':
        errs += [f"{k} {c.get('id')}" for k in ('source', 'target') if c.get(k) not in ids]
    for m in re.findall(r'(?:resIcon|shape|grIcon)=mxgraph\.aws4\.(\w+)', c.get('style') or ''):
        if m not in ('resourceIcon', 'group') and f'"{m}"' not in s and not m.startswith('group_'): errs.append('shape ' + m)
print(f"badges with tooltip: {tips}, ERRORS: {errs or 'none'}")
sys.exit(1 if errs else 0)
