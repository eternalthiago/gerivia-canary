# LGPD

Como o Gerivia trata dados pessoais. O texto para o jogador é a Política de Privacidade do site
(`views/privacy.ejs` do gerivia-site, em `/privacidade`). Mudou o tratamento? Mude a política também
(e troque `legal.version` no config do site se a mudança for importante).

## Dados pessoais tratados

| Dado | Onde | Para quê | Base legal (art. 7º) |
|---|---|---|---|
| E-mail e hash da senha | portal (`portal_accounts`) e jogo (`accounts`) | criar conta, entrar, recuperar senha | execução do contrato |
| IP, data e hora | sessões do site, links de senha, `players.lastip`, `idle_hunts.ip`, logs do nginx | segurança, fraude, limite por conexão, Marco Civil | obrigação legal e legítimo interesse |
| Pagamentos (valor, data, situação, código) | pedidos do portal | entregar o que foi comprado, contabilidade | contrato e obrigação legal |
| Nome, CPF e chave PIX de quem vende em reais | portal | pagar o vendedor, regras fiscais | obrigação legal e contrato |
| Chamados de suporte e denúncias | portal (pelo jogo: `gerivia_support_*`, PRs server #63 e site #31) | atender e investigar | contrato e legítimo interesse |
| Personagens, progresso, hunts, bot | jogo | fazer o jogo funcionar, rankings | contrato |
| Preferências de aviso | portal | mandar só os avisos escolhidos | legítimo interesse, com opção de sair |

Público: nome, nível, vocação e posição dos personagens (ranking, mercado). O e-mail nunca aparece.
Não há cookie de anúncio ou rastreamento; não pedimos dado de cartão (fica no Mercado Pago).

## Retenção
- Conta e jogo: enquanto a conta existir.
- Registros com IP: 6 meses. O site apaga de hora em hora `password_resets` e `email_notices` com mais
  de 180 dias; o jogo zera `idle_hunts.ip` de hunts encerradas há mais de 180 dias (no boot).
  `players.lastip` é sobrescrito a cada login.
- Pedidos, pagamentos e vendas em reais: 5 anos (fiscal).
- Link de senha: 1 hora. Sessão do site: 14 dias.
- Logs do Docker com tamanho limitado (rotação).

## Direitos do titular (art. 18)
- Acesso e portabilidade: `/conta/privacidade` baixa os dados da conta em JSON.
- Exclusão, correção e demais pedidos: chamado com assunto "Privacidade e dados". Prazo de resposta: 15 dias.
- Na exclusão, apagar ou anonimizar o que a lei não obriga a guardar; pagamentos ficam pelo prazo fiscal.
- Menor de 18: só com autorização dos responsáveis, que podem pedir acesso ou exclusão.

## Quem acessa
- Banco e VM de produção: o Thiago e os agentes que ele autoriza (Claude, Codex), pela VM.
- Painel `/admin` e MCP: contas de equipe, com lista de IPs e registro em `admin_actions`.
- Operadores: Oracle Cloud (servidores e banco), Zoho Mail (e-mail), Mercado Pago (pagamentos),
  Cloudflare (DNS/proxy), Discord e Telegram (avisos).

## O que nunca vai para logs ou serviços externos
- Senha, hash de senha, token, ingresso, link de senha, CPF, chave PIX.
- E-mail e IP em log de aplicação: logue id da conta ou nome do personagem.
- Telegram, Discord e MCP recebem só o necessário: nome do personagem, assunto e texto do chamado,
  valor de venda. Nada de e-mail, IP, CPF, documento ou dado de pagamento além do valor.
- Nada de dado de produção em PR, teste, print ou chat. Teste usa conta de teste.
- Dump do banco não sai da VM ou do PC do Thiago.

## Incidente
Se houver vazamento que possa trazer risco ao jogador: avisar o Thiago na hora; ele avisa os jogadores e
a ANPD (a política promete isso).

## Pendências conhecidas (06/12/2026)
- A Política de Privacidade ainda não cita Cloudflare, Discord e Telegram entre os operadores.
- Exclusão de conta é manual (pelo chamado); não há rotina que apague ou anonimize a conta sozinha.

## Neste repositório (servidor)
- Dados pessoais no banco do jogo: `accounts.email`, `accounts.password` (hash), `players.lastip`,
  `idle_hunts.ip` (limite por conexão) e chamados que o jogo grava para o site.
- `logger.info` registra nome do personagem e id da conta, nunca e-mail, IP ou senha.
- Coluna nova com dado pessoal: diga no PR para quê, quanto tempo fica e como some (e atualize esta
  página e a Política de Privacidade do site).
