#!/usr/bin/env python3
"""Gera as imagens (PNG) de outfits e montarias da loja a partir dos assets do cliente 15.25.

Uso: python3 gerivia/tools/render_cosmetics.py <pasta-assets> <saida> [catalogo.json]
- <pasta-assets>: pasta com catalog-content.json, appearances-*.dat e sprites-*.bmp.lzma.
- catalogo: gerivia/catalog/cosmetics.json (padrão). Gera <saida>/<lookType>.png,
recortado no tamanho da figura.

Desenha o quadro parado virado para o sul, com os addons do produto e as cores padrão,
do mesmo jeito que o OTClient (spriteappearances.cpp e outfit.cpp). Sem dependências.
"""
import json, lzma, os, struct, sys, zlib
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gerivia_proto import fields, first

SHEET = 384
SIZES = {0: (32, 32), 1: (32, 64), 2: (64, 32), 3: (64, 64)}
HEAD, BODY, LEGS, FEET = 78, 69, 58, 76  # cores padrão do personagem novo


def outfit_color(color):
	"""Outfit::getColor do OTClient (HSI 19x7)."""
	if color >= 19 * 7: color = 0
	if color % 19:
		h = color % 19 / 18.0
		s, i = {0: (0.25, 1), 1: (0.25, 0.75), 2: (0.5, 0.75), 3: (0.667, 0.75),
			4: (1, 1), 5: (1, 0.75), 6: (1, 0.5)}[color // 19]
	else:
		h, s, i = 0, 0, 1 - color / 19 / 7
	if i == 0: return (0, 0, 0)
	if s == 0: return (int(i * 255),) * 3
	if h < 1 / 6: r = i; b = i * (1 - s); g = b + (i - b) * 6 * h
	elif h < 2 / 6: g = i; b = i * (1 - s); r = g - (i - b) * (6 * h - 1)
	elif h < 3 / 6: g = i; r = i * (1 - s); b = r + (i - r) * (6 * h - 2)
	elif h < 4 / 6: b = i; r = i * (1 - s); g = b - (i - r) * (6 * h - 3)
	elif h < 5 / 6: b = i; g = i * (1 - s); r = g + (i - g) * (6 * h - 4)
	else: r = i; g = i * (1 - s); b = r - (i - g) * (6 * h - 5)
	return (int(r * 255), int(g * 255), int(b * 255))


class Sprites:
	def __init__(self, folder):
		self.folder = folder
		catalog = json.load(open(os.path.join(folder, 'catalog-content.json')))
		self.sheets = [c for c in catalog if c['type'] == 'sprite']
		self.cache = {}
		appearances = next(c['file'] for c in catalog if c['type'] == 'appearances')
		data = open(os.path.join(folder, appearances), 'rb').read()
		self.outfits = {}
		for number, wire, value, _ in fields(data):
			if number == 2 and wire == 2: self.outfits[first(value, 1)] = value

	def sheet(self, entry):
		name = entry['file']
		if name not in self.cache:
			raw = open(os.path.join(self.folder, name), 'rb').read()
			pos = 0
			while raw[pos] == 0: pos += 1
			pos += 5  # 0x70 + 0A FA 80 24
			while raw[pos] & 0x80: pos += 1
			pos += 1
			lclppb = raw[pos]; pos += 1
			dict_size = struct.unpack_from('<I', raw, pos)[0]; pos += 4 + 8
			filt = {'id': lzma.FILTER_LZMA1, 'dict_size': dict_size, 'lc': lclppb % 9,
				'lp': (lclppb // 9) % 5, 'pb': (lclppb // 9) // 5}
			bmp = lzma.LZMADecompressor(lzma.FORMAT_RAW, filters=[filt]).decompress(raw[pos:])
			offset = struct.unpack_from('<I', bmp, 10)[0]
			px = bmp[offset:offset + SHEET * SHEET * 4]
			rows = [px[y * SHEET * 4:(y + 1) * SHEET * 4] for y in range(SHEET)][::-1]  # BMP de baixo para cima
			self.cache[name] = b''.join(rows)
		return self.cache[name]

	def sprite(self, sprite_id):
		"""Devolve (w, h, pixels RGBA) do sprite."""
		entry = next(e for e in self.sheets if e['firstspriteid'] <= sprite_id <= e['lastspriteid'])
		w, h = SIZES[entry['spritetype']]
		data = self.sheet(entry)
		index = sprite_id - entry['firstspriteid']
		per_row = SHEET // w
		sx, sy = index % per_row * w, index // per_row * h
		out = bytearray(w * h * 4)
		for y in range(h):
			row = data[((sy + y) * SHEET + sx) * 4:((sy + y) * SHEET + sx + w) * 4]
			for x in range(w):
				b, g, r, a = row[x * 4:x * 4 + 4]
				if (r, g, b) == (255, 0, 255): r = g = b = a = 0
				out[(y * w + x) * 4:(y * w + x) * 4 + 4] = bytes((r, g, b, a))
		return w, h, out


def sprite_info(appearance):
	group = first(appearance, 2)  # primeiro frame group = parado
	return first(group, 3)


def ints(info, number):
	"""Campo repetido de inteiros (packed ou não)."""
	from gerivia_proto import read_varint
	values = []
	for n, wire, value, _ in fields(info):
		if n != number: continue
		if wire == 0: values.append(value)
		else:
			pos = 0
			while pos < len(value):
				v, pos = read_varint(value, pos); values.append(v)
	return values


def render(sprites, look_type, addons=0, colored=True):
	"""Imagem RGBA (w, h, bytes) do lookType virado para o sul com os addons pedidos."""
	app = sprites.outfits[look_type]
	info = sprite_info(app)
	pw, ph, pd = first(info, 1, 1), first(info, 2, 1), first(info, 3, 1)
	layers = first(info, 4, 1)
	ids = ints(info, 5)
	x = 2 if pw >= 4 else 0
	canvas = None
	colors = [outfit_color(c) for c in (HEAD, BODY, LEGS, FEET)]
	for y in range(ph):
		if y and not (addons & (1 << (y - 1))): continue
		def idx(layer): return (((0 * pd + 0) * ph + y) * pw + x) * layers + layer
		w, h, base = sprites.sprite(ids[idx(0)])
		if canvas is None: canvas = (w, h, bytearray(w * h * 4))
		if layers > 1 and colored:
			_, _, mask = sprites.sprite(ids[idx(1)])
			base = bytearray(base)
			for p in range(w * h):
				mr, mg, mb, ma = mask[p * 4:p * 4 + 4]
				if not ma: continue
				if mr and mg and not mb: c = colors[0]
				elif mr and not mg and not mb: c = colors[1]
				elif mg and not mr and not mb: c = colors[2]
				elif mb and not mr and not mg: c = colors[3]
				else: continue
				for k in range(3): base[p * 4 + k] = base[p * 4 + k] * c[k] // 255
		cw, ch, buf = canvas
		for p in range(min(w * h, cw * ch)):
			if base[p * 4 + 3]: buf[p * 4:p * 4 + 4] = base[p * 4:p * 4 + 4]
	return canvas


def crop(w, h, rgba, margin=1):
	"""Recorta a área com pixels visíveis (o sprite ocupa só parte do quadro de 64 px)."""
	xs = [p % w for p in range(w * h) if rgba[p * 4 + 3]]
	ys = [p // w for p in range(w * h) if rgba[p * 4 + 3]]
	if not xs: return w, h, rgba
	x0, x1 = max(0, min(xs) - margin), min(w - 1, max(xs) + margin)
	y0, y1 = max(0, min(ys) - margin), min(h - 1, max(ys) + margin)
	cw, ch = x1 - x0 + 1, y1 - y0 + 1
	out = bytearray(cw * ch * 4)
	for y in range(ch):
		out[y * cw * 4:(y + 1) * cw * 4] = rgba[((y0 + y) * w + x0) * 4:((y0 + y) * w + x1 + 1) * 4]
	return cw, ch, out


def png(path, w, h, rgba):
	raw = b''.join(b'\0' + bytes(rgba[y * w * 4:(y + 1) * w * 4]) for y in range(h))
	def chunk(kind, data):
		return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
	with open(path, 'wb') as f:
		f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0))
			+ chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))


def main(argv):
	folder, out = argv[1], argv[2]
	catalog_path = argv[3] if len(argv) > 3 else os.path.join(os.path.dirname(__file__), '..', 'catalog', 'cosmetics.json')
	catalog = json.load(open(catalog_path))
	sprites = Sprites(folder)
	os.makedirs(out, exist_ok=True)
	done = set()
	for product in catalog['products']:
		for look in product['lookTypes']:
			if look in done: continue
			addons = product.get('addons', 0)
			png(os.path.join(out, f'{look}.png'), *crop(*render(sprites, look, addons, product['kind'] == 'outfit')))
			done.add(look)
	print(f'{len(done)} imagens em {out}')


if __name__ == '__main__':
	main(sys.argv)
