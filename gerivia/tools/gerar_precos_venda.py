#!/usr/bin/env python3
"""Gera data/scripts/lib/gerivia_bot_sell_prices.lua a partir dos NPCs do datapack.

Uso (na raiz do repositório):
    python3 gerivia/tools/gerar_precos_venda.py            # grava o arquivo
    python3 gerivia/tools/gerar_precos_venda.py --check    # só confere se está atualizado

Regras:
- Lê os shops de <datapack>/npc/*.lua (entradas { itemName, clientId, buy, sell, ... }).
- Só conta NPC que aparece no mapa (world/**/*npc*.xml) ou que algum script cria
  (Game.createNpc("Nome"), ou name = "Nome" num script que chama Game.createNpc). NPC de teste ou fora do mapa não define preço.
- Preço = o MAIOR `sell` entre esses NPCs (é o que o jogador ganharia indo ao NPC certo).
- Se algum NPC vende o mesmo item (`buy`) mais barato que isso, o preço cai para o
  menor `buy`: comprar no NPC e vender pelo bot nunca dá lucro.
- Entradas com subType (líquidos em frascos) ou que exigem storage (storageKey) ficam de fora.
- Avisa se algum ajuste de vip.sellOverrides paga mais que um NPC cobra pelo item.
- O nome gravado é o de data/items/items.xml (o que item:getName() devolve no jogo).

Ajustes à mão NÃO vão aqui: use Gerivia.BotConfig.vip.sellOverrides em
data/scripts/lib/gerivia_bot_config.lua (mudar preço ou bloquear item raro).
"""

import argparse
import glob
import os
import re
import sys
import xml.etree.ElementTree as ET

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join("data", "scripts", "lib", "gerivia_bot_sell_prices.lua")

ENTRY_RE = re.compile(r"\{[^{}]*\bitemName\s*=[^{}]*\}")
FIELD_RE = re.compile(r"(\w+)\s*=\s*(\"[^\"]*\"|-?\d+|[\w.]+)")
NAME_RES = [
    re.compile(r"local\s+internalNpcName\s*=\s*\"([^\"]+)\""),
    re.compile(r"npcConfig\.name\s*=\s*\"([^\"]+)\""),
]
CREATE_RE = re.compile(r"Game\.createNpc\(\s*\"([^\"]+)\"")
TABLE_NAME_RE = re.compile(r"\bname\s*=\s*\"([^\"]+)\"")


def datapack_dir():
    cfg = os.path.join(ROOT, "config.lua.dist")
    with open(cfg, encoding="utf-8", errors="replace") as f:
        m = re.search(r'^dataPackDirectory\s*=\s*"([^"]+)"', f.read(), re.M)
    return m.group(1) if m else "data-otservbr-global"


def placed_npcs(pack):
    names = set()
    for path in glob.glob(os.path.join(ROOT, pack, "world", "**", "*npc*.xml"), recursive=True):
        for el in ET.parse(path).getroot().iter("npc"):
            if el.get("name"):
                names.add(el.get("name").lower())
    for base in (pack, "data"):
        for path in glob.glob(os.path.join(ROOT, base, "**", "*.lua"), recursive=True):
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
            for m in CREATE_RE.finditer(text):
                names.add(m.group(1).lower())
            # scripts que criam NPC a partir de uma tabela (ex.: NPCs por horário do dia)
            if "Game.createNpc(" in text:
                for m in TABLE_NAME_RE.finditer(text):
                    names.add(m.group(1).lower())
    return names


def item_names():
    names = {}
    for el in ET.parse(os.path.join(ROOT, "data", "items", "items.xml")).getroot().iter("item"):
        name = (el.get("name") or "").strip().lower()
        if el.get("id"):
            names[int(el.get("id"))] = name
        elif el.get("fromid") and el.get("toid"):
            for i in range(int(el.get("fromid")), int(el.get("toid")) + 1):
                names[i] = name
    return names


def parse_entries(text):
    out = []
    for m in ENTRY_RE.finditer(text):
        e = {}
        for k, v in FIELD_RE.findall(m.group(0)):
            if v.startswith('"'):
                e[k] = v[1:-1]
            elif re.fullmatch(r"-?\d+", v):
                e[k] = int(v)
            else:
                e[k] = v
        if isinstance(e.get("clientId"), int):
            out.append(e)
    return out


