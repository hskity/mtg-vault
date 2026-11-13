#!/usr/bin/env python3
"""Build a dated, bounded Scryfall set supplement. Never claims Oracle completeness."""
import argparse,collections,datetime,gzip,hashlib,json,re,time,urllib.error,urllib.parse,urllib.request
from pathlib import Path

FIELDS='id oracle_id name printed_name flavor_name layout set set_name collector_number lang games finishes promo variation full_art textless oversized border_color frame_effects promo_types set_type released_at rarity type_line colors oracle_text illustration_id'.split()
def encode(value):return (json.dumps(value,ensure_ascii=False,separators=(',',':'))+'\n').encode()
def atomic(path,data):
 path.parent.mkdir(parents=True,exist_ok=True);tmp=path.with_name(path.name+'.tmp');tmp.write_bytes(data);tmp.replace(path)
def compact(card):
 row={k:card[k] for k in FIELDS if k in card}
 if card.get('image_uris'):row['image_uris']={k:v for k,v in card['image_uris'].items() if k in ['small','normal']}
 if card.get('card_faces'):row['card_faces']=[compact(face) for face in card['card_faces']]
 return row
class Source:
 def __init__(self):self.last=0
 def get(self,url):
  u=urllib.parse.urlsplit(url)
  if u.scheme!='https' or u.netloc!='api.scryfall.com':raise ValueError('Only official API URLs accepted')
  for attempt in range(3):
   time.sleep(max(0,.18-(time.monotonic()-self.last)));self.last=time.monotonic()
   try:
    with urllib.request.urlopen(urllib.request.Request(url,headers={'User-Agent':'MTGVaultCatalog/0.1.31','Accept':'application/json'}),timeout=45) as r:b=r.read(32*1024*1024+1)
    if len(b)>32*1024*1024:raise ValueError('Response exceeds limit')
    return json.loads(b)
   except urllib.error.HTTPError as e:
    if e.code not in [429,500,502,503,504] or attempt==2:raise
    delay=max(1,float(e.headers.get('Retry-After','2')))
    if delay>20:raise  # Respect longer Retry-After without retrying early.
    time.sleep(delay)
