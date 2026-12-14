# HUD de GM (extended opcode 207)

Painel de atalhos dos comandos de GM no cliente web (`game_gerivia_gm`). Servidor: `data/scripts/gerivia/gm_hud.lua`,
lista e regras em `data/scripts/lib/gerivia_gm.lua`, config `Gerivia.Config.gmHud`.

Só conta com tipo >= gamemaster (4) recebe mensagens; mensagem de outra conta é ignorada. O HUD não dá poder novo:
cada botão manda o comando como fala (`/goto Nome`) e a talkaction confere o tipo da conta como sempre.

## Servidor → cliente (JSON)
- `{"t":"hello","v":1}`: no login de um GM. O cliente responde `hello`.
- `{"t":"catalog","v":1,"groups":[{"group":"Observar","items":[{"id":"goto","cmd":"/goto","label":"Ir até","help":"...","confirm":true?,"args":[{"k":"player","label":"Jogador"}]}]}]}`
  - Só os comandos que a conta pode usar (god vê também "Criar" e "Servidor").
  - `args[].k`: `player` (escolhe da lista de online ou digita), `text`, `number`.
  - O cliente monta `cmd .. " " .. table.concat(valores, ", ")`. `confirm` pede confirmação antes.
- `{"t":"players","list":[{"n":"Nome","l":120,"v":"Elite Knight"}]}`: jogadores online (sem GMs invisíveis), por nome.
- `{"t":"state","ghost":true,"x":1000,"y":1000,"z":7,"online":12}`: invisível ou não, posição e quantos online.

## Cliente → servidor
- `{"a":"hello"}`: pede `catalog` e `state`.
- `{"a":"players"}`: pede a lista de online.
- `{"a":"state"}`: pede o estado (o cliente pede logo depois de mandar `/ghost` e de teleportar).

Limite: 4 mensagens por segundo por personagem.
