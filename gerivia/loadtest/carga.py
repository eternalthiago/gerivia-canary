#!/usr/bin/env python3
"""Gerivia: teste de carga com jogadores simulados (protocolo 8.60 do Canary).

NUNCA rode contra a produção. Use a cópia local do docker-compose.carga.yml.

Cada jogador simulado é uma conexão TCP de verdade na porta do cliente 8.60 (7175 no container, 17175 no PC): faz o login
com conta e senha, fica conectado, responde o ping e descarta o que o servidor manda. O que ele
faz no jogo fica por conta do bot oficial do Gerivia, ligado pelo carga.lua (só existe no teste).

Uso:
  python3 carga.py contas --quantidade 600 > contas.sql   # SQL das contas "Carga NNNN"
  python3 carga.py rodar --etapas 50,100,200,300,400,500 --segundos 180
  (rodar também lê docker stats e o log do servidor e grava carga-resultado.csv e .md)

Só usa a biblioteca padrão do Python 3.8+ e o comando docker.
"""
import argparse
import asyncio
import hashlib
import os
import random
import re
import statistics
import struct
import subprocess
import sys
import time
import zlib

# Chave pública RSA padrão do OpenTibia (a mesma do key.pem do Canary).
RSA_N = int(
    "9B646903B45B07AC956568D87353BD7165139DD7940703B03E6DD079399661B4A837AA60561D7CCB"
    "9452FA0080594909882AB5BCA58A1A1B35F8B1059B72B1212611C6152AD3DBB3CFBEE7ADC142A75D"
    "3D75971509C321C5C24A5BD51FD460F01B4E15BEB0DE1930528A5D3F15C1E3CBF5C401D6777E10AC"
    "AAB33DBE8D5B7FF5", 16)
RSA_E = 65537
PASSWORD = "carga123"
DELTA = 0x9E3779B9
MASK = 0xFFFFFFFF


def adler32(data):
    return zlib.adler32(data) & MASK


def xtea_encrypt(key, data):
    out = bytearray()
    for i in range(0, len(data), 8):
        v0, v1 = struct.unpack_from("<II", data, i)
        s = 0
        for _ in range(32):
            v0 = (v0 + ((((v1 << 4) ^ (v1 >> 5)) + v1) ^ (s + key[s & 3]))) & MASK
            s = (s + DELTA) & MASK
            v1 = (v1 + ((((v0 << 4) ^ (v0 >> 5)) + v0) ^ (s + key[(s >> 11) & 3]))) & MASK
        out += struct.pack("<II", v0, v1)
    return bytes(out)


def xtea_decrypt(key, data):
    out = bytearray()
    for i in range(0, len(data) - len(data) % 8, 8):
        v0, v1 = struct.unpack_from("<II", data, i)
        s = (DELTA * 32) & MASK
        for _ in range(32):
            v1 = (v1 - ((((v0 << 4) ^ (v0 >> 5)) + v0) ^ (s + key[(s >> 11) & 3]))) & MASK
            s = (s - DELTA) & MASK
            v0 = (v0 - ((((v1 << 4) ^ (v1 >> 5)) + v1) ^ (s + key[s & 3]))) & MASK
        out += struct.pack("<II", v0, v1)
    return bytes(out)


def tstr(s):
    b = s.encode("latin-1")
    return struct.pack("<H", len(b)) + b


def frame(body):
    """[u16 tamanho (checksum + corpo)][u32 adler32][corpo]"""
    return struct.pack("<HI", len(body) + 4, adler32(body)) + body


def encrypted(key, payload):
    inner = struct.pack("<H", len(payload)) + payload
    inner += b"\x00" * ((8 - len(inner) % 8) % 8)
    return frame(xtea_encrypt(key, inner))


def login_packet(account, character, password, ts, rnd, key):
    block = b"\x00" + struct.pack("<4I", *key) + b"\x00"  # 0 do RSA, chave XTEA, flag de GM
    block += tstr(account) + tstr(character) + tstr(password)
    block += struct.pack("<IB", ts, rnd)
    block += os.urandom(128 - len(block))
    m = int.from_bytes(block, "big")
    rsa = pow(m, RSA_E, RSA_N).to_bytes(128, "big")
    body = b"\x0A" + struct.pack("<HH", 2, 860) + rsa  # protocolo de jogo, SO (Windows), versão 8.60
    return frame(body)


