"""Ponta a ponta com docker e MariaDB de verdade (não toca em produção).

Precisa de: docker, a imagem nginx:1.27-alpine, um MariaDB numa rede docker e a migração do site.
  GDEPLOY_DB=gdeploy-db GDEPLOY_DB_PASS=teste GDEPLOY_NET=gdeploy-test \
  GDEPLOY_MIGRATION=../gerivia-site/migrations/008_publicacoes.sql \
  python3 -m unittest discover -s gerivia/deploy/tests -p 'test_e2e.py' -v

Simula o site: um "GitHub" local (repositório bare), uma pasta no ar e um container nginx que escreve
"Gerivia no ar" ao subir. Cobre: sem base, marcar, verificar (pendente, PR), pedido do painel pela fila,
publicação que não sobe e volta sozinha, pasta mexida à mão, voltar e divergência com a main.
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "..", "gerivia_deploy.py")
DB = os.environ.get("GDEPLOY_DB")
NET = os.environ.get("GDEPLOY_NET", "bridge")
PW = os.environ.get("GDEPLOY_DB_PASS", "teste")
MIGRATION = os.environ.get("GDEPLOY_MIGRATION")
NAME = "gdeploy-e2e-site"
DBNAME = "gdeploy_portal"


def sh(*cmd, cwd=None, check=True, input=None):
    p = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, input=input)
    out = p.stdout.decode()
    if check and p.returncode:
        raise AssertionError(f"{cmd}: {out}")
    return out


def sql(q):
    return sh("docker", "exec", "-i", "-e", f"MYSQL_PWD={PW}", DB, "mariadb", "-uroot", "-N", "-B", DBNAME,
              input=q.encode())


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def page(port):
    for _ in range(20):
        try:
            return urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=2).read().decode().strip()
        except Exception:
            time.sleep(0.5)
    return None


@unittest.skipUnless(DB and MIGRATION and shutil.which("docker"), "defina GDEPLOY_DB e GDEPLOY_MIGRATION")
class EndToEnd(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="gdeploy-e2e-")
        t = cls.tmp
        cls.port = free_port()
        cls.bare = os.path.join(t, "github", "site.git")
        cls.work = os.path.join(t, "work")
        cls.live = os.path.join(t, "live", "site")
        sh("git", "init", "-q", "--bare", "-b", "main", cls.bare)
        sh("git", "init", "-q", "-b", "main", cls.work)
        for k, v in (("user.email", "t@t"), ("user.name", "Teste")):
            sh("git", "config", k, v, cwd=cls.work)
        cls.c1 = cls.commit("v1", "primeira versão")
        # pasta no ar = c1 (como o deploy antigo deixou) e o container rodando com ela
        os.makedirs(cls.live)
        sh("sh", "-c", f"git -C {cls.work} archive {cls.c1} | tar -x -C {cls.live}")
        sh("docker", "rm", "-f", NAME, check=False)
        sh("docker", "build", "-q", "-t", "e2e-site:inicial", cls.live)
        sh("docker", "run", "-d", "--name", NAME, "--network", NET, "--restart", "unless-stopped",
           "-p", f"127.0.0.1:{cls.port}:80", "-e", "FOO=bar", "e2e-site:inicial")
        assert page(cls.port) == "v1"
        sh("docker", "exec", "-i", "-e", f"MYSQL_PWD={PW}", DB, "mariadb", "-uroot",
           input=f"DROP DATABASE IF EXISTS {DBNAME}; CREATE DATABASE {DBNAME};".encode())
        sql(open(MIGRATION).read())
        env_file = os.path.join(t, "gerivia.env")
        open(env_file, "w").write(f"MARIADB_ROOT_PASSWORD='{PW}'\n")
        cls.cfg = os.path.join(t, "deploy", "config.json")
        os.makedirs(os.path.dirname(cls.cfg))
        json.dump({
            "deploy_dir": os.path.join(t, "deploy"), "releases_dir": os.path.join(t, "releases"),
            "check_interval": 0, "min_free_gb": 0, "busy_check": False, "telegram": False,
            "backup_cmd": ["sh", "-c", "echo backup em /tmp/e2e-backup.sql.gz"],
            "db": {"container": DB, "database": DBNAME, "env_file": env_file},
            "components": {"site": {
                "label": "Site", "repo": cls.bare, "branch": "main", "mode": "auto", "live_dir": cls.live,
                "dockerfile": "Dockerfile", "container": NAME, "image": "e2e-site", "stop_timeout": 5,
                "ready_log": "Gerivia no ar", "ready_http": f"http://127.0.0.1:{cls.port}/", "ready_timeout": 20,
            }},
        }, open(cls.cfg, "w"))

    @classmethod
    def tearDownClass(cls):
        out = sh("docker", "ps", "-a", "--format", "{{.Names}}", check=False)
        for n in out.split():
            if n.startswith(NAME):
                sh("docker", "rm", "-f", n, check=False)
        imgs = sh("docker", "images", "--format", "{{.Repository}}:{{.Tag}}", "e2e-site", check=False).split()
        if imgs:
            sh("docker", "rmi", "-f", *imgs, check=False)
        shutil.rmtree(cls.tmp, ignore_errors=True)

    @classmethod
    def commit(cls, text, msg, fail=False):
        cmd = '["sh", "-c", "exit 3"]' if fail else \
            '["sh", "-c", "echo Gerivia no ar; exec nginx -g \'daemon off;\'"]'
        open(os.path.join(cls.work, "Dockerfile"), "w").write(
            f"FROM nginx:1.27-alpine\nCOPY index.html /usr/share/nginx/html/index.html\nCMD {cmd}\n")
        open(os.path.join(cls.work, "index.html"), "w").write(text + "\n")
        sh("git", "add", "-A", cwd=cls.work)
        sh("git", "commit", "-q", "-m", msg, cwd=cls.work)
        sh("git", "push", "-q", cls.bare, "HEAD:main", cwd=cls.work)
        return sh("git", "rev-parse", "HEAD", cwd=cls.work).strip()

    def tool(self, *args, ok=True):
        p = subprocess.run([sys.executable, TOOL] + list(args), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           env={**os.environ, "GERIVIA_DEPLOY_CONFIG": self.cfg})
        out = p.stdout.decode()
        if ok is not None:
            self.assertEqual(p.returncode == 0, ok, out)
        return out

    def live_commit(self):
        return open(os.path.join(self.live, ".gerivia-commit")).read().strip()

    def row(self):
        r = sql("SELECT state, pending_count, can_apply, IFNULL(live_commit,''), IFNULL(main_commit,''), "
                "IFNULL(pending,'') FROM deploy_components WHERE component = 'site'").strip().split("\t")
        return {"state": r[0], "count": int(r[1]), "can_apply": r[2] == "1", "live": r[3], "main": r[4],
                "pending": json.loads(r[5]) if r[5] and r[5] != "NULL" else None}

    def test_fluxo(self):
        c1 = self.c1
        out = self.tool("status")
        self.assertIn("sem_base", out)

        # marcar confere a pasta: igual ao c1, passa
        self.tool("marcar", "site", c1)
        self.assertEqual(self.live_commit(), c1)

        # PR mergeado na main: o painel vê 1 commit pendente com o número do PR
        c2 = self.commit("v2", "Merge pull request #7 from eternalthiago/x")
        self.tool("verificar")
        r = self.row()
        self.assertEqual((r["state"], r["count"], r["can_apply"], r["main"]), ("pendente", 1, True, c2))
        self.assertEqual(r["pending"]["commits"][0]["pr"], 7)
        self.assertEqual(sql("SELECT IFNULL(version,'') FROM deploy_agent").strip(), "")  # só a fila dá sinal

        # pedido do painel -> fila -> publicado
        sql(f"INSERT INTO deploy_requests (component, action, commit_sha, requested_at) VALUES ('site', 'publicar', '{c2}', UNIX_TIMESTAMP())")
        self.tool("fila")
        st, summary = sql("SELECT status, summary FROM deploy_requests ORDER BY id DESC LIMIT 1").strip().split("\t")
        self.assertEqual(st, "feito", summary)
        self.assertEqual(page(self.port), "v2")
        self.assertEqual(self.live_commit(), c2)
        env = sh("docker", "inspect", "-f", "{{json .Config.Env}}", NAME)
        self.assertIn("FOO=bar", env)
        self.assertIn(f"127.0.0.1:{self.port}", sh("docker", "port", NAME))
        self.assertEqual(self.row()["state"], "em_dia")
        self.assertTrue(int(sql("SELECT seen_at FROM deploy_agent WHERE id = 1").strip()) > 0)
        log = sql("SELECT log FROM deploy_requests ORDER BY id DESC LIMIT 1")
        self.assertIn("backup: /tmp/e2e-backup.sql.gz", log)

        # versão que não sobe: volta sozinha para a v2
        c3 = self.commit("v3", "quebra o container", fail=True)
        out = self.tool("publicar", "site", ok=False)
        self.assertIn("voltando o container anterior", out)
        self.assertEqual(page(self.port), "v2")
        self.assertEqual(self.live_commit(), c2)
        self.assertEqual(sh("docker", "inspect", "-f", "{{.State.Running}}", NAME).strip(), "true")

        # alguém mexeu na pasta no ar: não publica por cima
        open(os.path.join(self.live, "index.html"), "w").write("mão\n")
        c4 = self.commit("v4", "conserta (#9)")
        out = self.tool("publicar", "site", ok=False)
        self.assertIn("Alguém publicou à mão", out)
        self.assertIn("mudou: index.html", out)
        open(os.path.join(self.live, "index.html"), "w").write("v2\n")

        # publica a v4 e depois volta para a v2
        self.tool("publicar", "site", c4)
        self.assertEqual(page(self.port), "v4")
        self.assertEqual(self.live_commit(), c4)
        out = self.tool("voltar", "site")
        self.assertIn("voltou", out)
        self.assertEqual(page(self.port), "v2")
        self.assertEqual(self.live_commit(), c2)

        # commit no ar que não está na main: divergente, sem botão
        sh("git", "checkout", "-q", "-b", "outra", c2, cwd=self.work)
        open(os.path.join(self.work, "extra.txt"), "w").write("x")
        sh("git", "add", "-A", cwd=self.work)
        sh("git", "commit", "-q", "-m", "só numa branch", cwd=self.work)
        sh("git", "push", "-q", self.bare, "HEAD:outra", cwd=self.work)
        x = sh("git", "rev-parse", "HEAD", cwd=self.work).strip()
        self.tool("marcar", "site", x, "--forcar")
        self.tool("verificar")
        r = self.row()
        self.assertEqual((r["state"], r["can_apply"]), ("divergente", False))
        out = self.tool("publicar", "site", ok=False)
        self.assertIn("faça o merge", out)

        # alguém publica à mão uma imagem própria (como os codex-* em 28/11): o painel tem que perceber e travar
        sh("git", "checkout", "-q", "main", cwd=self.work)
        c5 = self.commit("manual", "o que foi publicado à mão, trazido para o git (#30)")
        manual = os.path.join(self.tmp, "manual")
        sh("sh", "-c", f"mkdir -p {manual} && git -C {self.work} archive {c5} | tar -x -C {manual}")
        sh("docker", "build", "-q", "-t", "e2e-site:feito-a-mao", manual)
        self.tool("marcar", "site", c2, "--forcar")  # base de volta na main, com a imagem do painel no ar
        sh("docker", "stop", "-t", "2", NAME)
        sh("docker", "rename", NAME, NAME + "-antes-da-mao")
        sh("docker", "run", "-d", "--name", NAME, "--network", NET, "-p", f"127.0.0.1:{self.port}:80",
           "e2e-site:feito-a-mao")
        self.assertEqual(page(self.port), "manual")
        self.tool("verificar")
        r = self.row()
        self.assertEqual((r["state"], r["can_apply"]), ("divergente", False))
        msg = sql("SELECT message FROM deploy_components WHERE component = 'site'")
        self.assertIn("e2e-site:feito-a-mao", msg)
        self.assertIn("publicou à mão", msg)
        out = self.tool("publicar", "site", ok=False)
        self.assertIn("publicou à mão", out)
        self.assertEqual(page(self.port), "manual", "não pode ter trocado o container")
        # marcar sem --forcar recusa (a pasta é o c2); com --forcar troca a pasta e registra a imagem no ar
        out = self.tool("marcar", "site", c5, ok=False)
        self.assertIn("--forcar", out)
        out = self.tool("marcar", "site", c5, "--forcar")
        self.assertIn("e2e-site:feito-a-mao", out)
        self.assertEqual(open(os.path.join(self.live, "index.html")).read().strip(), "manual")
        self.assertEqual(self.live_commit(), c5)
        self.tool("verificar")
        self.assertEqual(self.row()["state"], "em_dia")
        # e o painel volta a publicar normalmente
        c6 = self.commit("v6", "depois de tudo (#31)")
        self.tool("verificar")
        self.assertEqual((self.row()["state"], self.row()["can_apply"]), ("pendente", True))
        self.tool("publicar", "site")
        self.assertEqual(page(self.port), "v6")
        self.tool("verificar")
        self.assertEqual(self.row()["state"], "em_dia")


if __name__ == "__main__":
    unittest.main()
