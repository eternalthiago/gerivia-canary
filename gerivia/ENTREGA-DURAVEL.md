# Entrega de itens com gravação confirmada

`player:save()` pode apenas enfileirar uma gravação. Não use seu retorno como
confirmação de uma compra entregue.

`player:saveNow()` executa a gravação normal do jogador imediatamente e retorna
`true` após a transação do banco concluir. Inventário/inbox e `player_storage`
são gravados juntos. Retorna `false` quando a gravação falha, ou `nil` se não há
jogador. Não confirma dados de KV, pagamentos ou outra conexão/banco.

Use somente em operações pontuais que precisam dessa confirmação. O autosave
continua usando o mecanismo existente. O código Lua deve desfazer a alteração
em memória se a gravação falhar, e manter a compra pendente para nova tentativa.

Validação local: compilação pela imagem mantida em
`docker/gerivia/build/Dockerfile` (preset linux-release); login de personagem QA,
entrega por `Gerivia.Equipment.deliverTo`, leitura imediata do comprovante em
`player_storage` e do item em `player_inboxitems`; repetição sem duplicação.
