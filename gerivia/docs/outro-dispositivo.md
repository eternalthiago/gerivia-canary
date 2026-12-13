# Mesmo personagem em dois aparelhos (PC e celular)

C++ em `src/server/network/protocol/protocolgame.cpp` (`stripGeriviaDeviceLine` e `ProtocolGame::login`).
Cliente: patch `0097-gerivia-outro-dispositivo` do `gerivia-webclient` (`client_entergame/characterlist.lua`).

## Como funciona
- O cliente web guarda um id de aparelho (`gerivia-aparelho` nas configurações do navegador, 8 letras
  minúsculas/números) e acrescenta à chave de sessão do login do mundo a linha `\n#<id>`; com `!` no fim
  (`\n#<id>!`) quando o jogador confirmou fechar o outro aparelho. O servidor tira a linha antes de tudo:
  senha, ingresso do site e dicas de protocolo veem a chave original.
- A chave vai no bloco RSA de 128 bytes do login (com o ingresso do site, o nome e a chave XTEA). Por isso a
  linha é curta e o cliente só manda se couber; se não couber, entra como cliente sem id (abaixo).
- O cliente antigo só é tirado **depois** de conferir a senha (`ProtocolGame::login`). Antes o Canary tirava
  já ao ler o nome do personagem, então qualquer um que soubesse o nome derrubava o jogador.
- Personagem no jogo **com** cliente de outro aparelho, quem entra mandou o id de aparelho e não mandou `!`:
  o servidor recusa com o texto fixo `Este personagem esta aberto em outro dispositivo.` (0x14).
  O cliente mostra "Entrar aqui fecha lá" (Entrar aqui / Cancelar) e, confirmando, entra de novo com `!`.
- Mesmo aparelho (outra aba, ou a conexão velha que ficou presa depois de uma queda): entra direto.
- Quem é tirado recebe o texto fixo `Voce entrou com este personagem em outro dispositivo.` (0x14).
  O cliente mostra o aviso traduzido e não reconecta sozinho (10 min ou até entrar de novo).
- Personagem só com o bot (sem cliente: `gerivia_bot_sessions`, revezamento, celular em segundo plano
  com a conexão fechada): `client` é nulo, ninguém recebe aviso e o login entra direto, como antes.
- Cliente sem id de aparelho (oficial, ou web antigo ainda em cache): não pergunta; tira o outro e o outro
  recebe o aviso, como antes.
- Os dois avisos saem com a conexão aberta e ela só fecha 1 s depois (`geriviaCloseWithMessage`), como na
  senha errada: o cliente web descarta o que chega junto com o fechamento. A conexão antiga para de aceitar
  pacotes na hora. A recusa a quem entra vem antes do preâmbulo do OTClient.

Os dois textos são o contrato com o cliente: mudou aqui, mude no `characterlist.lua` (0097) junto.
