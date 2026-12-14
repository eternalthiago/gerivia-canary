"""Testes sem docker: python3 -m unittest discover -s gerivia/deploy/tests -p 'test_unit.py'"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import gerivia_deploy as gd  # noqa: E402


class Quote(unittest.TestCase):
    def test_literals(self):
        self.assertEqual(gd.q(None), "NULL")
        self.assertEqual(gd.q(5), "5")
        self.assertEqual(gd.q(True), "1")
        self.assertEqual(gd.q(""), "''")
        s = "a'; DROP TABLE x; -- \\ ç"
        lit = gd.q(s)
        self.assertNotIn("'; DROP", lit)
        self.assertEqual(bytes.fromhex(lit.split("X'")[1].split("'")[0]).decode(), s)


class RestartNotice(unittest.TestCase):
    def setUp(self):
        self.calls, self.sleeps, self.logs = [], [], []
        self._run, self._sleep = gd.run, gd.time.sleep
        gd.run = lambda cmd, **kw: self.calls.append(cmd) or ""
        gd.time.sleep = lambda s: self.sleeps.append(s)

    def tearDown(self):
        gd.run, gd.time.sleep = self._run, self._sleep

    def test_avisa_e_espera(self):
        comp = {"restart_notice_file": "/tmp/gerivia-reiniciando", "restart_notice_wait": 3}
        self.assertTrue(gd.restart_notice(comp, "gerivia-canary", self.logs.append))
        self.assertEqual(self.calls, [["docker", "exec", "gerivia-canary", "sh", "-c",
                                       "echo update > /tmp/gerivia-reiniciando"]])
        self.assertEqual(self.sleeps, [3])

    def test_sem_config_nao_faz_nada(self):
        self.assertFalse(gd.restart_notice({}, "gerivia-site", self.logs.append))
        self.assertEqual(self.calls, [])

    def test_falha_nao_impede_publicar(self):
        def boom(cmd, **kw):
            raise gd.DeployError("container parado")
        gd.run = boom
        self.assertFalse(gd.restart_notice({"restart_notice_file": "/tmp/x"}, "c", self.logs.append))
        self.assertEqual(self.sleeps, [])
        self.assertIn("não foi", self.logs[-1])

    def test_padrao_so_no_servidor(self):
        import json
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump({"components": {"server": {}, "site": {}}}, f)
        try:
            cfg = gd.load_config(f.name)
        finally:
            os.unlink(f.name)
        self.assertEqual(cfg["components"]["server"]["restart_notice_file"], "/tmp/gerivia-reiniciando")
        self.assertNotIn("restart_notice_file", cfg["components"]["site"])


class Pr(unittest.TestCase):
    def test_numbers(self):
        def pr(t):
            for r in gd.PR_RES:
                m = r.search(t)
                if m:
                    return int(m.group(1))
        self.assertEqual(pr("Merge pull request #16 from eternalthiago/x"), 16)
        self.assertEqual(pr("Bot: guerra (#21)"), 21)
        self.assertIsNone(pr("fix: daily reward"))


class Tree(unittest.TestCase):
    def test_diff_and_ignore(self):
        a, b = tempfile.mkdtemp(), tempfile.mkdtemp()
        for root in (a, b):
            os.makedirs(os.path.join(root, "data/x"))
            open(os.path.join(root, "data/x/same.lua"), "w").write("1")
        open(os.path.join(a, "data/x/mudou.lua"), "w").write("antes")
        open(os.path.join(b, "data/x/mudou.lua"), "w").write("depois")
        open(os.path.join(a, "so-no-commit.txt"), "w").write("")
        os.makedirs(os.path.join(b, "docker"))
        open(os.path.join(b, "docker/.env"), "w").write("SEGREDO=1")
        open(os.path.join(b, ".gerivia-commit"), "w").write("abc")
        only_a, only_b, changed = gd.tree_diff(a, b, [".gerivia-commit", "docker/.env"])
        self.assertEqual(only_a, ["so-no-commit.txt"])
        self.assertEqual(only_b, [])
        self.assertEqual(changed, ["data/x/mudou.lua"])
        _, only_b, _ = gd.tree_diff(a, b, [".gerivia-commit"])
        self.assertEqual(only_b, ["docker/.env"])


class CreateBody(unittest.TestCase):
    def test_keeps_run_options_not_image_defaults(self):
        before = {
            "Id": "0123456789abcdef", "Name": "/gerivia-site", "Image": "sha256:old",
            "Config": {"Image": "gerivia-site:old", "Hostname": "0123456789ab", "Cmd": ["node", "src/server.js"],
                       "WorkingDir": "/app", "Env": ["PATH=/usr/bin", "NODE_ENV=production", "PORT=3000"],
                       "Labels": {"from.image": "1", "extra": "x"}, "ExposedPorts": {"3000/tcp": {}}},
            "HostConfig": {"PortBindings": {"3000/tcp": [{"HostIp": "127.0.0.1", "HostPort": "3000"}]},
                           "RestartPolicy": {"Name": "unless-stopped"}},
            "NetworkSettings": {"Networks": {"gerivia-net": {"Aliases": ["gerivia-site", "0123456789ab"]}}},
        }
        img = {"Cmd": ["node", "src/server.js"], "WorkingDir": "/app", "Env": ["PATH=/usr/bin", "NODE_ENV=production"],
               "Labels": {"from.image": "1"}, "ExposedPorts": {"3000/tcp": {}}}
        body = gd.container_create_body(before, img, "gerivia-site:new")
        self.assertEqual(body["Image"], "gerivia-site:new")
        self.assertNotIn("Cmd", body)
        self.assertNotIn("WorkingDir", body)
        self.assertNotIn("Hostname", body)
        self.assertEqual(body["Env"], ["PORT=3000"])
        self.assertEqual(body["Labels"], {"extra": "x"})
        self.assertIsNone(body["ExposedPorts"])
        self.assertEqual(body["HostConfig"]["RestartPolicy"]["Name"], "unless-stopped")
        self.assertEqual(body["NetworkingConfig"]["EndpointsConfig"]["gerivia-net"]["Aliases"], ["gerivia-site"])


class EnvFile(unittest.TestCase):
    def test_parse(self):
        p = tempfile.mktemp()
        open(p, "w").write("# x\nexport A=1\nB='dois três'\nC=\"x=y\"\n")
        self.assertEqual(gd.read_env_file(p), {"A": "1", "B": "dois três", "C": "x=y"})



class Telegram(unittest.TestCase):
    def cfg(self):
        return {"telegram": True, "telegram_env": "/nao/existe",
                "components": {"server": {"label": "Servidor (Canary)"}}}

    def test_fmt_dur(self):
        self.assertEqual(gd.fmt_dur(0), "0 s")
        self.assertEqual(gd.fmt_dur(59.4), "59 s")
        self.assertEqual(gd.fmt_dur(60), "1 min")
        self.assertEqual(gd.fmt_dur(432), "7 min 12 s")
        self.assertEqual(gd.fmt_dur(3720), "1 h 2 min")

    def test_failure_never_raises_and_is_logged(self):
        lines = []
        n = gd.Notifier(self.cfg(), log=lines.append)
        self.assertFalse(n("oi"))  # sem token: não manda, não quebra
        self.assertTrue(any("Telegram" in x for x in lines))

    def test_disabled(self):
        sent = []
        cfg = self.cfg()
        cfg["telegram"] = False
        self.assertFalse(gd.Notifier(cfg, sender=sent.append)("oi"))
        self.assertEqual(sent, [])

    def deployer(self):
        sent = []
        cfg = self.cfg()
        d = gd.Deployer(cfg, log=lambda *a, **k: None, notify=gd.Notifier(cfg, sender=sent.append))
        return d, sent

    def test_end_message_has_total_time(self):
        d, sent = self.deployer()
        res = gd.run_action(d, "publicar", "server", lambda: {"result": "feito", "summary": "a -> b, fora ~20 s"})
        self.assertEqual(res["result"], "feito")
        self.assertEqual(len(sent), 1)
        self.assertIn("Publicação de Servidor (Canary) terminou em 0 s", sent[0])
        self.assertIn("fora ~20 s", sent[0])

    def test_noop_sends_nothing(self):
        d, sent = self.deployer()
        gd.run_action(d, "publicar", "server", lambda: {"result": "feito", "summary": "x", "noop": True})
        self.assertEqual(sent, [])

    def test_stop_is_reported_and_reraised(self):
        d, sent = self.deployer()

        def boom():
            raise gd.DeployError("build falhou (nada saiu do ar):\nlinha 2")
        with self.assertRaises(gd.DeployError):
            gd.run_action(d, "publicar", "server", boom)
        self.assertEqual(len(sent), 1)
        self.assertIn("parou depois de", sent[0])
        self.assertIn("build falhou", sent[0])
        self.assertNotIn("linha 2", sent[0])

    def test_undone_is_not_success(self):
        d, sent = self.deployer()
        gd.run_action(d, "publicar", "server", lambda: {"result": "desfeito", "summary": "não subiu"})
        self.assertIn("sem dar certo", sent[0])

if __name__ == "__main__":
    unittest.main()


class TestLimpeza(unittest.TestCase):
    def test_pick_old_keeps_newest(self):
        names = ["gerivia-canary-old-20261205T211642Z", "gerivia-canary-old-20261207T020939Z",
                 "gerivia-canary-old-20261206T235300Z", "gerivia-canary-old-20261207T015055Z"]
        self.assertEqual(gd.pick_old(names, 3), ["gerivia-canary-old-20261205T211642Z"])
        self.assertEqual(gd.pick_old(names, 10), [])

    def test_pick_old_by_mtime_ignores_odd_names(self):
        import tempfile, time as _t
        with tempfile.TemporaryDirectory() as tmp:
            paths = []
            for i, n in enumerate(["play.prev-venda-20261128", "play.prev-20261206-1", "play.prev-20261206-2", "play.prev-20261206-3"]):
                p = os.path.join(tmp, n)
                os.mkdir(p)
                os.utime(p, (1000 + i, 1000 + i))
                paths.append(p)
            # a mais velha pela data sai, mesmo com o nome que ordenaria por último
            self.assertEqual(gd.pick_old_by_mtime(paths, 3), [paths[0]])


class TestEnvFile(unittest.TestCase):
    def test_env_file_overrides_and_adds(self):
        before = {"Config": {"Image": "old", "Env": ["A=1", "TELEGRAM_BOT_TOKEN=velho", "PATH=/x"]},
                  "HostConfig": {}, "Name": "/gerivia-site", "Id": "abc123456789", "NetworkSettings": {"Networks": {}}}
        with tempfile.NamedTemporaryFile("w", suffix=".env", delete=False) as f:
            f.write("TELEGRAM_BOT_TOKEN=novo\nMP_ACCESS_TOKEN='x y'\n# comentário\n")
            path = f.name
        body = gd.container_create_body(before, {"Env": ["PATH=/x"]}, "new", path)
        os.unlink(path)
        self.assertIn("A=1", body["Env"])
        self.assertIn("TELEGRAM_BOT_TOKEN=novo", body["Env"])
        self.assertNotIn("TELEGRAM_BOT_TOKEN=velho", body["Env"])
        self.assertIn("MP_ACCESS_TOKEN=x y", body["Env"])
        self.assertNotIn("PATH=/x", body["Env"])

    def test_no_env_file_keeps_container_env(self):
        before = {"Config": {"Image": "old", "Env": ["A=1"]}, "HostConfig": {}, "Name": "/s", "Id": "abc123456789", "NetworkSettings": {"Networks": {}}}
        self.assertEqual(gd.container_create_body(before, {}, "new")["Env"], ["A=1"])


class CleanupClientTest(unittest.TestCase):
    """09/12: a limpeza diária quebrava com KeyError 'container' no cliente web (mode manual)."""

    def test_pula_componente_sem_container(self):
        calls = []
        orig = gd.run
        gd.run = lambda cmd, **kw: (calls.append(cmd), "")[1]
        try:
            with tempfile.TemporaryDirectory() as d:
                cfg = {"components": {"client": {"mode": "manual", "repo": "x", "branch": "main"}},
                       "backups_dir": d}
                gd.cleanup(cfg, lambda *a, **k: None)
        finally:
            gd.run = orig
        self.assertFalse(any(c[:2] in (["docker", "rm"], ["docker", "rmi"]) for c in calls))
