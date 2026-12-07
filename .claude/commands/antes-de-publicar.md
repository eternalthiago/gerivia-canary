---
description: Checklist antes de pedir ao Thiago para publicar uma mudança do servidor
---
Antes de pedir "publico?", confira e mostre ao Thiago, curto e em português:

1. PR para a `main` aberto, com o que muda e como foi testado.
2. `/testar` passando.
3. Code review do diff feito (bugs, validação no servidor de tudo que vem do cliente, SQL com escape,
   mensagens de opcode abaixo de ~65 KB, nada de segredo ou dado pessoal em log). Diga o que achou.
4. Muda C++? (build na VM mais demorado.) Muda tabela? (backup é automático no gerivia-deploy.)
5. Depende de cliente ou site? Diga a ordem (servidor primeiro).
6. Restart tira os bots do jogo: avise.
7. Decisões de `docs/decisoes/` respeitadas (menu sem comandos, textos curtos, tema escuro).

Não faça merge nem publique: espere o ok do Thiago no PR.
