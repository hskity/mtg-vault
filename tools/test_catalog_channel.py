import unittest
from build_catalog_channel import compact,oracle,QUERY
class CatalogSourceTest(unittest.TestCase):
 def test_real_reversible_identity_is_preserved_in_compact_faces(self):
  row={'id':'print','name':'A // A','card_faces':[{'name':'A','oracle_id':'one','oracle_text':'Text'},{'name':'A','oracle_id':'one'}]}
  self.assertEqual(oracle(row),'one');self.assertEqual(oracle(compact(row)),'one')
  self.assertEqual(compact(row)['card_faces'][0]['oracle_text'],'Text')
 def test_two_independent_identities_are_never_silently_relabelled(self):
  with self.assertRaises(ValueError):oracle({'id':'print','card_faces':[{'oracle_id':'one'},{'oracle_id':'two'}]})
 def test_compact_metadata_preserves_finish_and_variant_evidence(self):
  row={'id':'print','oracle_id':'oracle','name':'Name','finishes':['foil'],'promo':True,'variation':True,'full_art':True,'frame_effects':['showcase'],'promo_types':['judgegift'],'released_at':'2024-01-01','set_type':'promo','prices':{'usd':'1.23'},'image_uris':{'normal':'https://cards.scryfall.io/x.jpg','small':'small','large':'large'}}
  c=compact(row)
  for k in ['finishes','promo','variation','full_art','frame_effects','promo_types','released_at','set_type']:self.assertEqual(c[k],row[k])
  self.assertNotIn('prices',c);self.assertNotIn('large',c['image_uris'])
if __name__=='__main__':unittest.main()
