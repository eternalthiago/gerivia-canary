# 0008: Não mexer nos ambientes do Codex

Situação: valendo. Regra do Thiago.

## Contexto
O Codex também trabalha nos três repositórios, com branches `codex/*`, pastas, containers e stacks de
teste próprios.

## Decisão
Claude não altera, para, apaga nem reaproveita nada do Codex: branches `codex/*`, worktrees e pastas,
containers, imagens, portas e bancos de teste dele. O mesmo vale ao contrário.

## Consequências
- Trabalho em paralelo com o Codex se encontra só pela `main`, via PR.
- Para usar algo do Codex que está fora do Git, peça um PR dele.
- Antes de publicar, confira se o que está no ar inclui o que o Codex publicou (`/admin/publicar`).
