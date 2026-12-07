# 0006: Publicação pela `main` e pelo `gerivia-deploy`

Situação: valendo desde 28/11/2026 (gerivia-server #17).

## Contexto
Publicações feitas à mão na VM (por Claude e pelo Codex) deixaram produção diferente do Git e uma
publicação chegou a apagar a mudança da outra.

## Decisão
1. Toda mudança vira PR para a `main` do repositório certo.
2. Antes de pedir para publicar: testes passando e code review do diff.
3. Só publica com o ok do Thiago naquele PR.
4. Servidor e site: painel `/admin/publicar` ou `gerivia-deploy publicar <server|site> <commit>` na VM.
   Ele confere o commit na `main`, faz backup do banco, troca o container e volta sozinho se não subir.
5. Cliente web: `tools/build.sh` e `tools/publicar.sh` no PC, a partir da `main`.
6. Nunca editar `/data/gerivia/server`, `/data/gerivia/site` ou `/var/www/gerivia-play` à mão.

## Consequências
- O que está no ar é sempre um commit da `main` (`.gerivia-commit` em cada pasta no ar).
- Mudança feita à mão aparece como "divergente" e trava a publicação até ir para a `main`.
- Servidor e cliente que dependem um do outro saem juntos (servidor primeiro).
- Manual: `gerivia/deploy/LEIA-ME.md` no gerivia-server.
