import unittest
from build_printed_names import build

A='00000000-0000-0000-0000-000000000001'
B='00000000-0000-0000-0000-000000000002'
def official(name,oid):return {'name':name,'oracle_id':oid,'lang':'en','games':['paper']}
def atomic(name,oid,title):return {'name':name,'identifiers':{'scryfallOracleId':oid},'foreignData':[{'language':'Portuguese (Brazil)','name':title}]}
class NamesTest(unittest.TestCase):
 def test_requires_official_english_identity(self):
  data={'meta':{},'data':{'Known':[atomic('Known',A,'Nome correto')],'Wrong':[atomic('Wrong',B,'Nome errado')]}}
  result=build(data,[official('Known',A),official('Different',B)])
  self.assertEqual(result['entries'],[('Nome correto','Known',A)])
 def test_collisions_retained_but_english_shadowing_rejected(self):
  data={'meta':{},'data':{'A':[atomic('A',A,'Mesmo Nome'),atomic('A',A,'English Name')],'English Name':[atomic('English Name',B,'Mesmo Nome')]}}
  rows=build(data,[official('A',A),official('English Name',B)])['entries']
  self.assertEqual(len(rows),2)
  self.assertEqual({r[2] for r in rows},{A,B})
 def test_reviewed_correction_requires_verified_identity_and_image(self):
  data={'meta':{},'data':{}}
  correction={'entries':[{'title':'Título na imagem','english_name':'Known','oracle_id':A,'image_source':'https://cards.scryfall.io/normal/example.jpg','image_sha256':'a'*64}]}
  self.assertEqual(len(build(data,[official('Known',A)],correction)['entries']),1)
  with self.assertRaises(ValueError):build(data,[official('Other',A)],correction)
  correction['entries'][0]['image_source']='https://example.com/image.jpg'
  with self.assertRaises(ValueError):build(data,[official('Known',A)],correction)
if __name__=='__main__':unittest.main()
