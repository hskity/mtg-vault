#!/usr/bin/env python3
"""Prepare signed, bounded multi-package catalog. Images follow a selected date/product scope;
identity metadata includes ALL English paper prints for those identities, across dates/promos.
Private key is supplied separately and is NEVER exported into the public tree.
"""
import argparse,base64,gzip,hashlib,io,json,threading,time,urllib.request,urllib.parse,shutil
from concurrent.futures import ThreadPoolExecutor,as_completed
from datetime import datetime,timezone,timedelta
from pathlib import Path
from PIL import Image
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from build_local_catalog import OfficialSource,descriptor

FIELDS=['id','oracle_id','name','flavor_name','set','set_name','collector_number','lang','games','finishes',
 'promo','variation','full_art','textless','oversized','border_color','frame_effects','promo_types','set_type',
 'released_at','rarity','type_line','colors','oracle_text','illustration_id']
QUERY='game:paper lang:en date>={start} date<={end} -is:promo -st:promo -st:memorabilia -st:token -st:funny -set:sld -set:slc -set:slx'
def oracle(c):
 if c.get('oracle_id'):return c['oracle_id']
 ids={f.get('oracle_id') for f in c.get('card_faces',[]) if f.get('oracle_id')}
 if len(ids)!=1:raise ValueError('Unsupported multi-identity reversible print: '+c['id'])
 return ids.pop()

def compact(c):
 d={k:c[k] for k in FIELDS if k in c}
 if c.get('image_uris'):d['image_uris']={k:c['image_uris'][k] for k in ['normal','small'] if k in c['image_uris']}
 if c.get('card_faces'):
  d['card_faces']=[]
  for f in c['card_faces']:
   face={k:f[k] for k in ['name','oracle_id','flavor_name','type_line','colors','oracle_text'] if k in f}
   if f.get('image_uris'):face['image_uris']={k:f['image_uris'][k] for k in ['normal','small'] if k in f['image_uris']}
   d['card_faces'].append(face)
 return d

def dump(data):return json.dumps(data,ensure_ascii=False,separators=(',',':'))
def atomic(p,b):
 p.parent.mkdir(parents=True,exist_ok=True);stage=p.with_suffix(p.suffix+'.tmp');stage.write_bytes(b);stage.replace(p)
def selected(source,query,cache):
 target=cache/'selection.json'
 if target.exists():
  d=json.loads(target.read_text())
  if d['query']==query and time.time()-target.stat().st_mtime<86400:return d['cards']
 url='https://api.scryfall.com/cards/search?'+urllib.parse.urlencode({'q':query,'unique':'prints','include_extras':'false','include_variations':'true'})
 cards={};total=None;pages=0
 while url:
  d=source.json(url);pages+=1
  if d.get('warnings'):raise ValueError(d['warnings'])
  if total is None:total=d['total_cards']
  for c in d['data']:cards[c['id']]=c
  print(f'Metadata selection: {len(cards)}/{total}',flush=True)
  url=d.get('next_page') if d.get('has_more') else None
  if pages>200:raise ValueError('Unbounded selection')
 if len(cards)!=total:raise ValueError('Incomplete official selection')
 atomic(target,dump({'query':query,'cards':list(cards.values())}).encode());return list(cards.values())

