import copy
import importlib.util
import json
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('catalog', ROOT / 'gerivia/tools/equipment_catalog.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class EquipmentDraftTest(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads((ROOT / 'gerivia/catalog/equipment.json').read_text())
        self.items = {int(x.attrib['id']) for x in ET.parse(ROOT / 'data/items/items.xml').getroot() if 'id' in x.attrib}

    def test_actual_catalog_has_registered_visuals_and_permanent_pairs(self):
        self.assertEqual(module.validate(self.catalog, self.items), 36)

    def test_drafts_cannot_be_purchasable_or_used_as_delivery_ids(self):
        mutations = [lambda c: c.update(purchaseEnabled=False),
                     lambda c: c.update(status='prototype'),
                     lambda c: c['products'][0].update(status='prototype'),
                     lambda c: c['products'][0].update(priceCents=0),
                     lambda c: c['products'][0].update(priceCents=float('nan')),
                     lambda c: c['products'][0].update(priceCents=14.90),
                     lambda c: c['products'][0].update(registeredItemId=3079),
                     lambda c: c['products'][0].update(expires=True)]
        for mutate in mutations:
            with self.subTest(mutate=mutate):
                changed = copy.deepcopy(self.catalog)
                mutate(changed)
                with self.assertRaises(AssertionError): module.validate(changed, self.items)

    def test_prototype_catalog_cannot_sell(self):
        draft = copy.deepcopy(self.catalog)
        draft.update(status='prototype', purchaseEnabled=False)
        for p in draft['products']: p['status'] = 'prototype'
        self.assertEqual(module.validate(draft, self.items), 36)
        draft['purchaseEnabled'] = True
        with self.assertRaises(AssertionError): module.validate(draft, self.items)

    def test_missing_visual_and_duplicate_sku_are_rejected(self):
        for patch in ({'appearanceReferenceItemId': -1}, {'id': self.catalog['products'][1]['id']}):
            changed = copy.deepcopy(self.catalog)
            changed['products'][0].update(patch)
            with self.assertRaises(AssertionError): module.validate(changed, self.items)

    def test_gerivia_cannot_be_weaker_than_vip(self):
        self.catalog['products'][1]['statsProposal']['manaGain'] = 1
        with self.assertRaises(AssertionError): module.validate(self.catalog, self.items)

    def test_backpack_rules(self):
        index = {p['id']: i for i, p in enumerate(self.catalog['products'])}
        for patch in ({'statsProposal': {'containerSize': 20}}, {'statsProposal': {'containerSize': 256}},
                      {'statsProposal': {'containerSize': 40, 'armor': 1}}, {'vocations': [4]}):
            with self.subTest(patch=patch):
                changed = copy.deepcopy(self.catalog)
                changed['products'][index['backpack_vip']].update(patch)
                with self.assertRaises(AssertionError): module.validate(changed, self.items)
        changed = copy.deepcopy(self.catalog)
        changed['products'][index['backpack_gerivia']]['statsProposal']['containerSize'] = 30
        with self.assertRaises(AssertionError): module.validate(changed, self.items)

if __name__ == '__main__': unittest.main()
