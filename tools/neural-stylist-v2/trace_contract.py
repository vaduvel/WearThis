"""Mechanical QA only: invented expected directions are not Fashion Academy labels."""
from copy import deepcopy
from pathlib import Path
import argparse,hashlib,json
import torch
from features import load_schema,encode,feature_names
from model import OutfitRanker,preference_objective
S=load_schema()
D=S['dimensions']
roles=['top','bottom','shoes','mid','outer','bag','scarf','accessory','one_piece','inner']
def item(id,role,**attrs):return dict(id=id,role=role,attrs=attrs,state={},provenance='declared_synthetic')
def base(i):
 a=[item('shirt','top',fit='regular',neckline='crew',primary_color='white',surface_texture='smooth',length='regular'),
 item('trousers','bottom',leg_cut='wide_leg',waist_rise='mid',length='regular',hem_shape='straight',primary_color='gray'),
 item('shoe','shoes',heel_shape='flat',toe_shape='round',primary_color='black'),
 item('coat','outer',silhouette='tailored',primary_color='beige')]
 a[0]['embedding']=[.25,-.75]+[0]*766
 a[0]['state']['tuck']='untucked'; a[3]['state']['layer_position']=2
 return dict(id=i,a=a,b=deepcopy(a),context={'occasion':'office','exposure':'indoor','rain':False},a_evidence={},b_evidence={},targets={'overall':None,'dimensions':{}},split='diagnostic',group='synthetic_contract_fixture_no_training',modality='diagnostic')
def fixtures():
 for d,kind,item_index,key,value in [
  ('volume_balance','item',0,'fit','oversized'),
  ('rule_of_thirds','observation',None,'torso_fraction',.46),
  ('waist_definition','item',1,'waist_rise','high'),
  ('hemline_balance','item',1,'length','cropped'),
  ('neckline_harmony','item',0,'neckline','v_neck'),
  ('visual_weight','observation',None,'shoe_mass',.76),
  ('footwear_balance','item',2,'heel_shape','block'),
  ('layering_order','state',3,'layer_position',3),
  ('texture_contrast','item',0,'surface_texture','ribbed'),
  ('color_placement','item',0,'primary_color','pink'),
  ('focal_point','observation',None,'focal_count',2),
  ('styling_actions','state',0,'tuck','half_tucked'),
 ]:
  r=base('TRACE-'+d)
  if kind=='observation': r['b_evidence'][key]=value
  else:r['b'][item_index]['attrs' if kind=='item' else 'state'][key]=value
  r['targets']['dimensions'][d]=0.
  yield d,r
def scalar(t):return float(t.detach().cpu())
def tensor(side,grad=False):
 out=[]
 for k in ('visual','metadata','mask','context','relation'):
  out.append(torch.tensor(side[k],dtype=torch.float32).unsqueeze(0))
 if grad:
  out[1].requires_grad_();out[4].requires_grad_()
 return out
