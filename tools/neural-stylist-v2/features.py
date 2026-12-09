"""Shared feature layout. Targets, pair names and explanations never enter tensors."""
import json,math
from pathlib import Path
import numpy as np
SCHEMA_PATH=Path(__file__).resolve().parent/'feature_schema.json'
def load_schema(path=SCHEMA_PATH):return json.loads(Path(path).read_text())
def width(fields):return sum((len(f['values'])+1) if f['kind'] in ('category','multi') else 2 for f in fields)
def fields_width(fields):return width(fields)
def find(obj,path):
 for k in path.split('.'):
  if not isinstance(obj,dict):return None
  obj=obj.get(k)
 return obj
def encode_fields(data,fields):
 result=[]
 for f in fields:
  v=find(data,f['key']);kind=f['kind']
  if kind=='number':
   ok=isinstance(v,(float,int)) and not isinstance(v,bool) and math.isfinite(v)
   result += [max(0.,min(1.,(v-f['min'])/(f['max']-f['min']))) if ok else 0.,float(ok)]
  elif kind=='bool':
   result += [float(v) if type(v) is bool else 0.,float(type(v) is bool)]
  else:
   if kind=='category':found=[float(v==e) for e in f['values']]
   else:found=[float(isinstance(v,list) and e in v) for e in f['values']]
   result += found+[float(any(found))]
 return np.asarray(result,np.float32).tolist()
def encode(record,schema=None):
 s=schema or load_schema()
 if not isinstance(record.get('context',{}),dict):raise ValueError('context must be an object')
 out={'id':record['id']}
 for side in ('a','b'):
  if not isinstance(record.get(side),list) or not 1<=len(record[side])<=s['slots']:raise ValueError('invalid slot count')
  k=s['slots'];d=s['visual_dim'];m=width(s['item_fields']); vv=[];md=[];mask=[];vp=[];seen=set()
  for item in record[side]:
   iid=item.get('id');role=item.get('role')
   if not isinstance(iid,str) or not iid or iid in seen:raise ValueError('duplicate or invalid garment ID')
   if role not in s['item_fields'][0]['values']:raise ValueError('invalid role')
   seen.add(iid)
   z=item.get('embedding')
   if z is None:v=[0.]*d;present=0.
   else:
    if not isinstance(z,list) or len(z)!=d or not all(isinstance(j,(int,float)) and not isinstance(j,bool) and math.isfinite(j) for j in z):raise ValueError('invalid Marqo vector')
    x=np.asarray(z,dtype=np.float64); n=float(np.linalg.norm(x))
    if n<=0 or not math.isfinite(n):raise ValueError('invalid Marqo norm')
    v=(x/n).astype(np.float32).tolist();present=1.
   vv.append(v);md.append(encode_fields(item,s['item_fields']));mask.append(1.);vp.append(present)
  n=k-len(mask)
  out[side]=dict(visual=vv+[[0.]*d for _ in range(n)],metadata=md+[[0.]*m for _ in range(n)],mask=mask+[0.]*n,visual_present=vp+[0.]*n,context=encode_fields(record.get('context',{}),s['context_fields']),relation=encode_fields(record.get(side+'_evidence',{}),s['relation_fields']))
 return out
def feature_names(fields):
 out=[]
 for f in fields:
  k=f['key']
  if f['kind'] in ('category','multi'):out.extend(k+'='+v for v in f['values'])
  else:out.append(k)
  out.append(k+'@known')
 return out
if __name__=='__main__':
 import sys
 for l in Path(sys.argv[1]).read_text().splitlines():
  if l.strip():print(json.dumps(encode(json.loads(l))))
