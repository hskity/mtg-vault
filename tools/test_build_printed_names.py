import unittest
from build_printed_names import build,compact,canonical

A='00000000-0000-0000-0000-000000000001'
B='00000000-0000-0000-0000-000000000002'
def official(name,oid):return {'name':name,'oracle_id':oid,'lang':'en','games':['paper']}
def atomic(name,oid,title):return {'name':name,'identifiers':{'scryfallOracleId':oid},'foreignData':[{'language':'Portuguese (Brazil)','name':title}]}
class NamesTest(unittest.TestCase):
 def test_all_languages_and_faces_map_to_full_english_identity(self):
  c=atomic('Left // Right',A,'Esquerda // Direita')
  c['foreignData'] += [{'language':'Russian','name':'Левая // Правая','faceName':'Левая'}, {'language':'Korean','name':'왼쪽 // 오른쪽'}, {'language':'Arabic','name':'بطاقة'}]
  en=official('Left // Right',A);en['card_faces']=[{'name':'Left'},{'name':'Right'}]
  result=build({'meta':{},'data':{'Left // Right':[c]}},[en])
  for title in ['Esquerda','Direita','Левая','왼쪽','بطاقة']:
   self.assertIn((title,'Left // Right',A),result['entries'])
  packed=compact(result)
  self.assertEqual(packed['format'],2)
  self.assertEqual({(title,*packed['identities'][i]) for title,i in packed['entries']},set(result['entries']))
 def test_no_identity_for_empty_custom_font_or_unknown_oracle(self):
  c=atomic('Known',A,'\ue020\ue021')
  self.assertNotIn(('\ue020\ue021','Known',A),build({'meta':{},'data':{'Known':[c]}},[official('Known',A)])['entries'])
  self.assertEqual(canonical('が'),canonical('か\u3099'))
 def test_requires_official_english_identity(self):
  data={'meta':{},'data':{'Known':[atomic('Known',A,'Nome correto')],'Wrong':[atomic('Wrong',B,'Nome errado')]}}
  result=build(data,[official('Known',A),official('Different',B)])
  self.assertIn(('Nome correto','Known',A),result['entries'])
  self.assertFalse(any(r[0]=='Nome errado' for r in result['entries']))
 def test_collisions_retained_but_english_shadowing_rejected(self):
  data={'meta':{},'data':{'A':[atomic('A',A,'Mesmo Nome'),atomic('A',A,'English Name')],'English Name':[atomic('English Name',B,'Mesmo Nome')]}}
  rows=build(data,[official('A',A),official('English Name',B)])['entries']
  self.assertEqual({r[2] for r in rows if r[0]=='Mesmo Nome'},{A,B})
  self.assertFalse(any(r[0]=='English Name' and r[2]==A for r in rows))
 def test_reviewed_correction_requires_verified_identity_and_image(self):
  data={'meta':{},'data':{}}
  correction={'entries':[{'title':'Título na imagem','english_name':'Known','oracle_id':A,'image_source':'https://cards.scryfall.io/normal/example.jpg','image_sha256':'a'*64}]}
  self.assertIn(('Título na imagem','Known',A),build(data,[official('Known',A)],correction)['entries'])
  with self.assertRaises(ValueError):build(data,[official('Other',A)],correction)
  correction['entries'][0]['image_source']='https://example.com/image.jpg'
  with self.assertRaises(ValueError):build(data,[official('Known',A)],correction)
if __name__=='__main__':unittest.main()
