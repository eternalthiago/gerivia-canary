#!/usr/bin/env python3
"""Gerivia: alertas no Telegram para problemas na VM. Roda a cada minuto (gerivia-alertas.timer).

Confere e avisa no Telegram da equipe (o mesmo bot do site: TELEGRAM_BOT_TOKEN e TELEGRAM_CHAT_ID do
site.env):
  - container do jogo, banco, site ou ponte parado, ou reiniciado sozinho (contador de restart do Docker);
  - o vigia reiniciou o jogo travado, ou a ponte WebSocket parou de responder (vigia.log);
  - jogo lento: o Canary avisa "Dispatcher sustained player-visible backlog" em estado emergency;
  - muitos erros no log do Canary;
  - site ou cliente web sem responder (HTTP), certificado HTTPS perto de vencer;
  - disco ou memória quase cheios, backup do banco atrasado, serviço gerivia-* com falha;
  - publicação que não subiu (voltou sozinha) ou falhou; a VM reiniciou.

Cada problema avisa uma vez, repete a cada `repetir_min` enquanto durar e manda "resolvido" quando some.
Durante uma publicação (deploy.lock) não confere containers, HTTP nem lentidão: quem cuida é o gerivia-deploy.
Nenhum dado de jogador vai para o Telegram: só nomes de containers, números e horários.
A cada rodada grava também um resumo em vm_status, no banco do site (ferramenta vm_estado do MCP), com
as últimas linhas de aviso/erro do log do jogo (30 min).

  alertas.py            uma rodada (o timer)
  alertas.py --simular  uma rodada sem mandar nada nem gravar o estado (mostra o que mandaria)
  alertas.py --simular --painel  idem, e mostra o resumo que vai para o MCP do site (vm_status)
  alertas.py --teste    manda uma mensagem de teste

Configuração opcional: /data/gerivia/alertas.json (as chaves de PADRAO). Desligar: crie /data/gerivia/alertas.off.
Só biblioteca padrão (Python 3.9+), como o gerivia-deploy.
"""
import fcntl
import glob
import json
import os
import re
import shutil
import socket
import ssl
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from datetime import datetime, timezone

PADRAO = {
    "env_telegram": "/data/gerivia/site.env",
    "estado": "/var/lib/gerivia-alertas/estado.json",
    "desligar": "/data/gerivia/alertas.off",
    "trava_deploy": "/data/gerivia/deploy/deploy.lock",
    "containers": ["gerivia-canary", "gerivia-db", "gerivia-site", "gerivia-ponte-login", "gerivia-ponte-game"],
    "jogo": "gerivia-canary",
    "urls": ["https://gerivia.com/", "https://play.gerivia.com/play/"],
    "certificados": ["gerivia.com", "play.gerivia.com"],
    "certificado_dias": 14,
    "discos": ["/", "/data"],
    "disco_pct": 85,
    "memoria_livre_pct": 8,
    "backups": "/data/gerivia/backups",
    "backup_horas": 26,
    "releases": "/data/gerivia/releases",
    "vigia_log": "/var/lib/gerivia-vigia/vigia.log",
    "servicos": ["gerivia-backup", "gerivia-deploy", "gerivia-vigia", "gerivia-limpeza"],
    "erros_por_min": 30,
    "repetir_min": 30,
    "max_mensagens": 8,
    "deploy_config": "/data/gerivia/deploy/config.json",  # seção "db": como falar com o banco do site
}


class Problema:
    """Um problema visto nesta rodada.

    chave: identifica o problema entre rodadas. depois: quantas rodadas seguidas até avisar (evita alarme
    por um minuto ruim). evento: acontece uma vez (publicação que falhou, reinício): avisa e não manda
    "resolvido". repetir_min: de quanto em quanto tempo lembra enquanto durar (0 = nunca).
    """

    def __init__(self, chave, titulo, detalhe="", depois=1, evento=False, repetir_min=None):
        self.chave, self.titulo, self.detalhe = chave, titulo, detalhe
        self.depois, self.evento, self.repetir_min = depois, evento, repetir_min


