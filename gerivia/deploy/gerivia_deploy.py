#!/usr/bin/env python3
"""gerivia-deploy: publica o Gerivia a partir da main do GitHub e conta ao painel o que falta aplicar.

Roda na VM de produção (Python 3.9+, só biblioteca padrão, docker no PATH).

  gerivia-deploy status                       o que está no ar e o que falta aplicar (só lê)
  gerivia-deploy verificar                    busca a main no GitHub e grava o resumo no banco do portal
  gerivia-deploy publicar <comp> [commit]     publica um commit da main (padrão: a ponta da main)
  gerivia-deploy voltar <comp>                volta para o container e o código guardados na última publicação
  gerivia-deploy marcar <comp> <commit>       registra qual commit está no ar (base inicial; confere os arquivos)
  gerivia-deploy fila                         roda os pedidos do painel (o timer chama a cada minuto)
  gerivia-deploy env <comp>                   recria o container com a mesma imagem e o env_file atual
                                              (variável nova no site.env, ex.: TELEGRAM_BOT_TOKEN)
  gerivia-deploy avisar <texto>               manda <texto> no Telegram da equipe (o publicar.sh do cliente usa)
  gerivia-deploy limpar                       apaga versões antigas (ficam keep_versions de cada parte) e cache
                                              de build; também roda depois de cada publicação e 1x por dia

<comp>: server (Canary), site (portal) ou client (cliente web; só mostra, publica pelo PC).
Opções: --forcar (publica mesmo com o código no ar diferente do commit registrado; marca sem conferir).
Configuração: /data/gerivia/deploy/config.json (ou GERIVIA_DEPLOY_CONFIG).
Avisos no Telegram (início, cada reinício e fim com o tempo): TELEGRAM_BOT_TOKEN e TELEGRAM_CHAT_ID do
"telegram_env" (padrão /data/gerivia/site.env, o mesmo bot dos alertas); "telegram": false desliga.
"""
import copy
import datetime
import fcntl
import hashlib
import http.client
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import traceback
import urllib.parse
import urllib.request

VERSION = "1"
DEFAULT_CONFIG = "/data/gerivia/deploy/config.json"
LOG_DB_LIMIT = 60000  # caracteres do log guardados no banco (o arquivo completo fica em releases/)
SHA_RE = re.compile(r"^[0-9a-f]{7,40}$")
PR_RES = [re.compile(r"^Merge pull request #(\d+)"), re.compile(r"\(#(\d+)\)\s*$")]


class DeployError(Exception):
    """Erro esperado: a mensagem vai para o painel."""


def now():
    return int(time.time())


def stamp():
    return datetime.datetime.utcnow().strftime("%Y%m%dT%H%M%SZ")


# ---------------------------------------------------------------- configuração

def load_config(path=None):
    path = path or os.environ.get("GERIVIA_DEPLOY_CONFIG") or DEFAULT_CONFIG
    with open(path, encoding="utf-8") as f:
        cfg = json.load(f)
    cfg.setdefault("deploy_dir", os.path.dirname(os.path.abspath(path)))
    cfg.setdefault("releases_dir", "/data/gerivia/releases")
    cfg.setdefault("check_interval", 300)
    cfg.setdefault("min_free_gb", 4)
    cfg.setdefault("keep_versions", 3)          # containers -old-, pastas .prev- e imagens :deploy- por parte
    cfg.setdefault("keep_backups", 30)          # backups do banco (gerivia-mariadb-*.sql.gz)...
    cfg.setdefault("keep_backups_days", 14)     # ...e só apaga os que também tenham mais de 14 dias
    cfg.setdefault("backups_dir", "/data/gerivia/backups")
    cfg.setdefault("build_cache_hours", 72)
    cfg.setdefault("extra_prev_dirs", ["/var/www/gerivia-play"])  # cliente (tools/publicar.sh)
    cfg.setdefault("telegram", True)
    cfg.setdefault("telegram_env", "/data/gerivia/site.env")
    for name, c in cfg["components"].items():
        c.setdefault("label", name)
        c.setdefault("branch", "main")
        c.setdefault("mode", "auto")
        c.setdefault("ignore", [])
        c.setdefault("prod_files", [])
        c.setdefault("stop_timeout", 30)
        c.setdefault("ready_timeout", 300)
        c.setdefault("build_timeout", 5400)
        if name == "server":
            # avisa os clientes web antes de parar (data/scripts/gerivia/reconnect_notice.lua): eles mostram
            # "Servidor sendo atualizado, reconectando..." e entram de novo sozinhos quando o jogo volta
            c.setdefault("restart_notice_file", "/tmp/gerivia-reiniciando")
            c.setdefault("restart_notice_wait", 3)
    return cfg


def read_env_file(path):
    out = {}
    if not path or not os.path.exists(path):
        return out
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            if line.startswith("export "):
                line = line[7:]
            k, v = line.split("=", 1)
            v = v.strip()
            if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
                v = v[1:-1]
            out[k.strip()] = v
    return out


# ---------------------------------------------------------------- comandos

def restart_notice(comp, name, log):
    """Pede ao jogo (container `name`) para avisar os clientes que vai reiniciar e espera eles receberem.
    Falhar aqui nunca impede a publicação: sem o aviso o cliente só mostra "Conexão perdida" como antes."""
    path = comp.get("restart_notice_file")
    if not path:
        return False
    try:
        run(["docker", "exec", name, "sh", "-c", "echo update > " + shlex.quote(path)], timeout=20)
    except Exception as e:
        log(f"aviso de reinício aos jogadores não foi: {e}")
        return False
    log("avisando os jogadores que o servidor vai ser atualizado ...")
    time.sleep(comp.get("restart_notice_wait", 3))
    return True


def run(cmd, cwd=None, env=None, input=None, timeout=600, check=True):
    p = subprocess.run(cmd, cwd=cwd, env=env, input=input, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       timeout=timeout)
    out = p.stdout.decode("utf-8", "replace")
    if check and p.returncode != 0:
        raise DeployError(f"{' '.join(cmd[:4])}... saiu com {p.returncode}: {out.strip()[-800:]}")
    return out