def global_metadata(source,cache,oracles,selection):
 meta=source.json('https://api.scryfall.com/bulk-data')
 bulk=next(x for x in meta['data'] if x['type']=='default_cards')
 url=bulk.get('jsonl_download_uri')
 if not url or urllib.parse.urlsplit(url).hostname!='data.scryfall.io':raise ValueError('Official JSONL bulk required')
 file=cache/Path(urllib.parse.urlsplit(url).path).name
 if not file.exists():
  req=urllib.request.Request(url,headers={'User-Agent':'MTGVaultCatalog/0.1.18','Accept':'application/gzip'})
  with urllib.request.urlopen(req,timeout=60) as r,open(str(file)+'.tmp','wb') as out:
   shutil.copyfileobj(r,out,1024*1024)
  Path(str(file)+'.tmp').replace(file)
 result={}
 with gzip.open(file,'rt',encoding='utf-8') as stream:
  for line in stream:
   c=json.loads(line)
   if c.get('lang')!='en' or 'paper' not in c.get('games',[]):continue
   ids={c['oracle_id']} if c.get('oracle_id') else {f.get('oracle_id') for f in c.get('card_faces',[]) if f.get('oracle_id')}
   if ids & oracles:
    if len(ids)!=1:raise ValueError('Multiple independent identities in a historical print; no completeness claim published: '+c['id'])
    result[c['id']]=compact(c)
 missing={c['id'] for c in selection}-result.keys()
 if missing:raise ValueError(f'{len(missing)} selected prints absent in official bulk; wait for matching official snapshot')
 print(f'Global complete metadata: {len(result)} English paper prints for {len(oracles)} identities',flush=True)
 return result,bulk['updated_at']