# Estado e mensagens ---------------------------------------------------------------------------

def decidir(problemas, estado, agora, repetir_min=30):
    """Compara os problemas desta rodada com o estado. Devolve (mensagens, estado novo)."""
    ativos = dict(estado.get("ativos") or {})
    msgs, vistos = [], set()
    for p in problemas:
        vistos.add(p.chave)
        a = ativos.get(p.chave) or {"desde": agora, "vezes": 0, "avisado": None, "titulo": p.titulo}
        a["vezes"] += 1
        a["titulo"] = p.titulo
        repetir = (repetir_min if p.repetir_min is None else p.repetir_min) * 60
        if a["vezes"] >= p.depois:
            if a["avisado"] is None:
                msgs.append("🔴 Gerivia: " + p.titulo + ("\n" + p.detalhe if p.detalhe else ""))
                a["avisado"] = agora
            elif repetir and not p.evento and agora - a["avisado"] >= repetir:
                dur = int((agora - a["desde"]) / 60)
                msgs.append(f"🟠 Gerivia: continua há {dur} min: " + p.titulo + ("\n" + p.detalhe if p.detalhe else ""))
                a["avisado"] = agora
        a["evento"] = p.evento
        ativos[p.chave] = a
    for chave in list(ativos):
        if chave in vistos:
            continue
        a = ativos.pop(chave)
        if a.get("avisado") is not None and not a.get("evento"):
            dur = max(1, int((agora - a["desde"]) / 60))
            msgs.append(f"✅ Gerivia: resolvido ({dur} min): " + a["titulo"])
    novo = dict(estado)
    novo["ativos"] = ativos
    return msgs, novo


def juntar(msgs, maximo):
    """Muitas mensagens numa rodada (ex.: a VM voltou) viram poucas."""
    if len(msgs) <= maximo:
        return msgs
    return msgs[: maximo - 1] + [f"Gerivia: mais {len(msgs) - maximo + 1} avisos:\n" + "\n".join(m.split("\n")[0] for m in msgs[maximo - 1:])]


# Leitores (puros: recebem o texto, devolvem números) -----------------------------------------

def ler_env(texto):
    out = {}
    for linha in texto.splitlines():
        linha = linha.strip()
        if not linha or linha.startswith("#") or "=" not in linha:
            continue
        k, v = linha.split("=", 1)
        out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def contar_log(texto):
    """(avisos de lentidão em estado emergency, linhas de erro) num pedaço do log do Canary."""
    lento = sum(1 for l in texto.splitlines() if "Dispatcher sustained player-visible backlog" in l and "state=emergency" in l)
    erros = sum(1 for l in texto.splitlines() if "[error]" in l or "[critical]" in l)
    return lento, erros


def maior_atraso_ms(texto):
    """Maior controlLatency (µs) dos avisos de lentidão, em ms."""
    vals = [int(m) for m in re.findall(r"controlLatency=(\d+) us", texto)]
    return max(vals) // 1000 if vals else 0


def linhas_vigia(texto):
    """Eventos do vigia.log que viram aviso: reinício do jogo e ponte sem resposta."""
    out = []
    for l in texto.splitlines():
        if "reiniciando" in l:
            out.append(("vigia-reinicio", "O vigia reiniciou o jogo (travado por 3 min)", l[:19]))
        elif "ponte" in l and "sem resposta" in l:
            out.append(("vigia-ponte", "Ponte do cliente web sem resposta", l[:19]))
        elif "não existe" in l:
            out.append(("vigia-container", "Container do jogo não existe", l[:19]))
    return out


# Conferências (cada uma devolve uma lista de Problema) --------------------------------------

def sh(args, timeout=20):
    try:
        p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
        return p.returncode, p.stdout.decode("utf-8", "replace")
    except (OSError, subprocess.TimeoutExpired) as e:
        return 1, str(e)


