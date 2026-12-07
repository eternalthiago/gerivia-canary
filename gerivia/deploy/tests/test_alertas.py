"""Testes dos alertas, sem docker nem rede: python3 -m unittest discover -s gerivia/deploy/tests -p 'test_alertas.py'"""
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "alertas"))
import alertas as al  # noqa: E402

P = al.Problema


class Decidir(unittest.TestCase):
    def test_avisa_uma_vez_repete_e_resolve(self):
        msgs, st = al.decidir([P("x", "Jogo lento")], {}, 1000)
        self.assertEqual(len(msgs), 1)
        self.assertTrue(msgs[0].startswith("🔴"))
        msgs, st = al.decidir([P("x", "Jogo lento")], st, 1060)
        self.assertEqual(msgs, [])
        msgs, st = al.decidir([P("x", "Jogo lento")], st, 1000 + 31 * 60)
        self.assertEqual(len(msgs), 1)
        self.assertIn("continua há 31 min", msgs[0])
        msgs, st = al.decidir([], st, 1000 + 40 * 60)
        self.assertEqual(len(msgs), 1)
        self.assertIn("resolvido (40 min)", msgs[0])
        self.assertEqual(st["ativos"], {})

    def test_depois_espera_rodadas_seguidas(self):
        msgs, st = al.decidir([P("h", "site fora", depois=2)], {}, 0)
        self.assertEqual(msgs, [])
        # sumiu antes de avisar: nada de "resolvido"
        msgs, st = al.decidir([], st, 60)
        self.assertEqual(msgs, [])
        msgs, st = al.decidir([P("h", "site fora", depois=2)], st, 120)
        msgs, st = al.decidir([P("h", "site fora", depois=2)], st, 180)
        self.assertEqual(len(msgs), 1)

    def test_evento_sem_resolvido_nem_repeticao(self):
        msgs, st = al.decidir([P("e1", "Publicação falhou", evento=True)], {}, 0)
        self.assertEqual(len(msgs), 1)
        msgs, st = al.decidir([P("e1", "Publicação falhou", evento=True)], st, 3600)
        self.assertEqual(msgs, [])
        msgs, st = al.decidir([], st, 4000)
        self.assertEqual(msgs, [])

    def test_juntar(self):
        msgs = [f"🔴 Gerivia: a{i}\ndetalhe" for i in range(12)]
        out = al.juntar(msgs, 8)
        self.assertEqual(len(out), 8)
        self.assertIn("mais 5 avisos", out[-1])
        self.assertNotIn("detalhe", out[-1])


class Leitores(unittest.TestCase):
    LOG = (
        "[2026-12-07 17:03:00.807] [warning] Dispatcher sustained player-visible backlog: state=emergency, "
        "onlinePlayers=213, controlLatency=7177411 us, slice=500 us\n"
        "[2026-12-07 17:03:01.000] [warning] Dispatcher sustained player-visible backlog: state=warning, controlLatency=250000 us\n"
        "[2026-12-07 17:03:02.000] [error] algo\n"
        "[2026-12-07 17:03:03.000] [info] [Carga] jogadores=1\n"
    )

    def test_contar_log(self):
        self.assertEqual(al.contar_log(self.LOG), (1, 1))
        self.assertEqual(al.maior_atraso_ms(self.LOG), 7177)
        self.assertEqual(al.maior_atraso_ms("nada"), 0)

    def test_env(self):
        env = al.ler_env("# x\nTELEGRAM_BOT_TOKEN='abc:1'\nTELEGRAM_CHAT_ID=-100\nVAZIO=\nlixo\n")
        self.assertEqual(env["TELEGRAM_BOT_TOKEN"], "abc:1")
        self.assertEqual(env["TELEGRAM_CHAT_ID"], "-100")

    def test_vigia(self):
        txt = ("2026-12-05 17:48:30 jogo sem resposta (1/3)\n"
               "2026-12-05 17:50:30 reiniciando gerivia-canary\n"
               "2026-12-05 17:48:30 ponte WebSocket na porta 7271 sem resposta\n")
        ev = al.linhas_vigia(txt)
        self.assertEqual([e[0] for e in ev], ["vigia-reinicio", "vigia-ponte"])
        self.assertEqual(ev[0][2], "2026-12-05 17:50:30")


