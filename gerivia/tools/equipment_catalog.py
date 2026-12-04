#!/usr/bin/env python3
"""Validate draft equipment and export the same catalog for the portal.

Reference appearance IDs are never delivery IDs. This preparation tool deliberately
rejects purchasable drafts; enabling sales needs registered items and a delivery path.
"""
import argparse
import hashlib
import json
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]

def validate(catalog, items):
    assert catalog['schemaVersion'] == 1
    assert catalog['status'] == 'draft' and catalog['purchaseEnabled'] is False
    assert catalog['currency'] == 'BRL'
    categories = {c['id'] for c in catalog['categories']}
    assert len(categories) == len(catalog['categories'])
    seen, families = set(), {}
    for product in catalog['products']:
        sku = product['id']
        assert sku not in seen and sku, f'duplicate SKU: {sku}'
        seen.add(sku)
        assert product['category'] in categories
        assert product['status'] == 'draft' and product['priceCents'] is None
        assert product['registeredItemId'] is None, 'draft must not masquerade as registered item'
        assert product['ownership'] == 'permanent' and product['expires'] is False
        assert product['appearanceReferenceItemId'] in items, f'missing visual reference: {sku}'
        assert type(product['minLevelProposal']) is int and product['minLevelProposal'] >= 8
        assert product['statsProposal'] and all(type(v) is int and v > 0 for v in product['statsProposal'].values())
        pair = families.setdefault(product['family'], {})
        assert product['tier'] in ('vip', 'gerivia') and product['tier'] not in pair
        pair[product['tier']] = product
    for family, pair in families.items():
        assert set(pair) == {'vip', 'gerivia'}, family
        low, high = (pair[t]['statsProposal'] for t in ('vip', 'gerivia'))
        assert low.keys() == high.keys()
        for stat in low:
            assert high[stat] <= low[stat] if stat == 'tickMs' else high[stat] > low[stat], f'Gerivia must exceed VIP: {family}/{stat}'
    return len(seen)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--site', type=Path, help='portal checkout to receive src/shop/equipment-draft.json')
    args = parser.parse_args()
    source = ROOT / 'gerivia/catalog/equipment.json'
    payload = source.read_bytes()
    catalog = json.loads(payload)
    items = {int(item.attrib['id']) for item in ET.parse(ROOT / 'data/items/items.xml').getroot() if 'id' in item.attrib}
    count = validate(catalog, items)
    if args.site:
        target = args.site.resolve() / 'src/shop/equipment-draft.json'
        assert target.parent.is_dir(), 'portal src/shop directory not found'
        exported = {**catalog, 'sourceSha256': hashlib.sha256(payload).hexdigest()}
        target.write_text(json.dumps(exported, ensure_ascii=False, indent=2) + '\n')
        print(target)
    print(f'{count} permanent drafts validated; no offers enabled')

if __name__ == '__main__':
    main()