def build(args):
 root=Path(__file__).resolve().parents[1];work=args.work;source=Source();stamp=datetime.datetime.now(datetime.timezone.utc).isoformat();sets=(json.loads(args.set_metadata.read_text())['data'] if args.from_work else source.get('https://api.scryfall.com/sets')['data']);wanted=set(args.sets)
 family=[s for s in sets if s['code'] in wanted or s.get('parent_set_code') in wanted or s.get('parent_set_code')=='trc' and 'trk' in wanted]
 if not wanted.issubset({s['code'] for s in family}):raise ValueError('Requested set missing in official source')
 all_cards=[];coverage=[];downloaded=[]
 for item in family:
  code=item['code'];url='https://api.scryfall.com/cards/search?'+urllib.parse.urlencode({'q':f'e:{code} game:paper lang:any','unique':'prints','include_extras':'true','include_variations':'true','include_multilingual':'true','order':'set'});cards=[];pages=[];total=None
  if args.from_work:
   cards=json.loads((work/(code+'_cards.json')).read_text());pages=json.loads((work/(code+'_pages.json')).read_text());total=pages[0]['total_cards'];url=None
  while url:
   page=source.get(url)
   if page.get('object')!='list' or page.get('warnings'):raise ValueError('Invalid or warned source page')
   if total is None:total=page['total_cards']
   if page['total_cards']!=total:raise ValueError('Source changed during pagination; retry snapshot')
   cards.extend(page['data']);pages.append({'url':url,'cards':len(page['data']),'total_cards':total});url=page.get('next_page') if page.get('has_more') else None
   if len(pages)>100:raise ValueError('Unbounded pagination')
  if len(cards)!=total or len({c['id'] for c in cards})!=total:raise ValueError('Incomplete or duplicate source result')
  if any(c['set']!=code or 'paper' not in c.get('games',[]) or not re.fullmatch('[a-f0-9-]{36}',c['id']) for c in cards):raise ValueError('Wrong set, medium or identifier')
  atomic(work/(code+'_cards.json'),encode(cards));atomic(work/(code+'_pages.json'),encode(pages));downloaded+=cards
  coverage.append({'code':code,'name':item['name'],'metadata_count':item['card_count'],'collector_number_count':len({c['collector_number'] for c in cards}),'query_total':total,'downloaded_unique_ids':len(cards),'languages':dict(collections.Counter(c['lang'] for c in cards)),'prerelease_records':sum('prerelease'in c.get('promo_types',[]) for c in cards),'set_type':item['set_type'],'pages':len(pages),'source_ids_sha256':hashlib.sha256('\n'.join(sorted(c['id'] for c in cards)).encode()).hexdigest()});print(code,len(cards),flush=True)
  if code in wanted or item['set_type']=='promo' and item.get('parent_set_code') in wanted:all_cards+=cards
 if len({c['id'] for c in downloaded})!=len(downloaded):raise ValueError('Print ID reused between sets')
 playable=[c for c in all_cards if c.get('lang')=='en' and re.fullmatch('[a-f0-9-]{36}',c.get('oracle_id',''))];assert playable
 aliases={}
 for c in playable:aliases.setdefault(c['oracle_id'],set()).add(c['name'])
 for c in all_cards:
  if c.get('oracle_id') not in aliases:continue
  for part in [c,*c.get('card_faces',[])]:
   for key in ['name','printed_name','flavor_name']:
    value=part.get(key)
    if value:aliases[c['oracle_id']].add(value)
 payload={'version':'star-trek-'+args.date,'created_utc':stamp,'cards':[compact(c) for c in playable],'complete_oracles':[],'aliases':{k:sorted(v) for k,v in aliases.items()},'references':[],'coverage':{'scope':'Selected sets only; not complete Oracle printing histories','sets':[c for c in coverage if c['code'] in wanted],'source_checked_at':stamp},'descriptor':'gray-art-title-512-v1'}
 body=encode(payload).decode().rstrip('\n');package=encode({'format':1,'sha256':hashlib.sha256(body.encode()).hexdigest(),'payload':body})
 names=json.loads((root/'assets/catalogs/printed_names_024.json').read_text());identities=names['identities'];identity_ids={(name,oid):i for i,(name,oid) in enumerate(identities)};entries={tuple(x) for x in names['entries']};before=len(entries)
 for c in playable:
  pair=(c['name'],c['oracle_id'])
  if pair not in identity_ids:identity_ids[pair]=len(identities);identities.append(list(pair))
  for title in aliases[pair[1]]:
   for value in [title,*title.split(' // ')]:
    if value.strip():entries.add((value.strip(),identity_ids[pair]))
 names.update({'identities':identities,'entries':sorted(entries),'incremental_sources':[{'source':'https://api.scryfall.com/sets','sets':sorted(wanted),'checked_at':stamp,'scope':'Official available print names for these sets only','added_entries':len(entries)-before}],'incremental_date':args.date})
 missing=[]
 for code in sorted(wanted):
  rows=[c for c in all_cards if c['set']==code]
  for term in ['is:prerelease','lang:pt','lang:ja','lang:zhs','lang:zht']:
   n=sum('prerelease' in c.get('promo_types',[]) if term=='is:prerelease' else c['lang']==term.split(':')[1] for c in rows)
   missing.append({'set':code,'query':term,'available_records':n,'method':'Derived from the complete official paginated game:paper lang:any snapshot; no additional network query'})
 report={'as_of':args.date,'checked_at':stamp,'assembled_from_cached_pages':args.from_work,'source':'https://api.scryfall.com/sets','wizards_source':'https://magic.wizards.com/en/news/feature/collecting-star-trek','sets':coverage,'selected_sets':sorted(wanted),'selected_available_prints':len(all_cards),'english_prints_bundled':len(playable),'other_language_prints_available':len(all_cards)-len(playable),'names_added':len(entries)-before,'new_index_entries':len(entries),'english_identities':len(aliases),'targeted_coverage':missing,'complete_global_catalogue':False,'complete_oracle_histories':False,'new_visual_reference_images':0,'local_package_sha256':hashlib.sha256(package).hexdigest()}
 for name,data in [('star_trek_031.json',package),('printed_names_031.json',encode(names)),('catalog_031_info.json',encode(report))]:atomic(work/'generated'/name,data)
 for name in ['star_trek_031.json','printed_names_031.json','catalog_031_info.json']:atomic(root/'assets/catalogs'/name,(work/'generated'/name).read_bytes())
 atomic(work/'coverage.json',encode(report));public=work/'public';atomic(public/'catalog.json',package);atomic(public/'coverage.json',encode(report));snapshot=encode({'format':'mtgvault-set-snapshot-v1','as_of':args.date,'checked_at':stamp,'coverage':coverage,'cards':[compact(c) for c in downloaded]});atomic(public/'snapshot.json.gz',gzip.compress(snapshot,mtime=0));atomic(public/'SHA256SUMS', ''.join(hashlib.sha256(p.read_bytes()).hexdigest()+'  '+p.name+'\n' for p in sorted(public.iterdir()) if p.name!='SHA256SUMS').encode());print(json.dumps({k:report[k] for k in ['selected_available_prints','english_prints_bundled','other_language_prints_available','names_added','new_index_entries']},ensure_ascii=False),flush=True)
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('--sets',nargs='+',default=['trk','trc','sds']);p.add_argument('--date',required=True);p.add_argument('--work',type=Path,required=True);p.add_argument('--from-work',action='store_true');p.add_argument('--set-metadata',type=Path);build(p.parse_args())