def publicando(cfg):
    trava = cfg["trava_deploy"]
    if not os.path.exists(trava):
        return False
    try:
        with open(trava) as f:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
            fcntl.flock(f, fcntl.LOCK_UN)
        return False
    except OSError:
        return True


def conf_containers(cfg, estado):
    out, reinicios = [], dict(estado.get("reinicios") or {})
    for nome in cfg["containers"]:
        rc, txt = sh(["docker", "inspect", "-f", "{{.State.Status}} {{.RestartCount}} {{.Id}}", nome])
        if rc != 0:
            out.append(Problema("container:" + nome, f"{nome} não existe", depois=2))
            continue
        partes = txt.split()
        situacao, n, cid = partes[0], int(partes[1]) if len(partes) > 1 else 0, partes[2][:12] if len(partes) > 2 else ""
        if situacao != "running":
            out.append(Problema("container:" + nome, f"{nome} parado ({situacao})", depois=2))
        antes = reinicios.get(nome)
        # mesmo container (o deploy cria outro e zera a conta) com mais reinícios: o Docker reiniciou sozinho
        if antes and antes.get("id") == cid and n > antes.get("n", 0):
            out.append(Problema(f"reinicio:{nome}:{n}", f"{nome} caiu e o Docker reiniciou sozinho ({n}ª vez)",
                                f"veja: docker logs --tail 200 {nome}", evento=True))
        reinicios[nome] = {"id": cid, "n": n}
    estado["reinicios"] = reinicios
    return out


def guardar_linhas(estado, txt, agora, maximo=60, idade=1800):
    """Últimas linhas de aviso/erro do jogo (30 min) para o MCP do site ver sem SSH."""
    linhas = [x for x in (estado.get("log") or []) if agora - x[0] <= idade]
    vistas = {x[1] for x in linhas}
    for l in txt.splitlines():
        if ("[warning]" in l or "[error]" in l or "[critical]" in l) and l[:300] not in vistas:
            linhas.append([int(agora), l[:300]])
            vistas.add(l[:300])
    estado["log"] = linhas[-maximo:]


def conf_log_jogo(cfg, estado=None, agora=0):
    rc, txt = sh(["docker", "logs", "--since", "70s", cfg["jogo"]])
    if rc != 0:
        return []
    if estado is not None:
        guardar_linhas(estado, txt, agora)
    out = []
    lento, erros = contar_log(txt)
    if lento:
        out.append(Problema("lento", "Jogo lento (atraso de eventos)",
                            f"pior atraso no último minuto: {maior_atraso_ms(txt)} ms", depois=2))
    if erros >= cfg["erros_por_min"]:
        out.append(Problema("erros", f"Muitos erros no log do jogo ({erros} no último minuto)",
                            f"veja: docker logs --since 5m {cfg['jogo']} | grep error", depois=2))
    return out


def conf_http(cfg):
    out = []
    for url in cfg["urls"]:
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "gerivia-alertas"})
            with urllib.request.urlopen(req, timeout=15) as r:
                code = r.status
        except urllib.error.HTTPError as e:
            code = e.code
        except Exception as e:  # noqa: BLE001 (timeout, DNS, TLS)
            code = type(e).__name__
        if code != 200:
            out.append(Problema("http:" + url, f"{url} não responde ({code})", depois=2))
    return out


def dias_certificado(host, agora=None):
    ctx = ssl.create_default_context()
    with socket.create_connection((host, 443), timeout=10) as s:
        with ctx.wrap_socket(s, server_hostname=host) as t:
            fim = ssl.cert_time_to_seconds(t.getpeercert()["notAfter"])
    return (fim - (agora or time.time())) / 86400


def conf_certificados(cfg):
    out = []
    for host in cfg["certificados"]:
        try:
            dias = dias_certificado(host)
        except Exception as e:  # noqa: BLE001
            out.append(Problema("cert:" + host, f"Certificado de {host} não confere ({type(e).__name__})", depois=3))
            continue
        if dias < cfg["certificado_dias"]:
            out.append(Problema("cert:" + host, f"Certificado HTTPS de {host} vence em {dias:.0f} dias",
                                "a renovação automática (certbot) não rodou?", repetir_min=1440))
    return out


