#!/usr/bin/env python3
"""Gera data/scripts/lib/gerivia_gear_items.lua: equipamento simples para o assistente da hunt.

Lê data/items/items.xml (nível, vocação, ataque, defesa, armadura, mãos, peso, dano das wands) e as
lojas de ouro em data-otservbr-global/npc/*.lua (preço de compra mais barato). Entra o que vende em
loja e o equipamento "simples" de drop: sem skill, magic level, absorção, leech, crítico, velocidade,
cargas ou duração. Com bônus escondido o bot não sabe comparar, então não troca nem sugere.
price > 0 = vende em loja.
Usado por online_bot_presets.lua (Bot.presetGear).

Uso (da raiz do repositório): python3 gerivia/tools/gerar_gear_loja.py [--check]
"""
import glob
import re
import sys

ITEMS = "data/items/items.xml"
NPCS = "data-otservbr-global/npc/*.lua"
OUT = "data/scripts/lib/gerivia_gear_items.lua"

VOC = {"sorcerer": 1, "druid": 2, "paladin": 3, "knight": 4, "monk": 9}
WEAPONS = {"sword", "axe", "club", "wand", "fist"}  # distância fica com a munição da reposição
SLOTS = {"head", "body", "legs", "feet"}
# bônus de verdade (as chaves "skillboost ...", "elemental protection ...", "life leech" etc. que vêm
# junto de "imbuementslot" só descrevem o que dá para imbuir, não contam)
BONUS = re.compile(r"^(skill(sword|axe|club|dist|shield|fist|fish)|(\w+)?magiclevelpoints|absorbpercent|speed$|"
                   r"criticalhit|(life|mana)leech(chance|amount)|healthgain|managain|perfectshot|elementalbond|"
                   r"augments|charges|duration|decayto|transform|classification|tier|reflect|suppress|cleave|"
                   r"regeneration|invisible|manashield)")
# loja de colecionador ou preço fora da escala do item
EXCLUDE = {"serpent sword", "spike sword", "ice rapier", "crowbar", "sickle", "scythe", "party hat",
           "helmet of the deep"}
ELEMENTS = ("elementfire", "elementice", "elementearth", "elementenergy", "elementdeath", "elementholy")


def parse_items():
    xml = open(ITEMS, encoding="utf-8", errors="ignore").read()
    out = {}
    for m in re.finditer(r'<item id="(\d+)"([^>]*?)(/>|>(.*?)</item>)', xml, re.S):
        head, body = m.group(2), m.group(4) or ""
        name = re.search(r'name="([^"]*)"', head)
        if not name:
            continue
        attrs = {}
        for k, v in re.findall(r'key="([^"]+)" value="([^"]*)"', body):
            attrs.setdefault(k.lower(), v)
        attrs["_vocs"] = re.findall(r'key="vocation" value="([^"]*)"', body)
        out[int(m.group(1))] = (name.group(1), attrs)
    return out


def parse_shops():
    buy = {}
    for f in sorted(glob.glob(NPCS)):
        s = open(f, encoding="utf-8", errors="ignore").read()
        if "npcConfig.currency" in s:  # loja de tokens, não de ouro
            continue
        for _, cid, price in re.findall(r'itemName = "([^"]+)", clientId = (\d+), buy = (\d+)', s):
            cid, price = int(cid), int(price)
            if price > 0 and (cid not in buy or price < buy[cid]):
                buy[cid] = price
    return buy


def num(a, k):
    try:
        return int(a.get(k, "0") or 0)
    except ValueError:
        return 0


def main():
    items, buy = parse_items(), parse_shops()
    rows = []
    for cid, (name, a) in items.items():
        lname = name.lower()
        # o que vende em loja entra mesmo com bônus (ex.: armas de monk); o resto só sem bônus
        if lname in EXCLUDE or (cid not in buy and any(BONUS.search(k) for k in a if not k.startswith("_"))):
            continue
        wt = a.get("weapontype", "").lower()
        slot = a.get("slot", "").lower()
        if slot == "armor":
            slot = "body"
        if wt in WEAPONS:
            kind = wt
        elif wt == "shield":
            kind = "shield"
        elif slot in SLOTS and not wt:
            kind = slot
        else:
            continue
        if "script" not in a:  # decorativo/variante sem moveevent
            continue
        vocs = []
        for v in a["_vocs"]:
            base = v.split(";")[0].strip().lower()
            if base in VOC and VOC[base] not in vocs:
                vocs.append(VOC[base])
        r = {
            "id": cid, "name": lname, "kind": kind, "level": num(a, "level"), "price": buy.get(cid, 0),
            "atk": num(a, "attack") + sum(num(a, e) for e in ELEMENTS),
            "def": num(a, "defense") + num(a, "extradef"), "arm": num(a, "armor"),
            "two": a.get("slottype", "") == "two-handed", "weight": num(a, "weight"), "vocs": sorted(vocs),
        }
        if kind == "wand":
            r.update(min=num(a, "fromdamage"), max=num(a, "todamage"), el=a.get("wandtype", "").lower())
            if r["max"] <= 0:
                continue
        elif max(r["atk"], r["def"], r["arm"]) <= 0:
            continue
        rows.append(r)
    rows.sort(key=lambda r: (r["kind"], r["level"], r["id"]))
    lines = [
        "-- GERADO por gerivia/tools/gerar_gear_loja.py (items.xml + lojas de ouro dos NPCs). Não edite à mão.",
        "-- Equipamento simples (sem bônus escondido) para o assistente da hunt (online_bot_presets.lua).",
        "-- kind: head, body, legs, feet, shield, sword, axe, club, wand, fist. price > 0 = vende em loja.",
        "-- atk = ataque + elemento; def = defesa + extra; min/max/el = dano da wand/rod; two = duas mãos;",
        "-- vocs vazio = todas (1 sorcerer, 2 druid, 3 paladin, 4 knight, 9 monk).",
        "Gerivia = Gerivia or {}",
        "Gerivia.GearItems = {",
    ]
    for r in rows:
        vocs = "{ " + ", ".join(str(v) for v in r["vocs"]) + " }" if r["vocs"] else "{}"
        extra = ""
        if r["kind"] == "wand":
            extra = ', min = %d, max = %d, el = "%s"' % (r["min"], r["max"], r["el"])
        lines.append(
            '\t[%d] = { name = "%s", kind = "%s", level = %d, price = %d, atk = %d, def = %d, arm = %d, two = %s, weight = %d, vocs = %s%s },'
            % (r["id"], r["name"].replace('"', '\\"'), r["kind"], r["level"], r["price"], r["atk"], r["def"],
               r["arm"], "true" if r["two"] else "false", r["weight"], vocs, extra))
    lines.append("}")
    text = "\n".join(lines) + "\n"
    if "--check" in sys.argv:
        same = open(OUT, encoding="utf-8").read() == text
        print("%s está %s" % (OUT, "em dia" if same else "DESATUALIZADO: rode sem --check"))
        sys.exit(0 if same else 1)
    open(OUT, "w", encoding="utf-8").write(text)
    print("%d itens (%d de loja) -> %s" % (len(rows), sum(1 for r in rows if r["price"]), OUT))


if __name__ == "__main__":
    main()
