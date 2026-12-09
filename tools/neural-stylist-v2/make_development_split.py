"""Reproduce the v2.0.1 development partition; never makes it a final test."""
import argparse,json
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument('diagnostic_visual',type=Path);p.add_argument('output',type=Path)
a=p.parse_args()
r=[r for r in map(json.loads,a.diagnostic_visual.open()) if r['group']=='academy_v1_original_validation_wardrobe']
assert r and all(x['split']=='diagnostic' for x in r)
for x in r:x['split']='validation'
a.output.parent.mkdir(exist_ok=True,parents=True)
a.output.write_text(''.join(json.dumps(x)+'\n' for x in r))
print(json.dumps({'development_rows':len(r),'labeled':sum(x['targets']['overall'] is not None for x in r),'fresh_final_test':False}))
