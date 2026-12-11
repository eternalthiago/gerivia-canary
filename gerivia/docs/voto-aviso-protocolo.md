# Aviso "vote hoje": canal com o cliente (versão 1)

Quem não votou no TopIdle nas últimas 24 h vê no cliente web uma faixa "Você ainda não votou hoje" com o
botão **Votar**, que abre `https://gerivia.com/votar` (no PC, em outra aba). A faixa some depois do voto.
Quem decide é o servidor; o cliente só mostra.

Código do servidor: `data/scripts/gerivia/vote_notice.lua` (config em `Gerivia.Config.voteNotice`).
Código do cliente: `gerivia-webclient`, módulo `client/modules/game_gerivia_voto`.
Site: `gerivia-site`, `src/services/topidle.js` grava a hora do voto em `gerivia_vote_last`.

## De onde vem o voto

Os votos ficam no banco do portal (`topidle_votes`). Ao gravar um voto, o site grava também
`gerivia_vote_last (account_id, voted_at)` no banco do jogo (o mais recente vence; no boot ele copia os
votos das últimas 24 h). A regra é por conta, igual à faixa do site: qualquer personagem da conta que
votou nas últimas 24 h tira o aviso de todos.

## Quando aparece

- 15 s depois do login, se a conta não votou nas últimas 24 h (ou nunca votou).
- O servidor confere o banco a cada 10 min; depois do clique em Votar, a cada 20 s por 15 min.
- Volta sozinho na hora exata em que as 24 h do último voto passam.
- Fechou no X: some por 3 h e volta se ainda não votou.
- Só manda mensagem quando muda (mostrar / esconder).

## Transporte

- *Extended opcode* do OTClient, **opcode 206**. Mensagens JSON: cliente → servidor tem `a`;
  servidor → cliente tem `t`. Limite: 3 mensagens por segundo por personagem.

## Cliente → servidor

| Mensagem | O que faz |
|---|---|
| `{"a":"hello"}` | Passa a receber o aviso. Se o personagem já estava no jogo (reconectou), confere o banco em 15 s e manda `show` de novo se valer. |
| `{"a":"open"}` | Clicou em Votar (o cliente já abriu o endereço): confere o banco mais vezes por 15 min. |
| `{"a":"close"}` | Fechou no X: some por 3 h. |
| `{"a":"bye"}` | Para de receber. |

## Servidor → cliente

```json
{"t":"hello","v":1}
{"t":"show","url":"https://gerivia.com/votar"}
{"t":"hide","voted":true}
```

`hide` com `voted: true` = o voto chegou. O cliente só abre endereços que começam com `https://gerivia.com/votar`.

Teste: `luajit gerivia/tests/vote_notice_mock.lua data/scripts`.
