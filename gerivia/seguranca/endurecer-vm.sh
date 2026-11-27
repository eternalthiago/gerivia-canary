#!/bin/bash
# Gerivia: endurecimento da VM. Sem argumentos só MOSTRA o que faria.
#   sudo bash endurecer-vm.sh            # simulação
#   sudo bash endurecer-vm.sh --aplicar  # aplica (com backup de cada arquivo em /root/gerivia-seguranca-<data>/)
# Cada passo é independente e pode ser desfeito copiando o arquivo do backup de volta.
# NÃO mexe em containers nem nas portas do jogo (isso tem passo próprio no roteiro).
set -euo pipefail
APLICAR=0; [ "${1:-}" = "--aplicar" ] && APLICAR=1
TS=$(date -u +%Y%m%dT%H%M%SZ); BK=/root/gerivia-seguranca-$TS
run() { echo "+ $*"; [ $APLICAR -eq 1 ] && eval "$@" || true; }
keep() { [ -e "$1" ] && { mkdir -p "$BK$(dirname "$1")"; cp -a "$1" "$BK$1"; }; }
[ $APLICAR -eq 1 ] && mkdir -p "$BK" && echo "Backups em $BK"

echo "== 1. SSH: só chave, sem root, poucas tentativas"
F=/etc/ssh/sshd_config.d/50-gerivia.conf
if [ $APLICAR -eq 1 ]; then keep "$F"; cat >"$F" <<'CONF'
# Gerivia: endurecimento do SSH
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
AllowUsers opc
CONF
	# só recarrega se a configuração for válida (senão desfaz)
	if sshd -t; then systemctl reload sshd; else echo "sshd -t falhou, desfazendo"; rm -f "$F"; [ -e "$BK$F" ] && cp -a "$BK$F" "$F"; fi
else echo "  escreveria $F (PermitRootLogin no, PasswordAuthentication no, MaxAuthTries 3, AllowUsers opc) e recarregaria o sshd"; fi

echo "== 2. fail2ban para o SSH"
if ! command -v fail2ban-client >/dev/null; then run "dnf -y install epel-release || dnf -y install oracle-epel-release-el9"; run "dnf -y install fail2ban-firewalld fail2ban-server"; fi
F=/etc/fail2ban/jail.d/gerivia.local
if [ $APLICAR -eq 1 ]; then keep "$F"; mkdir -p /etc/fail2ban/jail.d; cat >"$F" <<'CONF'
[DEFAULT]
bantime = 1h
findtime = 10m
maxretry = 5
banaction = firewallcmd-rich-rules
[sshd]
enabled = true
backend = systemd
CONF
	systemctl enable --now fail2ban; fail2ban-client reload || true
else echo "  escreveria $F (sshd: 5 erros em 10 min = 1 h de bloqueio) e ligaria o fail2ban"; fi

echo "== 3. Atualizações de segurança automáticas (só segurança, sem reiniciar sozinho)"
run "dnf -y install dnf-automatic"
F=/etc/dnf/automatic.conf
if [ $APLICAR -eq 1 ] && [ -f "$F" ]; then keep "$F"; sed -i -E 's/^upgrade_type\s*=.*/upgrade_type = security/; s/^apply_updates\s*=.*/apply_updates = yes/' "$F"; systemctl enable --now dnf-automatic.timer
else echo "  upgrade_type = security, apply_updates = yes, dnf-automatic.timer ligado"; fi

echo "== 4. Docker: limite de tamanho dos logs (log cheio derruba a VM)"
F=/etc/docker/daemon.json
if [ -f "$F" ]; then echo "  $F já existe: conferir à mão (precisa de log-opts max-size)"; cat "$F"
elif [ $APLICAR -eq 1 ]; then printf '{\n  "log-driver": "json-file",\n  "log-opts": { "max-size": "50m", "max-file": "3" }\n}\n' >"$F"; echo "  vale para containers criados daqui em diante (sem reiniciar o Docker agora)"
else echo "  criaria $F com log-opts max-size 50m / max-file 3 (sem reiniciar o Docker)"; fi

echo "== 5. Permissões dos segredos e backups"
run "chmod 600 /data/gerivia/*.env /data/gerivia/*.env.* 2>/dev/null || true"
run "chmod 700 /data/gerivia/backups"
run "chmod 600 /data/gerivia/backups/* 2>/dev/null || true"
run "chmod 600 /data/gerivia/canary-data/*.sql 2>/dev/null || true"

echo "== 6. nginx: limites por IP e timeouts (só se o nginx -t passar)"
SRC="$(dirname "$0")/nginx-limites.conf"; F=/etc/nginx/conf.d/00-gerivia-seguranca.conf
if [ $APLICAR -eq 1 ]; then keep "$F"; cp "$SRC" "$F"; if nginx -t; then systemctl reload nginx; else echo "nginx -t falhou, desfazendo"; rm -f "$F"; fi
else echo "  instalaria $F (zonas e timeouts). As linhas dentro de /ws/* e do site vão à mão: ver o próprio arquivo."; fi

echo; [ $APLICAR -eq 1 ] && echo "Pronto. Backups em $BK" || echo "Simulação. Use --aplicar para valer."
