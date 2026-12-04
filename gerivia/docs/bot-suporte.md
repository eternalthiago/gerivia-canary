# Suporte e controle manual

`walkEnabled=0` é o modo Suporte: cura, mana, alimentação e ataque continuam conforme a configuração. O bot não persegue, recua, sai de linhas, percorre rotas nem segue o líder. A troca de alvo não cancela a caminhada do jogador. Trocar de andar manualmente não encerra o suporte.

O preset `support` nos protocolos 79 e 201 habilita cura/mana/ataque e desabilita movimento; não liga o bot nem altera magias, poções e percentuais. Para retomar a hunt automática, habilite movimento pelo bot.

O cliente emite `manual` no opcode 201 antes de enviar passos do teclado, no máximo a cada 400 ms. Se o bot estiver ativo com movimento automático, o servidor interrompe sua fila e cede o controle por 1,5 s desde a última tecla. Renovações não cancelam a fila do jogador. Proteção e reposição continuam; ataque e navegação automáticos aguardam a janela terminar. No Suporte, a mensagem não suspende o ataque.

Magias direcionais no Suporte aguardam o jogador estar virado para o alvo; o bot não o vira à força. Demais verificações de alcance e área permanecem ativas.

Validação: bot_mock 402, revezamento 44, integração 33, painel 62. Casos específicos cobrem fila manual, perseguição/recuo, cura entre andares, renovação de controle e retomada. Cliente: evento real de teclado 7 checks e HUD flutuante 24.
