#!/usr/bin/env python3
"""Gerivia: jogadores de teste conectando de outra máquina, pelo mesmo caminho do cliente web.

Cada jogador abre wss://<host>/ws/login (lista de personagens) e wss://<host>/ws/game, como o
cliente 15.25 do navegador (nginx -> ponte -> Canary), entra com o personagem "Carga NNNN",
responde ao ping e fica online. O que ele faz no jogo é do kit do servidor
(data/scripts/gerivia_carga/carga_real.lua): ao entrar ele vai para a sala privada e liga o bot.

Uso:
  python3 carga-cliente.py senha                 # cria a senha das contas de teste (só neste PC)
                                                 # e mostra o sha1 para o "criar" do servidor
  python3 carga-cliente.py rodar --url wss://play.gerivia.com --etapas 50,100,200 --segundos 300

A senha fica em ~/.gerivia-carga-senha (permissão 600), nunca no Git. Só a biblioteca padrão do Python 3.8+.
"""
import argparse
import asyncio
import base64
import csv
import hashlib
import os
import secrets
import ssl
import statistics
import struct
import sys
import time
import zlib
from pathlib import Path
from urllib.parse import urlparse

# Chave pública RSA padrão do OpenTibia (a mesma do key.pem do Canary).
RSA_N = int(
    "9B646903B45B07AC956568D87353BD7165139DD7940703B03E6DD079399661B4A837AA60561D7CCB"
    "9452FA0080594909882AB5BCA58A1A1B35F8B1059B72B1212611C6152AD3DBB3CFBEE7ADC142A75D"
    "3D75971509C321C5C24A5BD51FD460F01B4E15BEB0DE1930528A5D3F15C1E3CBF5C401D6777E10AC"
    "AAB33DBE8D5B7FF5", 16)
RSA_E = 65537
VERSION = 1525
OS_OTCLIENT_LINUX = 10  # >= 10: o servidor manda os opcodes do Gerivia (como no navegador)
DELTA = 0x9E3779B9
MASK = 0xFFFFFFFF
SENHA = Path(os.environ.get("CARGA_SENHA_ARQ") or Path.home() / ".gerivia-carga-senha")
MAIL = "carga{:04d}@carga.invalid"
NAME = "Carga {:04d}"


# Criptografia ---------------------------------------------------------------------------------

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


def rsa(block):
    assert len(block) == 128
    return pow(int.from_bytes(block, "big"), RSA_E, RSA_N).to_bytes(128, "big")


def tstr(s):
    b = s.encode("latin-1")
    return struct.pack("<H", len(b)) + b


def rstr(buf, pos):
    n = struct.unpack_from("<H", buf, pos)[0]
    return buf[pos + 2:pos + 2 + n].decode("latin-1", "replace"), pos + 2 + n


