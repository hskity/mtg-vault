#!/usr/bin/env python3
"""Prepare a bounded, checksummed offline catalog from official complete identities.
No phone photos, signing material or credentials are included. Pillow is required.
"""
import argparse, base64, hashlib, io, json, math, time, urllib.request, urllib.parse
from datetime import datetime, timezone
from pathlib import Path
from PIL import Image

FIELDS = ['id','oracle_id','name','printed_name','flavor_name','set','set_name','collector_number',
          'lang','games','finishes','illustration_id','promo','variation','full_art','textless',
          'oversized','border_color','frame_effects','promo_types','set_type','released_at',
          'image_uris','card_faces','rarity','type_line','colors','oracle_text']

def descriptor(image):
    gray = image.convert('L').resize((96,136), Image.Resampling.BILINEAR)
    pixels = list(gray.getdata()); result=[]
    for cols,rows,top,bottom in [(24,16,.17,.58),(32,4,.025,.145)]:
        x0,x1=round(96*.12),round(96*.88); y0,y1=round(136*top),round(136*bottom)
        values=[]
        for yy in range(rows):
            for xx in range(cols):
                left=x0+(x1-x0)*xx//cols; right=x0+(x1-x0)*(xx+1)//cols
                up=y0+(y1-y0)*yy//rows; down=y0+(y1-y0)*(yy+1)//rows
                block=[pixels[y*96+x] for y in range(up,max(up+1,down)) for x in range(left,max(left+1,right))]
                values.append(sum(block)/len(block))
        mean=sum(values)/len(values); std=max(12,math.sqrt(sum((v-mean)**2 for v in values)/len(values)))
        result.extend(max(0,min(255,round(128+(v-mean)/std*32))) for v in values)
    return bytes(result)

class OfficialSource:
    def __init__(self, folder): self.folder=folder; folder.mkdir(parents=True,exist_ok=True); self.last=0
    def get(self,url):
        parsed=urllib.parse.urlsplit(url)
        if parsed.scheme!='https' or parsed.hostname not in ['api.scryfall.com','cards.scryfall.io']:
            raise ValueError('Only official HTTPS sources are accepted')
        target=self.folder/hashlib.sha256(url.encode()).hexdigest()
        if target.exists() and time.time()-target.stat().st_mtime < 86400: return target.read_bytes()
        if parsed.hostname=='api.scryfall.com':time.sleep(max(0,.16-(time.monotonic()-self.last)))
        self.last=time.monotonic()
        request=urllib.request.Request(url,headers={'User-Agent':'MTGVaultCatalog/0.1.17 (local preparation)','Accept':'application/json,image/*'})
        for retry in range(3):
            try:
                with urllib.request.urlopen(request,timeout=25) as stream:
                    content=stream.read(32*1024*1024+1)
                if len(content)>32*1024*1024: raise ValueError('Source exceeds bounded download')
                target.write_bytes(content); return content
            except urllib.error.HTTPError as error:
                if error.code!=429 or retry==2: raise
                time.sleep(min(30,float(error.headers.get('Retry-After','2'))))
    def json(self,url):return json.loads(self.get(url))
    def search(self,query):
        url='https://api.scryfall.com/cards/search?'+urllib.parse.urlencode({'q':query+' game:paper','unique':'prints','include_variations':'true','include_multilingual':'true'})
        cards={};pages=0
        while url:
            pages+=1
            if pages>30:raise ValueError('Identity too large; never declare truncated coverage complete')
            data=self.json(url)
            for c in data['data']:
                if c.get('lang')=='en' and 'paper' in c.get('games',[]):cards[c['id']]=c
            url=data.get('next_page') if data.get('has_more') else None
        return list(cards.values())

def build(args):
    source=OfficialSource(args.cache)
    seeds=json.loads(args.seeds.read_text()) if args.seeds else []
    cards={}; complete=[]; aliases={};references=[]
    if args.sets:
        for code in args.sets.split(','):
            seeds.extend({'id':c['id']} for c in source.search('set:'+code+' lang:en'))
    identities={}
    for item in seeds:
        c=source.json('https://api.scryfall.com/cards/'+item['id']); identities[c['oracle_id']]=c
        if item.get('title'):
            try:
                named=source.json('https://api.scryfall.com/cards/named?'+urllib.parse.urlencode({'fuzzy':item['title']}))
                if named.get('oracle_id')==c['oracle_id']:
                    aliases.setdefault(c['oracle_id'],set()).update(n for n in [named.get('name'),named.get('printed_name'),named.get('flavor_name')] if n)
            except urllib.error.HTTPError:pass
    for index,(oracle,seed) in enumerate(identities.items()):
        found=source.search('oracleid:'+oracle+' lang:en')
        if not found or any(c['oracle_id']!=oracle for c in found):raise ValueError('Inconsistent Oracle coverage')
        complete.append(oracle)
        for c in found:
            cards[c['id']]={key:c[key] for key in FIELDS if key in c}
            faces=c.get('card_faces') or [{}]
            for face_index,face in enumerate(faces):
                images=c.get('image_uris') or face.get('image_uris') or {}
                url=images.get('normal')
                if not url:continue
                try:
                    image=Image.open(io.BytesIO(source.get(url))).convert('RGB')
                    references.append({'id':c['id'],'face':face_index,'vector':base64.b64encode(descriptor(image)).decode()})
                except (OSError,urllib.error.URLError) as error:
                    print('Reference unavailable:',c['id'],type(error).__name__,flush=True)
        print(f'{index+1}/{len(identities)} identities; {len(cards)} prints; {len(references)} references',flush=True)
        if len(cards)>10000 or len(references)>10000:raise ValueError('Split into smaller coverage packages')
    if not cards or not references:raise ValueError('Empty catalog')
    payload={'version':args.version,'created_utc':datetime.now(timezone.utc).isoformat(),'cards':list(cards.values()),
             'complete_oracles':complete,'aliases':{k:sorted(v) for k,v in aliases.items()},'references':references,
             'coverage':{'identities':len(complete),'prints':len(cards),'references':len(references),'source':'Scryfall complete English paper identity queries','entire_catalog':False},
             'descriptor':'gray-art-title-512-v1'}
    body=json.dumps(payload,ensure_ascii=False,separators=(',',':'))
    package=json.dumps({'format':1,'sha256':hashlib.sha256(body.encode()).hexdigest(),'payload':body},ensure_ascii=False,separators=(',',':')).encode()
    if len(package)>32*1024*1024:raise ValueError('Package exceeds32MiB; split coverage')
    args.output.parent.mkdir(parents=True,exist_ok=True)
    stage=args.output.with_suffix('.tmp');stage.write_bytes(package);stage.replace(args.output)
    print(json.dumps({'bytes':len(package),'sha256':hashlib.sha256(package).hexdigest(),'coverage':payload['coverage']},ensure_ascii=False),flush=True)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--seeds',type=Path,help='JSON array of official print IDs and optional observed titles; titles are never trusted as aliases')
    parser.add_argument('--sets',help='Comma-separated set codes; fetch complete identities beyond each set too')
    parser.add_argument('--cache',type=Path,required=True)
    parser.add_argument('--output',type=Path,required=True)
    parser.add_argument('--version',required=True)
    args=parser.parse_args()
    if not args.seeds and not args.sets:parser.error('Provide seeds or sets')
    build(args)
