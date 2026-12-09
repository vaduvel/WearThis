"""Generate the shared contract from the checked-in canonical WearThis assets."""
import json, hashlib
from style_intent import STYLE_GOALS
from pathlib import Path
here=Path(__file__).resolve().parent
assets=here.parents[1]/'WearThis/Fashion/TaxonomyAssets'
def get(s):return json.loads((assets/s).read_text())
def cat(k,*xs):return dict(key=k,kind='category',values=list(xs))
def multi(k,*xs):return dict(key=k,kind='multi',values=list(xs))
def num(k,lo=0,hi=1):return dict(key=k,kind='number',min=lo,max=hi)
def flag(k):return dict(key=k,kind='bool')
dims=['volume_balance','rule_of_thirds','waist_definition','hemline_balance','neckline_harmony','visual_weight','footwear_balance','layering_order','texture_contrast','color_placement','focal_point','styling_actions']
palette=get('COLOR_ONTOLOGY_V2.json')['families']
colors=[x['id'] for x in palette]
shades=list(dict.fromkeys([y['id'] for x in palette for y in x['shades']]))
canonical=[x['id'] for x in get('GARMENT_TAXONOMY_V2.json')['types']]
roles=['top','bottom','shoes','mid','outer','bag','scarf','accessory','one_piece','inner']
items=[cat('role',*roles),cat('attrs.canonical_type',*canonical),cat('attrs.canonical_subtype',*canonical),cat('attrs.primary_color',*colors),multi('attrs.secondary_colors',*colors),cat('attrs.primary_shade',*shades),num('attrs.primary_color_fraction'),num('attrs.secondary_color_fraction'),num('attrs.visual_volume'),num('attrs.formality'),cat('provenance_kind','observed_image','verified_catalog','declared_synthetic','user_confirmed','verified_measurement','mixed'),num('reliability')]
for a in get('GARMENT_ATTRIBUTE_ONTOLOGY.json')['attributes']:
 k='attrs.'+a['id'];values=a.get('values') or []
 if a['kind']=='choice':items.append(cat(k,*values))
 elif a['kind']=='choices':items.append(multi(k,*values))
 elif a['kind']=='boolean':items.append(flag(k))
 elif a['kind']=='level':items.append(cat(k,'low','medium','high'))
 elif a['kind']=='millimeters':items.append(num(k,0,180))
 # Exact fiber composition belongs to the source record, not to the visual learning contract.
items += [num('state.layer_position',0,12),cat('state.closure','open','closed'),cat('state.tuck','tucked','half_tucked','untucked'),flag('state.sleeves_rolled'),flag('state.trouser_cuffs'),flag('state.belted')]
style=['minimalist','classic','tailored','streetwear','romantic','preppy','sporty','bohemian','neutral','statement','smart_casual']
context=[cat('occasion','casual','office','smart_casual','event','errands','autumn','mixed','weekend','client_meeting','commute','dinner','gallery_opening','outdoor','travel','ceremony','city_leisure','work','everyday','cold_weather'),cat('season','spring','summer','autumn','winter','all_season'),num('temperature_c',-30,55),cat('exposure','indoor','outdoor','mixed'),flag('rain'),cat('activity','walking','office','commute','errands','travel','dinner','ceremony','activewear','home','shopping','office_work'),cat('dress_code','casual','smart_casual','business_casual','business_formal','business_professional','creative_smart_casual','creative_casual','formal','dressy','creative_cocktail','athletic','cocktail'),cat('aesthetic_intent',*style),multi('preferences',*style),multi('dislikes',*style)]
context.append(multi('style_goals',*STYLE_GOALS))
rel=[num('waist_y'),num('hem_y'),num('torso_fraction'),num('ankle_gap'),num('focal_count',0,6),flag('collar_visible'),flag('cuff_visible'),num('top_volume'),num('bottom_volume'),num('shoe_mass'),num('accent_area'),num('accent_repeat_count',0,6),num('texture_contrast_observed'),flag('layer_edges_visible')]
assets_names=('COLOR_ONTOLOGY_V2.json','GARMENT_TAXONOMY_V2.json','GARMENT_ATTRIBUTE_ONTOLOGY.json','GARMENT_ROLE_MAPPING.json','LEGACY_TAXONOMY_MIGRATION_MAP.json')
out=dict(version='wearthis-neural-stylist/features-v2.0.2',slots=12,visual_dim=768,
  marqo=dict(revision='c56244cc94f92419e8369fa71efdaf403b124ce8',coreml_weight_sha256='bb462328dbeaf8d162fb62b7ced120548ada28e2e3ee34269d7e0376280e1d6c',normalization='L2',preproc_contract='pinned_wearthis_fp16_native_224'),
  dimensions=dims,item_fields=items,context_fields=context,relation_fields=rel,
  assets_sha256={s:hashlib.sha256((assets/s).read_bytes()).hexdigest() for s in assets_names})
(here/'feature_schema.json').write_text(json.dumps(out,ensure_ascii=False,indent=2)+'\n')