def collect(pack):
    placed = placed_npcs(pack)
    sells, buys, sources, skipped = {}, {}, {}, set()
    for path in sorted(glob.glob(os.path.join(ROOT, pack, "npc", "*.lua"))):
        with open(path, encoding="utf-8", errors="replace") as f:
            text = f.read()
        npc = None
        for r in NAME_RES:
            m = r.search(text)
            if m:
                npc = m.group(1)
                break
        entries = parse_entries(text)
        if not npc or not entries:
            continue
        if npc.lower() not in placed:
            if any(e.get("sell", 0) > 0 for e in entries):
                skipped.add(npc)
            continue
        for e in entries:
            if e.get("subType") or "storageKey" in e:
                continue
            cid = e["clientId"]
            if not isinstance(e.get("sell", 0), int) or not isinstance(e.get("buy", 0), int):
                continue
            if e.get("sell", 0) > 0 and e["sell"] > sells.get(cid, 0):
                sells[cid] = e["sell"]
                sources[cid] = npc
            if e.get("buy", 0) > 0:
                buys[cid] = min(buys.get(cid, e["buy"]), e["buy"])
    return sells, buys, sources, skipped


OVERRIDE_RE = re.compile(r"\[\"([^\"]+)\"\]\s*=\s*(\d+)")


def override_warnings(buys, names):
    """Ajustes com número que pagam mais do que algum NPC cobra pelo item (dá lucro comprar e vender)."""
    with open(os.path.join(ROOT, "data", "scripts", "lib", "gerivia_bot_config.lua"), encoding="utf-8") as f:
        text = f.read()
    m = re.search(r"sellOverrides\s*=\s*\{(.*?)\n\t\t\}", text, re.S)
    out = []
    if not m:
        return out
    body = "\n".join(l.split("--")[0] for l in m.group(1).splitlines())
    min_buy = {}
    for cid, price in buys.items():
        n = names.get(cid)
        if n:
            min_buy[n] = min(min_buy.get(n, price), price)
    for name, price in OVERRIDE_RE.findall(body):
        if name in min_buy and int(price) > min_buy[name]:
            out.append("%s: ajuste %s gp > NPC vende por %d gp" % (name, price, min_buy[name]))
    return out


def lua_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def render(pack):
    sells, buys, sources, skipped = collect(pack)
    names = item_names()
    rows, capped, unknown = [], 0, []
    for cid, price in sells.items():
        name = names.get(cid)
        if not name:
            unknown.append(cid)
            continue
        if cid in buys and buys[cid] < price:
            price = buys[cid]
            capped += 1
        rows.append((name, cid, price, sources[cid]))
    rows.sort(key=lambda r: (r[0], r[1]))
    lines = [
        "-- GERADO por gerivia/tools/gerar_precos_venda.py a partir dos NPCs de " + pack + ".",
        "-- Não edite à mão: rode o script de novo. Ajustes ficam em",
        "-- Gerivia.BotConfig.vip.sellOverrides (gerivia_bot_config.lua).",
        "-- [id do item] = { nome (items.xml), preço em gp }  -- NPC que paga esse preço",
        "Gerivia = Gerivia or {}",
        "Gerivia.BotSellPrices = {",
    ]
    for name, cid, price, npc in rows:
        lines.append("\t[%d] = { %s, %d }, -- %s" % (cid, lua_string(name), price, npc))
    lines.append("}")
    lines.append("")
    stats = {
        "items": len(rows),
        "capped": capped,
        "unknown": sorted(unknown),
        "skipped_npcs": sorted(skipped),
        "override_warnings": override_warnings(buys, names),
    }
    return "\n".join(lines), stats


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="falha se o arquivo gerado estiver desatualizado")
    args = ap.parse_args()
    pack = datapack_dir()
    text, stats = render(pack)
    out = os.path.join(ROOT, OUT)
    print("%d itens com preço (%d limitados pelo preço de compra no NPC)" % (stats["items"], stats["capped"]))
    if stats["unknown"]:
        print("ids sem item em items.xml (ignorados): %s" % ", ".join(map(str, stats["unknown"])))
    if stats["skipped_npcs"]:
        print("NPCs fora do mapa (ignorados): %s" % ", ".join(stats["skipped_npcs"]))
    for w in stats["override_warnings"]:
        print("AVISO sellOverrides: " + w, file=sys.stderr)
    if args.check:
        if stats["override_warnings"]:
            return 1
        with open(out, encoding="utf-8") as f:
            if f.read() != text:
                print(OUT + " está desatualizado: rode gerivia/tools/gerar_precos_venda.py", file=sys.stderr)
                return 1
        print(OUT + " está atualizado")
        return 0
    with open(out, "w", encoding="utf-8") as f:
        f.write(text)
    print("gravado " + OUT)
    return 0


if __name__ == "__main__":
    sys.exit(main())
