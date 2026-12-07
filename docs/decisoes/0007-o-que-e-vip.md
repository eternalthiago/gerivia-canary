# 0007: O que é VIP

Situação: valendo (números de `config.lua.dist`, `gerivia/docs/regras-online-vip.md` e `GERIVIA.md`
do gerivia-server, em 06/12/2026).

## Decisão
VIP = dias de premium da conta (`premdays`/`lastday`, `vipSystemEnabled = true`). O site soma dias a
cada compra paga; cada pedido entrega uma vez só.

O VIP dá:
- +10% de XP (`vipBonusExp = 10`);
- hunt idle offline de até 24 h por sessão (grátis: 12 h);
- sala privada do bot (respawn só dele);
- vender loot e repor supplies sem sair da hunt;
- revezamento de personagens da conta no bot.

Para todos (grátis e VIP): hunt online com bot sem limite diário.

Boas-vindas: 24 h de VIP no primeiro login de cada conta, uma vez. Nesse VIP de teste, operações em
reais ficam bloqueadas.

## Consequências
- Regra nova de VIP muda aqui, no servidor e no texto do site juntos.
- O servidor decide quem é VIP; cliente e site só mostram.
