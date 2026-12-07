# 0002: Tudo pelo menu, sem comandos de chat

Situação: valendo desde 28/11/2026.

## Contexto
Pedido do Thiago (28/11): "tem que colocar tudo no painel do bot, não quero o !menu e !bot. Tem que ser
tudo com botões na tela, fácil de ver e configurar."

## Decisão
Tudo o que o jogador faz fica em botões do painel do cliente web (menu Hunts, Bot, Herói, Itens, Loja,
Mundo e Ajuda). Nenhum texto do jogo ou do site ensina comando de chat (`!algo`).

## Consequências
- Servidor: telas novas vão no painel (opcode 203, `gerivia/docs/painel-protocolo.md`) ou no HUD do bot
  (opcode 201). Os comandos antigos só abrem a tela nova; janelas antigas ficam para GM (depuração).
- Cliente: toda função nova ganha botão; nada de "digite !...".
- Site: instruções apontam para o caminho no menu (ex.: **Hunts > Hunts offline**). Feito no site #29 (05/12).
- Pendente conhecido: vender item no mercado ainda pede o preço por `!preco`; falta o campo no menu.
