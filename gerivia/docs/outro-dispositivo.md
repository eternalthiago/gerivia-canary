# Mesmo personagem em dois aparelhos (PC e celular)

C++ em `src/server/network/protocol/protocolgame.cpp` (`stripGeriviaSessionLines` e `ProtocolGame::login`).
Cliente: patch `0097-gerivia-outro-dispositivo` do `gerivia-webclient` (`client_entergame/characterlist.lua`).

## Como funciona
- O cliente web guarda um id de aparelho (`gerivia-aparelho` nas configurações do navegador) e acrescenta
  à chave de sessão do login do mundo a linha `\n#aparelho=<id>` (letras, números e `-`, até 64).
  Quando o jogador confirma que quer fechar o outro aparelho, vai também `\n#entrar`.
  O servidor tira essas linhas antes de tudo: senha, ingresso do site e dicas de protocolo veem a chave original.
- O cliente antigo só é tirado **depois** de conferir a senha (`ProtocolGame::login`). Antes o Canary tirava
  já ao ler o nome do personagem, então qualquer um que soubesse o nome derrubava o jogador.
- Personagem no jogo **com** cliente de outro aparelho, quem entra mandou o id de aparelho e não mandou `#entrar`:
  o servidor recusa com o texto fixo `Este personagem esta aberto em outro dispositivo.` (0x14).
  O cliente mostra "Entrar aqui fecha lá" (Entrar aqui / Cancelar) e, confirmando, entra de novo com `#entrar`.
- Mesmo aparelho (outra aba, ou a conexão velha que ficou presa depois de uma queda): entra direto.
- Quem é tirado recebe o texto fixo `Voce entrou com este personagem em outro dispositivo.` (0x14).
  O cliente mostra o aviso traduzido e não reconecta sozinho (10 min ou até entrar de novo).
- Personagem só com o bot (sem cliente: `gerivia_bot_sessions`, revezamento, celular em segundo plano
  com a conexão fechada): `client` é nulo, ninguém recebe aviso e o login entra direto, como antes.
- Cliente sem id de aparelho (oficial, ou web antigo ainda em cache): não pergunta; tira o outro e o outro
  recebe o aviso, como antes.

Os dois textos são o contrato com o cliente: mudou aqui, mude no `characterlist.lua` (0097) junto.
