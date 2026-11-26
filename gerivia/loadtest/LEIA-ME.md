# Teste de carga do Gerivia

Simula jogadores de verdade (login pelo protocolo 8.60, bot oficial caçando, poções, monstros
renascendo) contra uma **cópia local** do servidor. **Nunca rode contra a produção.**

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
