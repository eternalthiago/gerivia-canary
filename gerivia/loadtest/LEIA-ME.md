# Teste de carga do Gerivia

Simula jogadores de verdade (login pelo protocolo 8.60, bot oficial caçando, poções, monstros
renascendo) contra uma **cópia local** do servidor. **Este kit (carga.lua) nunca roda contra a produção**; para o servidor real, veja "Carga no servidor real" no fim.

A cópia roda limitada a 2 CPUs e 10 GB, como a Oracle ARM. Num PC x86 cada núcleo é mais rápido
que um núcleo Ampere A1, então o resultado vale como estimativa com margem.

## Passos (na pasta do gerivia-server)

```sh
COMPOSE="docker compose -p gerivia-carga -f docker/gerivia/carga/docker-compose.carga.yml"
$COMPOSE up -d --build            # compila e sobe banco + servidor (a 1ª vez demora)
$COMPOSE logs -f server           # espera aparecer "Gerivia Carga server online"

python3 gerivia/loadtest/carga.py contas --quantidade 600 > /tmp/carga.sql
$COMPOSE exec -T db mariadb -ucanary -pcanary canary < /tmp/carga.sql

python3 gerivia/loadtest/carga.py rodar            # etapas 50,100,200,300,400,500
$COMPOSE down -v                                   # apaga a cópia no fim
```

`rodar` para sozinho quando o atraso médio do servidor passa de 100 ms ou a CPU passa de 190%
e grava `carga-resultado.csv` e `carga-resultado.md`.

O script `carga.lua` só existe dentro dessa cópia (montado pelo compose) e só age em
personagens chamados `Carga 0001`, `Carga 0002`...

## Carga no servidor real (antes da abertura)

Kit `data/scripts/gerivia_carga/carga_real.lua` + `gerivia/loadtest/carga-real.sh`. Vai na imagem de
produção **desligado**: só age com `GERIVIA_CARGA=1` no ambiente do container.

- Personagens `Carga NNNN` (contas `carga0001`...) entram **sem cliente e sem senha**
  (`Game.loginBotCharacter`, o mesmo do revezamento). A senha da conta não é um hash válido: ninguém entra nelas.
- Níveis 20/50/100/200, as 4 vocações, VIP de 30 dias, sem e-mail. Cada um vai para a **sala privada**
  de uma hunt do nível (dificuldade baixa, média ou alta), com a configuração do Assistente, armadura básica,
  suprimentos e reposição automática, e liga o bot. As salas ficam na região vazia do mapa.
- Não morrem (a morte é cancelada e contada em `mortes_evitadas` e `[CargaMortes]`).
- Vigia: atraso médio acima de `CARGA_VIGIA_MS` (300) por 30 s tira todos do jogo.

Roteiro na VM (cada passo com ok do Thiago):

1. Backup: snapshot do disco no painel da Oracle (Thiago) e dump do banco.
2. `GERIVIA_CARGA=1` no env_file do servidor e `gerivia-deploy env server` (reinicia o jogo).
3. `bash /data/gerivia/server/gerivia/loadtest/carga-real.sh criar 500`
4. `CARGA_SAIDA=/home/opc/carga-AAAAMMDD bash .../carga-real.sh rodar 50,100,200,300,400,500 300`
   (Ctrl+C para no meio e tira a carga). O resumo sai em `RESUMO.md` na pasta.
5. `carga-real.sh apagar`, tirar `GERIVIA_CARGA` do env_file e `gerivia-deploy env server`.
6. Voltar o banco do dump (as tabelas `gerivia_*` guardam histórico dos bots de teste).

Ensaio no PC (07/12, 2 CPUs, imagem de 06/12): 50 = 2,8 ms / 49% CPU; 100 = 4,6 ms / 66%;
200 = 46 ms / 92% de CPU, com avisos "Dispatcher sustained player-visible backlog" (eventos até 0,9 s
atrasados). Druids e sorcerers 100+ teriam morrido muito mais que knights e paladins.
