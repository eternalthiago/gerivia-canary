#!/usr/bin/env python3
"""Gera data/scripts/lib/gerivia_bot_line_monsters.lua: monstros que soltam ataque em linha.

Critério: ataque em `monster.attacks` com `length = N` (N > 0). No Canary isso vira uma área
direcional (AreaCombat::setupArea(length, spread)) que começa um sqm à frente do monstro, na
direção em que ele olha: `spread = 0` é beam (uma linha), `spread > 0` é onda (abre 1 sqm de cada
lado a cada `spread` sqm). O bot usa isso para ficar fora da área (na diagonal).

Uso: python3 gerivia/tools/gerar_monstros_linha.py   (na raiz do gerivia-server)
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "data-otservbr-global", "monster")
OUT = os.path.join(ROOT, "data", "scripts", "lib", "gerivia_bot_line_monsters.lua")

NAME = re.compile(r'Game\.createMonsterType\("([^"]+)"\)')
NUM = re.compile(r"\b(length|spread)\s*=\s*(\d+)")


def attacks_block(text):
    """Texto entre `monster.attacks = {` e a chave que fecha esse bloco."""
    start = text.find("monster.attacks = {")
    if start < 0:
        return ""
    i = text.index("{", start)
    depth = 0
    for j in range(i, len(text)):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return text[i + 1 : j]
    return ""


def entries(block):
    """Cada ataque de primeiro nível do bloco (`{ ... }`)."""
    out, depth, cur = [], 0, None
    for ch in block:
        if ch == "{":
            depth += 1
            if depth == 1:
                cur = []
                continue
        elif ch == "}":
            depth -= 1
            if depth == 0 and cur is not None:
                out.append("".join(cur))
                cur = None
                continue
        if cur is not None:
            cur.append(ch)
    return out


def main():
    found = {}
    for dirpath, _, files in os.walk(SRC):
        for fn in files:
            if not fn.endswith(".lua"):
                continue
            text = open(os.path.join(dirpath, fn), encoding="utf-8", errors="replace").read()
            m = NAME.search(text)
            if not m:
                continue
            shapes = set()
            for e in entries(attacks_block(text)):
                vals = dict((k, int(v)) for k, v in NUM.findall(e))
                if vals.get("length", 0) > 0:
                    shapes.add((vals["length"], vals.get("spread", 0)))
            if shapes:
                found.setdefault(m.group(1).lower(), set()).update(shapes)
    lines = [
        "-- GERADO por gerivia/tools/gerar_monstros_linha.py a partir de data-otservbr-global/monster.",
        "-- Não edite à mão: rode o script de novo.",
        "-- [nome do monstro] = { { length, spread }, ... }  -- spread 0 = beam, > 0 = onda",
        "Gerivia = Gerivia or {}",
        "Gerivia.BotLineMonsters = {",
    ]
    for name in sorted(found):
        shapes = ", ".join("{ %d, %d }" % s for s in sorted(found[name], reverse=True))
        lines.append('\t["%s"] = { %s },' % (name.replace('"', '\\"'), shapes))
    lines.append("}")
    open(OUT, "w", encoding="utf-8").write("\n".join(lines) + "\n")
    print("%d monstros com ataque em linha -> %s" % (len(found), os.path.relpath(OUT, ROOT)))


if __name__ == "__main__":
    sys.exit(main())
