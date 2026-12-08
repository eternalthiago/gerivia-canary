#!/usr/bin/env python3
"""Catálogo de outfits e montarias vendidos por dinheiro na Loja Gerivia.

Lê a loja nativa (Tibia Coins) em data/modules/scripts/gamestore/catalog/cosmetics_*.lua,
outfits.xml e mounts.xml, e gera:
- gerivia/catalog/cosmetics.json (fonte, versionada);
- data/scripts/lib/gerivia_cosmetics_catalog.lua (lido pelo servidor);
- com --site <portal>: src/shop/cosmetics.json (com sourceSha256).
Preço: R$ 0,02 por coin, arredondado para ,90 (600 coins = R$ 11,90).
--check só confere se os arquivos versionados estão atualizados.
"""
import argparse, hashlib, json, re, sys
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
NATIVE = ROOT / 'data/modules/scripts/gamestore/catalog'
SOURCE = ROOT / 'gerivia/catalog/cosmetics.json'
LUA = ROOT / 'data/scripts/lib/gerivia_cosmetics_catalog.lua'
CENTS_PER_COIN = 2


def price_cents(coins):
	return round((coins * CENTS_PER_COIN + 10) / 100) * 100 - 10


def offers(path):
	"""Blocos de oferta do catálogo Lua nativo (um dict de campos simples por oferta)."""
	text = path.read_text()
	body = text[text.index('offers = {'):]
	out = []
	for block in re.findall(r'\n\t\t\{\n(.*?)\n\t\t\},?', body, re.S):
		def get(pattern, cast=str):
			m = re.search(pattern, block)
			return cast(m.group(1)) if m else None
		out.append({
			'name': get(r'\bname = "([^"]+)"'),
			'price': get(r'\bprice = (\d+)', int),
			'female': get(r'\bfemale = (\d+)', int),
			'male': get(r'\bmale = (\d+)', int),
			'addon': get(r'\baddon = (\d+)', int),
			'id': get(r'\n\t\t\tid = (\d+)', int),
			'type': get(r'OfferTypes\.(OFFER_TYPE_\w+)'),
		})
	return out


def slug(text):
	return re.sub(r'[^a-z0-9]+', '_', text.lower()).strip('_')


def build():
	outfits = {int(e.get('looktype')): e for e in ET.parse(ROOT / 'data/XML/outfits.xml').getroot()}
	mounts = {int(e.get('id')): e for e in ET.parse(ROOT / 'data/XML/mounts.xml').getroot()}
	products = []
	for o in offers(NATIVE / 'cosmetics_outfits.lua'):
		assert o['type'] == 'OFFER_TYPE_OUTFIT' and o['male'] and o['female'], o
		male, female = outfits[o['male']], outfits[o['female']]
		assert male.get('type') == '1' and female.get('type') == '0', o
		addons = o['addon'] or 0
		products.append({
			'id': f"outfit_{o['male']}", 'kind': 'outfit', 'name': male.get('name'),
			'nativeName': o['name'], 'coins': o['price'], 'priceCents': price_cents(o['price']),
			'male': o['male'], 'female': o['female'], 'addons': addons,
			'lookTypes': [o['male'], o['female']],
			'requiresVip': 'yes' in (male.get('premium'), female.get('premium')),
		})
	for o in offers(NATIVE / 'cosmetics_mounts.lua'):
		assert o['type'] == 'OFFER_TYPE_MOUNT' and o['id'], o
		mount = mounts[o['id']]
		products.append({
			'id': f"mount_{o['id']}", 'kind': 'mount', 'name': mount.get('name'),
			'nativeName': o['name'], 'coins': o['price'], 'priceCents': price_cents(o['price']),
			'mountId': o['id'], 'lookTypes': [int(mount.get('clientid'))],
			'requiresVip': mount.get('premium') == 'yes',
		})
	products.sort(key=lambda p: (p['kind'] != 'outfit', p['name'].lower()))
	return {
		'schemaVersion': 1, 'status': 'active', 'purchaseEnabled': True, 'currency': 'BRL',
		'priceRule': 'R$ 0,02 por Tibia Coin da loja nativa, arredondado para ,90',
		'ownership': 'permanent, por personagem', 'products': products,
	}


def validate(catalog):
	seen = set()
	assert catalog['currency'] == 'BRL' and isinstance(catalog['purchaseEnabled'], bool)
	for p in catalog['products']:
		assert p['id'] not in seen and re.fullmatch(r'(outfit|mount)_\d+', p['id']), p['id']
		seen.add(p['id'])
		assert type(p['priceCents']) is int and 100 <= p['priceCents'] <= 100000, p['id']
		if p['kind'] == 'outfit':
			assert 0 <= p['addons'] <= 3 and p['male'] != p['female']
		else:
			assert p['kind'] == 'mount' and 1 <= p['mountId'] <= 255
	return len(seen)


def lua_value(v):
	if isinstance(v, bool): return 'true' if v else 'false'
	if isinstance(v, (int, float)): return str(v)
	if isinstance(v, str): return json.dumps(v, ensure_ascii=True)
	if isinstance(v, list): return '{' + ','.join(lua_value(x) for x in v) + '}'
	return '{' + ','.join(f'[{json.dumps(k)}]={lua_value(x)}' for k, x in v.items()) + '}'


def render_lua(catalog, payload):
	keep = ('id', 'kind', 'name', 'priceCents', 'male', 'female', 'addons', 'mountId')
	products = [{k: p[k] for k in keep if k in p} for p in catalog['products']]
	return ('-- Gerado de gerivia/catalog/cosmetics.json; use gerivia/tools/cosmetics_catalog.py.\n'
		'Gerivia = Gerivia or {}\n'
		f"Gerivia.CosmeticsCatalog = {{enabled={lua_value(catalog['purchaseEnabled'])},"
		f"sourceHash={json.dumps(hashlib.sha256(payload).hexdigest())},products={lua_value(products)}}}\n")


def main():
	parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
	parser.add_argument('--site', type=Path, help='checkout do portal (recebe src/shop/cosmetics.json)')
	parser.add_argument('--check', action='store_true', help='falha se os arquivos gerados estiverem desatualizados')
	args = parser.parse_args()
	catalog = build()
	count = validate(catalog)
	payload = (json.dumps(catalog, ensure_ascii=False, indent=2) + '\n').encode()
	lua = render_lua(catalog, payload)
	if args.check:
		stale = [str(p.relative_to(ROOT)) for p, data in ((SOURCE, payload), (LUA, lua.encode()))
			if not p.exists() or p.read_bytes() != data]
		if stale: sys.exit('desatualizado: ' + ', '.join(stale) + ' (rode gerivia/tools/cosmetics_catalog.py)')
	else:
		SOURCE.write_bytes(payload)
		LUA.write_text(lua)
	if args.site:
		target = args.site.resolve() / 'src/shop/cosmetics.json'
		assert target.parent.is_dir(), 'pasta src/shop do portal não encontrada'
		exported = {**catalog, 'sourceSha256': hashlib.sha256(payload).hexdigest()}
		target.write_text(json.dumps(exported, ensure_ascii=False, indent=2) + '\n')
		print(target)
	kinds = {k: sum(p['kind'] == k for p in catalog['products']) for k in ('outfit', 'mount')}
	print(f"{count} produtos ({kinds['outfit']} outfits, {kinds['mount']} montarias); venda {'liberada' if catalog['purchaseEnabled'] else 'desligada'}")


if __name__ == '__main__':
	main()