class Stats:
    def __init__(self):
        self.online = 0
        self.failed = 0
        self.dropped = 0
        self.bytes_in = 0
        self.errors = {}
        self.retries = 0

    def error(self, msg):
        self.errors[msg] = self.errors.get(msg, 0) + 1


async def read_frame(reader):
    head = await reader.readexactly(2)
    (size,) = struct.unpack("<H", head)
    return await reader.readexactly(size)


async def bot(host, port, n, stats, stop, tentativas=6):
    """Com um IP só, o Ban::acceptConnection do Canary fecha a conexão quando duas chegam a menos de
    500 ms uma da outra (e bloqueia 3 s). Jogadores reais vêm de IPs diferentes, então tentamos de novo."""
    for i in range(tentativas):
        ok = await bot_once(host, port, n, stats, stop, last=(i == tentativas - 1))
        if ok or stop.is_set():
            return
        stats.retries += 1
        await asyncio.sleep(4 + random.random() * 4)  # o bloqueio dura 3 s


_pacer = {"lock": None, "last": 0.0, "gap": 0.75}


async def paced_connect(host, port):
    """Todas as conexões (inclusive re-tentativas) passam por aqui, com um intervalo mínimo entre elas,
    para não disparar o bloqueio por IP do Canary (6ª conexão a menos de 500 ms da anterior)."""
    if _pacer["lock"] is None:
        _pacer["lock"] = asyncio.Lock()
    async with _pacer["lock"]:
        wait = _pacer["last"] + _pacer["gap"] - time.monotonic()
        if wait > 0:
            await asyncio.sleep(wait)
        _pacer["last"] = time.monotonic()
        return await asyncio.wait_for(asyncio.open_connection(host, port), 10)


async def bot_once(host, port, n, stats, stop, last=True):
    name = "Carga %04d" % n
    account = "carga%04d" % n
    key = [random.getrandbits(32) for _ in range(4)]
    try:
        reader, writer = await paced_connect(host, port)
    except Exception as e:  # noqa: BLE001
        if last:
            stats.failed += 1
            stats.error("conexão: %s" % type(e).__name__)
        return False
    logged = False
    try:
        data = await asyncio.wait_for(read_frame(reader), 10)
        # desafio: [adler32][u16 tamanho interno][0x1F][u32 hora][u8 aleatório]
        p = data[4:]
        idx = p.find(b"\x1f")
        if idx < 0 or len(p) < idx + 6:
            raise RuntimeError("desafio inesperado")
        ts, rnd = struct.unpack_from("<IB", p, idx + 1)
        writer.write(login_packet(account, name, PASSWORD, ts, rnd, key))
        await writer.drain()
        first = await asyncio.wait_for(read_frame(reader), 15)
        plain = xtea_decrypt(key, first[4:])
        opcode = plain[2] if len(plain) > 2 else None
        if opcode == 0x14:  # mensagem de erro e desconexão
            (ln,) = struct.unpack_from("<H", plain, 3)
            raise RuntimeError("recusado: " + plain[5:5 + ln].decode("latin-1", "replace"))
        if opcode == 0x16:  # fila de espera
            raise RuntimeError("fila de espera")
        logged = True
        stats.online += 1
        stats.bytes_in += len(first)
        last_pong = 0.0
        while not stop.is_set():
            try:
                data = await asyncio.wait_for(read_frame(reader), 2)
                stats.bytes_in += len(data) + 2
            except asyncio.TimeoutError:
                pass
            now = time.monotonic()
            if now - last_pong > 10:
                writer.write(encrypted(key, b"\x1E"))  # pong: mantém a conexão viva
                await writer.drain()
                last_pong = now
    except asyncio.IncompleteReadError:
        if logged:
            stats.error("servidor fechou a conexão")
            stats.dropped += 1
        elif last:
            stats.error("servidor fechou a conexão no login")
            stats.failed += 1
    except Exception as e:  # noqa: BLE001
        if logged:
            stats.error(str(e)[:80] or type(e).__name__)
            stats.dropped += 1
        elif last:
            stats.error(str(e)[:80] or type(e).__name__)
            stats.failed += 1
    finally:
        if logged:
            stats.online -= 1
        try:
            writer.write(encrypted(key, b"\x14"))  # logout
            writer.close()
        except Exception:  # noqa: BLE001
            pass
    return logged