class Log:
    """Log de um pedido: terminal, arquivo e (de tempos em tempos) a linha do pedido no banco."""

    def __init__(self, db=None, request_id=None, path=None):
        self.db, self.request_id, self.lines, self.fh = db, request_id, [], None
        self.last_flush = 0
        if path:
            self.open(path)

    def open(self, path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        self.fh = open(path, "a", encoding="utf-8")
        for line in self.lines:
            self.fh.write(line + "\n")

    def __call__(self, msg, quiet=False):
        line = f"[{datetime.datetime.utcnow().strftime('%H:%M:%S')}] {msg}"
        if not quiet:
            print(line, flush=True)
        self.lines.append(line)
        if self.fh:
            self.fh.write(line + "\n")
            self.fh.flush()
        if self.db and self.request_id and time.time() - self.last_flush > 5:
            self.flush()

    def text(self):
        t = "\n".join(self.lines)
        return t if len(t) <= LOG_DB_LIMIT else "...\n" + t[-LOG_DB_LIMIT:]

    def flush(self):
        self.last_flush = time.time()
        if self.db and self.request_id:
            try:
                self.db.exec(f"UPDATE deploy_requests SET log = {q(self.text())} WHERE id = {int(self.request_id)}")
            except Exception as e:  # o log no banco não pode derrubar a publicação
                print(f"(não gravou o log no banco: {e})", flush=True)


# ---------------------------------------------------------------- avisos no Telegram

def fmt_dur(seconds):
    s = int(round(max(0, seconds)))
    if s < 60:
        return f"{s} s"
    m, s = divmod(s, 60)
    if m < 60:
        return f"{m} min {s} s" if s else f"{m} min"
    h, m = divmod(m, 60)
    return f"{h} h {m} min"


class Notifier:
    """Avisos da publicação no Telegram da equipe. Nunca derruba a publicação: falha vira linha no log.
    Só nomes das partes, commits e tempos vão para o Telegram (nada de jogador, senha ou caminho privado)."""

    def __init__(self, cfg, log=None, sender=None):
        self.cfg, self.log = cfg, log
        self.sender = sender or self._send_http
        self.enabled = bool(cfg.get("telegram", True))

    def _send_http(self, text):
        env = read_env_file(self.cfg.get("telegram_env"))
        token, chat = env.get("TELEGRAM_BOT_TOKEN"), env.get("TELEGRAM_CHAT_ID")
        if not token or not chat:
            raise RuntimeError(f"TELEGRAM_BOT_TOKEN/TELEGRAM_CHAT_ID não estão em {self.cfg.get('telegram_env')}")
        data = urllib.parse.urlencode({"chat_id": chat, "text": text[:3500],
                                       "disable_web_page_preview": "true"}).encode()
        with urllib.request.urlopen(f"https://api.telegram.org/bot{token}/sendMessage", data, timeout=10) as r:
            r.read()

    def __call__(self, text):
        if not self.enabled:
            return False
        try:
            self.sender(text)
            return True
        except Exception as e:  # sem internet, token errado...: a publicação segue
            if self.log:
                self.log(f"(aviso no Telegram não saiu: {str(e)[:200]})")
            return False


ACTION_TEXT = {"publicar": "Publicação", "voltar": "Volta", "env": "Variáveis (env)"}


def run_action(d, action, name, fn):
    """Roda publicar/voltar/env e avisa o fim (com o tempo total) ou a falha no Telegram."""
    label = d.cfg["components"][name]["label"]
    what = f"{ACTION_TEXT.get(action, action)} de {label}"
    t0 = time.time()
    try:
        res = fn()
    except DeployError as e:
        d.notify(f"❌ {what} parou depois de {fmt_dur(time.time() - t0)}: {str(e).splitlines()[0][:300]}")
        raise
    except Exception as e:
        d.notify(f"❌ {what}: erro inesperado depois de {fmt_dur(time.time() - t0)}: {str(e)[:300]}")
        raise
    if res.get("noop"):
        return res
    took = fmt_dur(time.time() - t0)
    if res.get("result") == "feito":
        d.notify(f"✅ {what} terminou em {took}: {res.get('summary', '')}")
    else:
        d.notify(f"⚠️ {what} terminou em {took} sem dar certo: {res.get('summary', '')}")
    return res


# ---------------------------------------------------------------- banco do portal

def q(v):
    """Literal SQL seguro (texto vai em hexadecimal: nenhuma aspa ou barra chega ao SQL)."""
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "1" if v else "0"
    if isinstance(v, int):
        return str(v)
    b = str(v).encode("utf-8")
    return "''" if not b else f"CONVERT(X'{b.hex()}' USING utf8mb4)"


class Db:
    """Fala com o MariaDB pelo `docker exec` (o banco não tem porta aberta no host)."""

    def __init__(self, cfg):
        self.cfg = cfg

    def _cmd(self, extra):
        c = self.cfg
        env = dict(os.environ)
        pw = read_env_file(c.get("env_file")).get(c.get("password_var", "MARIADB_ROOT_PASSWORD"))
        if pw is None:
            pw = os.environ.get(c.get("password_var", "MARIADB_ROOT_PASSWORD"))
        if pw is None:
            raise DeployError(f"senha do banco não encontrada em {c.get('env_file')}")
        env["MYSQL_PWD"] = pw  # vai por variável (-e sem valor), não pela linha de comando
        cmd = ["docker", "exec", "-i", "-e", "MYSQL_PWD", c["container"], c.get("client", "mariadb"),
               "-u" + c.get("user", "root"), "--default-character-set=utf8mb4"] + extra + [c["database"]]
        return cmd, env

    def exec(self, sql):
        cmd, env = self._cmd([])
        run(cmd, env=env, input=sql.encode("utf-8"), timeout=60)

    def rows(self, sql):
        cmd, env = self._cmd(["-N", "-B"])
        out = run(cmd, env=env, input=sql.encode("utf-8"), timeout=60)
        return [line.split("\t") for line in out.splitlines() if line.strip()]

    def has_tables(self):
        try:
            got = {r[0] for r in self.rows("SHOW TABLES LIKE 'deploy\\_%'")}
            return {"deploy_components", "deploy_requests", "deploy_agent"} <= got
        except DeployError:
            return False


# ---------------------------------------------------------------- git

class Repo:
    """Espelho só-leitura de um repositório do GitHub (git bare em deploy_dir/repos)."""

    def __init__(self, cfg, name, comp):
        self.comp, self.branch = comp, comp["branch"]
        self.path = os.path.join(cfg["deploy_dir"], "repos", name + ".git")
        self.env = dict(os.environ)
        key = comp.get("ssh_key")
        if key:
            self.env["GIT_SSH_COMMAND"] = (f"ssh -i {key} -o IdentitiesOnly=yes -o BatchMode=yes "
                                           f"-o StrictHostKeyChecking=accept-new")
        self.env["GIT_TERMINAL_PROMPT"] = "0"

    def git(self, *args, check=True, timeout=600):
        return run(["git", "--git-dir", self.path] + list(args), env=self.env, timeout=timeout, check=check)

    def fetch(self):
        if not os.path.isdir(self.path):
            os.makedirs(os.path.dirname(self.path), exist_ok=True)
            run(["git", "init", "-q", "--bare", self.path])
        # todas as branches: o commit no ar pode ter vindo de uma branch de thread antes da main
        self.git("fetch", "-q", "--prune", "--no-tags", self.comp["repo"], "+refs/heads/*:refs/remotes/origin/*",
                 timeout=1800)

    @property
    def main_ref(self):
        return f"refs/remotes/origin/{self.branch}"

    def resolve(self, rev):
        if rev is None:
            return None
        out = self.git("rev-parse", "--verify", "-q", rev + "^{commit}", check=False).strip()
        return out if re.fullmatch(r"[0-9a-f]{40}", out) else None

    def is_ancestor(self, a, b):
        return subprocess.run(["git", "--git-dir", self.path, "merge-base", "--is-ancestor", a, b],
                              env=self.env).returncode == 0

    def commits(self, base, tip, limit=60):
        fmt = "%H%x1f%h%x1f%s%x1f%an%x1f%ct"
        out = self.git("log", "--first-parent", f"--format={fmt}", f"-n{limit}", f"{base}..{tip}")
        res = []
        for line in out.splitlines():
            sha, short, title, author, ct = line.split("\x1f")
            pr = None
            for r in PR_RES:
                m = r.search(title)
                if m:
                    pr = int(m.group(1))
                    break
            res.append({"sha": sha, "short": short, "title": title[:200], "author": author[:80], "at": int(ct), "pr": pr})
        return res

    def count(self, rng):
        return int(self.git("rev-list", "--count", *rng.split()).strip() or 0)

    def changed_files(self, a, b):
        return [x for x in self.git("diff", "--name-only", a, b).splitlines() if x]

    def commit_time(self, sha):
        return int(self.git("show", "-s", "--format=%ct", sha).strip())

    def export(self, sha, dest):
        os.makedirs(dest, exist_ok=True)
        arch = subprocess.Popen(["git", "--git-dir", self.path, "archive", "--format=tar", sha],
                                stdout=subprocess.PIPE, env=self.env)
        tar = subprocess.run(["tar", "-x", "-C", dest], stdin=arch.stdout)
        arch.stdout.close()
        if arch.wait() != 0 or tar.returncode != 0:
            raise DeployError(f"não consegui extrair {sha[:9]}")


def github_url(repo_url):
    m = re.search(r"github\.com[:/]([^/]+/[^/.]+)", repo_url)
    return f"https://github.com/{m.group(1)}" if m else None


# ---------------------------------------------------------------- árvore de arquivos

def _matches(rel, patterns):
    for p in patterns:
        p = p.rstrip("/")
        if rel == p or rel.startswith(p + "/"):
            return True
    return False


def tree_files(root, ignore):
    out = {}
    for d, dirs, files in os.walk(root):
        rel_d = os.path.relpath(d, root)
        rel_d = "" if rel_d == "." else rel_d
        dirs[:] = [x for x in dirs if not _matches(os.path.join(rel_d, x), ignore)]
        for f in files:
            rel = os.path.join(rel_d, f)
            if not _matches(rel, ignore):
                out[rel] = os.path.join(d, f)
    return out


def _same(a, b):
    if os.path.islink(a) or os.path.islink(b):
        return os.path.islink(a) and os.path.islink(b) and os.readlink(a) == os.readlink(b)
    if os.path.getsize(a) != os.path.getsize(b):
        return False
    with open(a, "rb") as fa, open(b, "rb") as fb:
        while True:
            x, y = fa.read(1 << 20), fb.read(1 << 20)
            if x != y:
                return False
            if not x:
                return True


def tree_diff(expected_root, live_root, ignore):
    """Arquivos diferentes entre o commit (extraído) e a pasta no ar: (só no commit, só no ar, diferentes)."""
    a, b = tree_files(expected_root, ignore), tree_files(live_root, ignore)
    only_a = sorted(set(a) - set(b))
    only_b = sorted(set(b) - set(a))
    changed = sorted(k for k in set(a) & set(b) if not _same(a[k], b[k]))
    return only_a, only_b, changed


# ---------------------------------------------------------------- docker

class DockerApi(http.client.HTTPConnection):
    def __init__(self):
        super().__init__("localhost", timeout=120)

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.connect(os.environ.get("DOCKER_SOCK", "/var/run/docker.sock"))


def docker_api(method, path, body=None):
    c = DockerApi()
    c.request(method, path, json.dumps(body) if body is not None else None, {"Content-Type": "application/json"})
    r = c.getresponse()
    data = r.read()
    if r.status >= 300:
        raise DeployError(f"docker {method} {path}: {r.status} {data[:300]!r}")
    return json.loads(data) if data else None


def inspect(kind, name):
    out = subprocess.run(["docker", kind, "inspect", name], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if out.returncode != 0:
        return None
    return json.loads(out.stdout)[0]


def container_create_body(before, old_image_cfg, new_image, env_file=None):
    """Mesma configuração do container atual (portas, volumes, rede, env, restart), com a imagem nova.

    Cmd/Entrypoint/WorkingDir/Env/Labels que vinham da imagem antiga não são copiados, senão a imagem nova
    herdaria os padrões da antiga; só o que foi passado no `docker run` fica.
    """
    cfg = copy.deepcopy(before["Config"])
    img = old_image_cfg or {}
    cfg["Image"] = new_image
    for k in ("Hostname", "Domainname"):
        cfg.pop(k, None)
    for k in ("Cmd", "Entrypoint", "WorkingDir", "User", "StopSignal", "Healthcheck"):
        if k in cfg and cfg.get(k) == img.get(k):
            cfg.pop(k)
    img_env = set(img.get("Env") or [])
    cfg["Env"] = [e for e in (cfg.get("Env") or []) if e not in img_env]
    # env_file da parte (ex.: /data/gerivia/site.env) manda: variável nova ou mudada no arquivo vale
    # no container novo (antes só se copiava o env do container antigo e o token novo nunca chegava).
    file_env = read_env_file(env_file) if env_file else {}
    if file_env:
        keep = [e for e in cfg["Env"] if e.split("=", 1)[0] not in file_env]
        cfg["Env"] = keep + [f"{k}={v}" for k, v in file_env.items()]
    img_labels = img.get("Labels") or {}
    cfg["Labels"] = {k: v for k, v in (cfg.get("Labels") or {}).items() if img_labels.get(k) != v}
    img_vols = set((img.get("Volumes") or {}).keys())
    if cfg.get("Volumes"):
        cfg["Volumes"] = {k: v for k, v in cfg["Volumes"].items() if k not in img_vols} or None
    img_ports = set((img.get("ExposedPorts") or {}).keys())
    if cfg.get("ExposedPorts"):
        cfg["ExposedPorts"] = {k: v for k, v in cfg["ExposedPorts"].items() if k not in img_ports} or None
    cfg["HostConfig"] = copy.deepcopy(before["HostConfig"])
    nets = before.get("NetworkSettings", {}).get("Networks") or {}
    name = before["Name"].lstrip("/")
    cfg["NetworkingConfig"] = {"EndpointsConfig": {
        net: {"Aliases": sorted(set((v.get("Aliases") or []) + [name]) - {before["Id"][:12]})}
        for net, v in nets.items() if net not in ("bridge", "host", "none")}}
    return cfg


def logs_since(name, since):
    p = subprocess.run(["docker", "logs", "--since", str(since), name], stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT)
    return p.stdout.decode("utf-8", "replace")


def http_ok(url, timeout=5):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            return 200 <= r.status < 400
    except Exception:
        return False


def wait_ready(comp, name, since, log):
    deadline = time.time() + comp["ready_timeout"]
    want = comp.get("ready_log")
    url = comp.get("ready_http")
    while time.time() < deadline:
        st = (inspect("container", name) or {}).get("State", {})
        if st.get("Status") in ("exited", "dead") or st.get("Restarting"):
            log(f"{name} parou ao subir (estado {st.get('Status')}, código {st.get('ExitCode')})")
            return False
        ok_log = not want or want in logs_since(name, since)
        if ok_log and (not url or http_ok(url)):
            return True
        time.sleep(2)
    log(f"{name} não ficou pronto em {comp['ready_timeout']} s")
    return False


def bad_log_lines(comp, name, since):
    pats = [re.compile(p) for p in comp.get("error_patterns", [])]
    if not pats:
        return []
    return [l for l in logs_since(name, since).splitlines() if any(p.search(l) for p in pats)][:20]


# ---------------------------------------------------------------- estado de cada parte

def read_live_commit(cfg, name, comp, repo):
    """Commit no ar: arquivo .gerivia-commit da pasta no ar (ou o caminho em live_commit_file)."""
    path = comp.get("live_commit_file") or os.path.join(comp["live_dir"], ".gerivia-commit")
    try:
        with open(path, encoding="utf-8") as f:
            raw = f.read().strip().split()[0]
    except (OSError, IndexError):
        return None, None
    if not SHA_RE.match(raw):
        return None, raw
    return repo.resolve(raw), raw


def state_path(cfg, name):
    return os.path.join(cfg["deploy_dir"], "state", name + ".json")


def running_image(comp):
    """(id da imagem, nome, criada em) do container no ar, ou (None, None, None)."""
    c = inspect("container", comp["container"])
    if not c:
        return None, None, None
    img = inspect("image", c["Image"]) or {}
    return c["Image"], c["Config"].get("Image"), (img.get("Created") or "")[:16].replace("T", " ")


def save_image_state(cfg, name, commit, how):
    """Guarda qual imagem o painel deixou rodando (publicar, voltar ou marcar)."""
    comp = cfg["components"][name]
    if comp["mode"] != "auto":
        return
    image_id, image, _ = running_image(comp)
    os.makedirs(os.path.join(cfg["deploy_dir"], "state"), exist_ok=True)
    with open(state_path(cfg, name), "w") as f:
        json.dump({"commit": commit, "image_id": image_id, "image": image, "how": how, "at": stamp()}, f, indent=2)


def known_image(cfg, name):
    """Imagem registrada pelo painel; sem registro, adota a da última publicação feita pela ferramenta."""
    try:
        with open(state_path(cfg, name)) as f:
            return json.load(f)
    except (OSError, ValueError):
        pass
    rel = cfg["releases_dir"]
    if os.path.isdir(rel):
        for d in sorted((x for x in os.listdir(rel) if x.startswith("deploy-") and x.endswith("-" + name)), reverse=True):
            try:
                info = json.load(open(os.path.join(rel, d, "info.json")))
            except (OSError, ValueError):
                continue
            if info.get("result") == "feito":
                return {"commit": info["to_commit"], "image": info["image"], "image_id": None}
            if info.get("result") == "voltado":
                return {"commit": info["from_commit"], "image": info["prev_image"], "image_id": None}
    return None


def outside_change(cfg, name):
    """Mensagem se o container roda uma imagem que o painel não publicou (alguém publicou à mão); senão None."""
    comp = cfg["components"][name]
    if comp["mode"] != "auto":
        return None
    image_id, image, created = running_image(comp)
    if not image_id:
        return f"o container {comp['container']} não existe"
    k = known_image(cfg, name)
    if k and ((k.get("image_id") and k["image_id"] == image_id) or (not k.get("image_id") and k.get("image") == image)):
        return None
    return (f"o container {comp['container']} roda a imagem {image} (criada {created} UTC), que não foi publicada "
            f"pelo painel: alguém publicou à mão. Publicar a {comp['branch']} agora pode tirar essa mudança do ar. "
            f"Leve a mudança para a {comp['branch']} e registre na VM: gerivia-deploy marcar {name} <commit> --forcar")


def component_status(cfg, name, repo, fetch=True):
    comp = cfg["components"][name]
    st = {"component": name, "label": comp["label"], "repo": github_url(comp["repo"]) or comp["repo"],
          "branch": comp["branch"], "mode": comp["mode"], "live_commit": None, "main_commit": None,
          "main_at": 0, "pending_count": 0, "pending": None, "state": "erro", "message": None, "live_since": 0}
    if fetch:
        repo.fetch()
    main = repo.resolve(repo.main_ref)
    if not main:
        st["message"] = f"a branch {comp['branch']} não existe no repositório"
        return st
    st["main_commit"], st["main_at"] = main, repo.commit_time(main)
    live, raw = read_live_commit(cfg, name, comp, repo)
    st["live_commit"] = live
    if live:
        st["live_since"] = int(os.path.getmtime(comp.get("live_commit_file") or
                                                os.path.join(comp["live_dir"], ".gerivia-commit")))
    if not live:
        st["state"] = "sem_base"
        st["message"] = (f"o commit no ar ({raw}) não está no GitHub" if raw else
                         "não sei qual commit está no ar: rode `gerivia-deploy marcar " + name + " <commit>` na VM")
        return st
    outside = outside_change(cfg, name)
    if live == main:
        st["state"] = "divergente" if outside else "em_dia"
        st["message"] = outside
        st["pending"] = {"commits": [], "more": 0, "changes": {"files": 0}}
        return st
    # contagem pela linha da main (cada PR mergeado conta 1), igual à lista mostrada
    ahead = repo.count(f"--first-parent {live}..{main}")
    behind = repo.count(f"{main}..{live}")
    commits = repo.commits(live, main)
    files = repo.changed_files(live, main)
    st["pending_count"] = ahead
    st["pending"] = {"commits": commits, "more": max(0, ahead - len(commits)),
                     "changes": summarize_changes(name, files), "live_only": behind}
    if behind:
        st["state"] = "divergente"
        st["message"] = (f"o que está no ar tem {behind} commit(s) que não estão na {comp['branch']}: "
                         f"publicar a {comp['branch']} tiraria isso do ar. Faça o merge na {comp['branch']} antes.")
    elif outside:
        st["state"] = "divergente"
        st["message"] = outside
    else:
        st["state"] = "pendente" if ahead else "em_dia"
    return st


def summarize_changes(name, files):
    out = {"files": len(files)}
    if name == "server":
        out["cpp"] = any(f.startswith(("src/", "CMakeLists", "cmake/", "vcpkg")) for f in files)
        out["lua"] = sum(1 for f in files if f.endswith(".lua"))
    if name == "site":
        out["migrations"] = sorted(os.path.basename(f) for f in files if f.startswith("migrations/"))
        out["deps"] = any(f in ("package.json", "package-lock.json") for f in files)
    if name == "client":
        out["patches"] = sorted(os.path.basename(f) for f in files if f.startswith("patches/"))
    return out


def save_status(db, st, can_apply):
    cols = {
        "component": st["component"], "label": st["label"], "repo": st["repo"], "branch": st["branch"],
        "live_commit": st["live_commit"], "live_since": st["live_since"], "main_commit": st["main_commit"],
        "main_at": st["main_at"], "pending_count": st["pending_count"],
        "pending": json.dumps(st["pending"], ensure_ascii=False) if st["pending"] is not None else None,
        "state": st["state"], "message": (st["message"] or None) and st["message"][:500],
        "can_apply": bool(can_apply), "checked_at": now(),
    }
    names = ", ".join(cols)
    vals = ", ".join(q(v) for v in cols.values())
    upd = ", ".join(f"{k} = VALUES({k})" for k in cols if k != "component")
    db.exec(f"INSERT INTO deploy_components ({names}) VALUES ({vals}) ON DUPLICATE KEY UPDATE {upd}")


# ---------------------------------------------------------------- publicação

class Deployer:
    def __init__(self, cfg, log, force=False, notify=None, origin="terminal"):
        self.cfg, self.log, self.force = cfg, log, force
        self.notify = notify or Notifier(cfg, log)
        self.origin = origin

    def repo(self, name):
        return Repo(self.cfg, name, self.cfg["components"][name])

    def check_busy(self):
        if not self.cfg.get("busy_check", True):
            return
        out = subprocess.run(["pgrep", "-af", "docker (buildx )?build"], stdout=subprocess.PIPE).stdout.decode()
        if out.strip():
            raise DeployError("já tem um `docker build` rodando na VM (outra publicação?):\n" + out.strip()[:400])

    def check_disk(self, path):
        free = shutil.disk_usage(path).free / 1e9
        if free < self.cfg["min_free_gb"]:
            raise DeployError(f"só {free:.1f} GB livres em {path} (mínimo {self.cfg['min_free_gb']} GB)")

    def drift(self, repo, comp, live):
        """Confere se a pasta no ar é o commit registrado (alguém pode ter publicado à mão por cima)."""
        tmp = tempfile.mkdtemp(prefix="gerivia-drift-", dir=os.path.join(self.cfg["deploy_dir"], "stage"))
        try:
            repo.export(live, tmp)
            ign = [".gerivia-commit"] + comp["ignore"] + comp["prod_files"]
            return tree_diff(tmp, comp["live_dir"], ign)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def publish(self, name, want=None):
        cfg, log = self.cfg, self.log
        comp = cfg["components"][name]
        if comp["mode"] != "auto":
            raise DeployError(f"{comp['label']} não é publicado pela VM ({comp.get('manual_hint', 'publique à mão')})")
        self.check_busy()
        repo = self.repo(name)
        log(f"buscando {comp['repo']} ...")
        repo.fetch()
        main = repo.resolve(repo.main_ref)
        sha = repo.resolve(want) if want else main
        if not sha:
            raise DeployError(f"commit {want} não encontrado")
        if not repo.is_ancestor(sha, main):
            raise DeployError(f"{sha[:9]} não está na {comp['branch']}: só publico o que já foi mergeado")
        live, raw = read_live_commit(cfg, name, comp, repo)
        if not live:
            raise DeployError(f"não sei o que está no ar ({raw or 'sem .gerivia-commit'}): rode `gerivia-deploy marcar {name} <commit>`")
        if live == sha:
            log(f"{comp['label']}: {sha[:9]} já está no ar, nada a fazer")
            return {"result": "feito", "summary": f"{sha[:9]} já estava no ar", "noop": True}
        if repo.count(f"{sha}..{live}") and not self.force:
            raise DeployError(f"o que está no ar ({live[:9]}) tem commits que não estão em {sha[:9]}; "
                              f"faça o merge na {comp['branch']} antes (ou --forcar no terminal)")
        outside = outside_change(cfg, name)
        if outside:
            if not self.force:
                raise DeployError(outside)
            log("AVISO (--forcar): " + outside)
        n_commits = repo.count(f'{live}..{sha}')
        log(f"no ar: {live[:9]}  ->  vai publicar: {sha[:9]} ({n_commits} commit(s))")
        self.notify(f"🚀 Publicação de {comp['label']} começou ({self.origin}): {live[:9]} → {sha[:9]}, "
                    f"{n_commits} commit(s). Compilando; o que está no ar continua rodando.")

        log("conferindo se a pasta no ar é mesmo o commit registrado ...")
        os.makedirs(os.path.join(cfg["deploy_dir"], "stage"), exist_ok=True)
        only_commit, only_live, changed = self.drift(repo, comp, live)
        if only_commit or only_live or changed:
            lst = ([f"  mudou: {x}" for x in changed[:15]] + [f"  só no ar: {x}" for x in only_live[:10]] +
                   [f"  faltando no ar: {x}" for x in only_commit[:10]])
            msg = (f"a pasta {comp['live_dir']} não é igual ao commit {live[:9]} "
                   f"({len(changed)} mudados, {len(only_live)} só no ar, {len(only_commit)} faltando):\n" + "\n".join(lst))
            if not self.force:
                raise DeployError(msg + "\nAlguém publicou à mão. Leve essas mudanças para a main e rode de novo "
                                        "(ou --forcar no terminal, que descarta isso do ar).")
            log("AVISO (--forcar): " + msg)

        ts = stamp()
        rel_dir = os.path.join(cfg["releases_dir"], f"deploy-{ts}-{name}")
        os.makedirs(rel_dir, exist_ok=True)
        log.open(os.path.join(rel_dir, "log.txt"))
        stage = os.path.join(cfg["deploy_dir"], "stage", f"{name}-{ts}")
        self.check_disk(cfg["deploy_dir"])
        log(f"extraindo {sha[:9]} em {stage}")
        repo.export(sha, stage)
        for rel in comp["prod_files"]:
            src = os.path.join(comp["live_dir"], rel)
            if not os.path.exists(src):
                raise DeployError(f"arquivo só-de-produção {rel} não existe em {comp['live_dir']}")
            dst = os.path.join(stage, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)
            log(f"  copiado de produção: {rel}")
        with open(os.path.join(stage, ".gerivia-commit"), "w") as f:
            f.write(sha + "\n")

        image = f"{comp['image']}:deploy-{ts}-{sha[:9]}"
        before = inspect("container", comp["container"])
        if not before:
            raise DeployError(f"container {comp['container']} não existe")
        prev_image = before["Config"]["Image"]
        log(f"compilando a imagem {image} (o que está no ar continua rodando) ...")
        t0 = time.time()
        dockerfile = os.path.join(stage, comp.get("dockerfile", "Dockerfile"))
        build_log = os.path.join(rel_dir, "build.log")
        with open(build_log, "w") as bl:
            p = subprocess.Popen(["docker", "build", "-f", dockerfile, "-t", image, stage] + comp.get("build_args", []),
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            last = time.time()
            for raw_line in p.stdout:
                line = raw_line.decode("utf-8", "replace").rstrip()
                bl.write(line + "\n")
                if time.time() - last > 30 or re.match(r"^(#\d+ |Step )", line) and "DONE" in line:
                    log("  build: " + line[:160], quiet=True)
                    last = time.time()
                if time.time() - t0 > comp["build_timeout"]:
                    p.kill()
                    raise DeployError(f"build passou de {comp['build_timeout']} s")
            if p.wait() != 0:
                tail = open(build_log, encoding="utf-8", errors="replace").read()[-1500:]
                raise DeployError(f"build falhou (nada saiu do ar):\n{tail}")
        log(f"imagem pronta em {time.time() - t0:.0f} s")
        self.notify(f"🔨 {comp['label']}: imagem pronta em {fmt_dur(time.time() - t0)}.")

        backup = None
        if cfg.get("backup_cmd"):
            log("backup do banco ...")
            out = run(cfg["backup_cmd"], timeout=1800)
            m = re.findall(r"(/\S+\.sql\.gz)", out)
            backup = m[-1] if m else out.strip()[-200:]
            log(f"  backup: {backup}")

        run(["docker", "tag", prev_image, f"{comp['image']}:pre-{ts}"], check=False)
        info = {"component": name, "from_commit": live, "to_commit": sha, "image": image, "prev_image": prev_image,
                "old_container": f"{comp['container']}-old-{ts}", "prev_dir": f"{comp['live_dir']}.prev-{ts}",
                "backup": backup, "started": ts, "result": "trocando"}
        self.write_info(rel_dir, info, before)

        ok, downtime = self.swap(comp, before, image, info["old_container"])
        if not ok:
            info["result"] = "desfeito"
            self.write_info(rel_dir, info)
            shutil.rmtree(stage, ignore_errors=True)
            return {"result": "desfeito", "summary": f"{sha[:9]} não subiu; voltou para {live[:9]} sozinho"}

        os.rename(comp["live_dir"], info["prev_dir"])
        os.rename(stage, comp["live_dir"])
        info["result"] = "feito"
        info["downtime_s"] = round(downtime, 1)
        info["finished"] = stamp()
        self.write_info(rel_dir, info)
        save_image_state(cfg, name, sha, f"publicar {ts}")
        log(f"publicado: {comp['label']} {sha[:9]} (fora do ar ~{downtime:.0f} s)")
        log(f"para voltar: gerivia-deploy voltar {name}   (container {info['old_container']}, código {info['prev_dir']})")
        return {"result": "feito", "summary": f"{live[:9]} -> {sha[:9]}, fora ~{downtime:.0f} s"}

    def write_info(self, rel_dir, info, before=None):
        with open(os.path.join(rel_dir, "info.json"), "w") as f:
            json.dump(info, f, indent=2)
        if before is not None:
            p = os.path.join(rel_dir, "container-before.private.json")
            with open(p, "w") as f:
                json.dump(before, f)
            os.chmod(p, 0o600)

    def swap(self, comp, before, image, old_name):
        """Troca o container pela imagem nova; se não subir, volta o antigo. Devolve (ok, segundos fora)."""
        log, name = self.log, comp["container"]
        self.notify(f"🔄 Reiniciando {comp['label']} ({name}): fica fora do ar alguns segundos.")
        old_img_cfg = (inspect("image", before["Image"]) or {}).get("Config")
        body = container_create_body(before, old_img_cfg, image, comp.get("env_file"))
        t_down = time.time()
        restart_notice(comp, name, log)
        if comp.get("save_signal"):
            log(f"salvando o jogo ({comp['save_signal']}) ...")
            run(["docker", "kill", "--signal=" + comp["save_signal"], name], check=False)
            time.sleep(comp.get("save_wait", 4))
        log(f"parando {name} ...")
        try:
            run(["docker", "stop", "--time", str(comp["stop_timeout"]), name], timeout=comp["stop_timeout"] + 60)
            run(["docker", "rename", name, old_name])
        except Exception:
            run(["docker", "start", name], check=False)  # não deixa o jogo parado
            raise
        since = now() - 1
        try:
            docker_api("POST", "/containers/create?name=" + name, body)
            run(["docker", "start", name])
            log(f"{name} iniciado com {image}; esperando ficar pronto ...")
            ok = wait_ready(comp, name, since, log)
            bad = bad_log_lines(comp, name, since) if ok else []
            if bad:
                log("erros no log ao subir:\n  " + "\n  ".join(bad))
                ok = False
        except Exception as e:
            log(f"erro ao subir o container novo: {e}")
            ok = False
        if ok:
            self.notify(f"🟢 {comp['label']} de volta no ar (fora ~{fmt_dur(time.time() - t_down)}).")
            return True, time.time() - t_down
        log("o novo não ficou bom; voltando o container anterior ...")
        self.notify(f"↩️ {comp['label']}: o novo não subiu direito; voltando o anterior ...")
        log("últimas linhas do novo:\n" + logs_since(name, since)[-2000:])
        run(["docker", "rm", "-f", name], check=False)
        run(["docker", "rename", old_name, name])
        run(["docker", "start", name])
        back = wait_ready(comp, name, now() - 2, log)
        log("anterior de volta e pronto" if back else "ATENÇÃO: o anterior voltou mas não confirmou que está pronto")
        self.notify(f"🟢 {comp['label']}: anterior de volta e pronto." if back else
                    f"🚨 {comp['label']}: o anterior voltou mas NÃO confirmou que está pronto. Confira já.")
        return False, time.time() - t_down

    def apply_env(self, name):
        """Recria o container com a MESMA imagem e o env_file atual (token novo, chave do pagamento...)."""
        cfg, log = self.cfg, self.log
        comp = cfg["components"][name]
        if not comp.get("env_file"):
            raise DeployError(f"{name} não tem env_file na config")
        before = inspect("container", comp["container"])
        if not before:
            raise DeployError(f"container {comp['container']} não existe")
        ts = stamp()
        old_name = f"{comp['container']}-old-{ts}"
        keys = sorted(read_env_file(comp["env_file"]).keys())
        self.notify(f"🚀 Variáveis (env) de {comp['label']} ({self.origin}): recriando o container com a mesma imagem.")
        log(f"aplicando {comp['env_file']} em {comp['container']} ({len(keys)} variáveis; valores não aparecem no log)")
        ok, down = self.swap(comp, before, before["Config"]["Image"], old_name)
        log(f"{'pronto' if ok else 'NÃO subiu: voltou o anterior'} (fora do ar ~{down:.0f} s); anterior guardado em {old_name}")
        return {"result": "feito" if ok else "falhou", "summary": "env aplicado" if ok else "env não aplicado"}

    def rollback(self, name):
        cfg, log = self.cfg, self.log
        comp = cfg["components"][name]
        rels = sorted(d for d in os.listdir(cfg["releases_dir"]) if d.startswith("deploy-") and d.endswith("-" + name))
        for d in reversed(rels):
            p = os.path.join(cfg["releases_dir"], d, "info.json")
            if not os.path.exists(p):
                continue
            info = json.load(open(p))
            if info.get("result") != "feito":
                continue
            if not inspect("container", info["old_container"]):
                raise DeployError(f"o container guardado {info['old_container']} não existe mais")
            log(f"voltando {comp['label']}: {info['to_commit'][:9]} -> {info['from_commit'][:9]} ({d})")
            self.notify(f"🚀 Volta de {comp['label']} começou ({self.origin}): {info['to_commit'][:9]} → "
                        f"{info['from_commit'][:9]}. Reiniciando; fica fora do ar alguns segundos.")
            ts = stamp()
            t0 = time.time()
            restart_notice(comp, comp["container"], log)
            if comp.get("save_signal"):
                run(["docker", "kill", "--signal=" + comp["save_signal"], comp["container"]], check=False)
                time.sleep(comp.get("save_wait", 4))
            run(["docker", "stop", "--time", str(comp["stop_timeout"]), comp["container"]],
                timeout=comp["stop_timeout"] + 60)
            run(["docker", "rename", comp["container"], f"{comp['container']}-bad-{ts}"])
            run(["docker", "rename", info["old_container"], comp["container"]])
            since = now() - 1
            run(["docker", "start", comp["container"]])
            ok = wait_ready(comp, comp["container"], since, log)
            if os.path.isdir(info["prev_dir"]):
                os.rename(comp["live_dir"], f"{comp['live_dir']}.bad-{ts}")
                os.rename(info["prev_dir"], comp["live_dir"])
            info["result"] = "voltado"
            info["rolled_back"] = ts
            json.dump(info, open(p, "w"), indent=2)
            save_image_state(cfg, name, info["from_commit"], f"voltar {ts}")
            log(f"voltou em {time.time() - t0:.0f} s; {'pronto' if ok else 'NÃO confirmou que está pronto'}. "
                f"Container ruim guardado: {comp['container']}-bad-{ts}")
            return {"result": "feito" if ok else "falhou", "summary": f"voltou para {info['from_commit'][:9]}"}
        raise DeployError(f"nenhuma publicação de {name} feita por esta ferramenta para voltar")

    def mark(self, name, rev):
        cfg, log = self.cfg, self.log
        comp = cfg["components"][name]
        repo = self.repo(name)
        repo.fetch()
        sha = repo.resolve(rev)
        if not sha:
            raise DeployError(f"commit {rev} não encontrado no GitHub")
        if comp["mode"] == "auto":
            os.makedirs(os.path.join(cfg["deploy_dir"], "stage"), exist_ok=True)
            a, b, c = self.drift(repo, comp, sha)
            if a or b or c:
                diff = (f"{comp['live_dir']} não é igual a {sha[:9]}: {len(c)} mudados ({', '.join(c[:5])}), "
                        f"{len(b)} só no ar ({', '.join(b[:5])}), {len(a)} faltando ({', '.join(a[:5])})")
                if not self.force:
                    raise DeployError(diff + ". Se a imagem no ar já é este commit (publicado à mão), use --forcar: "
                                             "a pasta é trocada pelo commit (a antiga fica guardada) e a imagem no ar "
                                             "fica registrada.")
                ts = stamp()
                stage = os.path.join(cfg["deploy_dir"], "stage", f"{name}-marcar-{ts}")
                repo.export(sha, stage)
                for rel in comp["prod_files"]:
                    src = os.path.join(comp["live_dir"], rel)
                    if os.path.exists(src):
                        os.makedirs(os.path.dirname(os.path.join(stage, rel)), exist_ok=True)
                        shutil.copy2(src, os.path.join(stage, rel))
                prev = f"{comp['live_dir']}.prev-marcar-{ts}"
                os.rename(comp["live_dir"], prev)
                os.rename(stage, comp["live_dir"])
                log(f"AVISO (--forcar): {diff}")
                log(f"pasta trocada pelo commit {sha[:9]}; a anterior ficou em {prev}")
        path = comp.get("live_commit_file") or os.path.join(comp["live_dir"], ".gerivia-commit")
        if comp["mode"] != "auto" and not os.access(os.path.dirname(path), os.W_OK):
            raise DeployError(f"sem permissão em {path}: rode `echo {sha} | sudo tee {path}`")
        with open(path, "w") as f:
            f.write(sha + "\n")
        save_image_state(cfg, name, sha, "marcar")
        img = running_image(comp)[1] if comp["mode"] == "auto" else None
        log(f"{comp['label']}: marcado {sha[:9]} como o que está no ar" + (f" (imagem {img})" if img else ""))
        return {"result": "feito", "summary": f"marcado {sha[:9]}"}


# ---------------------------------------------------------------- fila do painel

class Lock:
    def __init__(self, path):
        self.path, self.fh = path, None

    def acquire(self):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        self.fh = open(self.path, "w")
        try:
            fcntl.flock(self.fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return True
        except OSError:
            return False


def verify_all(cfg, db, log, only=None):
    results = []
    for name, comp in cfg["components"].items():
        if only and name != only:
            continue
        repo = Repo(cfg, name, comp)
        try:
            st = component_status(cfg, name, repo)
        except Exception as e:
            st = {"component": name, "label": comp["label"], "repo": github_url(comp["repo"]) or comp["repo"],
                  "branch": comp["branch"], "live_commit": None, "live_since": 0, "main_commit": None, "main_at": 0,
                  "pending_count": 0, "pending": None, "state": "erro", "message": str(e)[:500]}
        results.append(st)
        if db:
            save_status(db, st, comp["mode"] == "auto" and st["state"] == "pendente")
    if db:
        db.exec(f"UPDATE deploy_agent SET checked_at = {now()} WHERE id = 1")
    return results


def heartbeat(db, busy=None):
    db.exec("INSERT INTO deploy_agent (id, seen_at, version, host, busy) VALUES "
            f"(1, {now()}, {q(VERSION)}, {q(socket.gethostname()[:64])}, {q(busy)}) "
            "ON DUPLICATE KEY UPDATE seen_at = VALUES(seen_at), version = VALUES(version), host = VALUES(host), "
            "busy = VALUES(busy)")


def claim_next(db):
    rows = db.rows("SELECT id, component, action, IFNULL(commit_sha, '') FROM deploy_requests "
                   "WHERE status = 'na_fila' ORDER BY id LIMIT 1")
    if not rows:
        return None
    rid, comp, action, sha = rows[0]
    got = db.rows(f"UPDATE deploy_requests SET status = 'rodando', started_at = {now()} "
                  f"WHERE id = {int(rid)} AND status = 'na_fila'; SELECT ROW_COUNT()")
    if not got or got[-1][0] != "1":
        return None
    return {"id": int(rid), "component": comp, "action": action, "commit": sha or None}


def finish(db, rid, status, summary, log):
    log.flush()
    db.exec(f"UPDATE deploy_requests SET status = {q(status)}, finished_at = {now()}, "
            f"summary = {q((summary or '')[:500])}, log = {q(log.text())} WHERE id = {int(rid)}")


def queue(cfg):
    lock = Lock(os.path.join(cfg["deploy_dir"], "deploy.lock"))
    if not lock.acquire():
        return 0  # outra execução ainda está publicando
    db = Db(cfg["db"])
    if not db.has_tables():
        print("tabelas deploy_* ainda não existem no portal (publique o site com a migração 008)", flush=True)
        return 0
    # pedidos que ficaram 'rodando' de uma execução que morreu (VM reiniciou no meio)
    db.exec(f"UPDATE deploy_requests SET status = 'falhou', finished_at = {now()}, "
            f"summary = 'o agente parou no meio (VM reiniciou?): confira o servidor e o log em releases/' "
            f"WHERE status = 'rodando'")
    heartbeat(db)
    last = db.rows("SELECT checked_at FROM deploy_agent WHERE id = 1")
    last_check = int(last[0][0]) if last and last[0][0] not in ("NULL", "") else 0
    did_check = False
    while True:
        req = claim_next(db)
        if not req:
            break
        heartbeat(db, busy=f"{req['action']} {req['component']}")
        log = Log(db, req["id"])
        log(f"pedido #{req['id']}: {req['action']} {req['component']} {(req['commit'] or '')[:9]}")
        status, summary = "falhou", ""
        try:
            if req["component"] not in cfg["components"] and req["action"] != "verificar":
                raise DeployError(f"parte desconhecida: {req['component']}")
            d = Deployer(cfg, log, origin=f"pedido #{req['id']} do painel")
            if req["action"] == "publicar":
                res = run_action(d, "publicar", req["component"], lambda: d.publish(req["component"], req["commit"]))
            elif req["action"] == "voltar":
                res = run_action(d, "voltar", req["component"], lambda: d.rollback(req["component"]))
            elif req["action"] == "verificar":
                verify_all(cfg, db, log)
                did_check = True
                res = {"result": "feito", "summary": "verificado"}
            else:
                raise DeployError(f"ação desconhecida: {req['action']}")
            status, summary = res["result"], res["summary"]
        except DeployError as e:
            log(f"PAROU: {e}")
            summary = str(e).splitlines()[0][:500]
        except Exception as e:
            log("ERRO: " + traceback.format_exc())
            summary = f"erro inesperado: {e}"[:500]
        finish(db, req["id"], status, summary, log)
        if req["action"] in ("publicar", "voltar"):
            verify_all(cfg, db, log, only=req["component"])
        heartbeat(db)
    if not did_check and now() - last_check >= cfg["check_interval"]:
        verify_all(cfg, db, Log())
    heartbeat(db)
    return 0


# ---------------------------------------------------------------- terminal

def print_status(results):
    for st in results:
        print(f"\n== {st['label']} ({st['component']}) — {st['repo']} {st['branch']}")
        print(f"   no ar:  {(st['live_commit'] or '?')[:9]}   main: {(st['main_commit'] or '?')[:9]}   estado: {st['state']}")
        if st.get("message"):
            print(f"   {st['message']}")
        p = st.get("pending") or {}
        for c in p.get("commits", []):
            pr = f" (PR #{c['pr']})" if c.get("pr") else ""
            print(f"   - {c['short']} {c['title']}{pr}")
        if p.get("more"):
            print(f"   ... e mais {p['more']}")
        ch = p.get("changes") or {}
        if ch.get("cpp"):
            print("   muda C++: o build demora mais")
        if ch.get("migrations"):
            print(f"   migrações: {', '.join(ch['migrations'])}")


# Limpeza (07/12, pedido do Thiago): cada publicação deixava container -old-, pasta .prev-,
# imagem :deploy- e cache de build para sempre (52 containers e 86 pastas em 10 dias).
# Fica sempre o que o "voltar" usa: as `keep_versions` mais novas de cada parte.

def pick_old(names, keep):
    """Mais novos primeiro (os nomes terminam com o carimbo AAAAMMDDTHHMMSSZ); devolve o resto."""
    return sorted(names, reverse=True)[max(0, keep):]


def pick_old_by_mtime(paths, keep):
    return sorted(paths, key=lambda p: os.path.getmtime(p), reverse=True)[max(0, keep):]


def cleanup(cfg, log, only=None):
    keep = int(cfg.get("keep_versions", 3))
    removed = {"containers": 0, "dirs": 0, "images": 0}
    names = run(["docker", "ps", "-a", "--format", "{{.Names}}"], check=False).split()
    for name, comp in cfg["components"].items():
        if only and name != only:
            continue
        if comp.get("mode") != "auto" or "container" not in comp:
            continue  # cliente web: publicado por tools/publicar.sh, sem container (limpo por extra_prev_dirs)
        base = comp["container"]
        for suffix in ("-old-", "-bad-"):
            for c in pick_old([n for n in names if n.startswith(base + suffix)], keep):
                if run(["docker", "rm", c], check=False) is not None:
                    removed["containers"] += 1
        parent, leaf = os.path.split(comp["live_dir"])
        if os.path.isdir(parent):
            for suffix in (".prev-", ".bad-"):
                dirs = [os.path.join(parent, d) for d in os.listdir(parent) if d.startswith(leaf + suffix)]
                for d in pick_old_by_mtime(dirs, keep):
                    shutil.rmtree(d, ignore_errors=True)
                    removed["dirs"] += 1
            for d in os.listdir(parent):
                if d.startswith(leaf + ".new-"):
                    shutil.rmtree(os.path.join(parent, d), ignore_errors=True)
                    removed["dirs"] += 1
        # imagens :deploy- desta parte que nenhum container (atual, -old-, -bad-) usa mais
        used = set(run(["docker", "ps", "-a", "--format", "{{.Image}}"], check=False).split())
        images = run(["docker", "images", "--format", "{{.Repository}}:{{.Tag}}"], check=False).split()
        for img in images:
            if img.startswith(comp["image"] + ":deploy-") and img not in used:
                run(["docker", "rmi", img], check=False)
                removed["images"] += 1
    # pastas de versões anteriores publicadas fora do gerivia-deploy (cliente: tools/publicar.sh)
    for live in cfg.get("extra_prev_dirs", []):
        parent, leaf = os.path.split(live)
        if os.path.isdir(parent):
            dirs = [os.path.join(parent, d) for d in os.listdir(parent) if d.startswith(leaf + ".prev-")]
            failed = [os.path.join(parent, d) for d in os.listdir(parent) if d.startswith(leaf + ".failed-")]
            for d in pick_old_by_mtime(dirs, keep) + failed:
                if not os.path.isdir(d):
                    continue
                if os.access(parent, os.W_OK):
                    shutil.rmtree(d, ignore_errors=True)
                else:  # /var/www é do root: o timer roda como opc, que tem sudo sem senha
                    run(["sudo", "-n", "rm", "-rf", d], check=False)
                removed["dirs"] += 1
    # cache de build e backups do banco antigos
    run(["docker", "builder", "prune", "-f", "--filter", "until=%dh" % int(cfg.get("build_cache_hours", 72))], check=False, timeout=1800)
    bdir, keep_b = cfg.get("backups_dir"), int(cfg.get("keep_backups", 30))
    if bdir and os.path.isdir(bdir):
        files = [os.path.join(bdir, f) for f in os.listdir(bdir) if f.startswith("gerivia-mariadb-") and f.endswith(".sql.gz")]
        min_age = time.time() - 86400 * int(cfg.get("keep_backups_days", 14))
        for f in pick_old_by_mtime(files, keep_b):
            if os.path.getmtime(f) < min_age:  # além dos mais novos E com mais de 14 dias
                os.remove(f)
                removed["backups"] = removed.get("backups", 0) + 1
    log("limpeza: %d containers, %d pastas, %d imagens, %d backups antigos removidos (ficam as %d versões mais novas)"
        % (removed["containers"], removed["dirs"], removed["images"], removed.get("backups", 0), keep))
    return removed


def main(argv):
    args = [a for a in argv if not a.startswith("--")]
    force = "--forcar" in argv
    if not args or args[0] in ("-h", "ajuda", "help"):
        print(__doc__)
        return 0
    cfg = load_config()
    cmd = args[0]
    if cmd == "fila":
        return queue(cfg)
    if cmd in ("status", "verificar"):
        db = None
        if cmd == "verificar":
            db = Db(cfg["db"])
            if not db.has_tables():
                print("(tabelas deploy_* ainda não existem: só mostro aqui)")
                db = None
        print_status(verify_all(cfg, db, Log()))
        return 0
    if cmd == "avisar":
        text = " ".join(argv[1:]).strip()
        if not text:
            print("uso: gerivia-deploy avisar <texto>")
            return 2
        return 0 if Notifier(cfg, Log()).__call__(text[:1000]) else 1
    if cmd == "limpar":
        lock = Lock(os.path.join(cfg["deploy_dir"], "deploy.lock"))
        # publicação rodando: espera até 30 min em vez de falhar (o timer só roda 1x por dia)
        deadline = time.time() + 1800
        while not lock.acquire():
            if time.time() > deadline:
                print("uma publicação está rodando há mais de 30 min (deploy.lock): limpo amanhã")
                return 1
            time.sleep(30)
        cleanup(cfg, Log())
        return 0
    if cmd not in ("publicar", "voltar", "marcar", "env") or len(args) < 2 or args[1] not in cfg["components"]:
        print(__doc__)
        return 2
    lock = Lock(os.path.join(cfg["deploy_dir"], "deploy.lock"))
    if not lock.acquire():
        print("outra publicação está rodando agora (deploy.lock)")
        return 1
    log = Log()
    d = Deployer(cfg, log, force=force)
    try:
        if cmd == "publicar":
            res = run_action(d, "publicar", args[1], lambda: d.publish(args[1], args[2] if len(args) > 2 else None))
            if res.get("result") == "feito":
                try:
                    cleanup(cfg, log, only=args[1])
                except Exception as e:  # limpeza nunca derruba uma publicação que deu certo
                    log(f"limpeza falhou (a publicação está ok): {e}")
        elif cmd == "voltar":
            res = run_action(d, "voltar", args[1], lambda: d.rollback(args[1]))
        elif cmd == "env":
            res = run_action(d, "env", args[1], lambda: d.apply_env(args[1]))
        else:
            if len(args) < 3:
                print("uso: gerivia-deploy marcar <comp> <commit> [--forcar]")
                return 2
            res = d.mark(args[1], args[2])
    except DeployError as e:
        log(f"PAROU: {e}")
        return 1
    db = Db(cfg["db"])
    if db.has_tables():
        verify_all(cfg, db, Log(), only=args[1])
    return 0 if res["result"] == "feito" else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