class Arquivos(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()
        self.cfg = dict(al.PADRAO, releases=os.path.join(self.d, "rel"), backups=os.path.join(self.d, "bk"),
                        vigia_log=os.path.join(self.d, "vigia.log"))
        os.makedirs(self.cfg["releases"])
        os.makedirs(self.cfg["backups"])

    def release(self, nome, result, comp="server"):
        p = os.path.join(self.cfg["releases"], nome)
        os.makedirs(p)
        json.dump({"component": comp, "to_commit": "abcdef1234567", "result": result}, open(os.path.join(p, "info.json"), "w"))

    def test_publicacoes(self):
        self.release("deploy-20261201T000000Z-server", "desfeito")
        st = {}
        self.assertEqual(al.conf_publicacoes(self.cfg, st), [])  # histórico não avisa
        self.release("deploy-20261207T000000Z-site", "trocando", "site")
        self.assertEqual(al.conf_publicacoes(self.cfg, st), [])  # ainda publicando
        json.dump({"component": "site", "to_commit": "abcdef1234567", "result": "desfeito"},
                  open(os.path.join(self.cfg["releases"], "deploy-20261207T000000Z-site", "info.json"), "w"))
        probs = al.conf_publicacoes(self.cfg, st)
        self.assertEqual(len(probs), 1)
        self.assertIn("site abcdef123 não subiu", probs[0].titulo)
        self.assertEqual(al.conf_publicacoes(self.cfg, st), [])  # não repete

    def test_backup(self):
        self.assertEqual(al.conf_backup(self.cfg, 0)[0].chave, "backup")
        f = os.path.join(self.cfg["backups"], "a.sql.gz")
        open(f, "w").close()
        os.utime(f, (1000, 1000))
        self.assertEqual(al.conf_backup(self.cfg, 1000 + 3600), [])
        self.assertIn("27 h", al.conf_backup(self.cfg, 1000 + 27 * 3600)[0].titulo)

    def test_vigia_log_comeca_do_fim(self):
        st = {}
        open(self.cfg["vigia_log"], "w").write("2026-12-05 17:50:30 reiniciando gerivia-canary\n")
        self.assertEqual(al.conf_vigia(self.cfg, st), [])
        open(self.cfg["vigia_log"], "a").write("2026-12-07 10:00:00 reiniciando gerivia-canary\n")
        probs = al.conf_vigia(self.cfg, st)
        self.assertEqual(len(probs), 1)
        self.assertTrue(probs[0].evento)
        self.assertEqual(al.conf_vigia(self.cfg, st), [])


class Containers(unittest.TestCase):
    def test_reinicio_sozinho_e_deploy(self):
        respostas = {}
        al_sh = al.sh
        al.sh = lambda args, timeout=20: (0, respostas[args[-1]])
        try:
            cfg = dict(al.PADRAO, containers=["gerivia-canary"])
            st = {}
            respostas["gerivia-canary"] = "running 0 aaaaaaaaaaaaaaaa"
            self.assertEqual(al.conf_containers(cfg, st), [])
            respostas["gerivia-canary"] = "running 1 aaaaaaaaaaaaaaaa"
            probs = al.conf_containers(cfg, st)
            self.assertEqual(len(probs), 1)
            self.assertTrue(probs[0].evento)
            # publicação: container novo (outro id) não é "caiu"
            respostas["gerivia-canary"] = "running 0 bbbbbbbbbbbbbbbb"
            self.assertEqual(al.conf_containers(cfg, st), [])
            respostas["gerivia-canary"] = "exited 0 bbbbbbbbbbbbbbbb"
            self.assertIn("parado", al.conf_containers(cfg, st)[0].titulo)
        finally:
            al.sh = al_sh


class Painel(unittest.TestCase):
    def test_linhas_do_log(self):
        st = {}
        al.guardar_linhas(st, "[info] a\n[warning] lento\n[error] x\n", 1000)
        self.assertEqual([l for _, l in st["log"]], ["[warning] lento", "[error] x"])
        al.guardar_linhas(st, "[error] x\n[error] y\n", 1060)  # janela de 70 s repete linhas
        self.assertEqual(len(st["log"]), 3)
        al.guardar_linhas(st, "", 1000 + 1801)
        self.assertEqual(len(st["log"]), 1)  # só a de 1060 sobra (30 min)

    def test_resumo_sem_dados_pessoais_no_formato(self):
        cfg = dict(al.PADRAO, discos=[tempfile.gettempdir()], backups=tempfile.mkdtemp(), releases=tempfile.mkdtemp(), servicos=[])
        st = {"ativos": {"x": {"titulo": "Jogo lento", "desde": 5, "avisado": 9}}, "log": [[1, "[error] y"]]}
        r = al.resumo_vm(cfg, st, 100)
        self.assertEqual(r["alertas"], [{"titulo": "Jogo lento", "desde": 5, "avisado": True}])
        self.assertIsNone(r["backup_horas"])
        self.assertEqual(r["log"], [{"t": 1, "linha": "[error] y"}])
        self.assertIn("usado_pct", r["discos"][tempfile.gettempdir()])
        self.assertEqual(al.sql_texto("é'"), "CONVERT(X'c3a927' USING utf8mb4)")


if __name__ == "__main__":
    unittest.main()
