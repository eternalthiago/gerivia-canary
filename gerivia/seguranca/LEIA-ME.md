# Segurança do Gerivia (revisão de 27/11/2026)

Riscos encontrados, do mais grave ao menos grave, e onde cada um foi tratado.

| # | Risco | Situação | Onde |
|---|-------|----------|------|
| 1 | Conta padrão do Canary `@god` / senha `god` (tipo 6) com o personagem GOD (grupo 6) no banco de produção: qualquer um entrava como administrador | Correção automática no boot + desativação manual em produção | `data/scripts/gerivia/security_startup.lua` |
| 2 | Todo o cliente web chega ao Canary pelo IP do websockify. O limite de conexões por IP (6 em 5 s) bloqueava **todos** os jogadores do navegador de uma vez: ataque trivial, ou a própria reconexão automática depois de uma queda | Proxies internos fora do limite (`geriviaTrustedProxies`); limite por IP real no nginx | `ban.cpp`, `nginx-limites.conf` |
| 3 | Login do jogo (porta 7171 e entrada no mundo) sem limite de senha errada: dava para tentar senhas à vontade | 8 erros em 15 min bloqueiam a conta por 10 min (entrar pelo site continua valendo) | `iologindata.cpp`, `protocollogin.cpp` |
| 4 | Ingresso do site (entrar já logado) renovado por 6 h a cada entrada no mundo, sem fim, e sem cair ao trocar a senha | Vida máxima de 24 h desde a criação; trocar ou redefinir a senha apaga os ingressos | `iologindata.cpp`, site `accounts.js` |
| 5 | Trocar a senha no site não derrubava as outras sessões (cookie roubado ou PC de lan house continuava logado) | Outras sessões caem | site `accounts.js` |
| 6 | Login do site só limitado por IP (20/10 min): com vários IPs dava para tentar senhas de um e-mail; IPv6 trocava de endereço dentro do /64 | Bloqueio por e-mail (10 erros/15 min) e IPv6 por /64 | site `app.js`, `account.js` |
| 7 | Cada login faz Argon2 de 64 MB: uma enxurrada de logins esgotava memória/CPU da VM de 2 núcleos | Fila: 2 em paralelo + 40 esperando, depois 503 | site `passwords.js` |
| 8 | Painel /admin com sessão de 14 dias e de qualquer IP | Pede login de novo depois de 12 h; `ADMIN_ALLOWED_IPS` opcional | site `admin.js` |
| 9 | Portas 7171/7172 publicadas pelo Docker passam **por fora** do firewalld; o cliente é só web | Decisão do Thiago: fechar ao público (o web continua pelo websockify) | roteiro abaixo |
| 10 | SSH, fail2ban, atualizações automáticas, logs do Docker sem limite, permissões dos backups | Script com simulação e backup | `endurecer-vm.sh` |
| 11 | Webhook do Mercado Pago (Codex, ainda não existe): `/pagamentos/*` é isento de CSRF | Exigir conferência da assinatura `x-signature` (HMAC) antes de ligar | aviso no brief do Codex |

Observações:
- Banir por IP (`ip_bans`) o IP do websockify bane todos os jogadores do navegador. Bana por conta.
- O backup do banco no PC (`~/Documentos/Claude/backup-gerivia-*`) tem os hashes das senhas: manter só no PC, nunca em repositório ou chat.

## Roteiro na VM (precisa de ok digitado do Thiago no thread)

1. `sudo bash auditoria-vm.sh > /root/auditoria-antes.txt` (só leitura).
2. `sudo bash endurecer-vm.sh` (simulação) e depois `--aplicar`. Antes do passo de SSH, manter uma 2ª sessão SSH aberta para não ficar trancado de fora.
3. nginx: além do `00-gerivia-seguranca.conf`, colocar as linhas indicadas dentro de `/ws/login`, `/ws/game` e do `location /` do site; `nginx -t && systemctl reload nginx`.
4. Canary novo (este branch): `geriviaTrustedProxies` já vem no `config.lua.dist`. Na produção o websockify fala com `gerivia-canary` pela rede `gerivia-net` (172.x), coberto pelo padrão.
5. Opcional (decisão): recriar o `gerivia-canary` sem `-p 7171:7171 -p 7172:7172`. O cliente web segue funcionando pelo websockify; clientes de PC deixam de conectar.
6. `sudo bash auditoria-vm.sh > /root/auditoria-depois.txt` e comparar.
