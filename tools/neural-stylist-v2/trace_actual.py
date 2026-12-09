"""Audit masked supervision on real migrated records. Does not fit or select a model."""
import argparse,json,collections
from pathlib import Path
import torch
from features import load_schema,encode,feature_names
from train import targets_for,FEEDS
from model import OutfitRanker,preference_objective
p=argparse.ArgumentParser();p.add_argument('dataset',type=Path);p.add_argument('checkpoint',type=Path);p.add_argument('--out',required=True,type=Path);args=p.parse_args()
schema=load_schema();dims=schema['dimensions']; names=['overall']+dims
rows=[json.loads(l) for l in args.dataset.open() if l.strip()]
ck=torch.load(args.checkpoint,weights_only=True,map_location='cpu')
net=OutfitRanker(**ck['model_spec']);net.load_state_dict(ck['state_dict']);net.eval();torch.set_num_threads(2)
assert ck['model_spec']['arm']=='hybrid_relational'
counts=collections.Counter(); examples={}; densities=collections.Counter()
for r in rows:
 if r['split']!='train':continue
 ys,ms,ws=targets_for(r,dims)
 for ind,k in enumerate(names):
  if not ms[ind]:continue
  counts[k]+=1
  if not ind:continue
  sides=r['a']+r['b']
  has_visual=all(p.get('embedding') is not None for p in sides)
  if has_visual:densities[k]+=1
  # Choose observed decisive and fully visual records on the train side, without looking at outcomes.
  rank=(has_visual,ys[ind]!=.5)
  if k not in examples or rank>examples[k][0]:examples[k]=rank,r
out=[]
for ix,key in enumerate(names):
 if ix==0:continue
 if key not in examples:
  out.append(dict(dimension=key,status='no_supervision_do_not_claim_learned',labeled_train=counts[key]));continue
 _,item=examples[key];o=encode(item,schema)
 def pack(q):return [torch.tensor(o[q][k],dtype=torch.float32).unsqueeze(0) for k in FEEDS]
 a,b=pack('a'),pack('b');pa,pb=net(*a),net(*b)
 y,m,w=targets_for(item,dims)
 mm=torch.zeros_like(pa);mm[0,ix]=1.;tt=torch.tensor(y).unsqueeze(0)
 loss,by_head,coverage=preference_objective(pa,pb,tt,mm)
 grad=torch.autograd.grad(loss,net.head.weight)[0]
 # Type features may encode an observation; labels are never concatenated to features.
 indices=torch.nonzero((a[1]!=b[1]).squeeze(0))
 active=feature_names(schema['item_fields'])
 out.append(dict(dimension=key,status='executed',source_id=item['id'],labeled_train=counts[key],fully_visual_train=densities[key],label=y[ix],modality=item.get('modality'),
  normalized_feature_differences=[(int(i),active[j]) for i,j in indices.tolist()][:24],
  logits=[float(pa[0,ix].detach()),float(pb[0,ix].detach())],unweighted_head_loss=float(by_head[ix].detach()),head_gradient_norm=float(grad[ix].norm()),
  used_for_quality_claim=False))
args.out.write_text(json.dumps(out,indent=2))
print(json.dumps({'actual_supervised_dims':len(examples),'actual_nonzero_weight_gradients':sum(x.get('head_gradient_norm',0)>0 for x in out),'train_counts':counts}))
