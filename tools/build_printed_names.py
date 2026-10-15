#!/usr/bin/env python3
"""Extract EN/PT/JP names from MTGJSON AtomicCards, cross-check EN identity against Scryfall.
No image, printing-completeness claim, translations by guess, or per-card overrides.
Input downloads stay outside Git. Retain collisions for the consumer to reject.
"""
import argparse,gzip,hashlib,json,lzma,re,unicodedata
from pathlib import Path

def canonical(s):
 s=unicodedata.normalize('NFKC',s.lower())
 s=''.join(''.join(v for v in unicodedata.normalize('NFD',c) if not unicodedata.combining(v)) if unicodedata.name(c,'').startswith('LATIN') else c for c in s)
 return ''.join(c for c in unicodedata.normalize('NFC',s) if c.isalnum())

def build(atomic,official,corrections=None):
 english={}
 english_rows=set()
 for c in official:
  if c.get('lang')!='en' or 'paper' not in c.get('games',[]):continue
  oid=c.get('oracle_id')
  if not oid:continue
  names={c.get('name',''),c.get('flavor_name','')}
  for face in c.get('card_faces',[]): names.update([face.get('name',''),face.get('flavor_name','')])
  for name in list(names):names.update(name.split(' // '))
  english.setdefault(oid,set()).update(canonical(n) for n in names if n)
  for title in names:
   if title:english_rows.add((title,c['name'],oid))
 reverse={}
 for oid,names in english.items():
  for name in names:reverse.setdefault(name,set()).add(oid)
 rows=set(english_rows)
 for name,entries in atomic['data'].items():
  for c in entries:
   oid=c.get('identifiers',{}).get('scryfallOracleId','')
   if not re.fullmatch(r'[a-f0-9-]{36}',oid) or canonical(name) not in english.get(oid,set()):continue
   for foreign in c.get('foreignData',[]):
    if foreign.get('language') not in {'Portuguese (Brazil)','Japanese'}:continue
    title=foreign.get('name','').strip()
    # A mislabeled EN placeholder is not a foreign title.
    if not title or canonical(title) in english[oid]:continue
    if reverse.get(canonical(title),set()) - {oid}:continue
    rows.add((title,name,oid))
    # Faces are allowed only when both sides have the same explicit face count.
    pt=title.split(' // ');en=name.split(' // ')
    if len(pt)==len(en) and len(pt)>1:
     for a,b in zip(pt,en):rows.add((a,b,oid))
 for row in (corrections or {}).get('entries',[]):
  oid=row['oracle_id'];name=row['english_name'];title=row['title']
  if canonical(name) not in english.get(oid,set()):raise ValueError('Unverified correction identity')
  if not row['image_source'].startswith('https://cards.scryfall.io/') or not re.fullmatch('[a-f0-9]{64}',row['image_sha256']):raise ValueError('Correction needs official image evidence')
  if reverse.get(canonical(title),set()) - {oid}:raise ValueError('Correction collides with English name')
  rows.add((title,name,oid))
 return {'format':1,'source':'https://mtgjson.com/api/v5/AtomicCards.json.xz','license':'MIT; see MTGJSON_LICENSE.txt','source_meta':atomic['meta'],'entries':sorted(rows)}
def main():
 p=argparse.ArgumentParser();p.add_argument('--atomic',type=Path,required=True);p.add_argument('--scryfall',type=Path,required=True);p.add_argument('--output',type=Path,required=True);p.add_argument('--corrections',type=Path);a=p.parse_args()
 with lzma.open(a.atomic,'rt') as f: atomic=json.load(f)
 with gzip.open(a.scryfall,'rt') as f:data=build(atomic,(json.loads(line) for line in f),json.loads(a.corrections.read_text()) if a.corrections else None)
 data['source_sha256']=hashlib.sha256(a.atomic.read_bytes()).hexdigest()
 a.output.write_text(json.dumps(data,ensure_ascii=False,separators=(',',':'))+'\n')
 print(len(data['entries']),'EN/PT/JP title entries;',a.output.stat().st_size,'bytes')
if __name__=='__main__':main()
