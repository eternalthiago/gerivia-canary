# 0005: Bot oficial roda no servidor

Situação: valendo desde 24/11/2026.

## Contexto
O OTClient traz o vBot/cavebot (`mods/game_bot`). Bot no cliente para de funcionar quando o jogo fecha,
é difícil de controlar e cada jogador teria regras diferentes.

## Decisão
O bot do Gerivia é do servidor (`data/scripts/gerivia/online_bot.lua` e libs `gerivia_bot_*`). O cliente
só mostra e configura, pelo extended opcode 201 (`gerivia/docs/bot-hud-protocolo.md`). O bot do OTClient
fica desligado (patch 0002 do cliente).

## Consequências
- Funciona com o jogo fechado; regras iguais para todos e conferidas no servidor.
- Toda configuração que vem do cliente é validada no servidor (tipos, limites, itens e magias que o
  personagem tem de verdade).
- Mudança de regra do bot é no servidor; o cliente só ganha tela.
- Mensagens do 201 têm limite de ~65 KB: medir o tamanho com personagem grande antes de publicar.
