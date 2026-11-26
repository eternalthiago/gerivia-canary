# Saldo na tela: canal com o cliente (versão 1)

O cliente web mostra no canto do mapa o gold do personagem e o saldo em reais da
carteira do mercado. Quem calcula é o servidor; o cliente só desenha.

Código do servidor: `data/scripts/gerivia/balance_hud.lua` (config em `Gerivia.Balance.Config`).
Código do cliente: `gerivia-webclient`, `patches/0009-gerivia-saldo-na-tela.patch`
(módulo `modules/game_gerivia_saldo`).

## Transporte

- *Extended opcode* do OTClient, **opcode 202** (o 201 é do bot).
- Cada mensagem é um objeto JSON. Cliente → servidor tem `a` (ação); servidor → cliente tem `t` (tipo).
- Limite: 3 mensagens por segundo por personagem (o resto é ignorado).

## Cliente → servidor

| Mensagem | O que faz |
|---|---|
| `{"a":"hello"}` | Pede o saldo e passa a receber as mudanças. |
| `{"a":"get"}` | Pede o saldo na hora, relendo a carteira no banco de dados. |
| `{"a":"bye"}` | Para de receber. |

## Servidor → cliente

`{"t":"hello","v":1}` no login (o cliente responde com `hello`).

```json
{"t":"balance","gold":1500,"bank":20000,"market":50000,"brl":1234,"brlEnabled":false}
```

- `gold`: moedas na mochila/inventário (`player:getMoney()`), em gp.
- `bank`: banco do personagem, em gp.
- `market`: gold da carteira do mercado (da conta, vale para todos os personagens).
- `brl`: reais da carteira, em **centavos** (`gerivia_wallets.brl_cents`).
- `brlEnabled`: se a venda em reais está ligada (`gerivia_market_config.brl_enabled`).

## Quando o servidor manda

- Na resposta a `hello` e `get`.
- A cada 2 s o servidor confere mochila e banco e manda **só se algo mudou** (loot, NPC, banco, depósito...).
- A carteira (que o site também muda) é relida a cada 15 s; operações do mercado feitas no
  jogo (depositar, sacar, comprar, dar lance, cancelar) atualizam na hora.