def conf_maquina(cfg):
    out = []
    for d in cfg["discos"]:
        try:
            u = shutil.disk_usage(d)
        except OSError:
            continue
        pct = u.used * 100 / u.total
        if pct >= cfg["disco_pct"]:
            out.append(Problema("disco:" + d, f"Disco {d} com {pct:.0f}% usado", f"livre: {u.free // 2**30} GB",
                                repetir_min=360))
    try:
        mem = ler_env(open("/proc/meminfo").read().replace(":", "="))
        total = int(mem["MemTotal"].split()[0])
        livre = int(mem["MemAvailable"].split()[0])
        if livre * 100 / total < cfg["memoria_livre_pct"]:
            out.append(Problema("memoria", f"Memória quase cheia ({livre * 100 // total}% livre)", depois=3))
    except (OSError, KeyError, ValueError):
        pass
    return out


def conf_backup(cfg, agora):
    arquivos = glob.glob(os.path.join(cfg["backups"], "*.sql.gz"))
    if not arquivos:
        return [Problema("backup", "Nenhum backup do banco encontrado", cfg["backups"], repetir_min=720)]
    horas = (agora - max(os.path.getmtime(a) for a in arquivos)) / 3600
    if horas > cfg["backup_horas"]:
        return [Problema("backup", f"Último backup do banco tem {horas:.0f} h", "o gerivia-backup.timer rodou?",
                         repetir_min=720)]
    return []


def conf_servicos(cfg):
    out = []
    for s in cfg["servicos"]:
        rc, txt = sh(["systemctl", "is-failed", s + ".service"])
        if txt.strip() == "failed":
            out.append(Problema("servico:" + s, f"Serviço {s} falhou", f"veja: journalctl -u {s} -n 50", repetir_min=360))
    return out


def conf_publicacoes(cfg, estado):
    """Publicações terminadas desde a última rodada que não deram certo."""
    visto = estado.get("ultima_release", "")
    pastas = sorted(glob.glob(os.path.join(cfg["releases"], "deploy-*")))
    out = []
    for p in pastas:
        nome = os.path.basename(p)
        if nome <= visto:
            continue
        try:
            info = json.load(open(os.path.join(p, "info.json")))
        except (OSError, ValueError):
            continue
        if info.get("result") in ("trocando", None):
            break  # ainda publicando: olha de novo na próxima rodada
        if info.get("result") in ("desfeito", "falhou"):
            comp, para = info.get("component", "?"), (info.get("to_commit") or "")[:9]
            txt = "não subiu e voltou sozinho" if info["result"] == "desfeito" else "falhou"
            out.append(Problema("publicacao:" + nome, f"Publicação de {comp} {para} {txt}",
                                f"log: {p}/log.txt", evento=True))
        visto = nome
    if not estado.get("ultima_release") and pastas:
        out = []  # primeira rodada: não avisa o histórico
    estado["ultima_release"] = visto
    return out


def conf_vigia(cfg, estado):
    try:
        tam = os.path.getsize(cfg["vigia_log"])
    except OSError:
        return []
    pos = estado.get("vigia_pos")
    if pos is None or pos > tam:
        estado["vigia_pos"] = tam  # primeira rodada ou log novo: começa do fim
        return []
    with open(cfg["vigia_log"], "rb") as f:
        f.seek(pos)
        txt = f.read(200_000).decode("utf-8", "replace")
    estado["vigia_pos"] = pos + len(txt.encode("utf-8"))
    return [Problema(f"{k}:{quando}", titulo, "às " + quando + " UTC", evento=True) for k, titulo, quando in linhas_vigia(txt)]


# Rodada -------------------------------------------------------------------------------------

