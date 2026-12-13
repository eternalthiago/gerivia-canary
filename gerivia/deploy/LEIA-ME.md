# gerivia-deploy: publicar pelo painel a partir da `main`

## O fluxo

1. Toda mudança vira um PR para a **`main`** do repositório (`gerivia-server`, `gerivia-site`, `gerivia-webclient`).
   A `main` é "o que pode ir para produção"; as branches de thread ficam só para trabalho em andamento.
2. Depois do merge, em até 5 minutos a VM busca a `main` no GitHub e o painel (**/admin/publicar**) mostra o que
   falta aplicar: commits, PRs, se muda C++ (build mais demorado) ou migrações do site. A aba "Publicar" do menu
   e a visão geral do painel mostram quantas partes têm atualização pronta.
3. Alguém da equipe clica em **Publicar** e confirma. A VM:
   - confere que o commit está na `main` e que a pasta no ar é mesmo o commit registrado (se alguém publicou à mão
     por cima, **para** e lista os arquivos, para ninguém apagar mudança sem querer);
   - compila a imagem nova com o jogo/site ainda no ar;
   - faz o backup do banco (`/data/gerivia/scripts/backup-db.sh`);
   - Canary: avisa os jogadores do cliente web que vai atualizar (`restart_notice_file`, 3 s antes; o cliente
     reconecta sozinho quando o jogo volta), salva o jogo (SIGUSR1), para, sobe o container novo com a mesma configuração (portas, volumes,
     rede, env) e espera "Gerivia server online!". Site: espera "Gerivia no ar" e o HTTP 200;
   - **se não subir, volta o container anterior sozinho** (pedido fica "Não subiu (voltou sozinho)");
   - guarda o container antigo (`<nome>-old-<data>`), a tag `<imagem>:pre-<data>` e o código antigo
     (`/data/gerivia/<server|site>.prev-<data>`), e o registro em `/data/gerivia/releases/deploy-<data>-<parte>/`
     (`info.json`, `log.txt`, `build.log`).
4. **Publicação feita à mão é detectada.** O agente guarda qual imagem cada publicação/volta/registro deixou rodando
   (`/data/gerivia/deploy/state/<parte>.json`). Se o container passar a rodar outra imagem (alguém fez `docker run`
   de uma imagem própria), o painel mostra "No ar difere da main" com o nome da imagem, o botão some e o
   `publicar` recusa. Para voltar ao normal: leve a mudança para a `main` e rode
   `gerivia-deploy marcar <parte> <commit> --forcar` (troca a pasta no ar pelo commit, guarda a antiga em
   `.prev-marcar-<data>` e registra a imagem que está rodando).
5. O log aparece ao vivo no painel. "Voltar" (no painel ou `gerivia-deploy voltar <parte>`) volta para o container e o
   código guardados na última publicação feita por esta ferramenta.

O cliente web não é compilado na VM (WebAssembly; o build é pesado demais para a VM ARM). O painel mostra o que falta
dele; para publicar: na `main` do `gerivia-webclient`, `tools/build.sh` e `tools/publicar.sh` no PC. O `publicar.sh`
grava o commit em `/var/www/gerivia-play/.gerivia-commit`, e o painel atualiza sozinho.

Uma publicação por vez (trava `deploy.lock` + o painel só aceita um pedido em andamento).

## Avisos no Telegram
Cada publicar, voltar ou env avisa no Telegram da equipe. O bot é o mesmo dos alertas, configurado
pelo `TELEGRAM_BOT_TOKEN` e `TELEGRAM_CHAT_ID` do `site.env`. As mensagens saem nestes momentos:
- início (de onde veio, commit no ar → novo, quantos commits);
- imagem pronta;
- reiniciando cada container e de volta no ar (com o tempo fora);
- fim com o **tempo total**, ou onde parou.

O cliente é publicado pelo PC e o `tools/publicar.sh` avisa por `gerivia-deploy avisar <texto>`.

Se o Telegram falhar, a publicação segue e a falha fica no log. Para desligar, use `"telegram": false` na config.
Para usar outro arquivo de token, use `"telegram_env"`. Nada de jogador vai na mensagem: só a parte, o commit e o tempo.

## Segurança

- O site **não publica nada**: só grava um pedido na tabela `deploy_requests`. Quem age é o agente na VM, que aceita
  apenas commits que já estão na `main` do GitHub. Uma conta de equipe roubada consegue no máximo publicar o que já foi
  revisado e mergeado (ou voltar a versão anterior).
- As chaves da VM são **deploy keys só-leitura**, uma por repositório (`/data/gerivia/deploy/keys/`).
- O agente fala com o banco pelo `docker exec` (a senha vai por variável de ambiente, não pela linha de comando).

## Instalar (uma vez, na VM)

```bash
# no PC: mandar esta pasta para a VM
scp -i ~/Downloads/ssh-key-2026-09-05.key -r gerivia/deploy opc@132.226.80.180:/tmp/gerivia-deploy-src
# na VM
bash /tmp/gerivia-deploy-src/instalar.sh
```

O instalador cria `/data/gerivia/deploy/` (programa, `config.json`, chaves), o timer `gerivia-deploy.timer` (a cada
minuto roda a fila; a cada 5 min busca o GitHub) e o atalho `/usr/local/bin/gerivia-deploy`. No final ele imprime os
comandos `gh repo deploy-key add ...` para rodar no PC (dá acesso de leitura aos 3 repositórios).

Depois:

```bash
gerivia-deploy status                    # confere o acesso ao GitHub e mostra o estado de cada parte
gerivia-deploy marcar server <commit>    # base inicial: qual commit está no ar (confere arquivo por arquivo)
gerivia-deploy marcar site <commit>
gerivia-deploy marcar client <commit>    # o cliente: echo <commit> | sudo tee /var/www/gerivia-play/.gerivia-commit
```

O painel só ganha a aba quando o site com a migração `008_publicacoes.sql` estiver no ar (pode ser a primeira
publicação feita com esta ferramenta: `gerivia-deploy publicar site`).

## Terminal

```text
gerivia-deploy status | verificar | publicar <parte> [commit] | voltar <parte> | marcar <parte> <commit> | fila
  --forcar   publica mesmo com a pasta no ar diferente do registrado (descarta o que foi feito à mão)
```

Arquivos só-de-produção do servidor (não estão no Git e são copiados da pasta no ar a cada publicação):
`docker/gerivia/build/Dockerfile.arm64`, `cmake/triplets/arm64-linux-release.cmake`, `docker/.env`
(lista em `config.json`, `prod_files`).

## Testes

```bash
python3 -m unittest discover -s gerivia/deploy/tests -p 'test_unit.py'
# ponta a ponta (docker + MariaDB local, não toca em produção):
docker network create gdeploy-test
docker run -d --name gdeploy-db --network gdeploy-test -e MARIADB_ROOT_PASSWORD=teste mariadb:11.4
GDEPLOY_DB=gdeploy-db GDEPLOY_DB_PASS=teste GDEPLOY_NET=gdeploy-test \
GDEPLOY_MIGRATION=../gerivia-site/migrations/008_publicacoes.sql \
  python3 -m unittest discover -s gerivia/deploy/tests -p 'test_e2e.py' -v
```

O de ponta a ponta simula o site com um nginx: sem base, marcar, PR mergeado aparecendo como pendente, pedido do
painel pela fila, versão que não sobe e volta sozinha, pasta mexida à mão, voltar e divergência com a `main`.
