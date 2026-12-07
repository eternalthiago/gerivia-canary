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

Kit `data/scripts/gerivia_carga/carga_real.lua` + `carga-real.sh` (na VM) + `carga-cliente.py` (no PC).
Vai na imagem de produção **desligado**: só age com `GERIVIA_CARGA=1` no ambiente do container.

- Personagens `Carga NNNN`, contas `carga0001`... com e-mail `cargaNNNN@carga.invalid` (é a marca do kit:
  `parar`/`apagar` só tocam nessas contas). Níveis 20/50/100/200, as 4 vocações, VIP de 30 dias.
- **Pelo cliente (o normal):** o `carga-cliente.py` roda no PC e cada jogador entra como no navegador:
  `wss://<host>/ws/login` e `/ws/game` → nginx → ponte → Canary (protocolo 15.25), responde ao ping e
  fica online. A senha das contas é gerada no PC (`~/.gerivia-carga-senha`, fora do Git) e só o sha1
  vai para a VM. Exceção às regras, só durante o teste.
- **Sem cliente:** `carga-real.sh rodar`/`iniciar` põe online pelo servidor (`Game.loginBotCharacter`).
- Ao entrar (de qualquer jeito), o kit leva o personagem para a **sala privada** de uma hunt do nível
  (dificuldade baixa, média ou alta), com a configuração do Assistente, armadura, suprimentos e reposição
  automática, e liga o bot. As salas ficam na região vazia do mapa.
- Cliente que cai deixa o personagem no jogo com o bot (como um jogador de verdade); `parar` tira todos.
- Não morrem (a morte é cancelada e contada em `mortes_evitadas` e `[CargaMortes]`).
- Vigia: atraso médio acima de `CARGA_VIGIA_MS` (300) por 30 s tira todos do jogo.

Roteiro (cada passo na VM com ok do Thiago):

1. Backup: snapshot do disco no painel da Oracle (Thiago) e dump do banco.
2. Exceções temporárias:
   - `GERIVIA_CARGA=1` no ambiente do servidor. O componente `server` do gerivia-deploy não tem
     `env_file`: acrescente `"env_file": "/data/gerivia/gerivia.env"` (ou outro arquivo) na config e
     rode `gerivia-deploy env server` (reinicia o jogo).
   - nginx: o IP do PC fora do `limit_conn`/`limit_req` de `/ws/` (ex.: `geo` com o IP liberado), senão
     só 6 conexões passam. `nginx -t` e reload.
3. No PC: `python3 gerivia/loadtest/carga-cliente.py senha > sha1.txt`
4. Na VM: `bash /data/gerivia/server/gerivia/loadtest/carga-real.sh criar 500 < sha1.txt`
5. Na VM: `CARGA_SAIDA=/home/opc/carga-AAAAMMDD bash .../carga-real.sh medir 2400` e, junto, no PC:
   `python3 gerivia/loadtest/carga-cliente.py rodar --url wss://play.gerivia.com --etapas 50,100,200,300,400,500 --segundos 300`
   (Ctrl+C no PC para; o vigia do servidor tira todos se o jogo ficar lento).
6. Resumo por etapa: copie a pasta da VM e rode
   `python3 gerivia/loadtest/carga-resumo.py <pasta-da-vm> <pasta-do-cliente>/etapas-cliente.csv`;
   do lado do jogador: `RESUMO-CLIENTE.md` (tempo de login, falhas, quedas).
7. Desfazer: `carga-real.sh apagar`; tirar `GERIVIA_CARGA` e o `env_file` extra, `gerivia-deploy env server`;
   voltar o nginx; apagar `~/.gerivia-carga-senha` no PC.
8. Voltar o banco do dump (as tabelas `gerivia_*` guardam histórico dos bots de teste).

Ensaio pelo cliente no PC (07/12, 2 CPUs; nginx → ponte → Canary, como em produção): 200 logins sem falha
nem queda, login mediana 143 ms (p95 301 ms); servidor 50 = 0,6 ms / 46% CPU; 100 = 5 ms / 74%;
200 = 59 ms / 95%, com 39 avisos de backlog do dispatcher. ~0,7 Mbit/s para 200 jogadores em sala privada.

Ensaio sem cliente (07/12, 2 CPUs, imagem de 06/12): 50 = 2,8 ms / 49% CPU; 100 = 4,6 ms / 66%;
200 = 46 ms / 92% de CPU, com avisos "Dispatcher sustained player-visible backlog" (eventos até 0,9 s
atrasados). Druids e sorcerers 100+ teriam morrido muito mais que knights e paladins.
