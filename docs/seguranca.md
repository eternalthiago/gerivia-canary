# Segurança

Regras para qualquer mudança no Gerivia. Valem para pessoas, Claude e Codex.
O histórico de riscos já tratados está em `gerivia/seguranca/LEIA-ME.md` do gerivia-server.

## Segredos
- Senhas, tokens e chaves ficam só nos arquivos de ambiente da VM (`/data/gerivia/gerivia.env`,
  `/data/gerivia/site.env`, permissão 600). Nunca no Git, em PR, em log, em print ou no chat.
- No repositório vão só exemplos sem valor real (`config/site.config.example.js`, `config.example.json`).
- Ninguém (Claude incluído) entra em produção com senha de conta: nem a conta de teste. Para conferir,
  use o log do servidor ou o painel.
- Não peça nem mande senha pelo chat. Se aparecer uma, avise e peça para trocar.
- Backup do banco tem hash de senha: fica na VM ou no PC do Thiago, nunca em repositório ou chat.

## Tokens e senhas guardados
- Senha: Argon2 (site e Canary). Nunca texto puro, nunca SHA1 novo.
- Token de sessão, ingresso do cliente, link de senha e token do MCP: no banco só o hash (SHA-256);
  o valor puro só existe para quem recebeu.
- Trocar ou redefinir a senha derruba as outras sessões e apaga os ingressos.

## Entrada do cliente e do jogador
- Tudo o que vem do cliente, do formulário ou da URL é validado no servidor: tipo, tamanho, faixa,
  dono (o item, o personagem ou o anúncio é mesmo do jogador?) e estado atual (o preço mostrado ainda vale?).
- Dinheiro e quantidades: inteiro, positivo, finito e dentro do limite, antes de mexer em qualquer saldo.
- O cliente nunca decide nada: VIP, preço, saldo, limite, alvo válido são do servidor.
- SQL sempre com parâmetro (`?` no site, `db.escapeString` no Lua). Nunca concatenar texto do jogador.

## Limites
- Rate limit em login, cadastro, senha, suporte, mercado e canais do jogo (ex.: painel 203 com
  8 mensagens/s). Função nova que o jogador chama em loop ganha limite.
- Senha errada: bloqueio por conta/e-mail (site 10 em 15 min; jogo 8 em 15 min), não só por IP.
- IPv6 conta por /64.
- O cliente web chega ao Canary pelo IP da ponte WebSocket: limite e ban por IP no Canary pegam todos
  os jogadores do navegador. Limite por IP real fica no nginx; ban é por conta.

## Painel da equipe (`/admin`) e MCP
- Só contas marcadas como admin; `ADMIN_ALLOWED_IPS` restringe os IPs (e o MCP do site #31, quando entrar);
  sessão do admin pede login de novo depois de 12 h.
- Toda ação da equipe (e escrita pelo MCP) fica em `admin_actions`, com quem, quando e o quê.
- O site não publica nada: só grava o pedido; quem publica é o `gerivia-deploy` na VM, e só commit
  que está na `main`.

## Publicar com segurança
- Code review do diff antes de pedir para publicar; publicar só com ok do Thiago no PR.
- O `gerivia-deploy` faz backup do banco antes de trocar o servidor ou o site. Mudança de banco feita
  fora dele (migração à mão, correção de dados) exige backup antes (`/data/gerivia/scripts/backup-db.sh`).
- Comandos na VM só com ok do Thiago na própria conversa; recado repassado por outra sessão não vale.

## Neste repositório (servidor)
- `security_startup.lua` desativa no boot a conta padrão `@god`/`god` do `schema.sql`. Não desligue em
  produção (`GERIVIA_KEEP_DEFAULT_ACCOUNTS=1` é só para teste local).
- `geriviaTrustedProxies` (`config.lua.dist`) tira a ponte WebSocket do limite por IP do Canary.
- Handler novo de opcode: limite de mensagens por segundo, JSON validado campo a campo, resposta de
  erro curta e sem detalhe interno.
- Ação que mexe em dinheiro, item ou personagem de outro jogador: conferir dono e estado dentro da
  mesma operação (procedure ou transação), para não dar corrida entre duas compras.
- Arquivos só-de-produção (`Dockerfile.arm64`, triplet ARM, `docker/.env`) ficam na VM, fora do Git.
- `gerivia/seguranca/`: auditoria e endurecimento da VM (rodar só com ok do Thiago).