# Contas ----------------------------------------------------------------------------------------

def exp_for_level(level):
    l = level - 1
    return (50 * l ** 3 - 150 * l ** 2 + 400 * l) // 3


def accounts_sql(count, level=100):
    pw = hashlib.sha1(PASSWORD.encode()).hexdigest()
    hp = 185 + 15 * (level - 8)
    mana = 40 + 5 * (level - 8)
    cap = 470 + 25 * (level - 8)
    out = ["-- Contas do teste de carga (senha %s). Só para a cópia local." % PASSWORD]
    out.append("DELETE FROM players WHERE name LIKE 'Carga %';")
    out.append("DELETE FROM accounts WHERE name LIKE 'carga%';")
    for i in range(1, count + 1):
        out.append("INSERT INTO accounts (name, password, email, creation) VALUES ('carga%04d', '%s', 'carga%04d@teste.local', UNIX_TIMESTAMP() - 30 * 86400);" % (i, pw, i))
        out.append(
            "INSERT INTO players (name, group_id, account_id, level, vocation, health, healthmax, experience, lookbody, lookfeet, lookhead, looklegs, looktype, mana, manamax, town_id, conditions, cap, sex, skill_sword, skill_shielding) "
            "VALUES ('Carga %04d', 1, LAST_INSERT_ID(), %d, 4, %d, %d, %d, 106, 95, 78, 116, 128, %d, %d, 8, '', %d, 1, 60, 50);" % (i, level, hp, hp, exp_for_level(level), mana, mana, cap)
        )
    return "\n".join(out) + "\n"


# Medição ---------------------------------------------------------------------------------------

def docker(*args, check=False):
    return subprocess.run(["docker", *args], capture_output=True, text=True, check=check)


def sample_stats(container):
    r = docker("stats", "--no-stream", "--format", "{{.CPUPerc}};{{.MemUsage}}", container)
    m = re.match(r"([\d.]+)%;([\d.]+)(\w+)", r.stdout.strip())
    if not m:
        return None
    mem = float(m.group(2)) * {"KiB": 1 / 1024, "MiB": 1, "GiB": 1024, "kB": 1 / 1000, "MB": 1, "GB": 1000}.get(m.group(3), 1)
    return float(m.group(1)), mem


def server_reports(container, since):
    r = docker("logs", "--since", since, container)
    rows = []
    for line in (r.stdout + r.stderr).splitlines():
        m = re.search(r"\[Carga\] jogadores=(\d+) bots=(\d+) monstros=(\d+) atraso_medio_ms=(\d+) atraso_max_ms=(\d+)", line)
        if m:
            rows.append(tuple(int(x) for x in m.groups()))
    return rows


