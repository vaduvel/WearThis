"""Private offline lookbook; generated once from existing owner Visual Library images."""
import argparse,base64,csv,html,json,random
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('library',type=Path);p.add_argument('--out',required=True,type=Path);args=p.parse_args()
args.out.mkdir(parents=True,exist_ok=True)
def lines(f):return [json.loads(l) for l in (args.library/f).open() if l.strip()]
o={x['outfit_id']:x for x in lines('outfits.jsonl')}
cs=lines('comparisons.jsonl')
rng=random.Random(28635);rng.shuffle(cs)
used=set(); chosen=[]
for x in cs:
 k=tuple(sorted((x['outfit_a_id'],x['outfit_b_id'])))
 if k in used or x.get('styling_state_only'):continue
 a,b=[o[i] for i in k]
 if not a.get('image_path') or not b.get('image_path'):continue
 used.add(k);chosen.append(x)
 if len(chosen)==16:break
doc=['<!doctype html><meta charset="utf-8"><title>WearThis · probă vizuală oarbă</title><style>body{font:16px system-ui;max-width:1100px;margin:36px auto;padding:0 16px;background:#fcfaf6} article{margin:2em 0;page-break-inside:avoid} .pair{display:grid;grid-template-columns:1fr 1fr;gap:12px} img{width:100%;display:block} small{color:#665b51} h2{margin-bottom:5px} figure{margin:0}</style><h1>WearThis · comparații vizuale oarbe</h1><p>Lot sintetic; ordine A/B aleatorie. Fără verdict AI, scor de model sau afiliere la un braț. Nu este test independent pe fotografii reale.</p>']
key=[]
for j,r in enumerate(chosen,1):
 a,b=[r[k] for k in ('outfit_a_id','outfit_b_id')]; rev=rng.random()<.5
 if rev:a,b=b,a
 c=r.get('context',{}); context=' · '.join(str(c.get(k)) for k in ('occasion','season','exposure','dress_code') if c.get(k))
 doc.append(f'<article><h2>Compară {j:02}</h2><p>{html.escape(context)}</p><div class="pair">')
 for text,id in [('A',a),('B',b)]:
  path=(args.library/o[id]['image_path']).resolve()
  assert path.is_relative_to(args.library.resolve())
  uri='data:image/png;base64,'+base64.b64encode(path.read_bytes()).decode()
  doc.append(f'<figure><figcaption>{text}</figcaption><img alt="{text}" src="{uri}"></figure>')
 doc.append('</div><p>A / B / egal / nu se poate aprecia</p></article>')
 preferred=r.get('preferred')
 if rev:preferred={'A':'B','B':'A'}.get(preferred,preferred)
 key.append(dict(example=j,source_id=r['comparison_id'],A=a,B=b,synthetic_teacher_preference=preferred))
(args.out/'Comparații_oarbe_W03.html').write_text(''.join(doc))
(args.out/'answer_key.private.json').write_text(json.dumps(key,indent=2))
print(f'rendered {len(key)} privately, identity and labels withheld from lookbook')