def main(args):
 args.work.mkdir(parents=True,exist_ok=True);public=args.output;public.mkdir(parents=True,exist_ok=True)
 source=OfficialSource(args.work/'http');query=QUERY.format(start=args.start,end=args.end)
 selection=selected(source,query,args.work);oracles={oracle(c) for c in selection}
 metadata,updated=global_metadata(source,args.work,oracles,selection)
 jobs=[]
 for c in selection:
  # Split/adventure cards have one whole-card image. Only real double faces get two files.
  faces=[c['image_uris']] if c.get('image_uris') else [f.get('image_uris',{}) for f in c.get('card_faces',[])]
  for face,images in enumerate(faces):
   if images.get('normal'):jobs.append((c['id'],face,images['normal']))
 refs_file=args.work/'references.json';refs=json.loads(refs_file.read_text()) if refs_file.exists() else {}
 lock=threading.Lock();next_start=[0.0]
 def download(job):
  id,face,url=job;key=f'{id}-{face}';target=public/'images'/(key+'.jpg')
  if key in refs and refs[key].get('image_source')==url and target.exists():return key,refs[key]
  cache_file=args.work/'http'/hashlib.sha256(url.encode()).hexdigest()
  if cache_file.exists():content=cache_file.read_bytes()
  else:
   for retry in range(4):
    try:
     with lock:
      time.sleep(max(0,next_start[0]-time.monotonic()));next_start[0]=time.monotonic()+.105
     if urllib.parse.urlsplit(url).hostname!='cards.scryfall.io':raise ValueError('Nonofficial image')
     req=urllib.request.Request(url,headers={'User-Agent':'MTGVaultCatalog/0.1.18','Accept':'image/jpeg'})
     with urllib.request.urlopen(req,timeout=30) as r:content=r.read(2*1024*1024+1)
     if len(content)>2*1024*1024:raise ValueError('Oversized image')
     atomic(cache_file,content);break
    except Exception:
     if retry==3:raise
     time.sleep(2**retry)
  with Image.open(io.BytesIO(content)) as image:vector=descriptor(image.convert('RGB'))
  atomic(target,content)
  return key,{'id':id,'face':face,'vector':base64.b64encode(vector).decode(),'image_bytes':len(content),'image_source':url,'image_sha256':hashlib.sha256(content).hexdigest()}
 failures=[]
 with ThreadPoolExecutor(max_workers=4) as pool:
  futures={pool.submit(download,j):j for j in jobs}
  for i,f in enumerate(as_completed(futures),1):
   try:k,r=f.result();refs[k]=r
   except Exception as e:failures.append({'id':futures[f][0],'face':futures[f][1],'error':type(e).__name__})
   if i%100==0 or i==len(jobs):
    atomic(refs_file,dump(refs).encode());print(f'Images/descriptors: {i}/{len(jobs)}; unavailable={len(failures)}',flush=True)
 # Do not silently call a partial build complete. Retry reuses downloaded images/vectors.
 atomic(args.work/'unavailable.json',dump(failures).encode())
 if failures:raise ValueError(f'{len(failures)} references unavailable; retry before publishing channel')
 groups={}
 for c in metadata.values():groups.setdefault(oracle(c),[]).append(c)
 buckets={}
 for oid in sorted(groups):buckets.setdefault(hashlib.sha256(oid.encode()).hexdigest()[0],[]).append(oid)
 packages=[];now=datetime.now(timezone.utc)
 for bucket,ids in sorted(buckets.items()):
  batches=[];batch=[];count=0
  for oid in ids:
   if len(groups[oid])>10000:raise ValueError('One complete identity exceeds package guard')
   if batch and count+len(groups[oid])>7500:batches.append(batch);batch=[];count=0
   batch.append(oid);count+=len(groups[oid])
  if batch:batches.append(batch)
  for part,keys in enumerate(batches):
   cards=sorted([c for o in keys for c in groups[o]],key=lambda c:c['id']);card_ids={c['id'] for c in cards}
   references=[{k:r[k] for k in ['id','face','vector']} for _,r in sorted(refs.items()) if r['id'] in card_ids]
   core={'cards':cards,'references':references,'complete_oracles':keys,'aliases':{},'descriptor':'gray-art-title-512-v1'}
   version=hashlib.sha256(dump(core).encode()).hexdigest()[:24]
   payload={**core,'version':version,'created_utc':'2026-10-15T00:00:00Z'} # immutable format epoch; freshness comes from signed snapshot
   body=dump(payload);envelope=dump({'format':1,'sha256':hashlib.sha256(body.encode()).hexdigest(),'payload':body}).encode()
   if len(envelope)>32*1024*1024 or len(references)>10000:raise ValueError('Split package further')
   compressed=gzip.compress(envelope,mtime=0);sha=hashlib.sha256(compressed).hexdigest();path=f'catalogs/{sha}.json.gz'
   atomic(public/path,compressed)
   packages.append({'id':f'identities-{bucket}-{part}','path':path,'sha256':sha,'bytes':len(compressed),'unpacked_bytes':len(envelope),'cards':len(cards),'references':len(references)})
 coverage={'identities':len(oracles),'metadata_prints':len(metadata),'visual_prints':len(selection),'references':len(jobs),'image_bytes':sum(refs[f'{i}-{f}']['image_bytes'] for i,f,_ in jobs),'package_bytes':sum(p['bytes'] for p in packages),'unpacked_bytes':sum(p['unpacked_bytes'] for p in packages)}
 if len(packages)>128 or coverage['package_bytes']>32*1024*1024 or coverage['unpacked_bytes']>128*1024*1024 or len(metadata)>120000 or len(jobs)>40000:raise ValueError('Channel exceeds device budget; do not publish')
 data={'channel':'mtg-retail-en','sequence':int(now.timestamp()),'created_utc':now.isoformat(),'source_updated_utc':updated,'expires_utc':min(now+timedelta(days=7),datetime.fromisoformat(updated)+timedelta(days=7)).isoformat(),'query':query,'coverage':coverage,'packages':packages}
 payload=dump(data);key=Ed25519PrivateKey.from_private_bytes(args.key.read_bytes());signature=base64.b64encode(key.sign(payload.encode())).decode()
 atomic(public/'channel.json',dump({'format':2,'payload':payload,'signature':signature}).encode())
 atomic(public/'coverage.json',dump(data).encode())
 page=Path('deploy/references/biblioteca.html').read_text().replace('__SAMPLE_IMAGE__',f'images/{jobs[0][0]}-{jobs[0][1]}.jpg')
 atomic(public/'index.html',page.encode())
 print(dump({'complete':True,'coverage':coverage,'packages':len(packages)}),flush=True)

if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__)
 for x in ['work','output','key']:p.add_argument('--'+x,type=Path,required=True)
 today=datetime.now().astimezone().date()
 try:start=today.replace(year=today.year-2)
 except ValueError:start=today.replace(year=today.year-2,day=28)
 p.add_argument('--start',default=start.isoformat());p.add_argument('--end',default=today.isoformat())
 main(p.parse_args())
