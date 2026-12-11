import base64
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import unittest
import xml.etree.ElementTree as ET

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'gerivia/tools'))
from gerivia_proto import fields,first,patch_appearances
from register_equipment import generate

class NativeEquipmentTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog=json.loads((ROOT/'gerivia/catalog/equipment.json').read_text())
        cls.xml=(ROOT/'data/items/items.xml').read_text()
        cls.items={int(x.get('id')):x for x in ET.fromstring(cls.xml) if x.get('id')}
        cls.current=(ROOT/'data/items/appearances.dat').read_bytes()
        cls.original=subprocess.check_output(['git','show','github/main:data/items/appearances.dat'],cwd=ROOT)
        cls.objects={first(v,1):v for n,w,v,r in fields(cls.current) if n==1 and w==2}

    def test_registered_names_stats_and_no_decay(self):
        for p in self.catalog['products']:
            with self.subTest(id=p['id']):
                item=self.items[p['registeredItemId']]
                self.assertEqual(item.get('name'),p['name'])
                keys={x.get('key').lower():x.get('value') for x in item}
                self.assertFalse({'decayto','duration','transformequipto','transformdeequipto','charges'} & keys.keys())
                for stat in ('armor','attack','defense'):
                    if stat in p['statsProposal']: self.assertEqual(int(keys[stat]),p['statsProposal'][stat])
                script=next(x for x in item if x.get('key')=='script')
                level=next((x.get('value') for x in script if x.get('key')=='level'),None)
                self.assertEqual(level,None if p['category']=='containers' else str(p['minLevelProposal']))

    def test_regeneration_is_native_and_stronger_than_soft_boots(self):
        normal={x.get('key').lower():x.get('value') for x in self.items[3549]}
        for item_id in (60000,60001):
            attrs={x.get('key').lower():x.get('value') for x in self.items[item_id]}
            self.assertGreater(int(attrs['healthgain']),int(normal['healthgain']))
            self.assertGreater(int(attrs['managain']),int(normal['managain']))
            self.assertEqual(attrs['healthticks'],normal['healthticks'])
            self.assertEqual(attrs['manaticks'],normal['manaticks'])

    def test_backpacks_are_bigger_containers_for_the_backpack_slot(self):
        normal={x.get('key').lower():x.get('value') for x in self.items[2854]}
        for item_id,size in ((60032,36),(60033,48)):
            item=self.items[item_id]
            attrs={x.get('key').lower():x.get('value') for x in item}
            self.assertEqual(int(attrs['containersize']),size)
            self.assertGreater(size,int(normal['containersize']))
            self.assertEqual(attrs['weight'],normal['weight'])
            script=next(x for x in item if x.get('key')=='script')
            self.assertEqual(script.get('value'),'moveevent')
            self.assertEqual({x.get('key'):x.get('value') for x in script},{'slot':'backpack'})
            flags=first(self.objects[item_id],3)
            # Mesma flag de container (5) da backpack comum; sem nível no Market.
            self.assertEqual(first(flags,5),first(first(self.objects[2854],3),5))
            self.assertIsNone(first(first(flags,36),6))

    def test_original_appearances_and_unknown_fields_untouched(self):
        original={first(v,1):r for n,w,v,r in fields(self.original) if n==1 and w==2}
        current={first(v,1):r for n,w,v,r in fields(self.current) if n==1 and w==2}
        self.assertEqual({key:current[key] for key in original},original)
        self.assertEqual(len(current)-len(original),34)

    def test_same_real_sprites_but_independent_trade_identity(self):
        for p in self.catalog['products']:
            new=self.objects[p['registeredItemId']];base=self.objects[p['appearanceReferenceItemId']]
            look=self.objects[p.get('appearanceItemId',p['appearanceReferenceItemId'])]
            # Desenhos do item de aparência; flags (luz, uso, classificação...) do item base.
            self.assertEqual([r for n,w,v,r in fields(new) if n==2],[r for n,w,v,r in fields(look) if n==2])
            skip={36,40,41,44,53,54,55,56}
            self.assertEqual({n:r for n,w,v,r in fields(first(new,3)) if n not in skip},
                {n:r for n,w,v,r in fields(first(base,3)) if n not in skip})
            market=first(first(new,3),36)
            self.assertEqual(first(market,2),p['registeredItemId'])
            self.assertEqual(first(market,3),p['registeredItemId'])
            self.assertEqual(first(market,6),None if p['category']=='containers' else p['minLevelProposal'])

    def test_reproducible_generation(self):
        xml,appearance,artifact=generate(self.catalog,self.xml,self.current)
        self.assertEqual(xml,self.xml);self.assertEqual(appearance,self.current)
        variants={x['id']:base64.b64decode(x['data']) for x in artifact['variants']}
        self.assertEqual(patch_appearances(self.original,variants),self.current)

if __name__=='__main__': unittest.main()
