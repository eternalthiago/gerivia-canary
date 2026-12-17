# gerivia-server: contexto para IA

Fale sempre em português com o Thiago. Textos curtos.

## O que é
Servidor do Gerivia: fork do [Canary](https://github.com/opentibiabr/canary) (protocolo **15.25**) com os
sistemas próprios do Gerivia (hunt idle, bot no servidor, painel, mercado, boosts, missões, revezamento...).
Repositório: `eternalthiago/gerivia-server`, branch `main` = o que pode ir para produção.
Os outros repositórios: `gerivia-webclient` (cliente web) e `gerivia-site` (portal).

Leia antes de mexer:
- [`GERIVIA.md`](GERIVIA.md): mapa dos sistemas, arquivos e testes.
- [`docs/decisoes/`](docs/decisoes/README.md): decisões já tomadas (tema, menu, VIP, publicação...).
- [`docs/seguranca.md`](docs/seguranca.md) e [`docs/lgpd.md`](docs/lgpd.md).
- [`AGENTS.md`](AGENTS.md): regras do Canary para C++ (combate, callbacks, build). Valem aqui.

## Onde fica o código do Gerivia
- `data/scripts/gerivia/*.lua`: sistemas (eventos, talkactions, HUDs).
- `data/scripts/lib/gerivia_*.lua`: regras e números (`gerivia_config.lua` tem quase todos).
- `data/events/scripts/player.lua`: bônus de XP (o `EventCallback` de XP ignora o retorno).
- `gerivia/`: `docs/` (protocolos dos opcodes), `sql/`, `tests/`, `tools/`, `deploy/` (gerivia-deploy),
  `seguranca/`.
- C++ próprio em `src/` (ex.: `Game.loginBotCharacter`, `player:castSpellByWords`, `ban.cpp`,
  `iologindata.cpp`, `raids.cpp`). Mexeu em C++ = recompilar.

Canais com o cliente (extended opcode, JSON): 79 HUD lateral, 201 bot, 202 saldo, 203 painel,
204 boosts, 205 aviso de VIP, 206 aviso "vote hoje", 207 HUD de GM. Mudou mensagem? Atualize o doc em `gerivia/docs/` e o cliente junto.

## Compilar e testar
Testes Lua (sem servidor), no Docker porque o PC não tem luajit:
```bash
docker run --rm -v "$PWD":/w -w /w nickblah/luajit:2.1-beta luajit gerivia/tests/bot_mock.lua data/scripts
```
A lista completa está em `GERIVIA.md` (`run_tests.lua` recebe `data/scripts/lib`; os outros, `data/scripts`).
Testes com banco: `GERIVIA_TEST_DB=<database>` num MariaDB com `schema.sql` + `gerivia/sql/001_gerivia.sql`.
Use `/testar` (`.claude/commands/testar.md`).

gerivia-deploy: `python3 -m unittest discover -s gerivia/deploy/tests -p 'test_unit.py'`; alertas: `-p 'test_alertas.py'`.

Compilar (só quando muda C++; o PC é compartilhado, rode com `nice -n 19`):
```bash
docker build -f docker/gerivia/build/Dockerfile -t gerivia-canary:build .
```
Servidor local para testar: ver `GERIVIA.md` (seção "Testar num servidor local"). Nunca use as portas
7171/7172 de outras sessões; suba uma stack própria com outras portas.

## Padrões de código
- Lua com tab, tudo dentro de `Gerivia.*`; números em `gerivia_config.lua`, não espalhados.
- Tabela nova: `CREATE TABLE IF NOT EXISTS` em `db_setup.lua` (roda no boot) **e** em
  `gerivia/sql/001_gerivia.sql`. Sempre `DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`
  (sem o COLLATE o MariaDB 11.4 dá "Illegal mix of collations").
- SQL com `db.escapeString`; nunca concatenar texto do jogador.
- Toda mensagem do cliente é validada aqui (tipo, faixa, dono, estado). O cliente não decide nada.
- `logger.info("[Gerivia] {}", x)` precisa do `{}`; `print()` não chega ao log do Docker.
- Teste novo para regra nova (mock em `gerivia/tests/`).

## Armadilhas conhecidas
- **Ordem de carga**: a ordem dos scripts vem do sistema de arquivos (o Canary não ordena), muda de máquina
  para máquina. Nunca conte com outro `gerivia/*.lua`
  já carregado; tabela compartilhada nasce completa em todo arquivo que a cria (ex.: `boost_hud.lua` antes de `boosts.lua`); use as libs de `data/scripts/lib`.
- **`ItemType(nome)`** devolve um id só quando há nomes repetidos (`"sword"` → 5857, decorativo).
  Use ids; para "todos os ids com esse nome", percorra os ids.
- **Mensagem de opcode até ~65 KB** (65.500 bytes): acima disso o Canary descarta ("NetworkMessage size
  is wrong") e o painel fica em "Carregando". Meça com personagem nível 500 VIP antes de publicar.
- **Texto para o cliente**: o cliente é Latin-1. Janelas de texto mandam `Gerivia.Text.latin1(...)`
  (`gerivia_text.lua`); o resto o cliente converte.
- `getPathTo` devolve o caminho do **último** passo para o primeiro.
- `item:getUniqueId()` dá um uid de execução para todo item; item de quest é
  `item:hasAttribute(ITEM_ATTRIBUTE_UNIQUEID)`.
- `player:remove()` deixa o objeto Lua inválido.
- Personagem sem cliente cai por ping timeout em 60 s fora de combate (o revezamento desliga isso).
- `Player::canSee` sem cliente usava "não vê nada" do Canary: todo alvo era recusado e o bot sem
  cliente não matava (só curava e apanhava). Agora vê a área da tela do cliente (08/12).
- KV: chave ausente fica lembrada (`missing_` em `kv.cpp`) até um `set`; quem grava `kv_store` direto no banco com o jogo ligado não é visto.
- Extended opcode só chega a cliente com OS >= 10 (OTClient).
- Todo restart tira os bots do jogo; quem está em sala privada vai para o templo. Avise antes de publicar.
- Ban por IP pega todos os jogadores do navegador (mesmo IP da ponte). Bana por conta.

## PR e publicação
1. Branch `claude/<assunto>` a partir da `main`; PR para a `main` com o que muda e como foi testado.
2. Testes passando e **code review do diff** antes de pedir para publicar.
3. Merge e publicação **só com ok do Thiago** naquele PR.
4. Publica pelo painel `gerivia.com/admin/publicar` ou `gerivia-deploy publicar server <commit>` na VM
   (backup do banco, build, troca e volta sozinho se falhar). Manual: `gerivia/deploy/LEIA-ME.md`.
5. Servidor e cliente que dependem um do outro saem juntos (servidor primeiro).
6. Nunca editar `/data/gerivia/server` na VM nem rodar container à mão.
7. Comando na VM (`opc@132.226.80.180`) só com ok do Thiago na própria conversa.

Upstream: atualizações do Canary entram por merge na `main`; mantenha as mudanças do Gerivia fora dos
arquivos do Canary quando der (scripts próprios, `db_setup.lua` em vez de migrations do Canary).

## Não fazer
- Segredo no Git (senha, token, `.env`, `key` de produção). Veja `docs/seguranca.md`.
- Entrar em produção com senha de conta, nem a de teste.
- Mexer em branches, pastas ou containers do Codex (`codex/*`).
- Comando de chat novo para o jogador: tudo vai no painel (decisão 0002).