def key(o):return hashlib.sha256(json.dumps(o,separators=(',',':'),sort_keys=True).encode()).hexdigest()
def main(dest):
 out=Path(dest);out.mkdir(parents=True,exist_ok=True)
 tests=dict()
 allfix=[r for _,r in fixtures()]
 dress=base('FIXTURE-MULTI-ONE-PIECE')
 dress['a']=[item('dress','one_piece',length='midi'),item('shoe','shoes'),item('bag-1','accessory'),item('scarf-1','accessory'),item('earrings-1','accessory')]
 dress['b']=deepcopy(dress['a']); allfix.append(dress)
 with (out/'golden_inputs.jsonl').open('w') as f:
  for r in allfix:f.write(json.dumps(r)+'\n')
 with (out/'golden_python.jsonl').open('w') as f:
  for r in allfix:f.write(json.dumps(encode(r,S))+'\n')
 torch.manual_seed(935);torch.set_num_threads(2)
 sample=encode(allfix[0],S)['a']
 model=OutfitRanker('hybrid_relational',metadata_width=len(sample['metadata'][0]),context_width=len(sample['context']),relation_width=len(sample['relation']),role_indices=tuple(range(11))).eval()
 traces=[]
 for d,r in fixtures():
  encoded=encode(r,S);a,b=encoded['a'],encoded['b'];ind=1+D.index(d)
  xa,xb=tensor(a),tensor(b,True);pa,pb=model(*xa),model(*xb);pa.retain_grad();pb.retain_grad()
  # Only this dimension is known. Null overall/other dimensions ignored.
  targets=torch.full_like(pa,float('nan')); mask=torch.zeros_like(pa);targets[0,ind]=r['targets']['dimensions'][d];mask[0,ind]=1
  loss,by_head,coverage=preference_objective(pa,pb,targets,mask)
  model.zero_grad(set_to_none=True);loss.backward()
  meta=torch.nonzero(xa[1]!=xb[1]); relat=torch.nonzero(xa[4]!=xb[4])
  assert meta.numel() or relat.numel()
  assert int(coverage.sum())==1 and scalar(abs(pb.grad[0,ind]))>0 and scalar(pb.grad.abs().sum())==scalar(abs(pb.grad[0,ind]))
  ig=sum(abs(scalar(xb[1].grad[q[0],q[1],q[2]])) for q in meta)+sum(abs(scalar(xb[4].grad[q[0],q[1]])) for q in relat)
  assert ig>0 and abs(scalar(pa[0,ind]-pb[0,ind]))>1e-8
  # Prove neither changed labels nor explanation changes inference inputs.
  corrupt=deepcopy(r);corrupt['targets']['dimensions'][d]=1.;corrupt['explanation']='would leak if consumed'
  assert key(encode(corrupt,S))==key(encoded)
  traces.append(dict(id=r['id'],dimension=d,fixture_only=True,target=r['targets']['dimensions'][d],
    metadata_changed=[dict(slot=int(q[1]),feature=feature_names(S['item_fields'])[q[2]],a=scalar(xa[1][tuple(q)]),b=scalar(xb[1][tuple(q)])) for q in meta],
    relation_changed=[dict(feature=feature_names(S['relation_fields'])[q[1]],a=scalar(xa[4][tuple(q)]),b=scalar(xb[4][tuple(q)])) for q in relat],
    layer='metadata/observation → item/set representation → named head',active_target_count=1,masked_target_count=12,
    auxiliary_loss=scalar(by_head[ind]),weighted_total_loss=scalar(loss),gradient_on_changed_inputs=ig,gradient_on_active_logit=scalar(pb.grad[0,ind]),
    score_a=scalar(pa[0,ind]),score_b=scalar(pb[0,ind]),decoder_target_leak_check='exact tensor parity after target/explanation change'))
 # Missing vs measured zero, multiple accessories, one-piece and invalid duplicates.
 x=base('MISSING');x['b_evidence']['waist_y']=0.
 v=encode(x,S);k=feature_names(S['relation_fields']).index('waist_y@known')
 assert (v['a']['relation'][k],v['b']['relation'][k])==(0,1)
 tests['missing_not_known_zero']=True
 tests['multi_accessories_and_one_piece']=sum(encode(dress,S)['a']['mask'])==5
 x=base('DUP');x['a'].append(deepcopy(x['a'][0]))
 try:encode(x,S);tests['duplicate_rejected']=False
 except ValueError:tests['duplicate_rejected']=True
 x=base('BAD_EMBEDDING');x['a'][0]['embedding']=[1.]
 try:encode(x,S);tests['bad_embedding_rejected']=False
 except ValueError:tests['bad_embedding_rejected']=True
 assert all(tests.values())
 with (out/'trace_dimensions.jsonl').open('w') as f:
  for r in traces:f.write(json.dumps(r)+'\n')
 summary=dict(executed_dimensions=len(traces),nonzero_gradient_dimensions=sum(r['gradient_on_changed_inputs']>0 for r in traces),
    targets_independent_of_input=True, extra_checks=tests, source='mechanical counterfactual fixtures, not a held-out stylist benchmark')
 (out/'trace_summary.json').write_text(json.dumps(summary,indent=2));print(json.dumps(summary))
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('--out',required=True);main(p.parse_args().out)
