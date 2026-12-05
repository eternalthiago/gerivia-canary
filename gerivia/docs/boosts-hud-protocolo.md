# Boosts ativos na tela (extended opcode 204)

Servidor: `data/scripts/gerivia/boost_hud.lua`. Cliente web: módulo `game_gerivia_boosts`
(gerivia-webclient, `client/modules/game_gerivia_boosts`). JSON nos dois sentidos.

Opcodes do Gerivia: 201 bot (antigo), 202 saldo, 203 painel, 204 boosts na tela.

## Servidor -> cliente

- `{"t":"hello","v":1}` no login. O cliente responde `{"a":"hello"}`.
- `{"t":"boosts","list":[...]}` logo depois do hello do cliente e sempre que a lista muda
  (boost usado, tempo somado, boost acabou, evento começou/acabou...). O tempo correndo
  não gera mensagem: o cliente conta sozinho.

Cada item da lista:

| campo  | |
|--------|-|
| kind   | `xp`, `loot`, `idle`, `bot`, `event`, `newbie` (o combo chega como `xp` + `loot`) |
| title  | nome curto ("Boost de XP +50%") |
| text   | o bônus ("+50% de XP na hunt e no bot.") |
| note   | observação ("O tempo só corre com o personagem online.") |
| left   | segundos restantes (ausente quando não tem tempo, ex.: idle) |
| frozen | `true` quando o tempo não corre sozinho (horas extras de bot) |
| badge  | texto curto embaixo do ícone quando não há tempo ("+25%") |

Ordem: xp, loot, idle, bot, event, newbie.

## Cliente -> servidor

- `{"a":"hello"}` ou `{"a":"get"}`: manda a lista completa agora.
- `{"a":"bye"}`: para de mandar.

No máximo 3 mensagens por segundo por personagem (o resto é ignorado).

## Painel (opcode 203)

A tela Boosts do painel passou a mandar `kind` em cada item guardado (`inventory[].kind`),
para o cliente mostrar o ícone certo (inclui `combo` e `stamina`).

Teste: `luajit gerivia/tests/boost_hud_mock.lua data/scripts`.