class Proto:
    """Moldura do 15.25 (como o OTClient do navegador manda e o Canary responde)."""

    def __init__(self):
        self.key = [secrets.randbits(32) for _ in range(4)]
        self.seq = 0

    @staticmethod
    def pad_body(body):
        pad = 8 - (len(body) % 8) - 1
        return bytes([pad]) + body + b"\x00" * pad

    def game_packet(self, body):
        """Pacote cifrado com número de sequência: [u16 blocos][u32 seq][xtea(pad, corpo)]"""
        enc = xtea_encrypt(self.key, self.pad_body(body))
        data = struct.pack("<I", self.seq) + enc
        self.seq += 1
        return struct.pack("<H", (len(data) - 4) // 8) + data

    def decode(self, payload, sequenced=True):
        """payload = [u32][xtea]; devolve o corpo em claro, ou None se veio comprimido.
        No jogo o u32 é a sequência e o bit alto marca compressão (só pacote grande: não lemos);
        no login o u32 é um adler32 e nunca há compressão."""
        word = struct.unpack_from("<I", payload, 0)[0]
        if sequenced and word & 0x80000000:
            return None
        plain = xtea_decrypt(self.key, payload[4:])
        return plain[1:len(plain) - plain[0]]


# WebSocket mínimo (cliente) -------------------------------------------------------------------

class WS:
    def __init__(self, reader, writer):
        self.r, self.w = reader, writer
        self.buf = bytearray()
        self.bytes_in = 0

    @classmethod
    async def connect(cls, url, path, timeout=15):
        u = urlparse(url)
        tls = u.scheme == "wss"
        port = u.port or (443 if tls else 80)
        ctx = ssl.create_default_context() if tls else None
        r, w = await asyncio.wait_for(asyncio.open_connection(u.hostname, port, ssl=ctx, server_hostname=u.hostname if tls else None), timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        origin = f"{'https' if tls else 'http'}://{u.netloc}"
        req = (f"GET {path} HTTP/1.1\r\nHost: {u.netloc}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
               f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: binary\r\n"
               f"Origin: {origin}\r\nUser-Agent: gerivia-carga\r\n\r\n")
        w.write(req.encode())
        head = await asyncio.wait_for(r.readuntil(b"\r\n\r\n"), timeout)
        status = head.split(b"\r\n", 1)[0].decode("latin-1")
        if " 101 " not in status + " ":
            w.close()
            raise ConnectionError(f"ws {path}: {status.strip()}")
        return cls(r, w)

    def send(self, data):
        mask = os.urandom(4)
        n = len(data)
        head = bytearray([0x82])
        if n < 126:
            head.append(0x80 | n)
        elif n < 65536:
            head.append(0x80 | 126)
            head += struct.pack(">H", n)
        else:
            head.append(0x80 | 127)
            head += struct.pack(">Q", n)
        masked = bytes(b ^ mask[i & 3] for i, b in enumerate(data))
        self.w.write(bytes(head) + mask + masked)

    async def _frame(self):
        h = await self.r.readexactly(2)
        op, n = h[0] & 0x0F, h[1] & 0x7F
        if n == 126:
            n = struct.unpack(">H", await self.r.readexactly(2))[0]
        elif n == 127:
            n = struct.unpack(">Q", await self.r.readexactly(8))[0]
        if h[1] & 0x80:
            m = await self.r.readexactly(4)
            data = bytes(b ^ m[i & 3] for i, b in enumerate(await self.r.readexactly(n)))
        else:
            data = await self.r.readexactly(n)
        return op, data

    async def read(self, n):
        """Lê n bytes do fluxo TCP que a ponte repassa (as mensagens WS podem vir cortadas)."""
        while len(self.buf) < n:
            op, data = await self._frame()
            if op == 0x8:
                raise ConnectionError("ws fechado: " + (data[2:].decode("utf-8", "replace") or "sem motivo"))
            if op == 0x9:  # ping -> pong
                self.w.write(bytes([0x8A, 0x80 | len(data)]) + b"\0\0\0\0" + data)
                continue
            if op in (0x0, 0x2):
                self.buf += data
                self.bytes_in += len(data)
        out = bytes(self.buf[:n])
        del self.buf[:n]
        return out

    async def packet(self):
        """Um pacote moderno: [u16 blocos] -> blocos*8 + 4 bytes."""
        blocks = struct.unpack("<H", await self.read(2))[0]
        return await self.read(blocks * 8 + 4)

    def close(self):
        try:
            self.w.close()
        except Exception:
            pass


# Um jogador -------------------------------------------------------------------------------

class Stats:
    def __init__(self):
        self.online = 0
        self.logins = 0
        self.fails = {}
        self.drops = {}
        self.login_ms = []
        self.bytes_in = 0

    def fail(self, why):
        why = str(why)[:80]
        self.fails[why] = self.fails.get(why, 0) + 1

    def drop(self, why):
        why = str(why)[:80]
        self.drops[why] = self.drops.get(why, 0) + 1


async def login_list(url, email, password):
    """Lista de personagens pelo /ws/login. Devolve (nome do mundo, chave de sessão, personagens)."""
    ws = await WS.connect(url, "/ws/login")
    try:
        p = Proto()
        body = struct.pack("<HHI", OS_OTCLIENT_LINUX, VERSION, VERSION) + b"\x00" * 12 + b"\x00"
        block = b"\x00" + struct.pack("<4I", *p.key) + tstr(email) + tstr(password)
        block += os.urandom(128 - len(block))
        body = b"\x01" + body + rsa(block)
        # 1º pacote do login: tamanho bruto + adler32, sem padding (o Canary ainda não sabe a versão)
        ws.send(struct.pack("<HI", len(body) + 4, zlib.adler32(body) & MASK) + body)
        data = p.decode(await ws.packet(), sequenced=False)
    finally:
        ws.close()
    pos, world, session, chars = 0, None, None, []
    while pos < len(data):
        op = data[pos]
        pos += 1
        if op in (0x0A, 0x0B):  # erro
            msg, pos = rstr(data, pos)
            raise ConnectionError("login: " + msg)
        if op == 0x14:  # mensagem do dia
            _, pos = rstr(data, pos)
        elif op == 0x28:
            session, pos = rstr(data, pos)
        elif op == 0x64:
            nworlds = data[pos]
            pos += 1
            for _ in range(nworlds):
                pos += 1
                world, pos = rstr(data, pos)
                _, pos = rstr(data, pos)
                pos += 3
            n = data[pos]
            pos += 1
            for _ in range(n):
                pos += 1
                c, pos = rstr(data, pos)
                chars.append(c)
            break
        else:
            break
    if not session or not world:
        raise ConnectionError(f"login: resposta inesperada (opcode {data[:1].hex()})")
    return world, session, chars


async def player(url, i, password, stats, stop, keep):
    email, name = MAIL.format(i), NAME.format(i)
    t0 = time.monotonic()
    try:
        world, session, chars = await login_list(url, email, password)
        if name not in chars:
            raise ConnectionError(f"login: {name} não está na conta")
        ws = await WS.connect(url, "/ws/game")
    except Exception as e:  # noqa: BLE001
        stats.fail(e)
        return
    try:
        ws.send(world.encode("latin-1") + b"\n")  # identificação do mundo, como o OTClient
        ch = await asyncio.wait_for(ws.packet(), 15)
        k = ch.find(b"\x1f", 4)
        if k < 0:
            raise ConnectionError("jogo: sem desafio")
        ts, rnd = struct.unpack_from("<IB", ch, k + 1)
        p = Proto()
        head = struct.pack("<HHI", OS_OTCLIENT_LINUX, VERSION, VERSION) + tstr(str(VERSION)) + tstr("") + b"\x00"
        block = b"\x00" + struct.pack("<4I", *p.key) + b"\x00" + tstr(session) + tstr(name) + struct.pack("<IB", ts, rnd)
        block += b"\x00" * (128 - len(block))
        body = p.pad_body(b"\x0A" + head + rsa(block))
        data = struct.pack("<I", p.seq) + body
        p.seq += 1
        ws.send(struct.pack("<H", (len(data) - 4) // 8) + data)
        first = p.decode(await asyncio.wait_for(ws.packet(), 30))
        first = first or b""
        if first[:1] == b"\x14":
            raise ConnectionError("jogo: " + rstr(first, 1)[0])
        if first[:1] == b"\x16":
            raise ConnectionError("jogo: fila de espera")
    except Exception as e:  # noqa: BLE001
        stats.fail(e)
        ws.close()
        return
    stats.logins += 1
    stats.login_ms.append((time.monotonic() - t0) * 1000)
    stats.online += 1

    async def pinger():
        try:
            while True:
                await asyncio.sleep(5)
                ws.send(p.game_packet(b"\x1e"))  # pong (0x1E): sem ele o Canary derruba em 60 s
        except Exception:  # noqa: BLE001
            pass

    ping = asyncio.ensure_future(pinger())
    why = None
    try:
        while not stop.is_set():
            rd = asyncio.ensure_future(ws.packet())
            st = asyncio.ensure_future(stop.wait())
            done, _ = await asyncio.wait({rd, st}, return_when=asyncio.FIRST_COMPLETED)
            if st in done:
                rd.cancel()
                break
            st.cancel()
            rd.result()
            stats.bytes_in += ws.bytes_in
            ws.bytes_in = 0
    except Exception as e:  # noqa: BLE001
        why = e if str(e) else type(e).__name__
    finally:
        ping.cancel()
        stats.online -= 1
        if why is not None:
            stats.drop(why)
        else:
            try:
                ws.send(p.game_packet(b"\x14"))  # logout
                await ws.w.drain()
            except Exception:  # noqa: BLE001
                pass
        ws.close()
    if why is not None and keep and not stop.is_set():
        await asyncio.sleep(5 + secrets.randbelow(10))  # o cliente web reconecta sozinho
        await player(url, i, password, stats, stop, keep)


# Rodar ------------------------------------------------------------------------------------

def read_password():
    if not SENHA.exists():
        sys.exit(f"sem senha: rode '{sys.argv[0]} senha' antes")
    return SENHA.read_text().strip()


def cmd_senha(args):
    if SENHA.exists() and not args.nova:
        pw = SENHA.read_text().strip()
    else:
        pw = secrets.token_urlsafe(24)
        SENHA.write_text(pw + "\n")
        os.chmod(SENHA, 0o600)
    # só o sha1 sai daqui (é o que o servidor guarda); a senha fica no arquivo
    print(hashlib.sha1(pw.encode()).hexdigest())


async def cmd_rodar(args):
    password = read_password()
    stats, stop = Stats(), asyncio.Event()
    tasks = []
    nxt = args.inicio
    out = Path(args.saida or time.strftime("carga-cliente-%Y%m%dT%H%M%S"))
    out.mkdir(parents=True, exist_ok=True)
    f = open(out / "clientes.csv", "w", newline="")
    wr = csv.writer(f)
    wr.writerow(["hora", "meta", "online", "logins", "falhas", "quedas", "login_ms_mediana", "login_ms_max", "kbit_s"])
    etapas = []

    async def reporter(meta_ref):
        last_bytes, last_t = 0, time.monotonic()
        while True:
            await asyncio.sleep(10)
            now = time.monotonic()
            kbit = (stats.bytes_in - last_bytes) * 8 / 1000 / (now - last_t)
            last_bytes, last_t = stats.bytes_in, now
            lm = stats.login_ms[-200:]
            med = statistics.median(lm) if lm else 0
            mx = max(lm) if lm else 0
            nf, nd = sum(stats.fails.values()), sum(stats.drops.values())
            wr.writerow([int(time.time()), meta_ref[0], stats.online, stats.logins, nf, nd, round(med), round(mx), round(kbit)])
            f.flush()
            print(f"  {time.strftime('%H:%M:%S')} meta={meta_ref[0]} online={stats.online} logins={stats.logins} "
                  f"falhas={nf} quedas={nd} login_ms={med:.0f}/{mx:.0f} {kbit / 1000:.1f} Mbit/s", flush=True)

    meta = [0]
    rep = asyncio.ensure_future(reporter(meta))
    try:
        for n in [int(x) for x in args.etapas.split(",")]:
            meta[0] = n
            ini = int(time.time())
            print(f"== {time.strftime('%H:%M:%S')} etapa {n} jogadores, {args.segundos} s", flush=True)
            while len(tasks) < n:
                tasks.append(asyncio.ensure_future(player(args.url, nxt, password, stats, stop, args.reconectar)))
                nxt += 1
                await asyncio.sleep(args.intervalo)
            await asyncio.sleep(max(0, ini + args.segundos - time.time()))
            etapas.append((n, ini, int(time.time())))
            if args.parar_se_falhar and sum(stats.fails.values()) + sum(stats.drops.values()) > n * args.parar_se_falhar:
                print("muitas falhas/quedas: parando", flush=True)
                break
    except (KeyboardInterrupt, asyncio.CancelledError):
        print("interrompido", flush=True)
    finally:
        stop.set()
        await asyncio.sleep(3)
        for t in tasks:
            t.cancel()
        rep.cancel()
        f.close()
    with open(out / "etapas-cliente.csv", "w") as g:
        g.write("etapa,inicio,fim\n")
        for e in etapas:
            g.write("%d,%d,%d\n" % e)
    with open(out / "RESUMO-CLIENTE.md", "w") as g:
        lm = stats.login_ms
        g.write(f"# Clientes: {out.name}\n\n")
        g.write(f"- Logins: {stats.logins}; tempo de login mediana {statistics.median(lm) if lm else 0:.0f} ms, "
                f"p95 {sorted(lm)[int(len(lm) * 0.95)] if lm else 0:.0f} ms, máx {max(lm) if lm else 0:.0f} ms\n")
        g.write(f"- Recebido: {stats.bytes_in / 1e6:.1f} MB\n")
        for title, d in (("Falhas de login", stats.fails), ("Quedas", stats.drops)):
            g.write(f"\n## {title}: {sum(d.values())}\n")
            for k, v in sorted(d.items(), key=lambda kv: -kv[1]):
                g.write(f"- {k}: {v}\n")
    print((out / "RESUMO-CLIENTE.md").read_text())


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("senha", help="cria/mostra a senha das contas de teste (mostra só o sha1)")
    s.add_argument("--nova", action="store_true", help="troca a senha")
    r = sub.add_parser("rodar", help="sobe os jogadores em etapas")
    r.add_argument("--url", required=True, help="ex.: wss://play.gerivia.com (ou ws://localhost:8080 no teste local)")
    r.add_argument("--etapas", default="50,100,200,300,400,500")
    r.add_argument("--segundos", type=int, default=300, help="duração de cada etapa")
    r.add_argument("--intervalo", type=float, default=0.5, help="segundos entre um jogador e o próximo")
    r.add_argument("--inicio", type=int, default=1, help="primeiro número de personagem (Carga NNNN)")
    r.add_argument("--reconectar", action="store_true", help="quem cair volta em 5-15 s, como o cliente web")
    r.add_argument("--parar-se-falhar", type=float, default=0.2, help="para se falhas+quedas passarem desta fração da etapa")
    r.add_argument("--saida", help="pasta do resultado")
    args = ap.parse_args()
    if args.cmd == "senha":
        cmd_senha(args)
    else:
        try:
            asyncio.run(cmd_rodar(args))
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
