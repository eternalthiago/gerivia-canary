#!/usr/bin/env python3
"""Catálogo de outfits/montarias: gerado em dia, preços pela regra e render das imagens."""
import os, subprocess, sys, unittest
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'gerivia/tools'))
import cosmetics_catalog as cc


class CosmeticsCatalog(unittest.TestCase):
	def test_generated_files_up_to_date(self):
		r = subprocess.run([sys.executable, os.path.join(ROOT, 'gerivia/tools/cosmetics_catalog.py'), '--check'], capture_output=True, text=True)
		self.assertEqual(r.returncode, 0, r.stderr + r.stdout)

	def test_price_rule(self):
		self.assertEqual([cc.price_cents(c) for c in (450, 600, 750, 870, 1300)], [890, 1190, 1490, 1790, 2590])

	def test_catalog(self):
		c = cc.build()
		self.assertEqual(cc.validate(c), 196)
		ids = {p['id'] for p in c['products']}
		self.assertNotIn('mount_219', ids)  # comentada na loja nativa
		self.assertTrue(all(p['priceCents'] % 100 == 90 for p in c['products']))

	def test_duplicate_rejected(self):
		c = cc.build()
		c['products'].append(dict(c['products'][0]))
		with self.assertRaises(AssertionError):
			cc.validate(c)


if __name__ == '__main__':
	unittest.main()