async def run(args):
    stats = Stats()
    stop = asyncio.Event()
    tasks = []
    stages = [int(x) for x in args.etapas.split(",")]
    results = []
    started = 0
    print("etapa | conectados | falhas | quedas | CPU média | CPU máx | RAM MiB | atraso médio | atraso máx | jogadores no servidor")
    for target in stages:
        _pacer["gap"] = args.intervalo
        while started < target:
            started += 1
            tasks.append(asyncio.create_task(bot(args.host, args.porta, started, stats, stop)))
            await asyncio.sleep(args.intervalo)
        # espera os logins (e re-tentativas) da etapa terminarem antes de medir
        t_wait = time.monotonic() + 60
        while stats.online + stats.failed < started and time.monotonic() < t_wait:
            await asyncio.sleep(1)
        # mede só depois dos logins da etapa (Z: o docker leria a hora como local)
        since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        t_end = time.monotonic() + args.segundos
        cpu, mem = [], []
        while time.monotonic() < t_end:
            s = await asyncio.get_running_loop().run_in_executor(None, sample_stats, args.container)
            if s:
                cpu.append(s[0])
                mem.append(s[1])
            await asyncio.sleep(5)
        reps = server_reports(args.container, since)[1:]  # ignora o 1º relatório (ainda pega o fim dos logins)
        lag_avg = statistics.mean(r[3] for r in reps) if reps else -1
        lag_max = max((r[4] for r in reps), default=-1)
        players = reps[-1][0] if reps else -1
        row = {
            "etapa": target, "conectados": stats.online, "falhas": stats.failed, "quedas": stats.dropped,
            "cpu_media": round(statistics.mean(cpu), 1) if cpu else -1, "cpu_max": round(max(cpu), 1) if cpu else -1,
            "ram_mib": round(max(mem)) if mem else -1, "atraso_medio_ms": round(lag_avg, 1), "atraso_max_ms": lag_max,
            "jogadores_servidor": players, "relogins": stats.retries, "bots_servidor": reps[-1][1] if reps else -1, "monstros": reps[-1][2] if reps else -1,
        }
        results.append(row)
        print("{etapa:5} | {conectados:10} | {falhas:6} | {quedas:6} | {cpu_media:8}% | {cpu_max:6}% | {ram_mib:7} | {atraso_medio_ms:10} ms | {atraso_max_ms:8} ms | {jogadores_servidor} (relogins {relogins})".format(**row), flush=True)
        if stats.errors:
            print("   erros: %s" % stats.errors, flush=True)
        if row["atraso_medio_ms"] > args.limite_atraso or (row["cpu_media"] >= 0 and row["cpu_media"] > args.limite_cpu):
            print("   limite atingido (atraso médio > %d ms ou CPU > %d%%); parando a subida." % (args.limite_atraso, args.limite_cpu), flush=True)
            break
    stop.set()
    await asyncio.gather(*tasks, return_exceptions=True)
    with open(args.saida + ".csv", "w") as f:
        keys = list(results[0].keys()) if results else []
        f.write(",".join(keys) + "\n")
        for r in results:
            f.write(",".join(str(r[k]) for k in keys) + "\n")
    with open(args.saida + ".md", "w") as f:
        f.write("# Teste de carga do Gerivia (%s)\n\n" % time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()))
        f.write("Limites: atraso médio > %d ms ou CPU > %d%% (2 CPUs = 200%%). %d s por etapa.\n\n" % (args.limite_atraso, args.limite_cpu, args.segundos))
        f.write("| etapa | conectados | falhas | quedas | CPU média | CPU máx | RAM MiB | atraso médio ms | atraso máx ms | jogadores no servidor | bots | monstros | relogins |\n")
        f.write("|---|---|---|---|---|---|---|---|---|---|---|---|---|\n")
        for r in results:
            f.write("| {etapa} | {conectados} | {falhas} | {quedas} | {cpu_media}% | {cpu_max}% | {ram_mib} | {atraso_medio_ms} | {atraso_max_ms} | {jogadores_servidor} | {bots_servidor} | {monstros} | {relogins} |\n".format(**r))
        if stats.errors:
            f.write("\nErros dos clientes: %s\n" % stats.errors)
    print("Resultado salvo em %s.csv e %s.md" % (args.saida, args.saida))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("contas")
    c.add_argument("--quantidade", type=int, default=600)
    c.add_argument("--nivel", type=int, default=100)
    r = sub.add_parser("rodar")
    r.add_argument("--host", default="127.0.0.1")
    r.add_argument("--porta", type=int, default=17175)
    r.add_argument("--container", default="gerivia-carga-server-1")
    r.add_argument("--etapas", default="50,100,200,300,400,500")
    r.add_argument("--segundos", type=int, default=180, help="tempo em cada etapa")
    r.add_argument("--intervalo", type=float, default=0.75, help="segundos mínimos entre conexões (o Canary bloqueia o IP por 3 s se a 6ª conexão seguida chega a menos de 0,5 s da anterior)")
    r.add_argument("--limite-atraso", type=int, default=100)
    r.add_argument("--limite-cpu", type=int, default=190, help="%% de CPU do container (2 CPUs = 200%%)")
    r.add_argument("--saida", default="carga-resultado")
    a = ap.parse_args()
    if a.cmd == "contas":
        sys.stdout.write(accounts_sql(a.quantidade, a.nivel))
    else:
        asyncio.run(run(a))


if __name__ == "__main__":
    main()