def carregar_cfg():
    cfg = dict(PADRAO)
    try:
        cfg.update(json.load(open("/data/gerivia/alertas.json")))
    except (OSError, ValueError):
        pass
    return cfg


def enviar(cfg, texto):
    env = ler_env(open(cfg["env_telegram"]).read())
    token, chat = env.get("TELEGRAM_BOT_TOKEN"), env.get("TELEGRAM_CHAT_ID")
    if not token or not chat:
        raise RuntimeError("TELEGRAM_BOT_TOKEN/TELEGRAM_CHAT_ID não estão no " + cfg["env_telegram"])
    dados = urllib.parse.urlencode({"chat_id": chat, "text": texto[:3500], "disable_web_page_preview": "true"}).encode()
    with urllib.request.urlopen(f"https://api.telegram.org/bot{token}/sendMessage", dados, timeout=15) as r:
        r.read()


def conf_boot(estado):
    """A VM reiniciou (boot_id mudou desde a última rodada)."""
    try:
        boot = open("/proc/sys/kernel/random/boot_id").read().strip()
    except OSError:
        return []
    antes = estado.get("boot")
    estado["boot"] = boot
    if antes and antes != boot:
        return [Problema("boot:" + boot[:8], "A VM reiniciou", "confira se o jogo e o site voltaram", evento=True)]
    return []


def rodada(cfg, estado, agora):
    probs = conf_boot(estado)
    ocupado = publicando(cfg)
    if not ocupado:
        probs += conf_containers(cfg, estado)
        probs += conf_log_jogo(cfg, estado, agora)
        probs += conf_http(cfg)
    else:
        # publicação: mantém os problemas dessas conferências como estavam (sem "resolvido" falso)
        for chave, a in (estado.get("ativos") or {}).items():
            if chave.split(":")[0] in ("container", "lento", "erros", "http"):
                probs.append(Problema(chave, a["titulo"], depois=10**9))
    # certificado: 1x por hora basta
    if agora - estado.get("cert_em", 0) >= 3600:
        estado["cert_em"] = agora
        estado["cert_probs"] = [[p.chave, p.titulo, p.detalhe] for p in conf_certificados(cfg)]
    probs += [Problema(k, t, d, repetir_min=1440) for k, t, d in estado.get("cert_probs") or []]
    probs += conf_maquina(cfg)
    probs += conf_backup(cfg, agora)
    probs += conf_servicos(cfg)
    probs += conf_publicacoes(cfg, estado)
    probs += conf_vigia(cfg, estado)
    msgs, novo = decidir(probs, estado, agora, cfg["repetir_min"])
    return juntar(msgs, cfg["max_mensagens"]), novo


# Estado para o MCP do site ------------------------------------------------------------------

