# 0001: Tema só escuro

Situação: valendo. Regra do Thiago.

## Contexto
O site nasceu com tema de fantasia sombria (24/11/2026) e virou o "portal gamer" em 05/12. O jogo passou
a usar o mesmo visual em 06/12 (ver 0004).

## Decisão
Site, cliente web e app usam só o tema escuro. Não existe tema claro nem botão para trocar.

## Consequências
- Não criar `prefers-color-scheme: light`, tema claro ou alternador.
- Tela nova usa as cores do portal (fundo escuro, texto claro, destaque dourado; variáveis em
  `public/css/gamer.css` do gerivia-site).
- Imagem ou ícone novo precisa funcionar sobre fundo escuro.
