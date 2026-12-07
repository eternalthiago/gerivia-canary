#!/usr/bin/env python3
"""Resumo do teste de carga (carga-real.sh rodar): uma linha por etapa, em Markdown.

Lê <pasta>/etapas.csv (ou o arquivo dado depois da pasta, ex. etapas-cliente.csv do carga-cliente.py), carga.csv (do servidor, a cada 10 s), maquina.csv (docker stats) e servidor.log.
O primeiro minuto de cada etapa (entrada dos personagens) fica fora das médias.
"""
import csv
import re
import sys
from pathlib import Path


def num(v):
    try:
        return float(str(v).strip().rstrip('%').replace('MiB', '').replace('GiB', ''))
    except ValueError:
        return None


def mem_mib(v):
    v = str(v).strip()
    n = num(v)
    if n is None:
        return None
    return n * 1024 if 'GiB' in v else n


def rows(path):
    p = Path(path)
    if not p.exists():
        return []
    with p.open() as f:
        return list(csv.DictReader(f))


def avg(xs):
    xs = [x for x in xs if x is not None]
    return sum(xs) / len(xs) if xs else None


def fmt(x, nd=0):
    return '-' if x is None else (f'{x:.{nd}f}' if nd else str(round(x)))


def main(out, etapas_file=None):
    out = Path(out)
    etapas = rows(etapas_file or out / 'etapas.csv')
    carga = rows(out / 'carga.csv')
    maq = rows(out / 'maquina.csv')
    log = (out / 'servidor.log').read_text(errors='replace') if (out / 'servidor.log').exists() else ''

    print(f'# Teste de carga: {out.name}\n')
    print('Médias depois do 1º minuto de cada etapa. Atraso = quanto um evento do jogo marcado para 250 ms atrasou.\n')
    print('| etapa | online | bots | salas | monstros | atraso médio ms | atraso máx ms | CPU Canary % | RAM Canary MiB | CPU banco % | máquina ociosa % |')
    print('|---|---|---|---|---|---|---|---|---|---|---|')
    for e in etapas:
        ini, fim = int(e['inicio']) + 60, int(e['fim'])
        c = [r for r in carga if r['hora'].isdigit() and ini <= int(r['hora']) <= fim]
        m = [r for r in maq if r['hora'].isdigit() and ini <= int(r['hora']) <= fim]
        print('| {} | {} | {} | {} | {} | {} | {} | {} | {} | {} | {} |'.format(
            e['etapa'],
            fmt(avg([num(r['carga']) for r in c])),
            fmt(avg([num(r['bots']) for r in c])),
            fmt(avg([num(r['salas']) for r in c])),
            fmt(avg([num(r['monstros']) for r in c])),
            fmt(avg([num(r['atraso_medio_ms']) for r in c]), 1),
            fmt(max([num(r['atraso_max_ms']) or 0 for r in c], default=None)),
            fmt(avg([num(r['cpu_canary']) for r in m])),
            fmt(avg([mem_mib(r['mem_canary']) for r in m])),
            fmt(avg([num(r['cpu_db']) for r in m])),
            fmt(avg([num(r['host_ocioso']) for r in m])),
        ))
    last = carga[-1] if carga else {}
    print()
    print(f"Mortes evitadas (o personagem teria morrido): {last.get('mortes_evitadas', '-')}. "
          f"Logins: {last.get('logins', '-')}, falhas: {last.get('falhas', '-')}.")
    vigia = 'sim' if '[Carga] VIGIA' in log else 'não'
    print(f'Vigia do servidor parou a carga: {vigia}.')
    problems = {}
    for pat in [r'\[Carga\] (.*?) (bot não ligou|sem configuração do Assistente|não escolheu|não entrou|sem hunt)', r'(?i)(lua script error|\[error\])']:
        for m in re.finditer(pat, log):
            key = m.group(2) if m.lastindex and m.lastindex >= 2 else m.group(1)
            problems[key] = problems.get(key, 0) + 1
    if problems:
        print('\nAvisos no log:')
        for k, v in sorted(problems.items(), key=lambda kv: -kv[1]):
            print(f'- {k}: {v}')


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else '.', sys.argv[2] if len(sys.argv) > 2 else None)
