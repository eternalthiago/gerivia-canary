---
description: Roda os testes Lua do Gerivia (sem servidor) e os do gerivia-deploy
---
Rode, a partir da raiz do repositório, cada teste listado na seção "Testes" do `GERIVIA.md` com o luajit
no Docker (o PC não tem luajit):

`docker run --rm -v "$PWD":/w -w /w nickblah/luajit:2.1-beta luajit gerivia/tests/<arquivo>.lua data/scripts`

(`run_tests.lua` recebe `data/scripts/lib`.) Os testes com banco rodam só as regras sem `GERIVIA_TEST_DB`.
Depois: `python3 -m unittest discover -s gerivia/deploy/tests -p test_unit.py`.

Responda em português, curto: quantos passaram, quais falharam e a primeira linha de erro de cada um.
Se $ARGUMENTS tiver nomes de testes, rode só esses.
