#!/bin/bash
# Gerivia: auditoria de segurança da VM (SÓ LEITURA: não muda nada).
# Rodar na VM: sudo bash auditoria-vm.sh > auditoria-$(date -u +%Y%m%dT%H%M%SZ).txt
# Não imprime senhas nem hashes.
set -u
sec() { printf '\n===== %s =====\n' "$1"; }

sec "Sistema"
uname -a; cat /etc/os-release | grep PRETTY; uptime
sec "Atualizações de segurança pendentes"
dnf -q updateinfo list --security 2>/dev/null | head -30 || true
systemctl is-enabled dnf-automatic.timer dnf-automatic-install.timer 2>/dev/null || true

sec "Portas abertas (ouvindo)"
ss -tulpn | grep -v '127.0.0.1\|\[::1\]' || true
sec "Portas publicadas pelo Docker (passam POR FORA do firewalld)"
docker ps --format '{{.Names}}\t{{.Ports}}\t{{.Status}}'
sec "firewalld"
firewall-cmd --state 2>/dev/null; firewall-cmd --list-all 2>/dev/null
sec "Docker daemon"
cat /etc/docker/daemon.json 2>/dev/null || echo "(sem daemon.json: logs sem limite de tamanho)"
docker info 2>/dev/null | grep -iE 'Security Options|selinux|userns|Logging Driver|Live Restore' || true
sec "Containers privilegiados / montagens perigosas"
for c in $(docker ps -q); do
	docker inspect -f '{{.Name}} privileged={{.HostConfig.Privileged}} pid={{.HostConfig.PidMode}} net={{.HostConfig.NetworkMode}} user={{.Config.User}} mounts={{range .Mounts}}{{.Source}}:{{.Destination}} {{end}}' "$c" | grep -E 'privileged=true|docker.sock|pid=host|net=host| mounts=.*:/ ' || true
done

sec "SSH (configuração efetiva)"
sshd -T 2>/dev/null | grep -iE '^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|maxauthtries|x11forwarding|allowusers|logingracetime)\b'
sec "Chaves SSH autorizadas (só contagem e comentário)"
for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do [ -f "$f" ] && echo "$f: $(wc -l <"$f") chave(s): $(awk '{print $NF}' "$f" | tr '\n' ' ')"; done
sec "Tentativas de SSH nas últimas 24 h"
journalctl -u sshd --since "24 hours ago" 2>/dev/null | grep -cE 'Failed|Invalid user' || true
journalctl -u sshd --since "24 hours ago" 2>/dev/null | grep -E 'Accepted' | awk '{print $1,$2,$3,$9,$11}' | tail -10 || true
sec "fail2ban"
systemctl is-active fail2ban 2>/dev/null || echo "fail2ban não instalado/ativo"
fail2ban-client status 2>/dev/null || true

sec "SELinux"
getenforce 2>/dev/null || true

sec "Permissões dos segredos"
ls -l /data/gerivia/*.env /data/gerivia/*.env.* 2>/dev/null
ls -ld /data/gerivia/backups /data/gerivia/canary-data 2>/dev/null
ls -l /data/gerivia/canary-data/*.sql 2>/dev/null
sec "Backups do banco (cópia fora da VM?)"
ls -lt /data/gerivia/backups 2>/dev/null | head -5
systemctl list-timers 2>/dev/null | grep -iE 'gerivia|certbot' || true

sec "MariaDB: usuários e de onde entram"
. /data/gerivia/gerivia.env 2>/dev/null || true
M="docker exec -i -e MYSQL_PWD=${MARIADB_ROOT_PASSWORD:-} gerivia-db mariadb -uroot -N"
$M -e "SELECT user, host, plugin FROM mysql.user" 2>&1 | head -20
$M -e "SHOW GRANTS FOR 'gerivia'@'%'" 2>&1 | sed -E 's/IDENTIFIED BY PASSWORD .*//' | head -5
sec "Jogo: contas da equipe e conta padrão"
$M canary -e "SELECT id, name, email, type, password='21298df8a3277357ee55b01df9530b535cf08ec1' AS senha_padrao_god FROM accounts WHERE id=1 OR type>1" 2>&1
$M canary -e "SELECT id, name, group_id, account_id, FROM_UNIXTIME(lastlogin) FROM players WHERE group_id>1" 2>&1
$M canary -e "SELECT COUNT(*) AS ingressos_validos, MAX(expires-created_at) AS maior_vida_s FROM gerivia_web_tickets WHERE expires >= UNIX_TIMESTAMP()" 2>&1
sec "Site: admins"
$M gerivia_portal -e "SELECT id, email, FROM_UNIXTIME(last_login_at) FROM portal_accounts WHERE is_admin=1" 2>&1

sec "nginx"
nginx -t 2>&1 | tail -2
grep -RhoE 'limit_(req|conn)[^;]*;' /etc/nginx/ 2>/dev/null | sort | uniq -c
grep -RnE 'server_tokens|ssl_protocols|Strict-Transport' /etc/nginx/ 2>/dev/null | head
sec "Certificados"
for c in /etc/letsencrypt/live/*/cert.pem; do echo "$c: $(openssl x509 -enddate -noout -in "$c")"; done 2>/dev/null

sec "Websockify"
docker ps --format '{{.Names}} {{.Image}} {{.Ports}}' | grep -i websock || ps aux | grep -i [w]ebsockify | head -3
echo; echo "Fim da auditoria."
