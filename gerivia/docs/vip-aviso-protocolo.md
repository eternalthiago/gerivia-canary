# Aviso de VIP acabando: canal com o cliente (versão 1)

Quando o VIP da conta está acabando, o cliente web mostra uma janela com os planos e o botão de
renovar. A compra abre a página do site por cima do jogo (embed=1). Quem decide tudo é o servidor.

Código do servidor: `data/scripts/gerivia/vip_notice.lua` (config em `Gerivia.Config.vipNotice`).
Código do cliente: `gerivia-webclient`, módulo `client/modules/game_gerivia_vip`.
Página do site: `gerivia-site`, `GET /vip/renovar?plano=<id>&char=<nome>&embed=1`.

## Quando aparece

- Faixas: faltam 3 dias, 1 dia e 6 horas; e uma vez depois que acabou (até 7 dias).
- Cada faixa aparece uma vez por conta para cada data de fim do VIP (KV `gerivia-account.<id>.vip-notice`).
  Renovou: a data de fim muda e as faixas voltam a valer para a nova data.
- VIP de boas-vindas (24 h, `gerivia_market_trials`): só a faixa de 6 h e a de acabou.
- Espera 10 s depois do login. Em combate sem o bot do servidor, espera sair do combate.
- Uma janela por vez por conta (vários personagens online).
- A data de fim vem do banco (`accounts.lastday`), que é o que o site grava.

## Transporte

- *Extended opcode* do OTClient, **opcode 205**. Mensagens JSON: cliente → servidor tem `a`;
  servidor → cliente tem `t`. Limite: 3 mensagens por segundo por personagem.

## Cliente → servidor

| Mensagem | O que faz |
|---|---|
| `{"a":"hello"}` | Passa a receber avisos. |
| `{"a":"close"}` | Fechou a janela ("Agora não"). |
| `{"a":"buy","plan":"vip-90"}` | Quer renovar. Plano tem que estar em `vipNotice.plans`; o servidor responde com a URL e passa a conferir o banco a cada 20 s por 30 min (depois, a cada 5 min enquanto o VIP estiver perto do fim). |
| `{"a":"bye"}` | Para de receber. |

## Servidor → cliente

`{"t":"hello","v":1}` no login (o cliente responde com `hello`).

```json
{"t":"show","band":"3d","endsAt":1800259200,"left":259200,"trial":false,
 "plans":[{"id":"vip-30","name":"1 mês","days":30,"price":999},
          {"id":"vip-90","name":"3 meses","days":90,"price":2690,"tag":"Mais escolhido","default":true}],
 "benefits":["+10% de XP e hunt idle de até 24 h"]}
{"t":"open","url":"https://gerivia.com/vip/renovar?plano=vip-90&char=Sir%20Bob&embed=1"}
{"t":"renewed","endsAt":1808035200}
```

Os planos e preços da janela vêm de `vipNotice.plans` e precisam ser iguais aos do site (`vip.plans` do mundo):
quem cobra é o site, que mostra o preço certo antes de pagar. Mudou o preço lá, mude aqui também.

`band`: `3d`, `1d`, `6h` ou `expired`. `price` em centavos. `renewed` vem quando o pagamento caiu: o
servidor já releu a conta (`player:reloadVip()`, C++), e o VIP novo vale sem relogar.

Teste: `luajit gerivia/tests/vip_notice_mock.lua data/scripts`.