def resumo_vm(cfg, estado, agora):
    """O que o MCP mostra em vm_estado (gravado em vm_status no banco do site)."""
    discos = {}
    for d in cfg["discos"]:
        try:
            u = shutil.disk_usage(d)
            discos[d] = {"usado_pct": round(u.used * 100 / u.total), "livre_gb": u.free // 2**30}
        except OSError:
            pass
    mem = None
    try:
        m = ler_env(open("/proc/meminfo").read().replace(":", "="))
        mem = int(m["MemAvailable"].split()[0]) * 100 // int(m["MemTotal"].split()[0])
    except (OSError, KeyError, ValueError):
        pass
    backups = glob.glob(os.path.join(cfg["backups"], "*.sql.gz"))
    servicos = {}
    for s in cfg["servicos"]:
        _, txt = sh(["systemctl", "is-failed", s + ".service"])
        servicos[s] = txt.strip() or "?"
    publicacao = None
    pastas = sorted(glob.glob(os.path.join(cfg["releases"], "deploy-*")))
    if pastas:
        try:
            i = json.load(open(os.path.join(pastas[-1], "info.json")))
            publicacao = {"parte": i.get("component"), "commit": (i.get("to_commit") or "")[:9], "resultado": i.get("result"),
                          "fim": i.get("finished"), "fora_do_ar_s": i.get("downtime_s")}
        except (OSError, ValueError):
            pass
    try:
        carga = os.getloadavg()[0]
    except OSError:
        carga = None
    return {
        "atualizado": int(agora),
        "alertas": [{"titulo": a.get("titulo"), "desde": int(a.get("desde", 0)), "avisado": a.get("avisado") is not None}
                    for a in (estado.get("ativos") or {}).values()],
        "discos": discos, "memoria_livre_pct": mem, "carga_1min": carga,
        "backup_horas": round((agora - max(os.path.getmtime(b) for b in backups)) / 3600, 1) if backups else None,
        "servicos": servicos, "ultima_publicacao": publicacao,
        "log": [{"t": t, "linha": l} for t, l in (estado.get("log") or [])],
    }


def sql_texto(v):
    b = str(v).encode("utf-8")
    return "''" if not b else f"CONVERT(X'{b.hex()}' USING utf8mb4)"


def gravar_painel(cfg, dados):
    """Grava em vm_status (banco do site) pelo docker exec, como o gerivia-deploy. Sem a tabela, não faz nada."""
    try:
        db = json.load(open(cfg["deploy_config"])).get("db") or {}
        pw = ler_env(open(db["env_file"]).read()).get(db.get("password_var", "MARIADB_ROOT_PASSWORD"))
    except (OSError, ValueError, KeyError):
        return False
    if not pw:
        return False
    texto = json.dumps(dados, ensure_ascii=False)[:60000]
    sql = (f"INSERT INTO vm_status (id, updated_at, data) VALUES (1, {int(dados['atualizado'])}, {sql_texto(texto)}) "
           f"ON DUPLICATE KEY UPDATE updated_at = VALUES(updated_at), data = VALUES(data);")
    env = dict(os.environ, MYSQL_PWD=pw)
    try:
        p = subprocess.run(["docker", "exec", "-i", "-e", "MYSQL_PWD", db.get("container", "gerivia-db"), "mariadb",
                            "-u" + db.get("user", "root"), "--default-character-set=utf8mb4", db.get("database", "gerivia_portal")],
                           input=sql.encode(), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, timeout=30)
        return p.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def main(argv):
    cfg = carregar_cfg()
    if "--teste" in argv:
        enviar(cfg, "✅ Gerivia: teste dos alertas da VM. Se chegou, está funcionando.")
        print("mensagem de teste enviada")
        return 0
    simular = "--simular" in argv
    if os.path.exists(cfg["desligar"]) and not simular:
        return 0
    try:
        estado = json.load(open(cfg["estado"]))
    except (OSError, ValueError):
        estado = {}
    agora = time.time()
    msgs, novo = rodada(cfg, estado, agora)
    hora = datetime.now(timezone.utc).strftime("%F %T")
    if simular:
        for m in msgs:
            print(m)
        print(f"{hora} {len(msgs)} mensagem(ns); ativos: {', '.join(novo.get('ativos', {})) or 'nenhum'}")
        if "--painel" in argv:
            print(json.dumps(resumo_vm(cfg, novo, agora), ensure_ascii=False)[:2000])
        return 0
    gravar_painel(cfg, resumo_vm(cfg, novo, agora))
    enviadas = 0
    for m in msgs:
        try:
            enviar(cfg, m)
            enviadas += 1
        except Exception as e:  # noqa: BLE001 (sem internet, token errado)
            # não grava o estado: a próxima rodada vê tudo de novo e tenta mandar
            print(f"{hora} não enviou ({enviadas}/{len(msgs)}): {type(e).__name__}", file=sys.stderr)
            return 1
    os.makedirs(os.path.dirname(cfg["estado"]), exist_ok=True)
    tmp = cfg["estado"] + ".tmp"
    with open(tmp, "w") as f:
        json.dump(novo, f)
    os.replace(tmp, cfg["estado"])
    if msgs:
        print(f"{hora} {enviadas}/{len(msgs)} aviso(s) enviados")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
