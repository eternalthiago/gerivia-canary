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
    assert catalog['schemaVersion'] == 2
    # prototype: nada à venda; active: venda liberada (itens registrados e entrega durável prontos)
    assert (catalog['status'], catalog['purchaseEnabled']) in (('prototype', False), ('active', True))
    assert catalog['currency'] == 'BRL'
    categories = {c['id'] for c in catalog['categories']}
    assert len(categories) == len(catalog['categories'])
    seen, families = set(), {}
    for product in catalog['products']:
        sku = product['id']
        assert sku not in seen and sku, f'duplicate SKU: {sku}'
        seen.add(sku)
        assert product['category'] in categories
        assert product['status'] == catalog['status']
        assert type(product['priceCents']) is int and 0 < product['priceCents'] <= 100000000
        assert type(product['registeredItemId']) is int and 60000 <= product['registeredItemId'] < 60034
        assert product['tradable'] is True
        assert isinstance(product['clientProfessions'], list)
        assert product['ownership'] == 'permanent' and product['expires'] is False
        assert product['appearanceReferenceItemId'] in items, f'missing visual reference: {sku}'
        assert product.get('appearanceItemId', product['appearanceReferenceItemId']) in items, f'missing appearance item: {sku}'
        assert type(product['minLevelProposal']) is int and product['minLevelProposal'] >= 8
        assert product['statsProposal'] and all(type(v) is int and v > 0 for v in product['statsProposal'].values())
        if product['category'] == 'containers':
            # Mochila: só a capacidade muda; o cliente 15.25 recebe a capacidade em 1 byte.
            assert product['family'] == 'backpack' and set(product['statsProposal']) == {'containerSize'}, sku
            assert 20 < product['statsProposal']['containerSize'] <= 255, sku
            assert product['vocations'] == [1, 2, 3, 4, 9] and not product['vocationRegistration'], sku
        pair = families.setdefault(product['family'], {})
        assert product['tier'] in ('vip', 'gerivia') and product['tier'] not in pair
        pair[product['tier']] = product
    for family, pair in families.items():
        assert set(pair) == {'vip', 'gerivia'}, family
        low, high = (pair[t]['statsProposal'] for t in ('vip', 'gerivia'))
        assert low.keys() == high.keys()
        for stat in low:
            assert high[stat] <= low[stat] if stat == 'tickMs' else high[stat] >= low[stat], f'Gerivia must not fall below VIP: {family}/{stat}'
        assert any(high[stat] > low[stat] for stat in low if stat != 'tickMs'), family
    assert len({p['registeredItemId'] for p in catalog['products']}) == len(seen)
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
    print(f"{count} permanent items validated; sales {'enabled' if catalog['purchaseEnabled'] else 'disabled'}")

if __name__ == '__main__':
    main()
